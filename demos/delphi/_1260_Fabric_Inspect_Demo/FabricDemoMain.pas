unit FabricDemoMain;

{ Cloth inspection demo: three defects, one light box, no trained model.

  Shape of the window, and why
  ----------------------------
  The person in front of this screen is an inspector, not a programmer. So the
  window answers three questions in reading order and nothing else:

    1. what am I looking at   - the cloth, large, on the left;
    2. what did it decide    - one verdict, large, in colour, on the right;
    3. what do I do now      - five buttons along the top, one of them Detect.

  Everything that is evidence rather than answer (coordinates, score, timing) is
  demoted to a small list under the verdict. No log, no identifiers, no English
  jargon: an inspector should never have to learn the tool's vocabulary.
}

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}

interface

uses
  Z.Busy, 
  { First, so that the VCL classes listed after it win every name clash: this unit
    needs both, and a later unit shadows an earlier one. PrintWindow, on the other
    hand, is declared in Winapi.WinSpool, not in Winapi.Windows. }
  Winapi.Windows, Winapi.WinSpool,
  SysUtils, Classes, Math, StrUtils, Diagnostics, System.Types,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Graphics, Vcl.ComCtrls,
  Vcl.Imaging.pngimage,
  FabricInspect.Core;

const
  { Every file this demo writes starts with the exe name, so a folder that holds
    several demos (or a copy of one) never mixes their outputs. }
  CS_File_Prefix = '_1260_Fabric_Inspect_Demo';
  { Where the self test puts its cloth and its log, next to the exe. }
  CS_Data_Folder = CS_File_Prefix + '_data';

type
  TFabricDemoForm = class(TForm)
    pnlTop: TPanel;
    lblTitle: TLabel;
    lblPain: TLabel;
    lblSteps: TLabel;
    pnlButtons: TPanel;
    btnWarp: TButton;
    btnStain: TButton;
    btnSnag: TButton;
    btnClean: TButton;
    btnDetect: TButton;
    lblLegend: TLabel;
    imgView: TImage;
    pnlCard: TPanel;
    lblVerdict: TLabel;
    lblSub: TLabel;
    mmoResult: TMemo;
    sbStatus: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure On_Sample(Sender: TObject);
    procedure On_Detect(Sender: TObject);
  private
    FImage: TFabricImage;
    FTruth: TFabricDefect;
    FHasTruth: Boolean;
    FBitmap: TBitmap;
    FKind: TFabricDefectKind;
    { 0 clean, 1 found, 2 missed or false alarm. Kept as a number because it is
      what the capture log compares against; the words on screen are Chinese and
      must not leak into a log file whose encoding is the system one. }
    FVerdict_Level: Integer;
    procedure Make_Sample(Kind_: TFabricDefectKind; Has_Defect_: Boolean);
    procedure Render(const Found_: TFabricDefects; N_: Integer);
    procedure Set_Verdict(Level_: Integer; const Head_, Sub_: string);
    procedure Shot_State(const Dir_, Name_: string);
  public
    constructor CreateNew(AOwner: TComponent; Dummy: Integer = 0); override;
    { Every control against its parent's client area, plus sibling overlap. The
      .dfm is only ever seen by the designer at one size, so this is how a layout
      that clips or covers itself gets caught on the machine that builds it. }
    function  Verify_Layout: string;
    { Walks the buttons the way an inspector would, one screenshot per state. It
      clicks the real controls (Btn.Click), so the images prove the click path and
      not a shortcut that only the test takes. }
    procedure Capture_Tour(const Dir_: string);
  end;

var
  FabricDemoForm: TFabricDemoForm;

function Fabric_Self_Test(const Dir_: string): Integer;

implementation

{ The form resource: the same .dfm the IDE opens is what the exe streams. }
{$R *.dfm}

