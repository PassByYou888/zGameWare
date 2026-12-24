{ Pure Pascal H.264 Baseline decoder front end.
  Splits NAL units, keeps SPS/PPS state, decodes single- or multi-slice
  pictures, applies the in-loop deblock filter and exports cropped planar
  pictures. The decoder owns its frame pool and output images; Picture(index)
  stays valid until the next decode or destruction. }
unit GW.h264.dec.Decoder;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Z.Core, GW.h264.Types, GW.h264.Common, GW.h264.Util, GW.h264.Frame, GW.h264.Macroblock,
  GW.h264.Intra_pred, GW.h264.Motion_comp, GW.h264.Loopfilter, GW.h264.Image_LIB, GW.h264.Pixel_LIB,
  GW.h264.dec.BitStream, GW.h264.dec.Params, GW.h264.dec.VLC, GW.h264.dec.Recon, GW.h264.dec.Macroblock;

type
  TH264DecStats = record
    nal_total: Int32;
    nal_sps: Int32;
    nal_pps: Int32;
    nal_sei: Int32;
    nal_slice: Int32;
    pictures: Int32;
    pictures_i: Int32;
    pictures_p: Int32;
    mb_i4: Int32;
    mb_i16: Int32;
    mb_pcm: Int32;
    mb_inter: Int32;
    mb_skip: Int32;
    deblocked_rows: Int32;
  end;

  TH264DecSliceJob = record
    Data: array of uint8;
    DataSize: Int32;
    HeaderBitPos: Int32;
    FirstMb: Int32;
    LimitMb: Int32;
    SliceId: Int32;
    Sh: TH264SliceHeader;
    PPS: TH264PPS;
    SPS: TH264SPS;
    NextMb: Int32;
    DecodedCount: Int32;
    Err: string;
    mb_i4: Int32;
    mb_i16: Int32;
    mb_pcm: Int32;
    mb_inter: Int32;
    mb_skip: Int32;
  end;

  { Per-thread decoder working area for slice-parallel decoding. }
  TH264DecodeCtx = class
  public
    Scratch: TMacroblock;
    IntraPred: TIntraPredictor;
    MC: TMotionCompensation;
    HpelTmpBase: psmallint;
    Err: string;
    mb_i4: Int32;
    mb_i16: Int32;
    mb_pcm: Int32;
    mb_inter: Int32;
    mb_skip: Int32;
    constructor Create;
    destructor Destroy; override;
    procedure ResetStats;
  end;
  TH264Decoder = class(TCore_Object_Intermediate)
  private
    FSPS: array [0 .. 31] of TH264SPS;
    FPPS: array [0 .. 255] of TH264PPS;
    FSplitter: TH264NALSplitter;
    FPool: array of TFrame;
    FPoolCount: Int32;
    FRefs: array of PFrame;
    FRefCount: Int32;
    FMaxRefs: Int32;
    FMbw, FMbh: Int32;
    FDecodeCtxs: array of TH264DecodeCtx;
    FWorkers: array of TObject;
    FWorkersCreated: Int32;
    FJobs: array of TH264DecSliceJob;
    FJobCount: Int32;
    FLastQueuedFirstMb: Int32;
    FThreadCount: Int32;
    FMultithreadEnabled: Boolean;
    FCurFrame: PFrame;
    FCurFrameNum: Int32;
    FCurIsIdr: Boolean;
    FCurIsRef: Boolean;
    FCurQp: Int32;
    FCurPpsId: Int32;
    FCurSps: TH264SPS;
    FPictureOpen: Boolean;
    FLastMb: Int32;
    FMbDecoded: array of Boolean;
    FMbSliceId: array of Int32;
    FCurSliceId: Int32;
    FDecodedMbCount: Int32;
    FSliceDisableDeblock: Int32;
    FAlphaOff: Int32;
    FBetaOff: Int32;
    FSliceLoopfilter: Boolean;
    FHaveSPS: Boolean;
    FHavePPS: Boolean;
    FActiveSPS: Int32;
    FActivePPS: Int32;
    FAllocated: Boolean;
    FErr: string;
    FStats: TH264DecStats;
    FOutWidth, FOutHeight: Int32;
    FFrameRate: Double;
    FLoopFilterEnable: Boolean;
    FDeblockMode: Int32;
    FTraceMb: Int32;
    FTraceAll: Boolean;
    FPictures: array of TPlanarImage;
    FPictureCount: Int32;
    FDbgDecode, FDbgDeblock, FDbgPaint, FDbgHpel, FDbgExport: Double;
    function AllocPicture(const dw, dh: Int32): TPlanarImage;
    procedure FreePictures;
    procedure FreeFrames;
    function GetError: string;
    function AcquireFrame: PFrame;
    procedure PictureDone(const is_ref: Boolean);
    function DecodeSPS(const nal: TH264NALUnit): Boolean;
    function DecodePPS(const nal: TH264NALUnit): Boolean;
    function DecodeSlice(const nal: TH264NALUnit): Boolean;
    function DecodeSliceDataEx(var br: TH264RBSPBitReader; const sh: TH264SliceHeader;
      const sps: TH264SPS; const pps: TH264PPS; start_mb, limit_mb: Int32;
      const slice_id: Int32; ctx: TH264DecodeCtx; out next_mb: Int32): Boolean;
    function DecodePendingSlices: Boolean;
    procedure DecodeJob(const jobIdx, ctxIdx: Int32);
    procedure DecodeJobRange(const threadIdx, startJob, endJob: Int32);
    procedure HpelRowRange(const threadIdx, yFrom, yTo: Int32);
    procedure RunParallelHpel;
    procedure RunParallelDeblock;
    procedure DeblockPlaneRows(const planeCode: Int32);
    procedure DeblockWorkerRun(const threadIdx: Int32);
    function FinishOpenPicture(const streamEnd: Boolean): Boolean;
    function FinalizePicture(const sps: TH264SPS): Boolean;
    function EnsureDecodeCtx(const idx: Int32): TH264DecodeCtx;
    procedure FreeDecodeCtxs;
    procedure EnsureWorkers(const totalThreads: Int32);
    procedure FreeWorkers;
    function GetMultithreadEnabled: Boolean;
    procedure SetMultithreadEnabled(const Value: Boolean);
    procedure SetThreadCount(const Value: Int32);
    procedure ExportPicture(const sps: TH264SPS);
    function SetupFrame(const sps: TH264SPS): Boolean;
    function PrepareReferences(const sh: TH264SliceHeader): Boolean;
    procedure TraceNeighbors(const mbx, mby: Int32; const mb: PMacroblock; const f: PFrame);
  public
    constructor Create;
    destructor Destroy; override;
    function DecodeBuffer(const data: uint8_p; const size: Int32): Boolean;
    function DecodeStream(stream: TCore_Stream): Boolean;
    function DecodeFile(const filename: string): Boolean;
    property Error: string read GetError;
    property Stats: TH264DecStats read FStats;
    property PictureCount: Int32 read FPictureCount;
    function Picture(const index: Int32): TPlanarImage;
    { Detach the exported picture at index from the decoder's list and hand its
      ownership to the caller. The slot becomes nil, so ReleasePictures() or the
      destructor will not free a picture the caller now owns. Streaming readers
      use this to consume one frame at a time without letting FPictures grow
      for the whole file. }
    function TakePicture(const index: Int32): TPlanarImage;
    { Free every picture still held by the decoder and reset the list. Call after
      TakePicture() to drop the nil slots and restore a zero PictureCount. }
    procedure ReleasePictures;
    property OutputWidth: Int32 read FOutWidth;
    property OutputHeight: Int32 read FOutHeight;
    property FrameRate: Double read FFrameRate;
    property LoopFilterEnable: Boolean read FLoopFilterEnable write FLoopFilterEnable;
    property DeblockMode: Int32 read FDeblockMode write FDeblockMode;
    property TraceMb: Int32 read FTraceMb write FTraceMb;
    property TraceAll: Boolean read FTraceAll write FTraceAll;
    { Decoder threading (slice-parallel decode + row-parallel half-pel).
      ThreadCount = 1 (default) is the original single-threaded path. }
    property ThreadCount: Int32 read FThreadCount write SetThreadCount;
    { Convenience Boolean switch: True enables multithreaded decoding
      (uses 2 threads when ThreadCount was <= 1), False forces 1 thread. }
    property MultithreadEnabled: Boolean read GetMultithreadEnabled write SetMultithreadEnabled;
    { Number of worker threads actually spawned so far (excludes the calling
      thread; 0 while running single-threaded). }
    property WorkersCreated: Int32 read FWorkersCreated;
    { QPC seconds accumulated over all decoded pictures (diagnostics). }
    property DbgDecode: Double read FDbgDecode;
    property DbgDeblock: Double read FDbgDeblock;
    property DbgPaint: Double read FDbgPaint;
    property DbgHpel: Double read FDbgHpel;
    property DbgExport: Double read FDbgExport;
  end;

