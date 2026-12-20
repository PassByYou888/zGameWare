unit _003_H265_DecoderLabForm;

{ H.265 Decoder Lab - Lazarus / FPC (LCL) demo for GW.h265.Reader (TH265_Reader).
  It demonstrates the HEVC decoding controls and stream inspector:
    - exact frame seek, ResetFit scaling, copy vs zero-copy ReadFrame
    - DecoderLoopFilterEnabled: skip HEVC in-loop deblocking for analysis
    - DecoderDeblockOverride + beta/tc offsets: override stream thresholds
    - parsed SPS/PPS fields (CTB/CU depth, VUI timing, PPS init QP, separate
      Cb/Cr chroma offsets, HEVC deblocking switches) and primary NAL type
  The form is designed in the visual designer (.lfm); no control is created in
  code. Files live next to the exe:
    <exe>_input.h265, <exe>_run.log, <exe>_screen.png
  "-auto" runs the self test, saves the screenshot and exits with 0/1. }

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, Types, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  Z.Core, Z.PascalStrings, GW.MemoryRaster, GW.h265.Params, GW.h265.Reader, GW.h265.Writer;

type
  T_003_H265_DecoderLabForm = class(TForm)
    PanelTop: TPanel;
    btnDecode: TButton;
    btnNext: TButton;
    btnPrev: TButton;
    btnGenerate: TButton;
    btnSelfTest: TButton;
    lblTopInfo: TLabel;
    PanelBottom: TPanel;
    PanelStatus: TPanel;
    lblPerf: TLabel;
    lblStatus: TLabel;
    MemoLog: TMemo;
    PanelParams: TPanel;
    lblInput: TLabel;
    lblFitW: TLabel;
    edFitW: TEdit;
    lblFitH: TLabel;
    edFitH: TEdit;
    lblSeekFrame: TLabel;
    edSeekFrame: TEdit;
    chkDecLoopFilter: TCheckBox;
    chkDeblockOverride: TCheckBox;
    lblBeta: TLabel;
    edBeta: TEdit;
    lblTc: TLabel;
    edTc: TEdit;
    chkCopy: TCheckBox;
    chkDecMultithread: TCheckBox;
    lblDecThreads: TLabel;
    edDecThreads: TEdit;
    lblInfoTitle: TLabel;
    MemoStreamInfo: TMemo;
    PanelDocs: TPanel;
    lblDocsTitle: TLabel;
    lblHowTo: TLabel;
    MemoDocs: TMemo;
    PaintBox: TPaintBox;
    TimerAuto: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure btnDecodeClick(Sender: TObject);
    procedure btnNextClick(Sender: TObject);
    procedure btnPrevClick(Sender: TObject);
    procedure btnGenerateClick(Sender: TObject);
    procedure btnSelfTestClick(Sender: TObject);
    procedure pbPaint(Sender: TObject);
    procedure pbResize(Sender: TObject);
    procedure TimerAutoTimer(Sender: TObject);
  private
    FAppDir: string;
    FPrefix: string;
    FInputPath: string;
    FLogPath: string;
    FScreenPath: string;
    FLog: TStringList;
    FReader: TH265_Reader;
    FTransient: TMRaster;
    FDisplay: TMRaster;
    FCompare: TMRaster;
    FBitmap: TBitmap;
    FHasFrame: Boolean;
    FShownFrame: Int64;
    FShownKey: Boolean;
    FShownViewW: Integer;
    FShownViewH: Integer;
    FShownNal: Integer;
    FShownCopy: Boolean;
    FShownThreads: Integer;
    FShownMultithread: Boolean;
    FLastDecodeMs: Int64;
    FLastBytes: Int64;
    FAutoMode: Boolean;
    FAutoBusy: Boolean;
    FAutoStep: Integer;
    FCheckPass: Integer;
    FCheckFail: Integer;
    procedure Log(const s: string);
    function Check(cond: Boolean; const msg: string): Boolean;
    procedure LoadDocs;
    procedure SetDefaults;
    procedure GenerateFrame(r: TMRaster; idx, total: Integer);
    procedure SyncBitmap;
    procedure CopyRaster(src, dst: TMRaster);
    function RastersDiffer(a, b: TMRaster): Boolean;
    function OpenStream(const FileName: string): Boolean;
    function EnsureReader: Boolean;
    function DecodeAt(target: Int64; out ErrMsg: string): Boolean;
    function DecodeFromEdits(out ErrMsg: string): Boolean;
    function StepBy(delta: Int64): Boolean;
    function GenerateSample: Boolean;
    procedure UpdateInfo;
    procedure ClearDisplay;
    function CaptureScreenshot: Boolean;
    function RunSelfTest: Boolean;
  public
    { Public declarations }
  end;

var
  _003_H265_DecoderLabForm: T_003_H265_DecoderLabForm;
  AutoRunExitCode: Integer = 0;

implementation

