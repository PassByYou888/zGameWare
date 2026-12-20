unit _001_H264_ReaderWriterLabForm;

{ Demo for the standalone H.264 reader / writer libraries (Lazarus / FPC, LCL).
    - X:\h264\GW.h264.Writer.pas  (TH264_Writer)  : synthetic frames -> Annex-B stream
    - X:\h264\GW.h264.Reader.pas  (TH264_Reader)  : Annex-B stream -> frames, seek, FitRect

  The form is designed in the visual designer (.lfm); no control is created in
  code. Every file this demo reads or writes lives next to the executable and
  uses the executable name as prefix:
    <exe>_input.h264   optional start-up clip loaded when the form shows
    <exe>_record.h264  clip produced by "Record 120 frames" and the self test
    <exe>_run.log      log written by "Self test" and auto mode
    <exe>_screen.png   screenshot captured in auto mode
  Run with "-auto" on the command line to execute the self test and the UI
  smoke test, capture the screenshot, close the form and return the result as
  the process exit code. }

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, Types, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  Dialogs,
  Z.Core, Z.PascalStrings, GW.MemoryRaster, Z.MemoryStream, Z.Geometry2D,
  GW.h264.Reader, GW.h264.Writer;

type
  T_001_H264_ReaderWriterLabForm = class(TForm)
    PanelTop: TPanel;
    btnRecord: TButton;
    btnPlay: TButton;
    btnOpen: TButton;
    btnPrevKey: TButton;
    btnNextKey: TButton;
    btnFit: TButton;
    btnSelfTest: TButton;
    PanelBottom: TPanel;
    PanelStatus: TPanel;
    lblClock: TLabel;
    lblStatus: TLabel;
    MemoLog: TMemo;
    PanelInfo: TPanel;
    lblInfoTitle: TLabel;
    lblReaderFile: TLabel;
    lblReaderFormat: TLabel;
    lblReaderRate: TLabel;
    lblReaderFrames: TLabel;
    lblReaderPos: TLabel;
    lblReaderMem: TLabel;
    lblWriterTitle: TLabel;
    lblWriterInfo: TLabel;
    lblWriterSize: TLabel;
    lblHint: TLabel;
    PaintBox: TPaintBox;
    TimerPlay: TTimer;
    TimerAuto: TTimer;
    OpenDlg: TOpenDialog;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormShow(Sender: TObject);
    procedure btnRecordClick(Sender: TObject);
    procedure btnPlayClick(Sender: TObject);
    procedure btnOpenClick(Sender: TObject);
    procedure btnPrevKeyClick(Sender: TObject);
    procedure btnNextKeyClick(Sender: TObject);
    procedure btnFitClick(Sender: TObject);
    procedure btnSelfTestClick(Sender: TObject);
    procedure pbPaint(Sender: TObject);
    procedure pbResize(Sender: TObject);
    procedure TimerPlayTimer(Sender: TObject);
    procedure TimerAutoTimer(Sender: TObject);
  private
    FAppDir: string;
    FPrefix: string;
    FStartupPath: string;
    FRecordPath: string;
    FLogPath: string;
    FScreenPath: string;
    FLog: TStringList;
    FReader: TH264_Reader;
    { Decoded frame handed out by ReadFrame: native BGRA raster at view size. }
    FDisplay: TMRaster;
    { LCL side copy of FDisplay shown through PaintBox.Canvas.Draw. Both store
      32-bit BGRA pixels, so one row copy per painted frame is enough. }
    FBitmap: TBitmap;
    FRecordRaster: TMRaster;
    FHasFrame: Boolean;
    FPlaying: Boolean;
    FFitToWindow: Boolean;
    FAutoMode: Boolean;
    FAutoStep: Integer;
    FLastRecFrames: Integer;
    FLastRecWidth: Integer;
    FLastRecHeight: Integer;
    FLastRecFPS: Integer;
    FLastRecGop: Integer;
    FLastRecQP: Integer;
    FLastRecBytes: Int64;
    FCheckPass: Integer;
    FCheckFail: Integer;
    FSmokeStartFrame: Int64;
    FSmokePlayTick: DWord;
    { Re-entrancy guard for TimerAuto: the smoke test pumps the message loop
      (Application.ProcessMessages) while a step runs, which would otherwise
      fire TimerAuto again in the middle of the step. }
    FAutoBusy: Boolean;
    procedure Log(const s: string);
    function Check(cond: Boolean; const msg: string): Boolean;
    procedure GenerateFrame(r: TMRaster; idx, total: Integer);
    procedure SyncBitmap;
    function ComputePSNR(a, b: TMRaster): Double;
    procedure ApplyFit;
    procedure UpdateInfo;
    procedure RedecodeCurrent;
    procedure OpenStream(const FileName: string);
    function DoRecord(const FileName: string): Boolean;
    procedure PlayNextFrame;
    function CaptureScreenshot: Boolean;
    function RunSelfTest: Boolean;
    procedure RunUISmokeStart;
    procedure RunUISmokeFinish;
  public
    { Public declarations }
  end;

var
  _001_H264_ReaderWriterLabForm: T_001_H264_ReaderWriterLabForm;
  { Exit code returned by the executable after Application.Run. }
  AutoRunExitCode: Integer = 0;

