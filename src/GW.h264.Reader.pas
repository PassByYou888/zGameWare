{ Standalone H.264 Annex-B elementary stream reader.
  The public API mirrors TFFMPEG_Reader from Z.FFMPEG.Reader so callers can
  swap a libav-backed reader for this pure-Pascal one with minimal changes:

    Reader := TH264_Reader.Create(FileName);
    try
      while Reader.ReadFrame(Raster, True) do
        ...
    finally
      Reader.Free;
    end;

  Design:
  - At OpenVideo the elementary stream is loaded into memory and scanned once
    for Annex-B NAL units. NAL units are grouped into access units (one coded
    picture each) with the H.264 access-unit boundary rules; every IDR slice
    marks a seekable key frame. The first SPS yields the display geometry and
    the VUI frame rate.
  - Decoding uses the existing pure-Pascal TH264Decoder. Each call feeds one
    access unit with DecodeBuffer(), takes the produced picture out of the
    decoder (TakePicture) and frees the decoder's picture list right away, so
    memory use is bounded by one frame plus the reference frames of the
    decoder, not by the length of the stream.
  - Seek/SeekFrame restart a fresh decoder at the nearest IDR frame, decode the
    pre-roll frames without rasterizing them and keep the target frame pending
    for the next NextFrame/ReadFrame call, exactly like TFFMPEG_Reader.Seek. }
unit GW.h264.Reader;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Math,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib, Z.Status, Z.MemoryStream,
  Z.Geometry2D, GW.MemoryRaster,
  GW.h264.Types, GW.h264.Common, GW.h264.dec.BitStream, GW.h264.dec.Params,
  GW.h264.dec.Decoder, GW.h264.Image_LIB;

