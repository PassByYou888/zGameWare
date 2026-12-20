unit Z.Busy;

{ The wait gate the demos share.

  ZDB2 answers one session per folder, and a SELECT over a grown table takes
  long enough that the window stops painting. A user reads that as "it hung",
  clicks again, and now two waits are queued. This unit makes the wait visible
  and makes a second click impossible:

    Busy_Start(Self, '正在读取账套…');
    try
      ... the slow call ...
      Busy_Say('正在汇总 12 月…');   // optional progress line
    finally
      Busy_Stop;
    end;

  While the gate is up a small card appears inside the window, above the work
  area and below the button row, and every other control on the window is
  disabled, so the inputs and buttons go grey and ignore clicks. Busy_Stop
  re-enables them, hides the card, and puts the focus back where it was.

  The card is a panel inside the owner window, not a second window: a separate
  stay-on-top form would steal the activation, show up in Alt-Tab, and sit over
  the very window screenshot tools are trying to capture. One window, one
  surface.

  Why the work is not simply moved to a thread: a folder has exactly one
  catalog writer, and a second TZDB2SQLSession on the same folder is refused
  (measured in demo 1283). So SQL sessions belong to the UI thread. What can
  run off the UI thread is a read-only TZDB2DataSet, which opens the folder on
  its own; Busy_Run_Read does exactly that and marshals the result back. Writes
  stay on the UI thread under the gate.

  The card is chrome, not a window of the application: it has no dfm on
  purpose, so every project can carry it as one unit. It is created once per
  window and reused. }

{$IFDEF FPC}
  {$MODE DELPHI}
{$ENDIF}

interface

uses
  {$IFDEF FPC}
  LCLIntf, LCLType, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  ComCtrls, Classes, SysUtils;
  {$ELSE}
  System.SysUtils, System.Classes, System.Types,
  Winapi.Windows, Winapi.Messages,
  Vcl.Graphics, Vcl.Controls, Vcl.Forms, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls;
  {$ENDIF}

type
  { Port fix (FPC 3.2.2).  The Delphi build says "AProc: TProc" - TProc is
    System.SysUtils.TProc, a plain procedure reference.  FPC 3.2.2 has no TProc
    at all (only TProcedure), so Z.Busy compiled on Delphi but not on FPC even
    though the rest of the unit carries IFDEF FPC blocks.  A local name is used
    instead of redefining TProc, so this unit cannot clash with a future FPC
    release that adds the type.  Only the two declarations below and the two
    uses in TBusy_Worker differ from S:\ZDB2_Demo\common\Z.Busy.pas. }
  TZB2Proc = procedure;

  { The card itself.

    早先它是挂在窗体上的 TPanel。问题是卡片是全局单例，而 Parent 会跟着
    "这一次是谁在忙"切换：主窗忙完切到录入台，录入台一关，Windows 在销毁
    录入台时连它的子控件一起释放，卡片就这么没了，全局变量还指着那片内存。
    下一次任何窗体开工，读这张卡片就是"Access violation"或"Invalid pointer
    operation"—— 用户看到的是"存完草稿再点一下，程序报错"。

    改成不带 Parent 的独立浮层：自己是一个无边框小窗，按屏幕坐标贴在宿主
    窗体的底部。宿主窗体关掉与它无关，它只跟着程序活。 }
  TBusy_Card = class(TForm)
  private
    FLbl: TLabel;
    FBar: TProgressBar;
    FTick: Integer;
  protected
    {$IFNDEF FPC}
    procedure CreateParams(var Params: TCreateParams); override;
    {$ENDIF}
  public
    constructor Create_New;
    procedure Say(const S: string);
    procedure Tick;
  end;

{ Puts the gate up over AOwner. Calling it twice only raises the counter, so a
  nested call cannot take the card away in the middle of the outer wait. }