implementation

{$R *.lfm}

{ ============================ small helpers ============================ }

procedure T_001_H264_ReaderWriterLabForm.Log(const s: string);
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

function T_001_H264_ReaderWriterLabForm.Check(cond: Boolean; const msg: string): Boolean;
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

{ Integer (numer * mul) div denom; kept local so the unit does not need
  Winapi.Windows (MulDiv) on every widget set. }
function IntMulDiv(const numer, mul, denom: Integer): Integer;
begin
  if denom <= 0 then
      Result := 0
  else
      Result := (Int64(numer) * Int64(mul)) div Int64(denom);
end;

{ Deterministic synthetic animation: gradient background, bouncing "sun",
  scrolling bright column, bottom progress bar and a 12-bit frame index drawn
  as white blocks in the top-left corner. 320x240 frames encode in milliseconds
  and the exact same pixels are regenerated to verify decoded frames (PSNR). }
procedure T_001_H264_ReaderWriterLabForm.GenerateFrame(r: TMRaster; idx, total: Integer);
var
  x, y, w, h, cx, cy, rad, dx, dy, barW, scanX, bitI, bx: Integer;
  rr, gg, bb: Integer;
begin
  w := r.Width;
  h := r.Height;
  if (w < 32) or (h < 32) then
      Exit;
  r.ReadyBits;
  cx := 20 + Round((w - 40) * (0.5 + 0.5 * Sin(idx * 0.17)));
  cy := 24 + Round((h - 48) * (0.5 + 0.5 * Sin(idx * 0.11 + 1.0)));
  rad := 14 + (idx mod 7);
  barW := IntMulDiv(idx + 1, w, Max(1, total));
  scanX := (idx * 6) mod w;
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
        if (y >= h - 18) and (y < h - 6) then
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
        if (y >= 8) and (y < 20) then
          for bitI := 0 to 11 do
            begin
              bx := 8 + bitI * 16;
              if (x >= bx) and (x < bx + 12) and (((idx shr bitI) and 1) = 1) then
                begin
                  rr := 250; gg := 250; bb := 250;
                end;
            end;
        r[x, y] := RColor(Byte(rr), Byte(gg), Byte(bb), 255);
      end;
end;

{ Copy the BGRA raster into the LCL bitmap that PaintBox.Canvas.Draw accepts.
  TMRaster stores TRColor = packed BGRA (TRColorEntry = TBGRAColorEntry) and a
  Win32 pf32bit TBitmap uses the same byte order, so rows are copied verbatim. }
procedure T_001_H264_ReaderWriterLabForm.SyncBitmap;
var
  y, w, h: Integer;
  src, dst: PByte;
begin
  w := FDisplay.Width;
  h := FDisplay.Height;
  if (w <= 0) or (h <= 0) then
      Exit;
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

function T_001_H264_ReaderWriterLabForm.ComputePSNR(a, b: TMRaster): Double;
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

{ ============================ reader / UI glue ============================ }

{ Layout of the paint surface (shared by ApplyFit and pbPaint):
    band 0..43      status banner drawn as text, never covered by the picture
    area 8..W-8 x 48..H-8  picture area; Fit ON fits the stream into it }
const
  BannerH = 44;
  PicMargin = 8;
  PicTop = 48;

procedure T_001_H264_ReaderWriterLabForm.ApplyFit;
var
  w, h: Integer;
begin
  if (FReader = nil) or (not FReader.Opened) then
      Exit;
  if FFitToWindow then
    begin
      w := PaintBox.Width - PicMargin * 2;
      h := PaintBox.Height - PicTop - PicMargin;
      if w < 2 then
          w := 2;
      if h < 2 then
          h := 2;
      FReader.ResetFit(w, h);
    end
  else
      FReader.ResetFit(0, 0);
end;

procedure T_001_H264_ReaderWriterLabForm.UpdateInfo;
begin
  if (FReader <> nil) and FReader.Opened then
    begin
      lblReaderFile.Caption := 'file: ' + ExtractFileName(FReader.VideoSource.Text);
      lblReaderFormat.Caption := Format('stream: %dx%d  view: %dx%d',
        [FReader.StreamWidth, FReader.StreamHeight, FReader.Width, FReader.Height]);
      lblReaderRate.Caption := Format('rate: %.3f fps (VUI timing=%s)',
        [FReader.PSF, BoolToStr(FReader.PSF_From_Stream, True)]);
      lblReaderFrames.Caption := Format('frames: %d   key frames: %d',
        [FReader.CurrentStream_Total_Frame, FReader.KeyFrameCount]);
      lblReaderPos.Caption := Format('position: frame %d   t=%.3f / %.3f s',
        [FReader.Current_Frame, FReader.Current, FReader.Total]);
      lblReaderMem.Caption := Format('decoded pictures: %.1f KB',
        [FReader.Decoded_Memory_Size / 1024.0]);
      lblClock.Caption := Format('%.3f / %.3f s', [FReader.Current, FReader.Total]);
    end
  else
    begin
      lblReaderFile.Caption := 'file: -';
      lblReaderFormat.Caption := 'stream: -';
      lblReaderRate.Caption := 'rate: -';
      lblReaderFrames.Caption := 'frames: -';
      lblReaderPos.Caption := 'position: -';
      lblReaderMem.Caption := 'decoded pictures: -';
      lblClock.Caption := '0.000 / 0.000 s';
    end;

  if FLastRecFrames > 0 then
    begin
      lblWriterInfo.Caption := Format('%d frames %dx%d @%d  gop=%d qp=%d',
        [FLastRecFrames, FLastRecWidth, FLastRecHeight, FLastRecFPS, FLastRecGop, FLastRecQP]);
      lblWriterSize.Caption := Format('file size: %d bytes (%.1f KB)',
        [FLastRecBytes, FLastRecBytes / 1024.0]);
    end
  else
    begin
      lblWriterInfo.Caption := 'nothing recorded yet';
      lblWriterSize.Caption := 'file size: -';
    end;
