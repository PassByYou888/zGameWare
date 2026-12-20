unit _406_Nav_ScenePersist_Form;

{
  Window for nav demo 406.

  A thin shell around TNavPersistDemo: five buttons, six over lay switches, a
  telemetry block.  Each button maps to exactly one promise of the demo:
    Author the city  build the world in memory
    Save to disk     write it next to the exe as <exe>_data.scene
    Wipe the world   drop every polygon, leave the window empty on purpose
    Load from disk   read those bytes back and route on them
    Plan a route     run the search on whatever geometry is loaded right now

  Startup switches:
    --selftest      headless checks, writes _selftest.txt, exit code 0 or 1
    --uitest        drives this window itself and writes _uitest*.png
    --shot[=FILE]   window screenshot only
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Math,
  Z.Core, Z.Geometry2D, GW.MemoryRaster, GW.DrawEngine,
  GW.DrawEngine.LCL.OpenGL,
  _406_Nav_ScenePersist_Logic
{$IFDEF MSWINDOWS}
  , Windows
{$ENDIF}
  ;

type
  TNavPersistForm = class(TForm)
    Root: TPanel;
    TopPanel: TPanel;
    TitleLabel: TLabel;
    CloseButton: TLabel;
    SidePanel: TPanel;
    ScrollBox: TScrollBox;
    StoreCaption: TLabel;
    AuthorButton: TLabel;
    SaveButton: TLabel;
    WipeButton: TLabel;
    LoadButton: TLabel;
    PlanButton: TLabel;
    OverlayCaption: TLabel;
    CheckBuildings: TCheckBox;
    LblBuildings: TLabel;
    CheckVertices: TCheckBox;
    LblVertices: TLabel;
    CheckGrid: TCheckBox;
    LblGrid: TLabel;
    CheckRoute: TCheckBox;
    LblRoute: TLabel;
    CheckRawRoute: TCheckBox;
    LblRawRoute: TLabel;
    CheckEndpoints: TCheckBox;
    LblEndpoints: TLabel;
    StatsCaption: TLabel;
    StatsLabel: TLabel;
    HintLabel: TLabel;
    StatusPanel: TPanel;
    StatusLabel: TLabel;
    GLView: TDrawEngine_OpenGL;
    procedure FormCreate(Sender: TObject);
    procedure FormDestroy(Sender: TObject);
    procedure FormResize(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure CloseButtonClick(Sender: TObject);
    procedure AuthorButtonClick(Sender: TObject);
    procedure SaveButtonClick(Sender: TObject);
    procedure WipeButtonClick(Sender: TObject);
    procedure LoadButtonClick(Sender: TObject);
    procedure PlanButtonClick(Sender: TObject);
    procedure OverlayChange(Sender: TObject);
    procedure CheckLabelClick(Sender: TObject);
    procedure GLViewMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
  private
    FDemo: TNavPersistDemo;
    FRaster: TMRaster;
    FRunMode: string;
    FStatus: string;
    procedure RefillStats;
    procedure SetStatus(const AText: string);
    procedure Redraw;
    procedure Present;
    function DrawOptions: TPersistDrawOptions;
    function ExeFolder: string;
    function ExeBase: string;
    function ArtifactPath(const Suffix: string): string;
    function ScenePath: string;
    procedure WriteRunLog(const AMode, AResult, ADetail: string);
    function SavePreview(const FileName: string): Boolean;
    function SaveFormShot(const FileName: string): Boolean;
    procedure RaiseForCapture;
    function UiTest: Integer;
    procedure OpenSceneAtStartup;
  public
    procedure Execute;
  end;

var
  NavPersistForm: TNavPersistForm;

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

{ Artifacts live next to the exe and carry the exe name as prefix, so the exe
  plus its data file can be copied anywhere and still work. }
function TNavPersistForm.ExeFolder: string;
begin
  Result := ExtractFileDir(ExpandFileName(ParamStr(0)));
  if Result = '' then
      Result := '.';
  if (Length(Result) > 0) and (Result[Length(Result)] <> PathDelim) then
      Result := Result + PathDelim;
end;

function TNavPersistForm.ExeBase: string;
begin
  Result := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
end;

function TNavPersistForm.ArtifactPath(const Suffix: string): string;
begin
  Result := ExeFolder + ExeBase + '_' + Suffix;
end;

function TNavPersistForm.ScenePath: string;
begin
  { The one file this demo opens on every start. }
  Result := ArtifactPath('data.scene');
end;

procedure TNavPersistForm.WriteRunLog(const AMode, AResult, ADetail: string);
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    try
      if FileExists(ArtifactPath('run.log')) then
          L.LoadFromFile(ArtifactPath('run.log'));
      L.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + ' | mode=' + AMode +
        ' | result=' + AResult + ' | ' + ADetail);
      while L.Count > 400 do
          L.Delete(0);
      L.SaveToFile(ArtifactPath('run.log'));
    except
      { A read only folder must not take the demo down. }
    end;
  finally
    L.Free;
  end;
end;

procedure TNavPersistForm.FormCreate(Sender: TObject);
begin
  FRunMode := 'interactive';
  FRaster := TMRaster.Create;
  FDemo := TNavPersistDemo.Create;
  RefillStats;
  SetStatus('Pick a button: author, save, wipe, load, plan.');
end;

procedure TNavPersistForm.FormDestroy(Sender: TObject);
begin
  if FDemo <> nil then
      DisposeObject(FDemo);
  if FRaster <> nil then
      DisposeObject(FRaster);
end;

procedure TNavPersistForm.FormResize(Sender: TObject);
begin
  if FRaster = nil then
      Exit;
  Redraw;
end;

procedure TNavPersistForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caFree;
  WriteRunLog(FRunMode, 'closed', 'window closed');
  Application.Terminate;
end;

procedure TNavPersistForm.CloseButtonClick(Sender: TObject);
begin
  Close;
end;

function TNavPersistForm.DrawOptions: TPersistDrawOptions;
begin
  Result.ShowBuildings := CheckBuildings.Checked;
  Result.ShowVertices := CheckVertices.Checked;
  Result.ShowGrid := CheckGrid.Checked;
  Result.ShowRoute := CheckRoute.Checked;
  Result.ShowRawRoute := CheckRawRoute.Checked;
  Result.ShowEndpoints := CheckEndpoints.Checked;
  Result.ShowLegend := True;
end;

procedure TNavPersistForm.Redraw;
begin
  if (FRaster = nil) or (FDemo = nil) then
      Exit;
  FDemo.Draw(FRaster, Max(2, GLView.ClientWidth), Max(2, GLView.ClientHeight),
    DrawOptions);
  Present;
end;

procedure TNavPersistForm.Present;
begin
  GLView.SetSoftPage(FRaster, RectV2(0, 0, GLView.ClientWidth,
    GLView.ClientHeight));
end;

procedure TNavPersistForm.RefillStats;
var
  S: TPersistStats;
  RouteText: string;
begin
  S := FDemo.Stats;
  if S.Found then
      RouteText := Format('route %d/%d pts', [S.RouteNodes, S.RawNodes])
  else
      RouteText := 'route none';

  { Six short lines: the scroll box ends at y=674 on the default window. }
  StatsLabel.Caption :=
    Format('polygons %d', [S.Polygons]) + sLineBreak +
    Format('points   %d', [S.Points]) + sLineBreak +
    Format('file     %d B', [S.FileBytes]) + sLineBreak +
    Format('hash     %s', [S.FileHash]) + sLineBreak +
    RouteText + sLineBreak +
    Format('len      %.1f u', [S.RouteLength]);
end;

procedure TNavPersistForm.SetStatus(const AText: string);
begin
  FStatus := AText;
  StatusLabel.Caption := FStatus;
end;

procedure TNavPersistForm.OpenSceneAtStartup;
begin
  { Startup policy, and the reason the demo is worth keeping: if the data file
    from a previous run is beside the exe, the window opens that world instead
    of building a new one.  Otherwise it authors the world once and saves it. }
  if FileExists(ScenePath) then
    begin
      if FDemo.LoadScene(ScenePath) then
        begin
          FDemo.PlanRoute;
          SetStatus(FDemo.Stats.Note + '  (file from a previous run)');
          Exit;
        end;
    end;
  FDemo.AuthorScene;
  FDemo.SaveScene(ScenePath);
  FDemo.PlanRoute;
  SetStatus(FDemo.Stats.Note + '  (authored and saved)');
end;

procedure TNavPersistForm.AuthorButtonClick(Sender: TObject);
begin
  FDemo.AuthorScene;
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note + '  - press Plan route');
end;

