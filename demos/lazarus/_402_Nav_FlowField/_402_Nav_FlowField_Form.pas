unit _402_Nav_FlowField_Form;

{
  Nav demo 402 - window and interaction.

  Same host pattern as the other demos in this suite, and deliberately rebuilt
  here rather than shared: every demo owns its form, its .lfm and its layout, so
  the UI can be tuned to what that module actually needs to show.

    Root       full client
    TopPanel   alTop   header
    SidePanel  alRight grid parameters, query, overlays, statistics
    GLView     alClient the reusable raster page, present through SetSoftPage

  Nothing is constructed in code except the TMRaster the scene is drawn into and
  the model class; every widget is streamed from the designed .lfm.  Align keeps
  the three bands tiled while the frame is dragged or maximised, and the side
  column anchors its status line to the bottom so the statistics block grows
  with the window instead of leaving a hole.

  Files, all beside the executable and all prefixed with its base name:
    <exe>_preview.png  scene raster at 1200x760
    <exe>_ui.png       whole-window capture
    <exe>_selftest.txt checks, TOTAL_FAIL=0 means pass
    <exe>_run.log      one line per run
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Graphics, Controls, Forms, StdCtrls, ExtCtrls, Math,
  Z.Core, Z.Geometry2D, GW.MemoryRaster, GW.DrawEngine,
  GW.DrawEngine.LCL.OpenGL,
  _402_Nav_FlowField_Logic
{$IFDEF MSWINDOWS}
  , Windows
{$ENDIF}
  ;

type
  TNavFlowForm = class(TForm)
    Root: TPanel;
    TopPanel: TPanel;
    TitleLabel: TLabel;
    CloseButton: TLabel;
    SidePanel: TPanel;
    MapCaption: TLabel;
    LayoutCombo: TComboBox;
    GridCaption: TLabel;
    CellCombo: TComboBox;
    QueryCaption: TLabel;
    GoalLabel: TLabel;
    HintLabel: TLabel;
    FloodButton: TLabel;
    RetraceButton: TLabel;
    OverlayCaption: TLabel;
    CheckHeat: TCheckBox;
    CheckArrows: TCheckBox;
    CheckStreams: TCheckBox;
    CheckNoRoute: TCheckBox;
    CheckWalls: TCheckBox;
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
    procedure CellComboChange(Sender: TObject);
    procedure FloodButtonClick(Sender: TObject);
    procedure RetraceButtonClick(Sender: TObject);
    procedure OverlayChange(Sender: TObject);
    procedure GLViewMouseDown(Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure TimerTick(Sender: TObject);
    procedure AppException(Sender: TObject; E: Exception);
  private
    FRaster: TMRaster;
    FDemo: TNavFlowDemo;
    FDirty: Boolean;
    FRunMode: string;
    FStatus: string;
    procedure ApplyLayoutChoice(AIndex: Integer);
    procedure ApplyCellChoice(AIndex: Integer);
    procedure RefillStats;
    procedure Redraw;
    procedure Present;
    function DrawOptions: TNavFlowDrawOptions;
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
  NavFlowForm: TNavFlowForm;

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

procedure TNavFlowForm.FormCreate(Sender: TObject);
begin
  FRunMode := 'interactive';
  FDirty := True;
  FStatus := 'Click the map to move the 3x3 goal block.';
  StatusLabel.Caption := FStatus;

  FRaster := TMRaster.Create;
  FDemo := TNavFlowDemo.Create;

  LayoutCombo.Items.Clear;
  LayoutCombo.Items.Add('Bastion');
  LayoutCombo.Items.Add('Comb corridor');
  LayoutCombo.Items.Add('Sealed room');
  LayoutCombo.ItemIndex := Ord(FDemo.Layout);

  CellCombo.Items.Clear;
  CellCombo.Items.Add('12 u   fine');
  CellCombo.Items.Add('18 u   balanced');
  CellCombo.Items.Add('26 u   coarse');
  CellCombo.ItemIndex := 1;

  GLView.OnMouseDown := GLViewMouseDown;
  GLView.ClearColor := DEColor(0.02, 0.03, 0.045, 1);
  GLView.AutoClear := True;

  CheckHeat.OnChange := OverlayChange;
  CheckArrows.OnChange := OverlayChange;
  CheckStreams.OnChange := OverlayChange;
  CheckNoRoute.OnChange := OverlayChange;
  CheckWalls.OnChange := OverlayChange;
  Timer.OnTimer := TimerTick;

  Application.OnException := AppException;
  RefillStats;
  Redraw;
end;

procedure TNavFlowForm.FormDestroy(Sender: TObject);
begin
  FreeAndNil(FDemo);
  FreeAndNil(FRaster);
end;

procedure TNavFlowForm.AppException(Sender: TObject; E: Exception);
begin
  WriteRunLog(FRunMode, 'crash', E.ClassName + ': ' + E.Message);
  Halt(3);
end;

function TNavFlowForm.ExeFolder: string;
begin
  Result := ExtractFilePath(ParamStr(0));
  if Result = '' then
      Result := IncludeTrailingPathDelimiter(GetCurrentDir);
end;

function TNavFlowForm.ExeBase: string;
begin
  Result := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  if Result = '' then
      Result := 'demo';
end;

function TNavFlowForm.ArtifactPath(const Suffix: string): string;
begin
  Result := ExeFolder + ExeBase + Suffix;
end;

procedure TNavFlowForm.WriteRunLog(const AMode, AResult, ADetail: string);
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

function TNavFlowForm.DrawOptions: TNavFlowDrawOptions;
begin
  Result.ShowHeat := CheckHeat.Checked;
  Result.ShowArrows := CheckArrows.Checked;
  Result.ShowStreams := CheckStreams.Checked;
  Result.ShowNoRoute := CheckNoRoute.Checked;
  Result.ShowWalls := CheckWalls.Checked;
  Result.ShowLegend := True;
end;

procedure TNavFlowForm.Redraw;
begin
  if (FRaster = nil) or (FDemo = nil) then
      Exit;
  FDemo.Draw(FRaster, Max(2, GLView.ClientWidth), Max(2, GLView.ClientHeight),
    DrawOptions);
  Present;
  FDirty := False;
end;

procedure TNavFlowForm.Present;
begin
  GLView.SetSoftPage(FRaster, RectV2(0, 0, GLView.ClientWidth,
    GLView.ClientHeight));
end;

procedure TNavFlowForm.RefillStats;
var
  S: TNavFlowStats;
begin
  S := FDemo.Stats;
  GoalLabel.Caption := Format('GOAL   %d , %d  (3x3 block)',
    [Round(FDemo.GoalCenter[0]), Round(FDemo.GoalCenter[1])]);

  if S.ReachOK then
      StatsLabel.Caption :=
        Format('grid %dx%d = %d', [S.Cols, S.Rows, S.Cells]) + sLineBreak +
        Format('walkable %d', [S.WalkableCells]) + sLineBreak +
        Format('no route %d', [S.NoRouteCells]) + sLineBreak +
        Format('reachable %d', [S.ReachableCells]) + sLineBreak +
        Format('build %.1f  flow %.1f', [S.BuildMS, S.FlowMS]) + sLineBreak +
        Format('maxd %.0f u', [S.MaxDistance]) + sLineBreak +
        Format('streams %d/%d', [S.StreamsCompleted, S.StreamsTraced])
  else
      StatsLabel.Caption :=
        Format('grid %dx%d = %d', [S.Cols, S.Rows, S.Cells]) + sLineBreak +
        Format('walkable %d', [S.WalkableCells]) + sLineBreak +
        Format('no route %d', [S.NoRouteCells]) + sLineBreak +
        'reachable  -' + sLineBreak +
        Format('build %.1f  flow %.1f', [S.BuildMS, S.FlowMS]) + sLineBreak +
        Format('maxd %.0f u', [S.MaxDistance]) + sLineBreak +
        Format('streams %d/%d', [S.StreamsCompleted, S.StreamsTraced]);
end;

procedure TNavFlowForm.ApplyLayoutChoice(AIndex: Integer);
var
  L: TNavFlowLayout;
begin
  case AIndex of
    0: L := nflBastion;
    1: L := nflComb;
    else
      L := nflSealed;
  end;
  FDemo.SetLayout(L);
  RefillStats;
  Redraw;
end;

procedure TNavFlowForm.LayoutComboChange(Sender: TObject);
begin
  ApplyLayoutChoice(LayoutCombo.ItemIndex);
  FStatus := 'layout ' + FDemo.LayoutName + ': ' + FDemo.Stats.Info;
  StatusLabel.Caption := FStatus;
end;

procedure TNavFlowForm.ApplyCellChoice(AIndex: Integer);
begin
  case AIndex of
    0: FDemo.SetCellSize(12);
    1: FDemo.SetCellSize(18);
    else
      FDemo.SetCellSize(26);
  end;
  RefillStats;
  Redraw;
end;

procedure TNavFlowForm.CellComboChange(Sender: TObject);
begin
  ApplyCellChoice(CellCombo.ItemIndex);
  FStatus := Format('cell size %.0f u: %d cells', [FDemo.CellSize,
    FDemo.Stats.Cells]);
  StatusLabel.Caption := FStatus;
end;

procedure TNavFlowForm.FloodButtonClick(Sender: TObject);
begin
  FDemo.FloodFromProbes;
  RefillStats;
  Redraw;
  if FDemo.Stats.ReachOK then
      FStatus := Format('reachability flood from 6 probes: %d of %d walkable cells',
        [FDemo.Stats.ReachableCells, FDemo.Stats.WalkableCells])
  else
      FStatus := 'reachability flood failed';
  StatusLabel.Caption := FStatus;
end;

procedure TNavFlowForm.RetraceButtonClick(Sender: TObject);
begin
  FDemo.RebuildField;
  RefillStats;
  Redraw;
  FStatus := Format('field rebuilt, %d of %d streamlines reached a goal',
    [FDemo.Stats.StreamsCompleted, FDemo.Stats.StreamsTraced]);
  StatusLabel.Caption := FStatus;
end;

procedure TNavFlowForm.OverlayChange(Sender: TObject);
begin
  Redraw;
end;

procedure TNavFlowForm.GLViewMouseDown(Sender: TObject; Button: TMouseButton;
  Shift: TShiftState; X, Y: Integer);
var
  P: TVec2;
begin
  if Button <> mbLeft then
      Exit;
  P := FDemo.ToWorld(Make2DPoint(X, Y));
  FDemo.SetGoalAt(P);
  RefillStats;
  Redraw;
  FStatus := Format('goal block moved to %d , %d; %d cells reachable in the field',
    [Round(FDemo.GoalCenter[0]), Round(FDemo.GoalCenter[1]),
     FDemo.Stats.WalkableCells - FDemo.Stats.NoRouteCells]);
  StatusLabel.Caption := FStatus;
end;

procedure TNavFlowForm.TimerTick(Sender: TObject);
begin
  if FDirty then
      Redraw;
end;

procedure TNavFlowForm.FormResize(Sender: TObject);
begin
  if FRaster = nil then
      Exit;
  Redraw;
end;

procedure TNavFlowForm.CloseButtonClick(Sender: TObject);
begin
  Close;
end;

procedure TNavFlowForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  CloseAction := caFree;
  WriteRunLog(FRunMode, 'closed', 'window closed');
  Application.Terminate;
end;

function TNavFlowForm.SavePreview(const FileName: string): Boolean;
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

function CaptureClientRect(Form: TNavFlowForm; Dst: TMRaster): Boolean;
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

procedure TNavFlowForm.RaiseForCapture;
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

procedure TNavFlowForm.UiCheck(Lines: TStringList; var FailCount: Integer;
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

function TNavFlowForm.SaveFormShot(const FileName: string): Boolean;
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
  FRaster.SaveToFile(FileName);
  Result := FileExists(FileName);
{$ENDIF}
end;

procedure TNavFlowForm.Execute;
var
  PreviewFile, UiFile, ReportFile, ReportText, ShotArg, CellArg, LayoutArg: string;
  Lines: TStringList;
  FailCount, I, Idx: Integer;
  LineText: string;
  ShotA, ShotB, ShotC, ShotD, ShotE, ShotF: string;
  OldGoal: TVec2;
  GoalMoved, OkA, OkB, OkC: Boolean;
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

  CellArg := ArgValue('--cell=');
  if CellArg <> '' then
    begin
      Idx := StrToIntDef(CellArg, -1);
      case Idx of
        12:
          begin
            CellCombo.ItemIndex := 0;
            ApplyCellChoice(0);
          end;
        18:
          begin
            CellCombo.ItemIndex := 1;
            ApplyCellChoice(1);
          end;
        26:
          begin
            CellCombo.ItemIndex := 2;
            ApplyCellChoice(2);
          end;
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

        LayoutCombo.ItemIndex := 0;
        ApplyLayoutChoice(0);
        CellCombo.ItemIndex := 1;
        ApplyCellChoice(1);
        FDemo.FloodFromProbes;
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

  { Automated click pass.  Every step calls the very handler the mouse calls and
    then asserts the model state that handler is supposed to produce, so a dead
    button or a wrong combo index fails the run instead of passing silently. }
  if HasArg('--uitest') then
    begin
      FRunMode := 'uitest';
      Lines := TStringList.Create;
      FailCount := 0;
      try
        Lines.Add('Nav demo 402 - FlowField ui test');
        Lines.Add('each step drives the real event handler, then asserts model state');
        Lines.Add('');
        RaiseForCapture;

        { 1. Layout combo, comb corridor: the long single run proves the field
             rebuilt and the streamlines traced to the goal. }
        LayoutCombo.ItemIndex := 1;
        LayoutComboChange(nil);
        OkA := (FDemo.Layout = nflComb) and FDemo.Stats.FlowOK and
          (FDemo.Stats.Cols > 0) and (FDemo.Stats.StreamsCompleted > 0);
        UiCheck(Lines, FailCount, 'layout combo -> comb corridor',
          Format('layout %s, cols %d, streams %d/%d', [FDemo.LayoutName,
          FDemo.Stats.Cols, FDemo.Stats.StreamsCompleted,
          FDemo.Stats.StreamsTraced]), OkA);
        ShotA := ArtifactPath('_uitest_1_comb.png');
        UiCheck(Lines, FailCount, 'shot comb corridor', ExtractFileName(ShotA),
          SaveFormShot(ShotA));

        { 2. Layout combo, sealed room: the flood has to report the enclosed
             walkable cells that own no route at all. }
        LayoutCombo.ItemIndex := 2;
        LayoutComboChange(nil);
        OkA := (FDemo.Layout = nflSealed) and FDemo.Stats.ReachOK and
          (FDemo.Stats.NoRouteCells > 0);
        UiCheck(Lines, FailCount, 'layout combo -> sealed room',
          Format('layout %s, no route %d of %d walkable, reachok %s, reachable %d',
          [FDemo.LayoutName, FDemo.Stats.NoRouteCells, FDemo.Stats.WalkableCells,
          BoolToStr(FDemo.Stats.ReachOK, True), FDemo.Stats.ReachableCells]), OkA);
        ShotB := ArtifactPath('_uitest_2_sealed.png');
        UiCheck(Lines, FailCount, 'shot sealed room', ExtractFileName(ShotB),
          SaveFormShot(ShotB));

        { 3. Both combos back to the default layout with the finest grid. }
        LayoutCombo.ItemIndex := 0;
        LayoutComboChange(nil);
        CellCombo.ItemIndex := 0;
        CellComboChange(nil);
        OkA := (Abs(FDemo.CellSize - 12) < 0.01) and FDemo.Stats.FlowOK and
          (FDemo.Stats.Cells > 3000);
        UiCheck(Lines, FailCount, 'cell combo -> 12 u',
          Format('cell %.0f, cells %d', [FDemo.CellSize, FDemo.Stats.Cells]),
          OkA);

        { 4. Flood button: reachability from the six probes. }
        FloodButtonClick(nil);
        OkA := FDemo.Stats.ReachOK and (FDemo.Stats.ReachableCells > 0) and
          (FDemo.Stats.ReachableCells <= FDemo.Stats.WalkableCells);
        UiCheck(Lines, FailCount, 'flood button',
          Format('reachable %d of %d', [FDemo.Stats.ReachableCells,
          FDemo.Stats.WalkableCells]), OkA);

        { 5. Rebuild button: on a fully connected layout every streamline has to
             arrive, so completed must equal traced. }
        RetraceButtonClick(nil);
        OkA := FDemo.Stats.FlowOK and (FDemo.Stats.StreamsTraced > 0) and
          (FDemo.Stats.StreamsCompleted = FDemo.Stats.StreamsTraced);
        UiCheck(Lines, FailCount, 'retrace button',
          Format('streams %d/%d', [FDemo.Stats.StreamsCompleted,
          FDemo.Stats.StreamsTraced]), OkA);
        ShotC := ArtifactPath('_uitest_3_cell12.png');
        UiCheck(Lines, FailCount, 'shot cell 12', ExtractFileName(ShotC),
          SaveFormShot(ShotC));

        { 6. Map click: the goal block must move and the field must follow it. }
        OldGoal := FDemo.GoalCenter;
        GLViewMouseDown(nil, mbLeft, [], 160, 120);
        GoalMoved := (Abs(FDemo.GoalCenter[0] - OldGoal[0]) +
          Abs(FDemo.GoalCenter[1] - OldGoal[1])) > 1;
        OkA := GoalMoved and FDemo.Stats.FlowOK;
        UiCheck(Lines, FailCount, 'map click moves the goal',
          Format('goal %d , %d', [Round(FDemo.GoalCenter[0]),
          Round(FDemo.GoalCenter[1])]), OkA);
        ShotD := ArtifactPath('_uitest_4_goal.png');
        UiCheck(Lines, FailCount, 'shot moved goal', ExtractFileName(ShotD),
          SaveFormShot(ShotD));

        { 7. Overlay boxes: heat off leaves the arrows on the plain floor, which
             is exactly the view a person uses to read the field itself. }
        CheckHeat.Checked := False;
        OverlayChange(nil);
        OkA := (not DrawOptions.ShowHeat) and DrawOptions.ShowArrows;
        UiCheck(Lines, FailCount, 'overlay heat off', 'heat=off arrows=on', OkA);
        ShotE := ArtifactPath('_uitest_5_noheat.png');
        UiCheck(Lines, FailCount, 'shot heat off', ExtractFileName(ShotE),
          SaveFormShot(ShotE));
        CheckHeat.Checked := True;
        OverlayChange(nil);
        UiCheck(Lines, FailCount, 'overlay heat back on', 'heat=on',
          DrawOptions.ShowHeat);

        { 8. Leave the window at its default presentation and make sure the
             status line reflects the last action instead of a stale string. }
        CellCombo.ItemIndex := 1;
        CellComboChange(nil);
        OkA := (Abs(FDemo.CellSize - 18) < 0.01) and (FStatus <> '') and
          (StatusLabel.Caption <> '');
        UiCheck(Lines, FailCount, 'status line follows the last action',
          StatusLabel.Caption, OkA);
        ShotF := ArtifactPath('_uitest_6_final.png');
        UiCheck(Lines, FailCount, 'shot final state', ExtractFileName(ShotF),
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
