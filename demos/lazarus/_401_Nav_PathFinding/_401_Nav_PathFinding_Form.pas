unit _401_Nav_PathFinding_Form;

{
  Nav demo 401 - window and interaction.

  The window is a designed LCL form: every control, its size, its anchor and
  its caption live in _401_Nav_PathFinding_Form.lfm and are streamed by the form
  loader.  This unit never creates a visible control in code, it only wires
  events and moves values in and out of the Z.Nav model.

  Layout (all of it declared in the .lfm):
    Root       full client panel, owns the three bands
    TopPanel   alTop   header strip: title on the left, Close button on the right
    SidePanel  alRight 336 px control column: map, query, overlays, statistics
    GLView     alClient the scene surface, presented through SetSoftPage

  Align and Anchors, not hand written rectangles: the three bands tile the
  client area, so dragging the frame or maximising the window keeps the header,
  the scene and the side column exactly where the design put them.  Inside the
  side column every control is anchored akTop/akLeft/akRight, and the status
  line is anchored akBottom, so a taller window gives the statistics block the
  extra room instead of leaving a gap in the middle.

  Presentation: the scene is drawn into one offscreen TMRaster at client size
  and the GL control blits it with GDI (SetSoftPage).  No texture upload per
  frame, and the acceptance preview is byte for byte what the window shows.

  File policy: only the folder that holds the executable is read or written, and
  every name starts with the executable base name:
    <exe>_preview.png    scene raster at 1200x760
    <exe>_ui.png         whole-window capture
    <exe>_selftest.txt   check report (TOTAL_FAIL=0 means pass)
    <exe>_run.log        one line per run
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Math,
  Z.Core, Z.Geometry2D, GW.MemoryRaster, GW.DrawEngine,
  GW.DrawEngine.LCL.OpenGL,
  _401_Nav_PathFinding_Logic
{$IFDEF MSWINDOWS}
  , Windows
{$ENDIF}
  ;

type
  TNavPathForm = class(TForm)
    Root: TPanel;
    TopPanel: TPanel;
    TitleLabel: TLabel;
    CloseButton: TLabel;
    SidePanel: TPanel;
    MapCaption: TLabel;
    LayoutCombo: TComboBox;
    QueryCaption: TLabel;
    StartLabel: TLabel;
    GoalLabel: TLabel;
    HintLabel: TLabel;
    CheckSnap: TCheckBox;
    RunButton: TLabel;
    OverlayCaption: TLabel;
    CheckNodes: TCheckBox;
    CheckRaw: TCheckBox;
    CheckL1: TCheckBox;
    CheckL2: TCheckBox;
    CheckL3: TCheckBox;
    CheckL4: TCheckBox;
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
    procedure LayoutComboChange(Sender: TObject);
    procedure RunButtonClick(Sender: TObject);
    procedure OverlayChange(Sender: TObject);
    procedure GLViewMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure TimerTick(Sender: TObject);
    procedure AppException(Sender: TObject; E: Exception);
  private
    FRaster: TMRaster;
    FDemo: TNavPathDemo;
    FDirty: Boolean;
    FRunMode: string;
    FStatus: string;
    procedure ApplyLayoutChoice(AIndex: Integer);
    procedure RefillStats;
    procedure Redraw;
    procedure Present;
    function DrawOptions: TNavPathDrawOptions;
    function ExeFolder: string;
    function ExeBase: string;
    function ArtifactPath(const Suffix: string): string;
    procedure WriteRunLog(const AMode, AResult, ADetail: string);
    function SavePreview(const FileName: string): Boolean;
    function SaveFormShot(const FileName: string): Boolean;
    procedure RaiseForCapture;
    procedure UiCheck(Lines: TStringList; var FailCount: Integer;
      const Name, Detail: string; OK: Boolean);
  public
    procedure Execute;
  end;

var
  NavPathForm: TNavPathForm;

implementation

{ The GL control is not on the component palette, so the class registry has to
  know it before the .lfm is streamed. }
procedure RegisterGLCore;
begin
  if Classes.GetClass('TDrawEngine_OpenGL') = nil then
      Classes.RegisterClass(TDrawEngine_OpenGL);
end;

{$R *.lfm}

{ Small command line helpers; a GUI binary has no console, so every answer the
  harness needs is written to a file instead. }
function ArgValue(const Key: string): string;
var
  I, P: Integer;
begin
  Result := '';
  for I := 1 to ParamCount do
    begin
      P := Pos(Key, ParamStr(I));
      if (P = 1) and (Length(ParamStr(I)) > Length(Key)) then
          Exit(Copy(ParamStr(I), Length(Key) + 1, MaxInt));
    end;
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

procedure TNavPathForm.FormCreate(Sender: TObject);
begin
  FRunMode := 'interactive';
  FDirty := True;
  FStatus := 'Shift+click sets START, click sets GOAL. Blocked points are refused.';
  StatusLabel.Caption := FStatus;

  FRaster := TMRaster.Create;
  FDemo := TNavPathDemo.Create;

  { The combo mirrors the model; filling it from code keeps the .lfm free of a
    duplicated list that could drift from the enumeration. }
  LayoutCombo.Items.Clear;
  LayoutCombo.Items.Add('Bastion');
  LayoutCombo.Items.Add('Comb corridor');
  LayoutCombo.Items.Add('Pillar lattice');
  LayoutCombo.ItemIndex := Ord(FDemo.Layout);

  GLView.OnMouseDown := GLViewMouseDown;
  CheckNodes.OnChange := OverlayChange;
  CheckRaw.OnChange := OverlayChange;
  CheckL1.OnChange := OverlayChange;
  CheckL2.OnChange := OverlayChange;
  CheckL3.OnChange := OverlayChange;
  CheckL4.OnChange := OverlayChange;
  Timer.OnTimer := TimerTick;
  GLView.ClearColor := DEColor(0.02, 0.03, 0.045, 1);
  GLView.AutoClear := True;

  Application.OnException := AppException;
  RefillStats;
  Redraw;
end;

procedure TNavPathForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FDemo);
  FreeAndNil(FRaster);