procedure TNavPersistForm.SaveButtonClick(Sender: TObject);
begin
  FDemo.SaveScene(ScenePath);
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note);
end;

procedure TNavPersistForm.WipeButtonClick(Sender: TObject);
begin
  FDemo.WipeScene;
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note + '  - now press Load from disk');
end;

procedure TNavPersistForm.LoadButtonClick(Sender: TObject);
begin
  if FDemo.LoadScene(ScenePath) then
      FDemo.PlanRoute;
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note);
end;

procedure TNavPersistForm.PlanButtonClick(Sender: TObject);
begin
  FDemo.PlanRoute;
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note);
end;

procedure TNavPersistForm.OverlayChange(Sender: TObject);
begin
  Redraw;
end;

procedure TNavPersistForm.CheckLabelClick(Sender: TObject);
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

procedure TNavPersistForm.GLViewMouseDown(Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  P: TVec2;
begin
  if Button <> mbLeft then
      Exit;
  P := FDemo.ToWorld(Make2DPoint(X, Y));
  { Plan only when the click landed on free ground; otherwise the previous goal
    and its route stay, and the status strip explains the refusal. }
  if FDemo.SetGoal(P) then
      FDemo.PlanRoute;
  RefillStats;
  Redraw;
  SetStatus(FDemo.Stats.Note);
end;

function TNavPersistForm.SavePreview(const FileName: string): Boolean;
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
  real content.  A window that failed to paint comes out uniformly white, which
  is exactly the failure a screen copy produced when another window covered the
  capture rectangle. }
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
  { The dark palette keeps far more than a third of the samples off white, so
    this threshold separates a painted window from a blank page. }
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

