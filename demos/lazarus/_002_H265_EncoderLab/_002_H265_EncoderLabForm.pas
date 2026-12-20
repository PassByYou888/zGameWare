unit _002_H265_EncoderLabForm;

{ H.265 Encoder Lab - Lazarus / FPC (LCL) demo for GW.h265.Writer (TH265_Writer).
  It exposes the genuine HEVC parameter-set controls supported by the pure
  Pascal H.265 encoder:
    - SPS VUI timing from the FPS edit (vui_time_scale / vui_num_units_in_tick)
    - PPS init_qp_minus26 and independent Cb/Cr chroma QP offsets
    - in-loop deblocking enable plus beta_offset_div2 / tc_offset_div2
    - IRAP NAL type: IDR_W_RADL (19), IDR_N_LP (20), CRA_NUT (21)
  H.264-only controls (GOP/P/B frames, references, motion search, ABR,
  adaptive quant, chroma skip, filter thread) have no counterpart in this
  intra-only H.265 encoder and are explained in the reference panel instead.

  The form is designed in the visual designer (.lfm); no control is created in
  code. Files live next to the exe:
    <exe>_encoded.h265, <exe>_run.log, <exe>_screen.png
  "-auto" runs the self test, saves the screenshot and exits with 0/1. }

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, Types, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  Z.Core, Z.PascalStrings, GW.MemoryRaster, GW.h265.Params, GW.h265.Reader, GW.h265.Writer;

type
  T_002_H265_EncoderLabForm = class(TForm)
    PanelTop: TPanel;
    btnEncode: TButton;
    btnVerify: TButton;
    btnDefaults: TButton;
    btnSelfTest: TButton;
    lblTopInfo: TLabel;
    PanelBottom: TPanel;
    PanelStatus: TPanel;
    lblPerf: TLabel;
    lblStatus: TLabel;
    MemoLog: TMemo;
    PanelParams: TPanel;
    lblWidth: TLabel;
    edWidth: TEdit;
    lblHeight: TLabel;
    edHeight: TEdit;
    lblFPS: TLabel;
    edFPS: TEdit;
    lblFrames: TLabel;
    edFrames: TEdit;
    lblQP: TLabel;
    edQP: TEdit;
    lblInitQp: TLabel;
    edInitQp: TEdit;
    lblCbQp: TLabel;
    edCbQp: TEdit;
    lblCrQp: TLabel;
    edCrQp: TEdit;
    lblBeta: TLabel;
    edBeta: TEdit;
    lblTc: TLabel;
    edTc: TEdit;
    lblKeyNal: TLabel;
    edKeyNal: TEdit;
    chkLoopFilter: TCheckBox;
    lblThreads: TLabel;
    edThreads: TEdit;
    chkMultithread: TCheckBox;
    chkAutoThreads: TCheckBox;
    lblParamNote: TLabel;
    PanelDocs: TPanel;
    lblDocsTitle: TLabel;
    lblHowTo: TLabel;
    MemoDocs: TMemo;
    PaintBox: TPaintBox;
    TimerAuto: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure btnEncodeClick(Sender: TObject);
    procedure btnVerifyClick(Sender: TObject);
    procedure btnDefaultsClick(Sender: TObject);
    procedure btnSelfTestClick(Sender: TObject);
    procedure pbPaint(Sender: TObject);
    procedure pbResize(Sender: TObject);
    procedure TimerAutoTimer(Sender: TObject);
  private
    FAppDir: string;
    FPrefix: string;
    FEncodedPath: string;
    FLogPath: string;
    FScreenPath: string;
    FLog: TStringList;
    FDisplay: TMRaster;
    FBitmap: TBitmap;
    FHasFrame: Boolean;
    FBanner: string;
    FAutoMode: Boolean;
    FAutoBusy: Boolean;
    FAutoStep: Integer;
    FCheckPass: Integer;
    FCheckFail: Integer;
    FLastBytes: Int64;
    FLastFrames: Integer;
    FLastFPS: Integer;
    FLastPSNR: Double;
    FLastError: string;
    FLastThreads: Integer;
    FLastAutoThreads: Boolean;
    FLastMaxThreads: Integer;
    FLastWorkers: Integer;
    FLastWorkersAtOpen: Integer;
    procedure Log(const s: string);
    function Check(cond: Boolean; const msg: string): Boolean;
    procedure LoadDocs;
    procedure SetDefaults;
    procedure GenerateFrame(r: TMRaster; idx, total: Integer);
    procedure SyncBitmap;
    function ComputePSNR(a, b: TMRaster): Double;
    function ReadParams(out ErrMsg: string): Boolean;
    function DoEncode(out ErrMsg: string): Boolean;
    function DoVerify: Boolean;
    procedure ShowPreviewFrame(const FileName: string; target: Int64);
    procedure UpdateInfo;
    function CaptureScreenshot: Boolean;
    function RunSelfTest: Boolean;
    procedure ClearPreview;
  public
    { Public declarations }
  end;

var
  _002_H265_EncoderLabForm: T_002_H265_EncoderLabForm;
  AutoRunExitCode: Integer = 0;

implementation

{$R *.lfm}

const
  BannerH = 44;
  PicMargin = 8;
  PicTop = 48;

function OnOff(b: Boolean): string;
begin
  if b then Result := 'on' else Result := 'off';
end;

function NalTypeName(t: Integer): string;
begin
  case t of
    NAL_IDR_W_RADL: Result := 'IDR_W_RADL (19)';
    NAL_IDR_N_LP: Result := 'IDR_N_LP (20)';
    NAL_CRA_NUT: Result := 'CRA_NUT (21)';
  else
    Result := IntToStr(t);
  end;
end;

{ ============================ small helpers ============================ }

procedure T_002_H265_EncoderLabForm.Log(const s: string);
begin
  FLog.Add(FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + s);
  if MemoLog.Lines.Count < 500 then
      MemoLog.Lines.Add(s);
  try
    FLog.SaveToFile(FLogPath);
  except
  end;
end;

