{ Convenience H.264 writer facade.
  TH264Writer___ binds TEncodingParameters, TH264_Encoder___ and a Z.Core stream or
  file, converts TMRaster/Y4M frames to YV12 and stops after the configured
  frame count. Flush only pushes the I/O cache; it does not finalize the stream. }
unit GW.h264;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib, GW.MemoryRaster,
  GW.h264.Image_LIB, GW.h264.Types, GW.h264.Encoder, GW.h264.Parameters, GW.h264.Y4M;

type
  TH264Writer___ = class(TCore_Object_Intermediate)
  private
    IOHandle: TIOHnd;
    FFrameCount: uint32_t;
    img: TPlanarImage;
    Param: TEncodingParameters;
    Encoder: TH264_Encoder___;
    buffer: PByte;
  public
    constructor Create(const w, h, totalframe: int32_t; psf: Single; const FileName: TPascalString); overload;
    constructor Create(const w, h, totalframe: int32_t; psf: Single; const stream: TCore_Stream); overload;

    destructor Destroy; override;

    procedure WriteFrame(raster: TMRaster);
    procedure WriteY4M(r: TY4MReader);
    procedure Flush;

    property FrameCount: uint32_t read FFrameCount;
    function H264Size: Int64_t;
    function width: uint16_t;
    function height: uint16_t;
    function PerSecondFrame: Single;
  end;

implementation

constructor TH264Writer___.Create(const w, h, totalframe: int32_t; psf: Single; const FileName: TPascalString);
begin
  inherited Create;
  umlFileCreate(FileName, IOHandle);
  FFrameCount := 0;
  img := TPlanarImage.Create(w, h);
  Param := TEncodingParameters.Create;
  Param.SetStreamParams(w, h, totalframe, psf);
  Param.AnalysisLevel := 2;
  Encoder := TH264_Encoder___.Create(Param);
  buffer := GetMemory(w * h * 4);
end;

constructor TH264Writer___.Create(const w, h, totalframe: int32_t; psf: Single; const stream: TCore_Stream);
begin
  inherited Create;
  umlFileCreateAsStream(stream, IOHandle);
  FFrameCount := 0;
  img := TPlanarImage.Create(w, h);
  Param := TEncodingParameters.Create;
  Param.SetStreamParams(w, h, totalframe, psf);
  Param.AnalysisLevel := 2;
  Encoder := TH264_Encoder___.Create(Param);
  buffer := GetMemory(w * h * 4);
end;

destructor TH264Writer___.Destroy;
begin
  FreeMemory(buffer);
  DisposeObject(Param);
  DisposeObject(Encoder);
  DisposeObject(img);
  umlFileClose(IOHandle);
  inherited Destroy;
end;

procedure TH264Writer___.WriteFrame(raster: TMRaster);
var
  oSiz: uint32_t;
begin
  if FFrameCount >= Param.FrameCount then
      Exit;
  img.LoadFromRaster(raster);
  Encoder.EncodeFrame(img, buffer, oSiz);
  umlFileWrite(IOHandle, oSiz, buffer^);
  inc(FFrameCount);
end;

procedure TH264Writer___.WriteY4M(r: TY4MReader);
var
  i: int32_t;
  p_img: TPlanarImage;
  raster: TMRaster;
begin
  raster := TMRaster.Create;
  r.SeekFirstFrame;
  for i := r.CurrentFrame to r.FrameCount - 1 do
    begin
      p_img := r.ReadFrame;
      p_img.SaveToRaster(raster);
      WriteFrame(raster);
    end;
  DisposeObject(raster);
end;

procedure TH264Writer___.Flush;
begin
  umlFileFlushWriteCache(IOHandle);
end;

function TH264Writer___.H264Size: Int64_t;
begin
  Result := umlFileSize(IOHandle);
end;

function TH264Writer___.width: uint16_t;
begin
  Result := Param.FrameWidth;
end;

function TH264Writer___.height: uint16_t;
begin
  Result := Param.FrameHeight;
end;

function TH264Writer___.PerSecondFrame: Single;
begin
  Result := Param.FrameRate;
end;

end.