type
  { One indexed access unit (one coded picture) of the elementary stream. }
  TH264FrameEntry = record
    { Byte offset of the access unit inside the loaded stream buffer. The range
      begins at the start code of the first NAL unit and ends where the next
      access unit starts. }
    Offset: Int64;
    Size: Int32;
    { True when the access unit contains an IDR slice (NAL unit type 5). Only
      those frames are independent decoding starting points for SeekFrame. }
    IsKey: Boolean;
  end;

  TH264_Reader = class(TCore_Object_Intermediate)
  private
    FVideoSource: TPascalString;
    FData: TMS64;
    FFrames: array of TH264FrameEntry;
    FFrameCount: Int64;
    FKeyCount: Int64;
    FOpened: Boolean;
    FLastError: SystemString;
    FDecodeFailed: Boolean;
    { Stream properties parsed from the first SPS. }
    FStreamWidth, FStreamHeight: Int32;
    FStreamPSF: Double;
    FPSFValid: Boolean;
    { Output raster geometry after ResetFit. }
    { Decoding state. }
    FDecoder: TH264Decoder;
    FDecoderLoopFilter: Boolean;
    FDecoderDeblockMode: Int32;
    FDecoderThreadCount: Int32;
    FNextDecodeIndex: Int64;
    FPendingImage: TPlanarImage;
    FPendingIndex: Int64;
    FCurrentImage: TPlanarImage;
    FNativeRaster: TMRaster;
    FOutRaster: TMRaster;
    function FindStartCode(const p: uint8_p; const startPos, total: Int64;
      out scPos, scLen: Int64): Boolean;
    procedure AddFrameEntry(const offset: Int64; const size: Int32; const isKey: Boolean);
    function ParseSPS(const nalStart, nalEnd: Int64): Boolean;
    procedure BuildIndex;
    procedure ResetDecoderState;
    function GetDecoderMultithreadEnabled: Boolean;
    procedure SetDecoderMultithreadEnabled(const Value: Boolean);
    procedure ReplaceCurrentImage(img: TPlanarImage);
    function DecodeOneAU(const index: Int64; out img: TPlanarImage): Boolean;
    function BuildRaster(out r: TMRaster): Boolean;
    function Get_Decoded_Raster: TMRaster;
  public
    Prefix_info: SystemString;
    { Presentation time of the current frame in seconds. }
    Current: Double;
    { Zero-based index of the current frame; -1 before the first frame. }
    Current_Frame: Int64;
    { Output raster geometry (native stream size, or the fitted size set by
      ResetFit). }
    Width, Height: Integer;
    { Cumulative size of every decoded picture handed to the caller, in bytes. }
    Decoded_Memory_Size: Int64;

    property VideoSource: TPascalString read FVideoSource;
    property Opened: Boolean read FOpened;
    property LastError: SystemString read FLastError;
    { Native coded picture size from the active SPS (before ResetFit scaling). }
    property StreamWidth: Int32 read FStreamWidth;
    property StreamHeight: Int32 read FStreamHeight;
    { True when the stream SPS carried a valid VUI timing block. When False the
      reader reports the 25 fps fallback. }
    property PSF_From_Stream: Boolean read FPSFValid;
    { YV12 planes of the frame most recently returned by NextFrame/ReadFrame;
      nil before the first frame. }
    property Decoded_Image: TPlanarImage read FCurrentImage;
    { BGRA conversion of Decoded_Image at native stream size. }
    property Decoded_Raster: TMRaster read Get_Decoded_Raster;
    property KeyFrameCount: Int64 read FKeyCount;
    { Decoder tuning. Applied when the decoder state is rebuilt (next
      Seek/SeekFrame call or reopening the stream). }
    { Master switch for the in-loop deblocking filter. Default True. }
    property DecoderLoopFilterEnabled: Boolean read FDecoderLoopFilter write FDecoderLoopFilter;
    { Deblocking granularity: 0=off (skip deblocking), 1=macroblock by
      macroblock, 2/3=macroblock row by macroblock row. Default 3. }
    property DecoderDeblockMode: Int32 read FDecoderDeblockMode write FDecoderDeblockMode;
    { Decoder worker thread count (1..64). Default 1 = original single-threaded
      decode. Applied when decoder state is rebuilt (next Seek/SeekFrame call or
      reopening the stream). }
    property DecoderThreadCount: Int32 read FDecoderThreadCount write FDecoderThreadCount;
    { Convenience Boolean switch for DecoderThreadCount: True enables
      multithreaded decoding (uses 2 threads when DecoderThreadCount was <= 1,
      keeps a larger count), False returns to single-threaded (count = 1). }
    property DecoderMultithreadEnabled: Boolean read GetDecoderMultithreadEnabled write SetDecoderMultithreadEnabled;

    constructor Create(const VideoSource_: TPascalString); overload;
    constructor Create(const Prefix_Info_, VideoSource_: TPascalString); overload;
    { Opens an Annex-B elementary stream from an already open, seekable
      TCore_Stream. SourceName_ is used only in error and status messages. }
    constructor CreateFromStream(const Stream: TCore_Stream;
      const SourceName_: TPascalString); overload;
    destructor Destroy; override;

    procedure OpenVideo(const VideoSource_: TPascalString);
    procedure OpenStream(const Stream: TCore_Stream;
      const SourceName_: TPascalString);
    procedure CloseVideo;

    { Fit the output raster into NewWidth x NewHeight while keeping the aspect
      ratio (same meaning as TFFMPEG_Reader.ResetFit). Zero or negative values
      return the output geometry to the native stream size. }
    procedure ResetFit(NewWidth, NewHeight: integer);

    { Advance to the next frame without rasterizing it. }
    function NextFrame(): Boolean;
    { Advance to the next frame and render it into primary_output. With
      RasterizationCopy_ = True the caller's raster owns its pixels; with False
      it becomes a zero-copy view of the reader's internal output buffer that
      stays valid until the next ReadFrame/NextFrame call. primary_output may
      be nil. Mirrors TFFMPEG_Reader.ReadFrame(primary_output, RasterizationCopy_). }
    function ReadFrame(primary_output: TMRaster; RasterizationCopy_: Boolean): Boolean;

    { Seek to the first frame at or after the given time in seconds. The target
      frame is decoded during the call and returned by the next read call. }
    procedure Seek(second: Double);
    { Seek to an exact frame index (0 .. CurrentStream_Total_Frame - 1). }
    procedure SeekFrame(const index: Int64);

    { Duration in seconds: frame count / PSF. }
    function Total: Double;
    function CurrentStream_Total_Frame: int64;
    function CurrentStream_PerSecond_Frame(): Double;
    function CurrentStream_PerSecond_FrameRound(): integer;
    function Frame_Is_KeyFrame(const index: Int64): Boolean;

    property PSF: Double read CurrentStream_PerSecond_Frame;
    property PSFRound: integer read CurrentStream_PerSecond_FrameRound;
    property RoundPSF: integer read CurrentStream_PerSecond_FrameRound;
    property PSF_I: integer read CurrentStream_PerSecond_FrameRound;
  end;