implementation

uses
  {$IFDEF MSWINDOWS}Windows,{$ENDIF}
  {$IFDEF LINUX}Linux, UnixType,{$ENDIF}
  SyncObjs;

{ Wall-clock seconds from a monotonic high-resolution counter. Windows uses the
  performance counter; Linux uses clock_gettime(CLOCK_MONOTONIC). }
function DecNowQPC: Double;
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

type
  TH264DecodeWorker = class(TCore_Thread)
  private
    FStop: Boolean;
  public
    Index: Int32;
    Owner: TObject;
    Mode: Int32; // 0 = slice jobs, 1 = half-pel rows
    StartJob, EndJob: Int32;
    YFrom, YTo: Int32;
    StartEvent: TSimpleEvent;
    DoneEvent: TSimpleEvent;
    constructor Create(const AIndex: Int32; const AOwner: TObject);
    destructor Destroy; override;
    procedure Execute; override;
    procedure StopAndWait;
  end;

constructor TH264DecodeWorker.Create(const AIndex: Int32; const AOwner: TObject);
begin
  inherited Create(True);
  Index := AIndex;
  Owner := AOwner;
  Mode := 0;
  FStop := False;
  StartEvent := TSimpleEvent.Create;
  DoneEvent := TSimpleEvent.Create;
end;

destructor TH264DecodeWorker.Destroy;
begin
  StartEvent.Free;
  DoneEvent.Free;
  inherited Destroy;
end;

procedure TH264DecodeWorker.Execute;
begin
  while True do
    begin
      StartEvent.WaitFor(Infinite);
      StartEvent.ResetEvent;
      if FStop then
          Break;
      if Mode = 1 then
          TH264Decoder(Owner).HpelRowRange(Index, YFrom, YTo)
      else if Mode = 2 then
          TH264Decoder(Owner).DeblockWorkerRun(Index)
      else
          TH264Decoder(Owner).DecodeJobRange(Index, StartJob, EndJob);
      DoneEvent.SetEvent;
    end;
end;

procedure TH264DecodeWorker.StopAndWait;
begin
  FStop := True;
  StartEvent.SetEvent;
  WaitFor;
end;

constructor TH264DecodeCtx.Create;
begin
  inherited Create;
  FillChar(Scratch, SizeOf(Scratch), 0);
  mb_alloc(Scratch);
  Scratch.chroma_qp_offset := 0;
  IntraPred := TIntraPredictor.Create;
  IntraPred.pixels := Scratch.pixels;
  IntraPred.prediction := Scratch.pred;
  IntraPred.pixels_c[0] := Scratch.pixels_c[0];
  IntraPred.pixels_c[1] := Scratch.pixels_c[1];
  IntraPred.prediction_c[0] := Scratch.pred_c[0];
  IntraPred.prediction_c[1] := Scratch.pred_c[1];
  IntraPred.pixel_cache := @Scratch.intra_pixel_cache;
  MC := TMotionCompensation.Create;
  HpelTmpBase := nil;
  ResetStats;
end;

destructor TH264DecodeCtx.Destroy;
begin
  if MC <> nil then
      MC.Free;
  if IntraPred <> nil then
      IntraPred.Free;
  if HpelTmpBase <> nil then
      FreeMemory(HpelTmpBase);
  if Scratch.pixels <> nil then
      mb_free(Scratch);
  inherited Destroy;
end;

procedure TH264DecodeCtx.ResetStats;
begin
  mb_i4 := 0;
  mb_i16 := 0;
  mb_pcm := 0;
  mb_inter := 0;
  mb_skip := 0;
end;
constructor TH264Decoder.Create;
begin
  inherited Create;
  FSplitter := TH264NALSplitter.Create;
  FillChar(FStats, SizeOf(FStats), 0);
  FillChar(FSPS, SizeOf(FSPS), 0);
  FillChar(FPPS, SizeOf(FPPS), 0);
  FPoolCount := 0;
  FRefCount := 0;
  FMaxRefs := 1;
  FHaveSPS := False;
  FHavePPS := False;
  FAllocated := False;
  FCurFrame := nil;
  FCurFrameNum := 0;
  FCurIsIdr := False;
  FCurIsRef := False;
  FCurQp := 0;
  FCurPpsId := 0;
  FPictureOpen := False;
  FLastMb := 0;
  FMbDecoded := nil;
  FDecodedMbCount := 0;
  FSliceDisableDeblock := 0;
  FAlphaOff := 0;
  FBetaOff := 0;
  FSliceLoopfilter := True;
  FErr := '';
  FPictureCount := 0;
  FPictures := nil;
  FDecodeCtxs := nil;
  FWorkers := nil;
  FWorkersCreated := 0;
  FJobs := nil;
  FJobCount := 0;
  FLastQueuedFirstMb := -1;
  FThreadCount := 1;
  FMultithreadEnabled := False;
  FOutWidth := 0;
  FOutHeight := 0;
  FFrameRate := 0;
  FLoopFilterEnable := True;
  FDeblockMode := 3;
  FTraceMb := -1;
  FTraceAll := False;
end;

destructor TH264Decoder.Destroy;
begin
  FreePictures;
  FreeWorkers;
  FreeDecodeCtxs;
  FreeFrames;
  FSplitter.Free;
  inherited Destroy;
end;

procedure TH264Decoder.FreeDecodeCtxs;
var
  i: Int32;
begin
  for i := 0 to Length(FDecodeCtxs) - 1 do
    if FDecodeCtxs[i] <> nil then
        FDecodeCtxs[i].Free;
  FDecodeCtxs := nil;
end;

procedure TH264Decoder.FreeWorkers;
var
  i: Int32;
  w: TH264DecodeWorker;
begin
  for i := 0 to Length(FWorkers) - 1 do
    begin
      w := TH264DecodeWorker(FWorkers[i]);
      if w <> nil then
        begin
          w.StopAndWait;
          w.Free;
        end;
    end;
  FWorkers := nil;
end;

function TH264Decoder.EnsureDecodeCtx(const idx: Int32): TH264DecodeCtx;
var
  ctx: TH264DecodeCtx;
  w, bytes: Int32;