end;

procedure T_001_H264_ReaderWriterLabForm.RedecodeCurrent;
var
  idx: Int64;
begin
  if (FReader = nil) or (not FReader.Opened) then
      Exit;
  idx := FReader.Current_Frame;
  if idx < 0 then
      idx := 0;
  FReader.SeekFrame(idx);
  FHasFrame := FReader.ReadFrame(FDisplay, True);
  UpdateInfo;
  PaintBox.Invalidate;
end;

procedure T_001_H264_ReaderWriterLabForm.OpenStream(const FileName: string);
var
  fs: TFileStream;
  fileSize: Int64;
begin
  FPlaying := False;
  TimerPlay.Enabled := False;
  btnPlay.Caption := 'Play';
  FreeAndNil(FReader);
  FHasFrame := False;
  try
    fs := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      fileSize := fs.Size;
    finally
      fs.Free;
    end;
  except
    fileSize := 0;
  end;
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
  ApplyFit;
  FHasFrame := FReader.ReadFrame(FDisplay, True);
  Log(Format('Opened %s: %dx%d @ %.3f fps (VUI=%s), %d frames, %d key frames, %.3f s, %d bytes',
    [ExtractFileName(FileName), FReader.StreamWidth, FReader.StreamHeight, FReader.PSF,
     BoolToStr(FReader.PSF_From_Stream, True), FReader.CurrentStream_Total_Frame,
     FReader.KeyFrameCount, FReader.Total, fileSize]));
  lblStatus.Caption := 'opened ' + ExtractFileName(FileName);
  UpdateInfo;
  PaintBox.Invalidate;
end;

procedure T_001_H264_ReaderWriterLabForm.PlayNextFrame;
begin
  if (FReader = nil) or (not FReader.Opened) then
    begin
      FPlaying := False;
      TimerPlay.Enabled := False;
      btnPlay.Caption := 'Play';
      Exit;
    end;
  if not FReader.ReadFrame(FDisplay, True) then
    begin
      { Loop playback: restart from the first frame and keep playing. }
      FReader.Seek(0);
      if not FReader.ReadFrame(FDisplay, True) then
        begin
          FPlaying := False;
          TimerPlay.Enabled := False;
          btnPlay.Caption := 'Play';
          Exit;
        end;
    end;
  FHasFrame := True;
  UpdateInfo;
  PaintBox.Invalidate;
end;

{ ============================ writer ============================ }

function T_001_H264_ReaderWriterLabForm.DoRecord(const FileName: string): Boolean;
const
  RecW = 320;
  RecH = 240;
  RecFrames = 120;
  RecFPS = 30;
  RecGop = 30;
  RecQP = 26;
var
  writer: TH264_Writer;
  i: Integer;
begin
  Result := False;
  lblStatus.Caption := 'recording...';
  writer := TH264_Writer.Create(TPascalString(FileName));
  try
    if not writer.OpenH264Codec(RecW, RecH, RecFPS, RecGop, 0, RecQP) then
      begin
        Log('Writer open failed: ' + string(writer.LastError));
        Exit;
      end;
    FRecordRaster.SetSize(RecW, RecH);
    for i := 0 to RecFrames - 1 do
      begin
        GenerateFrame(FRecordRaster, i, RecFrames);
        if not writer.EncodeRaster(FRecordRaster) then
          begin
            Log(Format('Writer encode failed at frame %d: %s', [i, string(writer.LastError)]));
            Exit;
          end;
      end;
    writer.Flush;
    FLastRecFrames := writer.EncodeNum;
    FLastRecWidth := writer.LastWidth;
    FLastRecHeight := writer.LastHeight;
    FLastRecFPS := writer.LastPSF;
    FLastRecGop := RecGop;
    FLastRecQP := RecQP;
    FLastRecBytes := writer.Size;
    Log(Format('Recorded %d frames %dx%d @%d fps gop=%d qp=%d -> %s (%d bytes)',
      [FLastRecFrames, FLastRecWidth, FLastRecHeight, FLastRecFPS, RecGop, RecQP,
       ExtractFileName(FileName), FLastRecBytes]));
    lblStatus.Caption := Format('recorded %d frames', [FLastRecFrames]);
    Result := True;
  finally
    writer.Free;
    UpdateInfo;
    PaintBox.Invalidate;
  end;