implementation

constructor TH264_Reader.Create(const VideoSource_: TPascalString);
begin
  inherited Create;
  Prefix_info := '';
  Current := 0;
  Current_Frame := -1;
  Width := 0;
  Height := 0;
  Decoded_Memory_Size := 0;
  FVideoSource := '';
  FFrameCount := 0;
  FKeyCount := 0;
  FOpened := False;
  FLastError := '';
  FDecodeFailed := False;
  FStreamWidth := 0;
  FStreamHeight := 0;
  FStreamPSF := 25.0;
  FPSFValid := False;
  Width := 0;
  Height := 0;
  FNextDecodeIndex := 0;
  FPendingIndex := -1;
  FDecoderLoopFilter := True;
  FDecoderDeblockMode := 3;
  FDecoderThreadCount := 1;
  OpenVideo(VideoSource_);
end;

constructor TH264_Reader.Create(const Prefix_Info_, VideoSource_: TPascalString);
begin
  inherited Create;
  Prefix_info := Prefix_Info_;
  Current := 0;
  Current_Frame := -1;
  Width := 0;
  Height := 0;
  Decoded_Memory_Size := 0;
  FVideoSource := '';
  FFrameCount := 0;
  FKeyCount := 0;
  FOpened := False;
  FLastError := '';
  FDecodeFailed := False;
  FStreamWidth := 0;
  FStreamHeight := 0;
  FStreamPSF := 25.0;
  FPSFValid := False;
  Width := 0;
  Height := 0;
  FNextDecodeIndex := 0;
  FPendingIndex := -1;
  FDecoderLoopFilter := True;
  FDecoderDeblockMode := 3;
  FDecoderThreadCount := 1;
  OpenVideo(VideoSource_);
end;

destructor TH264_Reader.Destroy;
begin
  CloseVideo;
  inherited Destroy;
end;

{ Locate the next Annex-B start code (00 00 01 or 00 00 00 01) at or after
  startPos. Matches the scanning rules of TH264NALSplitter: a longer run of
  leading zero bytes resolves to the last four-byte start code, the extra zero
  bytes belong to the previous NAL unit and are stripped as trailing zeros. }
function TH264_Reader.FindStartCode(const p: uint8_p; const startPos, total: Int64;
  out scPos, scLen: Int64): Boolean;
var
  i: Int64;
begin
  Result := False;
  scPos := -1;
  scLen := 0;
  i := startPos;
  while i + 2 < total do
    begin
      if (p[i] = 0) and (p[i + 1] = 0) then
        begin
          if (i + 3 < total) and (p[i + 2] = 0) and (p[i + 3] = 1) then
            begin
              scPos := i;
              scLen := 4;
              Exit(True);
            end
          else if p[i + 2] = 1 then
            begin
              scPos := i;
              scLen := 3;
              Exit(True);
            end;
        end;
      inc(i);
    end;
end;

procedure TH264_Reader.AddFrameEntry(const offset: Int64; const size: Int32; const isKey: Boolean);
var
  cap: Int64;
begin
  if FFrameCount >= Length(FFrames) then
    begin
      cap := Length(FFrames);
      if cap < 64 then
          cap := 64
      else
          cap := cap * 2;
      SetLength(FFrames, cap);
    end;
  FFrames[FFrameCount].Offset := offset;
  FFrames[FFrameCount].Size := size;
  FFrames[FFrameCount].IsKey := isKey;
  inc(FFrameCount);
  if isKey then
      inc(FKeyCount);
end;

{ Parse one complete SPS NAL unit (start code + NAL header + RBSP) through the
  same splitter/parser pair the decoder uses, so emulation-prevention bytes are
  removed identically. Records the display geometry and VUI frame rate. }
function TH264_Reader.ParseSPS(const nalStart, nalEnd: Int64): Boolean;
var
  p: uint8_p;
  splitter: TH264NALSplitter;
  br: TH264RBSPBitReader;
  sps: TH264SPS;