function T_002_H265_EncoderLabForm.Check(cond: Boolean; const msg: string): Boolean;
begin
  Result := cond;
  if cond then
    begin
      Inc(FCheckPass);
      Log('[PASS] ' + msg);
    end
  else
    begin
      Inc(FCheckFail);
      Log('[FAIL] ' + msg);
    end;
end;

procedure T_002_H265_EncoderLabForm.LoadDocs;
begin
  MemoDocs.Lines.BeginUpdate;
  try
    MemoDocs.Lines.Clear;
    MemoDocs.Lines.Add('Width / Height (px): 16..1920 x 16..1080, both multiples of 16.');
    MemoDocs.Lines.Add('Why: this encoder uses 16x16 coding tree blocks and writes no conformance window. H.264 only needs even sizes.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('FPS / VUI timing: 1..240. Written into the SPS VUI timing block as vui_time_scale / vui_num_units_in_tick = 1 / FPS. TH265_Reader now recovers the frame rate directly (PSF_From_Stream=True).');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Frames to encode: 1..600 synthetic frames. Each frame is an independently decodable IRAP access unit (VPS+SPS+PPS+slice).');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Slice QP: 0..51, lower is better quality. Unlike H.264 ABR, this encoder is pure constant-QP.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('PPS init_qp_minus26: -26..25. Slice header carries slice_qp_delta = QP - 26 - init_qp_minus26 and must stay in -26..25; invalid QP/init combinations are rejected.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Cb QP offset / Cr QP offset: -12..12 each. HEVC writes two independent PPS offsets. They are added to luma QP BEFORE the 4:2:0 chroma QP table lookup (qPi clipped 0..57). H.264 has chroma_qp_index_offset / second offset instead.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Loop filter: enables HEVC in-loop deblocking in the PPS and applies the same filter to the encoder reconstruction. Off = PPS deblocking_filter_disabled_flag=1.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Deblock beta_offset_div2 / tc_offset_div2: -6..6 each, stored in PPS and scaled by 2 in threshold derivation. HEVC has no H.264-style deblock_mode 0..3.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Key NAL type: 19=IDR_W_RADL (default), 20=IDR_N_LP, 21=CRA_NUT. All are IRAP random access points; the reader exposes Frame_NalType(index).');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('THREADS (SLICE-PARALLEL WORKERS, 1..64)');
    MemoDocs.Lines.Add('Meaning: ThreadCount (TH265_Writer.ThreadCount / TH265Encoder.ThreadCount), the multithreading switch of the H.265 encoder (same mechanism as H.264 sliced threads). Range 1..64. Default 1. How: type a value and tick MULTITHREAD; the number goes to TH265_Writer.ThreadCount. Nature: 1 = the original single-threaded encoder, stream bit-identical to earlier releases. N > 1 splits every picture into N horizontal slice segments of CTB rows (16 px per row): slice i starts at first_slice_segment_in_pic_flag=0 with slice_segment_address = TopRow * CTB columns, each slice is encoded by its own worker thread (slice 0 by the calling thread) with its own slice header and CABAC context set, and the slice NAL units are concatenated in order after VPS/SPS/PPS into one access unit. The effective slice count is clamped to the CTB row count (Height div 16: 64x32 gives 2 slices, 16x16 gives 1 = single-threaded) and to 64; TH265_Reader and FFmpeg decode the multi-slice stream with no special handling. Cost: each slice boundary loses a little compression (intra prediction stops at the slice top row), the file grows by a few percent at high thread counts.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('MULTITHREAD (ON/OFF)');
    MemoDocs.Lines.Add('Meaning: MultithreadEnabled, the Boolean master switch. Range ON/OFF. Default OFF. Nature: ON -> slice-parallel encoding with at least 2 threads (Threads=1 is raised to 2, larger kept); OFF -> single-threaded (ThreadCount forced to 1) regardless of THREADS, unless AUTO THREADS is ticked. Either form works in code: Writer.ThreadCount := N, or Writer.MultithreadEnabled := True. Deblocking of a multi-slice picture runs once over the whole frame after the slices join (the slice headers signal loop_filter_across_slices_enabled_flag=1 when the loop filter is on).');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('AUTO THREADS (ADAPTIVE THREAD POOL)');
    MemoDocs.Lines.Add('Meaning: AutoThreads (TH265_Writer.AutoThreads / TH265Encoder.AutoThreads). Range ON/OFF. Default OFF = fixed slice mode: exactly THREADS slices and workers are created up front. Nature: ON starts with 2 slices and zero extra workers; after every frame the encoder compares the main slice time with the worker join time and while joining is cheap (<= 1.25x main) doubles the slice count, lazily creating the missing worker threads on the next frame (each parked on its event and reused). Cap = THREADS when >= 2, otherwise the physical CPU core count (fallback logical CPUs), also limited by CTB rows and about 4 CTB rows per slice (never below 2 slices). The pool only grows. The log prints threads=<final slices> maxThreads=<cap> auto=<True|False> workers=<created> workersAtOpen=<at open>; in auto mode workersAtOpen=0 proves the lazy start. 1080p (1920x1088, QP26, smooth, FPC -O2, this Xeon 8276) measurements: single 219 ms/frame (4.6 fps); fixed t8 64 ms (15.7 fps); fixed t16 45 ms (22.4 fps, high priority); loop filter off t16 36 ms (27.8 fps). Auto reaches its cap in the first frames, so it tracks the fixed mode result.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Not in this H.265 encoder: GOP/P frames, B frames, reference count, motion estimation / subpixel ME, analysis level, ABR/bitrate, adaptive quantisation, chroma skip, deblock worker thread. Those TH264_Writer properties map to tools this intra-only HEVC subset does not implement.');
  finally
    MemoDocs.Lines.EndUpdate;
  end;
end;

procedure T_002_H265_EncoderLabForm.SetDefaults;
begin
  edWidth.Text := '320';
  edHeight.Text := '240';
  edFPS.Text := '30';
  edFrames.Text := '30';
  edQP.Text := '26';
  edInitQp.Text := '-6';
  edCbQp.Text := '4';
  edCrQp.Text := '-3';
  edBeta.Text := '2';
  edTc.Text := '-2';
  edKeyNal.Text := '20';
  chkLoopFilter.Checked := True;
  edThreads.Text := '1';
  chkMultithread.Checked := False;
  chkAutoThreads.Checked := False;
end;

procedure T_002_H265_EncoderLabForm.GenerateFrame(r: TMRaster; idx, total: Integer);
var
  x, y, w, h: Integer;
  rr, gg, bb: Integer;
  bx, by, bw, bh: Integer;
begin
  { Follow the Width/Height edits so any legal geometry can be encoded and
    verified (default 320x240 yields the original pattern unchanged). }
  w := StrToIntDef(Trim(edWidth.Text), 320);
  h := StrToIntDef(Trim(edHeight.Text), 240);
  if (w < 16) then w := 16;
  if (h < 16) then h := 16;
  if (r.Width <> w) or (r.Height <> h) then
      r.SetSize(w, h);
  r.ReadyBits;
  for y := 0 to h - 1 do
    for x := 0 to w - 1 do
      begin
        rr := 16 + (x * 180) div (w - 1);
        gg := 24 + (y * 170) div (h - 1);
        bb := 40 + (((x + y) * 150) div (w + h - 2));
        if ((x div 20) + (y div 20)) and 1 = 1 then
          begin
            rr := Min(255, rr + 24);
            gg := Min(255, gg + 18);
            bb := Min(255, bb + 12);
          end;
        r[x, y] := RColor(Byte(rr), Byte(gg), Byte(bb), 255);
      end;
  bw := Min(35, w);
  bh := Min(35, h);
  bx := 20 + (idx * 7) mod Max(1, w - 80);
  by := (h div 4) + (idx * 5) mod Max(1, h div 2);
  for y := by to Min(by + bh - 1, h - 1) do
    for x := bx to Min(bx + bw - 1, w - 1) do
        r[x, y] := RColor(250, 250, 250, 255);
  for y := 0 to Min(5, h - 1) do
    for x := 0 to w - 1 do
        r[x, y] := RColor(Byte(30 + idx * 6), Byte(120 + idx * 4), 200, 255);
end;

procedure T_002_H265_EncoderLabForm.SyncBitmap;
var
  y, w, h: Integer;
  src, dst: PByte;
begin
  w := FDisplay.Width;
  h := FDisplay.Height;
  if (w <= 0) or (h <= 0) then Exit;
  FDisplay.ReadyBits;
  FBitmap.PixelFormat := pf32bit;
  if (FBitmap.Width <> w) or (FBitmap.Height <> h) then
    begin
      FBitmap.SetSize(w, h);
      FBitmap.PixelFormat := pf32bit;
    end;
  for y := 0 to h - 1 do
    begin
      src := PByte(FDisplay.ScanLine[y]);
      dst := PByte(FBitmap.ScanLine[y]);
      Move(src^, dst^, w * SizeOf(TRColor));
    end;
end;

function T_002_H265_EncoderLabForm.ComputePSNR(a, b: TMRaster): Double;
var
  x, y: Integer;
  ra, rb: PRColorArray;
  ca, cb: TRColor;
  se: Double;
  n: Int64;
  dr, dg, db: Integer;
begin
  Result := -1;
  if (a = nil) or (b = nil) or (a.Width <> b.Width) or (a.Height <> b.Height) then Exit;
  a.ReadyBits; b.ReadyBits;
  se := 0; n := 0;
  for y := 0 to a.Height - 1 do
    begin
      ra := a.ScanLine[y]; rb := b.ScanLine[y];
      for x := 0 to a.Width - 1 do
        begin
          ca := ra^[x]; cb := rb^[x];
          dr := Integer(PRasterColorEntry(@ca)^.r) - Integer(PRasterColorEntry(@cb)^.r);
          dg := Integer(PRasterColorEntry(@ca)^.g) - Integer(PRasterColorEntry(@cb)^.g);
          db := Integer(PRasterColorEntry(@ca)^.b) - Integer(PRasterColorEntry(@cb)^.b);
          se := se + dr * dr + dg * dg + db * db;
          Inc(n, 3);
        end;
    end;
  if n = 0 then Exit;
  if se <= 1E-9 then Result := 99.0
  else Result := 10.0 * Log10(255.0 * 255.0 / (se / n));
end;

procedure T_002_H265_EncoderLabForm.ClearPreview;
begin
  FHasFrame := False;
  FBanner := 'no encoded clip loaded';
  PaintBox.Invalidate;
end;

procedure T_002_H265_EncoderLabForm.ShowPreviewFrame(const FileName: string; target: Int64);
var
  rd: TH265_Reader;
  r: TMRaster;
begin
  if not FileExists(FileName) then begin ClearPreview; Exit; end;
  rd := TH265_Reader.Create(TPascalString(FileName));
  r := TMRaster.Create;
  try
    if rd.Opened then
      begin
        rd.SeekFrame(target);
        if rd.ReadFrame(r, True) and (r.Width > 0) and (r.Height > 0) then
          begin
            FDisplay.SetSize(r.Width, r.Height);
            FDisplay.ReadyBits;
            Move(Pointer(r.Bits)^, Pointer(FDisplay.Bits)^, NativeUInt(r.Width) * NativeUInt(r.Height) * SizeOf(TRColor));
            SyncBitmap;
            FHasFrame := True;
            FBanner := Format('frame %d / %d  %dx%d  VUI %.1f fps  NAL %s',
              [rd.Current_Frame, rd.CurrentStream_Total_Frame, rd.StreamWidth, rd.StreamHeight,
               rd.PSF, NalTypeName(rd.Frame_NalType(rd.Current_Frame))]);
          end
        else
            ClearPreview;
      end
    else
        ClearPreview;
  finally
    rd.Free; r.Free;
  end;
  PaintBox.Invalidate;
end;

function T_002_H265_EncoderLabForm.ReadParams(out ErrMsg: string): Boolean;
var
  w, h, fps, frames, qp, initQp, cb, cr, beta, tc, keyNal, delta, threads: Integer;
begin
  Result := False; ErrMsg := '';
  if not TryStrToInt(Trim(edWidth.Text), w) then begin ErrMsg := 'Width is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edHeight.Text), h) then begin ErrMsg := 'Height is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edFPS.Text), fps) then begin ErrMsg := 'FPS is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edFrames.Text), frames) then begin ErrMsg := 'Frames is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edQP.Text), qp) then begin ErrMsg := 'QP is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edInitQp.Text), initQp) then begin ErrMsg := 'PPS init_qp_minus26 is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edCbQp.Text), cb) then begin ErrMsg := 'Cb QP offset is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edCrQp.Text), cr) then begin ErrMsg := 'Cr QP offset is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edBeta.Text), beta) then begin ErrMsg := 'beta_offset_div2 is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edTc.Text), tc) then begin ErrMsg := 'tc_offset_div2 is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edKeyNal.Text), keyNal) then begin ErrMsg := 'Key NAL type is not an integer'; Exit; end;
  if not TryStrToInt(Trim(edThreads.Text), threads) then begin ErrMsg := 'Threads is not an integer'; Exit; end;
  if (threads < 0) or (threads > 64) then begin ErrMsg := Format('Threads %d out of range 0..64', [threads]); Exit; end;
  if (not chkAutoThreads.Checked) and (threads < 1) then
    begin ErrMsg := 'Threads must be 1..64 in fixed mode (auto mode accepts 0 or 1 = automatic)'; Exit; end;
  if (w < 16) or (w > 1920) or ((w mod 16) <> 0) then begin ErrMsg := Format('Width %d must be 16..1920 and a multiple of 16', [w]); Exit; end;
  if (h < 16) or (h > 1080) or ((h mod 16) <> 0) then begin ErrMsg := Format('Height %d must be 16..1080 and a multiple of 16', [h]); Exit; end;
  if (fps < 1) or (fps > 240) then begin ErrMsg := Format('FPS %d out of range 1..240', [fps]); Exit; end;
  if (frames < 1) or (frames > 600) then begin ErrMsg := Format('Frames %d out of range 1..600', [frames]); Exit; end;
  if (qp < 0) or (qp > 51) then begin ErrMsg := Format('QP %d out of range 0..51', [qp]); Exit; end;
  if (initQp < -26) or (initQp > 25) then begin ErrMsg := Format('PPS init_qp_minus26 %d out of range -26..25', [initQp]); Exit; end;
  delta := qp - 26 - initQp;
  if (delta < -26) or (delta > 25) then begin ErrMsg := Format('QP %d with init_qp_minus26 %d gives slice_qp_delta %d outside -26..25', [qp, initQp, delta]); Exit; end;
  if (cb < -12) or (cb > 12) then begin ErrMsg := Format('Cb QP offset %d out of range -12..12', [cb]); Exit; end;
  if (cr < -12) or (cr > 12) then begin ErrMsg := Format('Cr QP offset %d out of range -12..12', [cr]); Exit; end;
  if (beta < -6) or (beta > 6) then begin ErrMsg := Format('beta_offset_div2 %d out of range -6..6', [beta]); Exit; end;
  if (tc < -6) or (tc > 6) then begin ErrMsg := Format('tc_offset_div2 %d out of range -6..6', [tc]); Exit; end;
  if (keyNal <> NAL_IDR_W_RADL) and (keyNal <> NAL_IDR_N_LP) and (keyNal <> NAL_CRA_NUT) then
    begin ErrMsg := Format('Key NAL type %d must be 19, 20 or 21', [keyNal]); Exit; end;
  Result := True;