end;

{ ============================ self test ============================ }

function T_001_H264_ReaderWriterLabForm.RunSelfTest: Boolean;
const
  TestW = 320;
  TestH = 240;
  TestFrames = 120;
  TestFPS = 30;
var
  rd: TH264_Reader;
  bad: TH264_Reader;
  writer: TH264_Writer;
  ms: TMS64;
  rCheck, rView, src: TMRaster;
  i: Int64;
  okAll, orderOk: Boolean;
  psnrSum, psnrAvg, psnrMin, p: Double;
  totalFrames: Int64;
begin
  FCheckPass := 0;
  FCheckFail := 0;
  Log('===== self test start =====');

  // ---- 1) writer: record deterministic clip to the exe directory
  Check(DoRecord(FRecordPath), 'writer records clip ' + ExtractFileName(FRecordPath));
  Check(FileExists(FRecordPath), 'recorded file exists');
  Check(FLastRecBytes > 1000, Format('recorded file size=%d bytes (>1000)', [FLastRecBytes]));

  // ---- 2) reader metadata
  rd := TH264_Reader.Create(TPascalString(FRecordPath));
  try
    Check(rd.Opened, 'reader opens recorded clip');
    if not rd.Opened then
      begin
        Log('reader error: ' + string(rd.LastError));
        Log(Format('===== self test end: %d passed, %d failed =====', [FCheckPass, FCheckFail]));
        Result := False;
        Exit;
      end;
    Check((rd.StreamWidth = TestW) and (rd.StreamHeight = TestH),
      Format('stream geometry %dx%d', [rd.StreamWidth, rd.StreamHeight]));
    Check(Abs(rd.PSF - TestFPS) < 0.01, Format('stream PSF=%.3f (expect %d)', [rd.PSF, TestFPS]));
    Check(rd.PSF_From_Stream, 'PSF read from SPS VUI timing');
    totalFrames := rd.CurrentStream_Total_Frame;
    Check(totalFrames = TestFrames, Format('indexed frames=%d (expect %d)', [totalFrames, TestFrames]));
    Check(Abs(rd.Total - TestFrames / TestFPS) < 0.001, Format('duration=%.4f s', [rd.Total]));
    Check(rd.KeyFrameCount = 4, Format('key frames=%d (expect 4)', [rd.KeyFrameCount]));
    Check(rd.Frame_Is_KeyFrame(0) and (not rd.Frame_Is_KeyFrame(1)) and
      rd.Frame_Is_KeyFrame(30) and rd.Frame_Is_KeyFrame(60) and rd.Frame_Is_KeyFrame(90),
      'key frame layout 0/30/60/90');

    // ---- 3) sequential decode + PSNR against regenerated source
    rCheck := TMRaster.Create;
    src := TMRaster.Create;
    src.SetSize(TestW, TestH);
    okAll := True;
    orderOk := True;
    psnrSum := 0;
    psnrMin := 999;
    for i := 0 to totalFrames - 1 do
      begin
        if not rd.ReadFrame(rCheck, True) then
          begin
            okAll := False;
            Break;
          end;
        if rd.Current_Frame <> i then
            orderOk := False;
        if (rCheck.Width <> TestW) or (rCheck.Height <> TestH) then
            okAll := False;
        GenerateFrame(src, i, TestFrames);
        p := ComputePSNR(src, rCheck);
        psnrSum := psnrSum + p;
        if p < psnrMin then
            psnrMin := p;
      end;
    psnrAvg := psnrSum / Max(1, totalFrames);
    Check(okAll, 'all frames decoded');
    Check(orderOk, 'Current_Frame increments 0..' + IntToStr(totalFrames - 1));
    Check(psnrMin > 22.0, Format('min PSNR=%.2f dB (>22)', [psnrMin]));
    Check(psnrAvg > 26.0, Format('avg PSNR=%.2f dB (>26)', [psnrAvg]));
    Check(rd.Decoded_Memory_Size > 0, Format('Decoded_Memory_Size=%d', [rd.Decoded_Memory_Size]));
    Check((rd.Decoded_Image <> nil) and (rd.Decoded_Raster <> nil) and
      (rd.Decoded_Raster.Width = TestW), 'Decoded_Image / Decoded_Raster at native size');
    Check(not rd.ReadFrame(rCheck, True), 'EOF returns False');

    // ---- 4) SeekFrame to a non-key frame (pre-roll from key 30)
    rd.SeekFrame(47);
    Check(rd.ReadFrame(rCheck, True) and (rd.Current_Frame = 47), 'SeekFrame(47) -> frame 47');
    GenerateFrame(src, 47, TestFrames);
    p := ComputePSNR(src, rCheck);
    Check(p > 22.0, Format('frame 47 PSNR=%.2f', [p]));
    Check(rd.ReadFrame(rCheck, True) and (rd.Current_Frame = 48), 'next after seek is frame 48');

    // ---- 5) Seek in seconds (2.0 s at 30 fps -> frame 60, key frame)
    rd.Seek(2.0);
    Check(rd.Current_Frame = 60, Format('Seek(2.0) lands on frame %d', [rd.Current_Frame]));
    Check(rd.ReadFrame(rCheck, True) and (rd.Current_Frame = 60), 'ReadFrame after Seek(2.0) is 60');
    GenerateFrame(src, 60, TestFrames);
    p := ComputePSNR(src, rCheck);
    Check(p > 22.0, Format('frame 60 PSNR=%.2f', [p]));

    // ---- 6) ResetFit keeps aspect ratio, restores native, Decoded_Raster stays native
    rd.ResetFit(160, 120);
    Check((rd.Width = 160) and (rd.Height = 120), Format('ResetFit(160,120) -> %dx%d', [rd.Width, rd.Height]));
    rd.Seek(0);
    Check(rd.ReadFrame(rCheck, True) and (rCheck.Width = 160) and (rCheck.Height = 120),
      Format('fitted raster %dx%d', [rCheck.Width, rCheck.Height]));
    Check(rd.Decoded_Raster.Width = TestW, 'Decoded_Raster still native');
    rd.ResetFit(100, 100);
    Check((rd.Width = 100) and (rd.Height = 75), Format('ResetFit(100,100) aspect -> %dx%d', [rd.Width, rd.Height]));
    rd.ResetFit(0, 0);
    Check((rd.Width = TestW) and (rd.Height = TestH), Format('ResetFit(0,0) -> %dx%d', [rd.Width, rd.Height]));
    rd.Seek(0);
    Check(rd.ReadFrame(rCheck, True) and (rCheck.Width = TestW) and (rCheck.Height = TestH),
      'native raster restored');

    // ---- 7) zero-copy view path (RasterizationCopy_ = False)
    rView := TMRaster.Create;
    rd.SeekFrame(63);
    Check(rd.ReadFrame(rView, False) and (rd.Current_Frame = 63), 'zero-copy ReadFrame frame 63');
    GenerateFrame(src, 63, TestFrames);
    p := ComputePSNR(src, rView);
    Check((rView.Width = TestW) and (p > 22.0), Format('zero-copy frame 63 PSNR=%.2f', [p]));
    Check(rd.ReadFrame(rView, False) and (rd.Current_Frame = 64), 'zero-copy next frame 64');
    GenerateFrame(src, 64, TestFrames);
    p := ComputePSNR(src, rView);
    Check(p > 22.0, Format('zero-copy frame 64 PSNR=%.2f', [p]));
    rView.Free;
    src.Free;
    rCheck.Free;
  finally
    rd.Free;
  end;

  // ---- 8) negative paths
  bad := TH264_Reader.Create(TPascalString(FAppDir + FPrefix + '_missing.h264'));
  try
    Check((not bad.Opened) and (bad.LastError <> ''), 'missing file rejected: ' + string(bad.LastError));
  finally
    bad.Free;
  end;
  ms := TMS64.Create;
  writer := TH264_Writer.Create(ms);
  try
    Check(not writer.OpenH264Codec(101, 100, 25), 'writer rejects odd width');
    Check(writer.LastError <> '', 'writer LastError: ' + string(writer.LastError));
  finally
    writer.Free;
    ms.Free;
  end;

  // ---- 9) leave the main UI reader showing a decoded frame for the screenshot
  OpenStream(FRecordPath);
  if (FReader <> nil) and FReader.Opened then
    begin
      FReader.SeekFrame(60);
      FHasFrame := FReader.ReadFrame(FDisplay, True);
      UpdateInfo;
      PaintBox.Invalidate;
    end;

  Result := FCheckFail = 0;
  Log(Format('===== self test end: %d passed, %d failed -> %s =====',
    [FCheckPass, FCheckFail, BoolToStr(Result, True)]));
  lblStatus.Caption := Format('self test: %d passed, %d failed', [FCheckPass, FCheckFail]);
