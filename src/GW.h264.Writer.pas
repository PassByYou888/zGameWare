{ Standalone H.264 Annex-B elementary stream writer.
  The public API mirrors TFFMPEG_Writer from Z.FFMPEG.Writer:

    Writer := TH264_Writer.Create(DestFileName);   // or Create(Stream)
    try
      if Writer.OpenH264Codec(Width, Height, PSF, Gop, 0, QParam) then
        begin
          while ... do
            Writer.EncodeRaster(Raster);
          Writer.Flush;
        end;
    finally
      Writer.Free;
    end;

  Differences from TFFMPEG_Writer that follow from the encoder itself:
  - The pure-Pascal encoder is Baseline profile (IDR + P slices, no B frames),
    so the bFrame argument of OpenH264Codec is accepted for call-shape
    compatibility and ignored; BFrameSupported is False.
  - The encoder is QP-driven. The last argument of OpenH264Codec is QParam
    (0..51, lower is better) rather than a bitrate. An optional average-bitrate
    mode is available through ABRBitrate + TotalFrames before opening.
  - OpenH264Codec returns False (and LastError explains why) instead of
    raising, so a caller can report a configuration error cleanly.

  Input raster handling:
  - EncodeRaster accepts any TMRaster; when its size differs from the opened
    Width x Height it is resampled once into an internal scratch raster.
  - Dimensions must be even (4:2:0); the SPS carries cropping for sizes that
    are not a multiple of 16 macroblock pixels. }
unit GW.h264.Writer;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib, Z.Status,
  GW.MemoryRaster,
  GW.h264.Types, GW.h264.Common, GW.h264.Image_LIB, GW.h264.Parameters, GW.h264.Encoder;