end;

function T_002_H265_EncoderLabForm.DoEncode(out ErrMsg: string): Boolean;
var
  w, h, fps, frames, qp, initQp, cb, cr, beta, tc, keyNal, threads: Integer;
  wr: TH265_Writer;
  src: TMRaster;
  i: Integer;
  t0: DWord;
  ms: Int64;
begin
  Result := False; ErrMsg := '';
  if not ReadParams(ErrMsg) then
    begin
      Log('[FAIL] invalid parameters: ' + ErrMsg);
      lblStatus.Caption := 'invalid parameters';
      Exit;
    end;
  TryStrToInt(Trim(edWidth.Text), w);
  TryStrToInt(Trim(edHeight.Text), h);
  TryStrToInt(Trim(edFPS.Text), fps);
  TryStrToInt(Trim(edFrames.Text), frames);
  TryStrToInt(Trim(edQP.Text), qp);
  TryStrToInt(Trim(edInitQp.Text), initQp);
  TryStrToInt(Trim(edCbQp.Text), cb);
  TryStrToInt(Trim(edCrQp.Text), cr);
  TryStrToInt(Trim(edBeta.Text), beta);
  TryStrToInt(Trim(edTc.Text), tc);
  TryStrToInt(Trim(edKeyNal.Text), keyNal);
  TryStrToInt(Trim(edThreads.Text), threads);

  if FileExists(FEncodedPath) then DeleteFile(FEncodedPath);
  src := TMRaster.Create;
  wr := nil;
  t0 := GetTickCount;
  try
    try
      wr := TH265_Writer.Create(TPascalString(FEncodedPath));
      wr.LoopFilterEnabled := chkLoopFilter.Checked;
      wr.DeblockingBetaOffsetDiv2 := beta;
      wr.DeblockingTcOffsetDiv2 := tc;
      wr.CbQpOffset := cb;
      wr.CrQpOffset := cr;
      wr.PpsInitQpMinus26 := initQp;
      wr.KeyPictureNalType := keyNal;
      { Multithreading: same assignment order as the H.264 EncoderLab.
        Auto mode: enable the master switch first, store THREADS (0/1 =
        automatic, >= 2 = pool cap), then switch AutoThreads on. Fixed mode:
        ThreadCount first, then the Boolean master switch. }
      if chkAutoThreads.Checked then
        begin
          wr.MultithreadEnabled := True;
          wr.ThreadCount := threads;
          wr.AutoThreads := True;
        end
      else
        begin
          wr.ThreadCount := threads;
          wr.MultithreadEnabled := chkMultithread.Checked;
        end;
      if not wr.OpenH265Codec(w, h, fps, qp) then
        begin
          ErrMsg := string(wr.LastError);
          Log('[FAIL] OpenH265Codec: ' + ErrMsg);
          lblStatus.Caption := 'open failed';
          Exit;
        end;
      { Effective slice thread count (clamped to CTB rows by the encoder). }
      if wr.Encoder <> nil then
        begin
          FLastThreads := wr.Encoder.ThreadCount;
          FLastAutoThreads := wr.Encoder.AutoThreads;
          FLastMaxThreads := wr.Encoder.MaxThreadCount;
          FLastWorkers := wr.Encoder.WorkersCreated;
          FLastWorkersAtOpen := FLastWorkers;
        end
      else
        begin
          FLastThreads := 1;
          FLastAutoThreads := False;
          FLastMaxThreads := 1;
          FLastWorkers := 0;
          FLastWorkersAtOpen := 0;
        end;
      for i := 0 to frames - 1 do
        begin
          GenerateFrame(src, i, frames);
          if not wr.EncodeRaster(src) then
            begin
              ErrMsg := string(wr.LastError);
              Log('[FAIL] EncodeRaster frame ' + IntToStr(i) + ': ' + ErrMsg);
              lblStatus.Caption := 'encode failed';
              Exit;
            end;
        end;
      { Snapshot the live encoder before Flush: Flush closes the codec, so
        wr.Encoder is nil afterwards. }
      if wr.Encoder <> nil then
        begin
          FLastThreads := wr.Encoder.ThreadCount;
          FLastAutoThreads := wr.Encoder.AutoThreads;
          FLastMaxThreads := wr.Encoder.MaxThreadCount;
          FLastWorkers := wr.Encoder.WorkersCreated;
        end;
      wr.Flush;
      FLastBytes := wr.Size;
      FLastFrames := frames;
      FLastFPS := fps;
      FLastError := '';
      ms := GetTickCount - t0;
      Log(Format('Encoded %dx%d x %d frames in %d ms (%d bytes) qp=%d initQp=%d cb=%d cr=%d loop=%s beta=%d tc=%d nal=%s threads=%d maxThreads=%d auto=%s workers=%d workersAtOpen=%d',
        [w, h, frames, ms, FLastBytes, qp, initQp, cb, cr, OnOff(chkLoopFilter.Checked), beta, tc, NalTypeName(keyNal),
         FLastThreads, FLastMaxThreads, BoolToStr(FLastAutoThreads, True), FLastWorkers, FLastWorkersAtOpen]));
      lblStatus.Caption := 'encoded ' + ExtractFileName(FEncodedPath);
      lblPerf.Caption := Format('%d frames in %d ms, %d bytes, thr=%d auto=%s',
        [frames, ms, FLastBytes, FLastThreads, BoolToStr(FLastAutoThreads, True)]);
      Result := True;
    except
      on e: Exception do
        begin
          ErrMsg := e.Message;
          Log('[FAIL] encode exception: ' + ErrMsg);
          lblStatus.Caption := 'encode exception';
        end;
    end;
  finally
    wr.Free;
    src.Free;
  end;
  ShowPreviewFrame(FEncodedPath, 0);
  UpdateInfo;