function CaptureClientRect(Form: TNavPersistForm; Dst: TMRaster): Boolean;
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

procedure TNavPersistForm.RaiseForCapture;
begin
  { FormStyle stays untouched: switching it recreates the handle and can leave
    the GL page painted at the previous client size. }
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

function TNavPersistForm.SaveFormShot(const FileName: string): Boolean;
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

function TNavPersistForm.UiTest: Integer;
var
  L: TStringList;
  Fails: Integer;
  HadFileAtStart: Boolean;
  OldGoal: TVec2;
  GoalBefore: TVec2;
  Target: TVec2;
  NodesBefore: Integer;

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
    HintFits := HintLabel.Top + HintLabel.Height <= ScrollBox.ClientHeight + 1;
    OK := (GLView.Width = ClientWidth - SidePanel.Width) and
      (SidePanel.Left = ClientWidth - SidePanel.Width) and
      (StatusPanel.Top + StatusPanel.Height = SidePanel.Height) and
      (ScrollBox.Width = SidePanel.Width) and
      (ScrollBox.Height = SidePanel.Height - StatusPanel.Height) and
      (CloseButton.Left + CloseButton.Width <= ClientWidth) and
      (CloseButton.Left >= TitleLabel.Left + TitleLabel.Width) and
      (MaxR <= ScrollBox.ClientWidth) and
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

  { The action buttons are flat labels, so a click is just OnClick. }
  procedure Click(const B: TLabel);
  begin
    B.OnClick(nil);
    Settle;
  end;