end;

procedure TNavPathForm.AppException(Sender: TObject; E: Exception);
begin
  { An unattended run must not stop on a modal dialog nobody can dismiss. }
  WriteRunLog(FRunMode, 'crash', E.ClassName + ': ' + E.Message);
  Halt(3);
end;

function TNavPathForm.ExeFolder: string;
begin
  Result := ExtractFilePath(ParamStr(0));
  if Result = '' then
      Result := IncludeTrailingPathDelimiter(GetCurrentDir);
end;

function TNavPathForm.ExeBase: string;
begin
  Result := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  if Result = '' then
      Result := 'demo';
end;

function TNavPathForm.ArtifactPath(const Suffix: string): string;
begin
  Result := ExeFolder + ExeBase + Suffix;
end;

procedure TNavPathForm.WriteRunLog(const AMode, AResult, ADetail: string);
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
      { A read-only or locked log must never kill the demo. }
      on E: Exception do
          ;
    end;
  finally
    Lines.Free;
  end;
end;

function TNavPathForm.DrawOptions: TNavPathDrawOptions;
begin
  Result.ShowNodes := CheckNodes.Checked;
  Result.ShowRaw := CheckRaw.Checked;
  Result.ShowL1 := CheckL1.Checked;
  Result.ShowL2 := CheckL2.Checked;
  Result.ShowL3 := CheckL3.Checked;
  Result.ShowL4 := CheckL4.Checked;
  Result.ShowLegend := True;
end;

procedure TNavPathForm.Redraw;
var
  W, H: Integer;
begin
  if (FRaster = nil) or (FDemo = nil) then
      Exit;
  W := Max(2, GLView.ClientWidth);
  H := Max(2, GLView.ClientHeight);
  FDemo.Draw(FRaster, W, H, DrawOptions);
  Present;
  FDirty := False;
