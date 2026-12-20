{ Standalone H.265/HEVC Annex-B elementary stream reader.
  The public API mirrors TFFMPEG_Reader from Z.FFMPEG.Reader (and TH264_Reader
  from Z.h264.Reader, the H.264 sibling of this unit) so callers can swap a
  libav-backed reader for this pure-Pascal one with minimal changes:

    Reader := TH265_Reader.Create(FileName);
    try
      while Reader.ReadFrame(Raster, True) do
        ...
    finally
      Reader.Free;
    end;

  Design:
  - At OpenVideo the elementary stream is loaded into memory and scanned once
    for Annex-B NAL units (3-byte or 4-byte start codes). NAL units are grouped
    into access units (one coded picture each, single slice) using the H.265
    access-unit boundary rules. Every IRAP picture this decoder subset can
    handle (IDR_W_RADL, IDR_N_LP, CRA_NUT) marks a seekable key frame.
  - The first SPS yields the display geometry and, when a VUI timing block
    is present, the frame rate as vui_time_scale / vui_num_units_in_tick
    (hevc does not double the tick count like H.264). PSF_From_Stream stays
    False and the reader reports the 25 fps fallback for legacy streams that
    carry no VUI timing; the caller may still override FrameRate.
  - A snapshot of the active VPS/SPS/PPS is stored with every indexed access
    unit, so a fresh decoder started by Seek/SeekFrame can always decode the
    target picture even when the stream emits its parameter sets only once at
    the beginning.
  - Decoding uses the existing pure-Pascal TH265Decoder. Each call feeds one
    access unit to the decoder and releases the previous picture; memory use
    is bounded by one decoded frame, not by the length of the stream.
  - Seek/SeekFrame restart a fresh decoder at the nearest preceding key frame,
    decode the pre-roll frames without rasterizing them and keep the target
    frame pending for the next NextFrame/ReadFrame call, exactly like
    TFFMPEG_Reader.Seek. }
unit GW.h265.Reader;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Math, DateUtils,
  Z.Core, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib, Z.Status, Z.MemoryStream,
  Z.Geometry2D, GW.MemoryRaster,
  GW.h265.Types, GW.h265.Tables, GW.h265.BitStream, GW.h265.Params,
  GW.h265.Decoder, GW.h265.Image_LIB;