procedure Busy_Start(AOwner: TCustomForm; const Text_: string);
{ Changes the line on the card. Cheap enough to call from a loop. }
procedure Busy_Say(const Text_: string);
{ Pumps the queue once, so a loop that keeps working still animates. }
procedure Busy_Pump;
{ Takes the gate down: re-enables, hides the card, restores the focus. }
procedure Busy_Stop;
function Busy_Up: Boolean;
{ Silences the gate for headless runs: the self tests and the screenshot tour
  drive the windows without a user, and a card would land inside the shots. }
procedure Busy_Mute(AOn: Boolean);

{ Runs AProc in a worker thread under the gate and returns when it is done.
  AProc must only read, and it must open its own TZDB2DataSet on the folder: a
  second SQL session would be refused. The worker's exception, if any, is
  re-raised here after the gate is down, so the caller's own handler stays in
  charge. }
procedure Busy_Run_Read(AOwner: TCustomForm; const Text_: string; AProc: TZB2Proc);

{ Gates every button on a form without touching any handler body.

  Older demos do their SQL right inside the OnClick, so a click that takes two
  seconds looks like a hung window: nothing paints, the button stays lit, and
  the user clicks again. Calling this once in FormCreate wraps every existing
  OnClick with "card up -> original handler -> card down", which gives those
  demos the same wait card and the same disabled inputs the newer ones get from
  hand-placed Busy_Start calls.

  Handlers keep their own identity, so a button that already uses Busy_Start
  simply nests: the inner call only changes the line on the card. }
procedure Busy_Wrap_Buttons(AForm: TCustomForm);

{ A yes/no question with Chinese buttons.

  MessageDlg takes its captions from the OS resources: on an English Windows a
  Chinese demo asks "确定要继续吗？" with a Yes and a No under it and the caption
  Confirm. These two build a small dialog with 确定 / 取消 and a Chinese title, at
  the demo's own font size, so the last thing a user reads before wiping a book
  is in the same language as the rest of the screen. }
function Ask_CN(AOwner: TCustomForm; const Text_: string): Boolean;
{ An acknowledgement with one 知道了 button. }
procedure Say_CN(AOwner: TCustomForm; const Text_: string);

implementation

var
  GMute: Boolean = False;
  GHoldMs: Integer = 0;
  GWrapped: TList = nil;
  GCard: TBusy_Card = nil;
  GOwner: TCustomForm = nil;
  { 开工那一刻前台是哪张窗体。收工时把焦点和前景还给它，而不是还给主窗：
    主窗一旦抢回前台，刚打开的录入台就会被压到后面，用户以为窗口没开出来。 }
  GFront: TCustomForm = nil;
  GDepth: Integer = 0;
  GLocked: TList = nil;
  GFocused: TWinControl = nil;

{ The card -------------------------------------------------------------- }

{$IFNDEF FPC}
procedure TBusy_Card.CreateParams(var Params: TCreateParams);
begin
  inherited;
  { NOACTIVATE：卡片弹出来不抢输入焦点，宿主里的输入框保持原样；
    TOOLWINDOW：它不出现在任务栏和 Alt+Tab 里，就是个提示条。 }
  Params.ExStyle := Params.ExStyle or WS_EX_NOACTIVATE or WS_EX_TOOLWINDOW;
end;
{$ENDIF}

constructor TBusy_Card.Create_New;
begin
  { Owner 给 nil：卡片不隶属于任何窗体，谁关窗都带不走它，
    只在程序退出时由 finalization 释放。 }
  inherited CreateNew(nil);
  BorderStyle := bsNone;
  BorderIcons := [];
  Caption := '';
  Color := $00DEF4FF;
  Width := 600;
  Height := 40;
  Position := poDesigned;
  DoubleBuffered := True;
  Visible := False;

  FLbl := TLabel.Create(Self);
  FLbl.Parent := Self;
  FLbl.Left := 16;
  FLbl.Top := 9;
  FLbl.Width := 560;
  FLbl.Height := 22;
  FLbl.AutoSize := False;
  FLbl.Font.Name := '微软雅黑';
  FLbl.Font.Height := -15;
  FLbl.Font.Style := [fsBold];
  FLbl.Caption := '正在处理…';

  { A thin line along the bottom edge rather than a boxed bar: the strip reads
    as a notice, not as a dialog, and nothing underneath jumps around. }
  FBar := TProgressBar.Create(Self);
  FBar.Parent := Self;
  FBar.Left := 0;
  FBar.Top := 36;
  FBar.Width := 600;
  FBar.Height := 4;
  FBar.Min := 0;
  FBar.Max := 100;
  FBar.Position := 0;
  {$IFNDEF FPC}
  FBar.Style := pbstMarquee;
  {$ENDIF}

  FTick := 0;
