unit GW.h265.InterPred;
{ Integer-pel motion compensation for the P pictures produced by this codec.

  Motion vectors are stored in quarter-pel units. This build only uses whole-pel
  motion, so the luma offset is always mv div 4 and the chroma offset is the
  same expressed in chroma samples. The encoder clamps vectors so a prediction
  block never leaves the reference picture; the copy routine clips anyway so a
  corrupted stream cannot read outside the image. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Z.Core, GW.h265.Types;

type
  { One motion vector in quarter-pel units plus its reference index. }
  TMvField = record
    MvX, MvY : Integer;
    RefIdx   : Integer;
  end;

{ Copies a size x size prediction block from refImg into dstImg. cIdx selects
  the plane, (x0, y0) is the luma position and mv is in quarter-pel units. }
procedure InterPredictBlock(const refImg, dstImg: TPlanarImage;
  x0, y0, log2Size, cIdx, mvX, mvY: Integer);

{ Copies one plane block with explicit clipping, used by tests. }
procedure CopyBlockClipped(const srcPlane: TPlane; srcX, srcY, size: Integer;
  dst: PPixel; dstStride: Integer);

implementation

function PlaneOf(const img: TPlanarImage; cIdx: Integer): TPlane; inline;
begin
  case cIdx of
    0: Result := img.Y;
    1: Result := img.U;
  else
    Result := img.V;
  end;
end;

procedure CopyBlockClipped(const srcPlane: TPlane; srcX, srcY, size: Integer;
  dst: PPixel; dstStride: Integer);
var
  x, y, sx, sy: Integer;
  sp: PByte;
begin
  sp := srcPlane.Data;
  for y := 0 to size - 1 do
    for x := 0 to size - 1 do
    begin
      sx := srcX + x;
      sy := srcY + y;
      if sx < 0 then sx := 0
      else if sx >= srcPlane.Width then sx := srcPlane.Width - 1;
      if sy < 0 then sy := 0
      else if sy >= srcPlane.Height then sy := srcPlane.Height - 1;
      dst[y * dstStride + x] := sp[sy * srcPlane.Stride + sx];
    end;
end;

procedure InterPredictBlock(const refImg, dstImg: TPlanarImage;
  x0, y0, log2Size, cIdx, mvX, mvY: Integer);
var
  refPlane, dstPlane: TPlane;
  size, dx, dy, px, py, dstX, dstY: Integer;
  dp: PByte;
  block: array[0..31, 0..31] of TPixel;
begin
  size := 1 shl log2Size;
  refPlane := PlaneOf(refImg, cIdx);
  dstPlane := PlaneOf(dstImg, cIdx);

  if cIdx = 0 then
  begin
    px := x0;
    py := y0;
  end
  else
  begin
    px := x0 shr 1;
    py := y0 shr 1;
  end;
  dx := mvX div 4;
  dy := mvY div 4;

  CopyBlockClipped(refPlane, px + dx, py + dy, size, @block[0][0], 32);

  dp := dstPlane.Data;
  for dstY := 0 to size - 1 do
    for dstX := 0 to size - 1 do
      dp[(py + dstY) * dstPlane.Stride + (px + dstX)] := block[dstY][dstX];
end;

end.