begin
  while Length(FDecodeCtxs) <= idx do
    begin
      ctx := TH264DecodeCtx.Create;
      SetLength(FDecodeCtxs, Length(FDecodeCtxs) + 1);
      FDecodeCtxs[Length(FDecodeCtxs) - 1] := ctx;
    end;
  Result := FDecodeCtxs[idx];
  if (Result.HpelTmpBase = nil) and (FMbw > 0) then
    begin
      w := FMbw * 16;
      bytes := (w + FRAME_PADDING_W * 2) * SizeOf(smallint);
      Result.HpelTmpBase := psmallint(GetMemory(bytes));
    end;
  if FCurFrame <> nil then
    begin
      Result.IntraPred.frame_stride := FCurFrame^.stride;
      Result.IntraPred.stride_c := FCurFrame^.stride_c;
      Result.IntraPred.mb_width := FCurFrame^.mbw;
    end;
end;

procedure TH264Decoder.EnsureWorkers(const totalThreads: Int32);
var
  want, i: Int32;
  w: TH264DecodeWorker;
begin
  want := totalThreads - 1;
  if want < 0 then
      want := 0;
  while Length(FWorkers) < want do
    begin
      i := Length(FWorkers);
      SetLength(FWorkers, i + 1);
      w := TH264DecodeWorker.Create(i + 1, Self);
      FWorkers[i] := w;
      w.Start;
      inc(FWorkersCreated);
    end;
end;

function TH264Decoder.GetMultithreadEnabled: Boolean;
begin
  Result := FThreadCount > 1;
end;

procedure TH264Decoder.SetMultithreadEnabled(const Value: Boolean);
begin
  if Value then
    begin
      FMultithreadEnabled := True;
      if FThreadCount < 2 then
          FThreadCount := 2;
    end
  else
    begin
      FMultithreadEnabled := False;
      FThreadCount := 1;
    end;
end;

procedure TH264Decoder.SetThreadCount(const Value: Int32);
begin
  if Value < 1 then
      FThreadCount := 1
  else if Value > 64 then
      FThreadCount := 64
  else
      FThreadCount := Value;
  FMultithreadEnabled := FThreadCount > 1;
end;


function TH264Decoder.GetError: string;
begin
  Result := FErr;
end;

procedure TH264Decoder.FreePictures;
var
  i: Int32;
begin
  for i := 0 to FPictureCount - 1 do
    if FPictures[i] <> nil then
        FPictures[i].Free;
  FPictures := nil;
  FPictureCount := 0;
end;

procedure TH264Decoder.FreeFrames;
var
  i: Int32;
begin
  for i := 0 to FPoolCount - 1 do
      frame_free(FPool[i]);
  FPool := nil;
  FPoolCount := 0;
  FRefs := nil;
  FRefCount := 0;
end;

function TH264Decoder.AllocPicture(const dw, dh: Int32): TPlanarImage;
begin
  Result := TPlanarImage.Create(dw, dh);
end;

function TH264Decoder.AcquireFrame: PFrame;
var
  i, j: Int32;
  used: Boolean;
begin
  for i := 0 to FPoolCount - 1 do
    begin
      used := False;
      for j := 0 to FRefCount - 1 do
        if FRefs[j] = @FPool[i] then
          begin
            used := True;
            Break;
          end;
      if not used then
        begin
          Result := @FPool[i];
          Exit;
        end;
    end;
  SetLength(FPool, FPoolCount + 1);
  frame_new(FPool[FPoolCount], FMbw, FMbh);
  Result := @FPool[FPoolCount];
  inc(FPoolCount);
end;

function TH264Decoder.SetupFrame(const sps: TH264SPS): Boolean;
var
  i: Int32;
begin
  Result := False;
  if not FAllocated then
    begin
      FMbw := sps.mb_width;
      FMbh := sps.mb_height;
      FMaxRefs := sps.max_num_ref_frames;
      if FMaxRefs < 1 then
          FMaxRefs := 1;
      if FMaxRefs > 16 then
          FMaxRefs := 16;

      SetLength(FPool, 0);
      FPoolCount := 0;
      FRefs := nil;
      FRefCount := 0;

      EnsureDecodeCtx(0);

      for i := 0 to FMaxRefs + 1 do
        begin
          SetLength(FPool, FPoolCount + 1);
          frame_new(FPool[FPoolCount], FMbw, FMbh);
          inc(FPoolCount);
        end;

      FAllocated := True;
    end
  else if (FMbw <> sps.mb_width) or (FMbh <> sps.mb_height) then
    begin
      FErr := 'decoder: resolution change is not supported';
      Exit;
    end;
  Result := True;
end;

function TH264Decoder.PrepareReferences(const sh: TH264SliceHeader): Boolean;
var
  i, j, want, active: Int32;
  found: PFrame;
begin
  Result := False;
  if sh.is_i_slice then
      Exit(True);
  active := sh.num_ref_idx_l0_active_minus1 + 1;
  if active < 1 then
    begin
      FErr := 'slice: no active reference frame';
      Exit;
    end;
  if active > FMaxRefs then
    begin
      FErr := 'slice: more active references than num_ref_frames';
      Exit;
    end;
  for i := 0 to active - 1 do
    begin
      want := sh.frame_num - 1 - i;
      while want < 0 do
          inc(want, FCurSps.max_frame_num);
      found := nil;
      for j := 0 to FRefCount - 1 do
        if FRefs[j]^.Num = want then
          begin
            found := FRefs[j];
            Break;
          end;
      if found = nil then
        begin
          FErr := Format('decoder: reference frame_num %d not found', [want]);
          Exit;
        end;
    end;
  Result := True;
end;

procedure TH264Decoder.ExportPicture(const sps: TH264SPS);
var
  img: TPlanarImage;
  dw, dh, y, cx, cy, off_l, off_c: Int32;
  src: uint8_p;
begin
  dw := sps.display_width;
  dh := sps.display_height;
  cx := sps.crop_left * 2;
  cy := sps.crop_top * 2;
  img := TPlanarImage.Create(dw, dh);
  off_l := cy * FCurFrame^.stride + cx;
  off_c := (cy div 2) * FCurFrame^.stride_c + (cx div 2);
  for y := 0 to dh - 1 do
    begin
      src := FCurFrame^.plane_dec[0] + off_l + y * FCurFrame^.stride;
      CopyPtr(src, img.plane[0] + y * dw, dw);
    end;
  for y := 0 to (dh div 2) - 1 do
    begin
      src := FCurFrame^.plane_dec[1] + off_c + y * FCurFrame^.stride_c;
      CopyPtr(src, img.plane[1] + y * img.stride_c, dw div 2);
      src := FCurFrame^.plane_dec[2] + off_c + y * FCurFrame^.stride_c;
      CopyPtr(src, img.plane[2] + y * img.stride_c, dw div 2);
    end;
  SetLength(FPictures, FPictureCount + 1);
  FPictures[FPictureCount] := img;
  inc(FPictureCount);
  img.frame_num := FCurFrameNum;
end;

procedure TH264Decoder.PictureDone(const is_ref: Boolean);
var
  i: Int32;
begin
  FCurFrame^.Num := FCurFrameNum;
  if FCurIsIdr then
    begin
      FRefCount := 0;
      FRefs := nil;
    end;
  if is_ref then
    begin
      SetLength(FRefs, FRefCount + 1);
      for i := FRefCount downto 1 do
          FRefs[i] := FRefs[i - 1];
      FRefs[0] := FCurFrame;
      inc(FRefCount);
      if FRefCount > FMaxRefs then
        begin
          dec(FRefCount);
          SetLength(FRefs, FRefCount);
        end;
    end;
  FCurFrame := nil;
end;

function TH264Decoder.DecodeSPS(const nal: TH264NALUnit): Boolean;
var
  br: TH264RBSPBitReader;
  sps: TH264SPS;