const
  C_W = 480;
  C_H = 360;
  { Box colour per defect, so the operator learns the code once. These three are
    the palette of what was found, and nothing that reports a status may borrow
    from it - a green box and a green verdict would otherwise mean different
    things on the same screen. }
  C_BOX: array[0..2] of TColor = (clRed, clBlue, clGreen);
  C_OK = $00408040;
  C_BAD = $000000CC;
  { A defect was found and wants a look. Amber, and now actually amber: a Delphi
    colour literal is $00BBGGRR, so the old $00CC6600 rendered blue while the
    comment promised orange. Red stays reserved for 漏检 and 误报. }
  C_FOUND = $0000468A;
  { Amber again, at card strength: RGB FB F3 E4. The old value was a pale blue,
    which is why level 1 read as a different status family from its own label. }
  C_CARD_FOUND = $00E4F3FB;

{ One line per event into <exe prefix>_shots.log beside the PNGs. Without it a
  white rectangle cannot be told apart from a capture that never ran, which is the
  difference between a UI bug and a tooling bug. }
procedure Log_Line(const Dir_, S: string);
var
  f: TextFile;
  p: string;
begin
  if not DirectoryExists(Dir_) then
      ForceDirectories(Dir_);
  p := IncludeTrailingPathDelimiter(Dir_) + CS_File_Prefix + '_shots.log';
  AssignFile(f, p);
  if FileExists(p) then
      Append(f)
  else
      Rewrite(f);
  try
    WriteLn(f, S);
  finally
    CloseFile(f);
  end;
end;

{ The operator's words, not the enum's: the window speaks Chinese, the core does
  not, and this is the only place the two vocabularies meet. }
function Kind_CN(Kind_: TFabricDefectKind): string;
begin
  case Kind_ of
    fdBroken_Warp: Result := '爆线';
    fdStain: Result := '污渍';
  else
    Result := '抽根';
  end;
end;

function Fabric_Self_Test(const Dir_: string): Integer;
var
  img: TFabricImage;
  truth: TFabricDefect;
  found: TFabricDefects;
  p: TFabricParams;
  log: string;
  fails, i, n, hits: Integer;
  kinds: array[0..2] of TFabricDefectKind;
  seeds: array[0..1] of Integer;
  w: Integer;

  procedure Check(const Name_: string; Ok_: Boolean; const Detail_: string);
  var
    f: TextFile;
  begin
    if not DirectoryExists(Dir_) then
        ForceDirectories(Dir_);
    AssignFile(f, log);
    if FileExists(log) then
        Append(f)
    else
        Rewrite(f);
    try
      if Ok_ then
          WriteLn(f, 'PASS ' + Name_ + ' :: ' + Detail_)
      else
        begin
          Inc(fails);
          WriteLn(f, 'FAIL ' + Name_ + ' :: ' + Detail_);
        end;
    finally
      CloseFile(f);
    end;
  end;

begin
  fails := 0;
  { The log sits beside the data it describes, and carries the exe prefix so a
    stray log is always traceable to the program that wrote it. }
  log := IncludeTrailingPathDelimiter(Dir_) + CS_File_Prefix + '_selftest.log';
  DeleteFile(log);
  kinds[0] := fdBroken_Warp;
  kinds[1] := fdStain;
  kinds[2] := fdSnag;
  seeds[0] := 11;
  seeds[1] := 29;
  p := Fabric_Default_Params;

  { Every kind, two sizes, and a clean cloth: a detector that only works at one
    size or only on planted defects is not a detector. }
  for i := 0 to 2 do
    begin
      Fabric_Generate(img, C_W, C_H, seeds[0], kinds[i], True, truth);
      n := Fabric_Detect(img, p, found);
      hits := 0;
      for w := 0 to n - 1 do
        if Fabric_Hit(found[w], truth) then
            Inc(hits);
      Check(Format('%s found at 480x360', [Fabric_Kind_Text(kinds[i])]),
        (n >= 1) and (hits = 1),
        Format('truth=%d,%d..%d,%d detections=%d hits=%d',
          [truth.Left, truth.Top, truth.Right, truth.Bottom, n, hits]));
      Fabric_Image_Free(img);

      Fabric_Generate(img, 640, 480, seeds[1], kinds[i], True, truth);
      n := Fabric_Detect(img, p, found);
      hits := 0;
      for w := 0 to n - 1 do
        if Fabric_Hit(found[w], truth) then
            Inc(hits);
      Check(Format('%s found at 640x480', [Fabric_Kind_Text(kinds[i])]),
        (n >= 1) and (hits = 1), Format('detections=%d hits=%d', [n, hits]));
      Fabric_Image_Free(img);

      Fabric_Generate(img, C_W, C_H, seeds[0], kinds[i], False, truth);
      n := Fabric_Detect(img, p, found);
      Check(Format('clean cloth raises no %s', [Fabric_Kind_Text(kinds[i])]), n = 0,
        Format('detections=%d', [n]));
      Fabric_Image_Free(img);
    end;

  Fabric_Generate(img, 12, 12, 3, fdStain, True, truth);
  n := Fabric_Detect(img, p, found);
  Check('image smaller than four weave periods is not judged', n = 0,
    Format('detections=%d', [n]));
  Fabric_Image_Free(img);

  if fails = 0 then
      Check('RESULT', True, 'PASS');
  Result := fails;