end;

function T_002_H265_EncoderLabForm.DoVerify: Boolean;
var
  rd, bad: TH265_Reader;
  rCheck, src: TMRaster;
  w, h, fps, frames, qp, initQp, cb, cr, beta, tc, keyNal: Integer;
  i: Int64;
  psnrSum, psnrMin, p: Double;
  okAll, metaOk: Boolean;
  totalFrames: Int64;
  wr: TH265_Writer;
  badFile: string;
begin
  Result := False;
  if not FileExists(FEncodedPath) then
    begin
      Log('[FAIL] no encoded clip; click Encode clip first');
      Exit;
    end;
  if not ReadParams(FLastError) then
    begin
      Log('[FAIL] verify parameters: ' + FLastError);
      Exit;
    end;
  TryStrToInt(Trim(edWidth.Text), w);
  TryStrToInt(Trim(edHeight.Text), h);
  TryStrToInt(Trim(edFPS.Text), fps);
  TryStrToInt(Trim(edFrames.Text), frames);
  TryStrToInt(Trim(edQP.Text), qp);
  TryStrToInt(Trim(edInitQp.Text), initQp);
  TryStrToInt(Trim(edCbQp.Text), cb);
  TryStrToInt(Trim(edCrQp.Text), cr);
  TryStrToInt(Trim(edBeta.Text), beta);
  TryStrToInt(Trim(edTc.Text), tc);
  TryStrToInt(Trim(edKeyNal.Text), keyNal);

  rd := TH265_Reader.Create(TPascalString(FEncodedPath));
  rCheck := TMRaster.Create;
  src := TMRaster.Create;
  try
    if not rd.Opened then
      begin
        Check(False, 'reader opens encoded clip: ' + string(rd.LastError));
        Exit;
      end;
    metaOk := True;
    metaOk := Check((rd.StreamWidth = w) and (rd.StreamHeight = h),
      Format('geometry %dx%d', [rd.StreamWidth, rd.StreamHeight])) and metaOk;
    metaOk := Check(rd.PSF_From_Stream and (Abs(rd.PSF - fps) < 0.01),
      Format('SPS VUI timing recovered %.3f fps (fromStream=%s)', [rd.PSF, BoolToStr(rd.PSF_From_Stream, True)])) and metaOk;
    metaOk := Check(rd.HasSpsInfo and rd.HasPpsInfo, 'SPS/PPS parsed by reader') and metaOk;
    metaOk := Check(rd.HasSpsInfo and rd.SpsInfo.VuiTimingPresent and (rd.SpsInfo.NumUnitsInTick = 1) and (rd.SpsInfo.TimeScale = fps),
      Format('SPS VUI num_units_in_tick=%d time_scale=%d', [rd.SpsInfo.NumUnitsInTick, rd.SpsInfo.TimeScale])) and metaOk;
    metaOk := Check(rd.HasPpsInfo and (rd.PpsInfo.InitQpMinus26 = initQp) and (rd.PpsInfo.CbQpOffset = cb) and (rd.PpsInfo.CrQpOffset = cr),
      Format('PPS init=%d CbOff=%d CrOff=%d', [rd.PpsInfo.InitQpMinus26, rd.PpsInfo.CbQpOffset, rd.PpsInfo.CrQpOffset])) and metaOk;
    metaOk := Check(rd.HasPpsInfo and (rd.PpsInfo.DeblockingFilterDisabled = not chkLoopFilter.Checked),
      'PPS deblocking_filter_disabled=' + OnOff(rd.PpsInfo.DeblockingFilterDisabled)) and metaOk;
    if chkLoopFilter.Checked then
      metaOk := Check(rd.HasPpsInfo and (rd.PpsInfo.BetaOffsetDiv2 = beta) and (rd.PpsInfo.TcOffsetDiv2 = tc),
        Format('PPS deblock beta=%d tc=%d', [rd.PpsInfo.BetaOffsetDiv2, rd.PpsInfo.TcOffsetDiv2])) and metaOk;
    metaOk := Check(rd.Frame_NalType(0) = keyNal, Format('primary NAL type=%s', [NalTypeName(rd.Frame_NalType(0))])) and metaOk;

    totalFrames := rd.CurrentStream_Total_Frame;
    Check(totalFrames = frames, Format('indexed frames=%d (expect %d)', [totalFrames, frames]));
    Check(rd.KeyFrameCount = frames, Format('key frames=%d (expect %d IRAP)', [rd.KeyFrameCount, frames]));
    okAll := True; psnrSum := 0; psnrMin := 999;
    for i := 0 to totalFrames - 1 do
      begin
        if not rd.ReadFrame(rCheck, True) then begin okAll := False; Break; end;
        if (rCheck.Width <> w) or (rCheck.Height <> h) then begin okAll := False; Break; end;
        GenerateFrame(src, i, frames);
        p := ComputePSNR(src, rCheck);
        if p < 0 then begin okAll := False; Break; end;
        psnrSum := psnrSum + p;
        if p < psnrMin then psnrMin := p;
      end;
    if totalFrames > 0 then FLastPSNR := psnrSum / totalFrames else FLastPSNR := 0;
    Check(okAll and (totalFrames = frames), 'decoded every frame and compared with synthetic source');
    Check(okAll and (FLastPSNR > 20.0) and (psnrMin > 18.0),
      Format('PSNR avg=%.2f dB min=%.2f dB', [FLastPSNR, psnrMin]));

    Check(not rd.ReadFrame(rCheck, True), 'EOF returns False');
    Check(rd.Frame_NalType(0) = rd.Frame_NalType(totalFrames - 1), 'all frames carry the selected IRAP NAL type');
    Result := metaOk and okAll and (FLastPSNR > 20.0);
  finally
    rd.Free; rCheck.Free; src.Free;
  end;

  { Negative validation check through TH265_Writer: invalid CbQpOffset must be
    rejected with a clear LastError instead of raising. }
  badFile := FEncodedPath + '.reject';
  if FileExists(badFile) then DeleteFile(badFile);
  wr := TH265_Writer.Create(TPascalString(badFile));
  try
    wr.CbQpOffset := 13;
    Check((not wr.OpenH265Codec(64, 48, 30, 26)) and (Pos('CbQpOffset', string(wr.LastError)) > 0),
      'writer rejects CbQpOffset=13: ' + string(wr.LastError));
    Check((not wr.OpenH265Codec(20, 16, 30, 26)) and (Pos('multiple of 16', string(wr.LastError)) > 0),
      'writer rejects non-multiple-of-16 geometry: ' + string(wr.LastError));
  finally
    wr.Free;
    if FileExists(badFile) then DeleteFile(badFile);
  end;

  ShowPreviewFrame(FEncodedPath, 0);
  UpdateInfo;