begin
  Result := False;
  p := uint8_p(FData.Memory);
  splitter := TH264NALSplitter.Create;
  try
    splitter.Attach(p + nalStart, Int32(nalEnd - nalStart));
    if not splitter.Next then
        Exit;
    if splitter.Current.unit_type <> NAL_TYPE_SPS then
        Exit;
    br.Attach(splitter.Current.data, splitter.Current.size);
    if not dec_parse_sps(br, sps) then
        Exit;
    if not sps.valid then
        Exit;
    if (sps.display_width <= 0) or (sps.display_height <= 0) then
        Exit;
    FStreamWidth := sps.display_width;
    FStreamHeight := sps.display_height;
    if sps.vui_valid and (sps.vui_num_units_in_tick > 0) and (sps.vui_time_scale > 0) then
      begin
        FStreamPSF := sps.vui_time_scale / (2.0 * sps.vui_num_units_in_tick);
        FPSFValid := True;
      end
    else
      begin
        FStreamPSF := 25.0;
        FPSFValid := False;
      end;
    Result := True;
  finally
    splitter.Free;
  end;
end;

{ Scan the loaded stream once and turn the Annex-B NAL units into access unit
  ranges. Boundary rule (H.264 7.4.1.2.3): a new access unit starts at the first
  non-VCL NAL unit that follows a VCL NAL unit, or at the first VCL NAL unit
  whose first_mb_in_slice is 0 when the current access unit already contains a
  VCL NAL unit. first_mb_in_slice is ue(v) at the first bit of the slice RBSP,
  so value 0 is exactly the top bit of the first payload byte (1). }
procedure TH264_Reader.BuildIndex;
var
  p: uint8_p;
  total, scPos, scLen, nextSC, nextLen, payloadStart, payloadEnd, auStart: Int64;
  hasNext, haveVCL, isVCL, firstMbZero, auKey: Boolean;
  nalType: integer;
  entrySize: Int64;
begin
  FFrames := nil;
  FFrameCount := 0;
  FKeyCount := 0;
  FStreamWidth := 0;
  FStreamHeight := 0;
  FStreamPSF := 25.0;
  FPSFValid := False;
  p := uint8_p(FData.Memory);
  total := FData.Size;
  if not FindStartCode(p, 0, total, scPos, scLen) then
    begin
      FLastError := 'no Annex-B start code found';
      Exit;
    end;
  auStart := scPos;
  haveVCL := False;
  auKey := False;
  repeat
    payloadStart := scPos + scLen;
    hasNext := FindStartCode(p, payloadStart, total, nextSC, nextLen);
    if hasNext then
        payloadEnd := nextSC
    else
        payloadEnd := total;
    { Trailing zero bytes belong to the start code prefix of the next NAL unit
      (or to trailing_zero_8bits at the end of the stream), not to this NAL. }
    while (payloadEnd > payloadStart) and (p[payloadEnd - 1] = 0) do
        dec(payloadEnd);
    if payloadEnd > payloadStart then
      begin
        nalType := p[payloadStart] and $1F;
        isVCL := (nalType >= 1) and (nalType <= 5);
        firstMbZero := isVCL and (payloadEnd - payloadStart >= 2) and
          ((p[payloadStart + 1] and $80) <> 0);
        if haveVCL and ((not isVCL) or firstMbZero) then
          begin
            entrySize := scPos - auStart;
            if entrySize > 0 then
                AddFrameEntry(auStart, Int32(entrySize), auKey);
            auStart := scPos;
            haveVCL := False;
            auKey := False;
          end;
        if isVCL then
          begin
            haveVCL := True;
            if nalType = 5 then
                auKey := True;
          end
        else if (nalType = NAL_TYPE_SPS) and (FStreamWidth <= 0) then
            ParseSPS(scPos, payloadEnd);
      end;
    if not hasNext then
        Break;
    scPos := nextSC;
    scLen := nextLen;
  until False;
  if haveVCL then
    begin
      entrySize := total - auStart;
      if entrySize > 0 then
          AddFrameEntry(auStart, Int32(entrySize), auKey);
    end;
  if (FStreamWidth <= 0) or (FStreamHeight <= 0) then
    begin
      if FLastError = '' then
          FLastError := 'no valid SPS found in stream';
    end;
end;

procedure TH264_Reader.OpenStream(const Stream: TCore_Stream;
  const SourceName_: TPascalString);