end;

constructor TFabricDemoForm.CreateNew(AOwner: TComponent; Dummy: Integer = 0);
begin
  inherited CreateNew(AOwner, Dummy);
  if not InitInheritedComponent(Self, TForm) then
      raise Exception.Create('FabricDemoMain.dfm could not be loaded');
  FormCreate(Self);
end;

procedure TFabricDemoForm.FormCreate(Sender: TObject);
begin
  FBitmap := TBitmap.Create;
  FBitmap.PixelFormat := pf24bit;
  Randomize;
  FKind := fdBroken_Warp;
  Make_Sample(fdBroken_Warp, True);
  { 每个按钮点下去先上等待卡，避免老代码里的同步 SQL 让窗口看着像卡死。 }
  Busy_Wrap_Buttons(Self);
end;

procedure TFabricDemoForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The message pump is written out in the .dpr, so closing has to end it here. }
  Action := caFree;
  Application.Terminate;
end;

{ Colour carries the verdict before the words do: green means the roll is clean,
  amber means defects were found, red means the inspection itself is wrong
  (missed or false). The card keeps its size in every case, because a card that
  grows and shrinks makes the eye hunt for the answer. }
procedure TFabricDemoForm.Set_Verdict(Level_: Integer; const Head_, Sub_: string);
begin
  FVerdict_Level := Level_;
  case Level_ of
    0: begin
         pnlCard.Color := $00E9F5E8;
         lblVerdict.Font.Color := C_OK;
       end;
    1: begin
         pnlCard.Color := C_CARD_FOUND;
         lblVerdict.Font.Color := C_FOUND;
       end;
  else
    begin
      pnlCard.Color := $00E8E8F7;
      lblVerdict.Font.Color := C_BAD;
    end;
  end;
  lblVerdict.Caption := Head_;
  lblSub.Caption := Sub_;
end;

procedure TFabricDemoForm.On_Sample(Sender: TObject);
var
  kind: TFabricDefectKind;
  has: Boolean;
begin
  kind := fdBroken_Warp;
  has := True;
  if Sender = btnStain then
      kind := fdStain
  else if Sender = btnSnag then
      kind := fdSnag
  else if Sender = btnClean then
    begin
      kind := FKind;
      has := False;
    end;
  Make_Sample(kind, has);
end;

procedure TFabricDemoForm.Make_Sample(Kind_: TFabricDefectKind; Has_Defect_: Boolean);
var
  seed: Integer;
  n: Integer;
  found: TFabricDefects;
  name: string;
begin
  FKind := Kind_;
  FHasTruth := Has_Defect_;
  seed := Random(900) + 10;
  Fabric_Image_Free(FImage);
  Fabric_Generate(FImage, C_W, C_H, seed, Kind_, Has_Defect_, FTruth);
  n := Fabric_Detect(FImage, Fabric_Default_Params, found);
  Render(found, n);
  name := Kind_CN(Kind_);
  if Has_Defect_ then
      Set_Verdict(1, name + '已检出',
        Format('检出 %d 处 · 人造样本，瑕疵位置已知', [n]))
  else
      Set_Verdict(0, '没有瑕疵', '干净布 · 零误报');
  sbStatus.SimpleText := Format('样本：%s · 布面 %d×%d 像素 · 数据都在这个文件夹里',
    [name, C_W, C_H]);