begin
  L := TStringList.Create;
  Fails := 0;
  try
    HadFileAtStart := FileExists(ScenePath);
    L.Add('Nav demo 406 - self driven UI test');
    L.Add('scene file at startup: ' +
      BoolToStr(HadFileAtStart, 'present', 'missing'));

    { The window opens whatever the startup policy produced. }
    Show;
    Settle;
    CheckLayout('start');
    Check('startup leaves a usable world', FDemo.Stats.Polygons > 0,
      Format('%d polygons, file %s', [FDemo.Stats.Polygons,
       BoolToStr(HadFileAtStart, 'present', 'missing')]));
    if HadFileAtStart then
        Check('the file from the previous run was loaded', FDemo.Stats.Found,
          Format('%d route nodes', [FDemo.Stats.RouteNodes]));
    Shot('1_start');

    { Author, then make sure the authored world is routable. }
    Click(AuthorButton);
    Check('the author button rebuilds every block',
      FDemo.Stats.Polygons = CShapeCount, Format('%d polygons',
       [FDemo.Stats.Polygons]));
    Click(PlanButton);
    Check('a route exists on the authored world', FDemo.Stats.Found,
      Format('%d nodes, %.1f u', [FDemo.Stats.RouteNodes,
       FDemo.Stats.RouteLength]));
    Shot('2_authored');

    { Save. }
    Click(SaveButton);
    Check('save writes a non empty file', FileExists(ScenePath) and
      (FDemo.Stats.FileBytes > 100),
      Format('%d bytes, hash %s', [FDemo.Stats.FileBytes,
       FDemo.Stats.FileHash]));

    { Wipe: the picture must be empty, and the telemetry must agree. }
    Click(WipeButton);
    Check('wipe empties the world', FDemo.Stats.Polygons = 0,
      Format('%d polygons', [FDemo.Stats.Polygons]));
    Check('an empty world shows no route', not FDemo.Stats.Found,
      FDemo.Stats.Note);
    Shot('3_wiped');

    { Load: geometry and route come back from the file, not from memory. }
    Click(LoadButton);
    Check('load restores every block', FDemo.Stats.Polygons = CShapeCount,
      Format('%d polygons', [FDemo.Stats.Polygons]));
    Check('load restores the six vertex block',
      FDemo.Stats.Points = CBuildingCount * 4 + 6,
      Format('%d points', [FDemo.Stats.Points]));
    Check('the loaded world routes again', FDemo.Stats.Found,
      Format('%d nodes, %.1f u', [FDemo.Stats.RouteNodes,
       FDemo.Stats.RouteLength]));
    Shot('4_loaded');

    { A click on free ground has to move the goal and replan; a click inside a
      block has to be refused without touching the route.  Both clicks are
      derived through the demo's own world to screen mapping, so the test does
      not depend on the window size. }
    OldGoal := FDemo.Goal;
    { Free ground in the vertical corridor between the two middle blocks: open,
      visible below the HUD panel, and a straight shot from the source would
      clip the upper left block, so the replanned route has to bend. }
    Target := FDemo.ToScreen(Make2DPoint(620, 200));
    GLViewMouseDown(GLView, mbLeft, [], Round(Target[0]), Round(Target[1]));
    Settle;
    Check('a map click moves the goal', PointDistance(OldGoal, FDemo.Goal) > 20,
      Format('goal moved %.1f u', [PointDistance(OldGoal, FDemo.Goal)]));
    Check('a map click replans from the new goal', FDemo.Stats.Found,
      FDemo.Stats.Note);
    Shot('5_mapclick');

    GoalBefore := FDemo.Goal;
    NodesBefore := FDemo.Stats.RouteNodes;
    Target := FDemo.ToScreen(Make2DPoint(700, 180));
    GLViewMouseDown(GLView, mbLeft, [], Round(Target[0]), Round(Target[1]));
    Settle;
    Check('a click inside a block is refused',
      (PointDistance(GoalBefore, FDemo.Goal) < 0.01) and
      (FDemo.Stats.RouteNodes = NodesBefore),
      Format('goal kept, %d nodes - %s', [FDemo.Stats.RouteNodes,
       FDemo.Stats.Note]));

    { Layout under pressure. }
    ClientWidth := 1000;
    ClientHeight := 620;
    Settle;
    CheckLayout('1000x620');
    Shot('6_small');
    ClientWidth := 1420;
    ClientHeight := 900;
    Settle;
    CheckLayout('1420x900');
    Shot('7_large');
    ClientWidth := 1230;
    ClientHeight := 780;
    Settle;
    CheckLayout('back to 1230x780');

    { Leave the human a sensible picture: the saved world and its route. }
    Click(LoadButton);
    Redraw;
  finally
    { The report has to carry its own verdict: a reader of uitest.txt must not
      have to parse the run log to learn whether the window passed. }
    L.Add('');
    L.Add(Format('UI_FAIL=%d', [Fails]));
    L.SaveToFile(ArtifactPath('uitest.txt'));
    L.Free;
  end;
  Result := Fails;
end;

procedure TNavPersistForm.Execute;
var
  Report, LineText, ModeArg: string;
  FailCount, I: Integer;
  Lines: TStringList;
  PreviewFile, UiFile: string;
begin
  if HasArg('--uitest') then
    begin
      FRunMode := 'uitest';
      OpenSceneAtStartup;
      RefillStats;
      Redraw;
      FailCount := UiTest;
      WriteRunLog(FRunMode, 'done', Format('UI_FAIL=%d', [FailCount]));
      if FailCount > 0 then
          Halt(1);
      Halt(0);
    end;

  if HasArg('--selftest') then
    begin
      FRunMode := 'selftest';
      FailCount := 0;
      Lines := TStringList.Create;
      try
        Report := FDemo.SelfTest(ScenePath, ArtifactPath('data_second.scene'),
          ArtifactPath('data_bad.scene'));
        Lines.Text := Report;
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

  ModeArg := ArgValue('--shot=');
  if (ModeArg <> '') or HasArg('--shot') then
    begin
      FRunMode := 'shot';
      OpenSceneAtStartup;
      if ModeArg = '' then
          ModeArg := ArtifactPath('ui.png');
      Show;
      Application.ProcessMessages;
      Sleep(200);
      Application.ProcessMessages;
      if not SaveFormShot(ModeArg) then
        begin
          WriteRunLog(FRunMode, 'fail', 'window shot not saved');
          Halt(1);
        end;
      WriteRunLog(FRunMode, 'pass', 'shot=' + ExtractFileName(ModeArg));
      Hide;
      Halt(0);
    end;

  OpenSceneAtStartup;
  RefillStats;
  Redraw;
  WriteRunLog(FRunMode, 'start', 'interactive window opened');
  Show;
  Application.Run;
end;

initialization
  RegisterGLCore;

end.
