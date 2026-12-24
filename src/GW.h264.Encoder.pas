{ Pure Pascal H.264 encoder front end.
  EncodeFrame consumes one planar image and appends one access unit into the
  caller-supplied buffer; the buffer remains caller-owned. GetLastFrame exposes
  the encoder's own reconstruction for verification or display. Parameters are
  referenced, not copied, and must outlive the encoder.

  Threading (TEncodingParameters.ThreadCount, 1 = off):
    ThreadCount = 1 keeps the original single-threaded encoder, bit-exact.
    ThreadCount = N > 1 enables slice-parallel encoding ("sliced threads",
    the same idea as x264 --slices / sliced-threads): the MB rows of a picture
    are split into N horizontal slices, every slice is encoded by its own
    thread with its own TH264Stream / TMacroblockEncoder / TMotionEstimator
    (slice 0 is encoded by the calling thread), and the finished slice NAL
    units are concatenated in slice order into one access unit. Slice
    boundaries follow the H.264 spec (first_mb_in_slice + neighbour
    unavailability), so the decoder (and FFmpeg) needs no format change.
    Loop filter: boundary strengths need neighbours across slices, so in this
    mode bS is computed frame-wide after the join and the frame is deblocked
    as one sequential post-pass (FilterThreadEnabled is ignored).

    Automatic thread mode (TEncodingParameters.AutoThreads = True):
    instead of a fixed slice count the encoder drives a persistent worker
    pool: worker threads are created lazily only when a slice is dispatched
    and no idle worker is listening on its start event; finished workers go
    back to listening and are reused by the next frame. The number of slices
    per frame starts at 2 and grows (doubling) while the workers keep up with
    the calling thread, up to the cap (ThreadCount when >= 2, else logical
    physical CPU core count, fallback logical CPUs; always capped by logical
    CPUs, MAX_ENCODER_THREADS, the frame MB row count and a minimum of ~4 MB
    rows per slice, so tiny pictures do not spawn dozens of slices). }
unit GW.h264.Encoder;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils,
  {$IFDEF MSWINDOWS}Windows,{$ENDIF}
  {$IFDEF LINUX}Linux, UnixType,{$ENDIF}
  {$IFNDEF MSWINDOWS}Classes,{$ENDIF}
  SyncObjs, GW.h264.Types, GW.h264.Common, GW.h264.Util, GW.h264.Parameters, GW.h264.Frame, GW.h264.stream, GW.h264.Stats, GW.h264.Loopfilter,
  GW.h264.Intra_pred, GW.h264.Motion_comp, GW.h264.Motion_est, GW.h264.RateControl, GW.h264.Image_LIB, GW.h264.MB_encoder, Z.Core;