{$R *.lfm}

const
  BannerH = 44;
  PicMargin = 8;
  PicTop = 48;
  SampleW = 320;
  SampleH = 240;
  SampleFrames = 24;
  SampleFPS = 30;
  SampleQP = 26;

function OnOff(b: Boolean): string;
begin
  if b then Result := 'on' else Result := 'off';
end;

function NalTypeName(t: Integer): string;
begin
  case t of
    NAL_IDR_W_RADL: Result := 'IDR_W_RADL(19)';
    NAL_IDR_N_LP: Result := 'IDR_N_LP(20)';
    NAL_CRA_NUT: Result := 'CRA_NUT(21)';
  else
    Result := IntToStr(t);
  end;
end;

function ChromaFmtName(idc: Integer): string;
begin
  case idc of
    1: Result := '4:2:0';
    2: Result := '4:2:2';
    3: Result := '4:4:4';
  else
    Result := 'mono';
  end;
end;

{ ============================ small helpers ============================ }

procedure T_003_H265_DecoderLabForm.Log(const s: string);
begin
  FLog.Add(FormatDateTime('hh:nn:ss.zzz', Now) + ' ' + s);
  if MemoLog.Lines.Count < 500 then
      MemoLog.Lines.Add(s);
  try
    FLog.SaveToFile(FLogPath);
  except
  end;
end;

function T_003_H265_DecoderLabForm.Check(cond: Boolean; const msg: string): Boolean;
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

