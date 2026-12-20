{ Standalone H.265/HEVC Annex-B elementary stream writer.
  The public API mirrors TFFMPEG_Writer from Z.FFMPEG.Writer (and TH264_Writer
  from Z.h264.Writer, the H.264 sibling of this unit):

    Writer := TH265_Writer.Create(DestFileName);   // or Create(Stream)
    try
      if Writer.OpenH265Codec(Width, Height, PSF, 0, 0, QParam) then
        begin
          while ... do
            Writer.EncodeRaster(Raster);
          Writer.Flush;
        end;
    finally
      Writer.Free;
    end;

  Differences from TFFMPEG_Writer that follow from the encoder itself:
  - The pure-Pascal H.265 encoder in Z.h265.Encoder produces intra-only IRAP
    pictures (planar intra prediction, 16x16 coding tree blocks). Every call to
    EncodeRaster therefore emits one independently decodable access unit with
    its own VPS/SPS/PPS. The default key picture NAL type is IDR_W_RADL (19);
    IDR_N_LP (20) and CRA_NUT (21) can be selected through KeyPictureNalType.
    The gop and bFrame arguments are accepted for call shape compatibility with
    TFFMPEG_Writer.OpenH264Codec and ignored;
    BFrameSupported is False and Gop is reported as 1.
  - The encoder is QP-driven. The last argument of OpenH265Codec is QParam
    (0..51, lower is better) rather than a bitrate.
  - The coding geometry must be at least 16x16 and a multiple of 16 on both
    axes, because this subset has no conformance-window cropping. Invalid
    geometry is rejected with a clear LastError instead of raising.
  - SPS VUI timing is emitted from the PSF argument (HEVC uses
    vui_time_scale / vui_num_units_in_tick), so TH265_Reader recovers the
    stream frame rate and reports PSF_From_Stream=True for new streams.
  - HEVC-specific tuning properties mirror TH264_Writer where the syntax
    exists: LoopFilterEnabled plus DeblockingBetaOffsetDiv2 /
    DeblockingTcOffsetDiv2, separate CbQpOffset / CrQpOffset, PpsInitQpMinus26,
    and KeyPictureNalType (IDR_W_RADL, IDR_N_LP or CRA_NUT). Assign them before
    OpenH265Codec. H.264-only knobs (motion search, references, B frames, ABR,
    chroma skip, worker-thread deblocking) have no counterpart in this encoder.

  Input raster handling:
  - EncodeRaster accepts any TMRaster; when its size differs from the opened
    Width x Height it is resampled once into an internal scratch raster, so
    the caller's raster is never modified.
  - Raster pixels (BGRA TMRaster) are converted to 4:2:0 YV12 through the
    shared Z.h264.Common colour conversion used by Z.h265.Image_LIB. }
unit GW.h265.Writer;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib, Z.Status,
  GW.MemoryRaster,
  GW.h265.Types, GW.h265.Params, GW.h265.Image_LIB, GW.h265.Encoder;