type
  { Per-slice persistent state of the slice-parallel encoder. Index 0 wraps the
    encoder's primary stream / macroblock encoder / motion estimator objects;
    indexes 1 .. ThreadCount-1 own an independent set driven by a worker. }
  TH264SliceCtx = record
    Stream: TH264Stream;
    MBEnc: TMacroblockEncoder;
    ME: TMotionEstimator;
    Stats: TFrameStats;
    BSBuf: uint8_p;
    BSBufSize: int32_t;
    OutBuf: uint8_p;
    OutSize: uint32_t;
    TopRow, BottomRow: int32_t; // macroblock rows, inclusive
    OwnedObjects: Boolean;      // this ctx owns Stream/MBEnc/ME
  end;

  { Worker thread of the slice-parallel encoder: sleeps on StartEvent, encodes
    the MB rows of its slice into its own slice NAL, signals DoneEvent. Owner
    is a TObject reference to TH264_Encoder___ (cast in the implementation). }
  TH264SliceWorker = class(TCore_Thread)
  private
    FStop: Boolean;
  public
    Index: int32_t;
    Owner: TObject;
    StartEvent: TSimpleEvent;
    DoneEvent: TSimpleEvent;
    constructor Create(const AIndex: int32_t; const AOwner: TObject);
    destructor Destroy; override;
    procedure Execute; override;
    procedure StopAndWait;
  end;

  TH264_Encoder___ = class(TCore_Object_Intermediate)
  private
    h264s: TH264Stream;
    mb_enc: TMacroblockEncoder;
    fenc: TFrame; // currently encoded frame
    Stats: TStreamStats;
    frame_num: int32_t;

    width, height: int32_t;
    key_interval: int32_t; // IDR interval
    last_keyframe_num: int32_t;
    num_ref_frames: int32_t;
    mb_width, mb_height, mb_count: int32_t;

    // encoder configuration
    FParam: TEncodingParameters;
    stats_file: textfile;

    frames: TFrameManager;
    RC: TRatecontrol;
    mc: TMotionCompensation;
    me: TMotionEstimator;

    // slice-parallel state (FSliceMode = ThreadCount > 1)
    FThreads: int32_t;        // fixed mode: slice count; auto mode: current thread cap
    FThreadAuto: Boolean;     // automatic (lazy pool + adaptive slices) mode
    FCurSlices: int32_t;      // auto mode: slice count for the next frame (2..FThreads)
    FLastSlices: int32_t;     // slice count actually used by the last encoded frame
    FWorkersCreated: int32_t; // slice worker threads spawned so far
    FSliceMode: Boolean;
    FSliceCtx: array of TH264SliceCtx;
    FWorkers: array of TH264SliceWorker;
    FSliceErrors: array of string;
    FIdrPicId: int32_t;
    FDbgSliceMain: Double;
    FDbgSliceJoin: Double;
    FDbgSlicePost: Double;
    FDbgCopy: Double;
    FDbgHpel: Double;
    FDbgTail: Double;

    procedure SetISlice;
    procedure SetPSlice;
    function TryEncodeFrame(const img: TPlanarImage): Boolean;
    function TryEncodeFrameParallel(const img: TPlanarImage): Boolean;
    procedure EncodeSliceRange(const idx: int32_t);
    function SceneCut(const mbrow: int32_t): Boolean;
    procedure GetFrameSSD;
    procedure UpdateStats;
    procedure ConfigureStream(const s: TH264Stream);
    function CreateMBEncoder: TMacroblockEncoder;
    procedure SetupSliceContexts;
    procedure InitSliceCtx(const idx, rowsCap: int32_t);
    procedure EnsureSliceCtx(const idx: int32_t);
    procedure UpdateAutoTuning(mainT, joinT: Double; createdNow: Boolean);
    function GetThreadCount: int32_t;
  public
    {
      Create encoder with desired parameters.
      Param_ instance is bound to encoder and shouldn't be modified until the encoder is freed
    }
    constructor Create(var Param_: TEncodingParameters);
    destructor Destroy; override;
    procedure EncodeFrame(const img: TPlanarImage; buffer: uint8_p; out stream_size: uint32_t);
    procedure GetLastFrameSSD(out ssd: array of Int64_t);
    procedure GetLastFrame(out last_frame: TFrame);
    { Effective number of slice threads (1 = single threaded). In fixed mode
      this is the configured ThreadCount; in auto mode it is the number of
      slices the encoder is currently using (grows/shrinks adaptively). }
    property ThreadCount: int32_t read GetThreadCount;
    { Upper bound of slice threads (fixed mode: the fixed count; auto mode:
      the current cap). }
    property MaxThreadCount: int32_t read FThreads;
    { True when automatic thread mode is active. }
    property AutoThreads: Boolean read FThreadAuto;
    { Number of slice worker threads actually spawned so far (excludes the
      calling thread; auto mode grows this lazily on demand). }
    property WorkersCreated: int32_t read FWorkersCreated;
    { Diagnostics for the slice-parallel path (accumulated wall seconds):
      DbgSliceMain = time the calling thread spent encoding slice 0,
      DbgSliceJoin = time the calling thread waited for the workers,
      DbgSlicePost = time spent after the join (merge, bS/deblock, SSD). }
    property DbgSliceMain: Double read FDbgSliceMain;
    property DbgSliceJoin: Double read FDbgSliceJoin;
    property DbgSlicePost: Double read FDbgSlicePost;
    property DbgCopy: Double read FDbgCopy;
    property DbgHpel: Double read FDbgHpel;
    property DbgTail: Double read FDbgTail;
  end;

implementation

{ Wall-clock seconds from a monotonic high-resolution counter. Windows uses the
  performance counter; Linux uses clock_gettime(CLOCK_MONOTONIC). Both return
  seconds as Double so the diagnostic timers are platform independent. }
function NowQPC: Double;
{$IFDEF MSWINDOWS}
var
  f, c: Int64;
begin
  QueryPerformanceFrequency(f);
  QueryPerformanceCounter(c);
  if f > 0 then
      Result := c / f
  else
      Result := 0;
end;
{$ELSE}
var
  ts: TTimeSpec;
begin
  if clock_gettime(CLOCK_MONOTONIC, @ts) = 0 then
      Result := ts.tv_sec + ts.tv_nsec / 1.0E9
  else
      Result := 0;
end;
{$ENDIF}

constructor TH264SliceWorker.Create(const AIndex: int32_t; const AOwner: TObject);
begin
  inherited Create(True); // suspended until Start
  Index := AIndex;
  Owner := AOwner;
  FStop := False;
  StartEvent := TSimpleEvent.Create;
  DoneEvent := TSimpleEvent.Create;
end;

destructor TH264SliceWorker.Destroy;
begin
  StartEvent.Free;
  DoneEvent.Free;
  inherited Destroy;
end;

procedure TH264SliceWorker.Execute;
begin
  while True do
    begin
      StartEvent.WaitFor(Infinite);
      StartEvent.ResetEvent;
      if FStop then
          Break;
      TH264_Encoder___(Owner).EncodeSliceRange(Index);
      DoneEvent.SetEvent;
    end;
