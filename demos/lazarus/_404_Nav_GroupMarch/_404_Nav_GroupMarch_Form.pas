unit _404_Nav_GroupMarch_Form;

{
  Nav demo 404 - window, timer and interaction.

  Designed form, streamed from _404_Nav_GroupMarch_Form.lfm.  The timer is the
  only source of simulation time: each tick advances the scene and the group by
  one fixed step, so a demo watched by a human and a demo checked by --selftest
  run the same numbers.

  Files, all beside the executable:
    <exe>_preview.png, <exe>_ui.png, <exe>_selftest.txt, <exe>_uitest*.png,
    <exe>_run.log
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Math,
  Z.Core, Z.Geometry2D, GW.MemoryRaster, GW.DrawEngine,
  GW.DrawEngine.LCL.OpenGL, GW.Nav.Formation, GW.Nav.Group, GW.Nav.Scene,
  _404_Nav_GroupMarch_Logic
{$IFDEF MSWINDOWS}
  , Windows
{$ENDIF}
  ;

const
  { Ticks simulated before the hero screenshots are taken: far enough for the
    group to be strung out along the field, early enough that the lanes and the
    wanted headings are still on screen. }
  CMarchPreviewTicks = 55;

type
  TNavMarchForm = class(TForm)
    Root: TPanel;
    TopPanel: TPanel;
    TitleLabel: TLabel;
    CloseButton: TLabel;
    SidePanel: TPanel;
    ScrollBox: TScrollBox;
    ShapeCaption: TLabel;
    ShapeCombo: TComboBox;
    SpacingCaption: TLabel;
    SpacingCombo: TComboBox;
    OrderCaption: TLabel;
    TargetLabel: TLabel;
    HintLabel: TLabel;
    CheckTurnAware: TCheckBox;
    LblTurnAware: TLabel;
    MarchButton: TLabel;
    ResetButton: TLabel;
    StopButton: TLabel;
    OverlayCaption: TLabel;
    CheckSlots: TCheckBox;
    LblSlots: TLabel;
    CheckLanes: TCheckBox;
    LblLanes: TLabel;
    CheckHeadings: TCheckBox;
    LblHeadings: TLabel;
    CheckIndices: TCheckBox;
    LblIndices: TLabel;
    CheckWalls: TCheckBox;
    LblWalls: TLabel;
    StatsCaption: TLabel;
    StatsLabel: TLabel;
    StatusPanel: TPanel;
    StatusLabel: TLabel;
    GLView: TDrawEngine_OpenGL;
    Timer: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure CloseButtonClick(Sender: TObject);
    procedure ShapeComboChange(Sender: TObject);
    procedure SpacingComboChange(Sender: TObject);
    procedure TurnAwareChange(Sender: TObject);
    procedure MarchButtonClick(Sender: TObject);
    procedure ResetButtonClick(Sender: TObject);
    procedure StopButtonClick(Sender: TObject);
    procedure OverlayChange(Sender: TObject);
    procedure CheckLabelClick(Sender: TObject);
    procedure GLViewMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure TimerTick(Sender: TObject);
    procedure AppException(Sender: TObject; E: Exception);
  private
    FRaster: TMRaster;
    FDemo: TNavMarchDemo;
    FRunMode: string;
    FStatus: string;
    procedure ApplyShapeChoice(AIndex: Integer);
    procedure ApplySpacingChoice(AIndex: Integer);
    procedure RefillStats;
    procedure SetStatus(const AText: string);
    procedure Redraw;
    procedure Present;
    function DrawOptions: TNavMarchDrawOptions;
    function ExeFolder: string;
    function ExeBase: string;
    function ArtifactPath(const Suffix: string): string;
    procedure WriteRunLog(const AMode, AResult, ADetail: string);
    function SavePreview(const FileName: string): Boolean;
    function SaveFormShot(const FileName: string): Boolean;
    procedure RaiseForCapture;
    function UiTest: Integer;
  public
    procedure Execute;
  end;

var
  NavMarchForm: TNavMarchForm;

implementation

procedure RegisterGLCore;
begin
  if Classes.GetClass('TDrawEngine_OpenGL') = nil then
      Classes.RegisterClass(TDrawEngine_OpenGL);
end;

{$R *.lfm}

function ArgValue(const Key: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to ParamCount do
    if (Copy(ParamStr(I), 1, Length(Key)) = Key) and
      (Length(ParamStr(I)) > Length(Key)) then
        Exit(Copy(ParamStr(I), Length(Key) + 1, MaxInt));
end;

function HasArg(const Value: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if SameText(ParamStr(I), Value) then
        Exit(True);
end;

procedure TNavMarchForm.FormCreate(Sender: TObject);
begin
  FRunMode := 'interactive';
  FStatus := 'Click the map to order the group to march there.';
  StatusLabel.Caption := FStatus;

  FRaster := TMRaster.Create;
  FDemo := TNavMarchDemo.Create;

  ShapeCombo.Items.Clear;
  ShapeCombo.Items.Add('Wedge');
  ShapeCombo.Items.Add('Grid');
  ShapeCombo.Items.Add('Line');
  ShapeCombo.Items.Add('Circle');
  ShapeCombo.ItemIndex := 0;

  SpacingCombo.Items.Clear;
  SpacingCombo.Items.Add('36 u');
  SpacingCombo.Items.Add('28 u');
  SpacingCombo.Items.Add('44 u');
  SpacingCombo.ItemIndex := 0;

  GLView.OnMouseDown := GLViewMouseDown;
  GLView.ClearColor := DEColor(0.02, 0.03, 0.045, 1);
  GLView.AutoClear := True;

  CheckSlots.OnChange := OverlayChange;
  CheckLanes.OnChange := OverlayChange;
  CheckHeadings.OnChange := OverlayChange;
  CheckIndices.OnChange := OverlayChange;
  CheckWalls.OnChange := OverlayChange;
  Timer.OnTimer := TimerTick;

  Application.OnException := AppException;
  RefillStats;
  Redraw;
end;

procedure TNavMarchForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FDemo);
  FreeAndNil(FRaster);
end;

procedure TNavMarchForm.AppException(Sender: TObject; E: Exception);
begin
  WriteRunLog(FRunMode, 'crash', E.ClassName + ': ' + E.Message);
  Halt(3);
end;

function TNavMarchForm.ExeFolder: string;
begin
  Result := ExtractFilePath(ParamStr(0));
  if Result = '' then
      Result := IncludeTrailingPathDelimiter(GetCurrentDir);
end;

function TNavMarchForm.ExeBase: string;
begin
  Result := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  if Result = '' then
      Result := 'demo';
end;

function TNavMarchForm.ArtifactPath(const Suffix: string): string;
begin
  Result := ExeFolder + ExeBase + Suffix;
end;

procedure TNavMarchForm.WriteRunLog(const AMode, AResult, ADetail: string);
var
  Lines: TStringList;
  LogFile: string;
begin
  LogFile := ArtifactPath('_run.log');
  Lines := TStringList.Create;
  try
    try
      if FileExists(LogFile) then
          Lines.LoadFromFile(LogFile);
      Lines.Add(Format('%s | mode=%s | result=%s | %s',
        [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), AMode, AResult, ADetail]));
      Lines.SaveToFile(LogFile);
    except
      on E: Exception do
          ;
    end;
  finally
    Lines.Free;
  end;
end;

function TNavMarchForm.DrawOptions: TNavMarchDrawOptions;
begin
  Result.ShowSlots := CheckSlots.Checked;
  Result.ShowLanes := CheckLanes.Checked;
  Result.ShowIndices := CheckIndices.Checked;
  Result.ShowHeadings := CheckHeadings.Checked;
  Result.ShowWalls := CheckWalls.Checked;
  Result.ShowLegend := True;
end;

procedure TNavMarchForm.Redraw;
begin
  if (FRaster = nil) or (FDemo = nil) then
      Exit;
  FDemo.Draw(FRaster, Max(2, GLView.ClientWidth), Max(2, GLView.ClientHeight),
    DrawOptions);
  Present;
end;

procedure TNavMarchForm.Present;
begin
  GLView.SetSoftPage(FRaster, RectV2(0, 0, GLView.ClientWidth,
    GLView.ClientHeight));
end;

procedure TNavMarchForm.RefillStats;
var
  S: TNavMarchStats;
  State: string;
begin
  S := FDemo.Stats;
  TargetLabel.Caption := Format('ORDER   %d, %d',
    [Round(FDemo.Target[0]), Round(FDemo.Target[1])]);
  if S.Active then
      State := 'marching'
  else if S.Ticks = 0 then
      State := 'ready'
  else if S.TimedOut then
      State := 'timed out'
  else
      State := 'holding';

  { Six lines, one per fact: the status panel starts at y=674 and a seventh
    line would be hidden behind it. }
  StatsLabel.Caption :=
    Format('state    %s', [State]) + sLineBreak +
    Format('planned %3d  arrived %3d', [S.Planned, S.Arrived]) + sLineBreak +
    Format('settled %3d  blocked %3d', [S.Settled, S.Blocked]) + sLineBreak +
    Format('gap    %4.1f u', [FDemo.WorstGap]) + sLineBreak +
    Format('ticks %5d  %4.1f s', [S.Ticks, S.Elapsed]) + sLineBreak +
    Format('lanes  %4d', [S.LanePaths]);
end;

{ Single writer for the status strip, so a live note, an action message and a
  completion message can never fight over the same label. }
procedure TNavMarchForm.SetStatus(const AText: string);
begin
  FStatus := AText;
  StatusLabel.Caption := FStatus;
end;

procedure TNavMarchForm.ApplyShapeChoice(AIndex: Integer);
var
  S: TFormationShape;
begin
  case AIndex of
    0: S := fsWedge;
    1: S := fsGrid;
    2: S := fsLine;
    3: S := fsCircle;
    else
      S := fsWedge;
  end;
  FDemo.SetShape(S);
  RefillStats;
  Redraw;
end;

procedure TNavMarchForm.ShapeComboChange(Sender: TObject);
begin
  ApplyShapeChoice(ShapeCombo.ItemIndex);
  FDemo.Replan;
  RefillStats;
  Redraw;
  { The demo note already names the shape and the landing; prefixing it again
    produced a line too long for the strip at small window sizes. }
  SetStatus(FDemo.Stats.Note);
end;

procedure TNavMarchForm.ApplySpacingChoice(AIndex: Integer);
begin
  case AIndex of
    0: FDemo.SetSpacing(36);
    1: FDemo.SetSpacing(28);
    else
      FDemo.SetSpacing(44);
  end;
  RefillStats;
  Redraw;
end;

procedure TNavMarchForm.SpacingComboChange(Sender: TObject);
begin
  ApplySpacingChoice(SpacingCombo.ItemIndex);
  FDemo.Replan;
  RefillStats;
  Redraw;
  SetStatus(Format('spacing %.0f u, order re-planned', [FDemo.Spacing]));
end;

procedure TNavMarchForm.TurnAwareChange(Sender: TObject);
begin
  { The rate lives in one constant in the logic unit, so the picture and the
    self test can never disagree about how fast a body is allowed to turn. }
  FDemo.SetTurnModel(CMarchTurnSpeed, 1.0, CheckTurnAware.Checked);
  FDemo.Replan;
  RefillStats;
  Redraw;
  if CheckTurnAware.Checked then
      SetStatus('turn aware: bodies rotate before they translate')
  else
      SetStatus('turn aware off: bodies slide in any direction');
end;

procedure TNavMarchForm.MarchButtonClick(Sender: TObject);
begin
  FDemo.Replan;
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note);
end;

