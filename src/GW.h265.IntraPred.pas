unit GW.h265.IntraPred;
{ HEVC intra prediction for the restricted set used by this codec: 8-bit
  4:2:0, planar, DC and all 33 angular modes.

  The reference sample derivation mirrors FFmpeg's HEVC decoder for the geometry
  this codec produces: every transform block covers a whole coding unit, so the
  bottom-left samples belong to the next coding tree row and are never used;
  the top-right samples exist whenever the block does not touch the right edge
  of the plane. Unavailable samples are inferred in the order the specification
  prescribes, which is also the order the reference decoder uses, so every
  derived reference sample matches bit exactly. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Z.Core, GW.h265.Types, GW.h265.Simd;

const
  { Intra prediction angles, indexed by mode - 2 (modes 2..34). }
  IntraPredAngle: array[0..32] of Integer = (
     32,  26,  21,  17,  13,   9,   5,   2,   0,  -2,  -5,  -9, -13, -17, -21, -26, -32,
    -26, -21, -17, -13,  -9,  -5,  -2,   0,    2,   5,   9,  13,  17,  21,  26,  32);

  { Inverse angle used to extend the reference array behind the corner for
    modes whose negative angle reaches past the top-left sample, indexed by
    mode - 11 (modes 11..25). }
  InvAngle: array[0..14] of Integer = (
    -4096, -1638, -910, -630, -482, -390, -315, -256, -315, -390, -482,
     -630,  -910, -1638, -4096);

type
  { Reference samples around a transform block. Index -1 is the corner sample,
    0..size-1 are the immediate neighbours and size..2*size-1 the replicated
    extension used by planar and angular prediction. }
  TIntraRefs = record
    Top  : array[-1..63] of Integer;
    Left : array[-1..63] of Integer;
  end;

{ Collects and infers the reference samples for a block whose top-left luma
  position is (x0, y0). cIdx selects luma (0), Cb (1) or Cr (2). }
procedure BuildIntraRefs(const img: TPlanarImage; x0, y0, log2Size, cIdx: Integer;
  var refs: TIntraRefs);

{ Same as BuildIntraRefs, for a picture split into slice segments: samples
  above SliceTopY (luma coordinate of the first CTB row of the slice segment
  this block belongs to) are in another slice and therefore unavailable. }
procedure BuildIntraRefsSlice(const img: TPlanarImage; x0, y0, log2Size, cIdx,
  sliceTopY: Integer; var refs: TIntraRefs);

{ Writes the prediction of the selected mode straight into the reconstructed
  image. }
procedure IntraPredictToImage(const img: TPlanarImage; x0, y0, log2Size, cIdx,
  mode: Integer);

{ Same as IntraPredictToImage, with a slice segment top row (luma coordinate)
  that limits the neighbours considered available. }
procedure IntraPredictToImageSlice(const img: TPlanarImage; x0, y0, log2Size,
  cIdx, mode, sliceTopY: Integer);

{ Writes the prediction into an arbitrary destination buffer, used by the
  encoder to form the residual without touching the reconstruction. }
procedure IntraPredictBlock(var refs: TIntraRefs; dst: PPixel; dstStride,
  log2Size, cIdx, mode: Integer);

implementation

function Asr(v, n: Integer): Integer; inline;
{ Arithmetic right shift. Pascal's shr is logical, while every shift in the
  prediction maths is arithmetic, so negative angles would otherwise round the
  wrong way. }
begin
  if v >= 0 then
    Result := v shr n
  else
    Result := -(((-v) + (1 shl n) - 1) shr n);
end;

function ClipPixel(v: Integer): TPixel; inline;
begin
  if v < 0 then v := 0 else if v > 255 then v := 255;
  Result := TPixel(v);
end;

function Log2Int(v: Integer): Integer; inline;
begin
  Result := 0;
  while (1 shl Result) < v do Inc(Result);
end;

function PlaneOf(const img: TPlanarImage; cIdx: Integer): TPlane; inline;
begin
  case cIdx of
    0: Result := img.Y;
    1: Result := img.U;
  else
    Result := img.V;
  end;
end;

procedure BuildIntraRefsSlice(const img: TPlanarImage; x0, y0, log2Size, cIdx,
  sliceTopY: Integer; var refs: TIntraRefs);
var
  size, x, y, i, stride, pw, tr, avail, topLimit: Integer;
  pl: TPlane;
  p: PByte;
  candLeft, candUp, candUpLeft, candUpRight: Boolean;
begin
  size := 1 shl log2Size;
  pl := PlaneOf(img, cIdx);
  stride := pl.Stride;
  p := pl.Data;
  if cIdx = 0 then
  begin
    x := x0;
    y := y0;
    pw := img.Width;
    topLimit := sliceTopY;
  end
  else
  begin
    x := x0 shr 1;
    y := y0 shr 1;
    pw := img.Width shr 1;
    topLimit := sliceTopY shr 1;
  end;

  { Availability follows the reference decoder: left, top and top-left need a
    decoded neighbour in that direction, while the top-right samples exist
    whenever the block does not touch the right edge of the plane. The
    bottom-left block belongs to the next coding tree row, so the z-scan order
    check rejects it - that is why this codec never uses it. A picture split
    into slice segments (sliceTopY > 0) treats the rows above the segment as
    not available, the same way HEVC does for neighbours in another slice. }
  candLeft := x > 0;
  candUp := y > topLimit;
  candUpLeft := candLeft and candUp;
  candUpRight := candUp and ((x + size) < pw);

  for i := -1 to 2 * size - 1 do
  begin
    refs.Top[i] := 128;
    refs.Left[i] := 128;
  end;

  if candUpLeft then
  begin
    refs.Left[-1] := p[(y - 1) * stride + (x - 1)];
    refs.Top[-1] := refs.Left[-1];
  end;
  if candUp then
    for i := 0 to size - 1 do
      refs.Top[i] := p[(y - 1) * stride + x + i];
  if candUpRight then
  begin
    { Only the samples that fall inside the plane are real; the rest of the
      second half repeats the last real one, which is exactly what the
      reference decoder does with its extend step. }
    avail := x + 2 * size;
    if avail > pw then avail := pw;
    tr := avail - (x + size);
    for i := 0 to tr - 1 do
      refs.Top[size + i] := p[(y - 1) * stride + x + size + i];
    for i := size + tr to 2 * size - 1 do
      refs.Top[i] := refs.Top[size + tr - 1];
  end;
  if candLeft then
    for i := 0 to size - 1 do
      refs.Left[i] := p[(y + i) * stride + x - 1];

  { Inference of every sample that is not available, in the same order the
    reference decoder uses so that all derived values match bit exactly. }
  if candLeft then
    for i := size to 2 * size - 1 do
      refs.Left[i] := refs.Left[size - 1]
  else if candUpLeft then
  begin
    for i := 0 to 2 * size - 1 do
      refs.Left[i] := refs.Left[-1];
    candLeft := True;
  end
  else if candUp then
  begin
    refs.Left[-1] := refs.Top[0];
    for i := 0 to 2 * size - 1 do
      refs.Left[i] := refs.Left[-1];
    candUpLeft := True;
    candLeft := True;
  end
  else if candUpRight then
  begin
    for i := 0 to size - 1 do
      refs.Top[i] := refs.Top[size];
    refs.Left[-1] := refs.Top[size];
    for i := 0 to 2 * size - 1 do
      refs.Left[i] := refs.Left[-1];
    candUp := True;
    candUpLeft := True;
    candLeft := True;
  end
  else
  begin
    refs.Left[-1] := 128;
    for i := 0 to 2 * size - 1 do
    begin
      refs.Left[i] := 128;
      refs.Top[i] := 128;
    end;
  end;

  if not candLeft then
    for i := 0 to size - 1 do
      refs.Left[i] := refs.Left[size];
  if not candUpLeft then
    refs.Left[-1] := refs.Left[0];
  if not candUp then
    for i := 0 to size - 1 do
      refs.Top[i] := refs.Left[-1];
  if not candUpRight then
    for i := size to 2 * size - 1 do
      refs.Top[i] := refs.Top[size - 1];
  refs.Top[-1] := refs.Left[-1];
end;

procedure BuildIntraRefs(const img: TPlanarImage; x0, y0, log2Size, cIdx: Integer;
  var refs: TIntraRefs);
begin
  BuildIntraRefsSlice(img, x0, y0, log2Size, cIdx, 0, refs);
end;

procedure ApplyRefFiltering(var refs: TIntraRefs; size: Integer);
{ The [1 2 1] / 4 smoothing filter applied to both reference arrays. The corner
  sample is the average of the three neighbours and every filtered sample is
  derived from the unfiltered arrays, which is why the results are buffered. }
var
  i: Integer;
  ftop, fleft: array[-1..63] of Integer;
begin
  fleft[2 * size - 1] := refs.Left[2 * size - 1];
  ftop[2 * size - 1] := refs.Top[2 * size - 1];
  for i := 2 * size - 2 downto 0 do
    fleft[i] := (refs.Left[i + 1] + 2 * refs.Left[i] + refs.Left[i - 1] + 2) shr 2;
  ftop[-1] := (refs.Left[0] + 2 * refs.Left[-1] + refs.Top[0] + 2) shr 2;
  fleft[-1] := ftop[-1];
  for i := 2 * size - 2 downto 0 do
    ftop[i] := (refs.Top[i + 1] + 2 * refs.Top[i] + refs.Top[i - 1] + 2) shr 2;
  for i := -1 to 2 * size - 1 do
  begin
    refs.Top[i] := ftop[i];
    refs.Left[i] := fleft[i];
  end;
end;

procedure IntraDC(var refs: TIntraRefs; dst: PPixel; dstStride, size, cIdx: Integer);
var
  x, y, dc, sum: Integer;
begin
  sum := size;
  for y := 0 to size - 1 do
    Inc(sum, refs.Left[y] + refs.Top[y]);
  dc := sum shr (Log2Int(size) + 1);
  for y := 0 to size - 1 do
    for x := 0 to size - 1 do
      dst[y * dstStride + x] := TPixel(dc);

  { Luma DC blocks smaller than 32 samples get a smoothed first row and column. }
  if (cIdx = 0) and (size < 32) then
  begin
    dst[0] := TPixel((refs.Left[0] + 2 * dc + refs.Top[0] + 2) shr 2);
    for x := 1 to size - 1 do
      dst[x] := TPixel((refs.Top[x] + 3 * dc + 2) shr 2);
    for y := 1 to size - 1 do
      dst[y * dstStride] := TPixel((refs.Left[y] + 3 * dc + 2) shr 2);
  end;
end;

procedure IntraPlanar(var refs: TIntraRefs; dst: PPixel; dstStride, size: Integer);
var
  x, y, shift: Integer;
begin
  { x64 kernel: same integer expression, eight pixels at a time. }
  if SimdIntraPlanar(@refs.Top[0], @refs.Left[0], Pointer(dst), dstStride, size) then Exit;

  shift := Log2Int(size) + 1;
  for y := 0 to size - 1 do
    for x := 0 to size - 1 do
      dst[y * dstStride + x] := TPixel(
        ((size - 1 - x) * refs.Left[y] + (x + 1) * refs.Top[size] +
         (size - 1 - y) * refs.Top[x] + (y + 1) * refs.Left[size] + size) shr shift);
end;

procedure IntraAngular(var refs: TIntraRefs; dst: PPixel; dstStride, size, cIdx,
  mode: Integer);
var
  x, y, k, angle, last, idx, fact, v, invIdx: Integer;
  r: array[0..3 * 64 + 8] of Integer;
  pr: PInteger;
  base, corner: Integer;
begin
  angle := IntraPredAngle[mode - 2];
  last := Asr(size * angle, 5);
  base := size + 2;
  pr := @r[base];

  if mode >= 18 then
  begin
    { Reference array lies along the top row, extended behind the corner when
      the negative angle reaches past the top-left sample. }
    for k := 0 to 2 * size do
      pr[k] := refs.Top[k - 1];
    if (angle < 0) and (last < -1) then
    begin
      invIdx := mode - 11;
      for k := last to -1 do
        pr[k] := refs.Left[-1 + Asr(k * InvAngle[invIdx] + 128, 8)];
    end;

    for y := 0 to size - 1 do
    begin
      idx := Asr((y + 1) * angle, 5);
      fact := ((y + 1) * angle) and 31;
      if fact <> 0 then
        for x := 0 to size - 1 do
          dst[y * dstStride + x] := TPixel(
            ((32 - fact) * pr[x + idx + 1] + fact * pr[x + idx + 2] + 16) shr 5)
      else
        for x := 0 to size - 1 do
          dst[y * dstStride + x] := TPixel(pr[x + idx + 1]);
    end;

    { Vertical mode gets a gradient correction along the first column, luma
      blocks only. }
    if (mode = 26) and (cIdx = 0) and (size < 32) then
    begin
      corner := refs.Left[-1];
      for y := 0 to size - 1 do
        dst[y * dstStride] := ClipPixel(refs.Top[0] + Asr(refs.Left[y] - corner, 1));
    end;
  end
  else
  begin
    for k := 0 to 2 * size do
      pr[k] := refs.Left[k - 1];
    if (angle < 0) and (last < -1) then
    begin
      invIdx := mode - 11;
      for k := last to -1 do
        pr[k] := refs.Top[-1 + Asr(k * InvAngle[invIdx] + 128, 8)];
    end;

    for x := 0 to size - 1 do
    begin
      idx := Asr((x + 1) * angle, 5);
      fact := ((x + 1) * angle) and 31;
      if fact <> 0 then
        for y := 0 to size - 1 do
          dst[y * dstStride + x] := TPixel(
            ((32 - fact) * pr[y + idx + 1] + fact * pr[y + idx + 2] + 16) shr 5)
      else
        for y := 0 to size - 1 do
          dst[y * dstStride + x] := TPixel(pr[y + idx + 1]);
    end;

    { Horizontal mode gets the symmetric correction along the first row. }
    if (mode = 10) and (cIdx = 0) and (size < 32) then
    begin
      corner := refs.Top[-1];
      for x := 0 to size - 1 do
        dst[x] := ClipPixel(refs.Left[0] + Asr(refs.Top[x] - corner, 1));
    end;
  end;
end;

procedure IntraPredictBlock(var refs: TIntraRefs; dst: PPixel; dstStride,
  log2Size, cIdx, mode: Integer);
var
  size, minDist: Integer;
  thresh: array[0..2] of Integer;
begin
  size := 1 shl log2Size;

  { The reference samples are smoothed only for luma, only when the block is
    larger than 4x4, only away from DC, and only when the direction is far
    enough from both the vertical and the horizontal axis. }
  if (cIdx = 0) and (mode <> INTRA_DC) and (size <> 4) then
  begin
    thresh[0] := 7; thresh[1] := 1; thresh[2] := 0;
    minDist := Abs(mode - 26);
    if Abs(mode - 10) < minDist then minDist := Abs(mode - 10);
    if minDist > thresh[log2Size - 3] then
      ApplyRefFiltering(refs, size);
  end;

  case mode of
    INTRA_DC: IntraDC(refs, dst, dstStride, size, cIdx);
    INTRA_PLANAR: IntraPlanar(refs, dst, dstStride, size);
  else
    IntraAngular(refs, dst, dstStride, size, cIdx, mode);
  end;
end;

procedure IntraPredictToImageSlice(const img: TPlanarImage; x0, y0, log2Size,
  cIdx, mode, sliceTopY: Integer);
var
  refs: TIntraRefs;
  pl: TPlane;
  x, y, stride: Integer;
  dst: PPixel;
begin
  BuildIntraRefsSlice(img, x0, y0, log2Size, cIdx, sliceTopY, refs);
  pl := PlaneOf(img, cIdx);
  stride := pl.Stride;
  if cIdx = 0 then
  begin
    x := x0;
    y := y0;
  end
  else
  begin
    x := x0 shr 1;
    y := y0 shr 1;
  end;
  dst := PPixel(pl.Data + y * stride + x);
  IntraPredictBlock(refs, dst, stride, log2Size, cIdx, mode);
end;

procedure IntraPredictToImage(const img: TPlanarImage; x0, y0, log2Size, cIdx,
  mode: Integer);
begin
  IntraPredictToImageSlice(img, x0, y0, log2Size, cIdx, mode, 0);
end;

end.
