unit GW.h265.Transform;
{ HEVC transform, quantisation and reconstruction helpers.

  The inverse transform is bit-exact with FFmpeg's hevc decoder: it uses the
  specification's 32-point integer matrix (int8 coefficients), performs the two
  separable passes with the same shifts (7 then 20 - bit depth) and clips every
  intermediate result to int16, exactly like ff_hevc_idct_*x*. The forward
  transform is a floating-derived integer DCT whose DC gain matches the inverse
  (128x for an 8-bit block), so quantised levels round-trip through the exact
  inverse with the expected precision. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Z.Core, GW.h265.Types, GW.h265.Tables, GW.h265.Simd;

{ Forward DCT. src is a stride-separated block, dst is n*n packed. }
procedure TransformFDCT(src: PInt16; dst: PInt16; log2N: Integer; stride: Integer);

{ Bit-exact HEVC inverse transform, in place scaling of n*n int16 coefficients. }
procedure TransformIDCT(src: PInt16; dst: PInt16; log2N: Integer);

{ Adds the inverse-transformed residual to a prediction block with clipping. }
procedure AddResidual(dst: PPixel; dstStride: Integer; coeffs: PInt16; log2N: Integer);

procedure QuantizeBlock(src: PInt16; dst: PInt16; log2N, qp: Integer);
procedure DequantBlock(src: PInt16; dst: PInt16; log2N, qp: Integer);

implementation

type
  TMat = array[0..31, 0..31] of Int16;
  PTMat = ^TMat;

{ --- quantiser reciprocal cache -------------------------------------------
  QuantizeBlock divides every coefficient by the same denominator
  den = (g_qScaleDec[qp mod 6] << (qp div 6)) * 16.  A 64-bit division per
  coefficient dominated the encoder profile, so the quotient is obtained with
  a 64-bit multiply and shift instead:
      q = ((abs(src) << shift) + den div 2) * M >> 48,   M = ceil(2^48 / den)
  With den in 640..294912 and abs(src) <= 32768 the rounding error of M is
  below 2^-25 while the gap to the next integer is at least 1/den >= 2^-18.2,
  so the product is exact for every input. The cache builder still checks all
  32769 magnitudes once and falls back to hardware division if a future table
  ever violates that bound. }
type
  TQuantMagics = record
    Den   : Int64;
    M     : Int64;
    Half  : Int64;
    Shift : Integer;
    Ok    : Boolean;
  end;

var
  GQCache: array[0..7] of TQuantMagics;
  GQCacheQp: array[0..7] of Integer;

function GetQuantMagic(log2N, qp: Integer; den: Int64; out mul, half: Int64): Boolean;
var
  c: ^TQuantMagics;
  shift, av: Integer;
  n, q1, q2: Int64;
begin
  c := @GQCache[log2N];
  if GQCacheQp[log2N] <> qp then
  begin
    shift := log2N + 3;
    c^.Den := den;
    c^.M := ((Int64(1) shl 48) + den - 1) div den;
    c^.Half := den div 2;
    c^.Shift := shift;
    c^.Ok := True;
    for av := 0 to 32768 do
    begin
      n := (Int64(av) shl shift) + c^.Half;
      q1 := (n * c^.M) shr 48;
      q2 := n div den;
      if q1 <> q2 then
      begin
        c^.Ok := False;
        Break;
      end;
    end;
    GQCacheQp[log2N] := qp;
  end;
  mul := c^.M;
  half := c^.Half;
  Result := c^.Ok;
end;

function GetMat(log2N: Integer): PTMat; inline;
begin
  case log2N of
    2: Result := PTMat(@g_t4);
    3: Result := PTMat(@g_t8);
    4: Result := PTMat(@g_t16);
  else
    Result := PTMat(@g_t32);
  end;
end;

procedure TransformFDCT(src: PInt16; dst: PInt16; log2N: Integer; stride: Integer);
var
  T: PTMat;
  n, y, x, k: Integer;
  tmp: array[0..31, 0..31] of Int32;
  acc: Int64;
  s1, s2: Integer;
begin
  { x64 kernel first: it reproduces the loop below bit for bit, including the
    int64 accumulation and the two shifts. }
  if SimdFDCT(src, dst, log2N, stride) then Exit;

  T := GetMat(log2N);
  n := 1 shl log2N;
  s1 := log2N - 1;
  s2 := log2N + 6;

  for y := 0 to n - 1 do
    for k := 0 to n - 1 do
    begin
      acc := 0;
      for x := 0 to n - 1 do
        acc := acc + Int64(T^[k][x]) * src[y * stride + x];
      tmp[y][k] := Int32(Sar64(acc, s1));
    end;

  for y := 0 to n - 1 do
    for x := 0 to n - 1 do
    begin
      acc := 0;
      for k := 0 to n - 1 do
        acc := acc + Int64(tmp[k][x]) * T^[y][k];
      dst[y * n + x] := Int16(Clip3I64(-32768, 32767, Sar64(acc, s2)));
    end;
end;

procedure IdctPass(src: PInt16; dst: PInt16; n, dstep, sstep, shift: Integer);
var
  i, k, step: Integer;
  acc, add, v: Int64;
begin
  step := 32 div n;           // matrix rows are the 32-point basis
  add := Int64(1) shl (shift - 1);
  for i := 0 to n - 1 do
  begin
    acc := 0;
    for k := 0 to n - 1 do
      acc := acc + Int64(g_idct32[k * step][i]) * src[k * sstep];
    v := Sar64(acc + add, shift);
    if v < -32768 then v := -32768
    else if v > 32767 then v := 32767;
    dst[i * dstep] := Int16(v);
  end;
end;

function OnlyDCBlock(src: PInt16; count: Integer): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 1 to count - 1 do
    if src[i] <> 0 then Exit;
  Result := True;
end;

procedure TransformIDCT(src: PInt16; dst: PInt16; log2N: Integer);
var
  n, i, shift: Integer;
  tmp: array[0..31, 0..31] of Int16;
  dc, add, v: Int64;
begin
  n := 1 shl log2N;

  // FFmpeg takes the DC-only shortcut before the full transform; matching it is
  // required for bit-exact reconstruction.
  if OnlyDCBlock(src, n * n) then
  begin
    shift := 14 - 8;
    add := Int64(1) shl (shift - 1);
    v := Sar64(Sar64(Int64(src[0]) + 1, 1) + add, shift);
    if v < -32768 then v := -32768
    else if v > 32767 then v := 32767;
    for i := 0 to n * n - 1 do
      dst[i] := Int16(v);
    Exit;
  end;

  { x64 kernel for the full transform; the DC-only shortcut above is kept in
    Pascal because it is a single value broadcast, cheaper than setting up the
    kernel call. }
  if SimdIDCT(src, dst, log2N) then Exit;

  for i := 0 to n - 1 do
    IdctPass(src + i, @tmp[0][i], n, 32, n, 7);
  for i := 0 to n - 1 do
    IdctPass(@tmp[i][0], dst + i * n, n, 1, 1, 12);
end;

procedure AddResidual(dst: PPixel; dstStride: Integer; coeffs: PInt16; log2N: Integer);
var
  n, x, y, v: Integer;
begin
  if SimdAddResidual(PByte(dst), dstStride, coeffs, log2N) then Exit;

  n := 1 shl log2N;
  for y := 0 to n - 1 do
    for x := 0 to n - 1 do
    begin
      v := dst[y * dstStride + x] + coeffs[y * n + x];
      if v < 0 then v := 0
      else if v > 255 then v := 255;
      dst[y * dstStride + x] := TPixel(v);
    end;
end;

procedure QuantizeBlock(src: PInt16; dst: PInt16; log2N, qp: Integer);
var
  i, n, shift, qpPer, scale, av: Integer;
  den, mul, half, num, level: Int64;
begin
  n := 1 shl log2N;
  shift := log2N + 3;
  qpPer := qp div 6;
  scale := g_qScaleDec[qp mod 6] shl qpPer;
  den := Int64(scale) * 16;

  if GetQuantMagic(log2N, qp, den, mul, half) then
  begin
    for i := 0 to n * n - 1 do
    begin
      av := src[i];
      if av < 0 then av := -av;
      num := (Int64(av) shl shift) + half;
      level := (num * mul) shr 48;
      if level > 32767 then level := 32767;
      if src[i] < 0 then level := -level;
      dst[i] := Int16(level);
    end;
    Exit;
  end;

  { Fallback: exact 64-bit division (kept for completeness). }
  for i := 0 to n * n - 1 do
  begin
    num := Int64(AbsI(src[i])) shl shift;
    level := (num + den div 2) div den;
    if level > 32767 then level := 32767;
    if src[i] < 0 then level := -level;
    dst[i] := Int16(level);
  end;
end;

procedure DequantBlock(src: PInt16; dst: PInt16; log2N, qp: Integer);
var
  i, n, shift, qpPer, scale, add: Integer;
  mul, mask, v: Int64;
begin
  n := 1 shl log2N;
  shift := log2N + 3;
  qpPer := qp div 6;
  scale := g_qScaleDec[qp mod 6] shl qpPer;
  add := 1 shl (shift - 1);
  mul := Int64(scale) shl 4;              { scale * 16, hoisted out of the loop }
  mask := (Int64(1) shl shift) - 1;

  for i := 0 to n * n - 1 do
  begin
    { Arithmetic shift by 'shift' is mandatory here: a logical shift of a
      negative value would turn every negative coefficient into 32767. }
    v := Int64(src[i]) * mul + add;
    if v >= 0 then
      v := v shr shift
    else
      v := -(((-v) + mask) shr shift);
    if v < -32768 then v := -32768
    else if v > 32767 then v := 32767;
    dst[i] := Int16(v);
  end;
end;

initialization
  FillChar(GQCacheQp, SizeOf(GQCacheQp), $FF);   { -1 = empty slot }

end.
