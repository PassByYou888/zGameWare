{ Encoder configuration object.
  Holds frame geometry, QP/chroma offset, reference count, key interval, ME
  level, analysis level and loop-filter/rate-control options. Setters clamp or
  validate values; the encoder keeps a reference to this object for its lifetime. }
unit GW.h264.Parameters;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Classes, SysUtils, Z.Core, GW.h264.Types, GW.h264.Util, Z.PascalStrings, Z.UPascalStrings;

const
  MIN_QP = 0;
  MAX_QP = 51;
  MAX_CHROMA_QP_OFFSET = 12;
  MAX_REFERENCE_FRAMES = 16;
  // upper bound for TEncodingParameters.ThreadCount (slice-parallel workers)
  MAX_ENCODER_THREADS = 64;

type
  // encoder configuration parameters
  TEncodingParameters = class(TCore_Object_Intermediate)
  private
    width, height: uint16_t;
    frames: uint32_t;
    fps: Single;
    qp: uint8_t;
    chroma_qp_offset: int8_t;

    subme: uint8_t; // subpixel ME refinement
    { 0 - none (fpel only)
      1 - hpel
      2 - qpel
      3 - qpel SATD
    }

    analyse: uint8_t; // mb type decision quality
    { 0 - none
      1 - heuristics - SAD
      2 - heuristics - SATD
      3 - bitcost
    }

    ref: uint8_t;
    key_interval: uint16_t;
    loopfilter: Boolean;
    filter_thread: Boolean; // deblocking in separate thread
    aq: Boolean; // mb-level adaptive quantization
    luma_only: Boolean; // ignore chroma
    thread_count: int32_t; // 1 = single threaded; 2..MAX_ENCODER_THREADS = slice-parallel workers
    thread_auto: Boolean; // automatic thread mode: lazy worker pool + adaptive slice count

    RC: record
      Enabled: Boolean; // enable avg. bitrate ratecontrol
      Bitrate: uint32_t;
    end;

    procedure SetAnalysisLevel(const AValue: uint8_t);
    procedure SetChromaQParamOffset(const AValue: int8_t);
    procedure SetFilterThreadEnabled(AValue: Boolean);
    procedure SetKeyFrameInterval(const AValue: uint16_t);
    procedure SetNumReferenceFrames(const AValue: uint8_t);
    procedure SetQParam(const AValue: uint8_t);
    procedure SetSubpixelMELevel(const AValue: uint8_t);
    procedure SetThreadCount(const AValue: int32_t);
    procedure SetAutoThreads(const AValue: Boolean);
    function GetMultithreadEnabled: Boolean;
    procedure SetMultithreadEnabled(const AValue: Boolean);
    procedure ValidateQParams;
    procedure ValidateSubME;
  public
    property FrameWidth: uint16_t read width;
    property FrameHeight: uint16_t read height;
    property FrameRate: Single read fps;

    property ABRRateControlEnabled: Boolean read RC.Enabled;
    property FrameCount: uint32_t read frames write frames;
    property Bitrate: uint32_t read RC.Bitrate;

    property QParam: uint8_t read qp write SetQParam;
    property ChromaQParamOffset: int8_t read chroma_qp_offset write SetChromaQParamOffset;
    property KeyFrameInterval: uint16_t read key_interval write SetKeyFrameInterval;

    property LoopFilterEnabled: Boolean read loopfilter write loopfilter;
    property FilterThreadEnabled: Boolean read filter_thread write SetFilterThreadEnabled;

    property AnalysisLevel: uint8_t read analyse write SetAnalysisLevel; // mb type decision quality
    { 0 - none
      1 - heuristics - SAD
      2 - heuristics - SATD
      3 - bitcost
    }

    property SubpixelMELevel: uint8_t read subme write SetSubpixelMELevel; // subpixel ME refinement
    { 0 - none (fpel only)
      1 - hpel
      2 - qpel
      3 - qpel SATD
    }

    property NumReferenceFrames: uint8_t read ref write SetNumReferenceFrames;

    property AdaptiveQuant: Boolean read aq write aq;

    property IgnoreChroma: Boolean read luma_only write luma_only;

    { Multithreading switch (fine-grained, x264-style sliced threads).
      ThreadCount = 1 (default): original single-threaded encoder, output is
      bit-exact with every earlier release.
      ThreadCount = N (2..MAX_ENCODER_THREADS): the picture is cut into N
      horizontal slices of MB rows; N worker threads encode the slices of one
      frame concurrently (each slice is an independent H.264 slice NAL with
      first_mb_in_slice set), the main thread encodes slice 0 itself. Slice
      count is clamped to the frame's MB row count (a 1080p frame has 68 rows,
      a 16-pixel-high frame falls back to 1 thread = single slice).
      The picture keeps its normal decode order: every frame written is a
      complete access unit, so latency is one frame, not one GOP. }
    property ThreadCount: int32_t read thread_count write SetThreadCount;
    { Convenience Boolean switch: True -> at least 2 threads (becomes 2 when
      ThreadCount was <= 1), False -> single threaded (ThreadCount = 1). }
    property MultithreadEnabled: Boolean read GetMultithreadEnabled write SetMultithreadEnabled;
    { Automatic thread mode switch (default False = fixed ThreadCount).
      True: the encoder manages a persistent worker pool itself: a worker is
      created only when a slice is dispatched and no idle (listening) worker
      is available; finished workers stay alive waiting on their event and are
      reused by the next frame. The slice count is chosen adaptively between
      2 and the cap: the cap is ThreadCount when ThreadCount >= 2 (capped by
      logical CPU count and the frame MB row count), or the physical CPU core
      count (fallback logical CPUs) when ThreadCount <= 1. The cap is also
      limited to ~4 MB rows per slice
      so small pictures do not spawn excessive slices. }
    property AutoThreads: Boolean read thread_auto write SetAutoThreads;

    constructor Create; overload;
    constructor Create(const width_, height_: uint16_t; const fps_: Double); overload;
    procedure SetABRRateControl(const bitrate_: uint32_t);
    procedure SetStreamParams(const width_, height_, frame_count: int32_t; const fps_: Single);
    function ToPascalString: TPascalString; overload;
  end;