begin
  CloseVideo;
  FVideoSource := SourceName_;
  FLastError := '';
  if Stream = nil then
    begin
      FLastError := 'stream is nil';
      DoStatus('%sH264 reader: %s', [Prefix_info, FLastError]);
      Exit;
    end;
  try
    FData := TMS64.Create;
    Stream.Position := 0;
    FData.LoadFromStream(Stream);
    if FData.Size < 8 then
      begin
        FLastError := 'stream is too small: ' + FVideoSource.Text;
        DoStatus('%sH264 reader: %s', [Prefix_info, FLastError]);
        CloseVideo;
        Exit;
      end;
    BuildIndex;
    if FLastError <> '' then
      begin
        DoStatus('%sH264 reader: %s', [Prefix_info, FLastError]);
        CloseVideo;
        Exit;
      end;
    if FFrameCount <= 0 then
      begin
        FLastError := 'no H.264 access units found';
        DoStatus('%sH264 reader: %s', [Prefix_info, FLastError]);
        CloseVideo;
        Exit;
      end;
    if (FStreamWidth <= 0) or (FStreamHeight <= 0) then
      begin
        FLastError := 'no valid SPS found in stream';
        DoStatus('%sH264 reader: %s', [Prefix_info, FLastError]);
        CloseVideo;
        Exit;
      end;
    Width := FStreamWidth;
    Height := FStreamHeight;
    ResetDecoderState;
    FOpened := True;
  except
    on e: Core_Exception do
      begin
        FLastError := e.Message;
        DoStatus('%sH264 reader: open failed: %s', [Prefix_info, e.Message]);
        CloseVideo;
      end;
  end;
end;

procedure TH264_Reader.OpenVideo(const VideoSource_: TPascalString);
var
  fs: TCore_FileStream;
begin
  CloseVideo;
  FVideoSource := VideoSource_;
  FLastError := '';
  if not FileExists(FVideoSource.Text) then
    begin
      FLastError := 'file not found: ' + FVideoSource.Text;
      DoStatus('%sH264 reader: %s', [Prefix_info, FLastError]);
      Exit;
    end;
  try
    fs := TCore_FileStream.Create(FVideoSource.Text, fmOpenRead or fmShareDenyNone);
    try
      OpenStream(fs, VideoSource_);
    finally
      fs.Free;
    end;
  except
    on e: Core_Exception do
      begin
        FLastError := e.Message;
        DoStatus('%sH264 reader: open failed: %s', [Prefix_info, e.Message]);
        CloseVideo;
      end;
  end;
end;

constructor TH264_Reader.CreateFromStream(const Stream: TCore_Stream;
  const SourceName_: TPascalString);
begin
  inherited Create;
  Prefix_info := '';
  Current := 0;
  Current_Frame := -1;
  Width := 0;
  Height := 0;
  Decoded_Memory_Size := 0;
  FVideoSource := '';
  FFrameCount := 0;
  FKeyCount := 0;
  FOpened := False;
  FLastError := '';
  FDecodeFailed := False;
  FStreamWidth := 0;
  FStreamHeight := 0;
  FStreamPSF := 25.0;
  FPSFValid := False;
  FNextDecodeIndex := 0;
  FPendingIndex := -1;
  FDecoderLoopFilter := True;
  FDecoderDeblockMode := 3;
  FDecoderThreadCount := 1;
  OpenStream(Stream, SourceName_);
end;

procedure TH264_Reader.CloseVideo;
begin
  DisposeObject(FDecoder);
  FDecoder := nil;
  DisposeObject(FPendingImage);
  FPendingImage := nil;
  DisposeObject(FCurrentImage);
  FCurrentImage := nil;
  DisposeObject(FNativeRaster);
  FNativeRaster := nil;
  DisposeObject(FOutRaster);
  FOutRaster := nil;
  DisposeObject(FData);
  FData := nil;
  FFrames := nil;
  FFrameCount := 0;
  FKeyCount := 0;
  FOpened := False;
  FDecodeFailed := False;
  FNextDecodeIndex := 0;
  FPendingIndex := -1;
  FStreamWidth := 0;
  FStreamHeight := 0;
  FStreamPSF := 25.0;
  FPSFValid := False;
  Width := 0;
  Height := 0;
  Current := 0;
  Current_Frame := -1;
  Decoded_Memory_Size := 0;
end;

function TH264_Reader.GetDecoderMultithreadEnabled: Boolean;
begin
  Result := FDecoderThreadCount > 1;
end;

procedure TH264_Reader.SetDecoderMultithreadEnabled(const Value: Boolean);
begin
  if Value then
    begin
      if FDecoderThreadCount < 2 then
          FDecoderThreadCount := 2;
    end
  else
      FDecoderThreadCount := 1;
end;