end;

{ ============================ UI smoke test ============================

  Auto mode drives the same event handlers the buttons are bound to, so every
  interactive path is exercised without a human at the mouse. Playback has to
  run through the real message loop (the timer and paintings are live), so the
  smoke test is split over two TimerAuto ticks instead of pumping messages from
  inside a handler. Resizing the client area checks that the Align layout, the
  Anchors of the labels and the reader FitRect all follow the window. }
procedure T_001_H264_ReaderWriterLabForm.RunUISmokeStart;
var
  availW, availH: Integer;
begin
  Log('===== UI smoke start =====');
  if (FReader = nil) or (not FReader.Opened) then
    begin
      Check(False, 'UI smoke needs an opened stream');
      Exit;
    end;
  Log(Format('paintbox %dx%d  panelInfo %dx%d', [PaintBox.Width, PaintBox.Height, PanelInfo.Width, PanelInfo.Height]));

  // Fit toggle OFF -> native size, then ON -> fitted inside the picture area.
  btnFitClick(Self);
  Check((btnFit.Caption = 'Fit: OFF') and (FReader.Width = FReader.StreamWidth) and
    (FReader.Height = FReader.StreamHeight), Format('Fit OFF -> native %dx%d', [FReader.Width, FReader.Height]));
  btnFitClick(Self);
  availW := PaintBox.Width - PicMargin * 2;
  availH := PaintBox.Height - PicTop - PicMargin;
  Check((btnFit.Caption = 'Fit: ON') and (FReader.Width <= availW) and (FReader.Height <= availH) and
    (FReader.Width > FReader.StreamWidth) and
    (Abs(FReader.Width / FReader.Height - FReader.StreamWidth / FReader.StreamHeight) < 0.02),
    Format('Fit ON -> view %dx%d in area %dx%d', [FReader.Width, FReader.Height, availW, availH]));

  // Key navigation buttons: 45 -> next key 60 -> prev key 30.
  FReader.SeekFrame(45);
  FHasFrame := FReader.ReadFrame(FDisplay, True);
  btnNextKeyClick(Self);
  Check((FReader.Current_Frame = 60) and FReader.Frame_Is_KeyFrame(FReader.Current_Frame),
    Format('Next key from 45 -> %d', [FReader.Current_Frame]));
  btnPrevKeyClick(Self);
  Check((FReader.Current_Frame = 30) and FReader.Frame_Is_KeyFrame(FReader.Current_Frame),
    Format('Prev key from 60 -> %d', [FReader.Current_Frame]));

  // Start playback; the next TimerAuto tick verifies it advanced and pauses.
  FSmokeStartFrame := FReader.Current_Frame;
  btnPlayClick(Self);
  FSmokePlayTick := GetTickCount;
  Check(FPlaying and TimerPlay.Enabled and (btnPlay.Caption = 'Pause'), 'Play starts timer');
