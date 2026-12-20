unit GW.FLAC.MD5;

{ ****************************************************************************** }
{ * Z.FLAC.MD5                                                               * }
{ * ------------------------------------------------------------------------ * }
{ * Self-contained streaming MD5 (RFC 1321).                                 * }
{ *                                                                          * }
{ * FLAC stores the MD5 of the unencoded, interleaved little-endian signed   * }
{ * PCM in STREAMINFO; the encoder fills it in and the decoder verifies it   * }
{ * when it is not all zero. The codec does not depend on any external hash  * }
{ * unit, matching the standalone philosophy of the Z.MP3 library.           * }
{ ****************************************************************************** }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Z.Core, GW.FLAC.Types;

type
  TFLACMD5Context = record
    State: array [0 .. 3] of UInt32;
    TotalBytes: Int64;
    Buffer: array [0 .. 63] of Byte;
    BufferLen: Integer;
  end;

procedure FLACMD5Init(out aCtx: TFLACMD5Context);
procedure FLACMD5Update(var aCtx: TFLACMD5Context; aData: PByte; aLen: Integer);
procedure FLACMD5Final(var aCtx: TFLACMD5Context; out aDigest: TFLACMD5Digest);

{ Convenience one-shot helper. }
function FLACMD5Calc(aData: PByte; aLen: Integer): TFLACMD5Digest;

implementation

const
  MD5_K: array [0 .. 63] of UInt32 = (
    $d76aa478, $e8c7b756, $242070db, $c1bdceee, $f57c0faf, $4787c62a, $a8304613, $fd469501,
    $698098d8, $8b44f7af, $ffff5bb1, $895cd7be, $6b901122, $fd987193, $a679438e, $49b40821,
    $f61e2562, $c040b340, $265e5a51, $e9b6c7aa, $d62f105d, $02441453, $d8a1e681, $e7d3fbc8,
    $21e1cde6, $c33707d6, $f4d50d87, $455a14ed, $a9e3e905, $fcefa3f8, $676f02d9, $8d2a4c8a,
    $fffa3942, $8771f681, $6d9d6122, $fde5380c, $a4beea44, $4bdecfa9, $f6bb4b60, $bebfbc70,
    $289b7ec6, $eaa127fa, $d4ef3085, $04881d05, $d9d4d039, $e6db99e5, $1fa27cf8, $c4ac5665,
    $f4292244, $432aff97, $ab9423a7, $fc93a039, $655b59c3, $8f0ccc92, $ffeff47d, $85845dd1,
    $6fa87e4f, $fe2ce6e0, $a3014314, $4e0811a1, $f7537e82, $bd3af235, $2ad7d2bb, $eb86d391
  );

  MD5_SHIFT_ROUND1: array [0 .. 3] of Integer = (7, 12, 17, 22);
  MD5_SHIFT_ROUND2: array [0 .. 3] of Integer = (5, 9, 14, 20);
  MD5_SHIFT_ROUND3: array [0 .. 3] of Integer = (4, 11, 16, 23);
  MD5_SHIFT_ROUND4: array [0 .. 3] of Integer = (6, 10, 15, 21);

function ROL32(aValue: UInt32; aCount: Integer): UInt32;
begin
  Result := (aValue shl aCount) or (aValue shr (32 - aCount));
end;

procedure FLACMD5Transform(var aCtx: TFLACMD5Context; aBlock: PByte);
var
  m: array [0 .. 15] of UInt32;
  a, b, c, d, f, temp: UInt32;
  g, i, r: Integer;