begin
  Result := False;
  br.Attach(nal.data, nal.size);
  if not dec_parse_sps(br, sps) then
    begin
      FErr := 'sps: ' + dec_param_error + ' (bit error=' + BoolToStr(br.error, True) + ')';
      Exit;
    end;
  if (sps.sps_id < 0) or (sps.sps_id > 31) then
    begin
      FErr := 'sps: sps_id out of range';
      Exit;
    end;
  FSPS[sps.sps_id] := sps;
  if not FHaveSPS then
    begin
      FActiveSPS := sps.sps_id;
      FHaveSPS := True;
    end;
  FOutWidth := sps.display_width;
  FOutHeight := sps.display_height;
  if sps.vui_valid and (sps.vui_num_units_in_tick > 0) and (sps.vui_time_scale > 0) then
      FFrameRate := sps.vui_time_scale / (2.0 * sps.vui_num_units_in_tick);
  inc(FStats.nal_sps);
  Result := True;
end;

function TH264Decoder.DecodePPS(const nal: TH264NALUnit): Boolean;
var
  br: TH264RBSPBitReader;
  pps: TH264PPS;
begin
  Result := False;
  br.Attach(nal.data, nal.size);
  if not dec_parse_pps(br, pps) then
    begin
      FErr := 'pps: ' + dec_param_error + ' (bit error=' + BoolToStr(br.error, True) + ')';
      Exit;
    end;
  if (pps.pps_id < 0) or (pps.pps_id > 255) then
    begin
      FErr := 'pps: pps_id out of range';
      Exit;
    end;
  FPPS[pps.pps_id] := pps;
  if not FHavePPS then
    begin
      FActivePPS := pps.pps_id;
      FHavePPS := True;
    end;
  inc(FStats.nal_pps);
  Result := True;
end;

function TH264Decoder.DecodeSlice(const nal: TH264NALUnit): Boolean;
var
  br: TH264RBSPBitReader;
  save: TH264RBSPBitReader;
  first_mb, st, pps_id: Int32;
  sh: TH264SliceHeader;
  pps: TH264PPS;
  sps: TH264SPS;
  ctx: TH264DecodeCtx;
  jobIdx: Int32;
begin
  Result := False;
  inc(FStats.nal_slice);

  br.Attach(nal.data, nal.size);
  save := br;
  first_mb := br.ReadUE;
  st := br.ReadUE;
  pps_id := br.ReadUE;
  br := save;
  if br.error then
    begin
      FErr := 'slice: truncated slice header';
      Exit;
    end;
  if (pps_id < 0) or (pps_id > 255) or (not FPPS[pps_id].valid) then
    begin
      FErr := Format('slice: pps %d not available', [pps_id]);
      Exit;
    end;
  pps := FPPS[pps_id];
  if (pps.sps_id < 0) or (pps.sps_id > 31) or (not FSPS[pps.sps_id].valid) then
    begin
      FErr := Format('slice: sps %d not available', [pps.sps_id]);
      Exit;
    end;
  sps := FSPS[pps.sps_id];

  if not dec_parse_slice_header(br, sps, pps, nal.ref_idc, nal.unit_type, sh) then
    begin
      if dec_param_error <> '' then
          FErr := dec_param_error
      else
          FErr := 'slice: slice header parse failed';
      Exit;
    end;
  if not (sh.is_i_slice or sh.is_p_slice) then
    begin
      FErr := 'slice: only I and P slices are supported';
      Exit;
    end;
  if (first_mb < 0) or (first_mb >= sps.mb_width * sps.mb_height) then
    begin
      FErr := Format('slice: invalid first_mb_in_slice %d', [first_mb]);
      Exit;
    end;
  if sh.first_mb_in_slice <> first_mb then
    begin
      FErr := 'slice: inconsistent first_mb_in_slice';
      Exit;
    end;
  if (not sh.is_i_slice) and (st < 0) then
    begin
      FErr := 'slice: invalid slice_type';
      Exit;
    end;
  if FTraceAll then
      WriteLn(Format('trace slice nal first_mb%d type%d frame%d idr%s ref%d headerend%d', [first_mb, sh.slice_type, sh.frame_num, BoolToStr(sh.is_idr, True), nal.ref_idc, br.bit_pos]));

  if first_mb = 0 then
    begin
      if FPictureOpen then
        begin
          if not FinishOpenPicture(False) then
              Exit;
        end;
      if not SetupFrame(sps) then
          Exit;
      FCurFrame := AcquireFrame;
      FCurSps := sps;
      FCurPpsId := pps_id;
      FCurIsRef := nal.ref_idc <> 0;
      if sh.is_idr then
        begin
          FCurFrameNum := 0;
          FCurIsIdr := True;
          inc(FStats.pictures_i);
        end
      else
        begin
          FCurFrameNum := sh.frame_num;
          FCurIsIdr := False;
          if sh.is_i_slice then
              inc(FStats.pictures_i)
          else
              inc(FStats.pictures_p);
        end;
      if not PrepareReferences(sh) then
          Exit;
      FCurFrame^.Num := FCurFrameNum;
      FCurFrame^.ftype := sh.slice_type;
      FCurFrame^.qp := sh.slice_qp;
      FCurFrame^.num_ref_frames := FMaxRefs;
      ctx := EnsureDecodeCtx(0);
      ctx.IntraPred.frame_stride := FCurFrame^.stride;
      ctx.IntraPred.stride_c := FCurFrame^.stride_c;
      ctx.IntraPred.mb_width := FCurFrame^.mbw;
      FSliceDisableDeblock := sh.disable_deblocking_filter_idc;
      FAlphaOff := sh.slice_alpha_c0_offset_div2 * 2;
      FBetaOff := sh.slice_beta_offset_div2 * 2;
      FSliceLoopfilter := FLoopFilterEnable and (FSliceDisableDeblock <> 1);
      SetLength(FMbDecoded, FMbw * FMbh);
      SetLength(FMbSliceId, FMbw * FMbh);
      if FMbw * FMbh > 0 then
        begin
          FillChar(FMbDecoded[0], FMbw * FMbh, 0);
          FillChar(FMbSliceId[0], FMbw * FMbh * SizeOf(Int32), 0);
        end;
      FCurSliceId := 0;
      FDecodedMbCount := 0;
      FJobCount := 0;
      FJobs := nil;
      FLastQueuedFirstMb := -1;
      FPictureOpen := True;
      FLastMb := 0;
    end
  else
    begin
      if not FPictureOpen then
        begin
          FErr := Format('slice: first_mb %d without an open picture', [first_mb]);
          Exit;
        end;
      if first_mb >= Length(FMbDecoded) then
        begin
          FErr := Format('slice: first_mb %d outside the picture', [first_mb]);
          Exit;
        end;
      if first_mb <= FLastQueuedFirstMb then
        begin
          FErr := Format('slice: first_mb %d overlaps an already decoded slice', [first_mb]);
          Exit;
        end;
      if (sh.frame_num <> FCurFrameNum) or (sh.is_idr <> FCurIsIdr) or (pps_id <> FCurPpsId) then
        begin
          FErr := 'slice: slices of one picture disagree on frame_num, idr or pps';
          Exit;
        end;
      if sh.disable_deblocking_filter_idc <> FSliceDisableDeblock then
        begin
          FErr := 'slice: mixed deblocking flags within a picture are not supported';
          Exit;
        end;
      if (sh.slice_alpha_c0_offset_div2 * 2 <> FAlphaOff) or (sh.slice_beta_offset_div2 * 2 <> FBetaOff) then
        begin
          FErr := 'slice: mixed deblocking offsets within a picture are not supported';
          Exit;
        end;
      if sh.is_idr <> FCurIsIdr then
        begin
          FErr := 'slice: idr flag mismatch within a picture';
          Exit;
        end;
    end;

  FLastQueuedFirstMb := first_mb;
  inc(FCurSliceId);
  FCurQp := sh.slice_qp;

  { Queue the slice for deferred decoding. Slices of one picture are decoded
    together when the picture is finalized (or when the next picture begins),
    which lets the worker pool run all slices of the picture in parallel. The
    RBSP must be copied because the NAL splitter reuses its internal buffer on
    the next NAL unit. }
  jobIdx := FJobCount;
  SetLength(FJobs, FJobCount + 1);
  FJobs[jobIdx].Data := nil;
  SetLength(FJobs[jobIdx].Data, nal.size);
  if nal.size > 0 then
      CopyPtr(nal.data, @FJobs[jobIdx].Data[0], nal.size);
  FJobs[jobIdx].DataSize := nal.size;
  FJobs[jobIdx].HeaderBitPos := br.bit_pos;
  FJobs[jobIdx].FirstMb := first_mb;
  FJobs[jobIdx].LimitMb := FMbw * FMbh;
  FJobs[jobIdx].SliceId := FCurSliceId;
  FJobs[jobIdx].Sh := sh;
  FJobs[jobIdx].PPS := pps;
  FJobs[jobIdx].SPS := sps;
  FJobs[jobIdx].NextMb := first_mb;
  FJobs[jobIdx].DecodedCount := 0;
  FJobs[jobIdx].Err := '';
  FJobs[jobIdx].mb_i4 := 0;
  FJobs[jobIdx].mb_i16 := 0;
  FJobs[jobIdx].mb_pcm := 0;
  FJobs[jobIdx].mb_inter := 0;
  FJobs[jobIdx].mb_skip := 0;
  inc(FJobCount);
  Result := True;