end;

procedure T_001_H264_ReaderWriterLabForm.RunUISmokeFinish;
begin
  // Playback ran through the normal message loop and TimerPlay ticks.
  Check((FReader <> nil) and (FReader.Current_Frame <> FSmokeStartFrame),
    Format('playback advanced %d -> %d', [FSmokeStartFrame, FReader.Current_Frame]));
  btnPlayClick(Self);
  Check((not FPlaying) and (not TimerPlay.Enabled) and (btnPlay.Caption = 'Play'), 'Pause stops timer');
  Check(FHasFrame, 'display raster present after pause');

  // Record button: full writer -> reader round trip from the UI handler.
  btnRecordClick(Self);
  Check((FReader <> nil) and FReader.Opened and (FReader.CurrentStream_Total_Frame = 120) and
    (FReader.Current_Frame = 0) and (FLastRecBytes > 1000),
    Format('Record button -> %d frames, %d bytes, current=%d',
    [FReader.CurrentStream_Total_Frame, FLastRecBytes, FReader.Current_Frame]));

  // Client area resize: Align / Anchors layout and the reader refit must follow.
  btnFitClick(Self); // to OFF first: the resize must re-apply Fit: ON below
  btnFitClick(Self); // back to ON
  Self.ClientWidth := 960;
  Self.ClientHeight := 640;
  Application.ProcessMessages;
  Check((Abs(PaintBox.Width - (960 - PanelInfo.Width)) < 2) and
    (Abs(PaintBox.Height - (640 - PanelTop.Height - PanelBottom.Height)) < 2) and
    (PanelTop.Width = 960) and (PanelBottom.Width = 960) and (PanelInfo.Height = PaintBox.Height),
    Format('resize 960x640 -> paintbox %dx%d top %d bottom %d info %dx%d',
    [PaintBox.Width, PaintBox.Height, PanelTop.Width, PanelBottom.Width, PanelInfo.Width, PanelInfo.Height]));
  Check((Abs(PaintBox.Width - 620) < 2) and (Abs(PaintBox.Height - 392) < 2),
    Format('resize 960x640 -> paintbox %dx%d (expect 620x392)', [PaintBox.Width, PaintBox.Height]));
  Check((FReader.Height = 336) and (FReader.Width >= 444) and (FReader.Width <= 452),
    Format('reader refit on resize -> view %dx%d (expect 448x336)', [FReader.Width, FReader.Height]));
  Self.ClientWidth := 1180;
  Self.ClientHeight := 760;
  Application.ProcessMessages;
  Check((Abs(PaintBox.Width - 840) < 2) and (Abs(PaintBox.Height - 512) < 2),
    Format('restore 1180x760 -> paintbox %dx%d (expect 840x512)', [PaintBox.Width, PaintBox.Height]));
  Check((FReader.Height = 456) and (FReader.Width >= 604) and (FReader.Width <= 612),
    Format('reader refit on restore -> view %dx%d (expect 608x456)', [FReader.Width, FReader.Height]));

  // Leave a clean, meaningful frame on screen for the screenshot.
  if (FReader <> nil) and FReader.Opened then
    begin
      FReader.SeekFrame(60);
      FHasFrame := FReader.ReadFrame(FDisplay, True);
      UpdateInfo;
      PaintBox.Invalidate;
    end;
  Log(Format('===== UI smoke end: %d passed, %d failed (total) =====', [FCheckPass, FCheckFail]));
end;

{ ============================ screenshot / auto mode ============================ }

function T_001_H264_ReaderWriterLabForm.CaptureScreenshot: Boolean;
var
  shot: TBitmap;
  png: TMRaster;
  x, y, w, h: Integer;
  src: PByte;