type
  TH264_Writer = class(TCore_Object_Intermediate)
  private
    FOutput: TCore_Stream;
    FAutoFreeOutput: Boolean;
    FCritical: TCritical;
    FParam: TEncodingParameters;
    FEncoder: TH264_Encoder___;
    FImage: TPlanarImage;
    FTempRaster: TMRaster;
    FBuffer: PByte;
    FBufferSize: Integer;
    FOpened: Boolean;
    FWidth, FHeight, FPS, FGop, FQParam: Integer;
    FAnalysisLevel, FSubpixelMELevel, FNumRefFrames: Integer;
    FChromaQParamOffset: Integer;
    FLoopFilter, FAdaptiveQuant, FFilterThreadEnabled, FIgnoreChroma: Boolean;
    FThreadCount: Integer;
    FAutoThreads: Boolean;
    FABRBitrate: Integer;
    FTotalFrames: Int64;
    FFrameIndex: Int64;
    FEncodeNum: Integer;
    FLastError: SystemString;
    procedure InitDefaults;
    procedure ClearCodec;
    function InternalOpenH264Codec(const Width, Height, PSF, gop, QParam: Integer): Boolean;
    function Get_BFrameSupported: Boolean;
    function GetMultithreadEnabled: Boolean;
    procedure SetMultithreadEnabled(const Value: Boolean);
  public
    { Writer targeting an existing stream; the caller owns the stream unless
      AutoFreeOutput is set. }
    constructor Create(output_: TCore_Stream); overload;
    { Convenience overload that creates the destination file itself. }
    constructor Create(const FileName_: TPascalString); overload;
    destructor Destroy; override;

    { Opens the H.264 encoder with the property Gop and QParam. Omitting the
      last argument uses the QParam property (default 26). PSF <= 0 falls back
      to 25 fps. Returns False on invalid geometry or an encoder failure;
      LastError then holds the reason. }
    function OpenH264Codec(const Width, Height, PSF: Integer; const QParam: Integer = -1): Boolean; overload;
    { Six-argument overload matching the TFFMPEG_Writer.OpenH264Codec call
      shape (Width, Height, PSF, gop, bFrame, Bitrate). Here the last argument
      is QParam; bFrame is ignored because the encoder has no B frames. }
    function OpenH264Codec(const Width, Height, PSF, gop, bFrame, QParam: Integer): Boolean; overload;
    procedure CloseCodec;

    { Encode one raster. EncodeRaster(raster, Updated) is the TFFMPEG_Writer
      overload; Updated is incremented when a frame was accepted. }
    function EncodeRaster(raster: TMRaster): Boolean; overload;
    function EncodeRaster(raster: TMRaster; var Updated: Integer): Boolean; overload;

    { Ends the writing session (the TFFMPEG_Writer.Flush call shape). Every
      EncodeRaster writes synchronously, so there is nothing inside the codec
      to drain; Flush therefore closes the codec and releases the encoder.
      The output stream stays open and the counters (EncodeNum, FrameIndex,
      LastWidth/LastHeight/LastPSF, Size) stay readable. Repeated Flush calls,
      CloseCodec and Destroy after Flush are safe no-ops because the encoder
      is already nil. }
    procedure Flush;

    property EncodeNum: Integer read FEncodeNum;
    property FrameIndex: Int64 read FFrameIndex;
    function Size: Int64;
    function LockOutput: TCore_Stream;
    procedure UnLockOutput;
    property AutoFreeOutput: Boolean read FAutoFreeOutput write FAutoFreeOutput;
    property Opened: Boolean read FOpened;
    { Underlying encoder instance while the codec is open (nil when closed);
      mainly for diagnostics such as the DbgSlice* timings. }
    property Encoder: TH264_Encoder___ read FEncoder;
    property LastError: SystemString read FLastError;
    property LastWidth: Integer read FWidth;
    property LastHeight: Integer read FHeight;
    property LastPSF: Integer read FPS;
    property BFrameSupported: Boolean read Get_BFrameSupported;

    { Optional encoder tuning; assign before OpenH264Codec. }
    property Gop: Integer read FGop write FGop;
    property QParam: Integer read FQParam write FQParam;
    property AnalysisLevel: Integer read FAnalysisLevel write FAnalysisLevel;
    property SubpixelMELevel: Integer read FSubpixelMELevel write FSubpixelMELevel;
    property NumReferenceFrames: Integer read FNumRefFrames write FNumRefFrames;
    property LoopFilterEnabled: Boolean read FLoopFilter write FLoopFilter;
    property AdaptiveQuant: Boolean read FAdaptiveQuant write FAdaptiveQuant;
    { Chroma QP offset added to the luma QP when deriving the chroma QP
      (clamped by the encoder so QP + offset stays within 0..51). Range -12..12. }
    property ChromaQParamOffset: Integer read FChromaQParamOffset write FChromaQParamOffset;
    { Encoder-only option: run the in-loop deblocking filter on its own worker
      thread (TDeblockThread) instead of the slice thread. Enabling it forces
      the loop filter on. }
    property FilterThreadEnabled: Boolean read FFilterThreadEnabled write FFilterThreadEnabled;
    { Encoder-only option: slice-parallel multithreading (fine-grained,
      x264 sliced-threads style). ThreadCount = 1 (default) is the original
      single-threaded encoder, bit-exact with earlier releases. ThreadCount =
      N (2..64) cuts each picture into N horizontal slices of macroblock rows
      and encodes them concurrently; the slice count is clamped to the frame's
      MB row count when the encoder is created. Latency stays one frame.
      Assign before OpenH264Codec. In slice mode FilterThreadEnabled is
      ignored (bS + deblocking run as a frame-wide post pass after the join). }
    property ThreadCount: Integer read FThreadCount write FThreadCount;
    { Convenience Boolean switch for ThreadCount: True switches slice-parallel
      encoding on (uses 2 threads when ThreadCount was <= 1, keeps a larger
      ThreadCount), False returns to single-threaded (ThreadCount = 1). }
    property MultithreadEnabled: Boolean read GetMultithreadEnabled write SetMultithreadEnabled;
    { Automatic thread mode switch (default False = fixed ThreadCount).
      True: the encoder keeps a persistent pool of slice worker threads. A
      new worker is created only when a slice is dispatched and no idle
      worker is listening; a finished worker goes back to listening and is
      reused by the next frame. The slice count is chosen adaptively between
      2 and a cap: ThreadCount (when >= 2) or the physical CPU core count
      (fallback logical CPUs) when ThreadCount <= 1, also capped by logical
      CPUs, the frame MB rows and
      a minimum of ~4 MB rows per slice.
      Writer.Encoder exposes ThreadCount (current effective), MaxThreadCount,
      WorkersCreated and AutoThreads for diagnostics. Assign before
      OpenH264Codec. }
    property AutoThreads: Boolean read FAutoThreads write FAutoThreads;
    { When True, chroma residuals are skipped (luma-only encode, 4:0:0-style
      macroblocks; the stream still carries the 4:2:0 frame layout). }
    property IgnoreChroma: Boolean read FIgnoreChroma write FIgnoreChroma;
    { Average bitrate in kbit/s. Requires TotalFrames > 0 before opening; when
      either is missing the writer falls back to constant QP. }
    property ABRBitrate: Integer read FABRBitrate write FABRBitrate;
    property TotalFrames: Int64 read FTotalFrames write FTotalFrames;
  end;