type
  { One indexed access unit (one coded picture) of the elementary stream. }
  TH265FrameEntry = record
    { Byte offset of the access unit inside the loaded stream buffer. The range
      begins at the start code of the first NAL unit and ends where the next
      access unit starts. }
    Offset: Int64;
    Size: Int32;
    { True when the access unit contains an IRAP slice (IDR_W_RADL, IDR_N_LP
      or CRA_NUT). Only those frames are independent decoding starting points
      for SeekFrame. }
    IsKey: Boolean;
    { True when the access unit itself carries both an SPS and a PPS before
      its slice, so no stored parameter sets need to be prepended. }
    HasParams: Boolean;
    { NAL unit type of the primary VCL slice in this access unit (19, 20, 21
      or a trailing picture type for legacy streams). }
    NalType: Integer;
    { Annex-B snapshot of the VPS/SPS/PPS active for this access unit. }
    ParamBytes: TBytes;
  end;

  TH265_Reader = class(TCore_Object_Intermediate)
  private
    FVideoSource: TPascalString;
    FData: TMS64;
    FFrames: array of TH265FrameEntry;
    FFrameCount: Int64;
    FKeyCount: Int64;
    FOpened: Boolean;
    FLastError: SystemString;
    FDecodeFailed: Boolean;
    { Stream properties parsed from the first SPS. }
    FStreamWidth, FStreamHeight: Int32;
    FStreamPSF: Double;
    FPSFValid: Boolean;
    FSpsInfo: TSpsInfo;
    FPpsInfo: TPpsInfo;
    FHasSpsInfo, FHasPpsInfo: Boolean;
    { Decoder-side options copied into every fresh TH265Decoder instance. }
    FDecoderLoopFilterEnabled: Boolean;
    FDecoderDeblockOverride: Boolean;
    FDecoderBetaOffsetDiv2: Integer;
    FDecoderTcOffsetDiv2: Integer;
    FDecoderThreadCount: Integer;
    FDecoderMultithreadEnabled: Boolean;
    { Latest parameter sets seen while building the index, stored as raw NAL
      units (2-byte NAL header included, start code excluded). }
    FCurVps, FCurSps, FCurPps: TBytes;
    FParamSnapshot: TBytes;
    { Decoding state. }
    FDecoder: TH265Decoder;
    { Persistent pool used by frame-parallel decoding. Every access unit of an
      intra-only stream is independent, so several pictures can be decoded at
      the same time by separate decoder instances; each instance runs with
      ThreadCount=1 (one thread per frame) while the reader owns the pool.
      FDecoder remains the sequential/slice-threaded instance used for seeks,
      pending frames and single-frame batches. }
    FDecoderPool: array of TH265Decoder;
    FBatchIndices: array of Int64;
    FBatchImages: array of TPlanarImage;
    FBatchErrs: array of SystemString;
    FBatchHead, FBatchTail: Integer;
    FNextDecodeIndex: Int64;
    FPendingImage: TPlanarImage;
    FPendingIndex: Int64;
    FCurrentImage: TPlanarImage;
    FNativeRaster: TMRaster;
    FOutRaster: TMRaster;
    function FindStartCode(const p: PByte; const startPos, total: Int64;
      out scPos, scLen: Int64): Boolean;
    procedure AddFrameEntry(const offset: Int64; const size: Int32;
      const isKey, hasParams: Boolean; const nalType: Integer);
    function ParseSPSNal(const payloadStart, payloadEnd: Int64): Boolean;
    function ParsePPSNal(const payloadStart, payloadEnd: Int64): Boolean;
    procedure RebuildParamSnapshot;
    procedure StoreNal(const payloadStart, payloadEnd: Int64; var dst: TBytes);
    procedure BuildIndex;
    procedure ResetDecoderState;
    procedure ReplaceCurrentImage(img: TPlanarImage);
    procedure ClearBatch;
    function DecodeFrameWith(dec: TH265Decoder; const index: Int64;
      out img: TPlanarImage; out errMsg: SystemString): Boolean;
    function GetPoolDecoder(slot: Integer): TH265Decoder;
    procedure DecodeBatch(const firstIndex: Int64; count: Integer);
    function BatchFrameCount(const firstIndex: Int64): Integer;
    function DeliverQueuedFrame(out idx: Int64): Boolean;
    function DecodeOneAU(const index: Int64; out img: TPlanarImage): Boolean;
    function BuildRaster(out r: TMRaster): Boolean;
    function Get_Decoded_Raster: TMRaster;
    function Get_SpsInfo: TSpsInfo;
    function Get_PpsInfo: TPpsInfo;
    procedure SetDecoderThreadCount(v: Integer);
    procedure SetDecoderMultithreadEnabled(v: Boolean);
    function GetDbgSliceMs: Double;
    function GetDbgDeblockMs: Double;
    function GetDbgExportMs: Double;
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
    { True when the stream SPS carried a parsed VUI timing block. Streams
      produced by TH265_Writer after the VUI addition set this to True. }
    property PSF_From_Stream: Boolean read FPSFValid;
    { Playback frame rate in frames per second. Comes from SPS VUI timing when
      present, otherwise falls back to 25; assign after OpenVideo to override. }
    property FrameRate: Double read FStreamPSF write FStreamPSF;
    { Parsed first SPS and PPS of the stream, exposed for HEVC stream
      inspectors. HasSpsInfo/HasPpsInfo report whether parsing succeeded. }
    property SpsInfo: TSpsInfo read Get_SpsInfo;
    property PpsInfo: TPpsInfo read Get_PpsInfo;
    property HasSpsInfo: Boolean read FHasSpsInfo;
    property HasPpsInfo: Boolean read FHasPpsInfo;
    { Decoder tuning; assign before SeekFrame or the next sequential decode.
      DecoderLoopFilterEnabled=False skips HEVC in-loop deblocking for analysis;
      DecoderDeblockOverride=True substitutes the supplied beta/tc offsets. }
    property DecoderLoopFilterEnabled: Boolean read FDecoderLoopFilterEnabled write FDecoderLoopFilterEnabled;
    property DecoderDeblockOverride: Boolean read FDecoderDeblockOverride write FDecoderDeblockOverride;
    property DecoderBetaOffsetDiv2: Integer read FDecoderBetaOffsetDiv2 write FDecoderBetaOffsetDiv2;
    property DecoderTcOffsetDiv2: Integer read FDecoderTcOffsetDiv2 write FDecoderTcOffsetDiv2;
    { Decoder threading; mirrors TH264_Reader.DecoderThreadCount. 1 (default)
      is the sequential decoder. N > 1 decodes consecutive pictures in
      parallel: this H.265 subset is intra-only, every access unit is a key
      picture, so a batch of N pictures can run on N independent decoder
      instances and still be handed out in stream order. That scales even a
      single-slice stream across physical cores. The main decoder additionally
      receives the same thread count so its slice/deblock lanes help a single
      remaining picture and Seek pre-roll. Applies from the next decoded
      picture; Seek/SeekFrame also rebuilds the decoder pool. }
    property DecoderThreadCount: Integer read FDecoderThreadCount write SetDecoderThreadCount;
    property DecoderMultithreadEnabled: Boolean read FDecoderMultithreadEnabled write SetDecoderMultithreadEnabled;
    { Last decoded picture phase timings from the active decoder, in ms:
      slice segments (all workers), in-loop deblocking, and the picture copy
      returned by Decode. Zero before the first decode / after Close. }
    property DbgSliceMs: Double read GetDbgSliceMs;
    property DbgDeblockMs: Double read GetDbgDeblockMs;
    property DbgExportMs: Double read GetDbgExportMs;
    { YV12 planes of the frame most recently returned by NextFrame/ReadFrame;
      nil before the first frame. }
    property Decoded_Image: TPlanarImage read FCurrentImage;
    { BGRA conversion of Decoded_Image at native stream size. }
    property Decoded_Raster: TMRaster read Get_Decoded_Raster;
    property KeyFrameCount: Int64 read FKeyCount;

    constructor Create(const VideoSource_: TPascalString); overload;
    constructor Create(const Prefix_Info_, VideoSource_: TPascalString); overload;
    { Opens an Annex-B elementary stream from an already open, seekable
      TCore_Stream. SourceName_ is used only in error and status messages. }
    constructor CreateFromStream(const Stream: TCore_Stream; const SourceName_: TPascalString); overload;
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
    function Frame_NalType(const index: Int64): Integer;

    property PSF: Double read CurrentStream_PerSecond_Frame;
    property PSFRound: integer read CurrentStream_PerSecond_FrameRound;
    property RoundPSF: integer read CurrentStream_PerSecond_FrameRound;
    property PSF_I: integer read CurrentStream_PerSecond_FrameRound;
  end;

  { Compatibility facade for the previous file-oriented H.265 reader. New code
    should use TH265_Reader, which decodes incrementally, seeks by key frame
    and fits the output to any rectangle. }
  TH265DecStats = record
    FrameCount  : Integer;
    Width       : Integer;
    Height      : Integer;
    BitstreamSize : Int64;
    DecodeMs    : Integer;
  end;

  TH265Reader___ = class
  private
    FFileName   : string;
    FError      : string;
    FOpen       : Boolean;
    FFrames     : array of TPlanarImage;
    FWidth      : Integer;
    FHeight     : Integer;
    FFrameRate  : Double;
    FStats      : TH265DecStats;
    function  GetFrameCount: Integer;
    function  GetFrame(index: Integer): TPlanarImage;
  public
    constructor Create;
    destructor  Destroy; override;
    { Records the path only; no decoding happens until Decode() is called. }
    function  Open(const FileName: string): Boolean;
    function  Decode: Boolean;
    procedure Close;
    function  FrameImage(const index: Integer): TPlanarImage;
    property  FileName: string read FFileName;
    property  Error: string read FError;
    property  Width: Integer read FWidth;
    property  Height: Integer read FHeight;
    property  FrameRate: Double read FFrameRate write FFrameRate;
    property  FrameCount: Integer read GetFrameCount;
    property  Stats: TH265DecStats read FStats;
  end;