type
  TH265_Writer = class(TCore_Object_Intermediate)
  private
    FOutput: TCore_Stream;
    FAutoFreeOutput: Boolean;
    FCritical: TCritical;
    FEncoder: TH265Encoder;
    FImage: TPlanarImage;
    FTempRaster: TMRaster;
    FOpened: Boolean;
    FWidth, FHeight, FPS, FGop, FQParam: Integer;
    FCbQpOffset, FCrQpOffset: Integer;
    FPpsInitQpMinus26: Integer;
    FCbDeblockingBetaOffsetDiv2, FCbDeblockingTcOffsetDiv2: Integer;
    FLoopFilterEnabled: Boolean;
    FKeyPictureNalType: Integer;
    FFrameIndex: Int64;
    FEncodeNum: Integer;
    FLastError: SystemString;
    { Slice-parallel threading (mirrors TH264_Writer). Values are snapshotted
      into the encoder at OpenH265Codec time. }
    FThreadCount: Integer;
    FAutoThreads: Boolean;
    procedure InitDefaults;
    procedure ClearCodec;
    function InternalOpenH265Codec(const Width, Height, PSF, gop, QParam: Integer): Boolean;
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

    { Opens the H.265 encoder with the property Gop and the given QParam.
      PSF <= 0 falls back to 25 fps. Returns False on invalid geometry or an
      encoder failure; LastError then holds the reason. }
    function OpenH265Codec(const Width, Height, PSF: Integer; const QParam: Integer = 26): Boolean; overload;
    { Six-argument overload matching the TFFMPEG_Writer.OpenH264Codec call
      shape (Width, Height, PSF, gop, bFrame, Bitrate). Here the last argument
      is QParam; gop and bFrame are accepted and ignored because every picture
      this encoder writes is an IDR picture. }
    function OpenH265Codec(const Width, Height, PSF, gop, bFrame, QParam: Integer): Boolean; overload;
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
    property LastError: SystemString read FLastError;
    property LastWidth: Integer read FWidth;
    property LastHeight: Integer read FHeight;
    property LastPSF: Integer read FPS;
    property BFrameSupported: Boolean read Get_BFrameSupported;

    { Optional encoder tuning; assign before OpenH265Codec. Gop is stored for
      API parity but this encoder always emits IDR pictures (effective gop 1). }
    property Gop: Integer read FGop write FGop;
    property QParam: Integer read FQParam write FQParam;
    { HEVC in-loop deblocking: enabled in PPS + slice header and mirrored by
      the encoder reconstruction. beta/tc offsets are multiplied by 2 by HEVC
      and accept -6..6. }
    property LoopFilterEnabled: Boolean read FLoopFilterEnabled write FLoopFilterEnabled;
    property DeblockingBetaOffsetDiv2: Integer read FCbDeblockingBetaOffsetDiv2 write FCbDeblockingBetaOffsetDiv2;
    property DeblockingTcOffsetDiv2: Integer read FCbDeblockingTcOffsetDiv2 write FCbDeblockingTcOffsetDiv2;
    { Separate Cb/Cr chroma QP offsets in the PPS, each -12..12. }
    property CbQpOffset: Integer read FCbQpOffset write FCbQpOffset;
    property CrQpOffset: Integer read FCrQpOffset write FCrQpOffset;
    { PPS init_qp_minus26, -26..25; slice_qp_delta is derived from QParam. }
    property PpsInitQpMinus26: Integer read FPpsInitQpMinus26 write FPpsInitQpMinus26;
    { IRAP picture NAL type written for every frame: 19=IDR_W_RADL (default),
      20=IDR_N_LP, 21=CRA_NUT. All three are decodable by TH265_Reader. }
    property KeyPictureNalType: Integer read FKeyPictureNalType write FKeyPictureNalType;

    { Underlying encoder, for diagnostics (ThreadCount, MaxThreadCount,
      WorkersCreated, LastSliceCount, AutoThreads, DbgSlice*). }
    property Encoder: TH265Encoder read FEncoder;

    { --- slice-parallel threading (same API as TH264_Writer) ---
      ThreadCount = 1 (default) is the original single-slice encoder and gives
      the byte-identical bitstream. ThreadCount = N (>1) splits every picture
      into N horizontal CTB-row slice segments encoded in parallel. Assign
      before OpenH265Codec; changes after Open require Close/Open. }
    property ThreadCount: Integer read FThreadCount write FThreadCount;
    { Convenience switch for ThreadCount: True switches slice-parallel on
      (uses 2 threads when ThreadCount was <= 1, keeps a larger count); False
      returns to single-threaded (ThreadCount = 1, AutoThreads off). }
    property MultithreadEnabled: Boolean read GetMultithreadEnabled write SetMultithreadEnabled;
    { Automatic thread mode (default False = fixed ThreadCount). With
      AutoThreads = True, ThreadCount <= 1 picks the physical CPU core count
      (fallback logical CPUs) and ThreadCount >= 2 is an upper cap; the encoder
      starts with 2 slices and grows the slice count up to the cap while the
      join time stays near the main slice time. writer.Encoder reports the
      current effective ThreadCount, MaxThreadCount, WorkersCreated. Assign
      before OpenH265Codec. }
    property AutoThreads: Boolean read FAutoThreads write FAutoThreads;
  end;

implementation

constructor TH265_Writer.Create(output_: TCore_Stream);
begin
  inherited Create;
  InitDefaults;
  FOutput := output_;
  FAutoFreeOutput := False;
end;

constructor TH265_Writer.Create(const FileName_: TPascalString);
begin
  inherited Create;
  InitDefaults;
  FOutput := TCore_FileStream.Create(FileName_.Text, fmCreate);
  FAutoFreeOutput := True;
end;

procedure TH265_Writer.InitDefaults;
begin
  FOutput := nil;
  FAutoFreeOutput := False;
  FCritical := TCritical.Create(ClassName + '.Critical');
  FEncoder := nil;
  FImage := nil;
  FTempRaster := nil;
  FOpened := False;
  FWidth := 0;
  FHeight := 0;
  FPS := 25;
  { The H.265 subset has no inter prediction, so every frame is a key frame.
    These defaults mirror TH264_Writer so ported call sites keep working. }
  FGop := 1;
  FQParam := 26;
  FCbQpOffset := 0;
  FCrQpOffset := 0;
  FPpsInitQpMinus26 := 0;
  FCbDeblockingBetaOffsetDiv2 := 0;
  FCbDeblockingTcOffsetDiv2 := 0;
  FLoopFilterEnabled := False;
  FKeyPictureNalType := NAL_IDR_W_RADL;
  FThreadCount := 1;
  FAutoThreads := False;
  FFrameIndex := 0;
  FEncodeNum := 0;
  FLastError := '';