end;

procedure TH264SliceWorker.StopAndWait;
begin
  FStop := True;
  StartEvent.SetEvent;
  WaitFor;
end;

{$IFDEF MSWINDOWS}
function GetCPUCount: int32_t;
var
  si: TSystemInfo;
begin
  FillChar(si, SizeOf(si), 0);
  GetSystemInfo(si);
  Result := si.dwNumberOfProcessors;
  if Result < 1 then
      Result := 1;
end;

type
  TH264_LCI_Entry = record
    Relationship: DWORD;
    Size: DWORD;
  end;

function H264_GetLogicalProcessorInformationEx(RelationshipType: DWORD; Buffer: Pointer;
  var ReturnedLength: DWORD): BOOL; stdcall; external 'kernel32.dll' name 'GetLogicalProcessorInformationEx';

{ Physical (non-SMT-sibling) core count. Used as the default auto thread cap:
  on an 8-core / 16-thread CPU 8 slice workers beat 16 (SMT siblings contend
  on the same execution units). Returns 0 when the API is unavailable. }
function GetPhysicalCoreCount: int32_t;
var
  len, cnt: DWORD;
  buf, p: PByte;
  e: ^TH264_LCI_Entry;
begin
  Result := 0;
  len := 0;
  H264_GetLogicalProcessorInformationEx(0 {RelationProcessorCore}, nil, len);
  if len = 0 then
      Exit;
  buf := GetMemory(len);
  try
    if H264_GetLogicalProcessorInformationEx(0, buf, len) then
      begin
        cnt := 0;
        p := buf;
        while NativeUInt(p) - NativeUInt(buf) + SizeOf(TH264_LCI_Entry) <= len do
          begin
            e := @p^;
            if e^.Size = 0 then
                Break;
            if e^.Relationship = 0 then
                inc(cnt);
            inc(p, e^.Size);
          end;
        Result := cnt;
      end;
  finally
    FreeMemory(buf);
  end;
end;
{$ELSE}

{ Linux / other POSIX targets: FPC's RTL CPUCount stays 1 on Linux, so the
  CPU topology is read from /proc/cpuinfo. }

{ Reads /proc/cpuinfo into a string; '' when the file is not readable. }
function H264_ReadProcCpuInfo: string;
var
  fs: TFileStream;
  buf: array[0..4095] of Byte;
  n: Integer;
begin
  { /proc/cpuinfo reports st_size = 0, so read until EOF instead of using Size. }
  Result := '';
  try
    fs := TFileStream.Create('/proc/cpuinfo', fmOpenRead or fmShareDenyNone);
    try
      repeat
        n := fs.Read(buf, SizeOf(buf));
        if n > 0 then
          begin
            SetLength(Result, Length(Result) + n);
            Move(buf[0], Result[Length(Result) - n + 1], n);
          end;
      until n <= 0;
    finally
      fs.Free;
    end;
  except
    Result := '';
  end;
end;

function H264_CpuInfoFieldValue(const L, Name: string): string;
var
  p: Integer;
begin
  Result := '';
  if Copy(L, 1, Length(Name)) <> Name then
      Exit;
  p := Pos(':', L);
  if p <= 0 then
      Exit;
  Result := Trim(Copy(L, p + 1, Length(L)));
end;

{ Number of logical processors: one "processor" line per hardware thread. }
function GetCPUCount: int32_t;
var
  S, line: string;
  i, e, n: Integer;