end;

function TH264Decoder.DecodePendingSlices: Boolean;
var
  i, n, active, base, rem, a, b, ctxIdx: Int32;
  t0: Double;
  w: TH264DecodeWorker;
  firstErr: string;
begin
  Result := False;
  n := FJobCount;
  if n <= 0 then
    begin
      Result := True;
      Exit;
    end;

  for i := 0 to n - 1 do
    begin
      if i + 1 < n then
          FJobs[i].LimitMb := FJobs[i + 1].FirstMb
      else
          FJobs[i].LimitMb := FMbw * FMbh;
      FJobs[i].NextMb := FJobs[i].FirstMb;
      FJobs[i].DecodedCount := 0;
      FJobs[i].Err := '';
      FJobs[i].mb_i4 := 0;
      FJobs[i].mb_i16 := 0;
      FJobs[i].mb_pcm := 0;
      FJobs[i].mb_inter := 0;
      FJobs[i].mb_skip := 0;
    end;

  active := 1;
  if (FThreadCount > 1) and (not FTraceAll) and (FTraceMb < 0) then
      active := FThreadCount;
  if active > n then
      active := n;
  if active < 1 then
      active := 1;

  for ctxIdx := 0 to active - 1 do
      EnsureDecodeCtx(ctxIdx);
  EnsureWorkers(active);

  t0 := DecNowQPC;
  if active <= 1 then
      DecodeJobRange(0, 0, n)
  else
    begin
      base := n div active;
      rem := n mod active;
      for i := 1 to active - 1 do
        begin
          if i < rem then
            begin
              a := i * (base + 1);
              b := a + base + 1;
            end
          else
            begin
              a := rem * (base + 1) + (i - rem) * base;
              b := a + base;
            end;
          w := TH264DecodeWorker(FWorkers[i - 1]);
          w.Mode := 0;
          w.StartJob := a;
          w.EndJob := b;
          w.StartEvent.SetEvent;
        end;
      if 0 < rem then
        begin
          a := 0;
          b := base + 1;
        end
      else
        begin
          a := 0;
          b := base;
        end;
      DecodeJobRange(0, a, b);
      for i := 1 to active - 1 do
        begin
          w := TH264DecodeWorker(FWorkers[i - 1]);
          w.DoneEvent.WaitFor(Infinite);
          w.DoneEvent.ResetEvent;
        end;
    end;
  FDbgDecode := FDbgDecode + (DecNowQPC - t0);

  firstErr := '';
  FDecodedMbCount := 0;
  for i := 0 to n - 1 do
    begin
      if FJobs[i].Err <> '' then
        begin
          if firstErr = '' then
              firstErr := FJobs[i].Err;
        end
      else
        begin
          inc(FDecodedMbCount, FJobs[i].DecodedCount);
          inc(FStats.mb_i4, FJobs[i].mb_i4);
          inc(FStats.mb_i16, FJobs[i].mb_i16);
          inc(FStats.mb_pcm, FJobs[i].mb_pcm);
          inc(FStats.mb_inter, FJobs[i].mb_inter);
          inc(FStats.mb_skip, FJobs[i].mb_skip);
        end;
    end;
  FJobCount := 0;
  FJobs := nil;
  if firstErr <> '' then
    begin
      FErr := firstErr;
      Exit;
    end;
  Result := True;
end;

procedure TH264Decoder.DecodeJob(const jobIdx, ctxIdx: Int32);
var
  job: ^TH264DecSliceJob;
  ctx: TH264DecodeCtx;
  br: TH264RBSPBitReader;
  ok: Boolean;
  nextMb: Int32;
begin
  job := @FJobs[jobIdx];
  ctx := FDecodeCtxs[ctxIdx];
  ctx.ResetStats;
  ctx.Err := '';
  job^.Err := '';
  job^.NextMb := job^.FirstMb;
  job^.DecodedCount := 0;
  if job^.DataSize <= 0 then
    begin
      job^.Err := 'slice: empty slice data';
      Exit;
    end;
  br.Attach(@job^.Data[0], job^.DataSize);
  br.bit_pos := job^.HeaderBitPos;
  ok := DecodeSliceDataEx(br, job^.Sh, job^.SPS, job^.PPS, job^.FirstMb,
    job^.LimitMb, job^.SliceId, ctx, nextMb);
  if not ok then
    begin
      if ctx.Err <> '' then
          job^.Err := ctx.Err
      else
          job^.Err := 'slice_data: decode failed';
      Exit;
    end;
  job^.NextMb := nextMb;
  if nextMb < job^.FirstMb then
      nextMb := job^.FirstMb;
  job^.DecodedCount := nextMb - job^.FirstMb;
  job^.mb_i4 := ctx.mb_i4;
  job^.mb_i16 := ctx.mb_i16;
  job^.mb_pcm := ctx.mb_pcm;
  job^.mb_inter := ctx.mb_inter;
  job^.mb_skip := ctx.mb_skip;
end;

procedure TH264Decoder.DecodeJobRange(const threadIdx, startJob, endJob: Int32);
var
  j: Int32;
begin
  for j := startJob to endJob - 1 do
      DecodeJob(j, threadIdx);
end;

procedure TH264Decoder.HpelRowRange(const threadIdx, yFrom, yTo: Int32);
var
  ctx: TH264DecodeCtx;
begin
  if (FCurFrame = nil) or (yTo <= yFrom) then
      Exit;
  ctx := FDecodeCtxs[threadIdx];
  if ctx.HpelTmpBase = nil then
      Exit;
  frame_hpel_interpolate_range(FCurFrame^, yFrom, yTo, ctx.HpelTmpBase + 2);
end;

procedure TH264Decoder.RunParallelHpel;
var
  parts, i, total, base, rem, a, b: Int32;
  w: TH264DecodeWorker;
