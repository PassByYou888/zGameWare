unit GW.h265.Decoder;
{ H.265/HEVC decoder for the bitstream subset this codec produces: eight bit
  4:2:0, IDR pictures, one or more slice segments per picture (slice-parallel
  encoding in TH265Encoder), coding tree blocks of 16x16 with one
  coding unit each, one luma transform block sized like the coding unit and one
  chroma block of half that size, planar intra prediction only.

  Every syntax element is read in the order the reference decoder uses, so the
  arithmetic decoder stays in step with the validated encoder.

  Multithreaded decode mirrors TH264Decoder:
  * ThreadCount = 1 (default) keeps the original sequential path.
  * ThreadCount = N > 1 decodes the slice segments of one picture in parallel
    on a persistent worker pool (one independent CABAC decoder, context array
    and scratch buffers per slice), then runs the in-loop deblocking filter
    with DeblockPictureMT. Slice segments produced by the encoder start on CTB
    row boundaries and intra prediction treats rows above the slice's top row
    as unavailable, so segments never share prediction pixels or mode-map rows.
  * Slice jobs are collected until the picture (access unit) ends; parameter
    set changes and a new first_slice_in_pic flush the pending picture first.
  * Debug traces (H265_DEC_TRACE / H265_BINLOG) force the sequential path so
    log ordering stays deterministic. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, SyncObjs,
  {$IFDEF MSWINDOWS}Windows,{$ENDIF}
  {$IFDEF LINUX}Linux, UnixType,{$ENDIF}
  Z.Core, GW.h265.Types, GW.h265.Tables, GW.h265.BitStream,
  GW.h265.Params, GW.h265.CABAC, GW.h265.Residual, GW.h265.Transform,
  GW.h265.Deblock,
  GW.h265.IntraPred;

type
  TNalArray = array of TBytes;

  TH265Decoder = class
  private
    FSps     : TSpsInfo;
    FPps     : TPpsInfo;
    FImg     : TPlanarImage;
    FLog2Cb  : Integer;
    FHaveSps : Boolean;
    FHavePps : Boolean;
    { Luma intra mode of every 4x4 block, indexed in units of 4 luma samples.
      The neighbour modes that drive the most-probable-mode derivation must be
      read back exactly where the reference decoder keeps its PU map. }
    FModeMap : array of Byte;
    FModeW   : Integer;
    FModeH   : Integer;
    { Cached decode-trace switch. GetEnvironmentVariable is very slow under FPC
      (it enumerates the process environment), and the trace tests sit inside
      every coding tree block; querying the environment once per decoder keeps
      the hot path free of WinAPI calls. }
    FDbgTrace: Boolean;
    FTraceEnv: Boolean;
    { Decoder-side deblocking options. LoopFilterEnabled is a master switch so
      analysis tools can inspect the unfiltered reconstruction; DeblockOverride
      substitutes the supplied HEVC beta/tc offsets instead of the stream values. }
    FLoopFilterEnabled: Boolean;
    FDeblockOverride: Boolean;
    FDeblockBetaOffsetDiv2: Integer;
    FDeblockTcOffsetDiv2: Integer;
    { --- multithreaded slice decode (mirrors TH264Decoder) --- }
    FThreadCount : Integer;
    FMultithreadEnabled: Boolean;
    FWorkers : array of TObject;        { TH265DecodeWorker pool }
    FWorkerLaneCount: Integer;
    FActiveLanes: Integer;
    FJobs    : array of TObject;        { TH265DecodeJob slots }
    FJobCount: Integer;
    FDbgSliceMs: Double;
    FDbgDeblockMs: Double;
    FDbgExportMs: Double;
    FDbgFreq: Int64;
    procedure HandleNal(const nal: TBytes);
    procedure EnsureJobSlot(idx: Integer);
    procedure FlushPendingPicture;
    procedure RunSliceJob(idx: Integer; CatchErrors: Boolean);
    procedure RunLane(lane, lanes: Integer);
    procedure WorkerRun(lane: Integer);
    procedure EnsureWorkers(k: Integer);
    procedure DecodeCtu(st: TObject; x0, y0: Integer);
    procedure ValidateSubset(const sh: TSliceHeader);
    function  MpmCandidate(x0, y0, idx: Integer): Integer;
    function  RemIntraMode(x0, y0, rem: Integer): Integer;
    procedure SetModeMap(x0, y0, log2Size, mode: Integer);
    function  GetThreadCount: Integer;
    procedure SetThreadCount(v: Integer);
    procedure SetMultithreadEnabled(v: Boolean);
    function GetWorkersCreated: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    { Decodes an Annex B byte stream that carries the parameter sets and one
      IDR picture. The returned image is a copy owned by the caller. }
    function Decode(const data: TBytes): TPlanarImage;
    function DecodeBuffer(const AData: PByte; ASize: Int64): TPlanarImage;
    property Sps: TSpsInfo read FSps;
    { Decoder tuning. Defaults follow the stream and the HEVC standard:
      the in-loop deblocking filter runs unless the slice disables it, and
      beta/tc offsets come from the active parameter sets. }
    property LoopFilterEnabled: Boolean read FLoopFilterEnabled write FLoopFilterEnabled;
    property DeblockOverride: Boolean read FDeblockOverride write FDeblockOverride;
    property DeblockBetaOffsetDiv2: Integer read FDeblockBetaOffsetDiv2 write FDeblockBetaOffsetDiv2;
    property DeblockTcOffsetDiv2: Integer read FDeblockTcOffsetDiv2 write FDeblockTcOffsetDiv2;
    { Configured decode thread count, clamped to 1..64. 1 = original
      sequential decoder; N > 1 enables slice-parallel decode and parallel
      deblocking. Assign before Decode (the setter keeps MultithreadEnabled in
      sync, exactly like TH264Decoder). }
    property ThreadCount: Integer read GetThreadCount write SetThreadCount;
    property MultithreadEnabled: Boolean read FMultithreadEnabled write SetMultithreadEnabled;
    { Extra worker threads created for slice decode (the calling thread is not
      counted). Grow lazily with the ThreadCount used by a picture. }
    property WorkersCreated: Integer read GetWorkersCreated;
    { Last-picture wall-clock diagnostics in milliseconds (slice workers only,
      in-loop deblocking only, and the clone handed to the caller). }
    property DbgSliceMs: Double read FDbgSliceMs;
    property DbgDeblockMs: Double read FDbgDeblockMs;
    property DbgExportMs: Double read FDbgExportMs;
  end;

function SplitAnnexB(const data: TBytes): TNalArray;

implementation

type
  { Per-slice decode state. Each slice segment owns its arithmetic decoder,
    context array and scratch coefficient buffers so slice workers never share
    mutable decode state. }
  TH265DecSliceState = class
  public
    Dec   : TCabacDecoder;
    Ctx   : TH265Contexts;
    Levs  : array[0..255] of Int16;
    Coefs : array[0..255] of Int16;
    QpY   : Integer;
    Log2Cb: Integer;
    SliceTopY: Integer;
    SliceCbQpOffset: Integer;
    SliceCrQpOffset: Integer;
    constructor Create;
    destructor Destroy; override;
  end;

  { One collected slice segment of the pending picture. }
  TH265DecodeJob = class
  public
    Rbsp       : TBytes;
    NalType    : Integer;
    Sh         : TSliceHeader;
    ByteOff    : Integer;
    SliceStart : Integer;
    SliceTopY  : Integer;
    QpY        : Integer;
    Completed  : Boolean;
    Ok         : Boolean;
    ErrMsg     : string;
    State      : TH265DecSliceState;
    constructor Create;
    destructor Destroy; override;
  end;

  { Persistent lane worker. The calling thread is lane 0; worker i (1..k)
    waits on StartEvent, runs its slice lane and signals DoneEvent. }
  TH265DecodeWorker = class(TThread)
  private
    FStop: Boolean;
  public
    Lane: Integer;
    Owner: TObject;
    StartEvent: TSimpleEvent;
    DoneEvent: TSimpleEvent;
    constructor Create(ALane: Integer; AOwner: TObject);
    destructor Destroy; override;
    procedure Execute; override;
    procedure StopAndWait;
  end;

constructor TH265DecSliceState.Create;
begin
  inherited Create;
  Dec := TCabacDecoder.Create;
end;

destructor TH265DecSliceState.Destroy;
begin
  Dec.Free;
  inherited Destroy;
end;

constructor TH265DecodeJob.Create;
begin
  inherited Create;
  State := TH265DecSliceState.Create;
end;

destructor TH265DecodeJob.Destroy;
begin
  State.Free;
  inherited Destroy;
end;

constructor TH265DecodeWorker.Create(ALane: Integer; AOwner: TObject);
begin
  inherited Create(True);
  Lane := ALane;
  Owner := AOwner;
  FStop := False;
  StartEvent := TSimpleEvent.Create;
  DoneEvent := TSimpleEvent.Create;
end;

destructor TH265DecodeWorker.Destroy;
begin
  StartEvent.Free;
  DoneEvent.Free;
  inherited Destroy;
end;

procedure TH265DecodeWorker.Execute;
begin
  while True do
  begin
    StartEvent.WaitFor(Infinite);
    StartEvent.ResetEvent;
    if FStop then
      Break;
    TH265Decoder(Owner).WorkerRun(Lane);
    DoneEvent.SetEvent;
  end;
end;

procedure TH265DecodeWorker.StopAndWait;
begin
  FStop := True;
  StartEvent.SetEvent;
  WaitFor;
end;

function SplitAnnexB(const data: TBytes): TNalArray;
var
  i, j, n, startPos, count: Integer;
begin
  SetLength(Result, 0);
  count := 0;
  n := Length(data);
  i := 0;
  { Skip the leading start code; a leading zero byte may precede it. }
  while i + 3 <= n do
  begin
    if (data[i] = 0) and (data[i + 1] = 0) and (data[i + 2] = 1) then
    begin
      i := i + 3;
      Break;
    end;
    Inc(i);
  end;
  if i + 3 > n then Exit;

  while i < n do
  begin
    startPos := i;
    j := i;
    while j + 3 <= n do
    begin
      if (data[j] = 0) and (data[j + 1] = 0) then
      begin
        if data[j + 2] = 1 then Break;
        if (data[j + 2] = 0) and (j + 3 < n) and (data[j + 3] = 1) then Break;
      end;
      Inc(j);
    end;
    if j + 3 > n then j := n;
    if j > startPos then
    begin
      if count >= Length(Result) then SetLength(Result, count + 8);
      SetLength(Result[count], j - startPos);
      CopyPtr(@data[startPos], @Result[count][0], j - startPos);
      Inc(count);
    end;
    if j >= n then Break;
    { Step over the start code that was just found. }
    i := j;
    while i + 3 <= n do
    begin
      if (data[i] = 0) and (data[i + 1] = 0) and (data[i + 2] = 1) then
      begin
        i := i + 3;
        Break;
      end;
      Inc(i);
    end;
    if i + 3 > n then Break;
  end;
  SetLength(Result, count);
end;

function SplitAnnexBBuffer(const data: PByte; size: Int64): TNalArray;
var
  i, j, count, startPos: Int64;
begin
  SetLength(Result, 0);
  if (data = nil) or (size <= 0) then
    Exit;
  count := 0;
  i := 0;
  while i + 3 <= size do
  begin
    if (PByte(PByte(data) + i)^ = 0) and
      (PByte(PByte(data) + i + 1)^ = 0) and
      (PByte(PByte(data) + i + 2)^ = 1) then
    begin
      i := i + 3;
      Break;
    end;
    Inc(i);
  end;
  if i + 3 > size then Exit;
  while i < size do
  begin
    startPos := i;
    j := i;
    while j + 3 <= size do
    begin
      if (PByte(PByte(data) + j)^ = 0) and
        (PByte(PByte(data) + j + 1)^ = 0) then
      begin
        if PByte(PByte(data) + j + 2)^ = 1 then Break;
        if (PByte(PByte(data) + j + 2)^ = 0) and (j + 3 < size) and
          (PByte(PByte(data) + j + 3)^ = 1) then Break;
      end;
      Inc(j);
    end;
    if j + 3 > size then j := size;
    if j > startPos then
    begin
      if count >= Length(Result) then SetLength(Result, count + 8);
      SetLength(Result[count], j - startPos);
      CopyPtr(PByte(PByte(data) + startPos), @Result[count][0], j - startPos);
      Inc(count);
    end;
    if j >= size then Break;
    i := j;
    while i + 3 <= size do
    begin
      if (PByte(PByte(data) + i)^ = 0) and
        (PByte(PByte(data) + i + 1)^ = 0) and
        (PByte(PByte(data) + i + 2)^ = 1) then
      begin
        i := i + 3;
        Break;
      end;
      Inc(i);
    end;
    if i + 3 > size then Break;
  end;
  SetLength(Result, count);
end;

constructor TH265Decoder.Create;
begin
  inherited Create;
  FDbgTrace := SysUtils.GetEnvironmentVariable('H265_DEC_TRACE') <> '';
  FTraceEnv := SysUtils.GetEnvironmentVariable('H265_BINLOG') <> '';
  FLoopFilterEnabled := True;
  FDeblockOverride := False;
  FDeblockBetaOffsetDiv2 := 0;
  FDeblockTcOffsetDiv2 := 0;
  FThreadCount := 1;
  FMultithreadEnabled := False;
  FJobCount := 0;
  FWorkerLaneCount := 0;
  FActiveLanes := 1;
  FDbgSliceMs := 0;
  FDbgDeblockMs := 0;
  FDbgExportMs := 0;
  {$IFDEF MSWINDOWS}
  QueryPerformanceFrequency(FDbgFreq);
  if FDbgFreq <= 0 then FDbgFreq := 1;
  {$ELSE}
  { Linux: QPCNow returns clock_gettime(CLOCK_MONOTONIC) nanoseconds. }
  FDbgFreq := 1000000000;
  {$ENDIF}
end;

destructor TH265Decoder.Destroy;
var
  i: Integer;
begin
  for i := 0 to Length(FWorkers) - 1 do
    if FWorkers[i] <> nil then
      TH265DecodeWorker(FWorkers[i]).StopAndWait;
  for i := 0 to Length(FWorkers) - 1 do
  begin
    if FWorkers[i] <> nil then
      TH265DecodeWorker(FWorkers[i]).Free;
    FWorkers[i] := nil;
  end;
  SetLength(FWorkers, 0);
  for i := 0 to Length(FJobs) - 1 do
  begin
    if FJobs[i] <> nil then
      TH265DecodeJob(FJobs[i]).Free;
    FJobs[i] := nil;
  end;
  SetLength(FJobs, 0);
  FImg.Free;
  inherited Destroy;
end;

{ Monotonic tick counter: Windows performance counter, or Linux
  clock_gettime(CLOCK_MONOTONIC) nanoseconds (FDbgFreq is 1e9 there). }
function QPCNow: Int64;
{$IFDEF MSWINDOWS}
var
  v: Int64;
begin
  v := 0;
  QueryPerformanceCounter(v);
  Result := v;
end;
{$ELSE}
var
  ts: TTimeSpec;
begin
  if clock_gettime(CLOCK_MONOTONIC, @ts) = 0 then
      Result := Int64(ts.tv_sec) * 1000000000 + ts.tv_nsec
  else
      Result := 0;
end;
{$ENDIF}

function TH265Decoder.GetThreadCount: Integer;
begin
  Result := FThreadCount;
end;

function TH265Decoder.GetWorkersCreated: Integer;
begin
  Result := Length(FWorkers);
end;

procedure TH265Decoder.SetThreadCount(v: Integer);
begin
  if v < 1 then v := 1;
  if v > 64 then v := 64;
  FThreadCount := v;
  FMultithreadEnabled := v > 1;
end;

procedure TH265Decoder.SetMultithreadEnabled(v: Boolean);
begin
  if v then
  begin
    if FThreadCount < 2 then FThreadCount := 2;
    FMultithreadEnabled := True;
  end
  else
  begin
    FThreadCount := 1;
    FMultithreadEnabled := False;
  end;
end;

procedure TH265Decoder.EnsureJobSlot(idx: Integer);
begin
  if idx >= Length(FJobs) then
    SetLength(FJobs, idx + 1);
  if FJobs[idx] = nil then
    FJobs[idx] := TH265DecodeJob.Create;
end;

procedure TH265Decoder.EnsureWorkers(k: Integer);
var
  old, i: Integer;
  w: TH265DecodeWorker;
begin
  old := Length(FWorkers);
  if k <= old then Exit;
  SetLength(FWorkers, k);
  for i := old to k - 1 do
  begin
    w := TH265DecodeWorker.Create(i + 1, Self);
    FWorkers[i] := w;
    w.Start;
  end;
end;

procedure TH265Decoder.HandleNal(const nal: TBytes);
var
  nalType, layerId, tid, hdrLen, rbspLen, byteOff: Integer;
  rbsp: TBytes;
  r: TBitReader;
  sh: TSliceHeader;
  job: TH265DecodeJob;
begin
  if Length(nal) < 2 then Exit;
  nalType := (nal[0] shr 1) and $3F;
  layerId := ((nal[0] and 1) shl 5) or (nal[1] shr 3);
  tid := nal[1] and 7;
  if (layerId <> 0) or (tid = 0) then Exit;
  hdrLen := 2;

  case nalType of
    NAL_VPS:
      begin
        { The video parameter set carries nothing this subset needs, but a
          new access unit starts here, so finish the pending picture first. }
        FlushPendingPicture;
      end;
    NAL_SPS:
      begin
        FlushPendingPicture;
        SetLength(rbsp, Length(nal) + 8);
        rbspLen := UnescapeRBSP(@nal[hdrLen], Length(nal) - hdrLen, @rbsp[0]);
        r := TBitReader.Create(@rbsp[0], rbspLen);
        try
          ParseSPS(r, FSps);
          FHaveSps := True;
        finally
          r.Free;
        end;
      end;
    NAL_PPS:
      begin
        FlushPendingPicture;
        if not FHaveSps then Exit;
        SetLength(rbsp, Length(nal) + 8);
        rbspLen := UnescapeRBSP(@nal[hdrLen], Length(nal) - hdrLen, @rbsp[0]);
        r := TBitReader.Create(@rbsp[0], rbspLen);
        try
          ParsePPS(r, FPps, FSps);
          FHavePps := True;
          if FDbgTrace then
            WriteLn(Format('PPS initqp=%d chromaoff=%d dbctrl=%d dbovr=%d dbdis=%d loop=%d cabacinit=%d signhide=%d tskip=%d',
              [FPps.InitQpMinus26, Ord(FPps.SliceChromaQpOffsetsPresent),
               Ord(FPps.DeblockingFilterControlPresent), Ord(FPps.DeblockingFilterOverrideEnabled),
               Ord(FPps.DeblockingFilterDisabled), Ord(FPps.LoopFilterAcrossSlicesEnabled),
               Ord(FPps.CabacInitPresent), Ord(FPps.SignDataHidingEnabled),
               Ord(FPps.TransformSkipEnabled)]));
        finally
          r.Free;
        end;
      end;
    NAL_IDR_W_RADL, NAL_IDR_N_LP, NAL_CRA_NUT, NAL_TRAIL_R, NAL_TRAIL_N:
      begin
        if (not FHaveSps) or (not FHavePps) then Exit;
        SetLength(rbsp, Length(nal) + 8);
        rbspLen := UnescapeRBSP(@nal[hdrLen], Length(nal) - hdrLen, @rbsp[0]);
        { Trim to the real RBSP length: the decoder must see zero padding past
          the end of the slice data (as the reference decoder does), not the
          stale bytes left in the scratch buffer from a previous NAL. }
        SetLength(rbsp, rbspLen);
        r := TBitReader.Create(@rbsp[0], Length(rbsp));
        try
          ParseSliceHeader(r, FSps, FPps, nalType, sh);
          { The slice header ends with a single alignment bit, so the arithmetic
            decoder starts at the next byte boundary just like the reference one. }
          if r.BitsLeft > 0 then
          begin
            r.ReadBit;
            r.ByteAlign;
          end;
          byteOff := r.BytePos;
        finally
          r.Free;
        end;
        { A new picture starts here: finish the previous picture, with its
          slices collected so far, before collecting this segment. }
        if sh.FirstSliceInPic and (FJobCount > 0) then
          FlushPendingPicture;
        EnsureJobSlot(FJobCount);
        job := TH265DecodeJob(FJobs[FJobCount]);
        job.Rbsp := rbsp;
        job.NalType := nalType;
        job.Sh := sh;
        job.ByteOff := byteOff;
        job.Completed := False;
        job.Ok := False;
        job.ErrMsg := '';
        Inc(FJobCount);
      end;
  end;
end;

{ Constraints this decoder relies on. A stream that violates any of them is
  rejected before CABAC is initialised so a half decoded picture is never
  produced and the failure names the exact feature that is missing. }
procedure TH265Decoder.ValidateSubset(const sh: TSliceHeader);
begin
  if FSps.ChromaFormatIdc <> 1 then
    raise Core_Exception.Create('decoder: only 4:2:0 chroma is supported');
  if (FSps.BitDepthLuma <> 8) or (FSps.BitDepthChroma <> 8) then
    raise Core_Exception.Create('decoder: only 8 bit samples are supported');
  if FSps.Log2CtbSize <> 4 then
    raise Core_Exception.Create('decoder: only 16x16 coding tree blocks are supported');
  { A minimum coding block smaller than the tree block is allowed as long as
    no coding unit actually splits; DecodeCtu raises when the split flag is set. }
  if FSps.Log2MaxTuSize <> FSps.Log2CtbSize then
    raise Core_Exception.Create('decoder: only transform blocks as large as the coding unit are supported');
  if FSps.MaxTransformHierarchyDepthIntra <> 0 then
    raise Core_Exception.Create('decoder: transform tree splitting is outside this subset');
  if FSps.SaoEnabled then
    raise Core_Exception.Create('decoder: sample adaptive offset is outside this subset');
  if FSps.PcmEnabled then
    raise Core_Exception.Create('decoder: PCM coding is outside this subset');
  if FSps.ScalingListEnabled then
    raise Core_Exception.Create('decoder: scaling lists are outside this subset');
  if FSps.StrongIntraSmoothing then
    raise Core_Exception.Create('decoder: strong intra smoothing is outside this subset');
  if FPps.TilesEnabled then
    raise Core_Exception.Create('decoder: tiles are outside this subset');
  if FPps.EntropyCodingSyncEnabled then
    raise Core_Exception.Create('decoder: wavefront parallelism is outside this subset');
  if FPps.TransformSkipEnabled then
    raise Core_Exception.Create('decoder: transform skip is outside this subset');
  if FPps.CuQpDeltaEnabled then
    raise Core_Exception.Create('decoder: per coding unit QP deltas are outside this subset');
  if FPps.TransquantBypassEnabled then
    raise Core_Exception.Create('decoder: transquant bypass is outside this subset');
  if FPps.ScalingListDataPresent then
    raise Core_Exception.Create('decoder: PPS scaling lists are outside this subset');
  if FPps.DependentSliceSegmentsEnabled then
    raise Core_Exception.Create('decoder: dependent slice segments are outside this subset');
  if sh.SliceType <> SLICE_I then
    raise Core_Exception.Create('decoder: only intra slices are supported');
end;

procedure TH265Decoder.FlushPendingPicture;
var
  i, ctbSize, ctbCols, ctbRows, totalCtb, sliceStart, ctbRow: Integer;
  job, doneJob: TH265DecodeJob;
  st: TH265DecSliceState;
  lanes, deblockTasks: Integer;
  rowAligned: Boolean;
  tSlice, tDeblock: Int64;
begin
  if FJobCount <= 0 then Exit;

  ctbSize := 1 shl FSps.Log2CtbSize;
  FLog2Cb := FSps.Log2CtbSize;
  ctbCols := (FSps.Width + ctbSize - 1) div ctbSize;
  ctbRows := (FSps.Height + ctbSize - 1) div ctbSize;
  totalCtb := ctbCols * ctbRows;

  if not TH265DecodeJob(FJobs[0]).Sh.FirstSliceInPic then
  begin
    if FImg = nil then
      raise Core_Exception.Create('decoder: slice segment continues a picture that was not started');
  end;

  { Validate every slice segment and derive its per-slice settings up front,
    on the calling thread, so a bad header fails before any worker starts. }
  rowAligned := True;
  for i := 0 to FJobCount - 1 do
  begin
    job := TH265DecodeJob(FJobs[i]);
    ValidateSubset(job.Sh);
    st := job.State;
    st.QpY := job.Sh.SliceQp;
    if st.QpY <= 0 then
      st.QpY := 26 + FPps.InitQpMinus26 + job.Sh.SliceQpDelta;
    st.Log2Cb := FLog2Cb;
    st.SliceCbQpOffset := job.Sh.SliceCbQpOffset;
    st.SliceCrQpOffset := job.Sh.SliceCrQpOffset;
    if (i = 0) and job.Sh.FirstSliceInPic then
    begin
      sliceStart := 0;
      ctbRow := 0;
    end
    else
    begin
      sliceStart := job.Sh.SliceAddress;
      if (sliceStart <= 0) or (sliceStart >= totalCtb) then
        raise Core_Exception.CreateFmt('decoder: slice_segment_address %d out of range', [sliceStart]);
      ctbRow := sliceStart div ctbCols;
      if (sliceStart mod ctbCols) <> 0 then
        rowAligned := False;
    end;
    job.SliceStart := sliceStart;
    job.SliceTopY := ctbRow shl FLog2Cb;
    st.SliceTopY := job.SliceTopY;
    job.QpY := st.QpY;
    job.Completed := False;
    job.Ok := False;
    job.ErrMsg := '';
  end;

  { The first slice segment of a picture allocates the reconstruction buffers;
    the remaining segments of the same picture continue in the CTB raster
    order from their slice_segment_address and reuse those buffers. }
  if TH265DecodeJob(FJobs[0]).Sh.FirstSliceInPic then
  begin
    FreeAndNil(FImg);
    if FDbgTrace then
    begin
      WriteLn('IMGCREATE w=', FSps.Width, ' h=', FSps.Height, ' ctb=', FSps.Log2CtbSize, ' mincb=', FSps.Log2MinCbSize);
      Flush(Output);
    end;
    FModeW := (FSps.Width + 3) div 4;
    FModeH := (FSps.Height + 3) div 4;
    SetLength(FModeMap, FModeW * FModeH);
    if Length(FModeMap) > 0 then
      FillChar(FModeMap[0], Length(FModeMap), INTRA_DC);
    FImg := TPlanarImage.Create(FSps.Width, FSps.Height);
    FImg.Clear(128);
  end;

  lanes := FThreadCount;
  if lanes > FJobCount then lanes := FJobCount;
  if (not rowAligned) or FDbgTrace or FTraceEnv then lanes := 1;
  if lanes < 1 then lanes := 1;
  FActiveLanes := lanes;

  tSlice := QPCNow;
  if lanes <= 1 then
  begin
    { Sequential path: exceptions propagate exactly as before. }
    for i := 0 to FJobCount - 1 do
      RunSliceJob(i, False);
  end
  else
  begin
    EnsureWorkers(lanes - 1);
    for i := 0 to lanes - 2 do
      TH265DecodeWorker(FWorkers[i]).StartEvent.SetEvent;
    RunLane(0, lanes);
    for i := 0 to lanes - 2 do
    begin
      TH265DecodeWorker(FWorkers[i]).DoneEvent.WaitFor(Infinite);
      TH265DecodeWorker(FWorkers[i]).DoneEvent.ResetEvent;
    end;
  end;
  FDbgSliceMs := (QPCNow - tSlice) * 1000.0 / FDbgFreq;

  { Aggregate errors in slice order and find the segment that completed the
    picture; its header supplies the deblocking parameters. }
  doneJob := nil;
  for i := 0 to FJobCount - 1 do
  begin
    job := TH265DecodeJob(FJobs[i]);
    if not job.Ok then
    begin
      if job.ErrMsg <> '' then
        raise Core_Exception.Create(job.ErrMsg)
      else
        raise Core_Exception.CreateFmt('decoder: slice segment %d failed', [i]);
    end;
    if job.Completed then
      doneJob := job;
  end;

  { The picture has further slice segments in this access unit: the deblocking
    pass runs once, when the last segment completes the picture. }
  FDbgDeblockMs := 0;
  if doneJob <> nil then
  begin
    tDeblock := QPCNow;
    { Deblocking is part of the reconstruction, not a display-time nicety: the
      reference decoder filters the same edges in the same order, so skipping it
      leaves small but systematic differences along every block boundary. }
    if (not doneJob.Sh.SliceDeblockingDisabled) and FLoopFilterEnabled then
    begin
      if FDbgTrace then
        WriteLn('deblock qp=', doneJob.QpY, ' cb=', FPps.CbQpOffset + doneJob.Sh.SliceCbQpOffset,
          ' cr=', FPps.CrQpOffset + doneJob.Sh.SliceCrQpOffset);
      { The chroma filter parameter uses both the PPS and slice chroma QP
        offsets. A custom decoder override replaces the stream beta/tc offsets
        only; the filter on/off decision still follows the slice header. }
      deblockTasks := FThreadCount;
      if FDbgTrace or FTraceEnv then deblockTasks := 1;
      if FDeblockOverride then
        DeblockPictureMT(FImg, FLog2Cb, doneJob.QpY,
          FPps.CbQpOffset + doneJob.Sh.SliceCbQpOffset,
          FPps.CrQpOffset + doneJob.Sh.SliceCrQpOffset,
          FDeblockBetaOffsetDiv2, FDeblockTcOffsetDiv2, deblockTasks)
      else
        DeblockPictureMT(FImg, FLog2Cb, doneJob.QpY,
          FPps.CbQpOffset + doneJob.Sh.SliceCbQpOffset,
          FPps.CrQpOffset + doneJob.Sh.SliceCrQpOffset,
          doneJob.Sh.BetaOffsetDiv2, doneJob.Sh.TcOffsetDiv2, deblockTasks);
    end;
    FDbgDeblockMs := (QPCNow - tDeblock) * 1000.0 / FDbgFreq;
  end;

  { Release the slice bitstream buffers before waiting for the next picture. }
  for i := 0 to FJobCount - 1 do
  begin
    job := TH265DecodeJob(FJobs[i]);
    job.Rbsp := nil;
    job.ErrMsg := '';
  end;
  FJobCount := 0;
end;

procedure TH265Decoder.RunSliceJob(idx: Integer; CatchErrors: Boolean);
var
  job: TH265DecodeJob;
  st: TH265DecSliceState;
  ctbX, ctbY, ctbCols, ctbRows, ctbSize, ctbAddr, ctbRow, totalCtb: Integer;
  pictureDone: Boolean;
begin
  job := TH265DecodeJob(FJobs[idx]);
  st := job.State;
  try
    ctbSize := 1 shl FLog2Cb;
    ctbCols := (FSps.Width + ctbSize - 1) div ctbSize;
    ctbRows := (FSps.Height + ctbSize - 1) div ctbSize;
    totalCtb := ctbCols * ctbRows;
    if FDbgTrace then
      WriteLn(Format('SH type=%d qp=%d delta=%d byteoff=%d first=%d addr=%d sliceTopY=%d firstbytes=%x %x %x %x',
        [job.Sh.SliceType, job.QpY, job.Sh.SliceQpDelta, job.ByteOff, Ord(job.Sh.FirstSliceInPic),
         job.SliceStart, st.SliceTopY,
         job.Rbsp[job.ByteOff], job.Rbsp[job.ByteOff + 1], job.Rbsp[job.ByteOff + 2], job.Rbsp[job.ByteOff + 3]]));
    CabacInitContexts(st.Ctx, job.Sh.SliceType, st.QpY);
    st.Dec.Start(@job.Rbsp[job.ByteOff], Length(job.Rbsp) - job.ByteOff);
    pictureDone := False;
    for ctbAddr := job.SliceStart to totalCtb - 1 do
    begin
      ctbRow := ctbAddr div ctbCols;
      ctbX := ctbAddr - ctbRow * ctbCols;
      ctbY := ctbRow;
      if FDbgTrace then
        WriteLn('CTB ', ctbX, ',', ctbY);
      DecodeCtu(st, ctbX shl FLog2Cb, ctbY shl FLog2Cb);
      if FDbgTrace then
        WriteLn('CTB done ', ctbX, ',', ctbY);
      { Every coding tree block closes with a terminate bin; one of them is the
        end of the slice segment. Skipping them leaves the decoder one bin
        behind at each boundary, which corrupts the remainder of the picture
        even though the first block still looks plausible. The terminate bin of
        the last CTB of a slice segment is always 1 and closes the segment. }
      if ctbAddr = totalCtb - 1 then
      begin
        pictureDone := True;
        Break;
      end;
      if st.Dec.DecodeBinTrm <> 0 then
        Break;
    end;
    job.Completed := pictureDone;
    job.Ok := True;
  except
    on e: Core_Exception do
    begin
      job.Ok := False;
      job.ErrMsg := e.Message;
      if not CatchErrors then
        raise;
    end;
  end;
end;

procedure TH265Decoder.RunLane(lane, lanes: Integer);
var
  i: Integer;
begin
  for i := lane to FJobCount - 1 do
    if (i mod lanes) = lane then
      RunSliceJob(i, True);
end;

procedure TH265Decoder.WorkerRun(lane: Integer);
begin
  RunLane(lane, FActiveLanes);
end;

function TH265Decoder.Decode(const data: TBytes): TPlanarImage;
begin
  if Length(data) > 0 then
    Result := DecodeBuffer(@data[0], Length(data))
  else
    Result := DecodeBuffer(nil, 0);
end;

function TH265Decoder.DecodeBuffer(const AData: PByte; ASize: Int64): TPlanarImage;
var
  nals: TNalArray;
  i: Integer;
  tExp: Int64;
begin
  Result := nil;
  FDbgExportMs := 0;
  nals := SplitAnnexBBuffer(AData, ASize);
  for i := 0 to High(nals) do
    HandleNal(nals[i]);
  FlushPendingPicture;
  if FImg <> nil then
  begin
    tExp := QPCNow;
    Result := FImg.Clone;
    FDbgExportMs := (QPCNow - tExp) * 1000.0 / FDbgFreq;
  end;
end;

{ Most-probable-mode derivation for a luma prediction unit. The neighbour
  above is forced to DC because intra mode prediction must not cross the top
  edge of a coding tree block, and every coding unit here starts exactly on
  that edge. The left neighbour is the mode stored in the 4x4 map. }
function TH265Decoder.MpmCandidate(x0, y0, idx: Integer): Integer;
var
  candUp, candLeft: Integer;
  c: array[0..2] of Integer;
begin
  candUp := INTRA_DC;
  if x0 > 0 then
    candLeft := FModeMap[(y0 div 4) * FModeW + (x0 div 4) - 1]
  else
    candLeft := INTRA_DC;

  if candLeft = candUp then
  begin
    if candLeft < 2 then
    begin
      c[0] := INTRA_PLANAR;
      c[1] := INTRA_DC;
      c[2] := 26;
    end
    else
    begin
      c[0] := candLeft;
      c[1] := 2 + ((candLeft - 2 - 1 + 32) and 31);
      c[2] := 2 + ((candLeft - 2 + 1) and 31);
    end;
  end
  else
  begin
    c[0] := candLeft;
    c[1] := candUp;
    if (c[0] <> INTRA_PLANAR) and (c[1] <> INTRA_PLANAR) then
      c[2] := INTRA_PLANAR
    else if (c[0] <> INTRA_DC) and (c[1] <> INTRA_DC) then
      c[2] := INTRA_DC
    else
      c[2] := 26;
  end;

  if idx > 2 then idx := 2;
  Result := c[idx];
end;

{ Remap the five-bit remainder around the sorted most-probable modes. }
function TH265Decoder.RemIntraMode(x0, y0, rem: Integer): Integer;
var
  candUp, candLeft: Integer;
  c: array[0..2] of Integer;
  i, t: Integer;
begin
  candUp := INTRA_DC;
  if x0 > 0 then
    candLeft := FModeMap[(y0 div 4) * FModeW + (x0 div 4) - 1]
  else
    candLeft := INTRA_DC;

  if candLeft = candUp then
  begin
    if candLeft < 2 then
    begin
      c[0] := INTRA_PLANAR; c[1] := INTRA_DC; c[2] := 26;
    end
    else
    begin
      c[0] := candLeft;
      c[1] := 2 + ((candLeft - 3 + 32) and 31);
      c[2] := 2 + ((candLeft - 1) and 31);
    end;
  end
  else
  begin
    c[0] := candLeft;
    c[1] := candUp;
    if (c[0] <> INTRA_PLANAR) and (c[1] <> INTRA_PLANAR) then
      c[2] := INTRA_PLANAR
    else if (c[0] <> INTRA_DC) and (c[1] <> INTRA_DC) then
      c[2] := INTRA_DC
    else
      c[2] := 26;
  end;

  if c[0] > c[1] then begin t := c[0]; c[0] := c[1]; c[1] := t; end;
  if c[0] > c[2] then begin t := c[0]; c[0] := c[2]; c[2] := t; end;
  if c[1] > c[2] then begin t := c[1]; c[1] := c[2]; c[2] := t; end;

  Result := rem;
  for i := 0 to 2 do
    if Result >= c[i] then Inc(Result);
  if Result > 34 then Result := 34;
end;

procedure TH265Decoder.SetModeMap(x0, y0, log2Size, mode: Integer);
var
  bx, by, size, gx, gy: Integer;
begin
  size := 1 shl log2Size;
  for by := 0 to (size div 4) - 1 do
  begin
    gy := (y0 div 4) + by;
    if gy >= FModeH then Break;
    for bx := 0 to (size div 4) - 1 do
    begin
      gx := (x0 div 4) + bx;
      if gx >= FModeW then Break;
      FModeMap[gy * FModeW + gx] := Byte(mode);
    end;
  end;
end;

procedure TH265Decoder.DecodeCtu(st: TObject; x0, y0: Integer);
var
  S: TH265DecSliceState;
  split, prevIntra, mpmIdx, chromaMode, cbfCb, cbfCr, cbfLuma: Integer;
  qpCb, qpCr: Integer;
  lumaMode, chromaPredMode: Integer;
  haveY, haveU, haveV: Boolean;
begin
  S := TH265DecSliceState(st);
  { split_coding_unit_flag is coded only while the block is larger than the
    minimum coding block; otherwise the split is inferred from the geometry. }
  split := 0;
  if S.Log2Cb > FSps.Log2MinCbSize then
    split := S.Dec.DecodeBin(S.Ctx[SPLIT_CU_OFS])
  else
    split := 0;
  if split <> 0 then
    raise Core_Exception.Create('decoder: coding unit split is outside this subset');

  { For an intra coding unit whose size equals the minimum coding block the
    part_mode bin is still present. A one means 2Nx2N; the first bin alone is
    enough because the NxN alternatives are all outside this subset. Skipping
    it shifts every following bin by one, which is exactly what made the first
    cross-validation run pick the wrong intra modes. }
  if S.Log2Cb = FSps.Log2MinCbSize then
    if S.Dec.DecodeBin(S.Ctx[PART_MODE_OFS]) = 0 then
      raise Core_Exception.Create('decoder: NxN part mode is outside this subset');

  { Luma intra mode: prev_intra_luma_pred_flag selects one of three most
    probable modes, otherwise a five-bit remainder is remapped around them.
    mpm_idx and rem_intra_luma_pred_mode are both bypass coded. }
  prevIntra := S.Dec.DecodeBin(S.Ctx[PREV_INTRA_OFS]);
  if prevIntra <> 0 then
  begin
    mpmIdx := 0;
    while (mpmIdx < 2) and (S.Dec.DecodeBinEP <> 0) do
      Inc(mpmIdx);
    lumaMode := MpmCandidate(x0, y0, mpmIdx);
  end
  else
  begin
    mpmIdx := -1;
    lumaMode := RemIntraMode(x0, y0, S.Dec.DecodeBinsEP(5));
  end;

  { Chroma intra mode: the first bin selects "derived from luma" when zero;
    otherwise two bypass bins carry the explicit mode, which is remapped
    against the luma mode exactly like the table in the specification. }
  if S.Dec.DecodeBin(S.Ctx[CHROMA_MODE_OFS]) = 0 then
    chromaMode := 4
  else
    chromaMode := S.Dec.DecodeBinsEP(2);

  { Map the coded chroma mode onto a prediction mode. Mode 34 is the escape
    value used when the explicit mode equals the luma mode. }
  if chromaMode = 4 then
    chromaPredMode := lumaMode
  else
  begin
    { intra_chroma_table: the four explicit chroma modes are planar, vertical,
      horizontal and DC, in that coded order. }
    case chromaMode of
      0: chromaPredMode := INTRA_PLANAR;
      1: chromaPredMode := 26;
      2: chromaPredMode := 10;
    else
      chromaPredMode := INTRA_DC;
    end;
    if lumaMode = chromaPredMode then
      chromaPredMode := 34;
  end;

  cbfCb := S.Dec.DecodeBin(S.Ctx[CBF_CB_OFS]);
  cbfCr := S.Dec.DecodeBin(S.Ctx[CBF_CB_OFS]);
  cbfLuma := S.Dec.DecodeBin(S.Ctx[CBF_LUMA_OFS + 1]);
  if FDbgTrace then
    WriteLn(Format('CTU %d,%d split=%d prev=%d mpm=%d chroma=%d cbf=%d%d%d',
      [x0, y0, split, prevIntra, mpmIdx, chromaMode, cbfCb, cbfCr, cbfLuma]));

  { Luma: prediction first, then the residual is added on top of it, which is
    the order the encoder used to build its own reconstruction. }
  FillChar(S.Levs, SizeOf(S.Levs), 0);
  FillChar(S.Coefs, SizeOf(S.Coefs), 0);
  haveY := False;
  if cbfLuma <> 0 then
    haveY := DecodeCoeffs(S.Dec, S.Ctx, @S.Levs[0], S.Log2Cb, 0);
  IntraPredictToImageSlice(FImg, x0, y0, S.Log2Cb, 0, lumaMode, S.SliceTopY);
  SetModeMap(x0, y0, S.Log2Cb, lumaMode);
  if FDbgTrace then
    WriteLn(Format('YPRED (%d,%d) p00=%d p10=%d p01=%d', [x0, y0,
      FImg.Y.Data[y0 * FImg.Y.Stride + x0],
      FImg.Y.Data[y0 * FImg.Y.Stride + x0 + 1],
      FImg.Y.Data[(y0 + 1) * FImg.Y.Stride + x0]]));
  if FDbgTrace then
    WriteLn(Format('YLEV have=%d qp=%d lev=%d,%d,%d dc=%d',
      [Ord(haveY), S.QpY, S.Levs[0], S.Levs[1], S.Levs[2], S.Coefs[0]]));
  if haveY then
  begin
    DequantBlock(@S.Levs[0], @S.Coefs[0], S.Log2Cb, S.QpY);
    { The dequantised block still holds transform coefficients. Adding them to
      the prediction without the inverse transform is what turned every block
      into a saturated blob earlier, so the residual has to be transformed back
      into the spatial domain first. }
    TransformIDCT(@S.Coefs[0], @S.Levs[0], S.Log2Cb);
    if FDbgTrace then
      WriteLn(Format('YCOEF dc=%d c1=%d res00=%d', [S.Coefs[0], S.Coefs[1], S.Levs[0]]));
    AddResidual(FImg.Y.Data + y0 * FImg.Y.Stride + x0, FImg.Y.Stride, @S.Levs[0], S.Log2Cb);
  end;

  if FDbgTrace then WriteLn('step U');
  { HEVC derives Cb and Cr separately: the PPS and optional slice-level chroma
    offsets are added to QpY before the 4:2:0 chroma QP table lookup (qPi is
    clipped to 0..57), following HEVC 8.6.1 and FFmpeg's ordering. The earlier
    decoder omitted both offsets entirely. }
  qpCb := QpToChromaQp(Clip3(0, 57, S.QpY + FPps.CbQpOffset + S.SliceCbQpOffset));
  qpCr := QpToChromaQp(Clip3(0, 57, S.QpY + FPps.CrQpOffset + S.SliceCrQpOffset));
  haveU := False;
  if cbfCb <> 0 then
  begin
    FillChar(S.Levs, SizeOf(S.Levs), 0);
    if FDbgTrace then WriteLn('step U coef');
    haveU := DecodeCoeffs(S.Dec, S.Ctx, @S.Levs[0], S.Log2Cb - 1, 1);
    if FDbgTrace then WriteLn('step U coef done');
    if haveU then
    begin
      FillChar(S.Coefs, SizeOf(S.Coefs), 0);
      DequantBlock(@S.Levs[0], @S.Coefs[0], S.Log2Cb - 1, qpCb);
      TransformIDCT(@S.Coefs[0], @S.Levs[0], S.Log2Cb - 1);
    end;
  end;
  if FDbgTrace then WriteLn('step U pred');
  IntraPredictToImageSlice(FImg, x0, y0, S.Log2Cb - 1, 1, chromaPredMode, S.SliceTopY);
  if FDbgTrace then WriteLn('step U pred done');
  if FDbgTrace then WriteLn('step U add have=', Ord(haveU), ' lev0=', S.Levs[0]);
  if haveU then
    AddResidual(FImg.U.Data + (y0 shr 1) * FImg.U.Stride + (x0 shr 1), FImg.U.Stride,
      @S.Levs[0], S.Log2Cb - 1);

  if FDbgTrace then WriteLn('step V cbf=', cbfCr);
  FillChar(S.Levs, SizeOf(S.Levs), 0);
  FillChar(S.Coefs, SizeOf(S.Coefs), 0);
  haveV := False;
  if cbfCr <> 0 then
  begin
    haveV := DecodeCoeffs(S.Dec, S.Ctx, @S.Levs[0], S.Log2Cb - 1, 2);
    if haveV then
    begin
      FillChar(S.Coefs, SizeOf(S.Coefs), 0);
      DequantBlock(@S.Levs[0], @S.Coefs[0], S.Log2Cb - 1, qpCr);
      TransformIDCT(@S.Coefs[0], @S.Levs[0], S.Log2Cb - 1);
    end;
  end;
  if FDbgTrace then WriteLn('step V pred have=', Ord(haveV));
  IntraPredictToImageSlice(FImg, x0, y0, S.Log2Cb - 1, 2, chromaPredMode, S.SliceTopY);
  if FDbgTrace then WriteLn('step V pred done');
  if haveV then
    AddResidual(FImg.V.Data + (y0 shr 1) * FImg.V.Stride + (x0 shr 1), FImg.V.Stride,
      @S.Levs[0], S.Log2Cb - 1);
end;

end.