end;

{ True when slice-parallel encoding is configured: auto mode, or a fixed
  thread count above one. Mirrors TH264_Writer.GetMultithreadEnabled. }
function TH265_Writer.GetMultithreadEnabled: Boolean;
begin
  Result := FAutoThreads or (FThreadCount > 1);
end;

procedure TH265_Writer.SetMultithreadEnabled(const Value: Boolean);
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

procedure TH265_Writer.ClearCodec;
begin
  FOpened := False;
  if FEncoder <> nil then
    begin
      FEncoder.Free;
      FEncoder := nil;
    end;
  if FImage <> nil then
    begin
      FImage.Free;
      FImage := nil;
    end;
  if FTempRaster <> nil then
    begin
      FTempRaster.Free;
      FTempRaster := nil;
    end;
end;

destructor TH265_Writer.Destroy;
begin
  ClearCodec;
  if FAutoFreeOutput then
      DisposeObject(FOutput);
  FOutput := nil;
  if FCritical <> nil then
    begin
      DisposeObject(FCritical);
      FCritical := nil;
    end;
  inherited Destroy;
end;

function TH265_Writer.Get_BFrameSupported: Boolean;
begin
  { Intra-only subset: there are no B frames. }
  Result := False;
end;

function TH265_Writer.InternalOpenH265Codec(const Width, Height, PSF, gop, QParam: Integer): Boolean;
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
    { TH265Encoder codes one 16x16 coding tree block grid and its SPS carries
      no conformance window, so both dimensions must be multiples of 16. }
    if ((w mod 16) <> 0) or ((h mod 16) <> 0) then
      begin
        FLastError := Format('frame size %dx%d must be a multiple of 16 for this H.265 encoder', [w, h]);
        Exit;
      end;
    if PSF > 0 then
        fps_ := PSF
    else
        fps_ := 25;
    if (fps_ < 1) or (fps_ > 240) then
      begin
        FLastError := Format('PSF %d out of range 1..240', [fps_]);
        Exit;
      end;
    if (FCbQpOffset < -12) or (FCbQpOffset > 12) then
      begin
        FLastError := Format('CbQpOffset %d out of range -12..12', [FCbQpOffset]);
        Exit;
      end;
    if (FCrQpOffset < -12) or (FCrQpOffset > 12) then
      begin
        FLastError := Format('CrQpOffset %d out of range -12..12', [FCrQpOffset]);
        Exit;
      end;
    if (FPpsInitQpMinus26 < -26) or (FPpsInitQpMinus26 > 25) then
      begin
        FLastError := Format('PpsInitQpMinus26 %d out of range -26..25', [FPpsInitQpMinus26]);
        Exit;
      end;
    if (FCbDeblockingBetaOffsetDiv2 < -6) or (FCbDeblockingBetaOffsetDiv2 > 6) then
      begin
        FLastError := Format('DeblockingBetaOffsetDiv2 %d out of range -6..6', [FCbDeblockingBetaOffsetDiv2]);
        Exit;
      end;
    if (FCbDeblockingTcOffsetDiv2 < -6) or (FCbDeblockingTcOffsetDiv2 > 6) then
      begin
        FLastError := Format('DeblockingTcOffsetDiv2 %d out of range -6..6', [FCbDeblockingTcOffsetDiv2]);
        Exit;
      end;
    if (FKeyPictureNalType <> NAL_IDR_W_RADL) and (FKeyPictureNalType <> NAL_IDR_N_LP) and
       (FKeyPictureNalType <> NAL_CRA_NUT) then
      begin
        FLastError := Format('KeyPictureNalType %d must be 19, 20 or 21', [FKeyPictureNalType]);
        Exit;
      end;
    gop_ := gop;
    if gop_ < 1 then
        gop_ := 1;
    if gop_ <> 1 then
        DoStatus('H265 writer: gop=%d requested; every picture is an IDR picture (gop=1)', [gop_]);
    qp_ := QParam;
    if qp_ < 0 then
        qp_ := 0;
    if qp_ > 51 then
        qp_ := 51;
    if (qp_ - 26 - FPpsInitQpMinus26 < -26) or (qp_ - 26 - FPpsInitQpMinus26 > 25) then
      begin
        FLastError := Format('QP %d with PpsInitQpMinus26 %d gives slice_qp_delta %d outside -26..25',
          [qp_, FPpsInitQpMinus26, qp_ - 26 - FPpsInitQpMinus26]);
        Exit;
      end;

    FWidth := w;
    FHeight := h;
    FPS := fps_;
    { The effective GOP is one because the encoder writes IDR only. }
    FGop := 1;
    FQParam := qp_;
    FFrameIndex := 0;
    FEncodeNum := 0;

    FImage := TPlanarImage.Create(w, h);
    FEncoder := TH265Encoder.Create(w, h, qp_);
    { Snapshot tuning properties at open time, like TH264_Writer snapshots into
      TEncodingParameters. Changes after Open require a Close/Open cycle. }
    FEncoder.FrameRate := fps_;
    FEncoder.CbQpOffset := FCbQpOffset;
    FEncoder.CrQpOffset := FCrQpOffset;
    FEncoder.PpsInitQpMinus26 := FPpsInitQpMinus26;
    FEncoder.LoopFilterEnabled := FLoopFilterEnabled;
    FEncoder.BetaOffsetDiv2 := FCbDeblockingBetaOffsetDiv2;
    FEncoder.TcOffsetDiv2 := FCbDeblockingTcOffsetDiv2;
    FEncoder.KeyNalType := FKeyPictureNalType;
    { Thread settings last: ThreadCount first, then AutoThreads, same order as
      TH264_Writer.InternalOpenH264Codec. ThreadCount >= 2 together with
      AutoThreads = True acts as an upper cap. }
    FEncoder.ThreadCount := FThreadCount;
    FEncoder.AutoThreads := FAutoThreads;
    FOpened := True;
    Result := True;
  except
    on e: Core_Exception do
      begin
        FLastError := e.Message;
        DoStatus('H265 writer: open failed: %s', [e.Message]);
        ClearCodec;
        Result := False;
      end;
  end;
  FCritical.UnLock;