implementation

type
  { One frame of a frame-parallel batch. The worker owns nothing except the
    reference to the reader; the reader owns the decoder pool and the result
    arrays, and every worker writes only its own slot. }
  TH265BatchWorker = class(TThread)
  public
    FReader: TH265_Reader;
    FSlot: Integer;
    FIndex: Int64;
    FDecoder: TH265Decoder;
  protected
    procedure Execute; override;
  end;

procedure TH265BatchWorker.Execute;
var
  img: TPlanarImage;
  err: SystemString;
  ok: Boolean;
begin
  img := nil;
  err := '';
  ok := FReader.DecodeFrameWith(FDecoder, FIndex, img, err);
  FReader.FBatchImages[FSlot] := img;
  FReader.FBatchErrs[FSlot] := err;
  if not ok and (err = '') then
      FReader.FBatchErrs[FSlot] := Format('H.265 decode failed at frame %d', [FIndex]);
end;

function TH265_Reader.FindStartCode(const p: PByte; const startPos, total: Int64;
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
          { Prefer the 4-byte start code when the run of zeros is longer, so
            the extra leading zero belongs to the start code prefix and not to
            the previous NAL unit. }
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

procedure TH265_Reader.AddFrameEntry(const offset: Int64; const size: Int32;
  const isKey, hasParams: Boolean; const nalType: Integer);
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
  FFrames[FFrameCount].HasParams := hasParams;
  FFrames[FFrameCount].NalType := nalType;
  { Dynamic array assignment shares the reference; RebuildParamSnapshot
    always installs a fresh array so earlier snapshots stay intact. }
  FFrames[FFrameCount].ParamBytes := FParamSnapshot;
  inc(FFrameCount);
  if isKey then
      inc(FKeyCount);
end;

{ Copy one raw NAL unit (without its start code, with its 2-byte NAL header)
  into dst so the parameter-set snapshot can be rebuilt. }
procedure TH265_Reader.StoreNal(const payloadStart, payloadEnd: Int64; var dst: TBytes);
var
  n: Integer;
  p: PByte;
begin
  n := Integer(payloadEnd - payloadStart);
  SetLength(dst, n);
  if n > 0 then
    begin
      p := PByte(FData.Memory) + payloadStart;
      CopyPtr(p, @dst[0], n);
    end;
end;

procedure TH265_Reader.RebuildParamSnapshot;
var
  nals: array[0..2] of TBytes;
  tmp: TBytes;
  i, total, ofs: Integer;
begin
  nals[0] := FCurVps;
  nals[1] := FCurSps;
  nals[2] := FCurPps;
  total := 0;
  for i := 0 to 2 do
    if Length(nals[i]) > 0 then
        Inc(total, 4 + Length(nals[i]));
  SetLength(tmp, total);
  ofs := 0;
  for i := 0 to 2 do
    if Length(nals[i]) > 0 then
      begin
        tmp[ofs] := 0; tmp[ofs + 1] := 0; tmp[ofs + 2] := 0; tmp[ofs + 3] := 1;
        Inc(ofs, 4);
        CopyPtr(@nals[i][0], @tmp[ofs], Length(nals[i]));
        Inc(ofs, Length(nals[i]));
      end;
  FParamSnapshot := tmp;
end;

{ Parse one complete SPS NAL unit (2-byte NAL header included, start code
  excluded) through the same unescape/parser pair the decoder uses, so
  emulation-prevention bytes are removed identically. Records the picture
  geometry, keeps the parsed SPS for stream inspectors, and reads VUI timing
  (vui_time_scale / vui_num_units_in_tick) when present. }
function TH265_Reader.ParseSPSNal(const payloadStart, payloadEnd: Int64): Boolean;
var
  p: PByte;
  bodyLen, rbspLen: Integer;
  rbsp: TBytes;
  br: TBitReader;
  sps: TSpsInfo;
begin
  Result := False;
  bodyLen := Integer(payloadEnd - payloadStart) - 2;  // skip 2-byte NAL header
  if bodyLen <= 0 then
      Exit;
  p := PByte(FData.Memory) + payloadStart + 2;
  SetLength(rbsp, bodyLen + 8);
  rbspLen := UnescapeRBSP(p, bodyLen, @rbsp[0]);
  FillChar(sps, SizeOf(sps), 0);
  br := TBitReader.Create(@rbsp[0], rbspLen);
  try
    try
      ParseSPS(br, sps);
    except
      Exit(False);
    end;
  finally
    br.Free;
  end;
  if (not sps.Valid) or (sps.Width <= 0) or (sps.Height <= 0) then
      Exit;
  FStreamWidth := sps.Width;
  FStreamHeight := sps.Height;
  FSpsInfo := sps;
  FHasSpsInfo := True;
  if sps.VuiTimingPresent and (sps.NumUnitsInTick > 0) and (sps.TimeScale > 0) then
    begin
      FStreamPSF := sps.TimeScale / sps.NumUnitsInTick;
      FPSFValid := True;
    end
  else
    begin
      FStreamPSF := 25.0;
      FPSFValid := False;
    end;
  Result := True;
end;

{ Parse the first PPS so DecoderLab-style tools can show HEVC-specific PPS
  controls (init QP, per-plane chroma offsets, deblocking switches). PPS
  parsing failures never prevent playback; they just leave HasPpsInfo False. }
function TH265_Reader.ParsePPSNal(const payloadStart, payloadEnd: Int64): Boolean;
var
  p: PByte;
  bodyLen, rbspLen: Integer;
  rbsp: TBytes;
  br: TBitReader;
  pps: TPpsInfo;
begin
  Result := False;
  if not FHasSpsInfo then Exit;
  bodyLen := Integer(payloadEnd - payloadStart) - 2;
  if bodyLen <= 0 then Exit;
  p := PByte(FData.Memory) + payloadStart + 2;
  SetLength(rbsp, bodyLen + 8);
  rbspLen := UnescapeRBSP(p, bodyLen, @rbsp[0]);
  FillChar(pps, SizeOf(pps), 0);
  br := TBitReader.Create(@rbsp[0], rbspLen);
  try
    try
      ParsePPS(br, pps, FSpsInfo);
    except
      Exit(False);
    end;
  finally
    br.Free;
  end;
  if not pps.Valid then Exit;
  FPpsInfo := pps;
  FHasPpsInfo := True;
  Result := True;
end;

{ Scan the loaded stream once and turn the Annex-B NAL units into access unit
  ranges. H.265 boundary rule (7.4.2.4.4): a new access unit starts at the
  first non-VCL NAL unit that follows a VCL NAL unit, or at the first VCL NAL
  unit whose first_slice_segment_in_pic_flag is 1 when the current access unit
  already contains a VCL NAL unit. }
procedure TH265_Reader.BuildIndex;
var
  p: PByte;
  total, scPos, scLen, nextSC, nextLen, payloadStart, payloadEnd, auStart: Int64;
  hasNext, haveVCL, isVCL, firstSlice, auKey: Boolean;
  auHasSps, auHasPps: Boolean;
  nalType, layerId, tid, auNalType: Integer;
  entrySize: Int64;
begin
  FFrames := nil;
  FFrameCount := 0;
  FKeyCount := 0;
  FStreamWidth := 0;
  FStreamHeight := 0;
  FStreamPSF := 25.0;
  FPSFValid := False;
  FillChar(FSpsInfo, SizeOf(FSpsInfo), 0);
  FillChar(FPpsInfo, SizeOf(FPpsInfo), 0);
  FHasSpsInfo := False;
  FHasPpsInfo := False;
  FCurVps := nil;
  FCurSps := nil;
  FCurPps := nil;
  FParamSnapshot := nil;
  p := PByte(FData.Memory);
  total := FData.Size;
  if not FindStartCode(p, 0, total, scPos, scLen) then
    begin
      FLastError := 'no Annex-B start code found';
      Exit;
    end;
  auStart := scPos;
  haveVCL := False;
  auKey := False;
  auHasSps := False;
  auHasPps := False;
  auNalType := -1;
  repeat
    payloadStart := scPos + scLen;
    hasNext := FindStartCode(p, payloadStart, total, nextSC, nextLen);
    if hasNext then
        payloadEnd := nextSC
    else
        payloadEnd := total;
    { Trailing zero bytes belong to the next start code prefix (or to
      trailing_zero_8bits at end of stream), not to this NAL unit. }
    while (payloadEnd > payloadStart) and (p[payloadEnd - 1] = 0) do
        dec(payloadEnd);
    if payloadEnd - payloadStart >= 2 then
      begin
        nalType := (p[payloadStart] shr 1) and $3F;
        layerId := ((p[payloadStart] and 1) shl 5) or (p[payloadStart + 1] shr 3);
        tid := p[payloadStart + 1] and 7;
        isVCL := nalType <= 31;
        { first_slice_segment_in_pic_flag is the first bit of the slice RBSP,
          which begins right after the 2-byte NAL header. }
        firstSlice := isVCL and ((payloadEnd - payloadStart) >= 3) and
          ((p[payloadStart + 2] and $80) <> 0);

        { Ignore non-base-layer or zero-temporal-id NAL units: the decoder
          does the same, and counting them as pictures would desync the index. }
        if (layerId = 0) and (tid <> 0) then
          begin
            if haveVCL and ((not isVCL) or firstSlice) then
              begin
                entrySize := scPos - auStart;
                if entrySize > 0 then
                    AddFrameEntry(auStart, Int32(entrySize), auKey, auHasSps and auHasPps, auNalType);
                auStart := scPos;
                haveVCL := False;
                auKey := False;
                auHasSps := False;
                auHasPps := False;
                auNalType := -1;
              end;

            if isVCL then
              begin
                if not haveVCL then auNalType := nalType;
                haveVCL := True;
                { Key frames of the supported subset: both IDR flavours and
                  CRA. The decoder rejects BLA pictures, so they are not
                  advertised as random-access points here. }
                if (nalType = NAL_IDR_W_RADL) or (nalType = NAL_IDR_N_LP) or
                   (nalType = NAL_CRA_NUT) then
                    auKey := True;
              end
            else if nalType = NAL_VPS then
              begin
                StoreNal(payloadStart, payloadEnd, FCurVps);
                RebuildParamSnapshot;
              end
            else if nalType = NAL_SPS then
              begin
                StoreNal(payloadStart, payloadEnd, FCurSps);
                RebuildParamSnapshot;
                auHasSps := True;
                if FStreamWidth <= 0 then
                    ParseSPSNal(payloadStart, payloadEnd);
              end
            else if nalType = NAL_PPS then
              begin
                StoreNal(payloadStart, payloadEnd, FCurPps);
                RebuildParamSnapshot;
                auHasPps := True;
                if FHasSpsInfo and (not FHasPpsInfo) then
                    ParsePPSNal(payloadStart, payloadEnd);
              end;
          end;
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
          AddFrameEntry(auStart, Int32(entrySize), auKey, auHasSps and auHasPps, auNalType);
    end;
  if (FStreamWidth <= 0) or (FStreamHeight <= 0) then
    begin
      if FLastError = '' then
          FLastError := 'no valid SPS found in stream';
    end;
end;

constructor TH265_Reader.Create(const VideoSource_: TPascalString);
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
  FDecoderLoopFilterEnabled := True;
  FDecoderDeblockOverride := False;
  FDecoderBetaOffsetDiv2 := 0;
  FDecoderTcOffsetDiv2 := 0;
  FDecoderThreadCount := 1;
  FDecoderMultithreadEnabled := False;
  FNextDecodeIndex := 0;
  FPendingIndex := -1;
  OpenVideo(VideoSource_);
end;

constructor TH265_Reader.Create(const Prefix_Info_, VideoSource_: TPascalString);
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
  FDecoderLoopFilterEnabled := True;
  FDecoderDeblockOverride := False;
  FDecoderBetaOffsetDiv2 := 0;
  FDecoderTcOffsetDiv2 := 0;
  FDecoderThreadCount := 1;
  FDecoderMultithreadEnabled := False;
  FNextDecodeIndex := 0;
  FPendingIndex := -1;
  OpenVideo(VideoSource_);
end;

destructor TH265_Reader.Destroy;
begin
  CloseVideo;
  inherited Destroy;
end;

procedure TH265_Reader.OpenStream(const Stream: TCore_Stream;
  const SourceName_: TPascalString);
begin
  CloseVideo;
  FVideoSource := SourceName_;
  FLastError := '';
  if Stream = nil then
    begin
      FLastError := 'stream is nil';
      DoStatus('%sH265 reader: %s', [Prefix_info, FLastError]);
      Exit;
    end;
  try
    FData := TMS64.Create;
    Stream.Position := 0;
    FData.LoadFromStream(Stream);
    if FData.Size < 8 then
      begin
        FLastError := 'stream is too small: ' + FVideoSource.Text;
        DoStatus('%sH265 reader: %s', [Prefix_info, FLastError]);
        CloseVideo;
        Exit;
      end;
    BuildIndex;
    if FLastError <> '' then
      begin
        DoStatus('%sH265 reader: %s', [Prefix_info, FLastError]);
        CloseVideo;
        Exit;
      end;
    if FFrameCount <= 0 then
      begin
        FLastError := 'no H.265 access units found';
        DoStatus('%sH265 reader: %s', [Prefix_info, FLastError]);
        CloseVideo;
        Exit;
      end;
    if (FStreamWidth <= 0) or (FStreamHeight <= 0) then
      begin
        FLastError := 'no valid SPS found in stream';
        DoStatus('%sH265 reader: %s', [Prefix_info, FLastError]);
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
        DoStatus('%sH265 reader: open failed: %s', [Prefix_info, e.Message]);
        CloseVideo;
      end;
  end;
end;

procedure TH265_Reader.OpenVideo(const VideoSource_: TPascalString);
var
  fs: TCore_FileStream;
begin
  CloseVideo;
  FVideoSource := VideoSource_;
  FLastError := '';
  if not FileExists(FVideoSource.Text) then
    begin
      FLastError := 'file not found: ' + FVideoSource.Text;
      DoStatus('%sH265 reader: %s', [Prefix_info, FLastError]);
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
        DoStatus('%sH265 reader: open failed: %s', [Prefix_info, e.Message]);
        CloseVideo;
      end;
  end;
end;

constructor TH265_Reader.CreateFromStream(const Stream: TCore_Stream;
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
  FDecoderLoopFilterEnabled := True;
  FDecoderDeblockOverride := False;
  FDecoderBetaOffsetDiv2 := 0;
  FDecoderTcOffsetDiv2 := 0;
  FDecoderThreadCount := 1;
  FDecoderMultithreadEnabled := False;
  FNextDecodeIndex := 0;
  FPendingIndex := -1;
  OpenStream(Stream, SourceName_);
end;

procedure TH265_Reader.CloseVideo;
var
  i: Integer;
begin
  ClearBatch;
  for i := 0 to Length(FDecoderPool) - 1 do
    if FDecoderPool[i] <> nil then
      begin
        FDecoderPool[i].Free;
        FDecoderPool[i] := nil;
      end;
  FDecoderPool := nil;
  if FDecoder <> nil then
    begin
      FDecoder.Free;
      FDecoder := nil;
    end;
  if FPendingImage <> nil then
    begin
      FPendingImage.Free;
      FPendingImage := nil;
    end;
  if FCurrentImage <> nil then
    begin
      FCurrentImage.Free;
      FCurrentImage := nil;
    end;
  DisposeObject(FNativeRaster);
  FNativeRaster := nil;
  DisposeObject(FOutRaster);
  FOutRaster := nil;
  DisposeObject(FData);
  FData := nil;
  FFrames := nil;
  FCurVps := nil;
  FCurSps := nil;
  FCurPps := nil;
  FParamSnapshot := nil;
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

procedure TH265_Reader.ResetDecoderState;
var
  i: Integer;
begin
  ClearBatch;
  for i := 0 to Length(FDecoderPool) - 1 do
    if FDecoderPool[i] <> nil then
      begin
        FDecoderPool[i].Free;
        FDecoderPool[i] := nil;
      end;
  FDecoderPool := nil;
  if FDecoder <> nil then
    begin
      FDecoder.Free;
      FDecoder := nil;
    end;
  FDecoder := TH265Decoder.Create;
  FDecoder.ThreadCount := FDecoderThreadCount;
  FDecoder.LoopFilterEnabled := FDecoderLoopFilterEnabled;
  FDecoder.DeblockOverride := FDecoderDeblockOverride;
  FDecoder.DeblockBetaOffsetDiv2 := FDecoderBetaOffsetDiv2;
  FDecoder.DeblockTcOffsetDiv2 := FDecoderTcOffsetDiv2;
  if FPendingImage <> nil then
    begin
      FPendingImage.Free;
      FPendingImage := nil;
    end;
  FPendingIndex := -1;
  FNextDecodeIndex := 0;
  FDecodeFailed := False;
end;

procedure TH265_Reader.SetDecoderThreadCount(v: Integer);
begin
  if v < 1 then v := 1;
  if v > 64 then v := 64;
  FDecoderThreadCount := v;
  FDecoderMultithreadEnabled := v > 1;
  if FDecoder <> nil then
      FDecoder.ThreadCount := v;
end;

procedure TH265_Reader.SetDecoderMultithreadEnabled(v: Boolean);
begin
  if v then
  begin
    if FDecoderThreadCount < 2 then FDecoderThreadCount := 2;
    FDecoderMultithreadEnabled := True;
  end
  else
  begin
    FDecoderThreadCount := 1;
    FDecoderMultithreadEnabled := False;
  end;
  if FDecoder <> nil then
      FDecoder.ThreadCount := FDecoderThreadCount;
end;

function TH265_Reader.GetDbgSliceMs: Double;
begin
  if FDecoder = nil then Result := 0 else Result := FDecoder.DbgSliceMs;
end;

function TH265_Reader.GetDbgDeblockMs: Double;
begin
  if FDecoder = nil then Result := 0 else Result := FDecoder.DbgDeblockMs;
end;

function TH265_Reader.GetDbgExportMs: Double;
begin
  if FDecoder = nil then Result := 0 else Result := FDecoder.DbgExportMs;
end;

procedure TH265_Reader.ReplaceCurrentImage(img: TPlanarImage);
begin
  if img = FCurrentImage then
      Exit;
  if FCurrentImage <> nil then
    begin
      FCurrentImage.Free;
      FCurrentImage := nil;
    end;
  FCurrentImage := img;
end;

procedure TH265_Reader.ClearBatch;
var
  i: Integer;
begin
  for i := 0 to Length(FBatchImages) - 1 do
    if FBatchImages[i] <> nil then
      begin
        FBatchImages[i].Free;
        FBatchImages[i] := nil;
      end;
  FBatchImages := nil;
  FBatchIndices := nil;
  FBatchErrs := nil;
  FBatchHead := 0;
  FBatchTail := 0;
end;

function TH265_Reader.GetPoolDecoder(slot: Integer): TH265Decoder;
var
  oldLen, i: Integer;
begin
  if slot >= Length(FDecoderPool) then
    begin
      oldLen := Length(FDecoderPool);
      SetLength(FDecoderPool, slot + 1);
      for i := oldLen to slot do
        FDecoderPool[i] := nil;
    end;
  if FDecoderPool[slot] = nil then
    begin
      FDecoderPool[slot] := TH265Decoder.Create;
      { Frame-parallel batches put the parallelism at picture level, so each
        pool decoder stays single-threaded and independent. }
      FDecoderPool[slot].ThreadCount := 1;
      FDecoderPool[slot].LoopFilterEnabled := FDecoderLoopFilterEnabled;
      FDecoderPool[slot].DeblockOverride := FDecoderDeblockOverride;
      FDecoderPool[slot].DeblockBetaOffsetDiv2 := FDecoderBetaOffsetDiv2;
      FDecoderPool[slot].DeblockTcOffsetDiv2 := FDecoderTcOffsetDiv2;
    end;
  Result := FDecoderPool[slot];
end;

{ Decode one access unit with the supplied decoder, returning image/error
  through local results only. Safe to call concurrently on distinct decoders:
  all shared reader fields are read-only here. }
function TH265_Reader.DecodeFrameWith(dec: TH265Decoder; const index: Int64;
  out img: TPlanarImage; out errMsg: SystemString): Boolean;
var
  entry: TH265FrameEntry;
  pEntry: PByte;
  au: TBytes;
  paramLen: Integer;
begin
  img := nil;
  errMsg := '';
  Result := False;
  if (index < 0) or (index >= FFrameCount) then
      Exit;
  if dec = nil then
    begin
      errMsg := 'decoder is not available';
      Exit;
    end;
  entry := FFrames[index];
  if entry.Size <= 0 then
      Exit(True);  // empty unit: skip silently
  pEntry := PByte(FData.Memory) + entry.Offset;
  if entry.HasParams or (Length(entry.ParamBytes) = 0) then
    begin
      SetLength(au, entry.Size);
      CopyPtr(pEntry, @au[0], entry.Size);
    end
  else
    begin
      paramLen := Length(entry.ParamBytes);
      SetLength(au, paramLen + entry.Size);
      CopyPtr(@entry.ParamBytes[0], @au[0], paramLen);
      CopyPtr(pEntry, @au[paramLen], entry.Size);
    end;
  try
    img := dec.Decode(au);
  except
    on e: Core_Exception do
      begin
        img := nil;
        errMsg := Format('H.265 decode error at frame %d: %s', [index, e.Message]);
        Exit(False);
      end;
  end;
  if img = nil then
    begin
      errMsg := Format('H.265 decoder produced no picture at frame %d', [index]);
      Exit(False);
    end;
  Result := True;
end;

{ Decode one access unit sequentially on the main decoder and route errors to
  the reader state, matching the historical behaviour. }
function TH265_Reader.DecodeOneAU(const index: Int64; out img: TPlanarImage): Boolean;
var
  errMsg: SystemString;
  context: string;
begin
  img := nil;
  Result := False;
  if (index < 0) or (index >= FFrameCount) then
      Exit;
  if not DecodeFrameWith(FDecoder, index, img, errMsg) then
    begin
      if errMsg = '' then
          errMsg := Format('H.265 decode error at frame %d', [index]);
      FLastError := errMsg;
      FDecodeFailed := True;
      context := Prefix_info + FLastError;
      DoStatus('%s', [context]);
      Exit(False);
    end;
  if img <> nil then
      inc(Decoded_Memory_Size, Int64(img.Width) * Int64(img.Height) * 3 div 2);
  Result := True;
end;

{ How many consecutive access units can be decoded together in one batch. }
function TH265_Reader.BatchFrameCount(const firstIndex: Int64): Integer;
var
  remaining, bytesPerFrame, maxByMem: Int64;
begin
  Result := 0;
  if FDecoderThreadCount <= 1 then
      Exit;
  remaining := FFrameCount - firstIndex;
  if remaining <= 0 then
      Exit;
  bytesPerFrame := Int64(FStreamWidth) * Int64(FStreamHeight) * 3 div 2;
  if bytesPerFrame <= 0 then
      maxByMem := FDecoderThreadCount
  else
      maxByMem := 268435456 div bytesPerFrame;  // keep the batch under ~256 MB
  if maxByMem < 1 then
      maxByMem := 1;
  Result := FDecoderThreadCount;
  if Int64(Result) > remaining then
      Result := Integer(remaining);
  if Int64(Result) > maxByMem then
      Result := Integer(maxByMem);
  if Result > 32 then
      Result := 32;
end;

{ Decode `count` access units in parallel, one worker per picture. Results stay
  in the batch queue and are handed out in stream order by DeliverQueuedFrame. }
procedure TH265_Reader.DecodeBatch(const firstIndex: Int64; count: Integer);
var
  workers: array of TH265BatchWorker;
  i: Integer;
begin
  ClearBatch;
  SetLength(FBatchIndices, count);
  SetLength(FBatchImages, count);
  SetLength(FBatchErrs, count);
  for i := 0 to count - 1 do
    begin
      FBatchIndices[i] := firstIndex + i;
      FBatchImages[i] := nil;
      FBatchErrs[i] := '';
    end;
  FBatchHead := 0;
  FBatchTail := count;

  SetLength(workers, count);
  for i := 0 to count - 1 do
    begin
      workers[i] := TH265BatchWorker.Create(True);
      workers[i].FReader := Self;
      workers[i].FSlot := i;
      workers[i].FIndex := firstIndex + i;
      workers[i].FDecoder := GetPoolDecoder(i);
      workers[i].Start;
    end;
  for i := 0 to count - 1 do
    begin
      workers[i].WaitFor;
      workers[i].Free;
    end;
  workers := nil;
end;

{ Pop the next usable picture from the batch queue, preserving stream order and
  deferring a per-frame error until that frame's turn. }
function TH265_Reader.DeliverQueuedFrame(out idx: Int64): Boolean;
var
  img: TPlanarImage;
  err: SystemString;
  context: string;
begin
  Result := False;
  idx := -1;
  while FBatchHead < FBatchTail do
    begin
      idx := FBatchIndices[FBatchHead];
      img := FBatchImages[FBatchHead];
      err := FBatchErrs[FBatchHead];
      FBatchImages[FBatchHead] := nil;
      Inc(FBatchHead);
      if err <> '' then
        begin
          FLastError := err;
          FDecodeFailed := True;
          context := Prefix_info + FLastError;
          DoStatus('%s', [context]);
          Exit(False);
        end;
      if img <> nil then
        begin
          inc(Decoded_Memory_Size, Int64(img.Width) * Int64(img.Height) * 3 div 2);
          ReplaceCurrentImage(img);
          Current_Frame := idx;
          if FStreamPSF > 0 then
              Current := Current_Frame / FStreamPSF
          else
              Current := 0;
          Exit(True);
        end;
    end;
end;

function TH265_Reader.NextFrame: Boolean;
var
  img: TPlanarImage;
  idx: Int64;
  cnt: Integer;
begin
  Result := False;
  if (not FOpened) or FDecodeFailed then
      Exit;
  { A frame prepared by Seek/SeekFrame is handed out first, exactly once. }
  if FPendingImage <> nil then
    begin
      img := FPendingImage;
      FPendingImage := nil;
      idx := FPendingIndex;
      FPendingIndex := -1;
      ReplaceCurrentImage(img);
      Current_Frame := idx;
      if FStreamPSF > 0 then
          Current := Current_Frame / FStreamPSF
      else
          Current := 0;
      Result := True;
      Exit;
    end;
  { Already decoded frames waiting in the frame-parallel batch queue. }
  if FBatchHead < FBatchTail then
    begin
      Result := DeliverQueuedFrame(idx);
      Exit;
    end;
  while FNextDecodeIndex < FFrameCount do
    begin
      idx := FNextDecodeIndex;
      if FDecoderThreadCount > 1 then
        begin
          cnt := BatchFrameCount(idx);
          if cnt > 1 then
            begin
              DecodeBatch(idx, cnt);
              FNextDecodeIndex := idx + cnt;
              if DeliverQueuedFrame(idx) then
                begin
                  Result := True;
                  Exit;
                end;
              if FDecodeFailed then
                  Exit;
              Continue;
            end;
        end;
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
function TH265_Reader.BuildRaster(out r: TMRaster): Boolean;
begin
  Result := False;
  r := nil;
  if FCurrentImage = nil then
      Exit;
  if FNativeRaster = nil then
      FNativeRaster := TMRaster.Create;
  PlanarToRaster(FCurrentImage, FNativeRaster);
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

function TH265_Reader.Get_Decoded_Raster: TMRaster;
begin
  Result := nil;
  if FCurrentImage = nil then
      Exit;
  if FNativeRaster = nil then
      FNativeRaster := TMRaster.Create;
  PlanarToRaster(FCurrentImage, FNativeRaster);
  Result := FNativeRaster;
end;

procedure TH265_Reader.ResetFit(NewWidth, NewHeight: integer);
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

function TH265_Reader.ReadFrame(primary_output: TMRaster; RasterizationCopy_: Boolean): Boolean;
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

procedure TH265_Reader.SeekFrame(const index: Int64);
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

  if FPendingImage <> nil then
    begin
      FPendingImage.Free;
      FPendingImage := nil;
    end;
  FPendingIndex := -1;

  { Nearest key frame at or before the target. Every key frame restarts the
    decoder state, so decoding can begin there without earlier access units. }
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
      if img <> nil then
          img.Free;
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

procedure TH265_Reader.Seek(second: Double);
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

function TH265_Reader.Total: Double;
begin
  if (not FOpened) or (FStreamPSF <= 0) then
      Result := 0
  else
      Result := FFrameCount / FStreamPSF;
end;

function TH265_Reader.CurrentStream_Total_Frame: int64;
begin
  Result := FFrameCount;
end;

function TH265_Reader.CurrentStream_PerSecond_Frame(): Double;
begin
  if FStreamPSF > 0 then
      Result := FStreamPSF
  else
      Result := 25.0;
end;

function TH265_Reader.CurrentStream_PerSecond_FrameRound(): integer;
begin
  Result := Round(CurrentStream_PerSecond_Frame());
end;

function TH265_Reader.Frame_Is_KeyFrame(const index: Int64): Boolean;
begin
  Result := (index >= 0) and (index < FFrameCount) and FFrames[index].IsKey;
end;

function TH265_Reader.Frame_NalType(const index: Int64): Integer;
begin
  if (index >= 0) and (index < FFrameCount) then
      Result := FFrames[index].NalType
  else
      Result := -1;
end;

function TH265_Reader.Get_SpsInfo: TSpsInfo;
begin
  Result := FSpsInfo;
end;

function TH265_Reader.Get_PpsInfo: TPpsInfo;
begin
  Result := FPpsInfo;
end;

{ ===================== TH265Reader___ compatibility facade ===================== }

constructor TH265Reader___.Create;
begin
  inherited Create;
  FFileName := '';
  FError := '';
  FOpen := False;
  FWidth := 0;
  FHeight := 0;
  FFrameRate := 25;
  FillChar(FStats, SizeOf(FStats), 0);
end;

destructor TH265Reader___.Destroy;
begin
  Close;
  inherited Destroy;
end;

procedure TH265Reader___.Close;
var
  i: Integer;
begin
  for i := 0 to High(FFrames) do
    if FFrames[i] <> nil then
        FFrames[i].Free;
  SetLength(FFrames, 0);
  FOpen := False;
  FWidth := 0;
  FHeight := 0;
  FillChar(FStats, SizeOf(FStats), 0);
end;

function TH265Reader___.Open(const FileName: string): Boolean;
begin
  Close;
  FFileName := FileName;
  FError := '';
  FOpen := True;
  Result := True;
  if not FileExists(FileName) then
    begin
      FError := 'file not found: ' + FileName;
      FOpen := False;
      Result := False;
    end;
end;

function TH265Reader___.Decode: Boolean;
var
  rd: TH265_Reader;
  t0: TDateTime;
  img: TPlanarImage;
  fs: TCore_FileStream;
  bitSize: Int64;
begin
  Result := False;
  if not FOpen then
    begin
      FError := 'reader: no input file';
      Exit;
    end;
  Close;
  FOpen := True;
  FError := '';
  rd := TH265_Reader.Create(TPascalString(FFileName));
  try
    if not rd.Opened then
      begin
        FError := rd.LastError;
        Exit;
      end;
    rd.FrameRate := FFrameRate;
    t0 := Now;
    while rd.NextFrame do
      begin
        img := rd.Decoded_Image.Clone;
        SetLength(FFrames, Length(FFrames) + 1);
        FFrames[High(FFrames)] := img;
      end;
    if rd.LastError <> '' then
      begin
        FError := rd.LastError;
        Exit;
      end;
    FWidth := rd.StreamWidth;
    FHeight := rd.StreamHeight;
    FStats.FrameCount := Length(FFrames);
    FStats.Width := FWidth;
    FStats.Height := FHeight;
    try
      fs := TCore_FileStream.Create(FFileName, fmOpenRead or fmShareDenyNone);
      try
        bitSize := fs.Size;
      finally
        fs.Free;
      end;
    except
      bitSize := 0;
    end;
    FStats.BitstreamSize := bitSize;
    FStats.DecodeMs := MilliSecondsBetween(t0, Now);
    Result := Length(FFrames) > 0;
    if not Result then
        FError := 'no frames decoded';
  finally
    rd.Free;
  end;
end;

function TH265Reader___.GetFrameCount: Integer;
begin
  Result := Length(FFrames);
end;

function TH265Reader___.GetFrame(index: Integer): TPlanarImage;
begin
  if (index >= 0) and (index < Length(FFrames)) then
      Result := FFrames[index]
  else
      Result := nil;
end;

function TH265Reader___.FrameImage(const index: Integer): TPlanarImage;
begin
  Result := GetFrame(index);
end;

end.