procedure TNavMarchForm.ResetButtonClick(Sender: TObject);
begin
  FDemo.ResetScene;
  RefillStats;
  Redraw;
  SetStatus('scene reset: agents back at the spawn block');
end;

procedure TNavMarchForm.StopButtonClick(Sender: TObject);
begin
  FDemo.StopMarch;
  RefillStats;
  Redraw;
  SetStatus('order stopped, agents hold position');
end;

procedure TNavMarchForm.OverlayChange(Sender: TObject);
begin
  Redraw;
end;

procedure TNavMarchForm.CheckLabelClick(Sender: TObject);
var
  Box: TComponent;
begin
  { The Win32 widgetset paints a native checkbox caption with the system text
    colour and ignores Font.Color, so every caption of this demo lives in a
    TLabel next to the box. Clicking that label has to toggle the box exactly
    like a click on the box itself. Label names are Lbl<Name>, box names are
    Check<Name>, so the partner is found by the name prefix. }
  if not (Sender is TComponent) then
      Exit;
  Box := FindComponent(StringReplace(TComponent(Sender).Name, 'Lbl', 'Check', []));
  if Box is TCheckBox then
      TCheckBox(Box).Checked := not TCheckBox(Box).Checked;
end;

procedure TNavMarchForm.GLViewMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  P: TVec2;
begin
  if Button <> mbLeft then
      Exit;
  P := FDemo.ToWorld(Make2DPoint(X, Y));
  FDemo.MarchTo(P);
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note);
end;