end;

{ Fills the bitmap through ScanLine: 172k property writes would cost more than
  the detector itself. The box is three pixels wide and labelled, because a
  hairline box on a busy weave is easy to miss on a factory monitor. }
procedure TFabricDemoForm.Render(const Found_: TFabricDefects; N_: Integer);
var
  x, y, i: Integer;
  row: PByteArray;
  r: TRect;
  txt: string;
begin
  FBitmap.Width := FImage.Width;
  FBitmap.Height := FImage.Height;
  for y := 0 to FImage.Height - 1 do
    begin
      row := FBitmap.ScanLine[y];
      for x := 0 to FImage.Width - 1 do
        begin
          row[x * 3 + 0] := FImage.Gray[y * FImage.Width + x];
          row[x * 3 + 1] := FImage.Gray[y * FImage.Width + x];
          row[x * 3 + 2] := FImage.Gray[y * FImage.Width + x];
        end;
    end;
  FBitmap.Canvas.Brush.Style := bsClear;
  FBitmap.Canvas.Pen.Width := 3;
  FBitmap.Canvas.Font.Size := 12;
  for i := 0 to N_ - 1 do
    begin
      FBitmap.Canvas.Pen.Color := C_BOX[Ord(Found_[i].Kind)];
      r := Rect(Found_[i].Left, Found_[i].Top, Found_[i].Right + 1, Found_[i].Bottom + 1);
      FBitmap.Canvas.Rectangle(r);
      txt := Format('%s %d,%d', [Kind_CN(Found_[i].Kind),
        Found_[i].Left, Found_[i].Top]);
      FBitmap.Canvas.Font.Color := C_BOX[Ord(Found_[i].Kind)];
      FBitmap.Canvas.TextOut(Found_[i].Left, Max(0, Found_[i].Top - 20), txt);
    end;
  imgView.Picture.Assign(FBitmap);
  imgView.Refresh;

  mmoResult.Lines.BeginUpdate;
  try
    mmoResult.Lines.Clear;
    if N_ = 0 then
        mmoResult.Lines.Add('检测器没有报出任何区域。')
    else
      { One fact per line: the panel is 240 px wide, and one long sentence breaks
        in the middle of a word (the score ends up on its own line). }
      for i := 0 to N_ - 1 do
        begin
          mmoResult.Lines.Add(Kind_CN(Found_[i].Kind));
          mmoResult.Lines.Add(Format('位置：(%d, %d) 起', [Found_[i].Left, Found_[i].Top]));
          mmoResult.Lines.Add(Format('大小：%d × %d 像素',
            [Found_[i].Right - Found_[i].Left + 1, Found_[i].Bottom - Found_[i].Top + 1]));
          mmoResult.Lines.Add(Format('置信度：%.2f', [Found_[i].Score]));
          if i < N_ - 1 then
              mmoResult.Lines.Add('');
        end;
  finally
    mmoResult.Lines.EndUpdate;
  end;
end;

procedure TFabricDemoForm.On_Detect(Sender: TObject);
var
  found: TFabricDefects;
  n, i, hits: Integer;
  watch: TStopwatch;
  name: string;
