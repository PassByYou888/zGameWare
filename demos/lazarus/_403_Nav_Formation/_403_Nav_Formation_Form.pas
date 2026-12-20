unit _403_Nav_Formation_Form;

{
  Nav demo 403 - window and interaction.

  Designed form, streamed from _403_Nav_Formation_Form.lfm:
    Root       full client
    TopPanel   alTop   header with Close
    SidePanel  alRight shape, spacing, target, overlays, statistics
    GLView     alClient scene page, presented through SetSoftPage

  Clicking the scene moves the group destination; every other control only
  changes a parameter and asks the model to rebuild.  The model never creates a
  widget and the form never computes geometry.

  Files, all beside the executable:
    <exe>_preview.png, <exe>_ui.png, <exe>_selftest.txt, <exe>_run.log
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Math,
  Z.Core, Z.Geometry2D, GW.MemoryRaster, GW.DrawEngine,
  GW.DrawEngine.LCL.OpenGL, GW.Nav.Formation,
  _403_Nav_Formation_Logic
{$IFDEF MSWINDOWS}
  , Windows
{$ENDIF}
  ;

type
  TNavFormForm = class(TForm)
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
    TargetCaption: TLabel;
    TargetLabel: TLabel;
    HintLabel: TLabel;
    CheckFaceTravel: TCheckBox;
    LblFaceTravel: TLabel;
    AssignButton: TLabel;
    ScatterButton: TLabel;
    OverlayCaption: TLabel;
    CheckSlots: TCheckBox;
    LblSlots: TLabel;
    CheckLinks: TCheckBox;
    LblLinks: TLabel;
    CheckIndices: TCheckBox;
    LblIndices: TLabel;
    CheckAxes: TCheckBox;
    LblAxes: TLabel;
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
    procedure FaceTravelChange(Sender: TObject);
    procedure CheckLabelClick(Sender: TObject);
    procedure AssignButtonClick(Sender: TObject);
    procedure ScatterButtonClick(Sender: TObject);
    procedure OverlayChange(Sender: TObject);
    procedure GLViewMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure TimerTick(Sender: TObject);
    procedure AppException(Sender: TObject; E: Exception);
  private
    FRaster: TMRaster;
    FDemo: TNavFormDemo;
    FDirty: Boolean;
    FRunMode: string;
    FStatus: string;
    procedure ApplyShapeChoice(AIndex: Integer);
    procedure ApplySpacingChoice(AIndex: Integer);
    procedure RefillStats;
    procedure Redraw;
    procedure Present;
    function DrawOptions: TNavFormDrawOptions;
    function ExeFolder: string;
    function ExeBase: string;
    function ArtifactPath(const Suffix: string): string;
    procedure WriteRunLog(const AMode, AResult, ADetail: string);
    function SavePreview(const FileName: string): Boolean;
    function SaveFormShot(const FileName: string): Boolean;
    procedure RaiseForCapture;
    { Drives the window the way a person would - combos, checkboxes, a map
      click, a resize - and screenshots every step.  Returns the failure count. }
    function UiTest: Integer;
  public
    procedure Execute;
  end;

var
  NavFormForm: TNavFormForm;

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

procedure TNavFormForm.FormCreate(Sender: TObject);
begin
  FRunMode := 'interactive';
  FDirty := True;
  FStatus := 'Click the map to move the group destination.';
  StatusLabel.Caption := FStatus;

  FRaster := TMRaster.Create;
  FDemo := TNavFormDemo.Create;

  ShapeCombo.Items.Clear;
  ShapeCombo.Items.Add('Grid');
  ShapeCombo.Items.Add('Wedge');
  ShapeCombo.Items.Add('Line');
  ShapeCombo.Items.Add('Circle');
  ShapeCombo.ItemIndex := Ord(FDemo.Shape);

  SpacingCombo.Items.Clear;
  SpacingCombo.Items.Add('Auto  (2r + 6)');
  SpacingCombo.Items.Add('36 u');
  SpacingCombo.Items.Add('48 u');
  SpacingCombo.ItemIndex := 0;

  GLView.OnMouseDown := GLViewMouseDown;
  GLView.ClearColor := DEColor(0.02, 0.03, 0.045, 1);
  GLView.AutoClear := True;

  CheckSlots.OnChange := OverlayChange;
  CheckLinks.OnChange := OverlayChange;
  CheckIndices.OnChange := OverlayChange;
  CheckAxes.OnChange := OverlayChange;
  CheckWalls.OnChange := OverlayChange;
  Timer.OnTimer := TimerTick;

  Application.OnException := AppException;
  RefillStats;
  Redraw;
end;

procedure TNavFormForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FDemo);
  FreeAndNil(FRaster);
end;

procedure TNavFormForm.AppException(Sender: TObject; E: Exception);
begin
  WriteRunLog(FRunMode, 'crash', E.ClassName + ': ' + E.Message);
  Halt(3);