end;

procedure TBusy_Card.Say(const S: string);
begin
  if Trim(S) = '' then
      exit;
  FLbl.Caption := S;
end;

procedure TBusy_Card.Tick;
begin
  Inc(FTick);
  {$IFDEF FPC}
  FBar.Position := FTick mod 100;
  {$ENDIF}
end;

{ Geometry: a strip across the window, just above whatever is docked at the
  bottom (the status bar), and never outside the client area.

  It used to sit at the very top edge, which covered the first line of the title
  block in the demos that start their layout at y=0 - the one line that says what
  the window is for. At the bottom it covers a few grid rows, which the user is
  not reading while the window is locked anyway. }
procedure Place_Card(const C: TBusy_Card; const AOwner: TCustomForm);
var
  w, h, x, y, i: Integer;
  ctl: TControl;
  p: TPoint;
begin
  if (C = nil) or (AOwner = nil) then
      exit;
  w := AOwner.ClientWidth;
  h := 40;
  x := 0;
  y := AOwner.ClientHeight - h;
  for i := 0 to AOwner.ControlCount - 1 do
    begin
      ctl := AOwner.Controls[i];
      if (ctl.Align = alBottom) and ctl.Visible then
        if ctl.Top - h < y then
            y := ctl.Top - h;
    end;
  if y < 0 then
      y := 0;
  { 卡片现在是独立窗口，坐标要用屏幕坐标：把宿主客户区的那个点换算出去。 }
  p := AOwner.ClientToScreen(Point(x, y));
  C.SetBounds(p.X, p.Y, w, h);
  C.Height := h;
  if C.ControlCount > 1 then
    begin
      TLabel(C.Controls[0]).Width := w - 32;
      C.Controls[1].Width := w;
      C.Controls[1].Top := h - 4;
    end;
end;

{ Gate ------------------------------------------------------------------ }

{ Every control except the card is switched off. The card sits on the form, so
  switching the form off would grey the card too; switching children one by one
  keeps the message readable while the buttons go grey. }
procedure Lock_Children(AOwner: TCustomForm; ALock: Boolean);
var
  i: Integer;
  c: TControl;
begin
  if AOwner = nil then
      exit;
  if ALock then
    begin
      GLocked.Clear;
      for i := 0 to AOwner.ControlCount - 1 do
        begin
          c := AOwner.Controls[i];
          if c = nil then
              Continue;
          if c.Enabled then
            begin
              GLocked.Add(c);
              c.Enabled := False;
            end;
        end;
    end
  else
    begin
      for i := GLocked.Count - 1 downto 0 do
          TControl(GLocked[i]).Enabled := True;
      GLocked.Clear;
    end;
end;

procedure Busy_Mute(AOn: Boolean);
begin
  GMute := AOn;
end;

procedure Busy_Start(AOwner: TCustomForm; const Text_: string);
begin
  Inc(GDepth);
  if GMute then
      exit;
  if GDepth > 1 then
    begin
      Busy_Say(Text_);
      Busy_Pump;
      exit;
    end;

  GOwner := AOwner;
  GFocused := nil;
  GFront := Screen.ActiveCustomForm;
  if AOwner <> nil then
      GFocused := AOwner.ActiveControl;

  if GCard = nil then
      GCard := TBusy_Card.Create_New;
  if GCard <> nil then
    begin
      Place_Card(GCard, AOwner);
      GCard.Say(Text_);
      GCard.Show;
      GCard.BringToFront;
      GCard.Repaint;
      GCard.Update;
    end;
  Lock_Children(AOwner, True);
  Screen.Cursor := crHourGlass;

  { One pump now, so the card is painted before the slow call starts rather
    than after it - which is the whole point of the exercise. }
  Application.ProcessMessages;

  { A diagnostic hook: with ZDB2_BUSY_MS set, or a number in zdb2_busy.ini
    beside the exe, the gate stays open that long, so a screenshot or a pair of
    human eyes can catch a card that would otherwise flash by in forty
    milliseconds. Unset in normal use. }
  if GHoldMs > 0 then
      Sleep(GHoldMs);
