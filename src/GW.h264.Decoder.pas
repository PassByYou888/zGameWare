{ Convenience file reader around TH264Decoder.
  Decode() consumes the whole file eagerly, then exposes frames as TPlanarImage
  or TMRaster for UI code. Open() only records the path; no I/O happens until
  Decode(). Close() resets the decoder and releases decoded pictures. }
unit GW.h264.Decoder;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Z.Core, GW.MemoryRaster, GW.h264.Types, GW.h264.Image_LIB, GW.h264.dec.Decoder;

type
  TH264Reader = class(TCore_Object_Intermediate)
  private
    FDecoder: TH264Decoder;
    FFileName: string;
    FSourceStream: TCore_Stream;
    FOpen: Boolean;
    FError: string;
    function GetWidth: Int32;
    function GetHeight: Int32;
    function GetFrameRate: Double;
    function GetStats: TH264DecStats;
  public
    constructor Create;
    destructor Destroy; override;
    function Open(const FileName: string): Boolean;
    { Decodes an Annex-B elementary stream taken from an open TCore_Stream.
      The stream must stay alive until Decode() returns. }
    function OpenStream(const Stream: TCore_Stream): Boolean;
    function Decode: Boolean;
    function FrameCount: Int32;
    function FrameImage(const index: Int32): TPlanarImage;
    function ReadFrameRaster(const index: Int32; const raster: TMRaster): Boolean;
    procedure Close;
    property FileName: string read FFileName;
    property Error: string read FError;
    property Width: Int32 read GetWidth;
    property Height: Int32 read GetHeight;
    property FrameRate: Double read GetFrameRate;
    property Stats: TH264DecStats read GetStats;
    property Decoder: TH264Decoder read FDecoder;
  end;

implementation

constructor TH264Reader.Create;
begin
  inherited Create;
  FDecoder := TH264Decoder.Create;
  FFileName := '';
  FSourceStream := nil;
  FOpen := False;
  FError := '';
end;

destructor TH264Reader.Destroy;
begin
  FDecoder.Free;
  inherited Destroy;
end;

function TH264Reader.Open(const FileName: string): Boolean;
begin
  FSourceStream := nil;
  FFileName := FileName;
  FOpen := True;
  FError := '';
  Result := True;
end;

function TH264Reader.OpenStream(const Stream: TCore_Stream): Boolean;
begin
  if Stream = nil then
    begin
      FError := 'reader: nil stream';
      Result := False;
      Exit;
    end;
  FSourceStream := Stream;
  FFileName := '';
  FOpen := True;
  FError := '';
  Result := True;
end;

procedure TH264Reader.Close;
begin
  FDecoder.Free;
  FDecoder := TH264Decoder.Create;
  FFileName := '';
  FSourceStream := nil;
  FOpen := False;
  FError := '';
end;

function TH264Reader.Decode: Boolean;
begin
  Result := False;
  if not FOpen then
    begin
      FError := 'reader: no input source';
      Exit;
    end;
  if FSourceStream <> nil then
    begin
      if not FDecoder.DecodeStream(FSourceStream) then
        begin
          FError := FDecoder.Error;
          Exit;
        end;
    end
  else
    begin
      if not FDecoder.DecodeFile(FFileName) then
        begin
          FError := FDecoder.Error;
          Exit;
        end;
    end;
  Result := True;
end;

function TH264Reader.FrameCount: Int32;
begin
  Result := FDecoder.PictureCount;
end;

function TH264Reader.FrameImage(const index: Int32): TPlanarImage;
begin
  Result := FDecoder.Picture(index);
end;

function TH264Reader.ReadFrameRaster(const index: Int32; const raster: TMRaster): Boolean;
var
  img: TPlanarImage;
begin
  Result := False;
  img := FDecoder.Picture(index);
  if img = nil then
      Exit;
  img.SaveToRaster(raster);
  Result := True;
end;

function TH264Reader.GetWidth: Int32;
begin
  Result := FDecoder.OutputWidth;
end;

function TH264Reader.GetHeight: Int32;
begin
  Result := FDecoder.OutputHeight;
end;

function TH264Reader.GetFrameRate: Double;
begin
  Result := FDecoder.FrameRate;
end;

function TH264Reader.GetStats: TH264DecStats;
begin
  Result := FDecoder.Stats;
end;

end.