begin
  if FCurFrame = nil then
      Exit;
  total := FCurFrame^.h + FRAME_PADDING_W;
  parts := FThreadCount;
  if parts < 2 then
    begin
      frame_hpel_interpolate(FCurFrame^);
      Exit;
    end;
  if parts > total then
      parts := total;
  if parts < 2 then
    begin
      frame_hpel_interpolate(FCurFrame^);
      Exit;
    end;

  for i := 0 to parts - 1 do
      EnsureDecodeCtx(i);
  EnsureWorkers(parts);

  base := total div parts;
  rem := total mod parts;
  for i := 1 to parts - 1 do
    begin
      if i < rem then
        begin
          a := i * (base + 1);
          b := a + base + 1;
        end
      else
        begin
          a := rem * (base + 1) + (i - rem) * base;
          b := a + base;
        end;
      w := TH264DecodeWorker(FWorkers[i - 1]);
      w.Mode := 1;
      w.YFrom := a;
      w.YTo := b;
      w.StartEvent.SetEvent;
    end;
  if 0 < rem then
    begin
      a := 0;
      b := base + 1;
    end
  else
    begin
      a := 0;
      b := base;
    end;
  HpelRowRange(0, a, b);
  for i := 1 to parts - 1 do
    begin
      w := TH264DecodeWorker(FWorkers[i - 1]);
      w.DoneEvent.WaitFor(Infinite);
      w.DoneEvent.ResetEvent;
    end;
  frame_hpel_paint_edges(FCurFrame^);
end;

procedure TH264Decoder.DeblockPlaneRows(const planeCode: Int32);
var
  mby, p: Int32;
begin
  if FCurFrame = nil then
      Exit;
  if planeCode = 0 then
    begin
      for mby := 0 to FMbh - 1 do
        begin
          DeblockMBRowPlane(mby, FCurFrame^, False, FAlphaOff, FBetaOff, 0);
          inc(FStats.deblocked_rows);
        end;
    end
  else if planeCode = 1 then
    begin
      for mby := 0 to FMbh - 1 do
          DeblockMBRowPlane(mby, FCurFrame^, False, FAlphaOff, FBetaOff, 1);
    end
  else if planeCode = 2 then
    begin
      for mby := 0 to FMbh - 1 do
          DeblockMBRowPlane(mby, FCurFrame^, False, FAlphaOff, FBetaOff, 2);
    end
  else
    begin
      // Both chroma planes (Cb then Cr) for a 2-thread deblock pass.
      for p := 1 to 2 do
        for mby := 0 to FMbh - 1 do
            DeblockMBRowPlane(mby, FCurFrame^, False, FAlphaOff, FBetaOff, p);
    end;
end;

procedure TH264Decoder.DeblockWorkerRun(const threadIdx: Int32);
var
  w: TH264DecodeWorker;
begin
  w := TH264DecodeWorker(FWorkers[threadIdx - 1]);
  DeblockPlaneRows(w.StartJob);
end;

procedure TH264Decoder.RunParallelDeblock;
var
  i, parts: Int32;
  w: TH264DecodeWorker;
begin
  if FCurFrame = nil then
      Exit;
  parts := FThreadCount;
  if parts < 2 then
    begin
      DeblockPlaneRows(0);
      Exit;
    end;
  if parts >= 3 then
    begin
      EnsureWorkers(3);
      for i := 1 to 2 do
        begin
          w := TH264DecodeWorker(FWorkers[i - 1]);
          w.Mode := 2;
          w.StartJob := i; // 1 = Cb, 2 = Cr
          w.StartEvent.SetEvent;
        end;
      DeblockPlaneRows(0); // luma on the calling thread
      for i := 1 to 2 do
        begin
          w := TH264DecodeWorker(FWorkers[i - 1]);
          w.DoneEvent.WaitFor(Infinite);
          w.DoneEvent.ResetEvent;
        end;
    end
  else
    begin
      EnsureWorkers(2);
      w := TH264DecodeWorker(FWorkers[0]);
      w.Mode := 2;
      w.StartJob := 3; // both chroma planes
      w.StartEvent.SetEvent;
      DeblockPlaneRows(0);
      w.DoneEvent.WaitFor(Infinite);
      w.DoneEvent.ResetEvent;
    end;
end;
function TH264Decoder.FinishOpenPicture(const streamEnd: Boolean): Boolean;
var
  total: Int32;
begin
  Result := False;
  if not FPictureOpen then
    begin
      Result := True;
      Exit;
    end;
  if not DecodePendingSlices then
      Exit;
  total := FMbw * FMbh;
  if FDecodedMbCount <> total then
    begin
      if streamEnd then
          FErr := Format('picture: stream ended with %d of %d macroblocks', [FDecodedMbCount, total])
      else
          FErr := Format('picture: incomplete, decoded %d of %d macroblocks', [FDecodedMbCount, total]);
      Exit;
    end;
  Result := FinalizePicture(FCurSps);
end;
function TH264Decoder.FinalizePicture(const sps: TH264SPS): Boolean;
var
  mbx, mby: Int32;
  t0: Double;
begin
  Result := False;
  if (not FPictureOpen) or (FCurFrame = nil) then
    begin
      FErr := 'picture: finalize without an open picture';
      Exit;
    end;
  if FDecodedMbCount <> FMbw * FMbh then
    begin
      FErr := Format('picture: incomplete, decoded %d of %d macroblocks', [FDecodedMbCount, FMbw * FMbh]);
      Exit;
    end;

  t0 := DecNowQPC;
  if FSliceLoopfilter then
    begin
      { Boundary strengths need final neighbour macroblocks from all slices, so
        they are computed here (after the slice decode join) instead of inside
        the parallel slice workers. This keeps the result independent of thread
        count and matches the single-threaded order. }
      for mby := 0 to FMbw * FMbh - 1 do
          CalculateBStrength(@FCurFrame^.mbs[mby]);
      if FDeblockMode = 1 then
        begin
          for mby := 0 to FMbh - 1 do
            for mbx := 0 to FMbw - 1 do
              begin
                DeblockMB(mbx, mby, FCurFrame^, False, FAlphaOff, FBetaOff);
                inc(FStats.deblocked_rows);
              end;
        end
      else if (FDeblockMode = 2) or (FDeblockMode = 3) then
        begin
          if (FThreadCount > 1) and (not FTraceAll) and (FTraceMb < 0) then
              RunParallelDeblock
          else
            for mby := 0 to FMbh - 1 do
              begin
                DeblockMBRow(mby, FCurFrame^, False, FAlphaOff, FBetaOff);
                inc(FStats.deblocked_rows);
              end;
        end;
    end;

  FDbgDeblock := FDbgDeblock + (DecNowQPC - t0);
  t0 := DecNowQPC;
  frame_paint_edges(FCurFrame^);
  FDbgPaint := FDbgPaint + (DecNowQPC - t0);
  t0 := DecNowQPC;
  if (FThreadCount > 1) and (not FTraceAll) and (FTraceMb < 0) then
      RunParallelHpel
  else
      frame_hpel_interpolate(FCurFrame^);
  FDbgHpel := FDbgHpel + (DecNowQPC - t0);
  t0 := DecNowQPC;
  ExportPicture(sps);
  FDbgExport := FDbgExport + (DecNowQPC - t0);
  PictureDone(FCurIsRef);
  inc(FStats.pictures);
  FPictureOpen := False;
  FLastMb := 0;
  FMbDecoded := nil;
  FDecodedMbCount := 0;
  Result := True;
end;

function SliceDataEnded(const br: TH264RBSPBitReader): Boolean;
var
  rem, i, bitpos, bit: Int32;