begin
  Result := 0;
  S := H264_ReadProcCpuInfo;
  n := Length(S);
  i := 1;
  while i <= n do
    begin
      e := i;
      while (e <= n) and (S[e] <> #10) do
          Inc(e);
      line := Copy(S, i, e - i);
      if (Length(line) > 0) and (line[Length(line)] = #13) then
          SetLength(line, Length(line) - 1);
      if (Length(line) >= 9) and (Copy(line, 1, 9) = 'processor') then
          Inc(Result);
      i := e + 1;
    end;
  if Result < 1 then
      Result := 1;
end;

{ Physical (non-SMT-sibling) core count: unique (physical id, core id) pairs.
  Returns 0 when /proc/cpuinfo has no topology lines (the caller then falls
  back to the logical count). }
function GetPhysicalCoreCount: int32_t;
var
  S, line, lc, phys: string;
  i, e, n: Integer;
  seen: TStringList;
begin
  Result := 0;
  phys := '';
  seen := TStringList.Create;
  try
    seen.Sorted := True;
    seen.Duplicates := dupIgnore;
    S := H264_ReadProcCpuInfo;
    n := Length(S);
    i := 1;
    while i <= n do
      begin
        e := i;
        while (e <= n) and (S[e] <> #10) do
            Inc(e);
        line := Copy(S, i, e - i);
        if (Length(line) > 0) and (line[Length(line)] = #13) then
            SetLength(line, Length(line) - 1);
        if line = '' then
            phys := ''
        else
          begin
            lc := LowerCase(line);
            if Copy(lc, 1, 11) = 'physical id' then
                phys := H264_CpuInfoFieldValue(lc, 'physical id')
            else if Copy(lc, 1, 7) = 'core id' then
              begin
                lc := H264_CpuInfoFieldValue(lc, 'core id');
                if lc <> '' then
                    seen.Add(phys + ':' + lc);
              end;
          end;
        i := e + 1;
      end;
    Result := seen.Count;
  finally
    seen.Free;
  end;
end;
{$ENDIF}

function TH264_Encoder___.GetThreadCount: int32_t;
begin
  if FThreadAuto then
      Result := FCurSlices
  else
      Result := FThreads;
end;

function TH264_Encoder___.CreateMBEncoder: TMacroblockEncoder;
begin
  case FParam.AnalysisLevel of
    0: Result := TMBEncoderNoAnalyse.Create;
    1: Result := TMBEncoderQuickAnalyse.Create;
    2: Result := TMBEncoderQuickAnalyseSATD.Create;
    else Result := TMBEncoderRateAnalyse.Create;
  end;
end;

procedure TH264_Encoder___.ConfigureStream(const s: TH264Stream);
begin
  s.FrameRate := FParam.FrameRate;
  s.qp := FParam.QParam;
  s.ChromaQPOffset := FParam.ChromaQParamOffset;
  s.KeyInterval := key_interval;
  s.NumRefFrames := num_ref_frames;
  if not FParam.LoopFilterEnabled then
      s.DisableLoopFilter;
end;

procedure TH264_Encoder___.InitSliceCtx(const idx, rowsCap: int32_t);
var
  ctx: ^TH264SliceCtx;
  bufSize: int32_t;
  w: TH264SliceWorker;
begin
  bufSize := rowsCap * mb_width * 512 + 65536;
  ctx := @FSliceCtx[idx];
  FillChar(ctx^, SizeOf(TH264SliceCtx), 0);
  ctx^.Stats := TFrameStats.Create;
  ctx^.BSBufSize := bufSize;
  ctx^.BSBuf := GetMemory(bufSize);
  ctx^.OutBuf := GetMemory(bufSize);
  FSliceErrors[idx] := '';
  if idx = 0 then
    begin
      ctx^.Stream := h264s;
      ctx^.MBEnc := mb_enc;
      ctx^.ME := me;
      ctx^.OwnedObjects := False;
    end
  else
    begin
      ctx^.OwnedObjects := True;
      ctx^.Stream := TH264Stream.Create(width, height, mb_width, mb_height);
      ConfigureStream(ctx^.Stream);
      ctx^.Stream.SEIString := FParam.ToPascalString;
      ctx^.ME := TMotionEstimator.Create(width, height, mb_width, mb_height, mc, ctx^.Stream.GetInterPredCostEvaluator);
      ctx^.ME.subme := FParam.SubpixelMELevel;
      ctx^.MBEnc := CreateMBEncoder;
      ctx^.MBEnc.num_ref_frames := num_ref_frames;
      ctx^.MBEnc.mc := mc;
      ctx^.MBEnc.me := ctx^.ME;
      ctx^.MBEnc.h264s := ctx^.Stream;
      ctx^.MBEnc.ChromaQPOffset := FParam.ChromaQParamOffset;
      ctx^.MBEnc.chroma_coding := not FParam.IgnoreChroma;
      ctx^.MBEnc.Loopfilter := FParam.LoopFilterEnabled;
      w := TH264SliceWorker.Create(idx, Self);
      FWorkers[idx - 1] := w;
      w.Start; // worker starts listening on its StartEvent
      inc(FWorkersCreated);
    end;
  ctx^.MBEnc.UseSliceBounds := True;
  ctx^.MBEnc.SliceTopRow := ctx^.TopRow;
  ctx^.MBEnc.SliceBottomRow := ctx^.BottomRow;
  ctx^.MBEnc.DeferBStrength := True;
end;

procedure TH264_Encoder___.SetupSliceContexts;
var
  i, base, extra, rows, maxRows, row: int32_t;
begin
  SetLength(FSliceCtx, FThreads);
  SetLength(FSliceErrors, FThreads);
  SetLength(FWorkers, FThreads - 1);
  FWorkersCreated := 0;

  base := mb_height div FThreads;
  extra := mb_height mod FThreads;
  maxRows := base;
  if extra > 0 then
      inc(maxRows);

  row := 0;
  for i := 0 to FThreads - 1 do
    begin
      rows := base;
      if i < extra then
          inc(rows);
      InitSliceCtx(i, maxRows);
      FSliceCtx[i].TopRow := row;
      FSliceCtx[i].BottomRow := row + rows - 1;
      FSliceCtx[i].MBEnc.SliceTopRow := FSliceCtx[i].TopRow;
      FSliceCtx[i].MBEnc.SliceBottomRow := FSliceCtx[i].BottomRow;
      inc(row, rows);
    end;
end;

{ Auto mode: grow the persistent pool on demand. Called by the calling thread
  while dispatching slices; idle workers sit on StartEvent (listening). }
procedure TH264_Encoder___.EnsureSliceCtx(const idx: int32_t);
var
  oldLen, k, rowsCap: int32_t;
begin
  if idx < length(FSliceCtx) then
      Exit;
  oldLen := length(FSliceCtx);
  SetLength(FSliceCtx, idx + 1);
  SetLength(FSliceErrors, idx + 1);
  SetLength(FWorkers, idx); // FWorkers[i-1] serves FSliceCtx[i], i >= 1
  for k := oldLen to idx do
    begin
      if k = 0 then
          rowsCap := mb_height
      else
        begin
          // auto mode always runs >= 2 slices, so a worker slice never owns
          // more than half of the MB rows (+1 for the remainder)
          rowsCap := (mb_height + 1) div 2 + 1;
          if rowsCap > mb_height then
              rowsCap := mb_height;
        end;
      InitSliceCtx(k, rowsCap);
    end;
end;

procedure TH264_Encoder___.UpdateAutoTuning(mainT, joinT: Double; createdNow: Boolean);
begin
  if not FThreadAuto then
      Exit;
  // a frame that had to spawn new worker threads includes their construction
  // cost in joinT; skip tuning for that frame
  if createdNow then
      Exit;
  if (FCurSlices < FThreads) and (joinT <= mainT * 1.25) then
    begin
      // workers finished before/with the caller thread: caller is the critical
      // path -> double the slice count (lazy workers spawn on the next frame)
      FCurSlices := FCurSlices * 2;
      if FCurSlices > FThreads then
          FCurSlices := FThreads;
    end;
end;
constructor TH264_Encoder___.Create(var Param_: TEncodingParameters);
var
  cpuCount: int32_t;
begin
  inherited Create;

  FParam := Param_;

  width := Param_.FrameWidth;
  height := Param_.FrameHeight;
  num_ref_frames := Param_.NumReferenceFrames;
  key_interval := Param_.KeyFrameInterval;

  frame_num := 0;
  last_keyframe_num := 0;
  mb_width := width div 16;
  mb_height := height div 16;
  if (width and $F) > 0 then
      inc(mb_width);
  if (height and $F) > 0 then
      inc(mb_height);
  mb_count := mb_width * mb_height;

  h264s := TH264Stream.Create(width, height, mb_width, mb_height);
  ConfigureStream(h264s);

  frames := TFrameManager.Create(num_ref_frames, mb_width, mb_height);

  mc := TMotionCompensation.Create;
  me := TMotionEstimator.Create(width, height, mb_width, mb_height, mc, h264s.GetInterPredCostEvaluator);
  me.subme := Param_.SubpixelMELevel;

  RC := TRatecontrol.Create;
  if Param_.ABRRateControlEnabled then
      RC.Set2pass(Param_.Bitrate, Param_.FrameCount, Param_.FrameRate)
  else
      RC.SetConstQP(Param_.QParam);

  mb_enc := CreateMBEncoder;
  mb_enc.num_ref_frames := num_ref_frames;
  mb_enc.chroma_coding := True;
  mb_enc.mc := mc;
  mb_enc.me := me;
  mb_enc.h264s := h264s;
  mb_enc.ChromaQPOffset := Param_.ChromaQParamOffset;
  mb_enc.chroma_coding := not Param_.IgnoreChroma;
  mb_enc.Loopfilter := Param_.LoopFilterEnabled;

  Stats := TStreamStats.Create;
  h264s.SEIString := Param_.ToPascalString;

  // slice-parallel setup: thread count is limited by the number of MB rows
  FThreadAuto := Param_.AutoThreads;
  FThreads := Param_.ThreadCount;
  if FThreads < 1 then
      FThreads := 1;
  if FThreads > MAX_ENCODER_THREADS then
      FThreads := MAX_ENCODER_THREADS;
  if FThreadAuto then
    begin
      // auto mode: ThreadCount >= 2 is the user's cap; <= 1 means "pick for me":
      // use the physical core count (fallback logical CPUs)
      cpuCount := GetCPUCount;
      if Param_.ThreadCount < 2 then
        begin
          FThreads := GetPhysicalCoreCount;
          if (FThreads < 1) or (FThreads > cpuCount) then
              FThreads := cpuCount;
        end
      else if FThreads > cpuCount then
          FThreads := cpuCount;
    end;
  if FThreads > mb_height then
      FThreads := mb_height;
  if FThreadAuto and (FThreads > 2) then
    begin
      // keep at least ~4 MB rows per slice (64 pixel rows): tiny frames must
      // not be cut into dozens of slices
      cpuCount := mb_height div 4;
      if cpuCount < 2 then
          cpuCount := 2;
      if FThreads > cpuCount then
          FThreads := cpuCount;
    end;
  if FThreads < 2 then
    begin
      FThreadAuto := False; // degenerate: 1 MB row -> single slice, no pool
      FThreads := 1;
    end;
  FSliceMode := FThreads > 1;
  FCurSlices := FThreads;
  FLastSlices := FThreads;
  FWorkersCreated := 0;
  FIdrPicId := 0;
  FDbgSliceMain := 0;
  FDbgSliceJoin := 0;
  FDbgSlicePost := 0;
  FDbgCopy := 0;
  FDbgHpel := 0;
  FDbgTail := 0;
  if FSliceMode then
    begin
      if FThreadAuto then
        begin
          // start small; the pool grows lazily (2 -> 4 -> 8 -> ... -> cap)
          FCurSlices := 2;
          if FCurSlices > FThreads then
              FCurSlices := FThreads;
          SetLength(FSliceCtx, 1);
          SetLength(FSliceErrors, 1);
          SetLength(FWorkers, 0);
          InitSliceCtx(0, mb_height);
        end
      else
          SetupSliceContexts;
    end;end;

destructor TH264_Encoder___.Destroy;
var
  i: int32_t;
begin
  if length(FWorkers) > 0 then
    begin
      for i := 0 to length(FWorkers) - 1 do
        if FWorkers[i] <> nil then
            FWorkers[i].StopAndWait;
      for i := 0 to length(FWorkers) - 1 do
        begin
          FWorkers[i].Free;
          FWorkers[i] := nil;
        end;
    end;
  for i := 0 to length(FSliceCtx) - 1 do
    begin
      if FSliceCtx[i].OwnedObjects then
        begin
          DisposeObject(FSliceCtx[i].MBEnc);
          DisposeObject(FSliceCtx[i].ME);
          DisposeObject(FSliceCtx[i].Stream);
        end;
      DisposeObject(FSliceCtx[i].Stats);
      if FSliceCtx[i].BSBuf <> nil then
          FreeMemory(FSliceCtx[i].BSBuf);
      if FSliceCtx[i].OutBuf <> nil then
          FreeMemory(FSliceCtx[i].OutBuf);
    end;
  SetLength(FSliceCtx, 0);
  SetLength(FWorkers, 0);
  RC.Free;
  frames.Free;
  me.Free;
  mc.Free;
  h264s.Free;
  mb_enc.Free;
  Stats.Free;
  inherited Destroy;
end;

procedure TH264_Encoder___.EncodeFrame(const img: TPlanarImage; buffer: uint8_p; out stream_size: uint32_t);
var
  i, total: int32_t;
  tA, tB, tC, tD, tE: Double;
begin
  tA := NowQPC;
  frames.GetFree(fenc);
  frame_img2frame_copy(fenc, img);
  fenc.Num := frame_num;
  tB := NowQPC;
  FDbgCopy := FDbgCopy + (tB - tA);

  if (frame_num = 0) or (frame_num - last_keyframe_num >= key_interval) then
      SetISlice
  else
      SetPSlice;

  if FSliceMode then
    begin
      // slice-parallel: one attempt, then re-encode P as IDR on scene cut
      if TryEncodeFrameParallel(img) = False then
        begin
          SetISlice;
          TryEncodeFrameParallel(img);
        end;
      total := 0;
      for i := 0 to FLastSlices - 1 do
          inc(total, FSliceCtx[i].OutSize);
      if total > 0 then
          for i := 0 to FLastSlices - 1 do
            begin
              CopyPtr(FSliceCtx[i].OutBuf, buffer, FSliceCtx[i].OutSize);
              inc(buffer, FSliceCtx[i].OutSize);
            end;
      stream_size := total;
      if fenc.ftype = SLICE_I then
        begin
          if FIdrPicId = 65535 then
              FIdrPicId := 0
          else
              inc(FIdrPicId);
        end;
    end
  else
    begin
      // encode frame (or reencode P as I)
      tC := NowQPC;
      if TryEncodeFrame(img) = False then
        begin
          SetISlice;
          TryEncodeFrame(img);
        end;
      // convert bitstream to bytestream of NAL units
      h264s.GetSliceBitstream(buffer, stream_size);
      tD := NowQPC;
      FDbgSliceMain := FDbgSliceMain + (tD - tC);
    end;

  // prepare reference frame for ME
  tE := NowQPC;
  frame_paint_edges(fenc);
  if FParam.SubpixelMELevel > 0 then
      frame_hpel_interpolate(fenc);
  FDbgHpel := FDbgHpel + (NowQPC - tE);

  RC.Update(frame_num, stream_size * 8, fenc);
  fenc.Stats.size_bytes := stream_size;
  UpdateStats;

  frames.InsertRef(fenc);
  inc(frame_num);
  FDbgTail := FDbgTail + (NowQPC - tE);
end;

procedure TH264_Encoder___.SetISlice;
begin
  fenc.ftype := SLICE_I;
  last_keyframe_num := frame_num;
end;

procedure TH264_Encoder___.SetPSlice;
var
  i: int32_t;
begin
  fenc.num_ref_frames := Min(num_ref_frames, frame_num - last_keyframe_num);
  fenc.ftype := SLICE_P;
  frames.SetRefs(fenc, frame_num, fenc.num_ref_frames);
  me.NumReferences := fenc.num_ref_frames;
  for i := 1 to length(FSliceCtx) - 1 do
      FSliceCtx[i].ME.NumReferences := fenc.num_ref_frames;
end;

function TH264_Encoder___.TryEncodeFrame(const img: TPlanarImage): Boolean;
var
  x, y: int32_t;
  deblocker: IDeblocker;
  Loopfilter: Boolean;
begin
  Result := True;

  if img.QParam <> QPARAM_AUTO then
      fenc.qp := img.QParam
  else
      fenc.qp := RC.GetQP(frame_num, fenc.ftype);
  h264s.InitSlice(fenc.ftype, fenc.qp, fenc.num_ref_frames, fenc.bs_buf);

  fenc.Stats.Clear;
  mb_enc.SetFrame(fenc);
  Loopfilter := FParam.LoopFilterEnabled;
  if Loopfilter then
      deblocker := GetNewDeblocker(fenc, not(FParam.AdaptiveQuant), FParam.FilterThreadEnabled);

  for y := 0 to (mb_height - 1) do
    begin
      for x := 0 to (mb_width - 1) do
          mb_enc.Encode(x, y);

      if SceneCut(y) then
        begin
          Result := False;
          h264s.AbortSlice;
          Break;
        end;

      if Loopfilter then
          deblocker.MBRowFinished;
    end;

  // finish frame processing. If we don't do any deblocking, SSD is already calculated at the last stage of macroblock encoding
  if Loopfilter then
    begin
      deblocker.FrameFinished;
      deblocker.Free;
      if Result then
          GetFrameSSD;
    end;
end;

procedure TH264_Encoder___.EncodeSliceRange(const idx: int32_t);
var
  ctx: ^TH264SliceCtx;
  x, y: int32_t;
begin
  try
    ctx := @FSliceCtx[idx];
    ctx^.OutSize := 0;
    ctx^.MBEnc.SetFrame(fenc);
    ctx^.MBEnc.UseStats(ctx^.Stats);
    for y := ctx^.TopRow to ctx^.BottomRow do
      for x := 0 to mb_width - 1 do
          ctx^.MBEnc.Encode(x, y);
    ctx^.Stream.GetSliceBitstream(ctx^.OutBuf, ctx^.OutSize);
  except
    on e: Core_Exception do
        FSliceErrors[idx] := e.Message;
  end;
end;

function TH264_Encoder___.TryEncodeFrameParallel(const img: TPlanarImage): Boolean;
var
  i, n, base, extra, rows, row: int32_t;
  sliceFrameNum: int32_t;
  isIdr: Boolean;
  ctx: ^TH264SliceCtx;
  err: string;
  t0, t1, t2, t3, mainT, joinT: Double;
  createdNow: Boolean;
begin
  Result := True;

  if img.QParam <> QPARAM_AUTO then
      fenc.qp := img.QParam
  else
      fenc.qp := RC.GetQP(frame_num, fenc.ftype);

  fenc.Stats.Clear;
  isIdr := fenc.ftype = SLICE_I;
  if isIdr then
      sliceFrameNum := 0
  else
      sliceFrameNum := frame_num - last_keyframe_num;

  n := FCurSlices;
  if n > FThreads then
      n := FThreads;
  if n < 1 then
      n := 1;
  FLastSlices := n;
  createdNow := False;

  // slice partition of this frame + lazy on-demand worker creation (auto mode):
  // a slice that has no worker yet gets one created right here; workers that
  // already exist are waiting on their StartEvent (listening) and get reused.
  base := mb_height div n;
  extra := mb_height mod n;
  row := 0;
  for i := 0 to n - 1 do
    begin
      rows := base;
      if i < extra then
          inc(rows);
      if (i > 0) and (i >= length(FSliceCtx)) then
        begin
          EnsureSliceCtx(i);
          createdNow := True;
        end;
      ctx := @FSliceCtx[i];
      ctx^.TopRow := row;
      ctx^.BottomRow := row + rows - 1;
      ctx^.MBEnc.SliceTopRow := ctx^.TopRow;
      ctx^.MBEnc.SliceBottomRow := ctx^.BottomRow;
      inc(row, rows);
    end;

  // per-slice slice headers: same picture identity (frame_num, idr_pic_id),
  // first_mb_in_slice = TopRow * mb_width, SPS/PPS/SEI only in slice 0
  for i := 0 to n - 1 do
    begin
      ctx := @FSliceCtx[i];
      ctx^.Stream.InitSliceEx(ctx^.TopRow * mb_width, sliceFrameNum, isIdr, FIdrPicId,
        fenc.ftype, fenc.qp, fenc.num_ref_frames, ctx^.BSBuf, i = 0);
      ctx^.ME.NumReferences := fenc.num_ref_frames;
      ctx^.Stats.Clear;
      ctx^.OutSize := 0;
      FSliceErrors[i] := '';
    end;

  // wake the workers for slices 1..n-1; the calling thread encodes slice 0
  t0 := NowQPC;
  for i := 1 to n - 1 do
      FWorkers[i - 1].StartEvent.SetEvent;
  EncodeSliceRange(0);
  t1 := NowQPC;
  for i := 1 to n - 1 do
    begin
      FWorkers[i - 1].DoneEvent.WaitFor(Infinite);
      FWorkers[i - 1].DoneEvent.ResetEvent;
    end;
  t2 := NowQPC;
  mainT := t1 - t0;
  joinT := t2 - t1;
  FDbgSliceMain := FDbgSliceMain + mainT;
  FDbgSliceJoin := FDbgSliceJoin + joinT;

  err := '';
  for i := 0 to n - 1 do
    if FSliceErrors[i] <> '' then
      begin
        err := Format('slice %d: %s', [i, FSliceErrors[i]]);
        Break;
      end;
  if err <> '' then
      raise Core_Exception.Create('H264 slice encode failed: ' + err);

  // merge per-slice statistics into the frame accumulator
  for i := 0 to n - 1 do
      fenc.Stats.Add(FSliceCtx[i].Stats);

  // scene cut on a P frame: report failure so the caller re-encodes as IDR
  if (fenc.ftype = SLICE_P) and SceneCut(mb_height - 1) then
    begin
      FDbgSlicePost := FDbgSlicePost + (NowQPC - t2);
      Result := False;
      Exit;
    end;

  // loop filter: bS across slice borders needs the finished neighbour slices,
  // so boundary strength + deblocking run here, single threaded, after the join
  if FParam.LoopFilterEnabled then
    begin
      for i := 0 to mb_count - 1 do
          CalculateBStrength(@fenc.mbs[i]);
      for i := 0 to mb_height - 1 do
          DeblockMBRow(i, fenc, not FParam.AdaptiveQuant);
      GetFrameSSD;
    end;
  t3 := NowQPC;
  FDbgSlicePost := FDbgSlicePost + (t3 - t2);
  if FThreadAuto then
      UpdateAutoTuning(mainT, joinT, createdNow);
end;
function TH264_Encoder___.SceneCut(const mbrow: int32_t): Boolean;
begin
  Result := False;
  if (fenc.ftype = SLICE_P) and (mbrow > mb_height div 2) then
    begin
      if (2 * fenc.Stats.mb_i4_count > mb_count)
        or (4 * int32_t(fenc.Stats.mb_i16_count) > 3 * mb_count)
        or (8 * int32_t(fenc.Stats.mb_i4_count + fenc.Stats.mb_i16_count) > 7 * mb_count)
      then
          Result := True;
    end;
end;

procedure TH264_Encoder___.GetLastFrameSSD(out ssd: array of Int64_t);
begin
  case length(ssd) of
    0:;
    1 .. 2:
      ssd[0] := fenc.Stats.ssd[0];
    else
      begin
        ssd[0] := fenc.Stats.ssd[0];
        ssd[1] := fenc.Stats.ssd[1];
        ssd[2] := fenc.Stats.ssd[2];
      end;
  end;
end;

procedure TH264_Encoder___.GetLastFrame(out last_frame: TFrame);
begin
  last_frame := fenc;
end;

// update stream stats with current frame's stats
procedure TH264_Encoder___.UpdateStats;
begin
  if fenc.ftype = SLICE_I then
      inc(Stats.i_count)
  else
      inc(Stats.p_count);
  Stats.Add(fenc.Stats);
end;

procedure TH264_Encoder___.GetFrameSSD;
var
  x, y: int32_t;
  mb: PMacroblock;
begin
  for y := 0 to (mb_height - 1) do
    begin
      for x := 0 to (mb_width - 1) do
        begin
          mb := @fenc.mbs[y * mb_width + x];
          DSP.pixel_load_16x16(mb^.pixels, mb^.pfdec, fenc.stride);
          DSP.pixel_load_8x8(mb^.pixels_c[0], mb^.pfdec_c[0], fenc.stride_c);
          DSP.pixel_load_8x8(mb^.pixels_c[1], mb^.pfdec_c[1], fenc.stride_c);

          inc(fenc.Stats.ssd[0], DSP.ssd_16x16(mb^.pixels, mb^.pfenc, fenc.stride));
          inc(fenc.Stats.ssd[1], DSP.ssd_8x8(mb^.pixels_c[0], mb^.pfenc_c[0], fenc.stride_c));
          inc(fenc.Stats.ssd[2], DSP.ssd_8x8(mb^.pixels_c[1], mb^.pfenc_c[1], fenc.stride_c));
        end;
    end;
end;

end.