implementation

procedure TEncodingParameters.SetAnalysisLevel(const AValue: uint8_t);
begin
  analyse := clip3(0, AValue, 3);
end;

procedure TEncodingParameters.SetChromaQParamOffset(const AValue: int8_t);
begin
  chroma_qp_offset := clip3(-MAX_CHROMA_QP_OFFSET, AValue, MAX_CHROMA_QP_OFFSET);
  ValidateQParams;
end;

procedure TEncodingParameters.SetFilterThreadEnabled(AValue: Boolean);
begin
  if filter_thread = AValue then
      Exit;
  filter_thread := AValue;
  if AValue and not loopfilter then
      LoopFilterEnabled := True;
end;

procedure TEncodingParameters.SetKeyFrameInterval(const AValue: uint16_t);
begin
  key_interval := AValue;
  if key_interval = 0 then
      key_interval := 1;
end;

procedure TEncodingParameters.SetNumReferenceFrames(const AValue: uint8_t);
begin
  ref := clip3(1, AValue, MAX_REFERENCE_FRAMES);
  ValidateSubME;
end;

procedure TEncodingParameters.SetQParam(const AValue: uint8_t);
begin
  qp := clip3(MIN_QP, AValue, MAX_QP);
  ValidateQParams;
end;

procedure TEncodingParameters.SetSubpixelMELevel(const AValue: uint8_t);
begin
  subme := clip3(0, AValue, 4);
  ValidateSubME;
end;

procedure TEncodingParameters.SetThreadCount(const AValue: int32_t);
begin
  thread_count := clip3(1, AValue, MAX_ENCODER_THREADS);
end;

procedure TEncodingParameters.SetAutoThreads(const AValue: Boolean);
begin
  thread_auto := AValue;
end;

function TEncodingParameters.GetMultithreadEnabled: Boolean;
begin
  Result := thread_auto or (thread_count > 1);
end;

procedure TEncodingParameters.SetMultithreadEnabled(const AValue: Boolean);
begin
  if AValue then
    begin
      if thread_count < 2 then
          thread_count := 2;
    end
  else
    begin
      thread_auto := False;
      thread_count := 1;
    end;
end;

procedure TEncodingParameters.ValidateQParams;
begin
  if qp + chroma_qp_offset > MAX_QP then
      chroma_qp_offset := MAX_QP - qp;
  if qp + chroma_qp_offset < MIN_QP then
      chroma_qp_offset := MIN_QP - qp;
end;

procedure TEncodingParameters.ValidateSubME;
begin
  if (ref > 1) and (subme < 2) then
      subme := 2;
end;

constructor TEncodingParameters.Create;
begin
  Create(320, 240, 25.0);
end;

constructor TEncodingParameters.Create(const width_, height_: uint16_t; const fps_: Double);
begin
  inherited Create;
  width := width_;
  height := height_;
  fps := fps_;

  qp := 21;
  chroma_qp_offset := 0;
  key_interval := 100;
  subme := 3;
  analyse := 1;
  ref := 1;
  RC.Enabled := False;
  aq := True;
  loopfilter := False;
  filter_thread := False;
  luma_only := False;
  thread_count := 1;
  thread_auto := False;
  frames := 0;
end;

procedure TEncodingParameters.SetABRRateControl(const bitrate_: uint32_t);
begin
  RC.Enabled := True;
  RC.Bitrate := bitrate_;
end;

procedure TEncodingParameters.SetStreamParams(const width_, height_, frame_count: int32_t; const fps_: Single);
begin
  width := width_;
  height := height_;
  frames := frame_count;
  fps := fps_;
end;

function TEncodingParameters.ToPascalString: TPascalString;
  function b2s(const b: Boolean): SystemString;
  begin
    if b then
        Result := '1'
    else
        Result := '0'
  end;

begin
  Result.Text := PFormat('%dx%d keyint:%d qp:%d subme:%d analyse:%d ref:%d aq:%s '
      + 'chroma_qp_offset:%d loopfilter:%s (threaded:%s) threads:%d',
    [width, height, key_interval, qp, subme, analyse, ref, b2s(aq),
      chroma_qp_offset, b2s(loopfilter), b2s(filter_thread), thread_count]);
  if thread_auto then
      Result.Text := Result.Text + ' auto:1';
end;

end.