procedure TH264_Reader.ResetDecoderState;
begin
  DisposeObject(FDecoder);
  FDecoder := TH264Decoder.Create;
  FDecoder.LoopFilterEnable := FDecoderLoopFilter;
  FDecoder.DeblockMode := FDecoderDeblockMode;
  FDecoder.ThreadCount := FDecoderThreadCount;
  DisposeObject(FPendingImage);
  FPendingImage := nil;
  FPendingIndex := -1;
  FNextDecodeIndex := 0;
  FDecodeFailed := False;
end;

procedure TH264_Reader.ReplaceCurrentImage(img: TPlanarImage);
begin
  if img = FCurrentImage then
      Exit;
  DisposeObject(FCurrentImage);
  FCurrentImage := img;
end;

{ Decode one access unit. An access unit that carries no slice (for example a
  stray parameter-set group) returns True with img = nil so the caller can move
  on without treating it as an error. }
function TH264_Reader.DecodeOneAU(const index: Int64; out img: TPlanarImage): Boolean;
var
  context: string;
  p: uint8_p;
  entry: TH264FrameEntry;
begin
  img := nil;
  Result := False;
  if (index < 0) or (index >= FFrameCount) then
      Exit;
  if FDecoder = nil then
    begin
      FLastError := 'decoder is not available';
      Exit;
    end;
  entry := FFrames[index];
  if entry.Size <= 0 then
      Exit(True);
  p := uint8_p(FData.Memory) + entry.Offset;
  if not FDecoder.DecodeBuffer(p, entry.Size) then
    begin
      FLastError := Format('H.264 decode error at frame %d: %s', [index, FDecoder.Error]);
      FDecodeFailed := True;
      context := Prefix_info + FLastError;
      DoStatus('%s', [context]);
      Exit;
    end;
  if FDecoder.PictureCount > 0 then
    begin
      { Feed one access unit per call, so the newest picture is the one this
        access unit completed. Older entries (if any) are released below. }
      img := FDecoder.TakePicture(FDecoder.PictureCount - 1);
      FDecoder.ReleasePictures;
      if img <> nil then
          inc(Decoded_Memory_Size, Int64(img.width) * Int64(img.height) * 3 div 2);
    end;
  Result := True;
end;

function TH264_Reader.NextFrame: Boolean;
var
  img: TPlanarImage;
  idx: Int64;
begin
  Result := False;
  if (not FOpened) or FDecodeFailed then
      Exit;
  { A frame prepared by Seek/SeekFrame is handed out first, exactly once. }
  if FPendingImage <> nil then
    begin
      ReplaceCurrentImage(FPendingImage);
      FPendingImage := nil;
      Current_Frame := FPendingIndex;
      FPendingIndex := -1;
      if FStreamPSF > 0 then
          Current := Current_Frame / FStreamPSF
      else
          Current := 0;
      Result := True;
      Exit;
    end;
  while FNextDecodeIndex < FFrameCount do
    begin
      idx := FNextDecodeIndex;
      if not DecodeOneAU(idx, img) then
          Exit;
      inc(FNextDecodeIndex);
      if img <> nil then
        begin
          ReplaceCurrentImage(img);
          Current_Frame := idx;
          if FStreamPSF > 0 then
              Current := Current_Frame / FStreamPSF
          else
              Current := 0;
          Result := True;
          Exit;
        end;
    end;
end;

{ Convert the current YV12 picture to BGRA and (when ResetFit changed the
  geometry) rescale it into FOutRaster. Returns the raster to present. }
function TH264_Reader.BuildRaster(out r: TMRaster): Boolean;
begin
  Result := False;
  r := nil;
  if FCurrentImage = nil then
      Exit;
  if FNativeRaster = nil then
      FNativeRaster := TMRaster.Create;
  FCurrentImage.SaveToRaster(FNativeRaster);
  if (Width <= 0) or (Height <= 0) then
    begin
      Width := FStreamWidth;
      Height := FStreamHeight;
    end;
  if (Width = FNativeRaster.Width) and (Height = FNativeRaster.Height) then
      r := FNativeRaster
  else
    begin
      if FOutRaster = nil then
          FOutRaster := TMRaster.Create;
      { ZoomFrom resizes the destination and resamples the whole frame; Width
        and Height already keep the source aspect ratio (see ResetFit). }
      FOutRaster.ZoomFrom(FNativeRaster, Width, Height);
      r := FOutRaster;
    end;
  Result := True;
end;

