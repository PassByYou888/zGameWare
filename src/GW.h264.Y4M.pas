{ Y4M (YUV4MPEG2) reader and writer for 4:2:0 test material.
  Parses the stream header, exposes frame count/rate and reads frames as
  TPlanarImage; the writer emits a fixed header followed by YV12 frame payloads.
  This unit is test I/O only and does not perform H.264 coding. }
unit GW.h264.Y4M;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib, GW.MemoryRaster, GW.h264.Image_LIB, GW.h264.Types;

type
  TY4MReader = class(TCore_Object_Intermediate)
  private
    FWidth, FHeight: uint16_t;
    FFrameCount: uint32_t;
    FCurrentFrame: uint32_t;
    FFrameRate: Single;
    ioHandle: TIOHnd;
    FStartPos: Int64_t;
    FFileHeaderSize: Word;
    FFrameSize: uint32_t;
    FImage: TPlanarImage;
    procedure ParseHeader;
  public
    constructor CreateOnFile(const FileName: TPascalString);
    constructor CreateOnStream(const stream: TCore_Stream; const autoFreeSteam: Boolean);
    destructor Destroy; override;

    procedure SeekFirstFrame;
    function ReadFrame: TPlanarImage; overload;
    function ReadFrame(frameIndex: uint32_t): TPlanarImage; overload;
    property Image: TPlanarImage read FImage;

    property width: uint16_t read FWidth;
    property height: uint16_t read FHeight;
    property FrameCount: uint32_t read FFrameCount;
    property CurrentFrame: uint32_t read FCurrentFrame;
    property FrameRate: Single read FFrameRate;
  end;

  TY4MWriter = class(TCore_Object_Intermediate)
  private
    ioHandle: TIOHnd;
    FPerSecondFrame: uint16_t;
    FFrameCount: uint32_t;
    FImage: TPlanarImage;
  public
    (*
      w: frame FWidth
      h: frame FHeight
      PSF: per second frame
      filename: output filename
    *)
    constructor CreateOnFile(const w, h, PSF: uint16_t; const FileName: TPascalString);

    (*
      w: frame FWidth
      h: frame FHeight
      PSF: per second frame
      stream: output stream
    *)
    constructor CreateOnStream(const w, h, PSF: uint16_t; const stream: TCore_Stream);

    destructor Destroy; override;

    procedure WriteFrame(raster: TMRaster);
    procedure Flush;
    property PerSecondFrame: uint16_t read FPerSecondFrame;
    property FrameCount: uint32_t read FFrameCount;
    function Y4MSize: Int64_t;
  end;

implementation

type
  TY4MToken = array [0 .. 8] of uint8_t;
  TFRAME_MAGIC = array [0 .. 5] of uint8_t;

var
  Y4M_Token: TY4MToken = ($59, $55, $56, $34, $4D, $50, $45, $47, $32);
  FRAME_MAGIC: TFRAME_MAGIC = ($46, $52, $41, $4D, $45, $0A);
  FRAME_MAGIC_SIZE: int32_t = 6;

procedure TY4MReader.ParseHeader;
var
  i, Num, DENOM: Integer;
  c, param_c: uint8_t;
  token: TY4MToken;
  s: TPascalString;
begin
  umlBlockRead(ioHandle, token[0], 9);

  if not CompareMemory(@token[0], @Y4M_Token[0], 9) then
      RaiseInfo('Not a Z.h264.Y4M format');

  umlBlockRead(ioHandle, c, 1);

  repeat
    umlBlockRead(ioHandle, param_c, 1);
    s := '';
    umlBlockRead(ioHandle, c, 1);
    repeat
      s.Append(SystemChar(c));
      umlBlockRead(ioHandle, c, 1);
    until (c = 10) or (c = 32);
    case param_c of
      Ord('W'):
        FWidth := umlStrToInt(s);
      Ord('H'):
        FHeight := umlStrToInt(s);
      Ord('F'):
        begin
          Num := umlStrToInt(umlGetFirstStr(s, ':'));
          DENOM := umlStrToInt(umlGetLastStr(s, ':'));
          FFrameRate := Num / DENOM;
        end;
    end;
  until c = 10;

  FFileHeaderSize := umlFilePOS(ioHandle);
end;

constructor TY4MReader.CreateOnFile(const FileName: TPascalString);
begin
  inherited Create;
  FFrameCount := 0;
  FCurrentFrame := 0;

  umlFileOpen(FileName, ioHandle, True);
  ParseHeader;

  FFrameSize := FWidth * FHeight + (FWidth * FHeight div 2);
  FFrameCount := (umlFileSize(ioHandle) - FFileHeaderSize) div (FRAME_MAGIC_SIZE + Int64(FFrameSize));

  FStartPos := umlFileGetPOS(ioHandle);
  FImage := TPlanarImage.Create(FWidth, FHeight);