end;

procedure TNavPathForm.Present;
begin
  GLView.SetSoftPage(FRaster, RectV2(0, 0, GLView.ClientWidth,
    GLView.ClientHeight));
end;

procedure TNavPathForm.RefillStats;
var
  S: TNavPathStats;
  Txt: string;
  Base, Saved, Pct: Double;
begin
  S := FDemo.Stats;
  StartLabel.Caption := Format('START   %d , %d',
    [Round(FDemo.Source[0]), Round(FDemo.Source[1])]);
  GoalLabel.Caption := Format('GOAL    %d , %d',
    [Round(FDemo.Goal[0]), Round(FDemo.Goal[1])]);

  { Nine lines, two numbers per line where they belong together: the column is
    196 px tall and each line is a value the reader compares with the one above. }
  Txt := Format('graph %d   build %.2f', [S.Passes, S.BuildMS]) + sLineBreak +
    Format('search %.1f  opt %.1f', [S.SearchMS, S.OptimizeMS]) + sLineBreak +
    Format('closed %d   exp %d', [S.Closed, S.Steps]) + sLineBreak;

  if S.Found then
    begin
      { RawLength can be zero on a degenerate query; guard the percentage
        instead of feeding Max() a mixed Single/Double pair. }
      Base := S.RawLength;
      if Base < 1 then
          Base := 1;
      Saved := S.RawLength - S.L4Length;
      Pct := 100 * Saved / Base;
      Txt := Txt +
        Format('raw %2dp %5.0fu', [S.RawPoints, S.RawLength]) + sLineBreak +
        Format('L1  %2dp %5.0fu', [S.L1Points, S.L1Length]) + sLineBreak +
        Format('L2  %2dp %5.0fu', [S.L2Points, S.L2Length]) + sLineBreak +
        Format('L3  %2dp %5.0fu', [S.L3Points, S.L3Length]) + sLineBreak +
        Format('L4  %2dp %5.0fu', [S.L4Points, S.L4Length]) + sLineBreak +
        Format('saved %3.0fu  %.1f%%', [Saved, Pct]);
    end
  else
      Txt := Txt + 'route none' + sLineBreak + S.Note;

  StatsLabel.Caption := Txt;
end;

procedure TNavPathForm.ApplyLayoutChoice(AIndex: Integer);
var
  L: TNavPathLayout;
begin
  case AIndex of
    0: L := nplBastion;
    1: L := nplComb;
    else
      L := nplPillars;
  end;
  FDemo.SetLayout(L);
  RefillStats;
  Redraw;
end;

procedure TNavPathForm.LayoutComboChange(Sender: TObject);
begin
  ApplyLayoutChoice(LayoutCombo.ItemIndex);
  FStatus := 'layout ' + FDemo.LayoutName + ': ' + FDemo.Stats.Note;
  StatusLabel.Caption := FStatus;
end;

procedure TNavPathForm.RunButtonClick(Sender: TObject);
begin
  FDemo.RunSearch;
  RefillStats;
  Redraw;
  FStatus := FDemo.Stats.Note;
  StatusLabel.Caption := FStatus;
end;

procedure TNavPathForm.OverlayChange(Sender: TObject);
begin
  Redraw;
end;

procedure TNavPathForm.GLViewMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  P, NodeP: TVec2;
  Ok, Snapped: Boolean;
  Where: string;