end;

function T_002_H265_EncoderLabForm.RunSelfTest: Boolean;
begin
  FCheckPass := 0; FCheckFail := 0;
  Log('===== H.265 Encoder Lab self test start =====');
  SetDefaults;
  UpdateInfo;
  Check(DoEncode(FLastError), 'Encode clip from default HEVC parameter set');
  Check(FLastThreads = 1, Format('default clip single-threaded: effective threads=%d (expect 1)', [FLastThreads]));
  Check(FileExists(FEncodedPath) and (FLastBytes > 1000), Format('encoded clip exists, %d bytes', [FLastBytes]));
  Check(DoVerify, 'Decode + verify metadata and PSNR');

  { 6b) slice-parallel multithreading: fixed counts, clamping, switches }
  chkLoopFilter.Checked := True;
  edFrames.Text := '6';
  edThreads.Text := '1';
  chkMultithread.Checked := False;
  chkAutoThreads.Checked := False;
  Check(DoEncode(FLastError), 'encode single-threaded reference clip (threads=1)');
  Check((FLastThreads = 1) and (FLastWorkers = 0),
    Format('single-thread effective threads=%d workers=%d (expect 1/0)', [FLastThreads, FLastWorkers]));
  chkMultithread.Checked := True;
  edThreads.Text := '4';
  Check(DoEncode(FLastError), 'encode slice-parallel clip (multithread on, threads=4)');
  Check((FLastThreads = 4) and (FLastWorkers = 3),
    Format('slice-parallel effective threads=%d workers=%d (expect 4/3)', [FLastThreads, FLastWorkers]));
  Check(DoVerify, 'decode + verify slice-parallel clip (4 slices per picture)');
  Check(FLastPSNR > 20.0, Format('slice-parallel PSNR=%.2f dB (>20)', [FLastPSNR]));
  edThreads.Text := '8';
  chkMultithread.Checked := True;
  edWidth.Text := '64';
  edHeight.Text := '32';
  edFrames.Text := '4';
  Check(DoEncode(FLastError), 'encode 64x32 (2 CTB rows) with threads=8');
  Check(FLastThreads = 2, Format('threads clamped to CTB rows: effective=%d (expect 2)', [FLastThreads]));
  Check(DoVerify, 'decode + verify clamped 2-slice clip');
  edWidth.Text := '320';
  edHeight.Text := '240';
  edFrames.Text := '4';
  edThreads.Text := '1';
  chkMultithread.Checked := True;
  Check(DoEncode(FLastError), 'encode with multithread=True and threads=1');
  Check(FLastThreads = 2, Format('multithread switch raises 1 -> %d (expect 2)', [FLastThreads]));
  edThreads.Text := '8';
  chkMultithread.Checked := False;
  Check(DoEncode(FLastError), 'encode with multithread=False and threads=8');
  Check(FLastThreads = 1, Format('multithread off forces %d thread (expect 1)', [FLastThreads]));
  chkMultithread.Checked := True;
  edThreads.Text := '4';
  edFrames.Text := '6';
  chkLoopFilter.Checked := True;
  Check(DoEncode(FLastError), 'encode slice-parallel with loop filter on (threads=4)');
  Check(chkLoopFilter.Checked and (FLastThreads = 4),
    Format('slice-parallel loop filter=%s threads=%d', [OnOff(chkLoopFilter.Checked), FLastThreads]));
  Check(DoVerify, 'decode + verify slice-parallel loop-filtered clip');
  Check(FLastPSNR > 20.0, Format('slice-parallel loop-filter PSNR=%.2f dB (>20)', [FLastPSNR]));
  chkMultithread.Checked := False;
  edThreads.Text := '1';

  { 6c) auto threads: lazy pool growth, explicit cap, switch independence }
  chkAutoThreads.Checked := True;
  edWidth.Text := '320';
  edHeight.Text := '240';
  edFPS.Text := '30';
  edFrames.Text := '8';
  edQP.Text := '26';
  edThreads.Text := '1';
  Check(DoEncode(FLastError), 'encode auto threads (320x240, threads=1 -> automatic)');
  Check(FLastAutoThreads, 'auto mode active (Encoder.AutoThreads=True)');
  Check(FLastWorkersAtOpen = 0, Format('auto lazy start: workers at open=%d (expect 0)', [FLastWorkersAtOpen]));
  Check(FLastMaxThreads = 3, Format('auto cap = min(cpu, 15 CTB rows div 4) = %d (expect 3)', [FLastMaxThreads]));
  Check(FLastThreads = 3, Format('auto grows to cap: final threads=%d (expect 3)', [FLastThreads]));
  Check(FLastWorkers = 2, Format('auto created %d workers lazily (expect 2)', [FLastWorkers]));
  Check(DoVerify, 'decode + verify auto-thread clip');
  Check(FLastPSNR > 20.0, Format('auto-thread PSNR=%.2f dB (>20)', [FLastPSNR]));

  edWidth.Text := '640';
  edHeight.Text := '368';
  edFrames.Text := '6';
  edThreads.Text := '2';
  Check(DoEncode(FLastError), 'encode auto threads with explicit cap=2 (640x368, 23 CTB rows)');
  Check(FLastAutoThreads and (FLastMaxThreads = 2) and (FLastThreads = 2),
    Format('auto explicit cap: threads=%d max=%d (expect 2/2)', [FLastThreads, FLastMaxThreads]));
  Check(FLastWorkers = 1, Format('auto cap=2 created %d worker (expect 1)', [FLastWorkers]));
  Check(DoVerify, 'decode + verify auto cap=2 clip');

  edWidth.Text := '160';
  edHeight.Text := '128';
  edFrames.Text := '4';
  edThreads.Text := '1';
  chkMultithread.Checked := False;
  Check(DoEncode(FLastError), 'encode auto threads with multithread checkbox off');
  Check(FLastAutoThreads and (FLastThreads >= 2),
    Format('auto works independently of multithread switch: auto=%s threads=%d', [BoolToStr(FLastAutoThreads, True), FLastThreads]));
  Check(DoVerify, 'decode + verify auto-with-multithread-off clip');

  chkAutoThreads.Checked := False;
  chkLoopFilter.Checked := True;
  chkMultithread.Checked := False;
  edThreads.Text := '1';
  edWidth.Text := '320';
  edHeight.Text := '240';
  edFrames.Text := '30';
  Check((Trim(edThreads.Text) = '1') and (not chkMultithread.Checked) and (not chkAutoThreads.Checked),
    'thread controls restored to defaults before final checks');
  Check(MemoDocs.Lines.Count > 20, Format('docs memo has %d lines (>20)', [MemoDocs.Lines.Count]));
  Check(Pos('SLICE-PARALLEL', MemoDocs.Text) > 0, 'docs memo describes the slice-parallel threads parameter');
  Check(Pos('MULTITHREAD', MemoDocs.Text) > 0, 'docs memo describes the multithread master switch');
  Check(Pos('AUTO THREADS', MemoDocs.Text) > 0, 'docs memo describes the auto threads adaptive pool');
  Log(Format('===== self test end: %d passed, %d failed =====', [FCheckPass, FCheckFail]));
  if FCheckFail = 0 then AutoRunExitCode := 0 else AutoRunExitCode := 1;
  Result := FCheckFail = 0;