end;

procedure Busy_Say(const Text_: string);
begin
  if (GCard = nil) or GMute then
      exit;
  GCard.Say(Text_);
end;

procedure Busy_Pump;
begin
  if GMute or (GDepth = 0) then
      exit;
  Application.ProcessMessages;
  if GCard <> nil then
      GCard.Tick;
end;

{ Clicks and keys that arrived while the door was shut are thrown away here.
  Without this they sit in the queue and fire the moment the window comes back:
  the second click of an impatient user becomes a second posting. }
procedure Drop_Queued_Input;
{$IFNDEF FPC}
var
  m: TMsg;
{$ENDIF}
begin
  {$IFNDEF FPC}
  while PeekMessage(m, 0, WM_MOUSEFIRST, WM_MOUSELAST, PM_REMOVE) do ;
  while PeekMessage(m, 0, WM_KEYFIRST, WM_KEYLAST, PM_REMOVE) do ;
  {$ENDIF}
end;

procedure Busy_Stop;
var
  front: TCustomForm;
  i: Integer;
  alive: Boolean;
begin
  if GDepth = 0 then
      exit;
  Dec(GDepth);
  if GMute or (GDepth > 0) then
      exit;

  Screen.Cursor := crDefault;
  if GCard <> nil then
      GCard.Visible := False;
  Drop_Queued_Input;
  front := GFront;
  GFront := nil;
  if GOwner <> nil then
      Lock_Children(GOwner, False);

  { 开工前前台若是另一张窗体（比如刚点开、正在刷新自己的录入台），收工后把
    前台和输入焦点还给它。只还给主窗的话，那张录入台就被压到主窗后面去了，
    用户看到的是"点了没反应"。 }
  alive := False;
  if (front <> nil) and (front <> GOwner) then
    for i := 0 to Screen.FormCount - 1 do
      if Screen.Forms[i] = front then
        begin
          alive := True;
          Break;
        end;
  if alive and front.Visible then
    begin
      try
        front.BringToFront;
        front.SetFocus;
      except
      end;
    end
  else if GOwner <> nil then
    begin
      { The hand goes back where it was, so a keyboard-driven counter can keep
        typing the next barcode without reaching for the mouse. }
      try
        if (GFocused <> nil) and GFocused.CanFocus and GOwner.Visible then
            GFocused.SetFocus;
      except
      end;
    end;
  GOwner := nil;
  GFocused := nil;
end;

function Busy_Up: Boolean;
begin
  Result := (GDepth > 0) and not GMute;
end;

{ Worker ---------------------------------------------------------------- }

type
  TBusy_Worker = class(TThread)
  private
    FProc: TZB2Proc;
    FErr: string;
  protected
    procedure Execute; override;
  public
    constructor Create_Job(AProc: TZB2Proc);
    property Err: string read FErr;
  end;

constructor TBusy_Worker.Create_Job(AProc: TZB2Proc);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FProc := AProc;
  FErr := '';
end;

procedure TBusy_Worker.Execute;
begin
  try
    if Assigned(FProc) then
        FProc;
  except
    on E: Exception do
        FErr := E.ClassName + ': ' + E.Message;
  end;
end;

procedure Busy_Run_Read(AOwner: TCustomForm; const Text_: string; AProc: TZB2Proc);
var
  W: TBusy_Worker;
  err: string;