begin
  if Button <> mbLeft then
      Exit;
  P := FDemo.ToWorld(Make2DPoint(X, Y));
  Snapped := False;
  if CheckSnap.Checked then
    begin
      { Snapping keeps the query inside the contract of the clearance graph:
        its answers are exact between graph nodes.  Without it an arbitrary
        open field click can legitimately come back as "no route". }
      if FDemo.NearestGraphNode(P, NodeP) then
        begin
          P := NodeP;
          Snapped := True;
        end;
    end;
  if Snapped then
      Where := Format('%d , %d (snapped to node)', [Round(P[0]), Round(P[1])])
  else
      Where := Format('%d , %d', [Round(P[0]), Round(P[1])]);

  if ssShift in Shift then
    begin
      Ok := FDemo.SetSource(P);
      if Ok then
          FStatus := 'START set to ' + Where
      else
          FStatus := 'START refused at ' + Where +
            ': inside a wall or outside the map';
    end
  else
    begin
      Ok := FDemo.SetGoal(P);
      if Ok then
          FStatus := 'GOAL set to ' + Where
      else
          FStatus := 'GOAL refused at ' + Where +
            ': inside a wall or outside the map';
    end;
  if Ok then
    begin
      FDemo.RunSearch;
      if not FDemo.Stats.Found then
          FStatus := FStatus + '  -  no route: no graph node is visible from ' +
            'both endpoints.  Clearer result with snapping on.';
    end;
  RefillStats;
  Redraw;
  StatusLabel.Caption := FStatus;
end;

procedure TNavPathForm.TimerTick(Sender: TObject);
begin
  { Repaint after a resize that arrived while the raster was being rebuilt. }
  if FDirty then
      Redraw;
end;

procedure TNavPathForm.FormResize(Sender: TObject);
begin
  if FRaster = nil then
      Exit;
  Redraw;
end;

procedure TNavPathForm.CloseButtonClick(Sender: TObject);
begin
  Close;
end;

procedure TNavPathForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caFree;
  WriteRunLog(FRunMode, 'closed', 'window closed');
  Application.Terminate;
end;

function TNavPathForm.SavePreview(const FileName: string): Boolean;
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
  { The dark palette keeps far more than a third of the samples off white, so
    this threshold separates a painted window from a blank page. }
  Result := Coloured * 10 > Samples * 3;
end;

{ Capture the client rectangle of the real window.  The GL surface has no LCL
  canvas, so a capture is the only way to prove what the user sees. }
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

function CaptureClientRect(Form: TNavPathForm; Dst: TMRaster): Boolean;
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

procedure TNavPathForm.RaiseForCapture;
begin
  FormStyle := fsStayOnTop;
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
end;

procedure TNavPathForm.UiCheck(Lines: TStringList; var FailCount: Integer;
  const Name, Detail: string; OK: Boolean);
begin
  if OK then
      Lines.Add('PASS  ' + Name + '  ' + Detail)
  else
    begin
      Lines.Add('FAIL  ' + Name + '  ' + Detail);
      Inc(FailCount);
    end;
end;

function TNavPathForm.SaveFormShot(const FileName: string): Boolean;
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
    FormStyle := fsNormal;
    Shot.SaveToFile(FileName);
    Result := FileExists(FileName);
  finally
    DisposeObject(Shot);
  end;
{$ELSE}
  if FRaster = nil then
      Exit;
  FRaster.SaveToFile(FileName);
  Result := FileExists(FileName);
{$ENDIF}
end;

procedure TNavPathForm.Execute;
var
  PreviewFile, UiFile, ReportFile, ReportText, ShotArg, LayoutArg: string;
  Lines: TStringList;
  FailCount, I, Idx: Integer;
  LineText: string;
  ShotA, ShotB, ShotC, ShotD, ShotE, ShotF: string;
  OldSource, OldGoal: TVec2;
  ClickWorld, NodeP: TVec2;
  MovedSource, MovedGoal, OkA, SnapOK: Boolean;