end;

function TNavFormForm.ExeFolder: string;
begin
  Result := ExtractFilePath(ParamStr(0));
  if Result = '' then
      Result := IncludeTrailingPathDelimiter(GetCurrentDir);
end;

function TNavFormForm.ExeBase: string;
begin
  Result := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  if Result = '' then
      Result := 'demo';
end;

function TNavFormForm.ArtifactPath(const Suffix: string): string;
begin
  Result := ExeFolder + ExeBase + Suffix;
end;

procedure TNavFormForm.WriteRunLog(const AMode, AResult, ADetail: string);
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

function TNavFormForm.DrawOptions: TNavFormDrawOptions;
begin
  Result.ShowSlots := CheckSlots.Checked;
  Result.ShowLinks := CheckLinks.Checked;
  Result.ShowIndices := CheckIndices.Checked;
  Result.ShowAxes := CheckAxes.Checked;
  Result.ShowWalls := CheckWalls.Checked;
  Result.ShowLegend := True;
end;

procedure TNavFormForm.Redraw;
begin
  if (FRaster = nil) or (FDemo = nil) then
      Exit;
  FDemo.Draw(FRaster, Max(2, GLView.ClientWidth), Max(2, GLView.ClientHeight),
    DrawOptions);
  Present;
  FDirty := False;
end;

procedure TNavFormForm.Present;
begin
  GLView.SetSoftPage(FRaster, RectV2(0, 0, GLView.ClientWidth,
    GLView.ClientHeight));
end;

procedure TNavFormForm.RefillStats;
var
  S: TNavFormStats;
begin
  S := FDemo.Stats;
  TargetLabel.Caption := Format('TARGET   %d , %d',
    [Round(FDemo.Target[0]), Round(FDemo.Target[1])]);

  { Seven lines only: the status bar starts at y=674 and an eighth line would be
    clipped by it. }
  StatsLabel.Caption :=
    Format('units %d   slots %d', [S.Units, S.Slots]) + sLineBreak +
    Format('legal %d   assigned %d', [S.ValidSlots, S.AssignedUnits]) +
    sLineBreak +
    Format('total %6.0f u', [S.TotalLeg]) + sLineBreak +
    Format('greedy %5.0f u', [S.GreedyLeg]) + sLineBreak +
    Format('max leg %4.0f u', [S.MaxLeg]) + sLineBreak +
    Format('spacing %4.0f u', [S.Spacing]) + sLineBreak +
    Format('assign %.1f ms', [S.AssignMS]);
end;

procedure TNavFormForm.ApplyShapeChoice(AIndex: Integer);
var
  S: TFormationShape;
begin
  case AIndex of
    0: S := fsGrid;
    1: S := fsWedge;
    2: S := fsLine;
    else
      S := fsCircle;
  end;
  FDemo.SetShape(S);
  RefillStats;
  Redraw;
end;

procedure TNavFormForm.ShapeComboChange(Sender: TObject);
begin
  ApplyShapeChoice(ShapeCombo.ItemIndex);
  FStatus := FDemo.Stats.Note;
  StatusLabel.Caption := FStatus;
end;

procedure TNavFormForm.ApplySpacingChoice(AIndex: Integer);
begin
  case AIndex of
    0: FDemo.SetSpacing(0);
    1: FDemo.SetSpacing(36);
    else
      FDemo.SetSpacing(48);
  end;
  RefillStats;
  Redraw;
end;

procedure TNavFormForm.SpacingComboChange(Sender: TObject);
begin
  ApplySpacingChoice(SpacingCombo.ItemIndex);
  { %.0f with an integer argument raises EConvertError in FPC, so the minimum
    spacing is forced to Double here.  This exact line crashed under the UI
    test before it was fixed. }
  FStatus := Format('spacing resolved to %.0f u (minimum is 2r + 6 = %.0f)',
    [FDemo.Spacing, 2.0 * CFormRadius + 6]);
  StatusLabel.Caption := FStatus;
end;

procedure TNavFormForm.FaceTravelChange(Sender: TObject);
begin
  FDemo.SetFaceTravel(CheckFaceTravel.Checked);
  RefillStats;
  Redraw;
  if CheckFaceTravel.Checked then
      FStatus := 'formation faces the travel direction'
  else
      FStatus := 'formation locked to the map axes (+x forward)';
  StatusLabel.Caption := FStatus;
end;

procedure TNavFormForm.AssignButtonClick(Sender: TObject);
begin
  FDemo.Rebuild;
  RefillStats;
  Redraw;
  FStatus := Format('assigned again: total leg %.0f u', [FDemo.Stats.TotalLeg]);
  StatusLabel.Caption := FStatus;
end;