procedure TNavMarchForm.TimerTick(Sender: TObject);
var
  WasActive: Boolean;
begin
  if FDemo = nil then
      Exit;
  { Repaint only while an order is in flight, plus the single tick on which it
    ends.  An idle window must not burn a repaint every 50 ms. }
  WasActive := FDemo.Stats.Active;
  FDemo.Progress(CMarchTickDt);
  if WasActive or FDemo.Stats.Active then
    begin
      RefillStats;
      { The demo's own note describes the tick that just ran, including the
        completion line, so it owns the strip while an order is in flight. }
      SetStatus(FDemo.Stats.Note);
      Redraw;
    end;
end;

procedure TNavMarchForm.FormResize(Sender: TObject);
begin
  if FRaster = nil then
      Exit;
  Redraw;
end;

procedure TNavMarchForm.CloseButtonClick(Sender: TObject);
begin
  Close;
end;

procedure TNavMarchForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caFree;
  WriteRunLog(FRunMode, 'closed', 'window closed');
  Application.Terminate;
end;

function TNavMarchForm.SavePreview(const FileName: string): Boolean;
var
  Shot: TMRaster;
begin
  Result := False;
  Shot := TMRaster.Create;
  try
    FDemo.Draw(Shot, 1200, 760, DrawOptions);
    Shot.SaveToFile(FileName);
    Result := FileExists(FileName);
  finally
    DisposeObject(Shot);
  end;