implementation

constructor TH264_Writer.Create(output_: TCore_Stream);
begin
  inherited Create;
  InitDefaults;
  FOutput := output_;
  FAutoFreeOutput := False;
end;

constructor TH264_Writer.Create(const FileName_: TPascalString);
begin
  inherited Create;
  InitDefaults;
  FOutput := TCore_FileStream.Create(FileName_.Text, fmCreate);
  FAutoFreeOutput := True;
end;

procedure TH264_Writer.InitDefaults;
begin
  FOutput := nil;
  FAutoFreeOutput := False;
  FCritical := TCritical.Create(ClassName + '.Critical');
  FParam := nil;
  FEncoder := nil;
  FImage := nil;
  FTempRaster := nil;
  FBuffer := nil;
  FBufferSize := 0;
  FOpened := False;
  FWidth := 0;
  FHeight := 0;
  FPS := 25;
  { Defaults chosen to match the old TH264Writer___ quality profile: quick SATD
    analysis, single reference frame, adaptive quantisation on, loop filter off.
    The caller can override every value through the public properties. }
  FGop := 30;
  FQParam := 26;
  FAnalysisLevel := 2;
  FSubpixelMELevel := 3;
  FNumRefFrames := 1;
  FLoopFilter := False;
  FAdaptiveQuant := True;
  FChromaQParamOffset := 0;
  FFilterThreadEnabled := False;
  FThreadCount := 1;
  FAutoThreads := False;
  FIgnoreChroma := False;
  FABRBitrate := 0;
  FTotalFrames := 0;
  FFrameIndex := 0;
  FEncodeNum := 0;
  FLastError := '';
end;

procedure TH264_Writer.ClearCodec;
begin
  FOpened := False;
  if FEncoder <> nil then
    begin
      DisposeObject(FEncoder);
      FEncoder := nil;
    end;
  if FParam <> nil then
    begin
      DisposeObject(FParam);
      FParam := nil;
    end;
  if FImage <> nil then
    begin
      DisposeObject(FImage);
      FImage := nil;
    end;
  if FTempRaster <> nil then
    begin
      DisposeObject(FTempRaster);
      FTempRaster := nil;
    end;
  if FBuffer <> nil then
    begin
      FreeMemory(FBuffer);
      FBuffer := nil;
    end;
  FBufferSize := 0;
end;

destructor TH264_Writer.Destroy;
begin
  ClearCodec;
  if FAutoFreeOutput then
      DisposeObject(FOutput);
  FOutput := nil;
  DisposeObject(FCritical);
  inherited Destroy;
end;

function TH264_Writer.Get_BFrameSupported: Boolean;
begin
  { Baseline profile: IDR + P slices only. }
  Result := False;
