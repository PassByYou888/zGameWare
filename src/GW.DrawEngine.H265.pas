unit GW.DrawEngine.H265;
{ Software rasteriser sink that writes every flushed frame as an HEVC IDR
  picture. This is the H.265 counterpart of Z.DrawEngine.H264: the drawing API
  is identical because it derives from TDrawEngine_Raster, only the codec tail
  differs. The HEVC subset codes intra pictures only, so each flush is a
  self-contained access unit (VPS/SPS/PPS + IDR slice). }
{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Math,
  Z.Geometry3D, Z.ListEngine, Z.PascalStrings, Z.UPascalStrings, Z.Core,
  GW.DrawEngine, Z.UnicodeMixedLib, Z.Geometry2D, GW.MemoryRaster,
  GW.h265.Types, GW.h265.Encoder, GW.h265.Image_LIB;

type
  TDrawEngine_H265 = class(TDrawEngine_Raster)
  private
    FEnc        : TH265Encoder;
    FOut        : TCore_Stream;
    FOwnsOut    : Boolean;
    FPath       : string;
    FTotal      : Integer;
    FCount      : Integer;
    FPerSecond  : Single;
    FQp         : Integer;
    FSize       : Int64;
    FPlanar     : TPlanarImage;
    procedure   InitEngine(const w, h, totalframe: Integer; psf: Single;
      const QP: Integer; AOut: TCore_Stream; AOwnOut: Boolean;
      const FileName: string);
    procedure   EncodeMemory;
  public
    { w/h are rounded down to the CTB grid (16); totalframe and psf only drive
      the progress report and are stored in the container header here. }
    constructor Create(const w, h, totalframe: Integer; psf: Single;
      const QP: Integer; const FileName: string); overload;
    { Stream sink counterpart: all encoded access units are written to AStream.
      The caller keeps ownership of AStream unless AOwnStream is True. }
    constructor Create(const w, h, totalframe: Integer; psf: Single;
      const QP: Integer; AStream: TCore_Stream;
      AOwnStream: Boolean = False); overload;
    destructor  Destroy; override;
    procedure   Progress(deltaTime: Double);
    procedure   Flush; override;
    property    FrameCount: Integer read FCount;
    property    TotalFrames: Integer read FTotal;
    property    H265Size: Int64 read FSize;
    property    PerSecondFrame: Single read FPerSecond;
    property    Quantizer: Integer read FQp;
    property    OutputFile: string read FPath;
  end;

implementation

procedure TDrawEngine_H265.InitEngine(const w, h, totalframe: Integer;
  psf: Single; const QP: Integer; AOut: TCore_Stream; AOwnOut: Boolean;
  const FileName: string);
var
  NW, NH: Integer;
begin
  NW := w - (w mod 16);
  NH := h - (h mod 16);
  if (NW < 16) or (NH < 16) then
    raise Core_Exception.CreateFmt('canvas %dx%d is too small for the HEVC subset', [w, h]);
  if AOut = nil then
    raise Core_Exception.Create('output stream is nil');
  FTotal := totalframe;
  FCount := 0;
  FPerSecond := psf;
  FQp := QP;
  FSize := 0;
  FPath := FileName;
  FEnc := TH265Encoder.Create(NW, NH, QP);
  FPlanar := TPlanarImage.Create(NW, NH);
  FOut := AOut;
  FOwnsOut := AOwnOut;
  Memory.SetSize(NW, NH);
end;

constructor TDrawEngine_H265.Create(const w, h, totalframe: Integer; psf: Single;
  const QP: Integer; const FileName: string);
var
  fs: TCore_FileStream;
begin
  inherited Create;
  fs := TCore_FileStream.Create(FileName, fmCreate);
  try
    InitEngine(w, h, totalframe, psf, QP, fs, True, FileName);
  except
    fs.Free;
    inherited Destroy;
    raise;
  end;
end;

constructor TDrawEngine_H265.Create(const w, h, totalframe: Integer; psf: Single;
  const QP: Integer; AStream: TCore_Stream; AOwnStream: Boolean);
begin
  inherited Create;
  try
    InitEngine(w, h, totalframe, psf, QP, AStream, AOwnStream, '');
  except
    inherited Destroy;
    raise;
  end;
end;

destructor TDrawEngine_H265.Destroy;
begin
  if FOwnsOut then
    FreeAndNil(FOut)
  else
    FOut := nil;
  FOwnsOut := False;
  FreeAndNil(FPlanar);
  FreeAndNil(FEnc);
  inherited Destroy;
end;

procedure TDrawEngine_H265.Progress(deltaTime: Double);
begin
  Engine.Progress(1.0 / FPerSecond);
end;

procedure TDrawEngine_H265.EncodeMemory;
var
  data: TBytes;
begin
  if (FOut = nil) or (FEnc = nil) then
    Exit;
  RasterToPlanar(Memory, FPlanar);
  data := FEnc.EncodeIDR(FPlanar);
  if Length(data) > 0 then
  begin
    FOut.WriteBuffer(data[0], Length(data));
    Inc(FSize, Length(data));
  end;
  Inc(FCount);
end;

procedure TDrawEngine_H265.Flush;
begin
  inherited Flush;
  EncodeMemory;
end;

end.