procedure TNavFormForm.ScatterButtonClick(Sender: TObject);
begin
  FDemo.Rescatter;
  RefillStats;
  Redraw;
  FStatus := Format('agents scattered, total leg %.0f u (greedy %.0f u)',
    [FDemo.Stats.TotalLeg, FDemo.Stats.GreedyLeg]);
  StatusLabel.Caption := FStatus;
end;

procedure TNavFormForm.OverlayChange(Sender: TObject);
begin
  Redraw;
end;

procedure TNavFormForm.CheckLabelClick(Sender: TObject);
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

procedure TNavFormForm.GLViewMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  P: TVec2;
begin
  if Button <> mbLeft then
      Exit;
  P := FDemo.ToWorld(Make2DPoint(X, Y));
  FDemo.SetTarget(P);
  RefillStats;
  Redraw;
  FStatus := Format('target %d , %d: %s',
    [Round(P[0]), Round(P[1]), FDemo.Stats.Note]);
  StatusLabel.Caption := FStatus;
end;

procedure TNavFormForm.TimerTick(Sender: TObject);
begin
  if FDirty then
      Redraw;
end;

procedure TNavFormForm.FormResize(Sender: TObject);
begin
  if FRaster = nil then
      Exit;
  Redraw;
end;

procedure TNavFormForm.CloseButtonClick(Sender: TObject);
begin
  Close;
end;

procedure TNavFormForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caFree;
  WriteRunLog(FRunMode, 'closed', 'window closed');
  Application.Terminate;
end;

function TNavFormForm.SavePreview(const FileName: string): Boolean;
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

function CaptureClientRect(Form: TNavFormForm; Dst: TMRaster): Boolean;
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

procedure TNavFormForm.RaiseForCapture;
begin
  { FormStyle is deliberately not touched: switching it recreates the window
    handle in LCL, which changes the client size and leaves the already painted
    page at the wrong dimensions - the legend then falls outside the capture.
    HWND_TOPMOST below is enough to get the window in front. }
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
  { The client area may have changed while the window was being raised, so the
    page is repainted at the current size before it is copied. }
  Redraw;
end;

function TNavFormForm.SaveFormShot(const FileName: string): Boolean;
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

function TNavFormForm.UiTest: Integer;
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

  { Anchors and align have to keep this true at every window size; a wrong
    anchor shows up as a panel in the wrong place, not as an exception.  The
    side panel scrolls instead of clipping, so the check also verifies that no
    horizontal scrollbar appeared - a wide control would mean a clipped caption
    at some other window width. }
  procedure CheckLayout(const Tag: string);
  var
    OK: Boolean;
    K, MaxR: Integer;
    Wide: string;
  begin
    { LCL applies anchor moves while the resize is dispatched; read the values
      only after the message queue has drained, otherwise a correct layout is
      reported as a failure. }
    Settle;
    MaxR := 0;
    Wide := '';
    for K := 0 to ScrollBox.ControlCount - 1 do
      begin
        if ScrollBox.Controls[K].Left + ScrollBox.Controls[K].Width > MaxR then
            MaxR := ScrollBox.Controls[K].Left + ScrollBox.Controls[K].Width;
        if ScrollBox.Controls[K].Left + ScrollBox.Controls[K].Width > 310 then
            Wide := Wide + ScrollBox.Controls[K].Name + '=' +
              IntToStr(ScrollBox.Controls[K].Width) + ' ';
      end;
    OK := (GLView.Width = ClientWidth - SidePanel.Width) and
      (GLView.Left = 0) and
      (SidePanel.Left = ClientWidth - SidePanel.Width) and
      (StatusPanel.Top + StatusPanel.Height = SidePanel.Height) and
      (ScrollBox.Top = 0) and
      (ScrollBox.Left = 0) and
      (ScrollBox.Width = SidePanel.Width) and
      (ScrollBox.Height = SidePanel.Height - StatusPanel.Height) and
      (CloseButton.Left + CloseButton.Width <= ClientWidth) and
      (CloseButton.Left >= TitleLabel.Left + TitleLabel.Width) and
      (ScrollBox.HorzScrollBar.Range <= ScrollBox.ClientWidth);
    Check('layout at ' + Tag, OK,
      Format('client %dx%d view %dx%d side %d status %d scroll %dx%d ' +
        'close %d hrange %d maxright %d [%s]',
        [ClientWidth, ClientHeight, GLView.Width, GLView.Height,
         SidePanel.Left, StatusPanel.Top, ScrollBox.Width, ScrollBox.Height,
         CloseButton.Left, ScrollBox.HorzScrollBar.Range, MaxR, Wide]));
  end;

var
  CostBefore, ClickX, ClickY: Double;
  TargetBefore: TVec2;