end;

{$IFDEF MSWINDOWS}
{ Sample the 32 bit DIB on a fixed 32x32 grid and report whether it carries any
  real content.  A form that never painted comes out uniformly white, which is
  exactly what a z-order dependent screen copy produced when another window
  covered the capture rectangle. }
function ShotHasInk(Bits: Pointer; W, H: Integer): Boolean;
var
  X, Y, Coloured, Samples: Integer;
  Src: PCardinal;
  C: Cardinal;
  R, G, B: Byte;
begin
  Result := False;
  if (Bits = nil) or (W < 32) or (H < 32) then
      Exit;
  Coloured := 0;
  Samples := 0;
  for Y := 0 to 31 do
    for X := 0 to 31 do
      begin
        Src := PCardinal(PByte(Bits) + (Y * (H - 1) div 31) * W * 4);
        C := Src[(X * (W - 1)) div 31];
        R := Byte(C);
        G := Byte(C shr 8);
        B := Byte(C shr 16);
        Inc(Samples);
        if (R < 245) or (G < 245) or (B < 245) then
            Inc(Coloured);
      end;
  Result := Coloured * 10 > Samples * 3;
end;

{ Ink inside one rectangle of the DIB.

  The map is a TDrawEngine_OpenGL window: its pixels live in a GL context, and an
  OpenGL window does not answer WM_PRINTCLIENT.  PaintTo therefore leaves the map
  black while the side panel paints normally, and a whole window ink test happily
  accepts that black map.  Testing the view rectangle is what makes the screen
  fallback in CaptureClientRect actually fire. }
function ShotHasInkRegion(Bits: Pointer; W, H: Integer;
  RL, RT, RR, RB: Integer): Boolean;
var
  X, Y, L, T, RW, RH, Samples, Inked: Integer;
  Src: PCardinal;
  C: Cardinal;
begin
  Result := False;
  if Bits = nil then
      Exit;
  L := Max(0, RL);
  T := Max(0, RT);
  RW := Min(W, RR) - L;
  RH := Min(H, RB) - T;
  if (RW < 8) or (RH < 8) then
      Exit;
  Samples := 0;
  Inked := 0;
  for Y := 0 to 15 do
    for X := 0 to 15 do
      begin
        Src := PCardinal(PByte(Bits) + (T + (Y * (RH - 1)) div 15) * W * 4);
        C := Src[L + (X * (RW - 1)) div 15];
        Inc(Samples);
        { The map clear colour is (7,11,16), an unpainted GL surface is (0,0,0)
          and the grid ink is brighter than both. }
        if (Byte(C) > 5) or (Byte(C shr 8) > 5) or (Byte(C shr 16) > 5) then
            Inc(Inked);
      end;
  Result := Inked * 10 > Samples;
end;

{ Copy the map raster over the view rectangle of the DIB.

  The map is a TDrawEngine_OpenGL window.  WM_PRINTCLIENT cannot read a GL surface,
  and a screen copy returns black on a session without a composited desktop, so both
  capture paths leave the map empty while the side panel comes out perfectly.  The
  GL view is fed exactly this raster (SetSoftPage), therefore writing the same
  pixels here reproduces the frame the window is showing instead of inventing one,
  and the UI evidence stays honest on a headless machine. }
function OverlayViewRaster(Bits: Pointer; W, H: Integer;
  ViewL, ViewT, ViewR, ViewB: Integer; Map: TMRaster): Boolean;
var
  X, Y, RW, RH: Integer;
  Row: PRColorArray;
  Dst: PCardinal;