begin
  Busy_Start(AOwner, Text_);
  err := '';
  try
    W := TBusy_Worker.Create_Job(AProc);
    try
      W.Start;
      { Wait without freezing: the queue keeps running, so the card animates
        and the window behind can still be moved. }
      while not W.Finished do
        begin
          Busy_Pump;
          Sleep(15);
        end;
      W.WaitFor;
      err := W.Err;
    finally
      W.Free;
    end;
  finally
    Busy_Stop;
  end;
  if err <> '' then
      raise Exception.Create(err);
end;

{ The hold can be named in a file beside the exe, so a build can be driven by
  hand without setting anything on the machine. }
function Hold_From_File: Integer;
var
  p: string;
  sl: TStringList;
begin
  Result := 0;
  try
    p := ExtractFilePath(ParamStr(0)) + 'zdb2_busy.ini';
    if not FileExists(p) then
        exit;
    sl := TStringList.Create;
    try
      sl.LoadFromFile(p);
      Result := StrToIntDef(Trim(sl.Text), 0);
    finally
      sl.Free;
    end;
  except
    Result := 0;
  end;
end;

{ A button's original handler, kept aside while the gate wrapper is installed.
  Owned by the button, so it lives and dies with it. }
type
  TBusy_Btn = class(TComponent)
  private
    FOrig: TNotifyEvent;
    FForm: TCustomForm;
    FText: string;
    procedure Handle(Sender: TObject);
  public
    constructor Create_For(AForm: TCustomForm; const AText: string;
      AButton: TButton);
  end;

constructor TBusy_Btn.Create_For(AForm: TCustomForm; const AText: string;
  AButton: TButton);
begin
  inherited Create(AButton);
  FForm := AForm;
  FText := AText;
  FOrig := AButton.OnClick;
  AButton.OnClick := Handle;
end;

procedure TBusy_Btn.Handle(Sender: TObject);
begin
  { The card goes up before the handler runs, otherwise a two-second query
    paints nothing until it is already over. }
  Busy_Start(FForm, FText);
  try
    if Assigned(FOrig) then
        FOrig(Sender);
  finally
    Busy_Stop;
  end;
end;

procedure Wrap_Inside(W: TWinControl; AForm: TCustomForm);
var
  i: Integer;
  c: TControl;
  b: TButton;
  s: string;
begin
  for i := 0 to W.ControlCount - 1 do
    begin
      c := W.Controls[i];
      if (c is TButton) and Assigned(TButton(c).OnClick) and
         (GWrapped.IndexOf(c) < 0) then
        begin
          b := TButton(c);
          s := Trim(b.Caption);
          if s = '' then
              s := '正在处理…'
          else
              s := '正在' + s + '，请稍候…';
          TBusy_Btn.Create_For(AForm, s, b);
          GWrapped.Add(b);
        end;
      if c is TWinControl then
          Wrap_Inside(TWinControl(c), AForm);
    end;
end;

procedure Busy_Wrap_Buttons(AForm: TCustomForm);
begin
  if (AForm = nil) or GMute then
      exit;
  Wrap_Inside(AForm, AForm);
end;

{ Chinese dialogs ------------------------------------------------------- }

{ 量一段要放进对话框的文字：按给定的最大宽度折行，回出折行后的宽度和高度。
  这样长路径、长错误文本不会被对话框裁掉——1288 的演示数据报错就被裁成
  "…by this" 那样半句话。按字符量宽，中英文混排都成立。 }
function Text_Metrics(const S: string; Font_Sz, Max_W: Integer;
  out Fit_W, Fit_H: Integer): Boolean;
var
  bm: TBitmap;
  i, w, lw, nat_w, lines, line_h: Integer;
begin
  Result := False;
  Fit_W := 0;
  Fit_H := 0;
  bm := TBitmap.Create;
  try
    bm.Canvas.Font.Name := 'Microsoft YaHei UI';
    bm.Canvas.Font.Size := Font_Sz;
    line_h := bm.Canvas.TextHeight('国') + 2;
    nat_w := 0;
    lw := 0;
    lines := 1;
    for i := 1 to Length(S) do
      begin
        if S[i] = #13 then
            Continue;
        if S[i] = #10 then
          begin
            if lw > nat_w then
                nat_w := lw;
            lw := 0;
            Inc(lines);
            Continue;
          end;
        w := bm.Canvas.TextWidth(S[i]);
        if (lw + w > Max_W) and (lw > 0) then
          begin
            if lw > nat_w then
                nat_w := lw;
            lw := w;
            Inc(lines);
          end
        else
            lw := lw + w;
      end;
    if lw > nat_w then
        nat_w := lw;
    if nat_w > Max_W then
        nat_w := Max_W;
    Fit_W := nat_w;
    Fit_H := lines * line_h;
    Result := True;
  finally
    bm.Free;
  end;