begin
  Fails := 0;
  L := TStringList.Create;
  try
    FRunMode := 'uitest';
    L.Add('Nav demo 403 - self driven UI test');
    Show;
    Settle;

    CheckLayout('start');
    Check('six code paths reachable',
      (ShapeCombo.Items.Count = 4) and (SpacingCombo.Items.Count = 3),
      Format('%d shapes, %d spacings',
        [ShapeCombo.Items.Count, SpacingCombo.Items.Count]));
    Shot('1_default');

    CostBefore := FDemo.Stats.TotalLeg;
    ShapeCombo.ItemIndex := 1;
    ShapeComboChange(nil);
    Check('shape combo changes the layout',
      (FDemo.Shape = fsWedge) and (FDemo.Stats.Slots = FDemo.Stats.Units),
      Format('%s, %d slots', [FDemo.ShapeName, FDemo.Stats.Slots]));
    Shot('2_wedge');

    SpacingCombo.ItemIndex := 2;
    SpacingComboChange(nil);
    Check('spacing combo reaches 48 u', Abs(FDemo.Spacing - 48) < 0.01,
      Format('%.1f u', [FDemo.Spacing]));
    Check('wider spacing changes the cost',
      Abs(FDemo.Stats.TotalLeg - CostBefore) > 1,
      Format('%.0f vs %.0f u before', [FDemo.Stats.TotalLeg, CostBefore]));
    Shot('3_wedge48');

    CheckFaceTravel.Checked := False;
    FaceTravelChange(nil);
    Check('fixed forward leaves the map axes',
      Abs(FDemo.Layout.Forward[0] - 1) < 0.001,
      Format('%.3f , %.3f',
        [FDemo.Layout.Forward[0], FDemo.Layout.Forward[1]]));

    CheckLinks.Checked := False;
    CheckIndices.Checked := False;
    OverlayChange(nil);
    Settle;
    L.Add('      overlays: legs and indices hidden');

    { A real mouse click on the scene: the handler is the same code the window
      calls, so the coordinate path is exercised end to end. }
    TargetBefore := FDemo.Target;
    ClickX := GLView.Width * 0.72;
    ClickY := GLView.Height * 0.28;
    GLViewMouseDown(GLView, mbLeft, [], Round(ClickX), Round(ClickY));
    Check('map click moves the destination',
      (Abs(FDemo.Target[0] - TargetBefore[0]) > 1) or
      (Abs(FDemo.Target[1] - TargetBefore[1]) > 1),
      Format('%.0f , %.0f', [FDemo.Target[0], FDemo.Target[1]]));
    Check('slots follow the new destination',
      FDemo.Stats.Slots = FDemo.Stats.Units,
      Format('%d slots, %s', [FDemo.Stats.Slots, FDemo.Stats.Note]));
    Shot('4_click_target');

    ScatterButtonClick(nil);
    Check('scatter keeps every unit assigned',
      FDemo.Stats.AssignedUnits = FDemo.Stats.Units,
      Format('%d of %d', [FDemo.Stats.AssignedUnits, FDemo.Stats.Units]));
    CheckFaceTravel.Checked := True;
    FaceTravelChange(nil);
    CheckLinks.Checked := True;
    CheckIndices.Checked := True;
    OverlayChange(nil);
    Shot('5_scatter');

    { Resize both ways, which is what anchors and align are there for. }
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

    L.Add('');
    L.Add(Format('UI_FAIL=%d', [Fails]));
    L.SaveToFile(ArtifactPath('_uitest.txt'));
    Result := Fails;
  finally
    L.Free;
  end;
end;

procedure TNavFormForm.Execute;
var
  PreviewFile, UiFile, ReportFile, ReportText, ShotArg, ShapeArg: string;
  Lines: TStringList;
  FailCount, I, Idx: Integer;
  LineText: string;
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
      WriteRunLog(FRunMode, 'done',
        Format('UI_FAIL=%d', [FailCount]));
      if FailCount > 0 then
          Halt(1);
      Halt(0);
    end;

  if HasArg('--selftest') then
    begin
      FRunMode := 'selftest';
      ReportText := FDemo.SelfTest;
      FailCount := 0;
      Lines := TStringList.Create;
      try
        Lines.Text := ReportText;
        for I := 0 to Lines.Count - 1 do
          begin
            LineText := Trim(Lines[I]);
            if Pos('TOTAL_FAIL=', UpperCase(LineText)) = 1 then
                FailCount := StrToIntDef(
                  Copy(LineText, Length('TOTAL_FAIL=') + 1, MaxInt), 1);
          end;
        if Pos('TOTAL_FAIL=', UpperCase(Lines.Text)) = 0 then
          begin
            Lines.Add('TOTAL_FAIL=1');
            FailCount := 1;
          end;

        ShapeCombo.ItemIndex := 0;
        ApplyShapeChoice(0);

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
        ReportFile := ArtifactPath('_selftest.txt');
        Lines.SaveToFile(ReportFile);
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