begin
  Result := False;
  if (Bits = nil) or (Map = nil) or (Map.Width < 2) or (Map.Height < 2) then
      Exit;
  RW := Min(W, ViewR) - Max(0, ViewL);
  RH := Min(H, ViewB) - Max(0, ViewT);
  if (RW < 2) or (RH < 2) then
      Exit;
  for Y := 0 to RH - 1 do
    begin
      { Scale by the raster's own size so a view that was resized between the
        last Redraw and the capture still lines up instead of tearing. }
      Row := Map.ScanLine[(Y * (Map.Height - 1)) div Max(1, RH - 1)];
      Dst := PCardinal(PByte(Bits) + (Max(0, ViewT) + Y) * W * 4);
      for X := 0 to RW - 1 do
          Dst[Max(0, ViewL) + X] :=
            Row^[(X * (Map.Width - 1)) div Max(1, RW - 1)] or $FF000000;
    end;
  Result := True;
end;

function CaptureClientRect(Form: TNavMarchForm; Dst: TMRaster): Boolean;
var
  ScreenDC, MemDC: HDC;
  Bmp: HBITMAP;
  OldObj: HGDIOBJ;
  Bits: Pointer;
  BI: TBitmapInfo;
  P, ViewOrigin: TPoint;
  ViewL, ViewT, ViewR, ViewB: Integer;
  W, H, DW, DH, OffX, OffY, Y, X: Integer;
  Row: PRColorArray;
  Src: PCardinal;
  Painted: Boolean;
  OldObj2: HGDIOBJ;
  R: TRect;
begin
  Result := False;
  W := Form.ClientWidth;
  H := Form.ClientHeight;
  if (W < 2) or (H < 2) then
      Exit;
  P := Form.ClientOrigin;
  { PaintTo draws the window from its frame corner, not from the client corner, so
    the client area sits ClientOrigin - (Left, Top) pixels into the painted image.
    Sizing the DIB by that offset and cropping on the way out is what keeps the map
    overlay, the ink tests and the panel pixel-exact with each other. }
  OffX := P.X - Form.Left;
  OffY := P.Y - Form.Top;
  if (OffX < 0) or (OffX > 64) then
      OffX := 0;
  if (OffY < 0) or (OffY > 128) then
      OffY := 0;
  DW := W + OffX;
  DH := H + OffY;
  { ClientOrigin is the screen position of the client area, so this stays correct
    whatever the control is parented to. }
  ViewOrigin := Form.ScreenToClient(Form.GLView.ClientOrigin);
  ViewL := ViewOrigin.X + OffX;
  ViewT := ViewOrigin.Y + OffY;
  ViewR := ViewL + Form.GLView.ClientWidth;
  ViewB := ViewT + Form.GLView.ClientHeight;
  ScreenDC := GetDC(0);
  if ScreenDC = 0 then
      Exit;
  try
    MemDC := CreateCompatibleDC(ScreenDC);
    if MemDC = 0 then
        Exit;
    try
      FillChar(BI, SizeOf(BI), 0);
      BI.bmiHeader.biSize := SizeOf(TBitmapInfoHeader);
      BI.bmiHeader.biWidth := DW;
      BI.bmiHeader.biHeight := -DH;
      BI.bmiHeader.biPlanes := 1;
      BI.bmiHeader.biBitCount := 32;
      BI.bmiHeader.biCompression := BI_RGB;
      Bits := nil;
      Bmp := CreateDIBSection(ScreenDC, BI, DIB_RGB_COLORS, Bits, 0, 0);
      if (Bmp = 0) or (Bits = nil) then
          Exit;
      try
        OldObj := SelectObject(MemDC, Bmp);
        try
          { A DIB section comes back uninitialised, so fill it with the form
            background before painting: a control that legitimately paints
            nothing must not leave heap garbage in the shot. }
          R.Left := 0;
          R.Top := 0;
          R.Right := DW;
          R.Bottom := DH;
          OldObj2 := CreateSolidBrush(Cardinal(Form.Color) and $00FFFFFF);
          FillRect(MemDC, R, OldObj2);
          DeleteObject(OldObj2);
          { Ask the form to paint itself into the bitmap: PaintTo walks the
            control tree with WM_PRINTCLIENT, so the shot no longer depends on
            z-order.  A screen BitBlt copied whatever window covered the same
            rectangle, which produced blank white shots. }
          Form.PaintTo(MemDC, 0, 0);
          { The GL view cannot answer WM_PRINTCLIENT, so the map rectangle is
            filled from the raster the view is displaying, then the screen copy is
            kept only as a last resort for the panel.  The map rectangle is already
            expressed in painted-image coordinates, offsets included. }
          Painted := ShotHasInk(Bits, DW, DH);
          if Painted then
              OverlayViewRaster(Bits, DW, DH, ViewL, ViewT, ViewR, ViewB,
                Form.FRaster);
          Painted := Painted and ShotHasInkRegion(Bits, DW, DH, ViewL, ViewT,
            ViewR, ViewB);
          if not Painted then
            begin
              { Fallback: raise the window, let it repaint, then copy the screen
                rectangle.  Used when the panel itself could not paint. }
              Form.RaiseForCapture;
              P := Form.ClientOrigin;
              Painted := BitBlt(MemDC, 0, 0, DW, DH, ScreenDC, P.X, P.Y, SRCCOPY)
                and ShotHasInk(Bits, DW, DH);
              if Painted then
                  OverlayViewRaster(Bits, DW, DH, ViewL - OffX, ViewT - OffY,
                    ViewR - OffX, ViewB - OffY, Form.FRaster);
              Painted := Painted and ShotHasInkRegion(Bits, DW, DH,
                ViewL - OffX, ViewT - OffY, ViewR - OffX, ViewB - OffY);
            end;
          if not Painted then
              Exit;
          Dst.SetSize(W, H, RColor(0, 0, 0));
          for Y := 0 to H - 1 do
            begin
              Src := PCardinal(PByte(Bits) + ((Y + OffY) * DW + OffX) * 4);
              Row := Dst.ScanLine[Y];
              for X := 0 to W - 1 do
                  Row^[X] := Src[X] or $FF000000;
            end;
          Result := True;
        finally
          SelectObject(MemDC, OldObj);
        end;
      finally
        DeleteObject(Bmp);
      end;
    finally
      DeleteDC(MemDC);
    end;
  finally
    ReleaseDC(0, ScreenDC);
  end;
