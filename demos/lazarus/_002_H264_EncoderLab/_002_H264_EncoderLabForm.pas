unit _002_H264_EncoderLabForm;

{ H.264 Encoder Lab - interacts with X:\h264\GW.h264.Writer.pas (TH264_Writer)
  and X:\h264\GW.h264.Reader.pas (TH264_Reader, used by "Decode + verify").

  The form is designed in the visual designer (.lfm); no control is created in
  code. Every file the demo writes lives next to the executable and uses the
  executable name as prefix:
    <exe>_encoded.h264  clip produced by "Encode clip" and the self test
    <exe>_run.log       log written by every run and auto mode
    <exe>_screen.png    screenshot captured in auto mode
  Run with "-auto" on the command line to execute the self test, capture the
  screenshot, close the form and return the result as the process exit code. }

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, Types, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  Z.Core, Z.PascalStrings, GW.MemoryRaster, Z.MemoryStream,
  GW.h264.Reader, GW.h264.Writer;

type
  TEncodeParams = record
    W, H, FPS, Frames, Gop, QP, ChromaOff: Integer;
    Analysis, SubME, RefFrames: Integer;
    AbrBitrate, AbrFrames: Integer;
    LoopFilter, FilterThread, AdaptiveQuant, IgnoreChroma: Boolean;
    Threads: Integer;
    Multithread: Boolean;
    AutoThreads: Boolean;
  end;

  T_002_H264_EncoderLabForm = class(TForm)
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
    lblGop: TLabel;
    edGop: TEdit;
    lblQP: TLabel;
    edQP: TEdit;
    lblChroma: TLabel;
    edChroma: TEdit;
    lblAnalysis: TLabel;
    edAnalysis: TEdit;
    lblSubME: TLabel;
    edSubME: TEdit;
    lblRef: TLabel;
    edRef: TEdit;
    lblAbrBitrate: TLabel;
    edAbrBitrate: TEdit;
    lblAbrFrames: TLabel;
    edAbrFrames: TEdit;
    chkLoopFilter: TCheckBox;
    chkFilterThread: TCheckBox;
    chkAdaptiveQuant: TCheckBox;
    chkIgnoreChroma: TCheckBox;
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
    FOutputPath: string;
    FLogPath: string;
    FScreenPath: string;
    FLog: TStringList;
    FSourceRaster: TMRaster;
    FDecodedRaster: TMRaster;
    FBitmapSrc: TBitmap;
    FBitmapDec: TBitmap;
    FHasSource: Boolean;
    FHasDecoded: Boolean;
    FAutoMode: Boolean;
    FAutoBusy: Boolean;
    FAutoStep: Integer;
    FCheckPass: Integer;
    FCheckFail: Integer;
    FLastFrames: Integer;
    FLastW: Integer;
    FLastH: Integer;
    FLastFPS: Integer;
    FLastGop: Integer;
    FLastQP: Integer;
    FLastChromaOff: Integer;
    FLastAnalysis: Integer;
    FLastSubME: Integer;
    FLastRef: Integer;
    FLastAbrBitrate: Integer;
    FLastAbrFrames: Integer;
    FLastLoopFilter: Boolean;
    FLastFilterThread: Boolean;
    FLastAdaptiveQuant: Boolean;
    FLastIgnoreChroma: Boolean;
    FLastThreads: Integer;
    FLastAutoThreads: Boolean;
    FLastMaxThreads: Integer;
    FLastWorkers: Integer;
    FLastWorkersAtOpen: Integer;
    FLastBytes: Int64;
    FLastMs: Int64;
    FLastKbps: Double;
    FLastDecFrames: Int64;
    FLastKeyFrames: Int64;
    FLastStreamW: Integer;
    FLastStreamH: Integer;
    FLastStreamPSF: Double;
    FLastPSNR: Double;
    FLastVerifyOk: Boolean;
    procedure Log(const s: string);
    function Check(cond: Boolean; const msg: string): Boolean;
    procedure LoadDocs;
    procedure SetDefaults;
    function CollectParams(out P: TEncodeParams; out ErrMsg: string): Boolean;
    procedure GenerateFrame(r: TMRaster; idx, total: Integer);
    procedure SyncBitmap(src: TMRaster; bmp: TBitmap);
    function ComputePSNR(a, b: TMRaster): Double;
    function DoEncode(out ErrMsg: string): Boolean;
    function DoVerify(out ErrMsg: string): Boolean;
    function RunSelfTest: Boolean;
    function CaptureScreenshot: Boolean;
  public
    { Public declarations }
  end;

var
  _002_H264_EncoderLabForm: T_002_H264_EncoderLabForm;
  AutoRunExitCode: Integer = 0;

implementation

{$R *.lfm}

const
  BannerH = 44;
  PicMargin = 8;
  PicTop = 48;

{ ============================ small helpers ============================ }

function OnOff(b: Boolean): string;
begin
  if b then
      Result := 'ON'
  else
      Result := 'OFF';
end;

function IntMulDiv(const numer, mul, denom: Integer): Integer;
begin
  if denom <= 0 then
      Result := 0
  else
      Result := (Int64(numer) * Int64(mul)) div Int64(denom);
end;

procedure T_002_H264_EncoderLabForm.Log(const s: string);
begin
  FLog.Add(FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + s);
  if MemoLog.Lines.Count < 500 then
      MemoLog.Lines.Add(s);
  try
    FLog.SaveToFile(FLogPath);
  except
    { Diagnostics must never break the UI; the in-memory list keeps the text. }
  end;
end;

function T_002_H264_EncoderLabForm.Check(cond: Boolean; const msg: string): Boolean;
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

function TryReadInt(ed: TEdit; const name: string; out v: Integer; out err: string): Boolean;
begin
  err := '';
  if not TryStrToInt(Trim(ed.Text), v) then
    begin
      err := name + ' must be an integer, got "' + Trim(ed.Text) + '"';
      Exit(False);
    end;
  Result := True;
end;

function RangeCheck(v, lo, hi: Integer; const name: string; out err: string): Boolean;
begin
  err := '';
  if (v < lo) or (v > hi) then
    begin
      err := Format('%s=%d is out of range %d..%d', [name, v, lo, hi]);
      Exit(False);
    end;
  Result := True;
end;

{ ============================ documentation memo ============================ }