end;

constructor TY4MReader.CreateOnStream(const stream: TCore_Stream; const autoFreeSteam: Boolean);
begin
  inherited Create;
  FFrameCount := 0;
  FCurrentFrame := 0;

  umlFileOpenAsStream('stream', stream, ioHandle, True);
  ioHandle.AutoFree := autoFreeSteam;
  ParseHeader;

  FFrameSize := FWidth * FHeight + (FWidth * FHeight div 2);
  FFrameCount := (umlFileSize(ioHandle) - FFileHeaderSize) div (FRAME_MAGIC_SIZE + Int64(FFrameSize));

  FStartPos := umlFileGetPOS(ioHandle);
  FImage := TPlanarImage.Create(FWidth, FHeight);
end;

destructor TY4MReader.Destroy;
begin
  DisposeObject(FImage);
  umlFileClose(ioHandle);
  inherited Destroy;
end;

procedure TY4MReader.SeekFirstFrame;
begin
  umlFileSeek(ioHandle, FStartPos);
  FCurrentFrame := 0;
end;

function TY4MReader.ReadFrame: TPlanarImage;
var
  magic: TFRAME_MAGIC;
begin
  umlBlockRead(ioHandle, magic[0], FRAME_MAGIC_SIZE);
  if not CompareMemory(@magic[0], @FRAME_MAGIC[0], FRAME_MAGIC_SIZE) then
      RaiseInfo('Not a Z.h264.Y4M Frame');
  umlBlockRead(ioHandle, FImage.plane[0]^, FFrameSize);
  inc(FCurrentFrame);
  FImage.frame_num := FCurrentFrame;
  Result := FImage;
end;

function TY4MReader.ReadFrame(frameIndex: uint32_t): TPlanarImage;
var
  FP: Int64_t;
  magic: TFRAME_MAGIC;
begin
  Result := FImage;
  if frameIndex >= FFrameCount then
      Exit;
  if FCurrentFrame = frameIndex then
      Exit;

  FCurrentFrame := frameIndex;
  FP := FStartPos + frameIndex * (FFrameSize + FRAME_MAGIC_SIZE);
  umlFileSeek(ioHandle, FP);

  umlBlockRead(ioHandle, magic[0], FRAME_MAGIC_SIZE);
  if not CompareMemory(@magic[0], @FRAME_MAGIC[0], FRAME_MAGIC_SIZE) then
      RaiseInfo('Not a Z.h264.Y4M Frame');
  umlBlockRead(ioHandle, FImage.plane[0]^, FFrameSize);
  FImage.frame_num := FCurrentFrame;
  Result := FImage;
end;

constructor TY4MWriter.CreateOnFile(const w, h, PSF: uint16_t; const FileName: TPascalString);
var
  s: TPascalString;
  b: TBytes;
begin
  inherited Create;
  s := PFormat('YUV4MPEG2 W%d H%d F%d:1 Ip A0:0' + #10, [w, h, PSF]);
  s.FastGetBytes(b);

  umlFileCreate(FileName, ioHandle);
  umlBlockWrite(ioHandle, b[0], length(b));

  SetLength(b, 0);
  s := '';

  FPerSecondFrame := PSF;
  FFrameCount := 0;
  FImage := TPlanarImage.Create(w, h);
end;

constructor TY4MWriter.CreateOnStream(const w, h, PSF: uint16_t; const stream: TCore_Stream);
var
  s: TPascalString;
  b: TBytes;
begin
  inherited Create;
  s := PFormat('YUV4MPEG2 W%d H%d F%d:1 Ip A0:0' + #10, [w, h, PSF]);
  s.FastGetBytes(b);

  umlFileCreateAsStream('stream', stream, ioHandle);
  umlBlockWrite(ioHandle, b[0], length(b));

  SetLength(b, 0);
  s := '';

  FPerSecondFrame := PSF;
  FFrameCount := 0;
  FImage := TPlanarImage.Create(w, h);
end;

destructor TY4MWriter.Destroy;
begin
  DisposeObject(FImage);
  umlFileClose(ioHandle);
  inherited Destroy;
end;

procedure TY4MWriter.WriteFrame(raster: TMRaster);
var
  FrameSize: int32_t;
begin
  umlBlockWrite(ioHandle, FRAME_MAGIC[0], FRAME_MAGIC_SIZE);
  FrameSize := FImage.width * FImage.height + (FImage.width * FImage.height div 2);
  FImage.LoadFromRaster(raster);
  umlBlockWrite(ioHandle, FImage.plane[0]^, FrameSize);
  inc(FFrameCount);
end;

procedure TY4MWriter.Flush;
begin
  umlFileFlushWriteCache(ioHandle);
end;

function TY4MWriter.Y4MSize: Int64_t;
begin
  Result := umlFileSize(ioHandle);
end;

end.