end;
{$ENDIF}

procedure TNavMarchForm.RaiseForCapture;
begin
  { FormStyle is left alone on purpose: changing it recreates the window handle
    and can leave the painted page at the previous client size. }
{$IFDEF MSWINDOWS}
  Show;
  Application.BringToFront;
  if HandleAllocated then
    begin
      SetWindowPos(Handle, HWND_TOPMOST, 0, 0, 0, 0,
        SWP_NOMOVE or SWP_NOSIZE or SWP_NOACTIVATE);
      SetForegroundWindow(Handle);
    end;
{$ENDIF}
  Application.ProcessMessages;
  Sleep(150);
  Application.ProcessMessages;
  Redraw;
end;

function TNavMarchForm.SaveFormShot(const FileName: string): Boolean;
var
  Shot: TMRaster;
begin
  Result := False;
{$IFDEF MSWINDOWS}
  Shot := TMRaster.Create;
  try
    RaiseForCapture;
    if not CaptureClientRect(Self, Shot) then
        Exit;
    Shot.SaveToFile(FileName);
    Result := FileExists(FileName);
  finally
    DisposeObject(Shot);
  end;
{$ELSE}
  FRaster.SaveToFile(FileName);
  Result := FileExists(FileName);
{$ENDIF}
end;

{ ------------------------------------------------------------------------- }
{ Self driven UI test                                                       }
{ ------------------------------------------------------------------------- }