end;

function Build_Dlg(AOwner: TCustomForm; const Text_: string;
  out Lbl: TLabel): TForm;
const
  Dlg_Max_Text_W = 560;
  Dlg_Pad = 20;
var
  f: TForm;
  tw, th, cw, ch: Integer;
begin
  f := TForm.CreateNew(AOwner);
  f.BorderStyle := bsDialog;
  f.Caption := '请确认';
  f.Position := poMainFormCenter;
  f.Font.Name := 'Microsoft YaHei UI';
  f.Font.Size := 12;

  Text_Metrics(Text_, 12, Dlg_Max_Text_W, tw, th);
  if tw < 300 then
      tw := 300;
  cw := tw + 2 * Dlg_Pad;
  if cw < 380 then
      cw := 380;
  ch := Dlg_Pad + th + 18 + 32 + 16;
  f.ClientWidth := cw;
  f.ClientHeight := ch;

  Lbl := TLabel.Create(f);
  Lbl.Parent := f;
  Lbl.AutoSize := False;
  Lbl.WordWrap := True;
  Lbl.SetBounds(Dlg_Pad, Dlg_Pad, cw - 2 * Dlg_Pad, th + 6);
  Lbl.Caption := Text_;
  Result := f;
end;

function Ask_CN(AOwner: TCustomForm; const Text_: string): Boolean;
var
  f: TForm;
  lbl: TLabel;
  ok, cancel: TButton;
  y: Integer;
begin
  if GMute then
      exit(True);
  Result := False;
  f := Build_Dlg(AOwner, Text_, lbl);
  try
    y := f.ClientHeight - 32 - 16;
    ok := TButton.Create(f);
    ok.Parent := f;
    ok.Caption := '确定';
    ok.SetBounds(f.ClientWidth - 2 * 88 - 20 - 12, y, 88, 32);
    ok.ModalResult := mrOk;
    ok.Default := False;
    cancel := TButton.Create(f);
    cancel.Parent := f;
    cancel.Caption := '取消';
    cancel.SetBounds(f.ClientWidth - 88 - 20, y, 88, 32);
    cancel.ModalResult := mrCancel;
    cancel.Cancel := True;
    { 破坏性动作的默认键是"取消"：回车不该清掉一本账。 }
    cancel.Default := True;
    f.ActiveControl := cancel;
    Result := f.ShowModal = mrOk;
  finally
    f.Free;
  end;
end;

procedure Say_CN(AOwner: TCustomForm; const Text_: string);
var
  f: TForm;
  lbl: TLabel;
  ok: TButton;
begin
  if GMute then
      exit;
  f := Build_Dlg(AOwner, Text_, lbl);
  try
    f.Caption := '提示';
    ok := TButton.Create(f);
    ok.Parent := f;
    ok.Caption := '知道了';
    ok.SetBounds(f.ClientWidth - 88 - 20, f.ClientHeight - 32 - 16, 88, 32);
    ok.ModalResult := mrOk;
    ok.Default := True;
    f.ShowModal;
  finally
    f.Free;
  end;
end;

initialization
  GLocked := TList.Create;
  GWrapped := TList.Create;
  GHoldMs := StrToIntDef(GetEnvironmentVariable('ZDB2_BUSY_MS'), 0);
  if GHoldMs = 0 then
      GHoldMs := Hold_From_File;

finalization
  if GCard <> nil then
      FreeAndNil(GCard);
  GWrapped.Free;
  GWrapped := nil;
  GLocked.Free;
  GLocked := nil;

end.
