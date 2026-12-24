unit GW.h265.Encoder;
{ H.265/HEVC encoder.

  Scope: 8-bit 4:2:0, IDR pictures only, CTB 16x16, exactly one coding unit per
  CTB, a single 16x16 luma transform block plus 8x8 Cb/Cr blocks. Luma
  prediction is PLANAR (MPM index 0, always valid for this geometry) and the
  chroma mode is derived from luma.

  Every syntax element is emitted in the order FFmpeg's HEVC decoder reads it.
  The reconstruction buffer is updated in coding order because later CTBs
  predict from reconstructed neighbours, not from the source picture.

  Multithreading (slice-parallel) is the same mechanism as X:\h264
  (TFevh264Encoder / TH264_Writer):
    * the picture is split into N horizontal CTB-row bands, each band is one
      independent slice segment (own slice header + own CABAC stream + own
      terminate bin); slice 0 is encoded by the calling thread while workers
      1..N-1 run in parallel, each on its own row band;
    * top CTB rows of a slice treat the rows above as unavailable for intra
      prediction (the decoder does the same through IntraPredictToImageSlice);
    * deblocking is a single whole-frame pass after the join (slice header
      signals loop_filter_across_slices_enabled when the loop filter is on),
      byte-compatible with FFmpeg's reconstruction;
    * AutoThreads=True starts with two slices and grows the slice count (up to
      the resolved cap) while the join time stays close to the main slice time;
      workers are created on demand and wait for their next job in between;
    * ThreadCount = 1 (the default) is the original single-slice encoder and
      produces the byte-identical bitstream.

  Thread settings (ThreadCount / AutoThreads / MultithreadEnabled) must be
  assigned before the first EncodeIDR. Mirrors TH264_Writer: AutoThreads=True
  with ThreadCount<2 picks the physical core count; with ThreadCount>=2 the
  explicit value is an upper cap. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, SyncObjs,
  {$IFDEF MSWINDOWS}Windows,{$ENDIF}
  {$IFDEF LINUX}Linux, UnixType,{$ENDIF}
  Z.Core, GW.h265.Types, GW.h265.Tables, GW.h265.BitStream,
  GW.h265.Params, GW.h265.CABAC, GW.h265.Transform, GW.h265.Residual,
  GW.h265.IntraPred, GW.h265.Deblock;

const
  MAX_H265_ENCODER_THREADS = 64;

type
  { One slice-segment context: its own bit writer, CABAC encoder, context
    array, slice-header fields and output NAL (Annex-B with start code). }
  TH265SliceCtx = record
    W : TBitWriter;
    Enc : TCabacEncoder;
    Ctx : TH265Contexts;
    TopRow, BottomRow : Integer;   { inclusive CTB row range }
    OutNal : TBytes;
  end;

  { Persistent slice worker. Waits on StartEvent, encodes its row band,
    signals DoneEvent, then waits again for the next picture (no thread is
    created per frame). Same design as TH264SliceWorker. }
  TH265SliceWorker = class(TThread)
  private
    FStop : Boolean;
  public
    Index : Integer;
    Owner : TObject;
    StartEvent : TSimpleEvent;
    DoneEvent : TSimpleEvent;
    constructor Create(AIndex: Integer; AOwner: TObject);
    destructor  Destroy; override;
    procedure   Execute; override;
    procedure   StopAndWait;
  end;

  { One encoder instance owns the parameter sets and the reconstruction frame. }
  TH265Encoder = class
  private
    FSps : TSpsInfo;
    FPps : TPpsInfo;
    FWidth, FHeight, FQp : Integer;
    { HEVC parameter-set options; all are read again by PrepareParameterSets
      before every picture so callers may change them between frames. }
    FFrameRate : Integer;
    FCbQpOffset, FCrQpOffset : Integer;
    FPpsInitQpMinus26 : Integer;
    FLoopFilterEnabled : Boolean;
    FBetaOffsetDiv2, FTcOffsetDiv2 : Integer;
    FKeyNalType : Integer;
    FCtbCols, FCtbRows : Integer;
    FRecon : TPlanarImage;
    FFrames : Int64;
    { Cached diagnostic switches: GetEnvironmentVariable is very slow under
      FPC and these checks run once per coding tree block. }
    FBinLog : Boolean;
    FDump : Boolean;
    { --- slice-parallel threading (mirrors TFevh264Encoder) --- }
    FThreadCfg : Integer;        { configured ThreadCount (1..MAX) }
    FThreadAuto : Boolean;       { auto mode switch }
    FThreads : Integer;          { resolved cap: fixed slices or auto cap }
    FCurSlices : Integer;        { slices for the next picture (auto: grows) }
    FLastSlices : Integer;       { slices used by the last picture }
    FWorkersCreated : Integer;   { workers started since the last resolve }
    FSliceMode : Boolean;        { FThreads > 1 }
    FThreadsResolved : Boolean;
    FSliceCtx : array of TH265SliceCtx;
    FWorkers : array of TH265SliceWorker;
    FSliceErrors : array of string;
    FDbgSliceMain, FDbgSliceJoin, FDbgSlicePost : Double;
    FSliceSrc : TPlanarImage;    { source picture the workers read }
    function  MakeNal(nalType: Integer; const payload: TBytes): TBytes;
    function  MakeAnnexBNal(nalType: Integer; const payload: TBytes): TBytes;
    function  BuildParamSets: TBytes;
    procedure PrepareParameterSets;
    procedure CodeCtuIntra(enc: TCabacEncoder; var ctx: TH265Contexts;
      const src: TPlanarImage; const recon: TPlanarImage; x0, y0, sliceTopY: Integer);
    function  EncodePicture(const src: TPlanarImage; nalType, pocLsb: Integer;
      withParamSets: Boolean): TBytes;
    function  EncodePictureParallel(const src: TPlanarImage): TBytes;
    procedure EncodeSliceRange(idx: Integer);
    procedure InitSliceCtx(idx: Integer);
    procedure SetupSliceContexts;
    procedure EnsureSliceCtx(idx: Integer);
    procedure ReleaseSliceState;
    procedure ResolveThreads;
    procedure UpdateAutoTuning(mainT, joinT: Double; createdNow: Boolean);
    function  GetThreadCount: Integer;
    function  GetMultithreadEnabled: Boolean;
    procedure SetThreadCount(v: Integer);
    procedure SetAutoThreads(v: Boolean);
    procedure SetMultithreadEnabled(v: Boolean);
  public
    constructor Create(AWidth, AHeight, AQp: Integer);
    destructor  Destroy; override;
    { Encodes one picture as an IDR slice; returns Annex-B NAL units
      (VPS, SPS, PPS and the slice(s)). }
    function  EncodeIDR(const src: TPlanarImage): TBytes;
    property  Width: Integer read FWidth;
    property  Height: Integer read FHeight;
    property  Qp: Integer read FQp;
    property  Recon: TPlanarImage read FRecon;

    { HEVC-specific encoder controls (all optional; defaults preserve the
      original behavior except FrameRate now writes SPS VUI timing). }
    property  FrameRate: Integer read FFrameRate write FFrameRate;
    property  CbQpOffset: Integer read FCbQpOffset write FCbQpOffset;
    property  CrQpOffset: Integer read FCrQpOffset write FCrQpOffset;
    property  PpsInitQpMinus26: Integer read FPpsInitQpMinus26 write FPpsInitQpMinus26;
    property  LoopFilterEnabled: Boolean read FLoopFilterEnabled write FLoopFilterEnabled;
    property  BetaOffsetDiv2: Integer read FBetaOffsetDiv2 write FBetaOffsetDiv2;
    property  TcOffsetDiv2: Integer read FTcOffsetDiv2 write FTcOffsetDiv2;
    property  KeyNalType: Integer read FKeyNalType write FKeyNalType;

    { --- multithreading controls (mirror TH264_Writer / TFevh264Encoder) --- }
    { Configured slice count. In auto mode this is the upper cap (0/1 = let
      AutoThreads pick); the value actually used is reported back here: in
      auto mode it is the current slice count, otherwise the fixed cap. Must
      be assigned before the first EncodeIDR. }
    property  ThreadCount: Integer read GetThreadCount write SetThreadCount;
    { Resolved cap (fixed slice count, or the auto-mode ceiling). }
    property  MaxThreadCount: Integer read FThreads;
    property  AutoThreads: Boolean read FThreadAuto write SetAutoThreads;
    property  MultithreadEnabled: Boolean read GetMultithreadEnabled write SetMultithreadEnabled;
    { Number of persistent slice workers started (excludes the main thread). }
    property  WorkersCreated: Integer read FWorkersCreated;
    { Number of slice segments in the most recently encoded picture. }
    property  LastSliceCount: Integer read FLastSlices;
    { Per-frame timing accumulators, milliseconds. }
    property  DbgSliceMain: Double read FDbgSliceMain;
    property  DbgSliceJoin: Double read FDbgSliceJoin;
    property  DbgSlicePost: Double read FDbgSlicePost;
  end;

implementation

{$IFDEF MSWINDOWS}
function H265_GetLogicalProcessorInformationEx(RelationshipType: DWORD; Buffer: Pointer;
  var ReturnedLength: DWORD): BOOL; stdcall; external 'kernel32.dll' name 'GetLogicalProcessorInformationEx';

function QPCFreq: Int64;
begin
  QueryPerformanceFrequency(Result);
  if Result <= 0 then
    Result := 1;
end;

function NowTicks: Int64;
begin
  QueryPerformanceCounter(Result);
end;

function GetCPUCount: Integer;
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
  TH265_LCI_Entry = record
    Relationship: DWORD;
    Size: DWORD;
  end;

{ Physical (non-SMT-sibling) core count. Used as the default auto thread cap:
  on an 8-core / 16-thread CPU 8 slice workers beat 16 (SMT siblings contend
  on the same execution units). Returns 0 when the API is unavailable. }
function GetPhysicalCoreCount: Integer;
var
  len, cnt: DWORD;
  buf, p: PByte;
  e: ^TH265_LCI_Entry;
begin
  Result := 0;
  len := 0;
  H265_GetLogicalProcessorInformationEx(0 {RelationProcessorCore}, nil, len);
  if len = 0 then
    Exit;
  buf := GetMemory(len);
  try
    if H265_GetLogicalProcessorInformationEx(0, buf, len) then
    begin
      cnt := 0;
      p := buf;
      while NativeUInt(p) - NativeUInt(buf) + SizeOf(TH265_LCI_Entry) <= len do
      begin
        e := @p^;
        if e^.Size = 0 then
          Break;
        if e^.Relationship = 0 then
          Inc(cnt);
        Inc(p, e^.Size);
      end;
      Result := cnt;
    end;
  finally
    FreeMemory(buf);
  end;
end;
{$ELSE}

{ Linux / other POSIX targets: NowTicks is clock_gettime(CLOCK_MONOTONIC)
  nanoseconds (QPCFreq = 1e9), and the CPU topology comes from /proc/cpuinfo
  because FPC's RTL CPUCount stays 1 on Linux. }

function QPCFreq: Int64;
begin
  Result := 1000000000;
end;

function NowTicks: Int64;
var
  ts: TTimeSpec;
begin
  if clock_gettime(CLOCK_MONOTONIC, @ts) = 0 then
      Result := Int64(ts.tv_sec) * 1000000000 + ts.tv_nsec
  else
      Result := 0;
end;

function H265_ReadProcCpuInfo: string;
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

function H265_CpuInfoFieldValue(const L, Name: string): string;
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

function GetCPUCount: Integer;
var
  S, line: string;
  i, e, n: Integer;
begin
  Result := 0;
  S := H265_ReadProcCpuInfo;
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

function GetPhysicalCoreCount: Integer;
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
    S := H265_ReadProcCpuInfo;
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
                phys := H265_CpuInfoFieldValue(lc, 'physical id')
            else if Copy(lc, 1, 7) = 'core id' then
              begin
                lc := H265_CpuInfoFieldValue(lc, 'core id');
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

{ ---------- slice worker ---------- }

constructor TH265SliceWorker.Create(AIndex: Integer; AOwner: TObject);
begin
  inherited Create(True); // suspended until Start
  Index := AIndex;
  Owner := AOwner;
  FStop := False;
  StartEvent := TSimpleEvent.Create;
  DoneEvent := TSimpleEvent.Create;
end;

destructor TH265SliceWorker.Destroy;
begin
  StartEvent.Free;
  DoneEvent.Free;
  inherited Destroy;
end;

procedure TH265SliceWorker.Execute;
begin
  while True do
  begin
    StartEvent.WaitFor(Infinite);
    StartEvent.ResetEvent;
    if FStop then
      Break;
    TH265Encoder(Owner).EncodeSliceRange(Index);
    DoneEvent.SetEvent;
  end;
end;

procedure TH265SliceWorker.StopAndWait;
begin
  FStop := True;
  StartEvent.SetEvent;
  WaitFor;
end;

{ ---------- encoder ---------- }

constructor TH265Encoder.Create(AWidth, AHeight, AQp: Integer);
begin
  inherited Create;
  if (AWidth < 16) or (AHeight < 16) or
     ((AWidth and 15) <> 0) or ((AHeight and 15) <> 0) then
    raise Core_Exception.CreateFmt('Picture size %dx%d must be a multiple of 16 and at least 16',
      [AWidth, AHeight]);
  if (AQp < 0) or (AQp > 51) then
    raise Core_Exception.CreateFmt('QP %d out of range', [AQp]);
  FWidth := AWidth;
  FHeight := AHeight;
  FQp := AQp;
  FCtbCols := AWidth div 16;
  FCtbRows := AHeight div 16;
  FFrameRate := 25;
  FCbQpOffset := 0;
  FCrQpOffset := 0;
  FPpsInitQpMinus26 := 0;
  FLoopFilterEnabled := False;
  FBetaOffsetDiv2 := 0;
  FTcOffsetDiv2 := 0;
  FKeyNalType := NAL_IDR_W_RADL;
  FThreadCfg := 1;
  FThreadAuto := False;
  FThreads := 1;
  FCurSlices := 1;
  FLastSlices := 1;
  FWorkersCreated := 0;
  FSliceMode := False;
  FThreadsResolved := False;
  FDbgSliceMain := 0;
  FDbgSliceJoin := 0;
  FDbgSlicePost := 0;
  DefaultSPS(FSps, AWidth, AHeight);
  PrepareParameterSets;
  FRecon := TPlanarImage.Create(AWidth, AHeight);
  FFrames := 0;
  FBinLog := SysUtils.GetEnvironmentVariable('H265_BINLOG') <> '';
  FDump := SysUtils.GetEnvironmentVariable('H265_DUMP') <> '';
end;

destructor TH265Encoder.Destroy;
begin
  ReleaseSliceState;
  FRecon.Free;
  inherited Destroy;
end;

{ Stops and frees every slice worker, then the per-slice codec objects. Also
  called before a re-resolve so that changing ThreadCount before the first
  EncodeIDR does not leak the earlier workers. }
procedure TH265Encoder.ReleaseSliceState;
var
  i: Integer;
begin
  if Length(FWorkers) > 0 then
  begin
    for i := 0 to Length(FWorkers) - 1 do
      if FWorkers[i] <> nil then
        FWorkers[i].StopAndWait;
    for i := 0 to Length(FWorkers) - 1 do
    begin
      FWorkers[i].Free;
      FWorkers[i] := nil;
    end;
  end;
  for i := 0 to Length(FSliceCtx) - 1 do
  begin
    if FSliceCtx[i].Enc <> nil then
      FSliceCtx[i].Enc.Free;
    if FSliceCtx[i].W <> nil then
      FSliceCtx[i].W.Free;
    FSliceCtx[i].OutNal := nil;
  end;
  SetLength(FSliceCtx, 0);
  SetLength(FSliceErrors, 0);
  SetLength(FWorkers, 0);
  FWorkersCreated := 0;
end;

function TH265Encoder.GetThreadCount: Integer;
begin
  if not FThreadsResolved then
    ResolveThreads;
  if FThreadAuto then
    Result := FCurSlices
  else
    Result := FThreads;
end;

function TH265Encoder.GetMultithreadEnabled: Boolean;
begin
  Result := FThreadAuto or (FThreadCfg > 1);
end;

procedure TH265Encoder.SetThreadCount(v: Integer);
begin
  if FFrames > 0 then
    raise Core_Exception.Create('TH265Encoder: thread settings must be assigned before the first EncodeIDR');
  if v < 1 then
    v := 1;
  if v > MAX_H265_ENCODER_THREADS then
    v := MAX_H265_ENCODER_THREADS;
  FThreadCfg := v;
  FThreadsResolved := False;
end;

procedure TH265Encoder.SetAutoThreads(v: Boolean);
begin
  if FFrames > 0 then
    raise Core_Exception.Create('TH265Encoder: thread settings must be assigned before the first EncodeIDR');
  FThreadAuto := v;
  FThreadsResolved := False;
end;

procedure TH265Encoder.SetMultithreadEnabled(v: Boolean);
begin
  if v then
  begin
    if FThreadCfg < 2 then
      SetThreadCount(2);
  end
  else
  begin
    SetAutoThreads(False);
    SetThreadCount(1);
  end;
end;

{ Resolves the thread configuration exactly like the H.264 encoder:
    ThreadCount = 1, AutoThreads off      -> single slice (original encoder)
    ThreadCount = N (>1), AutoThreads off -> N slices (fixed)
    AutoThreads on, ThreadCount < 2       -> physical cores, capped by CTB rows
    AutoThreads on, ThreadCount = N (>=2) -> N is an upper cap
  The cap is additionally limited in auto mode so that each slice keeps about
  four CTB rows (never below two slices) when more than two slices are asked
  for. The number of slices never exceeds the CTB row count. }
procedure TH265Encoder.ResolveThreads;
var
  cap: Integer;
begin
  ReleaseSliceState;
  FThreads := FThreadCfg;
  if FThreads < 1 then
    FThreads := 1;
  if FThreads > MAX_H265_ENCODER_THREADS then
    FThreads := MAX_H265_ENCODER_THREADS;
  if FThreadAuto and (FThreads < 2) then
  begin
    FThreads := GetPhysicalCoreCount;
    if FThreads < 1 then
      FThreads := GetCPUCount;
  end;
  if FThreads > FCtbRows then
    FThreads := FCtbRows;
  if FThreads < 1 then
    FThreads := 1;
  if FThreadAuto and (FThreads > 2) then
  begin
    cap := FCtbRows div 4;
    if cap < 2 then
      cap := 2;
    if FThreads > cap then
      FThreads := cap;
  end;
  if FThreads < 2 then
  begin
    FThreadAuto := False;
    FThreads := 1;
    FSliceMode := False;
    FCurSlices := 1;
    FLastSlices := 1;
    FThreadsResolved := True;
    Exit;
  end;
  FSliceMode := True;
  { Make sure the shared scan-order caches exist before any worker thread
    touches them (GetScanInfo fills them lazily). }
  GetScanInfo(3);
  GetScanInfo(4);
  if FThreadAuto then
  begin
    { Auto mode: two slices to begin with, only slice 0 is prepared; the
      remaining slice contexts (and their workers) are created on demand when
      UpdateAutoTuning grows FCurSlices. }
    FCurSlices := 2;
    if FCurSlices > FThreads then
      FCurSlices := FThreads;
    SetLength(FSliceCtx, 1);
    SetLength(FSliceErrors, 1);
    SetLength(FWorkers, 0);
    InitSliceCtx(0);
  end
  else
  begin
    FCurSlices := FThreads;
    SetupSliceContexts;
  end;
  FLastSlices := FCurSlices;
  FThreadsResolved := True;
end;

{ Creates the codec state for slice idx. Slice 0 runs on the calling thread;
  every other slice gets a persistent worker thread that starts suspended in
  Execute and waits on its StartEvent. }
procedure TH265Encoder.InitSliceCtx(idx: Integer);
var
  ctx: ^TH265SliceCtx;
  w: TH265SliceWorker;
begin
  ctx := @FSliceCtx[idx];
  ctx^.W := TBitWriter.Create;
  ctx^.Enc := TCabacEncoder.Create;
  ctx^.TopRow := 0;
  ctx^.BottomRow := 0;
  ctx^.OutNal := nil;
  FSliceErrors[idx] := '';
  if idx > 0 then
  begin
    w := TH265SliceWorker.Create(idx, Self);
    FWorkers[idx - 1] := w;
    w.Start;
    Inc(FWorkersCreated);
  end;
end;

{ Fixed mode: allocate every slice up front. CTB rows are spread evenly; the
  first (FCtbRows mod FThreads) slices take one extra row. }
procedure TH265Encoder.SetupSliceContexts;
var
  i, base, extra, rows, row: Integer;
begin
  SetLength(FSliceCtx, FThreads);
  SetLength(FSliceErrors, FThreads);
  SetLength(FWorkers, FThreads - 1);
  FWorkersCreated := 0;
  base := FCtbRows div FThreads;
  extra := FCtbRows mod FThreads;
  row := 0;
  for i := 0 to FThreads - 1 do
  begin
    rows := base;
    if i < extra then
      Inc(rows);
    InitSliceCtx(i);
    FSliceCtx[i].TopRow := row;
    FSliceCtx[i].BottomRow := row + rows - 1;
    Inc(row, rows);
  end;
end;

{ Auto mode lazy creation: grows the slice arrays up to idx and creates the
  missing context + worker (same as TH264Encoder.EnsureSliceCtx). }
procedure TH265Encoder.EnsureSliceCtx(idx: Integer);
var
  oldLen, k: Integer;
begin
  if idx < Length(FSliceCtx) then
    Exit;
  oldLen := Length(FSliceCtx);
  SetLength(FSliceCtx, idx + 1);
  SetLength(FSliceErrors, idx + 1);
  SetLength(FWorkers, idx);
  for k := oldLen to idx do
    InitSliceCtx(k);
end;

procedure TH265Encoder.UpdateAutoTuning(mainT, joinT: Double; createdNow: Boolean);
begin
  { Never tune on the frame that just created workers (thread startup cost). }
  if createdNow then
    Exit;
  { Grow only when the workers finished within 1.25x of the main slice; grow
    gradually (double) and never shrink. }
  if (FCurSlices < FThreads) and (joinT <= mainT * 1.25) then
  begin
    FCurSlices := FCurSlices * 2;
    if FCurSlices > FThreads then
      FCurSlices := FThreads;
  end;
end;

function TH265Encoder.MakeNal(nalType: Integer; const payload: TBytes): TBytes;
var
  esc: TBytes;
  n, i: Integer;
  header: Word;
begin
  { NAL header: forbidden_zero_bit = 0, nal_unit_type, nuh_layer_id = 0,
    nuh_temporal_id_plus1 = 1. }
  header := (Word(nalType and $3F) shl 9) or 1;
  SetLength(esc, Length(payload) + Length(payload) div 2 + 8);
  n := EscapeRBSP(@payload[0], Length(payload), @esc[0]);
  SetLength(esc, n);
  SetLength(Result, 2 + n);
  Result[0] := Byte(header shr 8);
  Result[1] := Byte(header and $FF);
  for i := 0 to n - 1 do
    Result[2 + i] := esc[i];
end;

function TH265Encoder.MakeAnnexBNal(nalType: Integer; const payload: TBytes): TBytes;
var
  raw: TBytes;
begin
  raw := MakeNal(nalType, payload);
  SetLength(Result, Length(raw) + 4);
  Result[0] := 0; Result[1] := 0; Result[2] := 0; Result[3] := 1;
  if Length(raw) > 0 then
    CopyPtr(@raw[0], @Result[4], Length(raw));
end;

{ VPS + SPS + PPS of the current parameter-set snapshot, each as an Annex-B
  NAL unit. }
function TH265Encoder.BuildParamSets: TBytes;
var
  w: TBitWriter;

  procedure Append(const dat: TBytes);
  var
    base: Integer;
  begin
    base := Length(Result);
    SetLength(Result, base + Length(dat));
    if Length(dat) > 0 then
      CopyPtr(@dat[0], @Result[base], Length(dat));
  end;

begin
  Result := nil;
  w := TBitWriter.Create;
  try
    WriteVPS(w, FSps);
    w.RbspTrailingBits;
    Append(MakeAnnexBNal(NAL_VPS, w.ToBytes));
    w.Reset;
    WriteSPS(w, FSps);
    w.RbspTrailingBits;
    Append(MakeAnnexBNal(NAL_SPS, w.ToBytes));
    w.Reset;
    WritePPS(w, FPps);
    w.RbspTrailingBits;
    Append(MakeAnnexBNal(NAL_PPS, w.ToBytes));
  finally
    w.Free;
  end;
end;

function TH265Encoder.EncodeIDR(const src: TPlanarImage): TBytes;
begin
  if not FThreadsResolved then
    ResolveThreads;
  PrepareParameterSets;
  if FSliceMode then
    Result := EncodePictureParallel(src)
  else
    Result := EncodePicture(src, FKeyNalType, 0, True);
  Inc(FFrames);
end;

{ Validates the HEVC parameter-set knobs and refreshes the SPS/PPS that are
  written in front of every IDR/CRA access unit. }
procedure TH265Encoder.PrepareParameterSets;
var
  sliceDelta: Integer;
begin
  if (FFrameRate < 1) or (FFrameRate > 240) then
    raise Core_Exception.CreateFmt('FrameRate %d out of range 1..240', [FFrameRate]);
  if (FCbQpOffset < -12) or (FCbQpOffset > 12) then
    raise Core_Exception.CreateFmt('CbQpOffset %d out of range -12..12', [FCbQpOffset]);
  if (FCrQpOffset < -12) or (FCrQpOffset > 12) then
    raise Core_Exception.CreateFmt('CrQpOffset %d out of range -12..12', [FCrQpOffset]);
  if (FPpsInitQpMinus26 < -26) or (FPpsInitQpMinus26 > 25) then
    raise Core_Exception.CreateFmt('PPS InitQpMinus26 %d out of range -26..25', [FPpsInitQpMinus26]);
  if (FBetaOffsetDiv2 < -6) or (FBetaOffsetDiv2 > 6) then
    raise Core_Exception.CreateFmt('Deblocking beta_offset_div2 %d out of range -6..6', [FBetaOffsetDiv2]);
  if (FTcOffsetDiv2 < -6) or (FTcOffsetDiv2 > 6) then
    raise Core_Exception.CreateFmt('Deblocking tc_offset_div2 %d out of range -6..6', [FTcOffsetDiv2]);
  if (FKeyNalType <> NAL_IDR_W_RADL) and (FKeyNalType <> NAL_IDR_N_LP) and
     (FKeyNalType <> NAL_CRA_NUT) then
    raise Core_Exception.CreateFmt('KeyNalType %d is not an IRAP picture this encoder can emit', [FKeyNalType]);
  sliceDelta := FQp - 26 - FPpsInitQpMinus26;
  if (sliceDelta < -26) or (sliceDelta > 25) then
    raise Core_Exception.CreateFmt('QP %d with PPS InitQpMinus26 %d gives slice_qp_delta %d outside -26..25',
      [FQp, FPpsInitQpMinus26, sliceDelta]);
  FSps.VuiTimingPresent := True;
  FSps.NumUnitsInTick := 1;
  FSps.TimeScale := FFrameRate;
  DefaultPPS(FPps);
  FPps.InitQpMinus26 := FPpsInitQpMinus26;
  FPps.CbQpOffset := FCbQpOffset;
  FPps.CrQpOffset := FCrQpOffset;
  { DEBLOCKING: HEVC carries the in-loop filter switch in the PPS
    (pps_deblocking_filter_disabled_flag). Loop filter across slices stays off
    for the single-slice picture (header byte-identical to the original
    encoder); EncodePictureParallel turns it on for multi-slice pictures,
    where the whole-frame deblock pass is applied after the join. }
  FPps.DeblockingFilterDisabled := not FLoopFilterEnabled;
  FPps.LoopFilterAcrossSlicesEnabled := False;
  if FLoopFilterEnabled then
  begin
    FPps.BetaOffsetDiv2 := FBetaOffsetDiv2;
    FPps.TcOffsetDiv2 := FTcOffsetDiv2;
  end;
end;

function TH265Encoder.EncodePicture(const src: TPlanarImage; nalType, pocLsb: Integer;
  withParamSets: Boolean): TBytes;
var
  w : TBitWriter;
  enc : TCabacEncoder;
  ctx : TH265Contexts;
  sh : TSliceHeader;
  x, y, ctu, totalCtu : Integer;
  all : TBytes;

  procedure Append(const dat: TBytes);
  var
    base: Integer;
  begin
    base := Length(all);
    SetLength(all, base + Length(dat));
    if Length(dat) > 0 then
      CopyPtr(@dat[0], @all[base], Length(dat));
  end;

begin
  all := nil;

  if withParamSets then
    Append(BuildParamSets);

  { --- slice segment header --- }
  FillChar(sh, SizeOf(sh), 0);
  sh.FirstSliceInPic := True;
  sh.DependentSliceSegment := False;
  sh.NoOutputOfPriorPics := False;
  sh.PpsId := 0;
  sh.SliceAddress := 0;
  sh.SliceType := SLICE_I;
  sh.PicOrderCntLsb := pocLsb;
  sh.ShortTermRefPicSetSpsFlag := True;
  sh.ShortTermRefPicSetIdx := 0;
  sh.FiveMinusMaxNumMergeCand := 4;
  sh.SliceQp := FQp;
  sh.SliceDeblockingDisabled := not FLoopFilterEnabled;
  sh.BetaOffsetDiv2 := FBetaOffsetDiv2;
  sh.TcOffsetDiv2 := FTcOffsetDiv2;
  sh.SliceLoopFilterAcrossSlices := False;
  sh.SaoLuma := False;
  sh.SaoChroma := False;

  w := TBitWriter.Create;
  enc := TCabacEncoder.Create;
  try
    WriteSliceHeader(w, FSps, FPps, sh, nalType);
    ByteAlignHeader(w);

    CabacInitContexts(ctx, SLICE_I, FQp);

    { A fresh reconstruction frame for this picture. }
    FRecon.Clear(128);

    enc.Start(w);

    totalCtu := FCtbCols * FCtbRows;
    ctu := 0;
    for y := 0 to FCtbRows - 1 do
      for x := 0 to FCtbCols - 1 do
      begin
        { split_coding_unit_flag is present when the block fits inside the
          picture and is larger than the minimum coding block. The context
          increment counts neighbours coded deeper than this depth; every CU
          here is at depth 0, so the increment stays 0. }
      {$IFDEF H265_SPLIT1}
  enc.EncodeBin(ctx[SPLIT_CU_OFS], 1);   { diagnostic: force a quadtree split }
{$ELSE}
  enc.EncodeBin(ctx[SPLIT_CU_OFS], 0);
{$ENDIF}
        CodeCtuIntra(enc, ctx, src, FRecon, x * 16, y * 16, 0);
        Inc(ctu);
        { end_of_slice_segment_flag is coded for every CTB. A zero keeps the
          slice going; the final CTB must code a one explicitly. Relying on
          the CABAC flush alone does not produce a decodable terminating bit
          (verified with an FFmpeg-identical reference decoder). }
        if ctu < totalCtu then
          enc.EncodeBinTrm(0)
        else
          enc.EncodeBinTrm(1);
      end;

    enc.Finish;
    w.ByteAlign;
    Append(MakeAnnexBNal(nalType, w.ToBytes));
  finally
    enc.Free;
    w.Free;
  end;

  { Keep Recon byte-identical to what a compliant decoder outputs: when the
    slice enables deblocking, apply the same HEVC filter to the encoder copy. }
  if FLoopFilterEnabled then
    DeblockPicture(FRecon, FSps.Log2CtbSize, FQp, FCbQpOffset, FCrQpOffset,
      FBetaOffsetDiv2, FTcOffsetDiv2);

  Result := all;
end;

{ Encodes one slice segment: CTB rows ctx.TopRow..ctx.BottomRow. Slice 0 is
  invoked directly by EncodePictureParallel on the calling thread, slices
  1..n-1 are invoked by their TH265SliceWorker. Everything a slice touches is
  private to its context (bit writer, CABAC encoder, contexts, output) except
  the source and reconstruction frames, which are partitioned by CTB row. }
procedure TH265Encoder.EncodeSliceRange(idx: Integer);
var
  ctx: ^TH265SliceCtx;
  x, y, lastY: Integer;
  sh: TSliceHeader;
begin
  try
    ctx := @FSliceCtx[idx];
    ctx^.OutNal := nil;
    ctx^.W.Reset;

    FillChar(sh, SizeOf(sh), 0);
    sh.FirstSliceInPic := idx = 0;
    sh.DependentSliceSegment := False;
    sh.NoOutputOfPriorPics := False;
    sh.PpsId := 0;
    sh.SliceAddress := ctx^.TopRow * FCtbCols;
    sh.SliceType := SLICE_I;
    sh.PicOrderCntLsb := 0;
    sh.ShortTermRefPicSetSpsFlag := True;
    sh.ShortTermRefPicSetIdx := 0;
    sh.FiveMinusMaxNumMergeCand := 4;
    sh.SliceQp := FQp;
    sh.SliceDeblockingDisabled := not FLoopFilterEnabled;
    sh.BetaOffsetDiv2 := FBetaOffsetDiv2;
    sh.TcOffsetDiv2 := FTcOffsetDiv2;
    { A multi-slice picture signals loop_filter_across_slices_enabled_flag in
      its slice headers; the encoder filters the whole frame after the join,
      which is exactly what that flag means. }
    sh.SliceLoopFilterAcrossSlices := FLoopFilterEnabled and (FLastSlices > 1);
    sh.SaoLuma := False;
    sh.SaoChroma := False;

    WriteSliceHeader(ctx^.W, FSps, FPps, sh, FKeyNalType);
    ByteAlignHeader(ctx^.W);
    CabacInitContexts(ctx^.Ctx, SLICE_I, FQp);
    ctx^.Enc.Start(ctx^.W);

    lastY := ctx^.BottomRow;
    for y := ctx^.TopRow to lastY do
      for x := 0 to FCtbCols - 1 do
      begin
      {$IFDEF H265_SPLIT1}
  ctx^.Enc.EncodeBin(ctx^.Ctx[SPLIT_CU_OFS], 1);
{$ELSE}
  ctx^.Enc.EncodeBin(ctx^.Ctx[SPLIT_CU_OFS], 0);
{$ENDIF}
        CodeCtuIntra(ctx^.Enc, ctx^.Ctx, FSliceSrc, FRecon, x * 16, y * 16,
          ctx^.TopRow * 16);
        if (y = lastY) and (x = FCtbCols - 1) then
          ctx^.Enc.EncodeBinTrm(1)
        else
          ctx^.Enc.EncodeBinTrm(0);
      end;
    ctx^.Enc.Finish;
    ctx^.W.ByteAlign;
    ctx^.OutNal := MakeAnnexBNal(FKeyNalType, ctx^.W.ToBytes);
  except
    on e: Core_Exception do
      FSliceErrors[idx] := e.Message;
  end;
end;

{ Parallel picture: n slices in CTB row order, main thread encodes slice 0
  while workers 1..n-1 encode theirs, then the whole-frame deblock pass. }
function TH265Encoder.EncodePictureParallel(const src: TPlanarImage): TBytes;
var
  i, n, base, extra, rows, row: Integer;
  ctx: ^TH265SliceCtx;
  createdNow: Boolean;
  tk0, tk1, tk2: Int64;
  mainT, joinT: Double;
  err: string;
  all: TBytes;

  procedure Append(const dat: TBytes);
  var
    baseOff: Integer;
  begin
    baseOff := Length(all);
    SetLength(all, baseOff + Length(dat));
    if Length(dat) > 0 then
      CopyPtr(@dat[0], @all[baseOff], Length(dat));
  end;

begin
  n := FCurSlices;
  if n > FThreads then
    n := FThreads;
  if n < 1 then
    n := 1;
  FLastSlices := n;
  createdNow := False;

  { Slice i covers CTB rows TopRow..BottomRow; rows are spread evenly and the
    first (FCtbRows mod n) slices take one extra row. }
  base := FCtbRows div n;
  extra := FCtbRows mod n;
  row := 0;
  for i := 0 to n - 1 do
  begin
    rows := base;
    if i < extra then
      Inc(rows);
    if (i > 0) and (i >= Length(FSliceCtx)) then
    begin
      EnsureSliceCtx(i);
      createdNow := True;
    end;
    ctx := @FSliceCtx[i];
    ctx^.TopRow := row;
    ctx^.BottomRow := row + rows - 1;
    Inc(row, rows);
  end;

  { Multi-slice pictures let the loop filter cross slice boundaries: the
    deblock pass below filters the whole frame after the join. }
  FPps.LoopFilterAcrossSlicesEnabled := FLoopFilterEnabled and (n > 1);
  all := BuildParamSets;

  FRecon.Clear(128);
  for i := 0 to n - 1 do
  begin
    FSliceCtx[i].OutNal := nil;
    FSliceErrors[i] := '';
  end;
  FSliceSrc := src;

  tk0 := NowTicks;
  for i := 1 to n - 1 do
    FWorkers[i - 1].StartEvent.SetEvent;
  EncodeSliceRange(0);
  tk1 := NowTicks;
  for i := 1 to n - 1 do
  begin
    FWorkers[i - 1].DoneEvent.WaitFor(Infinite);
    FWorkers[i - 1].DoneEvent.ResetEvent;
  end;
  tk2 := NowTicks;
  mainT := (tk1 - tk0) / QPCFreq;
  joinT := (tk2 - tk1) / QPCFreq;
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
    raise Core_Exception.Create('H265 slice encode failed: ' + err);

  { Parameter sets first, then the slice segments in bitstream order. }
  for i := 0 to n - 1 do
    Append(FSliceCtx[i].OutNal);

  if FLoopFilterEnabled then
  begin
    if (n > 1) and (SysUtils.GetEnvironmentVariable('H265_NO_DEBLOCK_MT') = '') then
      DeblockPictureMT(FRecon, FSps.Log2CtbSize, FQp, FCbQpOffset, FCrQpOffset,
        FBetaOffsetDiv2, FTcOffsetDiv2, n)
    else
      DeblockPicture(FRecon, FSps.Log2CtbSize, FQp, FCbQpOffset, FCrQpOffset,
        FBetaOffsetDiv2, FTcOffsetDiv2);
  end;
  FDbgSlicePost := FDbgSlicePost + (NowTicks - tk2) / QPCFreq;

  if FThreadAuto then
    UpdateAutoTuning(mainT, joinT, createdNow);

  Result := all;
end;

procedure TH265Encoder.CodeCtuIntra(enc: TCabacEncoder; var ctx: TH265Contexts;
  const src, recon: TPlanarImage; x0, y0, sliceTopY: Integer);
var
  res  : array[0..15, 0..15] of Int16;   { luma residual, later quantised levels }
  levL : array[0..15, 0..15] of Int16;   { luma levels, later the residual }
  tmp8 : array[0..7, 0..7] of Int16;     { Cb/Cr scratch, always packed 8x8 }
  levCb, levCr : array[0..7, 0..7] of Int16;
  x, y, nz : Integer;
  qpL, qpCb, qpCr : Integer;
  cbfCb, cbfCr : Boolean;
  cy0, cx0 : Integer;                    { chroma top-left position }
  srcY, dstY : TPlane;                   { luma source and reconstruction plane }

  { Selects the source plane for the given colour component. }
  function SrcPlane(cIdx: Integer): TPlane;
  begin
    case cIdx of
      1: Result := src.U;
      2: Result := src.V;
    else
      Result := src.Y;
    end;
  end;

  { Selects the reconstruction plane for the given colour component. }
  function ReconPlane(cIdx: Integer): TPlane;
  begin
    case cIdx of
      1: Result := recon.U;
      2: Result := recon.V;
    else
      Result := recon.Y;
    end;
  end;

  { Writes the chroma prediction straight into the reconstruction frame so that
    later blocks and the residual below both see the true prediction. }
  procedure ChromaPred(cIdx: Integer);
  begin
    IntraPredictToImageSlice(recon, x0, y0, 3, cIdx, INTRA_PLANAR, sliceTopY);
  end;

  { Forms the chroma residual against the stored prediction, transforms and
    quantises it. Returns True when at least one quantised level is non zero. }
  function ChromaQuant(cIdx: Integer; lev: PInt16; qpC: Integer): Boolean;
  var
    ix, iy, cnt: Integer;
    sp, rp: TPlane;   { planes are local so callers keep their own handles }
  begin
    sp := SrcPlane(cIdx);
    rp := ReconPlane(cIdx);
    for iy := 0 to 7 do
      for ix := 0 to 7 do
        tmp8[iy][ix] := Int16(Integer(sp.Data[(cy0 + iy) * sp.Stride + cx0 + ix])
          - Integer(rp.Data[(cy0 + iy) * rp.Stride + cx0 + ix]));
    TransformFDCT(@tmp8[0][0], lev, 3, 8);
    QuantizeBlock(lev, @tmp8[0][0], 3, qpC);
    cnt := 0;
    for iy := 0 to 7 do
      for ix := 0 to 7 do
      begin
        { QuantizeBlock leaves the levels in tmp8; the coefficient coder needs
          them in the dedicated level buffer. }
        lev[iy * 8 + ix] := tmp8[iy][ix];
        if tmp8[iy][ix] <> 0 then Inc(cnt);
      end;
    Result := cnt > 0;
  end;

  { Adds the dequantised chroma residual on top of the stored prediction. With
    a zero coded block flag the prediction already is the reconstruction. }
  procedure ChromaRecon(cIdx, haveCoeffs: Integer; lev: PInt16; qpC: Integer);
  var
    rp: TPlane;
  begin
    if haveCoeffs <> 0 then
    begin
      rp := ReconPlane(cIdx);
      DequantBlock(lev, @tmp8[0][0], 3, qpC);
      TransformIDCT(@tmp8[0][0], lev, 3);
      AddResidual(PPixel(rp.Data + cy0 * rp.Stride + cx0), rp.Stride, lev, 3);
    end;
  end;

begin
  qpL := FQp;
  { HEVC chroma QP derivation (8.6.1): PPS + slice chroma offsets are added
    to luma QP BEFORE the 4:2:0 chroma QP table lookup, with qPi clipped to
    0..57. Adding the offsets after mapping gives wrong chroma whenever the
    offset crosses the table knee (qPi >= 30). }
  qpCb := QpToChromaQp(Clip3(0, 57, FQp + FCbQpOffset));
  qpCr := QpToChromaQp(Clip3(0, 57, FQp + FCrQpOffset));
  cx0 := x0 shr 1;
  cy0 := y0 shr 1;
  { TEMP DIAGNOSTIC: let the binary trace be split per coding tree block. }
  if FBinLog then
    WriteLn('CTB ', x0, ' ', y0);

  { --- luma: the prediction is written into the reconstruction frame first and
    the residual is then formed against it, exactly like the decoder rebuilds
    the block (prediction plus residual, never residual alone). --- }
  IntraPredictToImageSlice(recon, x0, y0, 4, 0, INTRA_PLANAR, sliceTopY);
  dstY := ReconPlane(0);
  srcY := SrcPlane(0);
  for y := 0 to 15 do
    for x := 0 to 15 do
      res[y][x] := Int16(Integer(srcY.Data[(y0 + y) * srcY.Stride + x0 + x])
        - Integer(dstY.Data[(y0 + y) * dstY.Stride + x0 + x]));
  TransformFDCT(@res[0][0], @levL[0][0], 4, 16);
  QuantizeBlock(@levL[0][0], @res[0][0], 4, qpL);  { QuantizeBlock leaves the levels in res; move them into the level buffer used
    by both the coefficient coder and the reconstruction below. }
  nz := 0;
  FillChar(levL, SizeOf(levL), 0);
  for y := 0 to 15 do
    for x := 0 to 15 do
    begin
      levL[y][x] := res[y][x];
      if levL[y][x] <> 0 then Inc(nz);
    end;
  { cbf_luma is always coded for an intra coding unit and its value is one
    here, so the block must carry at least one non-zero level. A single DC
    level reconstructs to a one-step brightness change, which keeps the stream
    legal without visibly disturbing the picture. }
  if nz = 0 then
  begin
    if dstY.Data[y0 * dstY.Stride + x0] <= srcY.Data[y0 * srcY.Stride + x0] then
      levL[0][0] := 1
    else
      levL[0][0] := -1;
  end;
  { --- chroma: prediction and quantisation, syntax is emitted afterwards --- }
  ChromaPred(1);
  cbfCb := ChromaQuant(1, @levCb[0][0], qpCb);
  ChromaPred(2);
  cbfCr := ChromaQuant(2, @levCr[0][0], qpCr);

  { --- coding unit syntax: intra modes and chroma mode --- }
  { part_mode is coded only when the coding unit is inter or when it is as
    small as the minimum coding block. For an intra coding unit larger than
    that minimum the decoder infers 2Nx2N and reads NO part_mode bin; emitting
    one here shifts every following bin by one and the whole picture is lost. }
  enc.EncodeBin(ctx[PREV_INTRA_OFS], 1);
  { mpm_idx is a truncated unary code: the decoder reads one bypass bin and
    stops at the first zero, so index 0 is a single zero bit. }
  enc.EncodeBinEP(0);                        { mpm_idx = 0 -> PLANAR }
  enc.EncodeBin(ctx[CHROMA_MODE_OFS], 0);    { derived chroma mode }
  { rqt_root_cbf is only coded for non-intra coding units; for an intra CU it
    is inferred to be 1. Writing it here would shift cbf_cb by one bin. }

  { --- transform tree: cbf_cb, cbf_cr, cbf_luma --- }
{$IFDEF H265_NORES}
  { Diagnostic bisect only: no coded block flags at all, so a decoder has to
    reproduce the pure prediction. Keep this out of the delivered encoder. }
  cbfCb := False;
  cbfCr := False;
  enc.EncodeBin(ctx[CBF_CB_OFS], 0);
  enc.EncodeBin(ctx[CBF_CB_OFS], 0);
  enc.EncodeBin(ctx[CBF_LUMA_OFS + 1], 0);
{$ELSE}
  enc.EncodeBin(ctx[CBF_CB_OFS], Ord(cbfCb));
  enc.EncodeBin(ctx[CBF_CB_OFS], Ord(cbfCr));
  { FFmpeg decodes cbf_luma with elem_offset[CBF_LUMA] + !trafo_depth. The
    logical not selects the second context of the pair at transform depth zero
    and the first one for every deeper level; writing the base offset here makes
    the decoder read cbf_luma as zero. }
  enc.EncodeBin(ctx[CBF_LUMA_OFS + 1], 1);
{$ENDIF}

  { --- coefficients and reconstruction, in decoder order --- }
{$IFNDEF H265_NORES}
  EncodeCoeffs(enc, ctx, @levL[0][0], 4, 0);
{$ENDIF}
  DequantBlock(@levL[0][0], @res[0][0], 4, qpL);
  TransformIDCT(@res[0][0], @levL[0][0], 4);
  if FDump then
    WriteLn(Format('BLK(%d,%d) qp=%d pred=%d deq=%d resid=%d', [x0, y0, qpL,
      dstY.Data[y0 * dstY.Stride + x0], res[0][0], levL[0][0]]));
  AddResidual(PPixel(dstY.Data + y0 * dstY.Stride + x0), dstY.Stride,
    @levL[0][0], 4);
{$IFDEF H265_TRACE}
  WriteLn('CTB(', x0, ',', y0, ') src00=', srcY.Data[y0 * srcY.Stride + x0],
    ' recon00=', dstY.Data[y0 * dstY.Stride + x0], ' residual00=', levL[0][0]);
{$ENDIF}

  if cbfCb then
  begin
    EncodeCoeffs(enc, ctx, @levCb[0][0], 3, 1);
    ChromaRecon(1, 1, @levCb[0][0], qpCb);
  end
  else
    ChromaRecon(1, 0, @levCb[0][0], qpCb);

  if cbfCr then
  begin
    EncodeCoeffs(enc, ctx, @levCr[0][0], 3, 2);
    ChromaRecon(2, 1, @levCr[0][0], qpCr);
  end
  else
    ChromaRecon(2, 0, @levCr[0][0], qpCr);
end;

end.