begin
  Result := False;
  try
    { TCustomForm.GetFormImage paints the whole form, child controls included,
      into a bitmap; the TPaintBox OnPaint handler draws the decoded frame. }
    shot := GetFormImage;
    try
      { LCL TBitmap.SaveToFile writes BMP bytes even for a .png name on this
        widget set, so the pixels are handed to GW.MemoryRaster, whose PNG
        encoder is part of the Z library and always writes a real PNG.
        The bitmap format is read as is; switching PixelFormat on a live
        bitmap can drop its pixels on some widget sets. }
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

procedure T_001_H264_ReaderWriterLabForm.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  FAppDir := ExtractFilePath(ParamStr(0));
  FPrefix := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  FStartupPath := FAppDir + FPrefix + '_input.h264';
  FRecordPath := FAppDir + FPrefix + '_record.h264';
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
  FBitmap := TBitmap.Create;
  FRecordRaster := TMRaster.Create;
  FReader := nil;
  FHasFrame := False;
  FPlaying := False;
  FFitToWindow := True;
  FLastRecFrames := 0;
  FCheckPass := 0;
  FCheckFail := 0;

  MemoLog.ReadOnly := True;
  TimerPlay.Enabled := False;
  TimerAuto.Enabled := False;
  UpdateInfo;
  Log(Format('%s started, auto=%s', [FPrefix, BoolToStr(FAutoMode, True)]));
end;

procedure T_001_H264_ReaderWriterLabForm.FormDestroy(Sender: TObject);
begin
  TimerPlay.Enabled := False;
  TimerAuto.Enabled := False;
  FreeAndNil(FReader);
  FreeAndNil(FDisplay);
  FreeAndNil(FBitmap);
  FreeAndNil(FRecordRaster);
  FLog.Free;
end;

procedure T_001_H264_ReaderWriterLabForm.FormShow(Sender: TObject);
begin
  if FAutoMode then
    begin
      { Let the form paint once, then run the self test from the timer. }
      FAutoStep := 0;
      TimerAuto.Enabled := True;
    end
  else if FileExists(FStartupPath) then
      OpenStream(FStartupPath);
end;

procedure T_001_H264_ReaderWriterLabForm.btnRecordClick(Sender: TObject);
begin
  if DoRecord(FRecordPath) then
      OpenStream(FRecordPath);
end;

procedure T_001_H264_ReaderWriterLabForm.btnPlayClick(Sender: TObject);
begin
  if (FReader = nil) or (not FReader.Opened) then
      Exit;
  FPlaying := not FPlaying;
  TimerPlay.Enabled := FPlaying;
  if FPlaying then
      btnPlay.Caption := 'Pause'
  else
      btnPlay.Caption := 'Play';
  if FPlaying then
      lblStatus.Caption := 'playing'
  else
      lblStatus.Caption := 'paused';
end;

procedure T_001_H264_ReaderWriterLabForm.btnOpenClick(Sender: TObject);
begin
  OpenDlg.FileName := '';
  if OpenDlg.Execute then
      OpenStream(OpenDlg.FileName);
end;

procedure T_001_H264_ReaderWriterLabForm.btnPrevKeyClick(Sender: TObject);
var
  i, cur: Int64;
begin
  if (FReader = nil) or (not FReader.Opened) then
      Exit;
  cur := FReader.Current_Frame;
  if cur < 0 then
      cur := 0;
  { Step back from the current position (or from the frame just before cur if
    cur itself is a key frame) to the nearest earlier key frame. }
  i := cur - 1;
  if (cur > 0) and FReader.Frame_Is_KeyFrame(cur) and (not FReader.Frame_Is_KeyFrame(cur - 1)) then
      i := cur - 1;
  while (i > 0) and (not FReader.Frame_Is_KeyFrame(i)) do
      dec(i);
  if not FReader.Frame_Is_KeyFrame(i) then
      i := 0;
  FReader.SeekFrame(i);
  FHasFrame := FReader.ReadFrame(FDisplay, True);
  UpdateInfo;
  PaintBox.Invalidate;
end;

procedure T_001_H264_ReaderWriterLabForm.btnNextKeyClick(Sender: TObject);
var
  i, cur, last: Int64;
begin
  if (FReader = nil) or (not FReader.Opened) then
      Exit;
  cur := FReader.Current_Frame;
  if cur < 0 then
      cur := 0;
  last := FReader.CurrentStream_Total_Frame - 1;
  i := cur + 1;
  while (i <= last) and (not FReader.Frame_Is_KeyFrame(i)) do
      inc(i);
  if i > last then
      i := last;
  FReader.SeekFrame(i);
  FHasFrame := FReader.ReadFrame(FDisplay, True);
  UpdateInfo;
  PaintBox.Invalidate;
end;

procedure T_001_H264_ReaderWriterLabForm.btnFitClick(Sender: TObject);
begin
  FFitToWindow := not FFitToWindow;
  if FFitToWindow then
      btnFit.Caption := 'Fit: ON'
  else
      btnFit.Caption := 'Fit: OFF';
  if (FReader <> nil) and FReader.Opened then
    begin
      ApplyFit;
      RedecodeCurrent;
    end;
end;

