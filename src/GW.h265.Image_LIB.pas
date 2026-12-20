unit GW.h265.Image_LIB;
{ Bridges between the HEVC planar picture format and the engine raster format.
  The colour conversion itself is the shared Z pixel helper (the same routine
  the H.264 codec layer uses), so BT.601/BT.709 tables stay in one place; this
  unit only adapts the plane descriptions. }
{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  Z.Core, GW.MemoryRaster, GW.h265.Types;

{ Copies an even-aligned window of the planar picture into a 32-bit raster and
  resizes the raster to match. Chroma is subsampled 4:2:0. }
procedure PlanarToRaster(const sour: TPlanarImage; const dest: TMRaster); overload;

{ Converts a raster into an existing planar picture; the picture must already
  have the same (even) size. Alpha is ignored. }
procedure RasterToPlanar(const sour: TMRaster; const dest: TPlanarImage); overload;

implementation

uses
  SysUtils, GW.h264.Common;

procedure PlanarToRaster(const sour: TPlanarImage; const dest: TMRaster);
begin
  if (sour = nil) or (dest = nil) then
    Exit;
  YV12ToRaster(PByte(sour.Y.Data), PByte(sour.U.Data), PByte(sour.V.Data),
    Integer(sour.Width), Integer(sour.Height), Integer(sour.Y.Stride),
    Integer(sour.U.Stride), dest, False, False);
end;

procedure RasterToPlanar(const sour: TMRaster; const dest: TPlanarImage);
var
  w, h: Integer;
begin
  if (sour = nil) or (dest = nil) then
    Exit;
  w := sour.Width - (sour.Width and 1);
  h := sour.Height - (sour.Height and 1);
  if (w <> dest.Width) or (h <> dest.Height) then
    raise Core_Exception.CreateFmt('raster size %dx%d does not match picture %dx%d',
      [sour.Width, sour.Height, dest.Width, dest.Height]);
  RasterToYV12(sour, PByte(dest.Y.Data), PByte(dest.U.Data), PByte(dest.V.Data),
    Integer(dest.Width), Integer(dest.Height), Integer(dest.Y.Stride),
    Integer(dest.U.Stride), False, False);
end;

end.