function TH264_Reader.Get_Decoded_Raster: TMRaster;
begin
  Result := nil;
  if FCurrentImage = nil then
      Exit;
  if FNativeRaster = nil then
      FNativeRaster := TMRaster.Create;
  FCurrentImage.SaveToRaster(FNativeRaster);
  Result := FNativeRaster;
end;

procedure TH264_Reader.ResetFit(NewWidth, NewHeight: integer);
var
  R: TRectV2;
begin
  if not FOpened then
      Exit;
  if (NewWidth <= 0) or (NewHeight <= 0) then
      begin
        Width := FStreamWidth;
        Height := FStreamHeight;
      end
  else
    begin
      R := FitRect(FStreamWidth, FStreamHeight, RectV2(0, 0, NewWidth, NewHeight));
      Width := RoundWidth(R);
      Height := RoundHeight(R);
      if Width < 2 then
          Width := 2;
      if Height < 2 then
          Height := 2;
    end;
end;

function TH264_Reader.ReadFrame(primary_output: TMRaster; RasterizationCopy_: Boolean): Boolean;
var
  r: TMRaster;
begin
  Result := NextFrame();
  if not Result then
      Exit;
  if primary_output = nil then
      Exit(True);
  if not BuildRaster(r) then
    begin
      Result := False;
      Exit;
    end;
  if RasterizationCopy_ then
    begin
      primary_output.SetSize(r.Width, r.Height);
      CopyPtr(Pointer(r.Bits), Pointer(primary_output.Bits),
        NativeUInt(r.Width) * NativeUInt(r.Height) * SizeOf(TRColor));
    end
  else
      primary_output.SetWorkMemory(False, Pointer(r.Bits), r.Width, r.Height);
  Result := True;
end;

procedure TH264_Reader.SeekFrame(const index: Int64);
var
  target, kf, i: Int64;
  img: TPlanarImage;
begin
  if not FOpened then
      Exit;
  target := index;
  if target < 0 then
      target := 0;
  if target >= FFrameCount then
      target := FFrameCount - 1;
  if target < 0 then
      Exit;

  DisposeObject(FPendingImage);
  FPendingImage := nil;
  FPendingIndex := -1;

  { Nearest IDR at or before the target. Every IDR restarts frame_num, so the
    decoder needs nothing from earlier access units. }
  kf := target;
  while (kf > 0) and (not FFrames[kf].IsKey) do
      dec(kf);
  if not FFrames[kf].IsKey then
      kf := 0;

  ResetDecoderState;
  FNextDecodeIndex := kf;
  for i := kf to target - 1 do
    begin
      if not DecodeOneAU(i, img) then
        begin
          FNextDecodeIndex := FFrameCount;
          Exit;
        end;
      DisposeObject(img);
    end;
  if DecodeOneAU(target, img) then
    begin
      FPendingImage := img;
      FPendingIndex := target;
      FNextDecodeIndex := target + 1;
      Current_Frame := target;
      if FStreamPSF > 0 then
          Current := Current_Frame / FStreamPSF
      else
          Current := 0;
    end
  else
      FNextDecodeIndex := FFrameCount;
end;

procedure TH264_Reader.Seek(second: Double);
var
  idx: Int64;
begin
  if not FOpened then
      Exit;
  if FStreamPSF > 0 then
    begin
      { First frame whose presentation time is at or after the requested second. }
      idx := Ceil(second * FStreamPSF - 1E-6);
      if idx < 0 then
          idx := 0;
    end
  else
      idx := 0;
  SeekFrame(idx);
end;

function TH264_Reader.Total: Double;
begin
  if (not FOpened) or (FStreamPSF <= 0) then
      Result := 0
  else
      Result := FFrameCount / FStreamPSF;
end;

function TH264_Reader.CurrentStream_Total_Frame: int64;
begin
  Result := FFrameCount;
end;

function TH264_Reader.CurrentStream_PerSecond_Frame(): Double;
begin
  if FStreamPSF > 0 then
      Result := FStreamPSF
  else
      Result := 25.0;
end;

function TH264_Reader.CurrentStream_PerSecond_FrameRound(): integer;
begin
  Result := Round(CurrentStream_PerSecond_Frame());
end;

function TH264_Reader.Frame_Is_KeyFrame(const index: Int64): Boolean;
begin
  Result := (index >= 0) and (index < FFrameCount) and FFrames[index].IsKey;
end;

end.