begin
  Result := False;
  rem := br.BitsLeft;
  if rem <= 0 then
      Exit(True);
  if rem > 8 then
      Exit;
  for i := 0 to rem - 1 do
    begin
      bitpos := br.bit_pos + i;
      bit := (br.buf[bitpos shr 3] shr (7 - (bitpos and 7))) and 1;
      if i = 0 then
        begin
          if bit <> 1 then
              Exit;
        end
      else if bit <> 0 then
          Exit;
    end;
  Result := True;
end;

function TH264Decoder.DecodeSliceDataEx(var br: TH264RBSPBitReader; const sh: TH264SliceHeader;
  const sps: TH264SPS; const pps: TH264PPS; start_mb, limit_mb: Int32;
  const slice_id: Int32; ctx: TH264DecodeCtx; out next_mb: Int32): Boolean;
var
  mbx, mby, skip_run, nrefs, mvp_nrefs, curQp: Int32;
  mb: PMacroblock;
  pos, ref, total_mb: Int32;
  need_skip_run, ended: Boolean;
  top_avail, left_avail, top_right_avail: Boolean;
  pred_top_avail, pred_left_avail: Boolean;
  nb: PMacroblock;
begin
  Result := False;
  next_mb := start_mb;
  ctx.Err := '';
  mb := @ctx.Scratch;
  curQp := sh.slice_qp;
  nrefs := sh.num_ref_idx_l0_active_minus1 + 1;
  if sh.is_i_slice then
      nrefs := 0;
  mvp_nrefs := FMaxRefs;
  skip_run := 0;
  need_skip_run := sh.is_p_slice;
  ended := False;
  total_mb := FMbw * FMbh;

  if limit_mb > total_mb then
      limit_mb := total_mb;
  if (start_mb < 0) or (limit_mb <= start_mb) then
    begin
      ctx.Err := Format('slice_data: invalid macroblock range %d..%d', [start_mb, limit_mb]);
      Exit;
    end;

  pos := start_mb;
  if FTraceAll then
      WriteLn(Format('trace slice data start mb%d bit%d', [start_mb, br.bit_pos]));
  mby := pos div FMbw;
  mbx := pos mod FMbw;
  mb_init_row_ptrs(mb^, FCurFrame^, mby);
  inc(mb^.pfenc, mbx * 16);
  inc(mb^.pfenc_c[0], mbx * 8);
  inc(mb^.pfenc_c[1], mbx * 8);
  inc(mb^.pfdec, mbx * 16);
  inc(mb^.pfdec_c[0], mbx * 8);
  inc(mb^.pfdec_c[1], mbx * 8);

  while pos < limit_mb do
    begin
      mby := pos div FMbw;
      mbx := pos mod FMbw;
      mb^.x := mbx;
      mb^.y := mby;
      if FMbDecoded[pos] then
        begin
          ctx.Err := Format('slice_data: macroblock %d decoded twice', [pos]);
          Exit;
        end;
      if (mbx = 0) and (pos <> start_mb) then
          mb_init_row_ptrs(mb^, FCurFrame^, mby);

      FMbSliceId[pos] := slice_id;
      // Slices are contiguous macroblock ranges with no slice groups (FMO is
      // rejected by the PPS parser), so slice-internal neighbour availability
      // can be derived from [start_mb, limit_mb) without touching shared
      // per-thread decode state.
      top_avail := (mby > 0) and (pos - FMbw >= start_mb) and (pos - FMbw < limit_mb);
      left_avail := (mbx > 0) and (pos - 1 >= start_mb);
      top_right_avail := (mby > 0) and (mbx + 1 < FMbw) and
        (pos - FMbw + 1 >= start_mb) and (pos - FMbw + 1 < limit_mb);

      mb^.chroma_qp_offset := int8_t(pps.chroma_qp_index_offset);

      mb_init_qp(mb^, FCurFrame^, False, top_avail, left_avail, curQp);

      if pos = FTraceMb then
          TraceNeighbors(mbx, mby, mb, FCurFrame);

      mb^.mv := ZERO_MV;
      mb^.ref := 0;
      mb^.fref := nil;
      if nrefs > 0 then
          mb^.fref := FRefs[0];

      if need_skip_run then
        begin
          skip_run := br.ReadUE;
          if br.error then
            begin
              ctx.Err := Format('slice_data: mb_skip_run read error at mb %d', [pos]);
              Exit;
            end;
          if (skip_run < 0) or (skip_run + pos > limit_mb) then
            begin
              ctx.Err := Format('slice_data: invalid mb_skip_run %d at mb %d', [skip_run, pos]);
              Exit;
            end;
          need_skip_run := False;
          if FTraceAll then
              WriteLn(Format('trace f%d mb%d skiprun %d bit %d', [FCurFrameNum, pos, skip_run, br.bit_pos]));
        end;

      if (not sh.is_i_slice) and (skip_run > 0) then
        begin
          dec(skip_run);
          mb^.mbtype := MB_P_SKIP;
          mb^.cbp := 0;
          mb^.ref := 0;
          mb^.fref := FRefs[0];
          dec_mb_predict_mv(mb^, FCurFrame^, mvp_nrefs, left_avail, top_avail, top_right_avail);
          mb^.mv := mb^.mv_skip;
          inc(ctx.mb_skip);
        end
      else
        begin
          if not dec_parse_macroblock(br, mb^, FCurFrame^, sh, pps, mvp_nrefs, curQp, left_avail, top_avail, top_right_avail) then
            begin
              ctx.Err := Format('frame %d mb %d bit %d: %s', [FCurFrameNum, pos, br.bit_pos, dec_mb_error]);
              Exit;
            end;
          dec_set_mb_qp(mb^, curQp, pps.chroma_qp_index_offset);
          if sh.is_p_slice then
              need_skip_run := True;
        end;

      if FTraceAll then
          WriteLn(Format('trace f%d mb%d bit%d type%d cbp%d mv %d %d mvp %d %d ref %d', [FCurFrameNum, pos, br.bit_pos, mb^.mbtype, mb^.cbp, mb^.mv.x, mb^.mv.y, mb^.mvp.x, mb^.mvp.y, mb^.ref]));

      if not dec_parse_residual(br, mb^) then
        begin
          ctx.Err := Format('frame %d mb %d bit %d: %s', [FCurFrameNum, pos, br.bit_pos, dec_mb_error]);
          Exit;
        end;

      if FTraceAll then
          WriteLn(Format('trace   done bit %d qp %d nz0 %d', [br.bit_pos, mb^.qp, mb^.nz_coef_cnt[0]]));

      // Constrained Baseline / constrained_intra_pred_flag: an intra
      // macroblock may not use samples from an inter neighbour for its
      // intra prediction. x264's baseline output enables this flag, and
      // without it the I16 DC predictor averages in a P neighbour and
      // drifts by a few levels at picture edges.
      pred_top_avail := top_avail;
      pred_left_avail := left_avail;
      if pps.constrained_intra_pred_flag and
         (mb^.mbtype in [MB_I_4x4, MB_I_16x16, MB_I_PCM]) then
        begin
          if pred_top_avail then
            begin
              nb := @FCurFrame^.mbs[(mby - 1) * FMbw + mbx];
              if not (nb^.mbtype in [MB_I_4x4, MB_I_16x16, MB_I_PCM]) then
                  pred_top_avail := False;
            end;
          if pred_left_avail then
            begin
              nb := @FCurFrame^.mbs[pos - 1];
              if not (nb^.mbtype in [MB_I_4x4, MB_I_16x16, MB_I_PCM]) then
                  pred_left_avail := False;
            end;
          mb_refill_intra_cache(mb^, FCurFrame^, pred_top_avail, pred_left_avail);
        end;

      case mb^.mbtype of
        MB_I_4x4:
          begin
            dec_mb_intra_i4(mb^, FCurFrame^, ctx.IntraPred, pred_top_avail, pred_left_avail);
            inc(ctx.mb_i4);
          end;
        MB_I_16x16:
          begin
            dec_mb_intra_i16_pred(mb^, ctx.IntraPred, pred_top_avail, pred_left_avail);
            decode_mb_intra_i16(mb^, ctx.IntraPred, pred_top_avail, pred_left_avail);
            inc(ctx.mb_i16);
          end;
        MB_P_16x16:
          begin
            ref := mb^.ref;
            if (ref < 0) or (ref >= nrefs) then
              begin
                ctx.Err := Format('mb %d: ref index %d out of range', [pos, ref]);
                Exit;
              end;
            mb^.fref := FRefs[ref];
            dec_mb_inter(mb^, ctx.MC);
            inc(ctx.mb_inter);
          end;
        MB_P_SKIP:
          begin
            if mb^.fref = nil then
              begin
                ctx.Err := 'slice_data: p_skip without reference frame';
                Exit;
              end;
            dec_mb_inter_pskip(mb^, ctx.MC);
          end;
        MB_I_PCM:
          begin
            decode_mb_pcm(mb^);
            inc(ctx.mb_pcm);
          end;
      else
        begin
          ctx.Err := Format('mb %d: unsupported mb type %d', [pos, mb^.mbtype]);
          Exit;
        end;
      end;

      if mb^.mbtype in [MB_I_4x4, MB_I_16x16] then
        begin
          dec_mb_chroma_pred(mb^, ctx.IntraPred, pred_top_avail, pred_left_avail);
          decode_mb_chroma(mb^, True);
        end;

      CopyPtr(mb, @FCurFrame^.mbs[pos], SizeOf(TMacroblock));
      if mb^.mbtype <> MB_I_4x4 then
          DSP.pixel_save_16x16(mb^.pixels_dec, mb^.pfdec, FCurFrame^.stride);
      DSP.pixel_save_8x8(mb^.pixels_dec_c[0], mb^.pfdec_c[0], FCurFrame^.stride_c);
      DSP.pixel_save_8x8(mb^.pixels_dec_c[1], mb^.pfdec_c[1], FCurFrame^.stride_c);

      FMbDecoded[pos] := True;

      inc(mb^.pfenc, 16);
      inc(mb^.pfdec, 16);
      inc(mb^.pfenc_c[0], 8);
      inc(mb^.pfenc_c[1], 8);
      inc(mb^.pfdec_c[0], 8);
      inc(mb^.pfdec_c[1], 8);

      inc(pos);
      if FTraceAll and ((pos mod 20) = 0) then
          WriteLn(Format('trace f%d slice start%d at mb%d bit%d left%d skip%d', [FCurFrameNum, start_mb, pos, br.bit_pos, br.BitsLeft, skip_run]));
      if (skip_run = 0) and SliceDataEnded(br) then
        begin
          ended := True;
          if FTraceAll then
              WriteLn(Format('trace f%d slice start%d end at mb%d bit%d left%d', [FCurFrameNum, start_mb, pos, br.bit_pos, br.BitsLeft]));
          Break;
        end;
    end;

  if (not ended) and (pos < total_mb) then
    begin
      ctx.Err := Format('slice_data: slice at mb %d runs past next slice boundary mb %d', [start_mb, limit_mb]);
      Exit;
    end;
  next_mb := pos;
  Result := True;
