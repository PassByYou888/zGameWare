unit _003_H264_DecoderLabForm;

{ H.264 Decoder Lab - interacts with X:\h264\GW.h264.Reader.pas (TH264_Reader,
  which wraps the pure-Pascal Baseline decoder TH264Decoder) and uses
  X:\h264\GW.h264.Writer.pas only to generate the sample clip <exe>_input.h264.

  The form is designed in the visual designer (.lfm); no control is created in
  code. Every file the demo reads or writes lives next to the executable and
  uses the executable name as prefix:
    <exe>_input.h264    clip decoded by the demo, created by Generate sample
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
  T_003_H264_DecoderLabForm = class(TForm)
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
    lblDeblockMode: TLabel;
    edDeblockMode: TEdit;
    lblSeekFrame: TLabel;
    edSeekFrame: TEdit;
    chkDecLoopFilter: TCheckBox;
    chkDecMultithread: TCheckBox;
    lblDecThreads: TLabel;
    edDecThreads: TEdit;
    chkCopy: TCheckBox;
    lblInfoTitle: TLabel;
    lblStreamFormat: TLabel;
    lblStreamRate: TLabel;
    lblStreamFrames: TLabel;
    lblStreamPos: TLabel;
    lblStreamMem: TLabel;
    lblStreamFile: TLabel;
    lblNote: TLabel;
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
    FReader: TH264_Reader;
    { Own copy of the decoded frame shown on screen. Even when the Copy
      pixels checkbox is off (zero-copy ReadFrame(False)), the demo copies the
      transient view into this raster so repainting after the reader is
      closed can never touch freed memory. }
    FDisplay: TMRaster;
    FViewRaster: TMRaster;
    FBitmap: TBitmap;
    FHasFrame: Boolean;
    FShownFrame: Int64;
    FShownKey: Boolean;
    FShownTime: Double;
    FShownViewW: Integer;
    FShownViewH: Integer;
    FShownLoopFilter: Boolean;
    FShownDeblockMode: Integer;
    FShownThreads: Integer;
    FShownMultithread: Boolean;
    FAutoMode: Boolean;
    FAutoBusy: Boolean;
    FAutoStep: Integer;
    FCheckPass: Integer;
    FCheckFail: Integer;
    FLastDecodeMs: Int64;
    procedure Log(const s: string);
    function Check(cond: Boolean; const msg: string): Boolean;
    procedure LoadDocs;
    procedure SetDefaults;
    procedure GenerateFrame(r: TMRaster; idx, total: Integer);
    procedure SyncBitmap(src: TMRaster; bmp: TBitmap);
    function RasterChecksum(r: TMRaster): Int64;
    function GenerateSample: Boolean;
    function EnsureSample(out ErrMsg: string): Boolean;
    function OpenStream(const FileName: string): Boolean;
    procedure UpdateInfo;
    function ReadOptions(out FitW, FitH, Mode, Threads: Integer; out CopyPix: Boolean;
      out ErrMsg: string): Boolean;
    function DecodeAt(target: Int64; fitW, fitH, mode, threads: Integer; copyPix: Boolean;
      out ErrMsg: string): Boolean;
    function DecodeFromEdits(out ErrMsg: string): Boolean;
    function StepTo(target: Int64): Boolean;
    function RunSelfTest: Boolean;
    function CaptureScreenshot: Boolean;
    procedure UpdateUi;
  public
    { Public declarations }
  end;

var
  _003_H264_DecoderLabForm: T_003_H264_DecoderLabForm;
  AutoRunExitCode: Integer = 0;

implementation

{$R *.lfm}

const
  BannerH = 44;
  PicMargin = 8;
  PicTop = 48;
  SampleW = 320;
  SampleH = 240;
  SampleFrames = 80;
  SampleFPS = 25;
  SampleGop = 25;
  SampleQP = 26;

{ ============================ small helpers ============================ }

function OnOff(b: Boolean): string;
begin
  if b then
      Result := 'ON'
  else
      Result := 'OFF';
end;

function KeyOrP(isKey: Boolean): string;
begin
  if isKey then
      Result := 'KEY'
  else
      Result := 'P';
end;

function IntMulDiv(const numer, mul, denom: Integer): Integer;
begin
  if denom <= 0 then
      Result := 0
  else
      Result := (Int64(numer) * Int64(mul)) div Int64(denom);
end;

procedure T_003_H264_DecoderLabForm.Log(const s: string);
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

function T_003_H264_DecoderLabForm.Check(cond: Boolean; const msg: string): Boolean;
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

procedure T_003_H264_DecoderLabForm.LoadDocs;
begin
  MemoDocs.Lines.Clear;
  MemoDocs.Lines.Add('PURPOSE');
  MemoDocs.Lines.Add('Decode <exe>_input.h264 frame by frame with GW.h264.Reader (TH264_Reader), which wraps the pure-Pascal Baseline decoder TH264Decoder, and try its decoding options without recompiling.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('CLICK PATH');
  MemoDocs.Lines.Add('1) If the input clip is missing, click "Generate sample": it writes <exe>_input.h264 with GW.h264.Writer (80 frames, 320x240, 25 fps, gop 25, qp 26, LoopFilterEnabled=True so slice headers allow decoder deblocking) and opens it. An existing <exe>_input.h264 is opened automatically when the form shows.');
  MemoDocs.Lines.Add('2) Edit the fields on the left.');
  MemoDocs.Lines.Add('3) Click "Decode frame": applies the options, seeks to the frame index and decodes one frame into the preview.');
  MemoDocs.Lines.Add('4) "Next frame" / "Prev frame" step +1 / -1 using the same options.');
  MemoDocs.Lines.Add('5) Click "Self test" for built-in checks (<exe>_run.log); run the exe with -auto for the self test plus screenshot and exit code.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('FIT WIDTH / FIT HEIGHT (pixels)');
  MemoDocs.Lines.Add('Meaning: ResetFit(NewWidth, NewHeight) scales the decoded output raster to fit inside this box while keeping the stream aspect ratio.');
  MemoDocs.Lines.Add('Range: 0..4096. Default 0 x 0 = native stream size.');
  MemoDocs.Lines.Add('How to change: type values and click Decode frame (or Next/Prev). If either value is 0 (or negative) the reader returns to native size.');
  MemoDocs.Lines.Add('Nature: output scaling after decoding; it does not change the stream. The info labels show both the stream size and the view size.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('DECODER LOOP FILTER (IN-LOOP)');
  MemoDocs.Lines.Add('Meaning: DecoderLoopFilterEnabled -> TH264Decoder.LoopFilterEnable, master switch of the in-loop deblocking filter. Default ON.');
  MemoDocs.Lines.Add('How to change: toggle the checkbox, then click Decode frame / Next / Prev. The reader applies the value when it rebuilds decoder state inside SeekFrame.');
  MemoDocs.Lines.Add('Nature: decoder-side option independent of the encoder Loop filter switch (and it only matters when the stream itself allows deblocking). TH264_Writer with LoopFilterEnabled=False writes disable_deblocking_filter_idc=1, which forbids decoder filtering; the generated sample clip therefore uses LoopFilterEnabled=True so these switches can change pixels. Turning the loop filter OFF exposes raw block edges and lowers PSNR against the source - that is expected.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('DEBLOCK MODE');
  MemoDocs.Lines.Add('Meaning: DecoderDeblockMode -> TH264Decoder.DeblockMode, deblocking granularity.');
  MemoDocs.Lines.Add('Range: 0 = skip deblocking entirely, 1 = macroblock by macroblock, 2 or 3 = macroblock row by macroblock row. Default 3.');
  MemoDocs.Lines.Add('How to change: type 0..3 and click Decode frame. Other values are rejected with a message in the log.');
  MemoDocs.Lines.Add('Nature: only matters while the decoder loop filter is ON; mode 0 is equivalent to filtering off.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('SEEK FRAME INDEX');
  MemoDocs.Lines.Add('Meaning: 0-based frame index passed to SeekFrame. Default 0.');
  MemoDocs.Lines.Add('Range: 0 .. total frames - 1 (80 frames in the generated sample: 0..79). Out-of-range values are rejected with a log message.');
  MemoDocs.Lines.Add('Nature: seeking restarts decoding from the nearest earlier IDR frame, which is exactly when changed decoder options take effect.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('COPY PIXELS (OWN BUFFER)');
  MemoDocs.Lines.Add('Meaning: RasterizationCopy argument of ReadFrame(Copy=True/False). Default ON.');
  MemoDocs.Lines.Add('How to change: toggle the checkbox, then decode. ON: the output raster owns a copy of the pixels. OFF: zero-copy view into the reader internal buffer that is valid only until the next ReadFrame/NextFrame call.');
  MemoDocs.Lines.Add('Nature: the demo reads a zero-copy frame into a transient view and copies it into its own display buffer so repainting stays safe after the reader is closed.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('DECODE THREADS / MULTI-THREAD DECODE');
  MemoDocs.Lines.Add('Meaning: DecoderThreadCount maps to TH264Decoder.ThreadCount (1..64). Checkbox OFF forces single-threaded mode (threads = 1).');
  MemoDocs.Lines.Add('Range: 1..64, clamped by the library; the demo rejects values outside 1..64 with a log message. Default in demo: ON with 4 threads; library default is 1 (single-threaded).');
  MemoDocs.Lines.Add('How to change: tick/untick Multi-thread decode, type the thread count, then click Decode frame / Next / Prev. The reader applies it when SeekFrame rebuilds decoder state. The log line and status bar show threads=N and mt=ON/OFF.');
  MemoDocs.Lines.Add('Nature: when enabled, pending slices of a picture are decoded in parallel by up to N threads (main thread plus N-1 workers), half-pel interpolation is split by row range, and loop-filter deblocking splits Cb/Cr planes onto workers. Frame output is bit-identical to single-threaded. Single-slice streams still gain row-parallel hpel and parallel Cb/Cr deblock, but the slice decode phase itself stays serial. Single-threaded mode is the original path.');
  MemoDocs.Lines.Add('');
  MemoDocs.Lines.Add('NOT AVAILABLE IN THIS ENGINE');
  MemoDocs.Lines.Add('Baseline profile only: no B-frames, no CABAC, no 8x8 transform, no weighted prediction, no FMO/ASO slice groups. Internal TH264Decoder TraceMb / TraceAll fields only print debug lines through DoStatus, so they are not exposed here.');
end;

procedure T_003_H264_DecoderLabForm.SetDefaults;
begin
  edFitW.Text := '0';
  edFitH.Text := '0';
  edDeblockMode.Text := '3';
  edSeekFrame.Text := '0';
  chkDecLoopFilter.Checked := True;
  chkDecMultithread.Checked := True;
  edDecThreads.Text := '4';
  chkCopy.Checked := True;
end;

{ ============================ sample clip / reader glue ============================ }

{ Deterministic synthetic animation used to produce the sample clip. Same
  generator style as the encoder demo: gradient, bouncing sun, scrolling
  column, progress bar and 12-bit frame index barcode when there is room. }
procedure T_003_H264_DecoderLabForm.GenerateFrame(r: TMRaster; idx, total: Integer);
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

procedure T_003_H264_DecoderLabForm.SyncBitmap(src: TMRaster; bmp: TBitmap);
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

function T_003_H264_DecoderLabForm.RasterChecksum(r: TMRaster): Int64;
var
  x, y: Integer;
  row: PRColorArray;
  c: TRColor;
  sum: Int64;
begin
  sum := 0;
  if (r = nil) or (r.Width <= 0) or (r.Height <= 0) or (r.Bits = nil) then
    begin
      Result := 0;
      Exit;
    end;
  r.ReadyBits;
  for y := 0 to r.Height - 1 do
    begin
      row := r.ScanLine[y];
      for x := 0 to r.Width - 1 do
        begin
          c := row^[x];
          sum := (sum * 131 + LongInt(PRasterColorEntry(@c)^.r) +
            LongInt(PRasterColorEntry(@c)^.g) * 3 +
            LongInt(PRasterColorEntry(@c)^.b) * 7) mod 1000000007;
        end;
    end;
  Result := sum;
end;

function T_003_H264_DecoderLabForm.GenerateSample: Boolean;
var
  writer: TH264_Writer;
  r: TMRaster;
  i, count: Integer;
  bytes: Int64;
begin
  Result := False;
  r := TMRaster.Create;
  writer := TH264_Writer.Create(TPascalString(FInputPath));
  try
    { Loop filter ON makes the encoder leave deblocking_filter_control in
      the PPS (deblocking_filter_control_present_flag=0), so the slice
      headers allow decoder-side deblocking and the Decoder loop filter and
      Deblock mode options can actually change the output. }
    writer.LoopFilterEnabled := True;
    if not writer.OpenH264Codec(SampleW, SampleH, SampleFPS, SampleGop, 0, SampleQP) then
      begin
        Log('[FAIL] sample writer open: ' + string(writer.LastError));
        Exit;
      end;
    r.SetSize(SampleW, SampleH);
    r.ReadyBits;
    for i := 0 to SampleFrames - 1 do
      begin
        GenerateFrame(r, i, SampleFrames);
        if not writer.EncodeRaster(r) then
          begin
            Log(Format('[FAIL] sample encode at frame %d: %s', [i, string(writer.LastError)]));
            Exit;
          end;
      end;
    writer.Flush;
    count := writer.EncodeNum;
    bytes := writer.Size;
    Log(Format('Generated sample clip %s (%d frames %dx%d @%d fps gop=%d qp=%d loopFilter=ON, %d bytes)',
      [ExtractFileName(FInputPath), count, SampleW, SampleH, SampleFPS, SampleGop,
       SampleQP, bytes]));
    Result := FileExists(FInputPath);
  finally
    writer.Free;
    r.Free;
  end;
end;

function T_003_H264_DecoderLabForm.EnsureSample(out ErrMsg: string): Boolean;
begin
  ErrMsg := '';
  if not FileExists(FInputPath) then
    if not GenerateSample then
      begin
        ErrMsg := 'could not write sample clip ' + ExtractFileName(FInputPath);
        Exit(False);
      end;
  Result := True;
end;

function T_003_H264_DecoderLabForm.OpenStream(const FileName: string): Boolean;
begin
  Result := False;
  FreeAndNil(FReader);
  FHasFrame := False;
  FShownFrame := -1;
  FShownKey := False;
  FShownTime := 0;
  FShownViewW := 0;
  FShownViewH := 0;
  FReader := TH264_Reader.Create(TPascalString(FileName));
  if not FReader.Opened then
    begin
      Log('Open failed: ' + string(FReader.LastError));
      FreeAndNil(FReader);
      lblStatus.Caption := 'open failed';
      UpdateInfo;
      PaintBox.Invalidate;
      Exit;
    end;
  Log(Format('Opened %s: %dx%d @ %.3f fps (VUI=%s), %d frames, %d key frames, %.3f s',
    [ExtractFileName(FileName), FReader.StreamWidth, FReader.StreamHeight, FReader.PSF,
     OnOff(FReader.PSF_From_Stream), FReader.CurrentStream_Total_Frame,
     FReader.KeyFrameCount, FReader.Total]));
  lblStatus.Caption := 'opened ' + ExtractFileName(FileName);
  UpdateInfo;
  PaintBox.Invalidate;
  Result := True;
end;

procedure T_003_H264_DecoderLabForm.UpdateInfo;
begin
  if (FReader <> nil) and FReader.Opened then
    begin
      lblInput.Caption := 'input: ' + ExtractFileName(FReader.VideoSource.Text);
      lblStreamFormat.Caption := Format('stream: %dx%d   view: %dx%d',
        [FReader.StreamWidth, FReader.StreamHeight, FReader.Width, FReader.Height]);
      lblStreamRate.Caption := Format('rate: %.3f fps (VUI=%s)',
        [FReader.PSF, OnOff(FReader.PSF_From_Stream)]);
      lblStreamFrames.Caption := Format('frames / keys: %d / %d',
        [FReader.CurrentStream_Total_Frame, FReader.KeyFrameCount]);
      lblStreamPos.Caption := Format('position: frame %d  t=%.3f / %.3f s',
        [FReader.Current_Frame, FReader.Current, FReader.Total]);
      lblStreamMem.Caption := Format('decoded pictures: %.1f KB',
        [FReader.Decoded_Memory_Size / 1024.0]);
      lblStreamFile.Caption := 'file: ' + ExtractFileName(FReader.VideoSource.Text);
      lblTopInfo.Caption := Format('%s  |  %d frames @%.3f fps',
        [ExtractFileName(FReader.VideoSource.Text),
         FReader.CurrentStream_Total_Frame, FReader.PSF]);
    end
  else
    begin
      lblInput.Caption := 'input: ' + ExtractFileName(FInputPath);
      lblStreamFormat.Caption := 'stream: -';
      lblStreamRate.Caption := 'rate: -';
      lblStreamFrames.Caption := 'frames / keys: -';
      lblStreamPos.Caption := 'position: -';
      lblStreamMem.Caption := 'decoded pictures: -';
      lblStreamFile.Caption := 'file: -';
      lblTopInfo.Caption := 'file: ' + ExtractFileName(FInputPath);
    end;
end;

{ ============================ decode ============================ }

function T_003_H264_DecoderLabForm.ReadOptions(out FitW, FitH, Mode, Threads: Integer;
  out CopyPix: Boolean; out ErrMsg: string): Boolean;
begin
  Result := False;
  ErrMsg := '';
  if not TryReadInt(edFitW, 'Fit width', FitW, ErrMsg) then Exit;
  if not TryReadInt(edFitH, 'Fit height', FitH, ErrMsg) then Exit;
  if not TryReadInt(edDeblockMode, 'Deblock mode', Mode, ErrMsg) then Exit;
  if not TryReadInt(edDecThreads, 'Decode threads', Threads, ErrMsg) then Exit;
  if not RangeCheck(FitW, 0, 4096, 'Fit width', ErrMsg) then Exit;
  if not RangeCheck(FitH, 0, 4096, 'Fit height', ErrMsg) then Exit;
  if not RangeCheck(Mode, 0, 3, 'Deblock mode', ErrMsg) then Exit;
  if not RangeCheck(Threads, 1, 64, 'Decode threads', ErrMsg) then Exit;
  CopyPix := chkCopy.Checked;
  Result := True;
end;

function T_003_H264_DecoderLabForm.DecodeAt(target: Int64; fitW, fitH, mode, threads: Integer;
  copyPix: Boolean; out ErrMsg: string): Boolean;
var
  total: Int64;
  t0: QWord;
begin
  Result := False;
  ErrMsg := '';
  if (FReader = nil) or (not FReader.Opened) then
    begin
      ErrMsg := 'no stream opened';
      Exit;
    end;
  total := FReader.CurrentStream_Total_Frame;
  if (target < 0) or (target >= total) then
    begin
      ErrMsg := Format('Seek frame %d out of range 0..%d', [target, total - 1]);
      Exit;
    end;
  { Decoder options are copied into a fresh TH264Decoder inside SeekFrame,
    so assign them before the seek call. }
  FReader.DecoderLoopFilterEnabled := chkDecLoopFilter.Checked;
  FReader.DecoderDeblockMode := mode;
  if chkDecMultithread.Checked then
      FReader.DecoderThreadCount := threads
  else
      FReader.DecoderThreadCount := 1;
  FReader.ResetFit(fitW, fitH);
  t0 := GetTickCount64;
  FReader.SeekFrame(target);
  if copyPix then
      FHasFrame := FReader.ReadFrame(FDisplay, True)
  else
    begin
      { Zero-copy read: FViewRaster is only a transient view into the reader
        buffer; copy the pixels into the demo's own display raster at once. }
      FHasFrame := FReader.ReadFrame(FViewRaster, False);
      if FHasFrame and (FViewRaster.Width > 0) and (FViewRaster.Height > 0) then
        begin
          FDisplay.SetSize(FViewRaster.Width, FViewRaster.Height);
          FDisplay.ReadyBits;
          CopyPtr(Pointer(FViewRaster.Bits), Pointer(FDisplay.Bits),
            NativeUInt(FViewRaster.Width) * NativeUInt(FViewRaster.Height) * SizeOf(TRColor));
        end;
    end;
  if not FHasFrame then
    begin
      ErrMsg := Format('decode failed at frame %d: %s', [target, string(FReader.LastError)]);
      Exit;
    end;
  FLastDecodeMs := Int64(GetTickCount64 - t0);
  FShownFrame := FReader.Current_Frame;
  FShownKey := FReader.Frame_Is_KeyFrame(FShownFrame);
  FShownTime := FReader.Current;
  FShownViewW := FDisplay.Width;
  FShownViewH := FDisplay.Height;
  FShownLoopFilter := FReader.DecoderLoopFilterEnabled;
  FShownDeblockMode := FReader.DecoderDeblockMode;
  FShownThreads := FReader.DecoderThreadCount;
  FShownMultithread := FShownThreads > 1;
  edSeekFrame.Text := IntToStr(FShownFrame);
  lblPerf.Caption := Format('%d ms', [FLastDecodeMs]);
  lblStatus.Caption := Format('decoded frame %d (%s) view %dx%d loop=%s mode=%d threads=%d mt=%s',
    [FShownFrame, KeyOrP(FShownKey), FShownViewW, FShownViewH,
     OnOff(FShownLoopFilter), FShownDeblockMode, FShownThreads, OnOff(FShownMultithread)]);
  UpdateInfo;
  PaintBox.Invalidate;
  Log(Format('Decoded frame %d/%d (%s) t=%.3f s view=%dx%d stream=%dx%d loopFilter=%s deblockMode=%d threads=%d mt=%s copy=%s fit=%dx%d in %d ms',
    [FShownFrame, total, KeyOrP(FShownKey), FShownTime, FShownViewW, FShownViewH,
     FReader.StreamWidth, FReader.StreamHeight, OnOff(FShownLoopFilter),
     FShownDeblockMode, FShownThreads, OnOff(FShownMultithread), OnOff(copyPix), fitW, fitH, FLastDecodeMs]));
  Result := True;
end;

function T_003_H264_DecoderLabForm.DecodeFromEdits(out ErrMsg: string): Boolean;
var
  fitW, fitH, mode, threads: Integer;
  copyPix: Boolean;
  target: Int64;
  total: Int64;
begin
  Result := False;
  ErrMsg := '';
  if not ReadOptions(fitW, fitH, mode, threads, copyPix, ErrMsg) then
    begin
      Log('[REJECT] ' + ErrMsg);
      lblStatus.Caption := 'invalid parameters';
      Exit;
    end;
  if not TryStrToInt64(Trim(edSeekFrame.Text), target) then
    begin
      ErrMsg := 'Seek frame index must be an integer, got "' + Trim(edSeekFrame.Text) + '"';
      Log('[REJECT] ' + ErrMsg);
      lblStatus.Caption := 'invalid frame index';
      Exit;
    end;
  if not EnsureSample(ErrMsg) then
    begin
      Log('[FAIL] ' + ErrMsg);
      Exit;
    end;
  if (FReader = nil) or (not FReader.Opened) then
    if not OpenStream(FInputPath) then
      begin
        ErrMsg := 'could not open ' + ExtractFileName(FInputPath);
        Exit;
      end;
  total := FReader.CurrentStream_Total_Frame;
  if (target < 0) or (target >= total) then
    begin
      ErrMsg := Format('Seek frame %d out of range 0..%d', [target, total - 1]);
      Log('[REJECT] ' + ErrMsg);
      lblStatus.Caption := 'invalid frame index';
      Exit;
    end;
  Result := DecodeAt(target, fitW, fitH, mode, threads, copyPix, ErrMsg);
  if not Result then
      Log('[FAIL] ' + ErrMsg);
end;

function T_003_H264_DecoderLabForm.StepTo(target: Int64): Boolean;
var
  fitW, fitH, mode, threads: Integer;
  copyPix: Boolean;
  err: string;
begin
  Result := False;
  err := '';
  if not EnsureSample(err) then
    begin
      Log('[FAIL] ' + err);
      Exit;
    end;
  if (FReader = nil) or (not FReader.Opened) then
    if not OpenStream(FInputPath) then
      Exit;
  if not ReadOptions(fitW, fitH, mode, threads, copyPix, err) then
    begin
      Log('[REJECT] ' + err);
      lblStatus.Caption := 'invalid parameters';
      Exit;
    end;
  if (target < 0) or (target >= FReader.CurrentStream_Total_Frame) then
    begin
      Log('Frame step ignored: already at the clip boundary');
      Exit;
    end;
  Result := DecodeAt(target, fitW, fitH, mode, threads, copyPix, err);
  if not Result then
      Log('[FAIL] ' + err);
end;

{ ============================ self test / auto ============================ }

function T_003_H264_DecoderLabForm.RunSelfTest: Boolean;
var
  err, msg: string;
  sumOn, sumOff, sumMode1: Int64;
  okOn: Boolean;
begin
  FCheckPass := 0;
  FCheckFail := 0;
  Log('===== self test start =====');

  // 1) sample clip present (always regenerate so current defaults apply)
  Check(GenerateSample, 'Generate sample writes ' + ExtractFileName(FInputPath));
  Check(FileExists(FInputPath), 'input clip exists');

  // 2) open with the reader
  SetDefaults;
  Check(OpenStream(FInputPath), 'reader opens the input clip');
  Check((FReader <> nil) and FReader.Opened, 'reader Opened flag');
  if (FReader = nil) or (not FReader.Opened) then
    begin
      Log(Format('===== self test end: %d passed, %d failed =====', [FCheckPass, FCheckFail]));
      Result := False;
      Exit;
    end;
  Check((FReader.StreamWidth = SampleW) and (FReader.StreamHeight = SampleH),
    Format('stream geometry %dx%d (expect %dx%d)',
      [FReader.StreamWidth, FReader.StreamHeight, SampleW, SampleH]));
  Check(Abs(FReader.PSF - SampleFPS) < 0.01, Format('stream PSF=%.3f (expect %d)', [FReader.PSF, SampleFPS]));
  Check(FReader.PSF_From_Stream, 'PSF read from SPS VUI timing');
  Check(FReader.CurrentStream_Total_Frame = SampleFrames,
    Format('indexed frames=%d (expect %d)', [FReader.CurrentStream_Total_Frame, SampleFrames]));
  Check(FReader.KeyFrameCount >= 4, Format('key frames=%d (expect >=4)', [FReader.KeyFrameCount]));

  // 3) decode frame 0 through the button handler
  edSeekFrame.Text := '0';
  btnDecodeClick(nil);
  Check(FHasFrame and (FShownFrame = 0), 'Decode button decodes frame 0');
  Check(FShownKey, 'frame 0 is a key frame');
  Check((FDisplay.Width = SampleW) and (FDisplay.Height = SampleH),
    Format('frame 0 view=%dx%d (expect native)', [FDisplay.Width, FDisplay.Height]));
  Check(Abs(FShownTime) < 1E-6, Format('frame 0 t=%.4f s (expect 0)', [FShownTime]));

  // 4) seek to a P frame
  edSeekFrame.Text := '10';
  btnDecodeClick(nil);
  Check(FHasFrame and (FShownFrame = 10), 'seek frame index 10');
  Check(not FShownKey, 'frame 10 is a P frame');
  Check(Abs(FShownTime - 10 / SampleFPS) < 0.01, Format('frame 10 t=%.3f s (expect 0.4)', [FShownTime]));

  // 5) Fit box 200x200 -> 200x150 (aspect kept)
  edFitW.Text := '200';
  edFitH.Text := '200';
  edSeekFrame.Text := '0';
  btnDecodeClick(nil);
  Check(FHasFrame and (FDisplay.Width = 200) and (FDisplay.Height = 150),
    Format('fit 200x200 -> view %dx%d (expect 200x150)', [FDisplay.Width, FDisplay.Height]));
  Check((FReader.Width = 200) and (FReader.Height = 150),
    Format('reader view geometry %dx%d (expect 200x150)', [FReader.Width, FReader.Height]));
  Check(Pos('200x150', lblStreamFormat.Caption) > 0, 'info label reports view 200x150');

  // 6) zero in either fit box -> native
  edFitW.Text := '0';
  edFitH.Text := '150';
  edSeekFrame.Text := '0';
  btnDecodeClick(nil);
  Check(FHasFrame and (FDisplay.Width = SampleW) and (FDisplay.Height = SampleH),
    Format('fit with 0 in either box returns native %dx%d', [FDisplay.Width, FDisplay.Height]));

  // 7) decoder loop filter ON vs OFF changes pixels at frame 5
  edFitW.Text := '0';
  edFitH.Text := '0';
  edDeblockMode.Text := '3';
  edSeekFrame.Text := '5';
  chkDecLoopFilter.Checked := True;
  chkCopy.Checked := True;
  btnDecodeClick(nil);
  okOn := FHasFrame and (FShownFrame = 5);
  sumOn := RasterChecksum(FDisplay);
  chkDecLoopFilter.Checked := False;
  edSeekFrame.Text := '5';
  btnDecodeClick(nil);
  sumOff := RasterChecksum(FDisplay);
  Check(okOn and FHasFrame and (FShownFrame = 5), 'decode frame 5 with loop filter ON and OFF');
  Check(sumOn <> sumOff, Format('loop filter OFF changes pixels (on=%d off=%d)', [sumOn, sumOff]));

  // 8) deblock modes and validation (single-threaded reference)
  chkDecLoopFilter.Checked := True;
  chkDecMultithread.Checked := False;
  edDecThreads.Text := '1';
  edDeblockMode.Text := '1';
  edSeekFrame.Text := '5';
  btnDecodeClick(nil);
  sumMode1 := RasterChecksum(FDisplay);
  Check(FHasFrame and (FShownDeblockMode = 1), Format('deblock mode 1 decodes (sum=%d)', [sumMode1]));
  edDeblockMode.Text := '2';
  btnDecodeClick(nil);
  Check(FHasFrame and (FShownDeblockMode = 2), 'deblock mode 2 decodes');
  edDeblockMode.Text := '0';
  btnDecodeClick(nil);
  Check(FHasFrame and (FShownDeblockMode = 0), 'deblock mode 0 decodes (filter skipped)');
  edDeblockMode.Text := '4';
  Check(not DecodeFromEdits(err), 'deblock mode 4 rejected');
  Check(Pos('Deblock mode', err) > 0, 'deblock mode error names the field: ' + err);
  edDeblockMode.Text := '3';

  // 8b) decoder threading controls and parity
  chkDecLoopFilter.Checked := True;
  edDeblockMode.Text := '1';
  chkDecMultithread.Checked := True;
  edDecThreads.Text := '4';
  edSeekFrame.Text := '5';
  btnDecodeClick(nil);
  Check(FHasFrame and FShownMultithread and (FShownThreads = 4),
    Format('multi-thread decode 4 threads (mt=%s threads=%d)', [OnOff(FShownMultithread), FShownThreads]));
  Check(FHasFrame and (RasterChecksum(FDisplay) = sumMode1),
    'multi-thread output identical to single-thread');
  chkDecMultithread.Checked := False;
  edDecThreads.Text := '8';
  edSeekFrame.Text := '5';
  btnDecodeClick(nil);
  Check(FHasFrame and (not FShownMultithread) and (FShownThreads = 1),
    'multithread OFF forces 1 thread');
  edDecThreads.Text := '0';
  Check(not DecodeFromEdits(err), 'decode threads 0 rejected');
  Check(Pos('Decode threads', err) > 0, 'threads error names the field: ' + err);
  edDecThreads.Text := '65';
  Check(not DecodeFromEdits(err), 'decode threads 65 rejected');
  chkDecMultithread.Checked := True;
  edDecThreads.Text := '4';
  edDeblockMode.Text := '3';

  // 9) zero-copy read path
  chkCopy.Checked := False;
  edSeekFrame.Text := '7';
  btnDecodeClick(nil);
  Check(FHasFrame and (FShownFrame = 7) and (FDisplay.Width = SampleW) and (FDisplay.Height = SampleH),
    'zero-copy ReadFrame(False) decodes frame 7');
  chkCopy.Checked := True;

  // 10) out-of-range seek rejected
  edSeekFrame.Text := '99999';
  Check(not DecodeFromEdits(err), 'seek frame 99999 rejected');
  Check(Pos('range', err) > 0, 'seek error mentions range: ' + err);

  // 11) Next / Prev buttons
  edSeekFrame.Text := '10';
  btnDecodeClick(nil);
  btnNextClick(nil);
  Check(FHasFrame and (FShownFrame = 11) and (Trim(edSeekFrame.Text) = '11'), 'Next frame -> 11');
  btnPrevClick(nil);
  Check(FHasFrame and (FShownFrame = 10) and (Trim(edSeekFrame.Text) = '10'), 'Prev frame -> 10');

  // 12) fit range validation
  edFitW.Text := '99999';
  Check(not DecodeFromEdits(err), 'fit width 99999 rejected');
  Check(Pos('Fit width', err) > 0, 'fit width error names the field: ' + err);
  edFitW.Text := '0';

  // 13) Generate sample button recreates and opens the clip
  btnGenerateClick(nil);
  Check(FileExists(FInputPath) and (FReader <> nil) and FReader.Opened and
    (FReader.CurrentStream_Total_Frame = SampleFrames),
    'Generate sample button recreates and opens the clip');

  // 14) docs and info labels
  Check(MemoDocs.Lines.Count > 20, Format('docs memo has %d lines (>20)', [MemoDocs.Lines.Count]));
  Check(Pos('DECODER LOOP FILTER', MemoDocs.Text) > 0, 'docs memo describes the decoder loop filter');
  Check(Pos('DEBLOCK MODE', MemoDocs.Text) > 0, 'docs memo describes deblock mode');
  Check(Pos('DECODE THREADS', MemoDocs.Text) > 0, 'docs memo describes decode threads');
  Check(Pos('multi-thread', LowerCase(MemoDocs.Text)) > 0, 'docs memo describes multi-thread decoding');
  Check(Pos('CLICK PATH', MemoDocs.Text) > 0, 'docs memo states purpose and click path');
  msg := lblStreamFrames.Caption;
  Check(Pos(IntToStr(SampleFrames), msg) > 0, 'info label shows frame count: ' + msg);

  Log(Format('===== self test end: %d passed, %d failed =====', [FCheckPass, FCheckFail]));
  Result := FCheckFail = 0;
end;

function T_003_H264_DecoderLabForm.CaptureScreenshot: Boolean;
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

procedure T_003_H264_DecoderLabForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FAppDir := ExtractFilePath(ParamStr(0));
  FPrefix := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  FInputPath := FAppDir + FPrefix + '_input.h264';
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
  FDisplay := TMRaster.Create;
  FViewRaster := TMRaster.Create;
  FBitmap := TBitmap.Create;
  FReader := nil;
  FHasFrame := False;
  FShownFrame := -1;
  FShownKey := False;
  FShownTime := 0;
  FShownViewW := 0;
  FShownViewH := 0;
  FShownLoopFilter := True;
  FShownDeblockMode := 3;
  FShownThreads := 1;
  FShownMultithread := False;
  FLastDecodeMs := 0;
  FCheckPass := 0;
  FCheckFail := 0;

  MemoLog.ReadOnly := True;
  TimerAuto.Enabled := False;
  LoadDocs;
  SetDefaults;
  UpdateInfo;
  Log(Format('%s started, auto=%s', [FPrefix, BoolToStr(FAutoMode, True)]));
end;

procedure T_003_H264_DecoderLabForm.FormDestroy(Sender: TObject);
begin
  TimerAuto.Enabled := False;
  FreeAndNil(FReader);
  FreeAndNil(FDisplay);
  FreeAndNil(FViewRaster);
  FreeAndNil(FBitmap);
  FLog.Free;
end;

procedure T_003_H264_DecoderLabForm.FormShow(Sender: TObject);
var
  err: string;
begin
  if FAutoMode then
    begin
      FAutoStep := 0;
      TimerAuto.Enabled := True;
    end
  else if FileExists(FInputPath) then
    begin
      if OpenStream(FInputPath) then
          DecodeFromEdits(err);
    end
  else
      Log('No input clip yet: click Generate sample to create ' + ExtractFileName(FInputPath));
end;

procedure T_003_H264_DecoderLabForm.btnDecodeClick(Sender: TObject);
var
  err: string;
begin
  DecodeFromEdits(err);
  UpdateUi;
end;

procedure T_003_H264_DecoderLabForm.btnNextClick(Sender: TObject);
var
  target: Int64;
begin
  if FHasFrame then
      target := FShownFrame + 1
  else
      target := 0;
  StepTo(target);
  UpdateUi;
end;

procedure T_003_H264_DecoderLabForm.btnPrevClick(Sender: TObject);
var
  target: Int64;
begin
  if FHasFrame then
      target := FShownFrame - 1
  else
      target := 0;
  StepTo(target);
  UpdateUi;
end;

procedure T_003_H264_DecoderLabForm.btnGenerateClick(Sender: TObject);
var
  err: string;
begin
  if not GenerateSample then
    begin
      lblStatus.Caption := 'sample generation failed';
      Exit;
    end;
  OpenStream(FInputPath);
  edSeekFrame.Text := '0';
  DecodeFromEdits(err);
  UpdateUi;
end;

procedure T_003_H264_DecoderLabForm.btnSelfTestClick(Sender: TObject);
begin
  RunSelfTest;
  UpdateUi;
end;

procedure T_003_H264_DecoderLabForm.UpdateUi;
begin
  UpdateInfo;
  PaintBox.Invalidate;
end;

procedure T_003_H264_DecoderLabForm.pbResize(Sender: TObject);
begin
  PaintBox.Invalidate;
end;

{ Single preview: the decoded frame is drawn scaled (down only) into the area
  below the banner; the banner shows frame / time / key flag / view geometry. }
procedure T_003_H264_DecoderLabForm.pbPaint(Sender: TObject);
var
  c: TCanvas;
  info, hint: string;
  box, dst: TRect;
  boxW, boxH, dw, dh, ox, oy: Integer;
  sc: Double;
  r: TRect;
begin
  c := PaintBox.Canvas;
  c.Brush.Style := bsSolid;
  c.Brush.Color := clBlack;
  c.FillRect(PaintBox.ClientRect);
  c.Font.Name := 'Segoe UI';
  c.Font.Height := -16;
  c.Font.Style := [];
  c.Font.Color := clWhite;

  c.Brush.Color := $303030;
  c.FillRect(Rect(0, BannerH - 1, PaintBox.Width, BannerH));
  c.Brush.Style := bsClear;
  if FHasFrame and (FDisplay.Width > 0) and (FDisplay.Height > 0) then
    begin
      info := Format('frame %d / %d   t=%.3f s   %s   view %dx%d',
        [FShownFrame, FReader.CurrentStream_Total_Frame, FShownTime,
         KeyOrP(FShownKey), FShownViewW, FShownViewH]);
      c.TextRect(Rect(10, 0, PaintBox.Width - 10, BannerH), 10, 12, info);
      c.Brush.Style := bsSolid;

      SyncBitmap(FDisplay, FBitmap);
      box := Rect(PicMargin, PicTop, PaintBox.Width - PicMargin, PaintBox.Height - PicMargin);
      boxW := box.Right - box.Left;
      boxH := box.Bottom - box.Top;
      if (boxW > 4) and (boxH > 4) then
        begin
          if (FDisplay.Width <= boxW) and (FDisplay.Height <= boxH) then
            begin
              dw := FDisplay.Width;
              dh := FDisplay.Height;
            end
          else
            begin
              sc := Min(boxW / FDisplay.Width, boxH / FDisplay.Height);
              dw := Max(1, Round(FDisplay.Width * sc));
              dh := Max(1, Round(FDisplay.Height * sc));
            end;
          ox := box.Left + (boxW - dw) div 2;
          oy := box.Top + (boxH - dh) div 2;
          dst := Rect(ox, oy, ox + dw, oy + dh);
          if (dw = FDisplay.Width) and (dh = FDisplay.Height) then
              c.Draw(ox, oy, FBitmap)
          else
              c.StretchDraw(dst, FBitmap);
          r := Rect(dst.Left - 1, dst.Top - 1, dst.Right + 1, dst.Bottom + 1);
          c.Brush.Style := bsClear;
          c.Pen.Color := $505050;
          c.Rectangle(r);
        end;
    end
  else
    begin
      c.Font.Color := clSilver;
      hint := 'No frame decoded yet.' + sLineBreak +
        'Click "Generate sample" (writes ' + ExtractFileName(FInputPath) +
        ' with GW.h264.Writer)' + sLineBreak +
        'then "Decode frame". "Self test" runs the built-in checks.';
      c.TextRect(Rect(PicMargin, PicTop, PaintBox.Width - PicMargin, PaintBox.Height), 16, 24, hint);
      c.Brush.Style := bsSolid;
    end;
end;

procedure T_003_H264_DecoderLabForm.TimerAutoTimer(Sender: TObject);
begin
  if FAutoBusy then
      Exit;
  FAutoBusy := True;
  try
    case FAutoStep of
      0:
        begin
          RunSelfTest;
          UpdateUi;
          if FCheckFail = 0 then
              AutoRunExitCode := 0
          else
              AutoRunExitCode := 1;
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