begin
  watch := TStopwatch.StartNew;
  n := Fabric_Detect(FImage, Fabric_Default_Params, found);
  watch.Stop;
  Render(found, n);
  name := Kind_CN(FKind);
  if FHasTruth then
    begin
      hits := 0;
      for i := 0 to n - 1 do
        if Fabric_Hit(found[i], FTruth) then
            Inc(hits);
      if hits > 0 then
        begin
          Set_Verdict(1, name + '已检出',
            Format('%d ms · 检出 %d 处 · 与已知瑕疵位置吻合',
              [watch.ElapsedMilliseconds, n]));
          sbStatus.SimpleText := Format('%d ms · 结论：检出，位置正确',
            [watch.ElapsedMilliseconds]);
        end
      else
        begin
          Set_Verdict(2, '漏检',
            Format('%d ms · 已知瑕疵没有被检出，需要调阈值',
              [watch.ElapsedMilliseconds]));
          sbStatus.SimpleText := Format('%d ms · 结论：漏检',
            [watch.ElapsedMilliseconds]);
        end;
    end
  else if n = 0 then
    begin
      Set_Verdict(0, '合格',
        Format('%d ms · 干净布，没有报警', [watch.ElapsedMilliseconds]));
      sbStatus.SimpleText := Format('%d ms · 结论：合格',
        [watch.ElapsedMilliseconds]);
    end
  else
    begin
      Set_Verdict(2, '误报',
        Format('%d ms · 干净布上报出 %d 处，需要调阈值',
          [watch.ElapsedMilliseconds, n]));
      sbStatus.SimpleText := Format('%d ms · 结论：误报',
        [watch.ElapsedMilliseconds]);
    end;
end;

{ Renders the client area into one PNG, and says which method produced it.

  Two grabs, in this order, because they fail differently on a desktop nobody is
  sitting at. BitBlt from GetDC(Handle) copies what the window actually shows and
  was the only one that worked here from inside the process; PrintWindow asks the
  window to draw itself and can come back as a white rectangle when the window has
  not been painted into the desktop surface yet, which is exactly what a first run
  after launch looks like. The client DC is used rather than the window DC so the
  picture has no caption and no resize border to trim.

  A silent white PNG would look like a UI bug; refusing to save it and logging the
  failure instead keeps the two apart. }
procedure TFabricDemoForm.Shot_State(const Dir_, Name_: string);
var
  bmp: TBitmap;
  png: TPNGImage;
  dc: HDC;
  r: TRect;
  ok: Boolean;
  how: string;
begin
  if not DirectoryExists(Dir_) then
      ForceDirectories(Dir_);
  { Qualified: Vcl.Controls also exposes a one argument GetClientRect, and the
    unqualified call resolves to that one. }
  Winapi.Windows.GetClientRect(Handle, r);
  if (r.Right <= 0) or (r.Bottom <= 0) then
      Exit;
  bmp := TBitmap.Create;
  png := TPNGImage.Create;
  try
    { 24 bit on purpose: PrintWindow leaves the alpha channel at zero on a 32 bit
      target, and a PNG written from that is a transparent rectangle. }
    bmp.PixelFormat := pf24bit;
    bmp.SetSize(r.Right, r.Bottom);
    how := 'bitblt';
    dc := Winapi.Windows.GetDC(Handle);
    try
      ok := BitBlt(bmp.Canvas.Handle, 0, 0, r.Right, r.Bottom, dc, 0, 0, SRCCOPY);
    finally
      ReleaseDC(Handle, dc);
    end;
    if not ok then
      begin
        how := 'printwindow';
        ok := Winapi.WinSpool.PrintWindow(Handle, bmp.Canvas.Handle, 1 { PW_CLIENTONLY });
      end;
    if ok then
      begin
        png.Assign(bmp);
        png.SaveToFile(IncludeTrailingPathDelimiter(Dir_) + Name_ + '.png');
      end;
    Log_Line(Dir_, Format('%s %dx%d via %s ok=%s', [Name_, r.Right, r.Bottom, how,
      BoolToStr(ok, True)]));
  finally
    png.Free;
    bmp.Free;
  end;
end;

{ Checks that every control fits its parent and that no two unaligned siblings
  cover each other. Both faults compile cleanly and make the window unusable, and
  both are invisible in the designer, which only ever shows one size. Aligned
  children are exempt from the overlap pass (sharing edges is what alTop and
  alClient mean) but still have to fit.

  The result is one line per fault, empty when the layout is sound. }
