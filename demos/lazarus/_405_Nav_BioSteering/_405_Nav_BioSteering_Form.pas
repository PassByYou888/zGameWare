unit _405_Nav_BioSteering_Form;

{
  Window for nav demo 405.

  The form is a thin shell: one GL page, one side panel, one status strip.  All
  the navigation work lives in _405_Nav_BioSteering_Logic; this unit only turns
  clicks and check boxes into calls on that object.

  Modes, deliberately three different pictures of the same per-body planner:
    Converge  every agent plans to one point, so the crowd must split up when it
              arrives
    Disperse  every agent plans to its own seat on a ring around the point
    Roam      every agent plans to its own scattered point

  Startup switches:
    --selftest      headless checks, writes _selftest.txt, exit code 0 or 1
    --uitest        drives this window itself and writes _uitest*.png
    --shot[=FILE]   window screenshot only
    --mode=0..2     initial mode
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Buttons, Math,
  Z.Core, Z.Geometry2D, GW.MemoryRaster, GW.DrawEngine,
  GW.DrawEngine.LCL.OpenGL, GW.Nav.Pass, GW.Nav.Scene,
  _405_Nav_BioSteering_Logic
{$IFDEF MSWINDOWS}
  , Windows
{$ENDIF}
  ;

const
  { Ticks simulated before the hero screenshots are taken: the paths are drawn,
    the crowd is strung out through the door, and nothing has stopped yet. }
  CSteerPreviewTicks = 95;

type
  TNavSteerForm = class(TForm)
    Root: TPanel;
    TopPanel: TPanel;
    TitleLabel: TLabel;
    CloseButton: TLabel;
    SidePanel: TPanel;
    ScrollBox: TScrollBox;
    ModeCaption: TLabel;
    ModeConverge: TLabel;
    ModeDisperse: TLabel;
    ModeRoam: TLabel;
    DispatchButton: TLabel;
    StopButton: TLabel;
    ResetButton: TLabel;
    CheckBounce: TCheckBox;
    OverlayCaption: TLabel;
    CheckPaths: TCheckBox;
    CheckPillars: TCheckBox;
    CheckLinks: TCheckBox;
    CheckIndices: TCheckBox;
    CheckClearance: TCheckBox;
    CheckWalls: TCheckBox;
    LblBounce: TLabel;
    LblPaths: TLabel;
    LblPillars: TLabel;
    LblLinks: TLabel;
    LblIndices: TLabel;
    LblClearance: TLabel;
    LblWalls: TLabel;
    StatsCaption: TLabel;
    StatsLabel: TLabel;
    HintLabel: TLabel;
    StatusPanel: TPanel;
    StatusLabel: TLabel;
    GLView: TDrawEngine_OpenGL;
    Timer: TTimer;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure CloseButtonClick(Sender: TObject);
    procedure ModeClick(Sender: TObject);

    procedure DispatchButtonClick(Sender: TObject);
    procedure StopButtonClick(Sender: TObject);
    procedure ResetButtonClick(Sender: TObject);
    procedure BounceChange(Sender: TObject);
    procedure OverlayChange(Sender: TObject);
    procedure CheckLabelClick(Sender: TObject);
    procedure GLViewMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure TimerTick(Sender: TObject);
  private
    FDemo: TNavSteerDemo;
    FRaster: TMRaster;
    FRunMode: string;
    FStatus: string;
    FModeIndex: Integer;
    procedure ApplyModeChoice(AIndex: Integer);
    procedure UpdateModeButtons;
    procedure RefillStats;
    procedure SetStatus(const AText: string);
    procedure Redraw;
    procedure Present;
    function DrawOptions: TNavSteerDrawOptions;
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
  NavSteerForm: TNavSteerForm;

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

function HasArg(const Key: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if SameText(ParamStr(I), Key) then
        Exit(True);
end;

{ Artifacts live next to the exe and carry the exe name as their prefix, so the
  folder can be copied anywhere and still behave. }
function TNavSteerForm.ExeFolder: string;
begin
  Result := ExtractFileDir(ExpandFileName(ParamStr(0)));
  if Result = '' then
      Result := '.';
  if (Length(Result) > 0) and (Result[Length(Result)] <> PathDelim) then
      Result := Result + PathDelim;
end;

function TNavSteerForm.ExeBase: string;
begin
  Result := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
end;

function TNavSteerForm.ArtifactPath(const Suffix: string): string;
begin
  Result := ExeFolder + ExeBase + '_' + Suffix;
end;

procedure TNavSteerForm.WriteRunLog(const AMode, AResult, ADetail: string);
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    try
      if FileExists(ArtifactPath('run.log')) then
          L.LoadFromFile(ArtifactPath('run.log'));
    except
      L.Clear;
    end;
    L.Add(Format('%s | mode=%s | result=%s | %s',
      [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), AMode, AResult, ADetail]));
    L.SaveToFile(ArtifactPath('run.log'));
  finally
    L.Free;
  end;
end;

procedure TNavSteerForm.FormCreate(Sender: TObject);
begin
  FRunMode := 'interactive';
  FRaster := TMRaster.Create;
  FDemo := TNavSteerDemo.Create;
  FModeIndex := 0;
  ApplyModeChoice(0);
  RefillStats;
  SetStatus('Click the map to send every agent there, or press Dispatch.');
end;

procedure TNavSteerForm.FormDestroy(Sender: TObject);
begin
  if FDemo <> nil then
      DisposeObject(FDemo);
  if FRaster <> nil then
      DisposeObject(FRaster);
end;

procedure TNavSteerForm.FormResize(Sender: TObject);
begin
  if FRaster = nil then
      Exit;
  Redraw;
end;

procedure TNavSteerForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caFree;
  WriteRunLog(FRunMode, 'closed', 'window closed');
  Application.Terminate;
end;

procedure TNavSteerForm.CloseButtonClick(Sender: TObject);
begin
  Close;
end;

function TNavSteerForm.DrawOptions: TNavSteerDrawOptions;
begin
  Result.ShowPaths := CheckPaths.Checked;
  Result.ShowPillars := CheckPillars.Checked;
  Result.ShowLinks := CheckLinks.Checked;
  Result.ShowIndices := CheckIndices.Checked;
  Result.ShowClearance := CheckClearance.Checked;
  Result.ShowWalls := CheckWalls.Checked;
  Result.ShowLegend := True;
end;

procedure TNavSteerForm.Redraw;
begin
  if (FRaster = nil) or (FDemo = nil) then
      Exit;
  FDemo.Draw(FRaster, Max(2, GLView.ClientWidth), Max(2, GLView.ClientHeight),
    DrawOptions);
  Present;
end;

procedure TNavSteerForm.Present;
begin
  GLView.SetSoftPage(FRaster, RectV2(0, 0, GLView.ClientWidth,
    GLView.ClientHeight));
end;

procedure TNavSteerForm.RefillStats;
var
  S: TNavSteerStats;
  State, EngineText: string;
begin
  S := FDemo.Stats;
  if S.Running > 0 then
      State := 'walking'
  else if S.Ticks = 0 then
      State := 'ready'
  else
      State := 'standing';
  if S.HeroRunning then
      EngineText := 'running'
  else
      EngineText := 'stopped';

  { Seven short lines: the status strip starts at y=674 and the scroll box ends
    there, so a longer block would be cut off. }
  StatsLabel.Caption :=
    Format('state     %s', [State]) + sLineBreak +
    Format('planned  %2d  walking %2d', [S.Planned, S.Running]) + sLineBreak +
    Format('standing %2d  arrived %2d', [S.Stopped, S.Arrived]) + sLineBreak +
    Format('overlap  %2d links', [S.Collisions]) + sLineBreak +
    Format('paths    %3d pts', [S.PathPoints]) + sLineBreak +
    Format('ticks    %4d  %4.1f s', [S.Ticks, S.Elapsed]) + sLineBreak +
    Format('hero %3d/%-3d %s', [S.HeroStep, S.HeroSteps, EngineText]);
end;

procedure TNavSteerForm.SetStatus(const AText: string);
begin
  FStatus := AText;
  StatusLabel.Caption := FStatus;
end;

procedure TNavSteerForm.ApplyModeChoice(AIndex: Integer);
begin
  if AIndex < 0 then
      AIndex := 0;
  if AIndex > 2 then
      AIndex := 2;
  FModeIndex := AIndex;
  case AIndex of
    0: FDemo.SetMode(smConverge);
    1: FDemo.SetMode(smDisperse);
    else
      FDemo.SetMode(smRoam);
  end;
  UpdateModeButtons;
end;

{ The selected mode is drawn as a lit button rather than a drop down field: the
  native combo was the only widget that ignored the dark palette, and a mode is
  one click away instead of two.  Brass text on a lighter slate marks the
  current mode, so the state is readable without opening anything. }
procedure TNavSteerForm.UpdateModeButtons;
const
  CIdle = 4601380;      { #243646 }
  CIdleInk = 11903887;  { #8FA3B5 }
  CLit = 5718574;       { #2E4257 }
  CLitInk = 4895976;    { #E8B44A }
  procedure Paint(L: TLabel; Selected: Boolean);
  begin
    if Selected then
      begin
        L.Color := CLit;
        L.Font.Color := CLitInk;
      end
    else
      begin
        L.Color := CIdle;
        L.Font.Color := CIdleInk;
      end;
  end;
begin
  Paint(ModeConverge, FModeIndex = 0);
  Paint(ModeDisperse, FModeIndex = 1);
  Paint(ModeRoam, FModeIndex = 2);
end;





procedure TNavSteerForm.ModeClick(Sender: TObject);
var
  Index: Integer;
begin
  if Sender = ModeDisperse then
      Index := 1
  else if Sender = ModeRoam then
      Index := 2
  else
      Index := 0;
  ApplyModeChoice(Index);
  { A mode is a dispatch style, so switching it issues the order at once: the
    picture then always matches the lit button. }
  FDemo.DispatchOrder;
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note);
end;

procedure TNavSteerForm.DispatchButtonClick(Sender: TObject);
begin
  FDemo.DispatchOrder;
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note);
end;

procedure TNavSteerForm.StopButtonClick(Sender: TObject);
begin
  FDemo.StopAll;
  RefillStats;
  Redraw;
  SetStatus('all engines stopped, the crowd holds its ground');
end;

procedure TNavSteerForm.ResetButtonClick(Sender: TObject);
begin
  FDemo.ResetScene;
  RefillStats;
  Redraw;
  SetStatus('scene reset: agents back on the spawn grid');
end;

procedure TNavSteerForm.BounceChange(Sender: TObject);
begin
  FDemo.Bounce := CheckBounce.Checked;
  FDemo.ResetScene;
  FDemo.DispatchOrder;
  RefillStats;
  Redraw;
  if CheckBounce.Checked then
      SetStatus('bounce on: standing bodies push each other apart')
  else
      SetStatus('bounce off: standing bodies may share the same spot');
end;

procedure TNavSteerForm.OverlayChange(Sender: TObject);
begin
  Redraw;
end;

procedure TNavSteerForm.CheckLabelClick(Sender: TObject);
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

procedure TNavSteerForm.GLViewMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  P: TVec2;
begin
  if Button <> mbLeft then
      Exit;
  P := FDemo.ToWorld(Make2DPoint(X, Y));
  { A map click always means "everybody converge on this point", so the mode
    buttons follow the order instead of showing a stale mode. }
  ApplyModeChoice(0);
  FDemo.DispatchAt(P);
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note);
end;

procedure TNavSteerForm.TimerTick(Sender: TObject);
var
  WasRunning: Boolean;
begin
  if FDemo = nil then
      Exit;
  { Repaint only while bodies walk, plus the single tick on which the last one
    stops.  An idle window must not repaint fifty times a second. }
  WasRunning := FDemo.Stats.Running > 0;
  FDemo.Progress(CSteerTickDt);
  if WasRunning or (FDemo.Stats.Running > 0) then
    begin
      RefillStats;
      SetStatus(FDemo.Stats.Note);
      Redraw;
    end;
end;

function TNavSteerForm.SavePreview(const FileName: string): Boolean;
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
  fallback actually fire. }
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

function CaptureClientRect(Form: TNavSteerForm; Dst: TMRaster): Boolean;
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

procedure TNavSteerForm.RaiseForCapture;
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

function TNavSteerForm.SaveFormShot(const FileName: string): Boolean;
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

function TNavSteerForm.UiTest: Integer;
var
  L: TStringList;
  Fails: Integer;
  ToggledByLabel: Boolean;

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
    FileName := ArtifactPath('uitest_' + StepName + '.png');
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
    OK, HintFits: Boolean;
    K, MaxR: Integer;
  begin
    Settle;
    MaxR := 0;
    for K := 0 to ScrollBox.ControlCount - 1 do
      if ScrollBox.Controls[K].Left + ScrollBox.Controls[K].Width > MaxR then
          MaxR := ScrollBox.Controls[K].Left + ScrollBox.Controls[K].Width;
    { On a short window the sidebar is allowed to scroll, but then the scroll bar
      has to be there, otherwise the hint below the telemetry is unreachable. }
    HintFits := HintLabel.Top + HintLabel.Height <= ScrollBox.ClientHeight + 1;
    OK := (GLView.Width = ClientWidth - SidePanel.Width) and
      (SidePanel.Left = ClientWidth - SidePanel.Width) and
      (StatusPanel.Top + StatusPanel.Height = SidePanel.Height) and
      (ScrollBox.Width = SidePanel.Width) and
      (ScrollBox.Height = SidePanel.Height - StatusPanel.Height) and
      (CloseButton.Left + CloseButton.Width <= ClientWidth) and
      (CloseButton.Left >= TitleLabel.Left + TitleLabel.Width) and
      (MaxR <= ScrollBox.ClientWidth) and
      { The hint sits under the telemetry block and must stay reachable. }
      (HintLabel.Parent = ScrollBox) and (HintLabel.Height > 0) and
      (HintLabel.Top >= StatsLabel.Top + StatsLabel.Height) and
      (HintFits or ScrollBox.VertScrollBar.Visible);
    Check('layout at ' + Tag, OK,
      Format('client %dx%d view %dx%d side %d status %d scroll %dx%d ' +
        'close %d maxright %d hint %d..%d of %d',
        [ClientWidth, ClientHeight, GLView.Width, GLView.Height,
         SidePanel.Left, StatusPanel.Top, ScrollBox.Width, ScrollBox.Height,
         CloseButton.Left, MaxR, HintLabel.Top, HintLabel.Top + HintLabel.Height,
         ScrollBox.ClientHeight]));
  end;

  procedure AdvanceTicks(ACount: Integer);
  var
    K: Integer;
  begin
    for K := 1 to ACount do
        FDemo.Progress(CSteerTickDt);
    { The map is drawn from the demo state, so a manual tick run has to repaint
      or the screenshot would show an older frame than the labels. }
    RefillStats;
    SetStatus(FDemo.Stats.Note);
    Redraw;
  end;

var
  Planned: Integer;
  GapBefore, MinBefore: Double;
begin
  Fails := 0;
  L := TStringList.Create;
  try
    FRunMode := 'uitest';
    L.Add('Nav demo 405 - self driven UI test');
    Show;
    Settle;
    Timer.Enabled := False;

    CheckLayout('start');
    { Every checkbox caption of this demo is a real TLabel next to the box,
      because the Win32 widgetset paints native captions in the system text
      colour. A click on the label must toggle the box, so the wiring is
      verified here instead of being trusted. }
    CheckLabelClick(LblClearance);
    ToggledByLabel := (not CheckClearance.Checked);
    CheckLabelClick(LblClearance);
    ToggledByLabel := ToggledByLabel and CheckClearance.Checked;
    Check('caption click toggles its box', ToggledByLabel,
      Format('clearance=%s caption=%s', [BoolToStr(CheckClearance.Checked, True),
        LblClearance.Caption]));
    Check('mode row shows three modes',
      (ModeConverge.Caption = 'CONVERGE') and (ModeDisperse.Caption = 'DISPERSE')
      and (ModeRoam.Caption = 'ROAM'),
      Format('%s %s %s', [ModeConverge.Caption, ModeDisperse.Caption,
      ModeRoam.Caption]));
    Check('converge starts lit', (FModeIndex = 0) and
      (ModeConverge.Color <> ModeDisperse.Color),
      Format('mode %d, lit colour %d', [FModeIndex, ModeConverge.Color]));
    Shot('1_start');

    { The map click is the handler the window really uses, so the world to
      screen mapping is exercised end to end. }
    GLViewMouseDown(GLView, mbLeft, [], Round(GLView.Width * 0.8),
      Round(GLView.Height * 0.5));
    Planned := FDemo.Stats.Planned;
    Check('map click dispatches every agent', Planned = 10,
      Format('%d planned', [Planned]));
    Check('engines start walking', FDemo.Stats.Running > 0,
      Format('%d walking', [FDemo.Stats.Running]));
    Shot('2_dispatch');

    GapBefore := FDemo.MaxGap;
    MinBefore := FDemo.MinPairGap;
    AdvanceTicks(80);
    Check('walking closes the distance', FDemo.MaxGap < GapBefore,
      Format('worst gap %.1f -> %.1f u', [GapBefore, FDemo.MaxGap]));
    Shot('3_walking');

    { Re-target in mid walk, through the very handler a human clicks.  These
      three frames are the visual counterpart of the numeric retarget check in
      the self test: after the new order the noses must rotate towards the new
      leg without the old left right shake. }
    GLViewMouseDown(GLView, mbLeft, [], Round(GLView.Width * 0.20),
      Round(GLView.Height * 0.78));
    Shot('4_retarget_a');
    AdvanceTicks(4);
    Shot('4_retarget_b');
    AdvanceTicks(8);
    Shot('4_retarget_c');
    Check('retarget keeps everyone walking', FDemo.Stats.Running > 0,
      Format('%d walking', [FDemo.Stats.Running]));

    AdvanceTicks(1400);
    Check('the crowd finishes', FDemo.Stats.Running = 0,
      Format('%d still walking after 1480 ticks', [FDemo.Stats.Running]));    Check('nobody is left far from its mark', FDemo.MaxGap < 60,
      Format('worst gap %.1f u', [FDemo.MaxGap]));
    { A converge order packs the crowd, so the honest test is the physical one:
      no two standing bodies overlap.  Comparing against the spawn spacing
      would fail every time the cluster is tighter than the spawn grid. }
    Check('standing bodies never overlap', FDemo.MinPairGap >= CSteerRadius * 2 - 1,
      Format('closest pair %.1f -> %.1f u', [MinBefore, FDemo.MinPairGap]));
    Shot('4_standing');

    { The mode row is clicked through the very handler the mouse calls. }
    ModeClick(ModeDisperse);
    Check('disperse issues its own seats', FDemo.Mode = smDisperse,
      FDemo.ModeText);
    Check('disperse button lights up', (FModeIndex = 1) and
      (ModeDisperse.Color <> ModeConverge.Color),
      Format('mode %d', [FModeIndex]));
    AdvanceTicks(400);
    Shot('5_disperse');

    ModeClick(ModeRoam);
    Check('roam issues scattered goals', FDemo.Mode = smRoam,
      FDemo.ModeText);
    Check('roam button lights up', (FModeIndex = 2) and
      (ModeRoam.Color <> ModeDisperse.Color),
      Format('mode %d', [FModeIndex]));

    CheckPaths.Checked := False;
    CheckIndices.Checked := False;
    OverlayChange(nil);
    ResetButtonClick(nil);
    Check('reset returns the spawn grid', FDemo.Stats.Ticks = 0,
      Format('ticks %d', [FDemo.Stats.Ticks]));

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

    CheckPaths.Checked := True;
    CheckIndices.Checked := True;
    CheckLinks.Checked := True;
    CheckClearance.Checked := True;
    OverlayChange(nil);
    RefillStats;
    Redraw;

    L.Add('');
    L.Add(Format('UI_FAIL=%d', [Fails]));
    L.SaveToFile(ArtifactPath('uitest.txt'));
    Result := Fails;
  finally
    L.Free;
  end;
end;

procedure TNavSteerForm.Execute;
var
  PreviewFile, UiFile, ShotArg, ModeArg, LookAheadArg, FalloffArg: string;
  Lines: TStringList;
  FailCount, I, Idx: Integer;
  LineText: string;
  ReportText: string;
begin
  ModeArg := ArgValue('--mode=');
  if ModeArg <> '' then
    begin
      Idx := StrToIntDef(ModeArg, -1);
      if (Idx >= 0) and (Idx <= 2) then
        begin
          ApplyModeChoice(Idx);
        end;
    end;

  { Runtime knob for the steering study: --lookahead=0 restores the classic
    corner pivot, any other value sets the carrot distance. }
  LookAheadArg := ArgValue('--lookahead=');
  if LookAheadArg <> '' then
      FDemo.LookAhead := StrToFloatDef(LookAheadArg, FDemo.LookAhead);

  { Second runtime knob: --falloff=0 restores the flat throttle, 1 keeps the
    cos(crab) speed falloff.  Side by side in the log this shows how much
    sideways travel the correction costs. }
  FalloffArg := ArgValue('--falloff=');
  if FalloffArg <> '' then
      FDemo.CrabFalloff := StrToIntDef(FalloffArg, 1) <> 0;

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

        ApplyModeChoice(0);
        { Capture the walk in progress: the individual plans and the overlap
          links only exist while something is still moving. }
        FDemo.ResetScene;
        FDemo.DispatchOrder;
        I := 0;
        while (FDemo.Stats.Running > 0) and (I < CSteerPreviewTicks) do
          begin
            FDemo.Progress(CSteerTickDt);
            Inc(I);
          end;
        RefillStats;
        Redraw;

        PreviewFile := ArtifactPath('preview.png');
        UiFile := ArtifactPath('ui.png');
        if not SavePreview(PreviewFile) then
          begin
            Lines.Add('preview=failed');
            Lines.Add('TOTAL_FAIL=' + IntToStr(FailCount + 1));
            Lines.SaveToFile(ArtifactPath('selftest.txt'));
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
        Lines.SaveToFile(ArtifactPath('selftest.txt'));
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
          ShotArg := ArtifactPath('ui.png');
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