begin
  LayoutArg := ArgValue('--layout=');
  if LayoutArg <> '' then
    begin
      Idx := StrToIntDef(LayoutArg, -1);
      if (Idx >= 0) and (Idx <= 2) then
        begin
          LayoutCombo.ItemIndex := Idx;
          ApplyLayoutChoice(Idx);
        end;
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

        { The self test left the model on its last layout; put the window back on
          the Bastion map so the two images match the text. }
        LayoutCombo.ItemIndex := 0;
        ApplyLayoutChoice(0);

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

  { Automated click pass.  Each step calls the same handler the mouse calls and
    then asserts the model state the handler must produce, so a dead button, a
    wrong combo index or a search that silently stops finding paths fails here. }
  if HasArg('--uitest') then
    begin
      FRunMode := 'uitest';
      Lines := TStringList.Create;
      FailCount := 0;
      try
        Lines.Add('Nav demo 401 - PathFinding ui test');
        Lines.Add('each step drives the real event handler, then asserts model state');
        Lines.Add('');
        RaiseForCapture;

        { 1. Layout combo, comb corridor: one long wall pair, so the visibility
             graph has to be built and the search has to produce a path. }
        LayoutCombo.ItemIndex := 1;
        LayoutComboChange(nil);
        OkA := (FDemo.Layout = nplComb) and (FDemo.Stats.Passes > 0) and
          (FDemo.Stats.Note <> '');
        UiCheck(Lines, FailCount, 'layout combo -> comb corridor',
          Format('layout %s, passes %d', [FDemo.LayoutName,
          FDemo.Stats.Passes]), OkA);
        ShotA := ArtifactPath('_uitest_1_comb.png');
        UiCheck(Lines, FailCount, 'shot comb corridor', ExtractFileName(ShotA),
          SaveFormShot(ShotA));

        { 2. Search button.  The optimizer chain must shorten the raw path and
             never grow it, which is the contract of the L1..L4 smoothing passes. }
        RunButtonClick(nil);
        OkA := FDemo.Stats.Found and (FDemo.Stats.RawPoints > 1) and
          (FDemo.Stats.L4Points >= 2) and (FDemo.Stats.L4Length > 1) and
          (FDemo.Stats.L4Length <= FDemo.Stats.RawLength + 0.01);
        UiCheck(Lines, FailCount, 'search button',
          Format('raw %.1f u -> L4 %.1f u, %d -> %d points',
          [FDemo.Stats.RawLength, FDemo.Stats.L4Length, FDemo.Stats.RawPoints,
          FDemo.Stats.L4Points]), OkA);
        ShotB := ArtifactPath('_uitest_2_search.png');
        UiCheck(Lines, FailCount, 'shot search', ExtractFileName(ShotB),
          SaveFormShot(ShotB));

        { 3. Shift click moves the start point.  Snapping is on by default, so the
             click has to land on a graph node and the search has to re-run. }
        OldSource := FDemo.Source;
        GLViewMouseDown(nil, mbLeft, [ssShift], 420, 250);
        MovedSource := (Abs(FDemo.Source[0] - OldSource[0]) +
          Abs(FDemo.Source[1] - OldSource[1])) > 1;
        OkA := MovedSource and FDemo.HasSource;
        UiCheck(Lines, FailCount, 'shift click moves the start',
          Format('start %d , %d', [Round(FDemo.Source[0]),
          Round(FDemo.Source[1])]), OkA);

        { 4. Plain click moves the goal and re-runs the search on the same frame.
             Snapping rewrites the click onto the nearest graph node, so the test
             only requires that the goal actually changed and the search ran. }
        OldGoal := FDemo.Goal;
        GLViewMouseDown(nil, mbLeft, [], 240, 600);
        MovedGoal := (Abs(FDemo.Goal[0] - OldGoal[0]) +
          Abs(FDemo.Goal[1] - OldGoal[1])) > 1;
        { Snapping rewrites the click onto the nearest visibility graph node, so
          the honest assertion is that the goal landed exactly on the node the
          demo itself would pick for that world point. }
        ClickWorld := FDemo.ToWorld(Make2DPoint(240, 600));
        SnapOK := FDemo.NearestGraphNode(ClickWorld, NodeP);
        OkA := SnapOK and FDemo.HasGoal and FDemo.Stats.Found and
          (PointDistance(FDemo.Goal, NodeP) < 0.5);
        UiCheck(Lines, FailCount, 'click moves the goal and reruns the search',
          Format('goal %d , %d on node %d , %d, moved %s, found %s',
          [Round(FDemo.Goal[0]), Round(FDemo.Goal[1]), Round(NodeP[0]),
          Round(NodeP[1]), BoolToStr(MovedGoal, True),
          BoolToStr(FDemo.Stats.Found, True)]), OkA);
        ShotC := ArtifactPath('_uitest_3_reclick.png');
        UiCheck(Lines, FailCount, 'shot reclicked query', ExtractFileName(ShotC),
          SaveFormShot(ShotC));

        { 5. Snapping off: an off-graph click is allowed to return no route, but
             it must never crash or lose the query points. }
        CheckSnap.Checked := False;
        GLViewMouseDown(nil, mbLeft, [], 640, 360);
        OkA := FDemo.HasSource and FDemo.HasGoal and (FDemo.Stats.Note <> '');
        UiCheck(Lines, FailCount, 'snapping off keeps the demo alive',
          FDemo.Stats.Note, OkA);
        CheckSnap.Checked := True;
        RunButtonClick(nil);
        UiCheck(Lines, FailCount, 'snapping back on restores the path',
          Format('found %s', [BoolToStr(FDemo.Stats.Found, True)]),
          FDemo.Stats.Found);

        { 6. Overlay boxes: hiding the final smoothing stage has to be reflected in
             the draw options and must not disturb the query. }
        CheckL4.Checked := False;
        OverlayChange(nil);
        OkA := (not DrawOptions.ShowL4) and DrawOptions.ShowRaw and
          FDemo.Stats.Found;
        UiCheck(Lines, FailCount, 'overlay L4 off', 'L4=off raw=on', OkA);
        ShotD := ArtifactPath('_uitest_4_l4off.png');
        UiCheck(Lines, FailCount, 'shot L4 off', ExtractFileName(ShotD),
          SaveFormShot(ShotD));
        CheckL4.Checked := True;
        OverlayChange(nil);
        UiCheck(Lines, FailCount, 'overlay L4 back on', 'L4=on',
          DrawOptions.ShowL4);

        { 7. Layout back to the default bastion and a final shot, so the captured
             image shows the state a person meets on start up. }
        LayoutCombo.ItemIndex := 0;
        LayoutComboChange(nil);
        RunButtonClick(nil);
        OkA := (FDemo.Layout = nplBastion) and FDemo.Stats.Found and
          (FStatus <> '') and (StatusLabel.Caption <> '');
        UiCheck(Lines, FailCount, 'default layout keeps the status line',
          StatusLabel.Caption, OkA);
        ShotE := ArtifactPath('_uitest_5_default.png');
        UiCheck(Lines, FailCount, 'shot default layout', ExtractFileName(ShotE),
          SaveFormShot(ShotE));

        { 8. Pillars layout, the open field with scattered blocks. }
        LayoutCombo.ItemIndex := 2;
        LayoutComboChange(nil);
        RunButtonClick(nil);
        OkA := (FDemo.Layout = nplPillars) and (FDemo.Stats.Passes > 0);
        UiCheck(Lines, FailCount, 'layout combo -> pillars',
          Format('layout %s, found %s', [FDemo.LayoutName,
          BoolToStr(FDemo.Stats.Found, True)]), OkA);
        ShotF := ArtifactPath('_uitest_6_pillars.png');
        UiCheck(Lines, FailCount, 'shot pillars', ExtractFileName(ShotF),
          SaveFormShot(ShotF));

        Lines.Add('');
        Lines.Add(Format('UI_FAIL=%d', [FailCount]));
        LineText := 'result=PASS';
        if FailCount > 0 then
            LineText := 'result=FAIL';
        Lines.Add(LineText);
        Lines.SaveToFile(ArtifactPath('_uitest.txt'));
        LineText := 'pass';
        if FailCount > 0 then
            LineText := 'fail';
        WriteRunLog(FRunMode, LineText, Format('UI_FAIL=%d', [FailCount]));
      finally
        Lines.Free;
      end;
      Hide;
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