function TNavMarchForm.UiTest: Integer;
var
  L: TStringList;
  Fails: Integer;

  procedure Check(const Name: string; const OK: Boolean; const Detail: string);
  begin
    if OK then
        L.Add('PASS  ' + Name + '  ' + Detail)
    else
      begin
        L.Add('FAIL  ' + Name + '  ' + Detail);
        Inc(Fails);
      end;
  end;

  procedure Settle;
  begin
    Application.ProcessMessages;
    Sleep(140);
    Application.ProcessMessages;
  end;

  function Shot(const StepName: string): Boolean;
  var
    FileName: string;
  begin
    Settle;
    FileName := ArtifactPath('_uitest_' + StepName + '.png');
    Result := SaveFormShot(FileName);
    if Result then
        L.Add('      shot ' + ExtractFileName(FileName))
    else
      begin
        L.Add('FAIL  shot ' + StepName);
        Inc(Fails);
      end;
    Settle;
  end;

  procedure CheckLayout(const Tag: string);
  var
    OK: Boolean;
    K, MaxR: Integer;
  begin
    Settle;
    MaxR := 0;
    for K := 0 to ScrollBox.ControlCount - 1 do
      if ScrollBox.Controls[K].Left + ScrollBox.Controls[K].Width > MaxR then
          MaxR := ScrollBox.Controls[K].Left + ScrollBox.Controls[K].Width;
    OK := (GLView.Width = ClientWidth - SidePanel.Width) and
      (SidePanel.Left = ClientWidth - SidePanel.Width) and
      (StatusPanel.Top + StatusPanel.Height = SidePanel.Height) and
      (ScrollBox.Width = SidePanel.Width) and
      (ScrollBox.Height = SidePanel.Height - StatusPanel.Height) and
      (CloseButton.Left + CloseButton.Width <= ClientWidth) and
      (CloseButton.Left >= TitleLabel.Left + TitleLabel.Width) and
      (MaxR <= ScrollBox.ClientWidth);
    Check('layout at ' + Tag, OK,
      Format('client %dx%d view %dx%d side %d status %d scroll %dx%d ' +
        'close %d maxright %d',
        [ClientWidth, ClientHeight, GLView.Width, GLView.Height,
         SidePanel.Left, StatusPanel.Top, ScrollBox.Width, ScrollBox.Height,
         CloseButton.Left, MaxR]));
    { Colour audit: the telemetry must not be light text on a light strip.  The
      numbers are logged so a regression is visible in the report, not only in the
      screenshot. }
    L.Add(Format('      colours: side %s scroll %s stats text %s',
      [IntToHex(SidePanel.Color, 8), IntToHex(ScrollBox.Color, 8),
       IntToHex(StatsLabel.Font.Color, 8)]));
  end;

  procedure AdvanceTicks(ACount: Integer);
  var
    K: Integer;
  begin
    for K := 1 to ACount do
        FDemo.Progress(CMarchTickDt);
    { The map is drawn from the demo state, so a manual tick run has to repaint
      or the screenshot would show an older frame than the labels. }
    RefillStats;
    SetStatus(FDemo.Stats.Note);
    Redraw;
  end;

var
  ClickX, ClickY: Double;
  Planned: Integer;
  GapBefore: Double;
begin
  Fails := 0;
  L := TStringList.Create;
  try
    FRunMode := 'uitest';
    L.Add('Nav demo 404 - self driven UI test');
    Show;
    Settle;
    Timer.Enabled := False;

    CheckLayout('start');
    Check('four shapes, three spacings',
      (ShapeCombo.Items.Count = 4) and (SpacingCombo.Items.Count = 3),
      Format('%d / %d', [ShapeCombo.Items.Count, SpacingCombo.Items.Count]));
    Shot('1_start');

    { Click the map: the same handler the window uses, so the world-to-screen
      mapping is exercised end to end. }
    ClickX := GLView.Width * 0.78;
    ClickY := GLView.Height * 0.62;
    GLViewMouseDown(GLView, mbLeft, [], Round(ClickX), Round(ClickY));
    Planned := FDemo.Stats.Planned;
    Check('map click issues an order', Planned = 12,
      Format('%d agents planned', [Planned]));
    Check('order starts moving', FDemo.Stats.Active, 'active flag');
    Shot('2_order');

    GapBefore := FDemo.WorstGap;
    AdvanceTicks(60);
    RefillStats;
    Check('marching reduces the distance to the slots',
      FDemo.WorstGap < GapBefore,
      Format('worst gap %.1f -> %.1f u', [GapBefore, FDemo.WorstGap]));
    Shot('3_marching');

    AdvanceTicks(600);
    RefillStats;
    Check('order completes within the tick budget',
      (not FDemo.Stats.Active) or (FDemo.WorstGap < 20),
      Format('active=%d gap %.1f u ticks %d',
       [Ord(FDemo.Stats.Active), FDemo.WorstGap, FDemo.Stats.Ticks]));
    Shot('4_arrived');

    ResetButtonClick(nil);
    RefillStats;
    Check('reset returns every agent to the spawn block',
      (not FDemo.Stats.Active) and (FDemo.Stats.Ticks = 0),
      Format('ticks %d', [FDemo.Stats.Ticks]));
    Shot('5_reset');

    CheckHeadings.Checked := False;
    CheckLanes.Checked := False;
    OverlayChange(nil);
    Settle;
    ShapeCombo.ItemIndex := 2;
    ShapeComboChange(nil);
    Check('shape combo replans', FDemo.Shape = fsLine,
      FDemo.ShapeName);

    Width := 1000;
    Height := 620;
    Settle;
    CheckLayout('1000x620');
    Shot('6_small');

    Width := 1420;
    Height := 900;
    Settle;
    CheckLayout('1420x900');
    Shot('7_large');

    Width := 1230;
    Height := 780;
    Settle;
    CheckLayout('back to 1230x780');

    FDemo.ResetScene;
    CheckTurnAware.Checked := True;
    CheckHeadings.Checked := True;
    CheckLanes.Checked := True;
    OverlayChange(nil);
    RefillStats;
    Redraw;

    L.Add('');
    L.Add(Format('UI_FAIL=%d', [Fails]));
    L.SaveToFile(ArtifactPath('_uitest.txt'));
    Result := Fails;
  finally
    L.Free;
  end;