begin
  for i := 0 to 15 do
    m[i] := UInt32(aBlock[i * 4]) or (UInt32(aBlock[i * 4 + 1]) shl 8) or
      (UInt32(aBlock[i * 4 + 2]) shl 16) or (UInt32(aBlock[i * 4 + 3]) shl 24);

  a := aCtx.State[0];
  b := aCtx.State[1];
  c := aCtx.State[2];
  d := aCtx.State[3];

  for i := 0 to 15 do
  begin
    f := (b and c) or ((not b) and d);
    g := i;
    r := MD5_SHIFT_ROUND1[i and 3];
    temp := d; d := c; c := b;
    b := b + ROL32(a + f + MD5_K[i] + m[g], r);
    a := temp;
  end;

  for i := 16 to 31 do
  begin
    f := (b and d) or (c and (not d));
    g := (5 * i + 1) and 15;
    r := MD5_SHIFT_ROUND2[i and 3];
    temp := d; d := c; c := b;
    b := b + ROL32(a + f + MD5_K[i] + m[g], r);
    a := temp;
  end;

  for i := 32 to 47 do
  begin
    f := b xor c xor d;
    g := (3 * i + 5) and 15;
    r := MD5_SHIFT_ROUND3[i and 3];
    temp := d; d := c; c := b;
    b := b + ROL32(a + f + MD5_K[i] + m[g], r);
    a := temp;
  end;

  for i := 48 to 63 do
  begin
    f := c xor (b or (not d));
    g := (7 * i) and 15;
    r := MD5_SHIFT_ROUND4[i and 3];
    temp := d; d := c; c := b;
    b := b + ROL32(a + f + MD5_K[i] + m[g], r);
    a := temp;
  end;

  Inc(aCtx.State[0], a);
  Inc(aCtx.State[1], b);
  Inc(aCtx.State[2], c);
  Inc(aCtx.State[3], d);
end;

procedure FLACMD5Init(out aCtx: TFLACMD5Context);
begin
  aCtx.State[0] := $67452301;
  aCtx.State[1] := $efcdab89;
  aCtx.State[2] := $98badcfe;
  aCtx.State[3] := $10325476;
  aCtx.TotalBytes := 0;
  aCtx.BufferLen := 0;
  FillChar(aCtx.Buffer, SizeOf(aCtx.Buffer), 0);
end;

procedure FLACMD5Update(var aCtx: TFLACMD5Context; aData: PByte; aLen: Integer);
var
  offset, take: Integer;
begin
  if (aData = nil) or (aLen <= 0) then
    Exit;
  Inc(aCtx.TotalBytes, aLen);
  offset := 0;

  if aCtx.BufferLen > 0 then
  begin
    take := 64 - aCtx.BufferLen;
    if take > aLen then
      take := aLen;
    CopyPtr(@aData[0], @aCtx.Buffer[aCtx.BufferLen], take);
    Inc(aCtx.BufferLen, take);
    Inc(offset, take);
    if aCtx.BufferLen = 64 then
    begin
      FLACMD5Transform(aCtx, @aCtx.Buffer[0]);
      aCtx.BufferLen := 0;
    end;
  end;

  while offset + 64 <= aLen do
  begin
    FLACMD5Transform(aCtx, aData + offset);
    Inc(offset, 64);
  end;

  if offset < aLen then
  begin
    take := aLen - offset;
    CopyPtr(@aData[offset], @aCtx.Buffer[0], take);
    aCtx.BufferLen := take;
  end;
end;

procedure FLACMD5Final(var aCtx: TFLACMD5Context; out aDigest: TFLACMD5Digest);
var
  bitLen: UInt64;
  padLen, i: Integer;
  pad: array [0 .. 71] of Byte;
begin
  bitLen := UInt64(aCtx.TotalBytes) * 8;

  { Append 0x80, zeros, and the 64-bit little-endian message length. }
  padLen := 56 - ((aCtx.BufferLen + 1) mod 64);
  if padLen < 0 then
    padLen := padLen + 64;
  FillChar(pad, SizeOf(pad), 0);
  pad[0] := $80;
  for i := 0 to 7 do
    pad[1 + padLen + i] := Byte((bitLen shr (i * 8)) and $FF);

  FLACMD5Update(aCtx, @pad[0], 1 + padLen + 8);

  for i := 0 to 3 do
  begin
    aDigest[i * 4] := Byte(aCtx.State[i] and $FF);
    aDigest[i * 4 + 1] := Byte((aCtx.State[i] shr 8) and $FF);
    aDigest[i * 4 + 2] := Byte((aCtx.State[i] shr 16) and $FF);
    aDigest[i * 4 + 3] := Byte((aCtx.State[i] shr 24) and $FF);
  end;
end;

function FLACMD5Calc(aData: PByte; aLen: Integer): TFLACMD5Digest;
var
  ctx: TFLACMD5Context;
begin
  FLACMD5Init(ctx);
  FLACMD5Update(ctx, aData, aLen);
  FLACMD5Final(ctx, Result);
end;

end.