procedure T_001_H264_ReaderWriterLabForm.btnSelfTestClick(Sender: TObject);
begin
  RunSelfTest;
  PaintBox.Invalidate;
end;

procedure T_001_H264_ReaderWriterLabForm.pbPaint(Sender: TObject);
var
  c: TCanvas;
  aw, ah, dw, dh, ox, oy: Integer;
  info, hint: string;
  r: TRect;
  flag: string;
begin
  c := PaintBox.Canvas;
  c.Brush.Style := bsSolid;
  c.Brush.Color := clBlack;
  c.FillRect(PaintBox.ClientRect);
  c.Font.Name := 'Segoe UI';
  c.Font.Height := -16;
  c.Font.Style := [];
  c.Font.Color := clWhite;

  if FHasFrame and (FReader <> nil) and (FReader.Opened) and
    (FDisplay.Width > 0) and (FDisplay.Height > 0) then
    begin
      SyncBitmap;
      aw := PaintBox.Width - PicMargin * 2;
      ah := PaintBox.Height - PicTop - PicMargin;
      dw := FDisplay.Width;
      dh := FDisplay.Height;
      ox := PicMargin + (aw - dw) div 2;
      oy := PicTop + (ah - dh) div 2;
      if ox < PicMargin then
          ox := PicMargin;
      if oy < PicTop then
          oy := PicTop;
      c.Draw(ox, oy, FBitmap);

      { Top banner: frame number, presentation time, key flag and fit state.
        It lives in its own band above the picture, so it never hides pixels. }
      c.Brush.Color := clBlack;
      r := Rect(0, 0, PaintBox.Width, BannerH);
      c.FillRect(r);
      r := Rect(8, BannerH - 1, PaintBox.Width, BannerH);
      c.Brush.Color := $303030;
      c.FillRect(r);
      if FReader.Frame_Is_KeyFrame(FReader.Current_Frame) then
          flag := 'KEY'
      else
          flag := 'P';
      if FFitToWindow then
          info := Format('frame %d / %d    t = %.3f s    %s    fit (%dx%d)',
            [FReader.Current_Frame, FReader.CurrentStream_Total_Frame, FReader.Current, flag, dw, dh])
      else
          info := Format('frame %d / %d    t = %.3f s    %s    native (%dx%d)',
            [FReader.Current_Frame, FReader.CurrentStream_Total_Frame, FReader.Current, flag, dw, dh]);
      c.Brush.Style := bsClear;
      c.Font.Color := clWhite;
      c.TextOut(12, 12, info);
      c.Brush.Style := bsSolid;
    end
  else
    begin
      c.Brush.Style := bsClear;
      c.Font.Color := clSilver;
      hint := 'No stream loaded. Click "Record 120 frames" to create a clip with GW.h264.Writer,' + sLineBreak +
        'or "Open..." to pick a .h264 file. "Self test" runs the built-in checks in the log below.';
      c.TextRect(Rect(PicMargin, 0, PaintBox.Width - PicMargin, PaintBox.Height), 16, 24, hint);
      c.Brush.Style := bsSolid;
    end;
end;

procedure T_001_H264_ReaderWriterLabForm.pbResize(Sender: TObject);
begin
  { Keep the fitted view in sync with the new surface size. The reader stays
    at its last decoded frame; RedecodeCurrent re-reads it at the new size. }
  if (FReader <> nil) and FReader.Opened and FFitToWindow then
    begin
      ApplyFit;
      RedecodeCurrent;
    end;
  PaintBox.Invalidate;
end;

procedure T_001_H264_ReaderWriterLabForm.TimerPlayTimer(Sender: TObject);
begin
  try
    if FPlaying then
        PlayNextFrame;
  except
    on e: Exception do
      begin
        FPlaying := False;
        TimerPlay.Enabled := False;
        btnPlay.Caption := 'Play';
        Log('[FAIL] playback exception: ' + e.Message);
      end;
  end;
end;

procedure T_001_H264_ReaderWriterLabForm.TimerAutoTimer(Sender: TObject);
begin
  { TimerAuto stays enabled during the whole run; the re-entrancy guard makes
    sure nested ticks pumped by Application.ProcessMessages are ignored. }
  if FAutoBusy then
      Exit;
  FAutoBusy := True;
  try
    case FAutoStep of
      0:
        begin
          RunSelfTest;
          RunUISmokeStart;
          FAutoStep := 10;
        end;
      10:
        begin
          { Playback runs through the normal message loop: wait until at least
            500 ms passed since Play was pressed, then verify. Never pump
            messages in a loop here: while a 33 ms timer is active the queue
            may never drain and ProcessMessages would not return. }
          if GetTickCount - FSmokePlayTick >= 500 then
            begin
              Log(Format('[auto] playback ran %d ms, frame %d -> %d',
                [GetTickCount - FSmokePlayTick, FSmokeStartFrame,
                 FReader.Current_Frame]));
              RunUISmokeFinish;
              if FCheckFail = 0 then
                  AutoRunExitCode := 0
              else
                  AutoRunExitCode := 1;
              PaintBox.Invalidate;
              Application.ProcessMessages;
              FAutoStep := 1;
            end;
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