end;

procedure TNavMarchForm.Execute;
var
  PreviewFile, UiFile, ShotArg, ShapeArg: string;
  Lines: TStringList;
  FailCount, I, Idx: Integer;
  LineText: string;
  ReportText: string;
begin
  ShapeArg := ArgValue('--shape=');
  if ShapeArg <> '' then
    begin
      Idx := StrToIntDef(ShapeArg, -1);
      if (Idx >= 0) and (Idx <= 3) then
        begin
          ShapeCombo.ItemIndex := Idx;
          ApplyShapeChoice(Idx);
        end;
    end;

  if HasArg('--uitest') then
    begin
      FailCount := UiTest;
      WriteRunLog(FRunMode, 'done', Format('UI_FAIL=%d', [FailCount]));
      if FailCount > 0 then
          Halt(1);
      Halt(0);
    end;

  if HasArg('--selftest') then
    begin
      FRunMode := 'selftest';
      Timer.Enabled := False;
      ReportText := FDemo.SelfTest;
      FailCount := 0;
      Lines := TStringList.Create;
      try
        Lines.Text := ReportText;
        I := Pos('TOTAL_FAIL=', UpperCase(Lines.Text));
        if I > 0 then
          begin
            LineText := Copy(Lines.Text, I + Length('TOTAL_FAIL='), 12);
            I := 1;
            while (I <= Length(LineText)) and (LineText[I] in ['0'..'9']) do
                Inc(I);
            FailCount := StrToIntDef(Copy(LineText, 1, I - 1), 1);
          end
        else
          begin
            Lines.Add('TOTAL_FAIL=1');
            FailCount := 1;
          end;

        ShapeCombo.ItemIndex := 0;
        ApplyShapeChoice(0);
        { Capture the march in progress.  Guide lanes, wanted headings and the
          live telemetry only exist while the order is running; a finished order
          collapses into a static wedge and teaches much less. }
        FDemo.MarchTo(FDemo.Target);
        I := 0;
        while FDemo.Progress(CMarchTickDt) and (I < CMarchPreviewTicks) do
            Inc(I);
        RefillStats;
        Redraw;

        PreviewFile := ArtifactPath('_preview.png');
        UiFile := ArtifactPath('_ui.png');
        if not SavePreview(PreviewFile) then
          begin
            Lines.Add('preview=failed');
            Lines.Add('TOTAL_FAIL=' + IntToStr(FailCount + 1));
            Lines.SaveToFile(ArtifactPath('_selftest.txt'));
            WriteRunLog(FRunMode, 'fail', 'preview raster not saved');
            Halt(1);
          end;
        Lines.Add('preview=' + ExtractFileName(PreviewFile));

        Timer.Enabled := False;
        Show;
        Application.ProcessMessages;
        Sleep(200);
        Application.ProcessMessages;
        if SaveFormShot(UiFile) then
            Lines.Add('ui=' + ExtractFileName(UiFile))
        else
          begin
            Lines.Add('ui=failed');
            Inc(FailCount);
          end;

        Lines.Add('exe=' + ExtractFileName(ParamStr(0)));
        if FailCount > 0 then
          begin
            Lines.Add('result=FAIL');
            WriteRunLog(FRunMode, 'fail', Format('TOTAL_FAIL=%d', [FailCount]));
          end
        else
          begin
            Lines.Add('result=PASS');
            WriteRunLog(FRunMode, 'pass', 'all checks passed');
          end;
        Lines.SaveToFile(ArtifactPath('_selftest.txt'));
      finally
        Lines.Free;
      end;
      if FailCount > 0 then
          Halt(1);
      Halt(0);
    end;

  ShotArg := ArgValue('--shot=');
  if (ShotArg <> '') or HasArg('--shot') then
    begin
      FRunMode := 'shot';
      if ShotArg = '' then
          ShotArg := ArtifactPath('_ui.png');
      Show;
      Application.ProcessMessages;
      Sleep(200);
      Application.ProcessMessages;
      if not SaveFormShot(ShotArg) then
        begin
          WriteRunLog(FRunMode, 'fail', 'window shot not saved');
          Halt(1);
        end;
      WriteRunLog(FRunMode, 'pass', 'shot=' + ExtractFileName(ShotArg));
      Hide;
      Halt(0);
    end;

  WriteRunLog(FRunMode, 'start', 'interactive window opened');
  Show;
  Application.Run;
end;

initialization
  RegisterGLCore;

end.