end;

function TH264_Writer.GetMultithreadEnabled: Boolean;
begin
  Result := FAutoThreads or (FThreadCount > 1);
end;

procedure TH264_Writer.SetMultithreadEnabled(const Value: Boolean);
begin
  if Value then
    begin
      if FThreadCount < 2 then
          FThreadCount := 2;
    end
  else
    begin
      FAutoThreads := False;
      FThreadCount := 1;
    end;
end;

function TH264_Writer.InternalOpenH264Codec(const Width, Height, PSF, gop, QParam: Integer): Boolean;
var
  w, h, fps_, gop_, qp_: Integer;
begin
  Result := False;
  FCritical.Lock;
  try
    ClearCodec;
    FLastError := '';
    if FOutput = nil then
      begin
        FLastError := 'output stream is nil';
        Exit;
      end;
    w := Width;
    h := Height;
    if (w < 16) or (h < 16) then
      begin
        FLastError := Format('invalid frame size %dx%d (minimum 16x16)', [w, h]);
        Exit;
      end;
    if ((w and 1) <> 0) or ((h and 1) <> 0) then
      begin
        FLastError := Format('frame size %dx%d must be even for 4:2:0', [w, h]);
        Exit;
      end;
    if PSF > 0 then
        fps_ := PSF
    else
        fps_ := 25;
    gop_ := gop;
    if gop_ < 1 then
        gop_ := 1;
    if gop_ > 65535 then
        gop_ := 65535;
    qp_ := QParam;
    if qp_ < MIN_QP then
        qp_ := MIN_QP;
    if qp_ > MAX_QP then
        qp_ := MAX_QP;

    FWidth := w;
    FHeight := h;
    FPS := fps_;
    FGop := gop_;
    FQParam := qp_;
    FFrameIndex := 0;
    FEncodeNum := 0;

    FParam := TEncodingParameters.Create(w, h, fps_);
    FParam.SetStreamParams(w, h, Int32(FTotalFrames), fps_);
    FParam.QParam := qp_;
    FParam.KeyFrameInterval := gop_;
    FParam.AnalysisLevel := FAnalysisLevel;
    FParam.SubpixelMELevel := FSubpixelMELevel;
    FParam.NumReferenceFrames := FNumRefFrames;
    FParam.LoopFilterEnabled := FLoopFilter;
    FParam.AdaptiveQuant := FAdaptiveQuant;
    FParam.ChromaQParamOffset := int8_t(FChromaQParamOffset);
    FParam.IgnoreChroma := FIgnoreChroma;
    FParam.FilterThreadEnabled := FFilterThreadEnabled;
    FParam.ThreadCount := FThreadCount;
    FParam.AutoThreads := FAutoThreads;
    { Setting FilterThreadEnabled on the parameter block forces its loop filter
      on; mirror the effective value back so the caller can inspect it. }
    FLoopFilter := FParam.LoopFilterEnabled;
    if FABRBitrate > 0 then
      begin
        if FTotalFrames > 0 then
            FParam.SetABRRateControl(FABRBitrate)
        else
            DoStatus('H264 writer: ABRBitrate=%d needs TotalFrames; using constant QP %d',
              [FABRBitrate, qp_]);
      end;
    FImage := TPlanarImage.Create(w, h);
    { Worst case is an intra frame near QP 0: every macroblock can approach
      I_PCM size (384 bytes per 256 pixels). The old writer allocated w*h*4
      bytes, which leaves almost no headroom; w*h*8 + 64 KiB does. }
    FBufferSize := w * h * 8 + 65536;
    FBuffer := GetMemory(FBufferSize);
    FEncoder := TH264_Encoder___.Create(FParam);
    FOpened := True;
    Result := True;
  except
    on e: Core_Exception do
      begin
        FLastError := e.Message;
        DoStatus('H264 writer: open failed: %s', [e.Message]);
        ClearCodec;
        Result := False;
      end;
  end;
  FCritical.UnLock;
end;