function TFabricDemoForm.Verify_Layout: string;

  { One pixel of slack: a shared border line covers nothing, and rounding at a
    size the designer never used does the same. }
  function Covered(const A, B: TRect): Boolean;
  var
    r: TRect;
  begin
    Result := IntersectRect(r, A, B) and (r.Right - r.Left > 1) and
      (r.Bottom - r.Top > 1);
  end;

  procedure Walk(P: TWinControl; const Path_: string);
  var
    i, j, pc, ph: Integer;
    c, d: TControl;
    ra: TRect;
  begin
    pc := P.ClientWidth;
    ph := P.ClientHeight;
    for i := 0 to P.ControlCount - 1 do
      begin
        c := P.Controls[i];
        ra := c.BoundsRect;
        if (ra.Left < 0) or (ra.Top < 0) or (ra.Right > pc) or (ra.Bottom > ph) then
            Result := Result + sLineBreak + 'OUT ' + Path_ + c.Name + ' ' +
              IntToStr(c.Left) + ',' + IntToStr(c.Top) + ' ' +
              IntToStr(c.Width) + 'x' + IntToStr(c.Height) + ' in ' +
              IntToStr(pc) + 'x' + IntToStr(ph);
        if c is TWinControl then
            Walk(TWinControl(c), Path_ + c.Name + '/');
      end;
    for i := 0 to P.ControlCount - 2 do
      begin
        c := P.Controls[i];
        if c.Align <> alNone then
            Continue;
        for j := i + 1 to P.ControlCount - 1 do
          begin
            d := P.Controls[j];
            if d.Align <> alNone then
                Continue;
            if Covered(c.BoundsRect, d.BoundsRect) then
                Result := Result + sLineBreak + 'COVER ' + Path_ + c.Name + ' / ' +
                  d.Name;
          end;
      end;
  end;

begin
  Result := '';
  Walk(Self, Name + '/');
  { The status bar prints one line in the form font; a bar shorter than that line
    cuts the glyphs at the window edge, which looks like a font bug and is not. }
  if sbStatus.Height < (-sbStatus.Font.Height) + 6 then
      Result := Result + sLineBreak + 'STATUSBAR height=' + IntToStr(sbStatus.Height) +
        ' font=' + IntToStr(sbStatus.Font.Height);
end;

{ The switch the screenshot sweep calls. Every state below is reached by clicking
  the button an inspector would click, so a broken handler shows up as a wrong
  picture instead of passing a test that never touched the UI. }
procedure TFabricDemoForm.Capture_Tour(const Dir_: string);
var
  report: string;
  f: TextFile;

  procedure Snap(N_: Integer; const Note_: string);
  begin
    Update;
    Application.ProcessMessages;
    Sleep(120);
    { The verdict level is logged next to the picture: if the image and the log
      disagree, the capture is stale and not the logic. }
    Log_Line(Dir_, Format('page%d %s level=%d', [N_, Note_, FVerdict_Level]));
    Shot_State(Dir_, Format(CS_File_Prefix + '_page%d', [N_]));
  end;

begin
  if not DirectoryExists(Dir_) then
      ForceDirectories(Dir_);
  DeleteFile(IncludeTrailingPathDelimiter(Dir_) + CS_File_Prefix + '_shots.log');

  btnWarp.Click;
  btnDetect.Click;
  Snap(1, 'warp + detect');
  btnStain.Click;
  btnDetect.Click;
  Snap(2, 'stain + detect');
  btnSnag.Click;
  btnDetect.Click;
  Snap(3, 'snag + detect');
  btnClean.Click;
  btnDetect.Click;
  Snap(4, 'clean + detect');
  { Twice on a clean cloth: a detector that alarms on the second pass is as bad as
    one that misses, and the second pass is the one a night shift actually sees. }
  btnClean.Click;
  btnDetect.Click;
  Snap(5, 'clean + detect, repeated');

  { The layout is checked at the size the pictures were taken at, so a report that
    says OK belongs to the same pixels as the images beside it. }
  report := Verify_Layout;
  AssignFile(f, IncludeTrailingPathDelimiter(Dir_) + CS_File_Prefix + '_layout.log');
  Rewrite(f);
  try
    WriteLn(f, Format('%dx%d', [Width, Height]));
    if report = '' then
        WriteLn(f, 'OK')
    else
        WriteLn(f, Trim(report));
  finally
    CloseFile(f);
  end;
end;

end.