end;

function TH265_Writer.OpenH265Codec(const Width, Height, PSF: Integer; const QParam: Integer = 26): Boolean;
begin
  Result := InternalOpenH265Codec(Width, Height, PSF, FGop, QParam);
end;

function TH265_Writer.OpenH265Codec(const Width, Height, PSF, gop, bFrame, QParam: Integer): Boolean;
begin
  { gop and bFrame exist so a TFFMPEG_Writer / TH264_Writer call site can be
    ported without changing its shape. The H.265 subset emits one IDR picture
    per frame, so both are ignored; the effective GOP is always 1. }
  if bFrame <> 0 then
      DoStatus('H265 writer: bFrame=%d ignored (intra-only subset, no B frames)', [bFrame]);
  Result := InternalOpenH265Codec(Width, Height, PSF, gop, QParam);
end;

procedure TH265_Writer.CloseCodec;
begin
  FCritical.Lock;
  try
    ClearCodec;
  finally
    FCritical.UnLock;
  end;
end;

function TH265_Writer.EncodeRaster(raster: TMRaster; var Updated: Integer): Boolean;
var
  src: TMRaster;
  data: TBytes;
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
    FLastError := '';
    if (raster.Width = FWidth) and (raster.Height = FHeight) then
        src := raster
    else
      begin
        { Resample instead of reading past the caller's rows. ZoomFrom writes
          into FTempRaster and leaves the caller's raster untouched. }
        if FTempRaster = nil then
            FTempRaster := TMRaster.Create;
        FTempRaster.ZoomFrom(raster, FWidth, FHeight);
        src := FTempRaster;
      end;
    RasterToPlanar(src, FImage);
    data := FEncoder.EncodeIDR(FImage);
    if Length(data) <= 0 then
      begin
        FLastError := 'encoder produced no data';
        Exit;
      end;
    if FOutput = nil then
      begin
        FLastError := 'output stream is nil';
        Exit;
      end;
    FOutput.WriteBuffer(data[0], LongInt(Length(data)));
    inc(FFrameIndex);
    inc(FEncodeNum);
    inc(Updated);
    Result := True;
  except
    on e: Core_Exception do
      begin
        FLastError := e.Message;
        DoStatus('H265 writer: encode failed: %s', [e.Message]);
        Result := False;
      end;
  end;
  FCritical.UnLock;
end;

function TH265_Writer.EncodeRaster(raster: TMRaster): Boolean;
var
  Updated: Integer;
begin
  Updated := 0;
  Result := EncodeRaster(raster, Updated);
end;

procedure TH265_Writer.Flush;
begin
  { End of writing, mirroring TFFMPEG_Writer.Flush. Every EncodeIDR result is
    already in the output stream, so there is nothing to drain; closing the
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

function TH265_Writer.Size: Int64;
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

function TH265_Writer.LockOutput: TCore_Stream;
begin
  FCritical.Lock;
  Result := FOutput;
end;

procedure TH265_Writer.UnLockOutput;
begin
  FCritical.UnLock;
end;

end.