end;
procedure TH264Decoder.TraceNeighbors(const mbx, mby: Int32; const mb: PMacroblock; const f: PFrame);
var
  i: Int32;
  pl: uint8_p;
begin
  WriteLn(Format('trace mb (%d,%d) pos %d rows %d', [mbx, mby, mby * f^.mbw + mbx, f^.mbh]));
  pl := mb^.pfdec_c[0];
  for i := 0 to 7 do
      WriteLn(Format('  chroma left %d = %d', [i, (pl - 1 + i * f^.stride_c)^]));
  for i := 0 to 7 do
      WriteLn(Format('  chroma top %d = %d', [i, (pl - f^.stride_c + i)^]));
  pl := mb^.pfdec;
  for i := 0 to 15 do
      WriteLn(Format('  luma left %d = %d', [i, (pl - 1 + i * f^.stride)^]));
  for i := 0 to 15 do
      WriteLn(Format('  luma top %d = %d', [i, (pl - f^.stride + i)^]));
end;

function TH264Decoder.DecodeBuffer(const data: uint8_p; const size: Int32): Boolean;
var
  nal: TH264NALUnit;
  res: Boolean;
begin
  Result := True;
  FSplitter.Attach(data, size);
  while FSplitter.Next do
    begin
      nal := FSplitter.Current;
      inc(FStats.nal_total);
      if not nal.valid then
        begin
          FErr := 'nal: forbidden_zero_bit is set';
          Exit(False);
        end;
      case nal.unit_type of
        NAL_TYPE_SPS:
          res := DecodeSPS(nal);
        NAL_TYPE_PPS:
          res := DecodePPS(nal);
        NAL_TYPE_SEI:
          begin
            inc(FStats.nal_sei);
            res := True;
          end;
        NAL_TYPE_IDR, NAL_TYPE_SLICE:
          res := DecodeSlice(nal);
        NAL_TYPE_AUD, NAL_TYPE_END_SEQ, NAL_TYPE_END_STREAM, NAL_TYPE_FILLER:
          res := True;
      else
        begin
          FErr := Format('nal: unsupported nal unit type %d', [nal.unit_type]);
          Exit(False);
        end;
      end;
      if not res then
          Exit(False);
    end;
  if FPictureOpen then
    begin
      if not FinishOpenPicture(True) then
          Exit(False);
    end;
  Result := True;
end;

function TH264Decoder.DecodeStream(stream: TCore_Stream): Boolean;
var
  data: TBytes;
  remaining: Int64;
begin
  Result := False;
  if stream = nil then
    begin
      FErr := 'decoder: nil stream';
      Exit;
    end;
  try
    remaining := stream.Size - stream.Position;
    if (remaining < 0) or (remaining > High(Integer)) then
      begin
        FErr := 'decoder: stream size out of range';
        Exit;
      end;
    SetLength(data, Integer(remaining));
    if remaining > 0 then
      stream.ReadBuffer(data[0], Integer(remaining));
  except
    on e: Core_Exception do
      begin
        FErr := 'decoder: cannot read stream: ' + e.Message;
        Exit;
      end;
  end;
  if Length(data) > 0 then
      Result := DecodeBuffer(@data[0], Length(data))
  else
      Result := DecodeBuffer(nil, 0);
end;

function TH264Decoder.DecodeFile(const filename: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  if not FileExists(filename) then
    begin
      FErr := 'decoder: cannot open ' + filename;
      Exit;
    end;
  try
    fs := TCore_FileStream.Create(filename, fmOpenRead or fmShareDenyNone);
    try
      fs.Position := 0;
      Result := DecodeStream(fs);
    finally
      fs.Free;
    end;
  except
    on e: Core_Exception do
      begin
        FErr := 'decoder: cannot open ' + filename;
        Result := False;
      end;
  end;
end;

function TH264Decoder.Picture(const index: Int32): TPlanarImage;
begin
  if (index < 0) or (index >= FPictureCount) then
      Result := nil
  else
      Result := FPictures[index];
end;

function TH264Decoder.TakePicture(const index: Int32): TPlanarImage;
begin
  if (index < 0) or (index >= FPictureCount) then
      Result := nil
  else
    begin
      Result := FPictures[index];
      FPictures[index] := nil;
    end;
end;

procedure TH264Decoder.ReleasePictures;
begin
  FreePictures;
end;

initialization

intra_pred_init;

end.