function TH264_Writer.OpenH264Codec(const Width, Height, PSF: Integer; const QParam: Integer = -1): Boolean;
var
  qp_: Integer;
begin
  { QParam < 0 keeps the TFFMPEG_Writer three-argument call shape while
    honouring the QParam property. The previous hard-coded default of 26 made
    "Writer.QParam := x" a no-op for this overload. }
  qp_ := QParam;
  if qp_ < 0 then
      qp_ := FQParam;
  Result := InternalOpenH264Codec(Width, Height, PSF, FGop, qp_);
end;

function TH264_Writer.OpenH264Codec(const Width, Height, PSF, gop, bFrame, QParam: Integer): Boolean;
begin
  { bFrame exists so a TFFMPEG_Writer.OpenH264Codec(w, h, psf, gop, bFrame, bitrate)
    call site can be ported by changing only the last argument. The encoder is
    Baseline profile and has no B-frame support, so the value is ignored. }
  if bFrame <> 0 then
      DoStatus('H264 writer: bFrame=%d ignored (Baseline profile, IDR + P only)', [bFrame]);
  Result := InternalOpenH264Codec(Width, Height, PSF, gop, QParam);
end;

procedure TH264_Writer.CloseCodec;
begin
  FCritical.Lock;
  try
    ClearCodec;
  finally
    FCritical.UnLock;
  end;
end;

function TH264_Writer.EncodeRaster(raster: TMRaster; var Updated: Integer): Boolean;
var
  src: TMRaster;
  sz: uint32_t;
begin
  Result := False;
  if not FOpened then
    begin
      FLastError := 'codec is not open';
      Exit;
    end;
  if (raster = nil) or (raster.Width <= 0) or (raster.Height <= 0) or (raster.Bits = nil) then
    begin
      FLastError := 'input raster is empty';
      Exit;
    end;
  FCritical.Lock;
  try
    if (raster.Width = FWidth) and (raster.Height = FHeight) then
        src := raster
    else
      begin
        { Resample instead of reading past the caller's rows. }
        if FTempRaster = nil then
            FTempRaster := TMRaster.Create;
        FTempRaster.ZoomFrom(raster, FWidth, FHeight);
        src := FTempRaster;
      end;
    FImage.LoadFromRaster(src);
    FEncoder.EncodeFrame(FImage, FBuffer, sz);
    if (sz > 0) and (FOutput <> nil) then
        FOutput.WriteBuffer(FBuffer^, LongInt(sz));
    inc(FFrameIndex);
    inc(FEncodeNum);
    inc(Updated);
    Result := True;
  except
    on e: Core_Exception do
      begin
        FLastError := e.Message;
        DoStatus('H264 writer: encode failed: %s', [e.Message]);
        Result := False;
      end;
  end;
  FCritical.UnLock;
end;

function TH264_Writer.EncodeRaster(raster: TMRaster): Boolean;
var
  Updated: Integer;
begin
  Updated := 0;
  Result := EncodeRaster(raster, Updated);
end;

procedure TH264_Writer.Flush;
begin
  { End of writing, mirroring TFFMPEG_Writer.Flush. Every EncodeRaster result
    is already in the output stream, so there is nothing to drain; closing the
    codec here finalises the writer and releases the encoder. The output
    stream is left open (Size stays valid), and a later CloseCodec or Destroy
    simply sees FEncoder = nil and does nothing. }
  FCritical.Lock;
  try
    ClearCodec;
  finally
    FCritical.UnLock;
  end;
end;

function TH264_Writer.Size: Int64;
begin
  FCritical.Lock;
  try
    if FOutput <> nil then
        Result := FOutput.Size
    else
        Result := 0;
  finally
    FCritical.UnLock;
  end;
end;

function TH264_Writer.LockOutput: TCore_Stream;
begin
  FCritical.Lock;
  Result := FOutput;
end;

procedure TH264_Writer.UnLockOutput;
begin
  FCritical.UnLock;
end;

end.