procedure T_003_H265_DecoderLabForm.LoadDocs;
begin
  MemoDocs.Lines.BeginUpdate;
  try
    MemoDocs.Lines.Clear;
    MemoDocs.Lines.Add('Fit width / height: 0 = native stream size. Non-zero values call TH265_Reader.ResetFit and keep the aspect ratio.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Seek frame index: 0..N-1. Decode frame calls SeekFrame, rebuilds the decoder state from the recorded VPS/SPS/PPS snapshot and decodes the target access unit.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Decoder loop filter: on = standard HEVC in-loop deblocking (when the slice/PPS enables it). Off = TH265Decoder.LoopFilterEnabled=False skips deblocking so you can see the unfiltered reconstruction. Unlike H.264 there is no deblock_mode 0..3; HEVC uses PPS on/off + beta_offset_div2 / tc_offset_div2.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Override stream beta/tc offsets: when checked, TH265Decoder.DeblockOverride=True replaces the slice/PPS beta_offset_div2 and tc_offset_div2 with the two edit values (-6..6). The filter on/off decision still follows the stream.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('Copy pixels: on = ReadFrame(..., True) makes an owned raster. Off = ReadFrame(..., False) returns a zero-copy view; the lab copies that transient view into its own display buffer before the next decode so repainting stays safe.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('HEVC inspector: shows parsed SPS geometry (CTB 16 = log2 4, CU 8..16, TU 4..16, 8-bit 4:2:0), SPS flags (SAO/AMP/PCM off in this subset), VUI timing (time_scale / num_units_in_tick), PPS fields (init_qp_minus26, separate Cb/Cr offsets, deblocking switches/offsets) and the primary slice NAL type (19/20/21).');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('DECODE THREADS / MULTI-THREAD DECODE');
    MemoDocs.Lines.Add('Meaning: DecoderThreadCount maps to TH265_Reader.DecoderThreadCount (1..64). Checkbox OFF forces single-threaded mode (threads = 1). Range: 1..64, clamped by the library; the demo rejects values outside 1..64 with a log message. Default in demo: ON with 8 threads; library default is 1 (single-threaded).');
    MemoDocs.Lines.Add('How to change: tick/untick Multi-thread decode, type the thread count, then click Decode frame / Next / Prev. The reader applies it from the next decoded picture (and rebuilds its pool on SeekFrame). The log line and status bar show threads=N and mt=ON/OFF.');
    MemoDocs.Lines.Add('Nature: this H.265 subset is intra-only, so every access unit is independent and N>1 decodes consecutive pictures in parallel batches on N independent decoder instances, handing them out in stream order. That scales even a single-slice 1080p stream (unlike slice-only threading). Within one picture TH265Decoder also supports slice-parallel decode and parallel deblocking; pool decoders run with ThreadCount=1 and the main decoder receives N for seeks and single-frame tails. Output is bit-identical to single-threaded in every mode. TH265Decoder exposes ThreadCount 1..64, MultithreadEnabled and WorkersCreated; diagnostics: DbgSliceMs / DbgDeblockMs / DbgExportMs.');
    MemoDocs.Lines.Add('');
    MemoDocs.Lines.Add('H.264-only decoder knobs that do not exist here: deblock_mode 0..3, Baseline-specific error concealment. HEVC-specific absent tools in this subset: SAO, tiles, WPP, dependent slice segments, weighted prediction.');
  finally
    MemoDocs.Lines.EndUpdate;
  end;
end;

procedure T_003_H265_DecoderLabForm.SetDefaults;
begin
  edFitW.Text := '0';
  edFitH.Text := '0';
  edSeekFrame.Text := '0';
  chkDecLoopFilter.Checked := True;
  chkDeblockOverride.Checked := False;
  edBeta.Text := '0';
  edTc.Text := '0';
  chkCopy.Checked := True;
  chkDecMultithread.Checked := True;
  edDecThreads.Text := '8';
end;

procedure T_003_H265_DecoderLabForm.GenerateFrame(r: TMRaster; idx, total: Integer);
var
  x, y, rr, gg, bb, bx, by: Integer;
begin
  if (r.Width <> SampleW) or (r.Height <> SampleH) then
      r.SetSize(SampleW, SampleH);
  r.ReadyBits;
  for y := 0 to SampleH - 1 do
    for x := 0 to SampleW - 1 do
      begin
        rr := 12 + (x * 200) div (SampleW - 1);
        gg := 30 + (y * 180) div (SampleH - 1);
        bb := 70 + (((x + y) * 140) div (SampleW + SampleH));
        if ((x div 16) + (y div 16)) and 1 = 1 then
          begin
            rr := Min(255, rr + 28);
            gg := Min(255, gg + 18);
            bb := Min(255, bb + 10);
          end;
        r[x, y] := RColor(Byte(rr), Byte(gg), Byte(bb), 255);
      end;
  bx := 18 + (idx * 11) mod 220;
  by := 44 + (idx * 7) mod 130;
  for y := by to Min(by + 40, SampleH - 1) do
    for x := bx to Min(bx + 40, SampleW - 1) do
        r[x, y] := RColor(245, 80, 60, 255);
  for y := 10 to 15 do
    for x := 10 to 90 do
        r[x, y] := RColor(Byte(30 + idx * 8), 220, 250, 255);
end;

procedure T_003_H265_DecoderLabForm.SyncBitmap;
var
  y, w, h: Integer;
  src, dst: PByte;
begin
  w := FDisplay.Width; h := FDisplay.Height;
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

procedure T_003_H265_DecoderLabForm.CopyRaster(src, dst: TMRaster);
begin
  dst.SetSize(src.Width, src.Height);
  dst.ReadyBits;
  Move(Pointer(src.Bits)^, Pointer(dst.Bits)^,
    NativeUInt(src.Width) * NativeUInt(src.Height) * SizeOf(TRColor));
end;

function T_003_H265_DecoderLabForm.RastersDiffer(a, b: TMRaster): Boolean;
var
  y, w: Integer;
  pa, pb: PByte;
begin
  Result := True;
  if (a = nil) or (b = nil) or (a.Width <> b.Width) or (a.Height <> b.Height) then Exit;
  a.ReadyBits; b.ReadyBits;
  w := a.Width * SizeOf(TRColor);
  for y := 0 to a.Height - 1 do
    begin
      pa := PByte(a.ScanLine[y]);
      pb := PByte(b.ScanLine[y]);
      if CompareByte(pa^, pb^, w) <> 0 then Exit;
    end;
  Result := False;
end;

procedure T_003_H265_DecoderLabForm.ClearDisplay;
begin
  FHasFrame := False;
  FShownFrame := -1;
  PaintBox.Invalidate;
end;

function T_003_H265_DecoderLabForm.OpenStream(const FileName: string): Boolean;
begin
  Result := False;
  if FReader <> nil then FreeAndNil(FReader);
  if not FileExists(FileName) then
    begin
      Log('[FAIL] input file not found: ' + ExtractFileName(FileName));
      lblInput.Caption := 'input: -';
      Exit;
    end;
  FReader := TH265_Reader.Create(TPascalString(FileName));
  if not FReader.Opened then
    begin
      Log('[FAIL] open ' + ExtractFileName(FileName) + ': ' + string(FReader.LastError));
      FreeAndNil(FReader);
      lblInput.Caption := 'input: -';
      Exit;
    end;
  lblInput.Caption := Format('input: %s  %dx%d  %d frames  %d keys',
    [ExtractFileName(FileName), FReader.StreamWidth, FReader.StreamHeight,
     FReader.CurrentStream_Total_Frame, FReader.KeyFrameCount]);
  Log(Format('Opened %s: %dx%d, %.3f fps (VUI=%s), %d frames, %d keys, NAL=%s',
    [ExtractFileName(FileName), FReader.StreamWidth, FReader.StreamHeight, FReader.PSF,
     BoolToStr(FReader.PSF_From_Stream, True), FReader.CurrentStream_Total_Frame,
     FReader.KeyFrameCount, NalTypeName(FReader.Frame_NalType(0))]));
  Result := True;
end;

function T_003_H265_DecoderLabForm.EnsureReader: Boolean;
begin
  if (FReader <> nil) and FReader.Opened then
      Result := True
  else
      Result := OpenStream(FInputPath);
end;

function T_003_H265_DecoderLabForm.DecodeAt(target: Int64; out ErrMsg: string): Boolean;
var
  fitW, fitH, beta, tc, threads: Integer;
  copyPix: Boolean;
  up, down: Integer;
  t0: DWord;
  okRead: Boolean;
begin
  Result := False; ErrMsg := '';
  if not EnsureReader then begin ErrMsg := 'no input stream'; Exit; end;
  if not TryStrToInt(Trim(edFitW.Text), fitW) or (fitW < 0) then begin ErrMsg := 'Fit width must be >= 0'; Exit; end;
  if not TryStrToInt(Trim(edFitH.Text), fitH) or (fitH < 0) then begin ErrMsg := 'Fit height must be >= 0'; Exit; end;
  if not TryStrToInt(Trim(edBeta.Text), beta) or (beta < -6) or (beta > 6) then begin ErrMsg := 'Override beta_offset_div2 must be in -6..6'; Exit; end;
  if not TryStrToInt(Trim(edTc.Text), tc) or (tc < -6) or (tc > 6) then begin ErrMsg := 'Override tc_offset_div2 must be in -6..6'; Exit; end;
  if not TryStrToInt(Trim(edDecThreads.Text), threads) or (threads < 1) or (threads > 64) then
    begin ErrMsg := 'Decode threads must be in 1..64'; Exit; end;
  copyPix := chkCopy.Checked;

  { Reader decoder options are copied into the fresh TH265Decoder created by
    SeekFrame, so assigning them before SeekFrame applies them together. }
  FReader.DecoderLoopFilterEnabled := chkDecLoopFilter.Checked;
  FReader.DecoderDeblockOverride := chkDeblockOverride.Checked;
  FReader.DecoderBetaOffsetDiv2 := beta;
  FReader.DecoderTcOffsetDiv2 := tc;
  if chkDecMultithread.Checked then
      FReader.DecoderThreadCount := threads
  else
      FReader.DecoderThreadCount := 1;
  FReader.ResetFit(fitW, fitH);

  t0 := GetTickCount;
  FReader.SeekFrame(target);
  okRead := FReader.ReadFrame(FTransient, copyPix);
  FLastDecodeMs := GetTickCount - t0;
  if (not okRead) or (FTransient.Width <= 0) or (FTransient.Height <= 0) then
    begin
      ErrMsg := 'ReadFrame failed at target ' + IntToStr(target) + ': ' + string(FReader.LastError);
      Log('[FAIL] ' + ErrMsg);
      lblStatus.Caption := 'decode failed';
      Exit;
    end;

  { Keep an owned copy for painting, even when ReadFrame(..., False) returned
    a zero-copy view; this makes repaint independent of reader lifetime. }
  CopyRaster(FTransient, FDisplay);
  SyncBitmap;
  FHasFrame := True;
  FShownFrame := FReader.Current_Frame;
  FShownKey := FReader.Frame_Is_KeyFrame(FShownFrame);
  FShownNal := FReader.Frame_NalType(FShownFrame);
  FShownViewW := FDisplay.Width;
  FShownViewH := FDisplay.Height;
  FShownCopy := copyPix;
  FShownThreads := FReader.DecoderThreadCount;
  FShownMultithread := FShownThreads > 1;
  lblStatus.Caption := Format('decoded frame %d (%s) in %d ms threads=%d mt=%s',
    [FShownFrame, NalTypeName(FShownNal), FLastDecodeMs, FShownThreads, OnOff(FShownMultithread)]);
  lblPerf.Caption := Format('%dx%d view, %d ms, copy=%s, loop=%s, threads=%d',
    [FShownViewW, FShownViewH, FLastDecodeMs, OnOff(FShownCopy),
     OnOff(chkDecLoopFilter.Checked), FShownThreads]);
  Log(Format('Decoded frame %d/%d (%s) t=%.3f s view=%dx%d stream=%dx%d loopFilter=%s copy=%s threads=%d mt=%s fit=%dx%d in %d ms',
    [FShownFrame, FReader.CurrentStream_Total_Frame, NalTypeName(FShownNal), FReader.Current,
     FShownViewW, FShownViewH, FReader.StreamWidth, FReader.StreamHeight,
     OnOff(chkDecLoopFilter.Checked), OnOff(copyPix), FShownThreads, OnOff(FShownMultithread),
     fitW, fitH, FLastDecodeMs]));
  UpdateInfo;
  PaintBox.Invalidate;
  Result := True;
end;

function T_003_H265_DecoderLabForm.DecodeFromEdits(out ErrMsg: string): Boolean;
var
  target: Int64;
  s: string;
begin
  s := Trim(edSeekFrame.Text);
  if (s = '') or (not TryStrToInt64(s, target)) then
    begin
      ErrMsg := 'Seek frame index must be an integer'; Result := False; Exit;
    end;
  Result := DecodeAt(target, ErrMsg);
end;

function T_003_H265_DecoderLabForm.StepBy(delta: Int64): Boolean;
var
  target: Int64;
  err: string;
begin
  Result := False;
  if not EnsureReader then Exit;
  if FHasFrame then target := FShownFrame + delta else target := 0;
  if target < 0 then target := 0;
  if target >= FReader.CurrentStream_Total_Frame then target := FReader.CurrentStream_Total_Frame - 1;
  if target < 0 then Exit;
  edSeekFrame.Text := IntToStr(target);
  Result := DecodeAt(target, err);
  if not Result then Log('[FAIL] step: ' + err);
end;

function T_003_H265_DecoderLabForm.GenerateSample: Boolean;
var
  wr: TH265_Writer;
  src: TMRaster;
  i: Integer;
  err: string;
  t0: DWord;
begin
  Result := False;
  if FileExists(FInputPath) then DeleteFile(FInputPath);
  src := TMRaster.Create;
  wr := nil;
  t0 := GetTickCount;
  try
    try
      wr := TH265_Writer.Create(TPascalString(FInputPath));
      wr.LoopFilterEnabled := True;
      wr.DeblockingBetaOffsetDiv2 := 2;
      wr.DeblockingTcOffsetDiv2 := -2;
      wr.CbQpOffset := 4;
      wr.CrQpOffset := -3;
      wr.PpsInitQpMinus26 := -6;
      wr.KeyPictureNalType := NAL_IDR_N_LP;
      if not wr.OpenH265Codec(SampleW, SampleH, SampleFPS, SampleQP) then
        begin
          Log('[FAIL] sample writer open: ' + string(wr.LastError));
          Exit;
        end;
      for i := 0 to SampleFrames - 1 do
        begin
          GenerateFrame(src, i, SampleFrames);
          if not wr.EncodeRaster(src) then
            begin
              Log('[FAIL] sample encode frame ' + IntToStr(i) + ': ' + string(wr.LastError));
              Exit;
            end;
        end;
      wr.Flush;
      FLastBytes := wr.Size;
      Log(Format('Sample generated: %dx%d x %d frames @%d fps, %d bytes, HEVC loop=on beta=2 tc=-2 cb=4 cr=-3 initQp=-6 NAL=IDR_N_LP, in %d ms',
        [SampleW, SampleH, SampleFrames, SampleFPS, FLastBytes, GetTickCount - t0]));
    except
      on e: Exception do
        begin
          Log('[FAIL] sample exception: ' + e.Message);
          Exit;
        end;
    end;
  finally
    wr.Free; src.Free;
  end;
  if not OpenStream(FInputPath) then Exit;
  Result := DecodeFromEdits(err);
  if not Result then Log('[FAIL] decode sample: ' + err);
end;

function T_003_H265_DecoderLabForm.RunSelfTest: Boolean;
var
  ok: Boolean;
  csOn, csOff, csOvr: Boolean;
  err: string;
  pSps, pPps: Boolean;
  rd: TH265_Reader;
begin
  FCheckPass := 0; FCheckFail := 0;
  Log('===== H.265 Decoder Lab self test start =====');
  SetDefaults;
  Check(GenerateSample, 'Generate rich HEVC sample and decode frame 0');
  Check(FileExists(FInputPath) and (FLastBytes > 1000), Format('sample exists, %d bytes', [FLastBytes]));

  { Reader metadata / inspector directly after reopening the generated sample. }
  rd := TH265_Reader.Create(TPascalString(FInputPath));
  try
    Check(rd.Opened, 'reader opens generated sample');
    pSps := rd.HasSpsInfo; pPps := rd.HasPpsInfo;
    Check(pSps and pPps, 'SPS and PPS parsed for inspector');
    Check(rd.PSF_From_Stream and (Abs(rd.PSF - SampleFPS) < 0.01),
      Format('VUI timing PSF=%.3f (fromStream=%s)', [rd.PSF, BoolToStr(rd.PSF_From_Stream, True)]));
    Check(pSps and rd.SpsInfo.VuiTimingPresent and (rd.SpsInfo.NumUnitsInTick = 1) and (rd.SpsInfo.TimeScale = SampleFPS),
      Format('SPS VUI 1/%d, CTB log2=%d, CU log2=%d..%d, chroma=%s %d/%d-bit',
        [rd.SpsInfo.TimeScale, rd.SpsInfo.Log2CtbSize, rd.SpsInfo.Log2MinCuSize,
         rd.SpsInfo.Log2MaxCuSize, ChromaFmtName(rd.SpsInfo.ChromaFormatIdc),
         rd.SpsInfo.BitDepthLuma, rd.SpsInfo.BitDepthChroma]));
    Check(pPps and (rd.PpsInfo.InitQpMinus26 = -6) and (rd.PpsInfo.CbQpOffset = 4) and (rd.PpsInfo.CrQpOffset = -3),
      Format('PPS init=%d CbOff=%d CrOff=%d', [rd.PpsInfo.InitQpMinus26, rd.PpsInfo.CbQpOffset, rd.PpsInfo.CrQpOffset]));
    Check(pPps and (not rd.PpsInfo.DeblockingFilterDisabled) and (rd.PpsInfo.BetaOffsetDiv2 = 2) and (rd.PpsInfo.TcOffsetDiv2 = -2),
      Format('PPS deblock=on beta=%d tc=%d', [rd.PpsInfo.BetaOffsetDiv2, rd.PpsInfo.TcOffsetDiv2]));
    Check(rd.Frame_NalType(0) = NAL_IDR_N_LP, 'primary NAL type=' + NalTypeName(rd.Frame_NalType(0)));
    Check(rd.CurrentStream_Total_Frame = SampleFrames, Format('indexed frames=%d', [rd.CurrentStream_Total_Frame]));
  finally
    rd.Free;
  end;

  { Decode frame 3 with standard loop filter on. }
  edSeekFrame.Text := '3';
  chkDecLoopFilter.Checked := True;
  chkDeblockOverride.Checked := False;
  chkCopy.Checked := True;
  ok := DecodeFromEdits(err);
  Check(ok and (FShownFrame = 3) and (FDisplay.Width = SampleW) and (FDisplay.Height = SampleH),
    Format('Decode frame 3 -> %dx%d', [FDisplay.Width, FDisplay.Height]));
  CopyRaster(FDisplay, FCompare);

  { Turn decoder loop filter off: output must change. }
  chkDecLoopFilter.Checked := False;
  ok := DecodeFromEdits(err);
  csOff := ok and RastersDiffer(FCompare, FDisplay);
  Check(csOff, 'decoder loop filter off changes pixels (unfiltered reconstruction)');
  chkDecLoopFilter.Checked := True;

  { Override stream beta/tc: output must change again. }
  chkDeblockOverride.Checked := True;
  edBeta.Text := '-4'; edTc.Text := '4';
  ok := DecodeFromEdits(err);
  csOvr := ok and RastersDiffer(FCompare, FDisplay);
  Check(csOvr, 'decoder beta/tc override changes filtered pixels');
  chkDeblockOverride.Checked := False;
  edBeta.Text := '0'; edTc.Text := '0';

  { Fit to 160x120. }
  edFitW.Text := '160'; edFitH.Text := '120';
  ok := DecodeFromEdits(err);
  Check(ok and (FDisplay.Width = 160) and (FDisplay.Height = 120),
    Format('ResetFit 160x120 -> view %dx%d', [FDisplay.Width, FDisplay.Height]));
  edFitW.Text := '0'; edFitH.Text := '0';

  { Zero-copy ReadFrame path. }
  chkCopy.Checked := False;
  ok := DecodeFromEdits(err);
  Check(ok and (FDisplay.Width = SampleW) and (FDisplay.Height = SampleH) and (not FShownCopy),
    'zero-copy ReadFrame(..., False) usable and copied to display');
  chkCopy.Checked := True;

  { Next / Prev stepping. }
  edSeekFrame.Text := '2';
  ok := DecodeFromEdits(err);
  Check(ok and StepBy(1) and (FShownFrame = 3), 'Next frame -> 3');
  Check(StepBy(-1) and (FShownFrame = 2), 'Prev frame -> 2');
  edSeekFrame.Text := '2';
  DecodeFromEdits(err);

  { Invalid decoder option rejection via edits: beta 9 must fail cleanly.
    Decode first into a variable because FPC may evaluate the message
    argument (which reads err) before the condition argument. }
  edBeta.Text := '9';
  ok := DecodeFromEdits(err);
  Check((not ok) and (Pos('beta_offset_div2', err) > 0), 'reject beta override 9: ' + err);
  edBeta.Text := '0';

  { Decoder threading controls: single-thread reference, 4-thread parity,
    override OFF forces 1, and invalid thread counts are rejected. }
  edSeekFrame.Text := '3';
  chkDecMultithread.Checked := False;
  edDecThreads.Text := '1';
  ok := DecodeFromEdits(err);
  Check(ok and (FShownThreads = 1) and (not FShownMultithread),
    Format('single-thread decode reference (threads=%d mt=%s)', [FShownThreads, OnOff(FShownMultithread)]));
  if ok then CopyRaster(FDisplay, FCompare);
  chkDecMultithread.Checked := True;
  edDecThreads.Text := '4';
  ok := DecodeFromEdits(err);
  Check(ok and FHasFrame and FShownMultithread and (FShownThreads = 4),
    Format('multi-thread decode 4 threads (mt=%s threads=%d)', [OnOff(FShownMultithread), FShownThreads]));
  Check(ok and (not RastersDiffer(FCompare, FDisplay)),
    'multi-thread output identical to single-thread');
  chkDecMultithread.Checked := False;
  edDecThreads.Text := '8';
  ok := DecodeFromEdits(err);
  Check(ok and (not FShownMultithread) and (FShownThreads = 1),
    'multithread OFF forces 1 thread');
  edDecThreads.Text := '0';
  ok := DecodeFromEdits(err);
  Check(not ok, 'decode threads 0 rejected');
  Check(Pos('Decode threads', err) > 0, 'threads error names the field: ' + err);
  edDecThreads.Text := '65';
  ok := DecodeFromEdits(err);
  Check(not ok, 'decode threads 65 rejected');
  chkDecMultithread.Checked := True;
  edDecThreads.Text := '8';
  DecodeFromEdits(err);

  Log(Format('===== self test end: %d passed, %d failed =====', [FCheckPass, FCheckFail]));
  if FCheckFail = 0 then AutoRunExitCode := 0 else AutoRunExitCode := 1;
  Result := FCheckFail = 0;
end;

procedure T_003_H265_DecoderLabForm.UpdateInfo;
var
  sps: TSpsInfo;
  pps: TPpsInfo;
  lines: TStringList;
begin
  if MemoStreamInfo = nil then Exit;
  lines := TStringList.Create;
  try
    if (FReader <> nil) and FReader.Opened then
      begin
        sps := FReader.SpsInfo;
        pps := FReader.PpsInfo;
        lines.Add(Format('format: %dx%d  %s  %d+%d-bit  CTB %d (log2=%d)',
          [FReader.StreamWidth, FReader.StreamHeight, ChromaFmtName(sps.ChromaFormatIdc),
           sps.BitDepthLuma, sps.BitDepthChroma, 1 shl sps.Log2CtbSize, sps.Log2CtbSize]));
        lines.Add(Format('SPS: CU %d..%d  TU %d..%d  minCBlog2=%d  maxPocLSB=%d',
          [1 shl sps.Log2MinCuSize, 1 shl sps.Log2MaxCuSize,
           1 shl sps.Log2MinTuSize, 1 shl sps.Log2MaxTuSize,
           sps.Log2MinCbSize, sps.Log2MaxPocLsb]));
        lines.Add(Format('SPS flags: SAO=%s AMP=%s PCM=%s tempMVP=%s strongSmooth=%s RPS=%d',
          [OnOff(sps.SaoEnabled), OnOff(sps.AmpEnabled), OnOff(sps.PcmEnabled),
           OnOff(sps.TemporalMvpEnabled), OnOff(sps.StrongIntraSmoothing), sps.NumShortTermRefPicSets]));
        if sps.VuiTimingPresent then
          lines.Add(Format('VUI timing: present  %d/%d -> %.3f fps (fromStream=%s)',
            [sps.NumUnitsInTick, sps.TimeScale, FReader.PSF, BoolToStr(FReader.PSF_From_Stream, True)]))
        else
          lines.Add(Format('VUI timing: absent  fallback %.3f fps (fromStream=False)', [FReader.PSF]));
        lines.Add(Format('PPS: initQp-26=%d  CbOff=%d  CrOff=%d  deblock=%s beta=%d tc=%d',
          [pps.InitQpMinus26, pps.CbQpOffset, pps.CrQpOffset,
           OnOff(not pps.DeblockingFilterDisabled), pps.BetaOffsetDiv2, pps.TcOffsetDiv2]));
        lines.Add(Format('PPS flags: entropySync=%s tiles=%s loopAcross=%s overrideEn=%s ctrl=%s',
          [OnOff(pps.EntropyCodingSyncEnabled), OnOff(pps.TilesEnabled),
           OnOff(pps.LoopFilterAcrossSlicesEnabled), OnOff(pps.DeblockingFilterOverrideEnabled),
           OnOff(pps.DeblockingFilterControlPresent)]));
        lines.Add(Format('parsed: SPS=%s PPS=%s  stream total=%.3f s',
          [BoolToStr(FReader.HasSpsInfo, True), BoolToStr(FReader.HasPpsInfo, True), FReader.Total]));
        lines.Add(Format('decoder opts now: loop=%s override=%s betaEdit=%s tcEdit=%s copy=%s threads=%d mt=%s',
          [OnOff(chkDecLoopFilter.Checked), OnOff(chkDeblockOverride.Checked),
           edBeta.Text, edTc.Text, OnOff(chkCopy.Checked),
           FReader.DecoderThreadCount, OnOff(FReader.DecoderThreadCount > 1)]));
        if FHasFrame then
          lines.Add(Format('frame: idx=%d NAL=%s key=%s t=%.3f s view=%dx%d copy=%s decode=%d ms threads=%d slice=%.2f deblock=%.2f export=%.2f ms',
            [FShownFrame, NalTypeName(FShownNal), BoolToStr(FShownKey, True), FReader.Current,
             FShownViewW, FShownViewH, OnOff(FShownCopy), FLastDecodeMs, FShownThreads,
             FReader.DbgSliceMs, FReader.DbgDeblockMs, FReader.DbgExportMs]))
        else
          lines.Add('frame: (none decoded yet)');
      end
    else
      lines.Add('no stream loaded. Click Generate sample.');
    MemoStreamInfo.Lines.Assign(lines);
    if (FReader <> nil) and FReader.Opened then
      lblTopInfo.Caption := Format('file: %s  |  %dx%d @ %.2f fps  |  frame %d / %d',
        [ExtractFileName(FReader.VideoSource.Text), FReader.StreamWidth, FReader.StreamHeight,
         FReader.PSF, FShownFrame, FReader.CurrentStream_Total_Frame])
    else
      lblTopInfo.Caption := 'file: -';
  finally
    lines.Free;
  end;
end;

function T_003_H265_DecoderLabForm.CaptureScreenshot: Boolean;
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

{ ============================ event handlers ============================ }

procedure T_003_H265_DecoderLabForm.FormCreate(Sender: TObject);
begin
  FAppDir := ExtractFilePath(ParamStr(0));
  FPrefix := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  FInputPath := FAppDir + FPrefix + '_input.h265';
  FLogPath := FAppDir + FPrefix + '_run.log';
  FScreenPath := FAppDir + FPrefix + '_screen.png';
  FLog := TStringList.Create;
  FTransient := TMRaster.Create;
  FDisplay := TMRaster.Create;
  FCompare := TMRaster.Create;
  FBitmap := TBitmap.Create;
  FHasFrame := False;
  FShownFrame := -1;
  FShownThreads := 1;
  FShownMultithread := False;
  LoadDocs;
  SetDefaults;
  if FileExists(FLogPath) then DeleteFile(FLogPath);
  Log('H.265 Decoder Lab started; dir=' + FAppDir);
  UpdateInfo;
end;

procedure T_003_H265_DecoderLabForm.FormDestroy(Sender: TObject);
begin
  TimerAuto.Enabled := False;
  FreeAndNil(FReader);
  FBitmap.Free;
  FCompare.Free;
  FDisplay.Free;
  FTransient.Free;
  FLog.Free;
end;

procedure T_003_H265_DecoderLabForm.FormShow(Sender: TObject);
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
    end
  else if FileExists(FInputPath) then
    begin
      if OpenStream(FInputPath) then
        begin
          btnDecodeClick(Self);
        end;
    end;
end;

procedure T_003_H265_DecoderLabForm.btnDecodeClick(Sender: TObject);
var
  err: string;
begin
  if not DecodeFromEdits(err) then
      Log('[FAIL] decode: ' + err);
end;

procedure T_003_H265_DecoderLabForm.btnNextClick(Sender: TObject);
begin
  StepBy(1);
end;

procedure T_003_H265_DecoderLabForm.btnPrevClick(Sender: TObject);
begin
  StepBy(-1);
end;

procedure T_003_H265_DecoderLabForm.btnGenerateClick(Sender: TObject);
begin
  SetDefaults;
  GenerateSample;
end;

procedure T_003_H265_DecoderLabForm.btnSelfTestClick(Sender: TObject);
begin
  RunSelfTest;
  UpdateInfo;
end;

procedure T_003_H265_DecoderLabForm.pbResize(Sender: TObject);
begin
  PaintBox.Invalidate;
end;

procedure T_003_H265_DecoderLabForm.pbPaint(Sender: TObject);
var
  c: TCanvas;
  dw, dh, dx, dy: Integer;
  r: TRect;
  banner: string;
begin
  c := PaintBox.Canvas;
  c.Brush.Style := bsSolid;
  c.Brush.Color := clBlack;
  c.FillRect(PaintBox.ClientRect);
  c.Brush.Style := bsClear;
  c.Font.Name := 'Segoe UI';
  c.Font.Height := -16;
  c.Font.Style := [];
  c.Font.Color := clWhite;
  c.TextOut(PicMargin, 12, 'H.265 Decoder Lab - decoded preview');
  if FHasFrame then
    begin
      banner := Format('frame %d / %d  %s  t=%.3f s  view %dx%d  deblock=%s  copy=%s',
        [FShownFrame, FReader.CurrentStream_Total_Frame, NalTypeName(FShownNal),
         FReader.Current, FShownViewW, FShownViewH, OnOff(chkDecLoopFilter.Checked),
         OnOff(FShownCopy)]);
      c.Font.Color := clSilver;
      c.TextOut(PicMargin, 26, banner);
      SyncBitmap;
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
      c.StretchDraw(r, FBitmap);
    end
  else
    begin
      c.Font.Color := clSilver;
      c.TextOut(PicMargin, 26, 'no frame loaded - click Generate sample or set Seek frame and click Decode frame');
    end;
end;

procedure T_003_H265_DecoderLabForm.TimerAutoTimer(Sender: TObject);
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