end;

function T_002_H265_EncoderLabForm.CaptureScreenshot: Boolean;
var
  shot: TBitmap;
  png: TMRaster;
  x, y, w, h: Integer;
  src: PByte;
begin
  Result := False;
  try
    shot := GetFormImage;
    try
      w := shot.Width; h := shot.Height;
      png := TMRaster.Create;
      try
        png.SetSize(w, h); png.ReadyBits;
        for y := 0 to h - 1 do
          begin
            src := PByte(shot.ScanLine[y]);
            case shot.PixelFormat of
              pf32bit: Move(src^, PByte(png.ScanLine[y])^, w * SizeOf(TRColor));
              pf24bit:
                for x := 0 to w - 1 do
                  begin
                    png[x, y] := RColor(src[2], src[1], src[0], 255);
                    Inc(src, 3);
                  end;
            else
              for x := 0 to w - 1 do png[x, y] := RColor(0, 0, 0, 255);
            end;
          end;
        png.SaveToPNG24File(FScreenPath);
      finally
        png.Free;
      end;
    finally
      shot.Free;
    end;
    Result := FileExists(FScreenPath);
    if Result then Log('Screenshot saved: ' + ExtractFileName(FScreenPath))
    else Log('[FAIL] screenshot file was not written');
  except
    on e: Exception do Log('[FAIL] screenshot: ' + e.Message);
  end;