procedure T_002_H264_EncoderLabForm.LoadDocs;
begin
  MemoDocs.Lines.Clear;
  MemoDocs.Lines.Add('PURPOSE');
  MemoDocs.Lines.Add('Encode synthetic frames with GW.h264.Writer (TH264_Writer) and try every encoder tuning knob without recompiling. The preview on the left shows the synthetic source; after Decode + verify it also shows the decoded last frame.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('HOW EACH VALUE IS CHANGED');
  MemoDocs.Lines.Add('All numbers are TEdit boxes: type a value and click "Encode clip" (or "Decode + verify" to re-check the last encoded clip). Checkboxes apply on the next Encode clip. "Defaults" restores the starting values. Out-of-range input is rejected with a message in the log; nothing is silently clamped by the demo (the encoder library itself clamps Chroma QP offset against QP as noted below).');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('WIDTH / HEIGHT (px)');
  MemoDocs.Lines.Add('Meaning: coded picture size. Range: Width 16..1920, Height 16..1080, both must be even (4:2:0 chroma) and W*H <= 2,000,000. Default 320 x 240. Nature: sizes that are not multiples of 16 are coded with cropping; the stream keeps the requested display size. Larger frames are much slower because this is a pure-Pascal encoder.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('FPS');
  MemoDocs.Lines.Add('Meaning: frame rate written into the SPS VUI timing block. Range 1..120. Default 30. Nature: metadata for the stream; the encoder here receives frames as fast as possible and the Reader reports the value back as PSF_From_Stream=True.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('FRAMES TO ENCODE');
  MemoDocs.Lines.Add('Meaning: number of deterministic synthetic frames generated and encoded. Range 1..600. Default 60. Nature: controls run time and the file size; the clip has exactly this many access units.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('GOP / IDR INTERVAL');
  MemoDocs.Lines.Add('Meaning: KeyFrameInterval; an IDR (key) frame is forced every N frames. Range 1..65535. Default 25. How: type a value; 1 means every frame is an IDR frame. Nature: the encoder can also turn a P frame into an I frame on scene change, so the key-frame count may be larger than ceil(frames/GOP).');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('QP');
  MemoDocs.Lines.Add('Meaning: luma quantiser, 0..51; lower = better quality and bigger file. Range 0..51. Default 26. Nature: constant-QP coding unless ABR is enabled. The library clamps to 0..51.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('CHROMA QP OFFSET');
  MemoDocs.Lines.Add('Meaning: ChromaQParamOffset added to QP when deriving the chroma quantiser. Range -12..12. Default 0. Nature: negative = finer chroma. The library clamps QP+offset into 0..51, so large offsets near QP 0 or 51 are reduced automatically.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('ANALYSIS LEVEL (motion estimation cost)');
  MemoDocs.Lines.Add('Meaning: AnalysisLevel, the macroblock match metric used by motion search. Range 0=none, 1=SAD, 2=SATD, 3=bit cost. Default 2. Nature: higher levels search more accurately but cost more CPU time.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('SUBPIXEL ME LEVEL');
  MemoDocs.Lines.Add('Meaning: SubpixelMELevel, 0=full-pixel search only, 1..4 = increasing quarter/half pixel refinement. Range 0..4. Default 3. Nature: when Ref frames > 1 the encoder forces at least 2.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('REF FRAMES');
  MemoDocs.Lines.Add('Meaning: NumReferenceFrames; how many previous frames a P slice may reference. Range 1..16. Default 1. Nature: more references can improve compression at the cost of memory and CPU.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('LOOP FILTER (IN-LOOP DEBLOCKING)');
  MemoDocs.Lines.Add('Meaning: LoopFilterEnabled; filters block edges inside the encode loop. Default: OFF in TH264_Writer (checkbox starts unchecked). Nature: reduces blocking artifacts and the decoder mirrors it. Forced ON when Filter thread is enabled.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('FILTER THREAD');
  MemoDocs.Lines.Add('Meaning: FilterThreadEnabled; runs the deblocking filter on its own worker thread (TDeblockThread) instead of the slice thread. Range ON/OFF. Default OFF. Nature: this only moves the loop filter to a separate thread. The general multithreading switch is THREADS / MULTITHREAD below. Enabling it forces Loop filter ON; the log prints the effective value. In slice-parallel mode (Threads > 1) this option is ignored: boundary strength and deblocking then run as one frame-wide post pass after the slice threads join.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('ADAPTIVE QUANTISATION');
  MemoDocs.Lines.Add('Meaning: AdaptiveQuant; per-macroblock QP adjustment. Default ON. Nature: usually improves subjective quality at the same QP.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('IGNORE CHROMA (LUMA ONLY)');
  MemoDocs.Lines.Add('Meaning: IgnoreChroma; skip chroma residual coding (luma-only macroblocks in a 4:2:0 stream layout). Default OFF. Nature: the file gets much smaller and colour is prediction-only; useful for debugging luma coding. Streams still decode to normal RGB frames.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('THREADS (SLICE-PARALLEL WORKERS, 1..64)');
  MemoDocs.Lines.Add('Meaning: ThreadCount, the multithreading switch of the encoder (x264-style sliced threads). Range 1..64. Default 1. How: type a value and make sure MULTITHREAD is checked; the number is then passed to TH264_Writer.ThreadCount. Nature: 1 = the original single-threaded encoder, output identical to earlier releases. N > 1 splits every picture into N horizontal slices of macroblock rows; slice i starts at first_mb_in_slice = TopRow * MB_Width, each slice is encoded by its own thread (slice 0 by the calling thread) with its own slice header, and the finished slice NAL units are concatenated in order into one access unit, so decoders and FFmpeg need no special handling. The effective slice count is clamped to the frame height in macroblocks (Height div 16 rows: a 32-pixel-high frame gives 2 slices at most) and to 64; the log reports the effective value. Cost: every slice boundary loses a little compression (no top/top-right prediction across slices), so the file grows by a few percent at high thread counts.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('MULTITHREAD (MASTER SWITCH)');
  MemoDocs.Lines.Add('Meaning: MultithreadEnabled, the Boolean switch for the same feature. Range ON/OFF. Default OFF. Nature: ON -> slice-parallel encoding with at least 2 threads (if THREADS is 1 it becomes 2, a larger number is kept); OFF -> single threaded (ThreadCount forced to 1) no matter what THREADS says, unless AUTO THREADS is checked (the auto switch then keeps the pool alive). In code both forms exist: Writer.ThreadCount := N, or Writer.MultithreadEnabled := True/False. Latency stays one frame (no GOP batching), and the decoder remains single-threaded.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('AUTO THREADS (ADAPTIVE THREAD POOL)');
  MemoDocs.Lines.Add('Meaning: AutoThreads (TH264_Writer.AutoThreads / TEncodingParameters.AutoThreads). Range ON/OFF. Default OFF = fixed slice mode: exactly THREADS slice workers are created up front. How: tick AUTO THREADS and leave THREADS at 1 for fully automatic sizing, or type N >= 2 as a hard upper limit on the pool. Nature: ON starts with only 2 slices and ZERO extra worker threads. After every frame the encoder compares the main slice time with the worker join time; while joining is cheap (<= 1.25x main) it doubles the slice count, lazily creates the missing worker threads on the next frame (each new worker is parked on its event and reused for every later frame), and stops at the cap = THREADS (if >= 2) or the physical CPU core count (fallback logical CPUs), also limited by frame MB rows and about 4 MB rows per slice. The pool only grows, never shrinks. The log prints mode=auto, threads=<final slices>, maxThreads=<cap>, workers=<extra threads created>, workersAtOpen=0 proving the lazy start; the banner shows thr<final> and auto. Fixed vs auto: fixed t8 gives the same steady-state 8 slices; auto reaches the same 8 gradually in the first frames, so it also works well when the best count is unknown. 2K (2560x1440, gop30 qp26) host measurements: fixed t1 3.3 fps, fixed t8 3.5 fps, auto cap=8 5.1 fps, bitstream decodes and verifies (PSNR 46.3 dB); 1080p: t1 5.7 fps, fixed t8 6.1 fps, auto cap=8 8.1 fps (host load varies +-30%, relative order stable).');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('ABR KBIT/S');
  MemoDocs.Lines.Add('Meaning: ABRBitrate, target average bitrate in kbit/s for the 2-pass rate controller. Range 0..100000; 0 = off. Default 0. Nature: requires ABR total frames > 0; if either is 0 the writer logs a status line and falls back to constant QP.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('ABR TOTAL FRAMES');
  MemoDocs.Lines.Add('Meaning: TotalFrames passed to SetStreamParams / rate control. Range 0..100000; 0 = off. Default 0. Nature: set it to the same number as "Frames to encode" to enable ABR together with a non-zero bitrate.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('NOT AVAILABLE IN THIS ENGINE');
  MemoDocs.Lines.Add('B-frames: Baseline profile only (IDR + P), OpenH264Codec bFrame argument is ignored and BFrameSupported=False. No CABAC, no 8x8 transform, no weighted prediction. Multiple slices exist only through THREADS/MULTITHREAD (slice-parallel mode); FMO slice groups are not available. The decoder is single-threaded.');
end;

procedure T_002_H264_EncoderLabForm.SetDefaults;
begin
  edWidth.Text := '320';
  edHeight.Text := '240';
  edFPS.Text := '30';
  edFrames.Text := '60';
  edGop.Text := '25';
  edQP.Text := '26';
  edChroma.Text := '0';
  edAnalysis.Text := '2';
  edSubME.Text := '3';
  edRef.Text := '1';
  edAbrBitrate.Text := '0';
  edAbrFrames.Text := '0';
  chkLoopFilter.Checked := False;
  chkFilterThread.Checked := False;
  chkAdaptiveQuant.Checked := True;
  chkIgnoreChroma.Checked := False;
  edThreads.Text := '1';
  chkMultithread.Checked := False;
  chkAutoThreads.Checked := False;
end;

function T_002_H264_EncoderLabForm.CollectParams(out P: TEncodeParams; out ErrMsg: string): Boolean;
begin
  Result := False;
  ErrMsg := '';
  if not TryReadInt(edWidth, 'Width', P.W, ErrMsg) then Exit;
  if not TryReadInt(edHeight, 'Height', P.H, ErrMsg) then Exit;
  if not TryReadInt(edFPS, 'FPS', P.FPS, ErrMsg) then Exit;
  if not TryReadInt(edFrames, 'Frames', P.Frames, ErrMsg) then Exit;
  if not TryReadInt(edGop, 'GOP', P.Gop, ErrMsg) then Exit;
  if not TryReadInt(edQP, 'QP', P.QP, ErrMsg) then Exit;
  if not TryReadInt(edChroma, 'Chroma QP offset', P.ChromaOff, ErrMsg) then Exit;
  if not TryReadInt(edAnalysis, 'Analysis', P.Analysis, ErrMsg) then Exit;
  if not TryReadInt(edSubME, 'Subpixel ME', P.SubME, ErrMsg) then Exit;
  if not TryReadInt(edRef, 'Ref frames', P.RefFrames, ErrMsg) then Exit;
  if not TryReadInt(edAbrBitrate, 'ABR bitrate', P.AbrBitrate, ErrMsg) then Exit;
  if not TryReadInt(edAbrFrames, 'ABR total frames', P.AbrFrames, ErrMsg) then Exit;
  if not TryReadInt(edThreads, 'Threads', P.Threads, ErrMsg) then Exit;

  if not RangeCheck(P.W, 16, 1920, 'Width', ErrMsg) then Exit;
  if not RangeCheck(P.H, 16, 1080, 'Height', ErrMsg) then Exit;
  if ((P.W and 1) <> 0) or ((P.H and 1) <> 0) then
    begin
      ErrMsg := Format('Width/Height must be even for 4:2:0, got %dx%d', [P.W, P.H]);
      Exit;
    end;
  if Int64(P.W) * Int64(P.H) > 2000000 then
    begin
      ErrMsg := Format('Width*Height=%d exceeds the demo limit 2,000,000', [P.W * P.H]);
      Exit;
    end;
  if not RangeCheck(P.FPS, 1, 120, 'FPS', ErrMsg) then Exit;
  if not RangeCheck(P.Frames, 1, 600, 'Frames', ErrMsg) then Exit;
  if not RangeCheck(P.Gop, 1, 65535, 'GOP', ErrMsg) then Exit;
  if not RangeCheck(P.QP, 0, 51, 'QP', ErrMsg) then Exit;
  if not RangeCheck(P.ChromaOff, -12, 12, 'Chroma QP offset', ErrMsg) then Exit;
  if not RangeCheck(P.Analysis, 0, 3, 'Analysis', ErrMsg) then Exit;
  if not RangeCheck(P.SubME, 0, 4, 'Subpixel ME', ErrMsg) then Exit;
  if not RangeCheck(P.RefFrames, 1, 16, 'Ref frames', ErrMsg) then Exit;
  if not RangeCheck(P.AbrBitrate, 0, 100000, 'ABR bitrate', ErrMsg) then Exit;
  if not RangeCheck(P.AbrFrames, 0, 100000, 'ABR total frames', ErrMsg) then Exit;
  if not RangeCheck(P.Threads, 0, 64, 'Threads', ErrMsg) then Exit;
  if (not chkAutoThreads.Checked) and (P.Threads < 1) then
    begin
      ErrMsg := 'Threads must be 1..64 in fixed mode (auto mode accepts 0 or 1 = automatic)';
      Exit;
    end;

  P.LoopFilter := chkLoopFilter.Checked;
  P.FilterThread := chkFilterThread.Checked;
  P.AdaptiveQuant := chkAdaptiveQuant.Checked;
  P.IgnoreChroma := chkIgnoreChroma.Checked;
  P.Multithread := chkMultithread.Checked;
  P.AutoThreads := chkAutoThreads.Checked;
  Result := True;
end;

{ Deterministic synthetic animation used as encoder input. Works for any even
  size from 16x16 up: gradient background, bouncing sun, scrolling column,
  bottom progress bar and a 12-bit frame index barcode when there is room. }
procedure T_002_H264_EncoderLabForm.GenerateFrame(r: TMRaster; idx, total: Integer);
var
  x, y, w, h, cx, cy, rad, dx, dy, barW, scanX, bitI, bx: Integer;
  barTop, barBot, rr, gg, bb: Integer;
begin
  w := r.Width;
  h := r.Height;
  if (w < 16) or (h < 16) then
      Exit;
  r.ReadyBits;
  cx := 8 + Round(Max(1, w - 16) * (0.5 + 0.5 * Sin(idx * 0.17)));
  cy := 8 + Round(Max(1, h - 20) * (0.5 + 0.5 * Sin(idx * 0.11 + 1.0)));
  if cx < 2 then cx := 2;
  if cy < 2 then cy := 2;
  rad := 6 + (idx mod 7);
  if rad > Max(2, (w div 4)) then
      rad := Max(2, w div 4);
  if rad > Max(2, (h div 4)) then
      rad := Max(2, h div 4);
  barW := IntMulDiv(idx + 1, w, Max(1, total));
  scanX := (idx * 6) mod w;
  barTop := Max(0, h - 14);
  barBot := Max(barTop + 1, h - 4);
  for y := 0 to h - 1 do
    for x := 0 to w - 1 do
      begin
        rr := 24 + IntMulDiv(x, 120, Max(1, w - 1));
        gg := 28 + IntMulDiv(y, 150, Max(1, h - 1));
        bb := 50 + ((idx * 3) and $3F);
        dx := x - cx;
        dy := y - cy;
        if dx * dx + dy * dy <= rad * rad then
          begin
            rr := 250;
            gg := 205 - ((x * 30) div Max(1, w));
            bb := 50;
          end
        else if Abs(x - scanX) <= 2 then
          begin
            rr := Min(255, rr + 90);
            gg := Min(255, gg + 90);
            bb := Min(255, bb + 90);
          end;
        if (y >= barTop) and (y < barBot) then
          begin
            if x < barW then
              begin
                rr := 70; gg := 220; bb := 110;
              end
            else
              begin
                rr := 30; gg := 34; bb := 40;
              end;
          end;
        if (h >= 48) and (y >= 8) and (y < 20) then
          for bitI := 0 to 11 do
            begin
              bx := 8 + bitI * 16;
              if (x >= bx) and (x < bx + 12) and (bx + 12 < w) and
                (((idx shr bitI) and 1) = 1) then
                begin
                  rr := 240; gg := 240; bb := 240;
                end;
            end;
        r[x, y] := RColor(rr, gg, bb, 255);
      end;
end;

procedure T_002_H264_EncoderLabForm.SyncBitmap(src: TMRaster; bmp: TBitmap);
var
  y, w, h: Integer;
  s, d: PByte;
begin
  w := src.Width;
  h := src.Height;
  if (w <= 0) or (h <= 0) then
      Exit;
  src.ReadyBits;
  bmp.PixelFormat := pf32bit;
  if (bmp.Width <> w) or (bmp.Height <> h) then
    begin
      bmp.SetSize(w, h);
      bmp.PixelFormat := pf32bit;
    end;
  for y := 0 to h - 1 do
    begin
      s := PByte(src.ScanLine[y]);
      d := PByte(bmp.ScanLine[y]);
      Move(s^, d^, w * SizeOf(TRColor));
    end;
end;

function T_002_H264_EncoderLabForm.ComputePSNR(a, b: TMRaster): Double;
var
  x, y: Integer;
  ra, rb: PRColorArray;
  ca, cb: TRColor;
  se: Double;
  n: Int64;
  dr, dg, db: Integer;
begin
  Result := -1;
  if (a = nil) or (b = nil) or (a.Width <> b.Width) or (a.Height <> b.Height) then
      Exit;
  a.ReadyBits;
  b.ReadyBits;
  se := 0;
  n := 0;
  for y := 0 to a.Height - 1 do
    begin
      ra := a.ScanLine[y];
      rb := b.ScanLine[y];
      for x := 0 to a.Width - 1 do
        begin
          ca := ra^[x];
          cb := rb^[x];
          dr := Integer(PRasterColorEntry(@ca)^.r) - Integer(PRasterColorEntry(@cb)^.r);
          dg := Integer(PRasterColorEntry(@ca)^.g) - Integer(PRasterColorEntry(@cb)^.g);
          db := Integer(PRasterColorEntry(@ca)^.b) - Integer(PRasterColorEntry(@cb)^.b);
          se := se + dr * dr + dg * dg + db * db;
          Inc(n, 3);
        end;
    end;
  if se <= 0 then
      Result := 99.0
  else
      Result := 10 * Log10(255 * 255 / (se / n));
end;

{ ============================ encode / verify ============================ }

function T_002_H264_EncoderLabForm.DoEncode(out ErrMsg: string): Boolean;
var
  P: TEncodeParams;
  writer: TH264_Writer;
  i: Integer;
  t0: QWord;
begin
  Result := False;
  ErrMsg := '';
  if not CollectParams(P, ErrMsg) then
    begin
      Log('[REJECT] ' + ErrMsg);
      lblStatus.Caption := 'invalid parameters';
      Exit;
    end;
  lblStatus.Caption := 'encoding...';
  lblPerf.Caption := '';
  FSourceRaster.SetSize(P.W, P.H);
  FSourceRaster.ReadyBits;
  FHasDecoded := False;
  FLastVerifyOk := False;
  FLastDecFrames := 0;
  FLastKeyFrames := 0;
  FLastPSNR := -1;
  t0 := GetTickCount64;
  writer := TH264_Writer.Create(TPascalString(FOutputPath));
  try
    { Assign every tuning property before OpenH264Codec; the writer snapshots
      them into TEncodingParameters when the codec opens. }
    writer.Gop := P.Gop;
    writer.QParam := P.QP;
    writer.AnalysisLevel := P.Analysis;
    writer.SubpixelMELevel := P.SubME;
    writer.NumReferenceFrames := P.RefFrames;
    writer.LoopFilterEnabled := P.LoopFilter;
    writer.FilterThreadEnabled := P.FilterThread;
    writer.AdaptiveQuant := P.AdaptiveQuant;
    writer.IgnoreChroma := P.IgnoreChroma;
    writer.ChromaQParamOffset := P.ChromaOff;
    writer.ABRBitrate := P.AbrBitrate;
    writer.TotalFrames := P.AbrFrames;
    { Multithreading switch: integer ThreadCount first, then the Boolean
      master switch. Multithread=False forces 1 thread; True raises a
      ThreadCount below 2 to 2. }
    { Order matters inside TH264_Writer: MultithreadEnabled=True raises a
      ThreadCount <= 1 to 2, and MultithreadEnabled=False clears AutoThreads and
      forces ThreadCount to 1. So in auto mode enable the master switch first,
      then store THREADS (0/1 = automatic, >= 2 = pool cap), then AutoThreads.
      Fixed mode keeps the original order. }
    if P.AutoThreads then
      begin
        writer.MultithreadEnabled := True;
        writer.ThreadCount := P.Threads;
        writer.AutoThreads := True;
      end
    else
      begin
        writer.ThreadCount := P.Threads;
        writer.MultithreadEnabled := P.Multithread;
      end;
    if not writer.OpenH264Codec(P.W, P.H, P.FPS, P.Gop, 0, P.QP) then
      begin
        ErrMsg := 'writer open failed: ' + string(writer.LastError);
        Log('[FAIL] ' + ErrMsg);
        lblStatus.Caption := 'encode failed';
        Exit;
      end;
    { Effective loop filter after FilterThreadEnabled may have forced it on. }
    FLastLoopFilter := writer.LoopFilterEnabled;
    { Effective slice thread count (clamped to the MB row count by the encoder). }
    if writer.Encoder <> nil then
      begin
        FLastThreads := writer.Encoder.ThreadCount;
        FLastAutoThreads := writer.Encoder.AutoThreads;
        FLastMaxThreads := writer.Encoder.MaxThreadCount;
        FLastWorkers := writer.Encoder.WorkersCreated;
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
    for i := 0 to P.Frames - 1 do
      begin
        GenerateFrame(FSourceRaster, i, P.Frames);
        if not writer.EncodeRaster(FSourceRaster) then
          begin
            ErrMsg := Format('encode failed at frame %d: %s', [i, string(writer.LastError)]);
            Log('[FAIL] ' + ErrMsg);
            lblStatus.Caption := 'encode failed';
            Exit;
          end;
      end;
    { Snapshot the live encoder before Flush: Flush closes the codec, so
      writer.Encoder is nil afterwards. }
    if writer.Encoder <> nil then
      begin
        FLastThreads := writer.Encoder.ThreadCount;
        FLastAutoThreads := writer.Encoder.AutoThreads;
        FLastMaxThreads := writer.Encoder.MaxThreadCount;
        FLastWorkers := writer.Encoder.WorkersCreated;
      end;
    writer.Flush;
    FLastFrames := writer.EncodeNum;
    FLastW := writer.LastWidth;
    FLastH := writer.LastHeight;
    FLastFPS := writer.LastPSF;
    FLastGop := P.Gop;
    FLastQP := P.QP;
    FLastChromaOff := P.ChromaOff;
    FLastAnalysis := P.Analysis;
    FLastSubME := P.SubME;
    FLastRef := P.RefFrames;
    FLastAbrBitrate := P.AbrBitrate;
    FLastAbrFrames := P.AbrFrames;
    FLastFilterThread := P.FilterThread;
    FLastAdaptiveQuant := P.AdaptiveQuant;
    FLastIgnoreChroma := P.IgnoreChroma;
    FLastBytes := writer.Size;
  finally
    writer.Free;
  end;
  FLastMs := Int64(GetTickCount64 - t0);
  if (FLastFrames > 0) and (FLastFPS > 0) then
      FLastKbps := (FLastBytes * 8.0) / (FLastFrames / FLastFPS) / 1000.0
  else
      FLastKbps := 0;
  { Keep the last generated frame on screen as the source preview. }
  FSourceRaster.SetSize(FLastW, FLastH);
  GenerateFrame(FSourceRaster, Max(0, FLastFrames - 1), Max(1, FLastFrames));
  FHasSource := True;
  lblTopInfo.Caption := Format('output: %s   %d frames   %.1f KB',
    [ExtractFileName(FOutputPath), FLastFrames, FLastBytes / 1024.0]);
  lblPerf.Caption := Format('%d ms   %.1f kbps', [FLastMs, FLastKbps]);
  lblStatus.Caption := Format('encoded %d frames -> %s', [FLastFrames, ExtractFileName(FOutputPath)]);
  Log(Format('Encoded %d frames %dx%d @%d fps gop=%d qp=%d chromaOff=%d analysis=%d subme=%d ref=%d loop=%s filterThread=%s aq=%s lumaOnly=%s threads=%d maxThreads=%d auto=%s workers=%d workersAtOpen=%d abr=%d kbit/s/%d frames -> %s (%d bytes, %d ms, %.1f kbps)',
    [FLastFrames, FLastW, FLastH, FLastFPS, FLastGop, FLastQP, FLastChromaOff,
     FLastAnalysis, FLastSubME, FLastRef, OnOff(FLastLoopFilter),
     OnOff(FLastFilterThread), OnOff(FLastAdaptiveQuant),
     OnOff(FLastIgnoreChroma), FLastThreads, FLastMaxThreads,
     BoolToStr(FLastAutoThreads, True), FLastWorkers, FLastWorkersAtOpen,
     FLastAbrBitrate, FLastAbrFrames,
     ExtractFileName(FOutputPath), FLastBytes, FLastMs, FLastKbps]));
  Result := True;
end;

function T_002_H264_EncoderLabForm.DoVerify(out ErrMsg: string): Boolean;
var
  rd: TH264_Reader;
  i: Int64;
  total, keySeen: Int64;
  psnr, minPsnr, sumPsnr: Double;
  nPsnr: Integer;
  rawOK: Boolean;
begin
  Result := False;
  ErrMsg := '';
  if not FileExists(FOutputPath) then
    begin
      ErrMsg := 'no encoded clip yet: click Encode clip first';
      Log('[FAIL] ' + ErrMsg);
      lblStatus.Caption := 'verify: no clip';
      Exit;
    end;
  if FLastFrames <= 0 then
    begin
      ErrMsg := 'no encode statistics in this session: click Encode clip first';
      Log('[FAIL] ' + ErrMsg);
      lblStatus.Caption := 'verify: no statistics';
      Exit;
    end;
  FSourceRaster.SetSize(FLastW, FLastH);
  FSourceRaster.ReadyBits;
  rd := TH264_Reader.Create(TPascalString(FOutputPath));
  try
    if not rd.Opened then
      begin
        ErrMsg := 'reader open failed: ' + string(rd.LastError);
        Log('[FAIL] ' + ErrMsg);
        lblStatus.Caption := 'verify: open failed';
        Exit;
      end;
    FLastStreamW := rd.StreamWidth;
    FLastStreamH := rd.StreamHeight;
    FLastStreamPSF := rd.PSF;
    total := rd.CurrentStream_Total_Frame;
    keySeen := 0;
    minPsnr := 1E9;
    sumPsnr := 0;
    nPsnr := 0;
    rawOK := True;
    for i := 0 to total - 1 do
      begin
        if not rd.ReadFrame(FDecodedRaster, True) then
          begin
            rawOK := False;
            ErrMsg := Format('decode failed at frame %d: %s', [i, string(rd.LastError)]);
            Log('[FAIL] ' + ErrMsg);
            Break;
          end;
        if rd.Frame_Is_KeyFrame(i) then
            Inc(keySeen);
        if (i = 0) or (i = total - 1) or ((i mod 10) = 0) then
          begin
            GenerateFrame(FSourceRaster, Integer(i), FLastFrames);
            if (FDecodedRaster.Width = FSourceRaster.Width) and
              (FDecodedRaster.Height = FSourceRaster.Height) then
              begin
                psnr := ComputePSNR(FSourceRaster, FDecodedRaster);
                if psnr < minPsnr then
                    minPsnr := psnr;
                sumPsnr := sumPsnr + psnr;
                Inc(nPsnr);
              end;
          end;
      end;
    if not rawOK then
      begin
        lblStatus.Caption := 'verify: decode failed';
        Exit;
      end;
    FLastDecFrames := total;
    FLastKeyFrames := keySeen;
    if nPsnr > 0 then
        FLastPSNR := minPsnr
    else
        FLastPSNR := -1;
    { Restore the source preview to the last frame, matching the decoded view. }
    GenerateFrame(FSourceRaster, Max(0, FLastFrames - 1), Max(1, FLastFrames));
    FHasDecoded := True;
    { Luma-only streams intentionally skip chroma residuals, so their RGB PSNR
      is naturally much lower than a normal 4:2:0 encode. Accept a lower bound
      for that mode only. }
    if FLastIgnoreChroma then
        FLastVerifyOk := (total = FLastFrames) and (keySeen >= 1) and (FLastPSNR > 8)
    else
        FLastVerifyOk := (total = FLastFrames) and (keySeen >= 1) and (FLastPSNR > 20);
    Log(Format('Verify: stream %dx%d @%.3f fps (VUI=%s), decoded %d/%d frames, key frames=%d, PSNR(min sample)=%.2f dB, loopFilter=%s chromaOff=%d -> %s',
      [rd.StreamWidth, rd.StreamHeight, rd.PSF, OnOff(rd.PSF_From_Stream),
       total, FLastFrames, keySeen, FLastPSNR, OnOff(FLastLoopFilter),
       FLastChromaOff, BoolToStr(FLastVerifyOk, True)]));
    if FLastVerifyOk then
        lblStatus.Caption := Format('verify OK: %d frames, %d key, PSNR %.2f dB',
          [total, keySeen, FLastPSNR])
    else
      begin
        ErrMsg := Format('verify mismatch: decoded %d/%d frames, keys=%d, PSNR=%.2f dB',
          [total, FLastFrames, keySeen, FLastPSNR]);
        lblStatus.Caption := 'verify FAILED';
      end;
    Result := FLastVerifyOk;
  finally
    rd.Free;
  end;
end;

{ ============================ self test / auto ============================ }

function T_002_H264_EncoderLabForm.RunSelfTest: Boolean;
var
  err: string;
  sizeNormal, sizeLuma: Int64;
  framesNormal: Int64;
begin
  FCheckPass := 0;
  FCheckFail := 0;
  Log('===== self test start =====');

  // 1) default parameters encode + decode
  SetDefaults;
  Check(DoEncode(err), 'encode with default parameters');
  Check(FileExists(FOutputPath), 'encoded file exists: ' + ExtractFileName(FOutputPath));
  Check(FLastFrames = 60, Format('default encode frames=%d (expect 60)', [FLastFrames]));
  Check((FLastW = 320) and (FLastH = 240), Format('default geometry %dx%d', [FLastW, FLastH]));
  Check(FLastBytes > 1000, Format('default file size=%d bytes (>1000)', [FLastBytes]));
  Check(DoVerify(err), 'decode + verify default clip');
  Check(FLastDecFrames = 60, Format('decoded frames=%d (expect 60)', [FLastDecFrames]));
  Check((FLastStreamW = 320) and (FLastStreamH = 240),
    Format('stream SPS geometry %dx%d', [FLastStreamW, FLastStreamH]));
  Check(Abs(FLastStreamPSF - 30) < 0.01, Format('stream PSF=%.3f (expect 30)', [FLastStreamPSF]));
  Check(FLastKeyFrames >= 3, Format('default GOP=25 key frames=%d (expect >=3)', [FLastKeyFrames]));
  Check(FLastPSNR > 20, Format('default PSNR=%.2f dB (>20)', [FLastPSNR]));

  // 2) custom parameter set including the filter thread switch
  edWidth.Text := '160';
  edHeight.Text := '128';
  edFPS.Text := '15';
  edFrames.Text := '12';
  edGop.Text := '6';
  edQP.Text := '34';
  edChroma.Text := '-4';
  edAnalysis.Text := '1';
  edSubME.Text := '2';
  edRef.Text := '2';
  edAbrBitrate.Text := '0';
  edAbrFrames.Text := '0';
  chkLoopFilter.Checked := True;
  chkFilterThread.Checked := True;
  chkAdaptiveQuant.Checked := False;
  chkIgnoreChroma.Checked := False;
  Check(DoEncode(err), 'encode with custom parameters (160x128, gop 6, filter thread on)');
  Check((FLastW = 160) and (FLastH = 128) and (FLastFrames = 12) and (FLastFPS = 15),
    Format('custom geometry/fps/frames = %dx%d @%d x%d', [FLastW, FLastH, FLastFPS, FLastFrames]));
  Check(FLastLoopFilter and FLastFilterThread, 'filter thread forces loop filter ON');
  Check(DoVerify(err), 'decode + verify custom clip');
  Check((FLastStreamW = 160) and (FLastStreamH = 128),
    Format('custom stream geometry %dx%d', [FLastStreamW, FLastStreamH]));
  Check(Abs(FLastStreamPSF - 15) < 0.01, Format('custom stream PSF=%.3f (expect 15)', [FLastStreamPSF]));
  Check(FLastDecFrames = 12, Format('custom decoded frames=%d (expect 12)', [FLastDecFrames]));
  Check(FLastKeyFrames >= 2, Format('custom gop=6 key frames=%d (expect >=2)', [FLastKeyFrames]));
  Check(FLastPSNR > 20, Format('custom PSNR=%.2f dB (>20)', [FLastPSNR]));

  // 3) FilterThreadEnabled with LoopFilterEnabled=False must still force it on
  chkLoopFilter.Checked := False;
  chkFilterThread.Checked := True;
  edWidth.Text := '64';
  edHeight.Text := '64';
  edFrames.Text := '4';
  edGop.Text := '4';
  edRef.Text := '1';
  edQP.Text := '26';
  edChroma.Text := '0';
  Check(DoEncode(err), 'encode 64x64 with filter thread checked and loop filter unchecked');
  Check(FLastLoopFilter, 'effective loop filter is ON when filter thread requested');
  Check(DoVerify(err), 'decode + verify filter-thread clip');
  Check(FLastDecFrames = 4, Format('filter-thread clip decoded frames=%d', [FLastDecFrames]));

  // 4) IgnoreChroma shrinks the file and still decodes
  chkFilterThread.Checked := False;
  chkLoopFilter.Checked := False;
  chkIgnoreChroma.Checked := False;
  edFrames.Text := '6';
  edGop.Text := '6';
  Check(DoEncode(err), 'encode baseline for chroma comparison');
  sizeNormal := FLastBytes;
  framesNormal := FLastDecFrames;
  chkIgnoreChroma.Checked := True;
  Check(DoEncode(err), 'encode luma-only (IgnoreChroma=True)');
  sizeLuma := FLastBytes;
  Check(sizeLuma < sizeNormal, Format('luma-only size %d < normal size %d', [sizeLuma, sizeNormal]));
  Check(DoVerify(err), 'decode + verify luma-only clip');
  Check(FLastDecFrames = 6, Format('luma-only clip decoded frames=%d (previous %d)', [FLastDecFrames, framesNormal]));
  chkIgnoreChroma.Checked := False;

  // 5) Chroma QP offset extreme (library clamps QP+offset to 0..51)
  edChroma.Text := '12';
  edQP.Text := '50';
  edFrames.Text := '3';
  edGop.Text := '3';
  Check(DoEncode(err), 'encode with QP=50, ChromaQParamOffset=12 (clamped internally)');
  Check(DoVerify(err), 'decode + verify clamped chroma-offset clip');
  Check(FLastDecFrames = 3, Format('clamped clip decoded frames=%d', [FLastDecFrames]));

  // 6) ABR rate control mode
  edWidth.Text := '160';
  edHeight.Text := '128';
  edQP.Text := '26';
  edChroma.Text := '0';
  edFrames.Text := '12';
  edGop.Text := '12';
  edAbrBitrate.Text := '300';
  edAbrFrames.Text := '12';
  Check(DoEncode(err), 'encode with ABR bitrate=300 kbit/s, total frames=12');
  Check(DoVerify(err), 'decode + verify ABR clip');
  Check(FLastDecFrames = 12, Format('ABR clip decoded frames=%d', [FLastDecFrames]));

  // 6b) slice-parallel multithreading: ThreadCount + MultithreadEnabled
  edWidth.Text := '320';
  edHeight.Text := '240';
  edFPS.Text := '30';
  edFrames.Text := '8';
  edGop.Text := '4';
  edQP.Text := '26';
  edChroma.Text := '0';
  edAbrBitrate.Text := '0';
  edAbrFrames.Text := '0';
  chkLoopFilter.Checked := False;
  chkFilterThread.Checked := False;
  chkIgnoreChroma.Checked := False;
  chkAdaptiveQuant.Checked := True;
  edThreads.Text := '1';
  chkMultithread.Checked := False;
  Check(DoEncode(err), 'encode single-threaded reference clip (threads=1)');
  Check(FLastThreads = 1, Format('single-thread effective threads=%d (expect 1)', [FLastThreads]));
  Check(DoVerify(err), 'decode + verify single-thread clip');
  Check(FLastVerifyOk and (FLastDecFrames = 8), Format('single-thread clip decoded frames=%d', [FLastDecFrames]));

  chkMultithread.Checked := True;
  edThreads.Text := '4';
  Check(DoEncode(err), 'encode slice-parallel clip (multithread on, threads=4)');
  Check(FLastThreads = 4, Format('slice-parallel effective threads=%d (expect 4)', [FLastThreads]));
  Check(DoVerify(err), 'decode + verify slice-parallel clip (4 slices per frame)');
  Check(FLastVerifyOk and (FLastDecFrames = 8), Format('slice-parallel clip decoded frames=%d', [FLastDecFrames]));
  Check(FLastPSNR > 20, Format('slice-parallel PSNR=%.2f dB (>20)', [FLastPSNR]));
  Check(FLastBytes > 1000, Format('slice-parallel clip size=%d bytes (>1000)', [FLastBytes]));

  // ThreadCount is clamped to the frame's macroblock row count
  edWidth.Text := '64';
  edHeight.Text := '32';
  edFrames.Text := '4';
  edGop.Text := '4';
  edThreads.Text := '8';
  Check(DoEncode(err), 'encode 64x32 (2 MB rows) with threads=8');
  Check(FLastThreads = 2, Format('threads clamped to MB rows: effective=%d (expect 2)', [FLastThreads]));
  Check(DoVerify(err), 'decode + verify clamped-thread clip');
  Check(FLastVerifyOk and (FLastDecFrames = 4), Format('clamped clip decoded frames=%d', [FLastDecFrames]));

  // MultithreadEnabled=True with ThreadCount=1 raises it to 2
  edWidth.Text := '160';
  edHeight.Text := '128';
  edThreads.Text := '1';
  Check(DoEncode(err), 'encode with multithread=True and threads=1');
  Check(FLastThreads = 2, Format('multithread switch raises 1 -> %d (expect 2)', [FLastThreads]));
  Check(DoVerify(err), 'decode + verify switch-raised clip');

  // MultithreadEnabled=False forces single thread even when ThreadCount=8
  edThreads.Text := '8';
  chkMultithread.Checked := False;
  Check(DoEncode(err), 'encode with multithread=False and threads=8');
  Check(FLastThreads = 1, Format('multithread off forces %d thread (expect 1)', [FLastThreads]));
  Check(DoVerify(err), 'decode + verify switch-off clip');

  // slice-parallel with the in-loop deblocking filter on
  chkMultithread.Checked := True;
  edThreads.Text := '4';
  chkLoopFilter.Checked := True;
  edFrames.Text := '6';
  edGop.Text := '3';
  Check(DoEncode(err), 'encode slice-parallel with loop filter on (threads=4)');
  Check(FLastLoopFilter and (FLastThreads = 4), Format('slice-parallel loop filter=%s threads=%d', [OnOff(FLastLoopFilter), FLastThreads]));
  Check(DoVerify(err), 'decode + verify slice-parallel loop-filtered clip');
  Check(FLastVerifyOk and (FLastDecFrames = 6), Format('slice-parallel loop-filter clip decoded frames=%d', [FLastDecFrames]));
  Check(FLastPSNR > 20, Format('slice-parallel loop-filter PSNR=%.2f dB (>20)', [FLastPSNR]));
  chkLoopFilter.Checked := False;
  chkMultithread.Checked := False;
  edThreads.Text := '1';

  // 6c) auto threads: lazy pool growth, explicit cap, switch independence
  chkAutoThreads.Checked := True;
  edWidth.Text := '320';
  edHeight.Text := '240';
  edFPS.Text := '30';
  edFrames.Text := '8';
  edGop.Text := '4';
  edQP.Text := '26';
  edThreads.Text := '1';
  Check(DoEncode(err), 'encode auto threads (320x240, threads=1 -> automatic)');
  Check(FLastAutoThreads, 'auto mode active (Encoder.AutoThreads=True)');
  Check(FLastWorkersAtOpen = 0, Format('auto lazy start: workers at open=%d (expect 0)', [FLastWorkersAtOpen]));
  Check(FLastMaxThreads = 3, Format('auto cap = min(cpu, 15 MB rows div 4) = %d (expect 3)', [FLastMaxThreads]));
  Check(FLastThreads = 3, Format('auto grows to cap: final threads=%d (expect 3)', [FLastThreads]));
  Check(FLastWorkers = 2, Format('auto created %d workers lazily (expect 2)', [FLastWorkers]));
  Check(DoVerify(err), 'decode + verify auto-thread clip');
  Check(FLastVerifyOk and (FLastDecFrames = 8), Format('auto-thread clip decoded frames=%d', [FLastDecFrames]));
  Check(FLastPSNR > 20, Format('auto-thread PSNR=%.2f dB (>20)', [FLastPSNR]));

  edWidth.Text := '640';
  edHeight.Text := '360';
  edFrames.Text := '6';
  edThreads.Text := '2';
  Check(DoEncode(err), 'encode auto threads with explicit cap=2 (640x360, 23 MB rows)');
  Check(FLastAutoThreads and (FLastMaxThreads = 2) and (FLastThreads = 2),
    Format('auto explicit cap: threads=%d max=%d (expect 2/2)', [FLastThreads, FLastMaxThreads]));
  Check(FLastWorkers = 1, Format('auto cap=2 created %d worker (expect 1)', [FLastWorkers]));
  Check(DoVerify(err), 'decode + verify auto cap=2 clip');
  Check(FLastVerifyOk and (FLastDecFrames = 6), Format('auto cap=2 clip decoded frames=%d', [FLastDecFrames]));

  edWidth.Text := '160';
  edHeight.Text := '128';
  edFrames.Text := '4';
  edThreads.Text := '1';
  chkMultithread.Checked := False;
  Check(DoEncode(err), 'encode auto threads with multithread checkbox off');
  Check(FLastAutoThreads and (FLastThreads >= 2),
    Format('auto works independently of multithread switch: auto=%s threads=%d', [BoolToStr(FLastAutoThreads, True), FLastThreads]));
  Check(DoVerify(err), 'decode + verify auto-with-multithread-off clip');

  chkAutoThreads.Checked := False;
  chkLoopFilter.Checked := False;
  chkMultithread.Checked := False;
  edThreads.Text := '1';
  edWidth.Text := '320';
  edHeight.Text := '240';
  edFrames.Text := '8';
  edGop.Text := '4';
  // 7) invalid parameter rejection
  edAbrBitrate.Text := '0';
  edAbrFrames.Text := '0';
  edWidth.Text := '319';
  Check(not DoEncode(err), 'odd Width=319 is rejected');
  Check(Pos('even', err) > 0, 'odd width error message mentions even: ' + err);
  edWidth.Text := '320';
  edQP.Text := 'not-a-number';
  Check(not DoEncode(err), 'non-numeric QP is rejected');
  Check(Pos('integer', err) > 0, 'non-numeric QP error message mentions integer: ' + err);

  // 8) UI controls: Defaults button, Encode button, Verify button, docs memo
  btnDefaultsClick(nil);
  Check((Trim(edWidth.Text) = '320') and (Trim(edQP.Text) = '26') and
    (Trim(edFrames.Text) = '60') and chkAdaptiveQuant.Checked and
    (not chkLoopFilter.Checked) and (not chkFilterThread.Checked) and
    (not chkIgnoreChroma.Checked) and (Trim(edThreads.Text) = '1') and
    (not chkMultithread.Checked) and (not chkAutoThreads.Checked),
    'Defaults button restores every control');
  btnEncodeClick(nil);
  Check(FileExists(FOutputPath) and (FLastFrames = 60), 'Encode button handler encodes 60 frames');
  btnVerifyClick(nil);
  Check(FLastVerifyOk and FHasDecoded, 'Verify button handler decodes and marks preview ready');
  Check(MemoDocs.Lines.Count > 20, Format('docs memo has %d lines (>20)', [MemoDocs.Lines.Count]));
  Check(Pos('FILTER THREAD', MemoDocs.Text) > 0, 'docs memo describes the filter thread switch');
  Check(Pos('SLICE-PARALLEL', MemoDocs.Text) > 0, 'docs memo describes the slice-parallel threads parameter');
  Check(Pos('MULTITHREAD', MemoDocs.Text) > 0, 'docs memo describes the multithread master switch');
  Check(Pos('AUTO THREADS', MemoDocs.Text) > 0, 'docs memo describes the auto threads adaptive pool');
  Check(Pos('ABR', MemoDocs.Text) > 0, 'docs memo describes ABR rate control');
  Check(Pos(ExtractFileName(FOutputPath), lblTopInfo.Caption) > 0, 'top info shows the output file name');

  Log(Format('===== self test end: %d passed, %d failed =====', [FCheckPass, FCheckFail]));
  Result := FCheckFail = 0;
end;

function T_002_H264_EncoderLabForm.CaptureScreenshot: Boolean;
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
      w := shot.Width;
      h := shot.Height;
      png := TMRaster.Create;
      try
        png.SetSize(w, h);
        png.ReadyBits;
        for y := 0 to h - 1 do
          begin
            src := PByte(shot.ScanLine[y]);
            case shot.PixelFormat of
              pf32bit:
                Move(src^, PByte(png.ScanLine[y])^, w * SizeOf(TRColor));
              pf24bit:
                for x := 0 to w - 1 do
                  begin
                    png[x, y] := RColor(src[2], src[1], src[0], 255);
                    Inc(src, 3);
                  end;
            else
                for x := 0 to w - 1 do
                    png[x, y] := RColor(0, 0, 0, 255);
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
    if Result then
        Log('Screenshot saved: ' + ExtractFileName(FScreenPath))
    else
        Log('[FAIL] screenshot file was not written');
  except
    on e: Exception do
        Log('[FAIL] screenshot: ' + e.Message);
  end;
end;

{ ============================ form events ============================ }

procedure T_002_H264_EncoderLabForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FAppDir := ExtractFilePath(ParamStr(0));
  FPrefix := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  FOutputPath := FAppDir + FPrefix + '_encoded.h264';
  FLogPath := FAppDir + FPrefix + '_run.log';
  FScreenPath := FAppDir + FPrefix + '_screen.png';

  FAutoMode := False;
  for i := 1 to ParamCount do
    if SameText(ParamStr(i), '-auto') or SameText(ParamStr(i), '--auto') then
        FAutoMode := True;
  FAutoStep := 0;
  FAutoBusy := False;
  AutoRunExitCode := 0;

  FLog := TStringList.Create;
  try
    FLog.SaveToFile(FLogPath);
  except
  end;
  FSourceRaster := TMRaster.Create;
  FDecodedRaster := TMRaster.Create;
  FBitmapSrc := TBitmap.Create;
  FBitmapDec := TBitmap.Create;
  FHasSource := False;
  FHasDecoded := False;
  FCheckPass := 0;
  FCheckFail := 0;
  FLastFrames := 0;
  FLastDecFrames := 0;
  FLastKeyFrames := 0;
  FLastPSNR := -1;
  FLastVerifyOk := False;
  FLastLoopFilter := False;
  FLastFilterThread := False;
  FLastThreads := 1;
  FLastAutoThreads := False;
  FLastMaxThreads := 1;
  FLastWorkers := 0;
  FLastWorkersAtOpen := 0;

  MemoLog.ReadOnly := True;
  TimerAuto.Enabled := False;
  LoadDocs;
  SetDefaults;
  lblTopInfo.Caption := 'output: ' + ExtractFileName(FOutputPath);
  Log(Format('%s started, auto=%s', [FPrefix, BoolToStr(FAutoMode, True)]));
end;

procedure T_002_H264_EncoderLabForm.FormDestroy(Sender: TObject);
begin
  TimerAuto.Enabled := False;
  FreeAndNil(FSourceRaster);
  FreeAndNil(FDecodedRaster);
  FreeAndNil(FBitmapSrc);
  FreeAndNil(FBitmapDec);
  FLog.Free;
end;

procedure T_002_H264_EncoderLabForm.FormShow(Sender: TObject);
begin
  if FAutoMode then
    begin
      FAutoStep := 0;
      TimerAuto.Enabled := True;
    end;
end;

procedure T_002_H264_EncoderLabForm.btnEncodeClick(Sender: TObject);
var
  err: string;
begin
  DoEncode(err);
  PaintBox.Invalidate;
end;

procedure T_002_H264_EncoderLabForm.btnVerifyClick(Sender: TObject);
var
  err: string;
begin
  if not DoVerify(err) then
    begin
      if err <> '' then
          Log('[FAIL] ' + err);
    end;
  PaintBox.Invalidate;
end;

procedure T_002_H264_EncoderLabForm.btnDefaultsClick(Sender: TObject);
begin
  SetDefaults;
  Log('Defaults restored');
end;

procedure T_002_H264_EncoderLabForm.btnSelfTestClick(Sender: TObject);
begin
  RunSelfTest;
  PaintBox.Invalidate;
end;

procedure T_002_H264_EncoderLabForm.pbResize(Sender: TObject);
begin
  PaintBox.Invalidate;
end;

{ Two-panel preview: left = synthetic source, right = decoded last frame from
  the last successful "Decode + verify". The banner on top shows the encode
  summary or a hint. }
procedure T_002_H264_EncoderLabForm.pbPaint(Sender: TObject);
var
  c: TCanvas;
  banner, leftR, rightR, dst: TRect;
  innerW, topY, boxW, boxH, halfW, gap: Integer;
  sc: Double;
  dw, dh, ox, oy: Integer;
  title: string;

  procedure DrawFitted(src: TMRaster; bmp: TBitmap; const box: TRect);
  begin
    SyncBitmap(src, bmp);
    boxW := box.Right - box.Left;
    boxH := box.Bottom - box.Top;
    if (src.Width <= 0) or (src.Height <= 0) or (boxW <= 2) or (boxH <= 2) then
        Exit;
    if src.Width <= boxW then
      begin
        dw := src.Width;
        dh := src.Height;
        if dh > boxH then
          begin
            sc := boxH / dh;
            dw := Max(1, Round(dw * sc));
            dh := boxH;
          end;
      end
    else
      begin
        sc := boxW / src.Width;
        dw := boxW;
        dh := Max(1, Round(src.Height * sc));
        if dh > boxH then
          begin
            sc := boxH / src.Height;
            dh := boxH;
            dw := Max(1, Round(src.Width * sc));
          end;
      end;
    ox := box.Left + (boxW - dw) div 2;
    oy := box.Top + (boxH - dh) div 2;
    dst := Rect(ox, oy, ox + dw, oy + dh);
    if (dw = src.Width) and (dh = src.Height) then
        c.Draw(ox, oy, bmp)
    else
        c.StretchDraw(dst, bmp);
  end;

begin
  c := PaintBox.Canvas;
  c.Brush.Style := bsSolid;
  c.Brush.Color := clBlack;
  c.FillRect(PaintBox.ClientRect);
  c.Font.Name := 'Segoe UI';
  c.Font.Height := -16;
  c.Font.Style := [];
  c.Font.Color := clWhite;

  banner := Rect(0, 0, PaintBox.Width, BannerH);
  c.Brush.Color := clBlack;
  c.FillRect(banner);
  c.Brush.Color := $303030;
  c.FillRect(Rect(0, BannerH - 1, PaintBox.Width, BannerH));
  c.Brush.Style := bsClear;
  if FLastFrames > 0 then
    begin
      title := Format('%df  %dx%d @%d  gop%d qp%d  thr%d  %.1fKB',
        [FLastFrames, FLastW, FLastH, FLastFPS, FLastGop, FLastQP,
         FLastThreads, FLastBytes / 1024.0]);
      if FLastAutoThreads then
          title := title + Format('  auto(%d/%d w%d)', [FLastThreads, FLastMaxThreads, FLastWorkers]);
      if FLastVerifyOk then
          title := title + Format('  PSNR %.1fdB', [FLastPSNR]);
    end
  else
      title := 'No clip yet: edit parameters and click Encode clip';
  c.TextRect(Rect(10, 0, PaintBox.Width - 10, BannerH), 10, 12, title);
  c.Brush.Style := bsSolid;

  gap := PicMargin;
  halfW := (PaintBox.Width - gap * 3) div 2;
  if halfW < 10 then
      halfW := 10;
  leftR := Rect(PicMargin, PicTop, PicMargin + halfW, PaintBox.Height - PicMargin);
  rightR := Rect(PicMargin * 2 + halfW, PicTop, PaintBox.Width - PicMargin, PaintBox.Height - PicMargin);

  { thin frames around both preview areas }
  c.Brush.Style := bsClear;
  c.Pen.Color := $505050;
  c.Rectangle(leftR);
  c.Rectangle(rightR);
  c.Pen.Style := psSolid;

  c.Font.Style := [fsBold];
  c.Font.Color := clSilver;
  c.TextOut(leftR.Left + 6, leftR.Top + 4, 'SOURCE (synthetic)');
  c.TextOut(rightR.Left + 6, rightR.Top + 4, 'DECODED');
  c.Font.Style := [];
  c.Font.Color := clWhite;
  innerW := leftR.Right - leftR.Left - 8;
  topY := leftR.Top + 26;
  boxW := innerW;
  boxH := leftR.Bottom - topY - 4;
  if FHasSource and (FSourceRaster.Width > 0) then
      DrawFitted(FSourceRaster, FBitmapSrc, Rect(leftR.Left + 4, topY, leftR.Right - 4, leftR.Bottom - 4));
  if FHasDecoded and (FDecodedRaster.Width > 0) then
      DrawFitted(FDecodedRaster, FBitmapDec, Rect(rightR.Left + 4, topY, rightR.Right - 4, rightR.Bottom - 4))
  else
    begin
      c.Brush.Style := bsClear;
      c.Font.Color := clSilver;
      c.TextRect(Rect(rightR.Left + 10, rightR.Top + 36, rightR.Right - 10, rightR.Bottom - 10),
        16, 24, 'No decoded frame yet. Click "Decode + verify" after an encode.');
      c.Brush.Style := bsSolid;
    end;
end;

procedure T_002_H264_EncoderLabForm.TimerAutoTimer(Sender: TObject);
begin
  if FAutoBusy then
      Exit;
  FAutoBusy := True;
  try
    case FAutoStep of
      0:
        begin
          RunSelfTest;
          if FCheckFail = 0 then
              AutoRunExitCode := 0
          else
              AutoRunExitCode := 1;
          PaintBox.Invalidate;
          Application.ProcessMessages;
          FAutoStep := 1;
        end;
      1:
        begin
          CaptureScreenshot;
          FAutoStep := 2;
        end;
      2:
        begin
          Log(Format('%s auto run finished, exit code %d', [FPrefix, AutoRunExitCode]));
          FAutoStep := 3;
          TimerAuto.Enabled := False;
          Close;
        end;
    end;
  except
    on e: Exception do
      begin
        Log('[FAIL] auto timer exception: ' + e.Message);
        AutoRunExitCode := 1;
        FAutoStep := 1;
      end;
  end;
  FAutoBusy := False;
end;

end.