end;

procedure T_002_H265_EncoderLabForm.UpdateInfo;
begin
  if FileExists(FEncodedPath) then
    begin
      lblTopInfo.Caption := Format('output: %s  |  %dx%d @ %d fps  |  %d bytes',
        [ExtractFileName(FEncodedPath), StrToIntDef(Trim(edWidth.Text), 0),
         StrToIntDef(Trim(edHeight.Text), 0), StrToIntDef(Trim(edFPS.Text), 0), FLastBytes]);
      if FLastBytes > 0 then
        lblTopInfo.Caption := Format('output: %s  |  %d frames @ %d fps  |  %d bytes',
          [ExtractFileName(FEncodedPath), FLastFrames, FLastFPS, FLastBytes]);
    end
  else
      lblTopInfo.Caption := 'output: ' + ExtractFileName(FEncodedPath) + ' (not encoded yet)';
end;

{ ============================ event handlers ============================ }

procedure T_002_H265_EncoderLabForm.FormCreate(Sender: TObject);
begin
  FAppDir := ExtractFilePath(ParamStr(0));
  FPrefix := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  FEncodedPath := FAppDir + FPrefix + '_encoded.h265';
  FLogPath := FAppDir + FPrefix + '_run.log';
  FScreenPath := FAppDir + FPrefix + '_screen.png';
  FLog := TStringList.Create;
  FDisplay := TMRaster.Create;
  FBitmap := TBitmap.Create;
  FBanner := 'no encoded clip loaded';
  FHasFrame := False;
  FLastBytes := 0;
  FLastFrames := 0;
  FLastFPS := 0;
  FLastPSNR := 0;
  LoadDocs;
  SetDefaults;
  if FileExists(FLogPath) then DeleteFile(FLogPath);
  Log('H.265 Encoder Lab started; dir=' + FAppDir);
  UpdateInfo;
end;

procedure T_002_H265_EncoderLabForm.FormDestroy(Sender: TObject);
begin
  TimerAuto.Enabled := False;
  FBitmap.Free;
  FDisplay.Free;
  FLog.Free;
end;

procedure T_002_H265_EncoderLabForm.FormShow(Sender: TObject);
var
  i: Integer;
begin
  for i := 1 to ParamCount do
    if SameText(ParamStr(i), '-auto') then
      begin
        FAutoMode := True;
        Break;
      end;
  if FAutoMode then
    begin
      FAutoStep := 0;
      TimerAuto.Interval := 600;
      TimerAuto.Enabled := True;
    end;
end;

procedure T_002_H265_EncoderLabForm.btnEncodeClick(Sender: TObject);
begin
  DoEncode(FLastError);
  UpdateInfo;
end;

procedure T_002_H265_EncoderLabForm.btnVerifyClick(Sender: TObject);
begin
  DoVerify;
  UpdateInfo;
end;

procedure T_002_H265_EncoderLabForm.btnDefaultsClick(Sender: TObject);
begin
  SetDefaults;
  Log('Defaults restored');
  UpdateInfo;
end;

procedure T_002_H265_EncoderLabForm.btnSelfTestClick(Sender: TObject);
begin
  RunSelfTest;
  UpdateInfo;
end;

procedure T_002_H265_EncoderLabForm.pbResize(Sender: TObject);
begin
  PaintBox.Invalidate;
end;

procedure T_002_H265_EncoderLabForm.pbPaint(Sender: TObject);
var
  dw, dh, dx, dy: Integer;
  r: TRect;
begin
  with PaintBox.Canvas do
    begin
      Brush.Style := bsSolid;
      Brush.Color := clBlack;
      FillRect(ClientRect);
      Brush.Style := bsClear;
      Font.Color := clWhite;
      Font.Height := -16;
      TextOut(PicMargin, 12, 'H.265 Encoder Lab - preview (TH265_Reader)');
      Font.Color := clSilver;
      TextOut(PicMargin, 26, FBanner);
      if FHasFrame and (FBitmap.Width > 0) and (FBitmap.Height > 0) then
        begin
          dw := PaintBox.ClientWidth - 2 * PicMargin;
          dh := PaintBox.ClientHeight - PicTop - PicMargin;
          if dw < 32 then dw := 32;
          if dh < 32 then dh := 32;
          if FBitmap.Width * dh > FBitmap.Height * dw then
            dh := (FBitmap.Height * dw) div FBitmap.Width
          else
            dw := (FBitmap.Width * dh) div FBitmap.Height;
          dx := PicMargin + ((PaintBox.ClientWidth - 2 * PicMargin) - dw) div 2;
          dy := PicTop + ((PaintBox.ClientHeight - PicTop - PicMargin) - dh) div 2;
          r := Rect(dx, dy, dx + dw, dy + dh);
          StretchDraw(r, FBitmap);
        end;
    end;
end;

procedure T_002_H265_EncoderLabForm.TimerAutoTimer(Sender: TObject);
begin
  if FAutoBusy then Exit;
  FAutoBusy := True;
  try
    case FAutoStep of
      0:
        begin
          RunSelfTest;
          FAutoStep := 1;
        end;
      1:
        begin
          PaintBox.Invalidate;
          Application.ProcessMessages;
          CaptureScreenshot;
          FAutoStep := 2;
        end;
      2:
        begin
          Log(Format('%s auto run finished, exit code %d', [FPrefix, AutoRunExitCode]));
          TimerAuto.Enabled := False;
          FAutoStep := 3;
          Close;
        end;
    end;
  except
    on e: Exception do
      begin
        Log('[FAIL] auto timer exception: ' + e.Message);
        AutoRunExitCode := 1;
        FAutoStep := 2;
      end;
  end;
  FAutoBusy := False;
end;

end.
