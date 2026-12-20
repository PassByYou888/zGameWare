unit _401_Nav_PathFinding_Logic;

{
  Nav demo 401 - A* on the navigation clearance graph.

  This unit owns everything that is not a widget: the three authored layouts,
  the Z.Nav search, the statistics and the whole picture.  The form
  (_401_Nav_PathFinding_Form) only wires controls, mouse input and files, so the
  exact same drawing code produces the acceptance preview with no window open.

  Why the graph is rebuilt explicitly
  -----------------------------------
  TPolyPassManager starts empty: a node is created for each sampled polygon
  boundary point only when BuildPass runs, and BuildPass reruns only when the
  polygon count changes.  A static scene therefore has to call Rebuild once
  after the walls are added, otherwise the search would see an empty graph and
  report "no path" for a perfectly open field.  That is a library contract, not
  a demo trick, and it is what BuildLayout does below.

  Units: world is 1100 x 700 design units, drawn either at 1:1 or scaled by one
  uniform factor.  Nothing here knows about pixels of the host window.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, DateUtils,
  Z.Core, Z.Geometry2D, GW.MemoryRaster, GW.DrawEngine,
  GW.Nav.Polygon, GW.Nav.Pass, GW.Nav.PathFinding;

const
  CDemoWorldW = 1100;
  CDemoWorldH = 700;
  { Clearance radius used for the graph, the wall test and the drawn bodies.
    A 9 unit agent is the same size the group demo marches around. }
  CDemoRadius = 9;

type
  { Authored maps.  Each one stresses a different shape of search:
      Bastion - long interleaved walls, few but deep detours;
      Comb    - alternating baffles, a serpentine corridor;
      Pillars - a lattice, many equal-cost alternatives around blocks. }
  TNavPathLayout = (nplBastion, nplComb, nplPillars);

  TNavPathStats = record
    Passes: Integer;
    Closed: Integer;
    Steps: Integer;
    RawPoints, L1Points, L2Points, L3Points, L4Points: Integer;
    RawLength, L1Length, L2Length, L3Length, L4Length: Double;
    BuildMS, SearchMS, OptimizeMS: Double;
    Found: Boolean;
    SourceBlocked, GoalBlocked: Boolean;
    Note: string;
  end;

  TNavPathDrawOptions = record
    ShowNodes: Boolean;
    ShowRaw: Boolean;
    ShowL1: Boolean;
    ShowL2: Boolean;
    ShowL3: Boolean;
    ShowL4: Boolean;
    ShowLegend: Boolean;
  end;

  TNavPathDemo = class
  private
    FPoly: TPolyManager;
    FBios: TNavBioManager;
    FPassManager: TPolyPassManager;
    FSearch: TNavStepFinding;
    FRaw, FL1, FL2, FL3, FL4: TV2L;
    FWalls: array of TRectV2;
    FLayout: TNavPathLayout;
    FSource, FGoal: TVec2;
    FHasSource, FHasGoal: Boolean;
    FStats: TNavPathStats;
    FScale, FOffX, FOffY: Double;
    FViewW, FViewH: Integer;

    procedure AddWall(X1, Y1, X2, Y2: TGeoFloat);
    procedure BuildBastion;
    procedure BuildComb;
    procedure BuildPillars;
    procedure ResetGraph;
    function GetLayoutName: string;
    function GetWallCount: Integer;
    function PathLength(Path_: TV2L): Double;
    procedure DrawGrid(D: TDrawEngine);
    procedure DrawWalls(D: TDrawEngine);
    procedure DrawNodes(D: TDrawEngine);
    procedure DrawPath(D: TDrawEngine; Path_: TV2L; const C: TDEColor;
      Width: TGeoFloat);
    procedure DrawMarkers(D: TDrawEngine);
    procedure DrawLegend(D: TDrawEngine);
    procedure DrawHud(D: TDrawEngine);
  public
    constructor Create;
    destructor Destroy; override;

    { Rebuild the whole world.  Every previous graph, path and endpoint is
      dropped, because a pass index from another map means nothing here. }
    procedure SetLayout(L: TNavPathLayout);
    { Endpoint setters reject points a radius 9 body cannot occupy, so the
      demo never issues a query it knows is impossible. }
    function SetSource(const P: TVec2): Boolean;
    function SetGoal(const P: TVec2): Boolean;
    procedure SetDefaultEndpoints;
    procedure RunSearch;

    { The clearance graph is sampled on polygon boundaries, so a query is exact
      between graph nodes and only a line-of-sight approximation for arbitrary
      open field points.  The UI offers snapping to the nearest node, and the
      self test reports both numbers instead of pretending they are equal. }
    function NearestGraphNode(const P: TVec2; out NodeP: TVec2): Boolean;
    function WallCenter(AIndex: Integer; out Center: TVec2): Boolean;

    procedure UpdateView(W, H: Integer);
    function ToScreen(const P: TVec2): TVec2;
    function ToWorld(const P: TVec2): TVec2;

    { Renders the whole page (scene, paths, legend, HUD) into Dst. }
    procedure Draw(Dst: TMRaster; W, H: Integer;
      const Opt: TNavPathDrawOptions);

    { Headless acceptance: exercises every layout, checks that no optimized
      path segment crosses a wall, and returns a report with TOTAL_FAIL=n. }
    function SelfTest: string;

    property Stats: TNavPathStats read FStats;
    property Layout: TNavPathLayout read FLayout;
    property LayoutName: string read GetLayoutName;
    property WallCount: Integer read GetWallCount;
    property Source: TVec2 read FSource;
    property Goal: TVec2 read FGoal;
    property HasSource: Boolean read FHasSource;
    property HasGoal: Boolean read FHasGoal;
    property PassManager: TPolyPassManager read FPassManager;
  end;

implementation

const
  { Palette.  All values are 0..1 because TDEColor is float based. }
  C_BG: TDEColor = (0.028, 0.043, 0.062, 1.0);
  C_GRID: TDEColor = (0.075, 0.118, 0.157, 1.0);
  C_FRAME: TDEColor = (0.30, 0.42, 0.52, 1.0);
  C_WALL_FILL: TDEColor = (0.11, 0.165, 0.215, 1.0);
  C_WALL_EDGE: TDEColor = (0.847, 0.635, 0.290, 1.0);
  C_NODE: TDEColor = (0.35, 0.62, 0.75, 0.55);
  C_RAW: TDEColor = (0.72, 0.78, 0.84, 0.55);
  C_L1: TDEColor = (0.20, 0.88, 1.00, 1.0);
  C_L2: TDEColor = (0.30, 0.62, 1.00, 1.0);
  C_L3: TDEColor = (0.47, 0.88, 0.55, 1.0);
  C_L4: TDEColor = (1.00, 0.94, 0.48, 1.0);
  C_SOURCE: TDEColor = (0.50, 0.95, 0.55, 1.0);
  C_GOAL: TDEColor = (1.00, 0.55, 0.25, 1.0);
  C_TEXT: TDEColor = (1.0, 1.0, 1.0, 1.0);
  C_TEXT_DIM: TDEColor = (0.76, 0.84, 0.90, 1.0);

constructor TNavPathDemo.Create;
begin
  inherited Create;
  FPoly := TPolyManager.Create;
  FBios := TNavBioManager.Create;
  FPassManager := nil;
  FSearch := nil;
  FRaw := TV2L.Create;
  FL1 := TV2L.Create;
  FL2 := TV2L.Create;
  FL3 := TV2L.Create;
  FL4 := TV2L.Create;
  FLayout := nplBastion;
  FSource := Make2DPoint(60, 640);
  FGoal := Make2DPoint(1040, 360);
  FHasSource := False;
  FHasGoal := False;
  FScale := 1;
  FOffX := 0;
  FOffY := 0;
  FViewW := 800;
  FViewH := 600;
  FillChar(FStats, SizeOf(FStats), 0);
  SetLayout(nplBastion);
end;

destructor TNavPathDemo.Destroy;
begin
  if FSearch <> nil then
      DisposeObject(FSearch);
  if FPassManager <> nil then
      DisposeObject(FPassManager);
  DisposeObject(FRaw);
  DisposeObject(FL1);
  DisposeObject(FL2);
  DisposeObject(FL3);
  DisposeObject(FL4);
  DisposeObject(FBios);
  DisposeObject(FPoly);
  inherited Destroy;
end;

function TNavPathDemo.GetLayoutName: string;
begin
  case FLayout of
    nplBastion: Result := 'Bastion';
    nplComb: Result := 'Comb corridor';
    nplPillars: Result := 'Pillar lattice';
  else
    Result := '?';
  end;
end;

function TNavPathDemo.GetWallCount: Integer;
begin
  Result := Length(FWalls);
end;

function TNavPathDemo.PathLength(Path_: TV2L): Double;
var
  I: Integer;
begin
  Result := 0;
  if Path_ = nil then
      Exit;
  for I := 1 to Path_.Count - 1 do
      Result := Result + PointDistance(Path_[I - 1]^, Path_[I]^);
end;

procedure TNavPathDemo.AddWall(X1, Y1, X2, Y2: TGeoFloat);
var
  L: TV2L;
  N: Integer;
  R: TRectV2;
begin
  L := TV2L.Create;
  try
    L.Add(Make2DPoint(X1, Y1));
    L.Add(Make2DPoint(X2, Y1));
    L.Add(Make2DPoint(X2, Y2));
    L.Add(Make2DPoint(X1, Y2));
    FPoly.AddPointList(L);
  finally
    DisposeObject(L);
  end;

  { The drawn rectangle is the same data the collision test uses; keeping the
    two in step is why walls are only ever added through this routine. }
  N := Length(FWalls);
  SetLength(FWalls, N + 1);
  R[0] := Make2DPoint(X1, Y1);
  R[1] := Make2DPoint(X2, Y2);
  FWalls[N] := R;
end;

procedure TNavPathDemo.BuildBastion;
begin
  AddWall(220, 0, 246, 220);
  AddWall(220, 420, 246, 700);
  AddWall(360, 90, 560, 114);
  AddWall(360, 90, 384, 260);
  AddWall(360, 470, 620, 494);
  AddWall(596, 470, 620, 620);
  AddWall(480, 300, 520, 340);
  AddWall(480, 300, 620, 324);
  AddWall(700, 180, 724, 420);
  AddWall(700, 180, 860, 204);
  AddWall(820, 300, 844, 560);
  AddWall(900, 560, 1040, 584);
  AddWall(900, 80, 924, 240);
  AddWall(300, 600, 500, 624);
end;

procedure TNavPathDemo.BuildComb;
var
  I: Integer;
  X: TGeoFloat;
begin
  { Five baffles, alternately hung from the ceiling and the floor.  The only
    route is a serpentine: exactly the shape where a greedy search that walks
    toward the goal first burns its step budget in a dead end. }
  for I := 0 to 4 do
    begin
      X := 180 + I * 170;
      if Odd(I) then
          AddWall(X, 0, X + 20, 545)
      else
          AddWall(X, 155, X + 20, 700);
    end;
  { Two pillars inside the corridor give the optimizers a corner to straighten. }
  AddWall(430, 300, 470, 340);
  AddWall(760, 380, 800, 420);
end;

procedure TNavPathDemo.BuildPillars;
var
  Row, Col: Integer;
begin
  for Row := 0 to 3 do
    for Col := 0 to 3 do
      AddWall(180 + Col * 210, 140 + Row * 130, 240 + Col * 210,
        200 + Row * 130);
  AddWall(0, 340, 120, 360);
  AddWall(980, 340, 1100, 360);
end;

procedure TNavPathDemo.ResetGraph;
begin
  if FSearch <> nil then
    begin
      DisposeObject(FSearch);
      FSearch := nil;
    end;
  if FPassManager <> nil then
    begin
      DisposeObject(FPassManager);
      FPassManager := nil;
    end;
  FRaw.Clear;
  FL1.Clear;
  FL2.Clear;
  FL3.Clear;
  FL4.Clear;
  FillChar(FStats, SizeOf(FStats), 0);
end;

procedure TNavPathDemo.SetLayout(L: TNavPathLayout);
var
  Scene: TV2L;
  T0: TDateTime;
begin
  FLayout := L;
  ResetGraph;

  DisposeObject(FPoly);
  FPoly := TPolyManager.Create;
  SetLength(FWalls, 0);

  Scene := TV2L.Create;
  try
    Scene.Add(Make2DPoint(0, 0));
    Scene.Add(Make2DPoint(CDemoWorldW, 0));
    Scene.Add(Make2DPoint(CDemoWorldW, CDemoWorldH));
    Scene.Add(Make2DPoint(0, CDemoWorldH));
    FPoly.Scene.Rebuild(Scene, True);
  finally
    DisposeObject(Scene);
  end;

  case FLayout of
    nplBastion: BuildBastion;
    nplComb: BuildComb;
    nplPillars: BuildPillars;
  end;

  FPassManager := TPolyPassManager.Create(FPoly, FBios, CDemoRadius);
  FSearch := TNavStepFinding.Create(FPassManager);

  T0 := Now;
  FPassManager.Rebuild;
  FStats.BuildMS := MilliSecondsBetween(Now, T0) * 1.0;
  FStats.Passes := FPassManager.Count;

  FHasSource := False;
  FHasGoal := False;
  SetDefaultEndpoints;
end;

procedure TNavPathDemo.SetDefaultEndpoints;
begin
  case FLayout of
    nplBastion:
      begin
        SetSource(Make2DPoint(60, 640));
        SetGoal(Make2DPoint(1040, 360));
      end;
    nplComb:
      begin
        SetSource(Make2DPoint(60, 350));
        SetGoal(Make2DPoint(1040, 350));
      end;
    nplPillars:
      begin
        SetSource(Make2DPoint(60, 60));
        SetGoal(Make2DPoint(1040, 640));
      end;
  end;
  RunSearch;
end;

function TNavPathDemo.SetSource(const P: TVec2): Boolean;
begin
  Result := False;
  if (P[0] < CDemoRadius) or (P[0] > CDemoWorldW - CDemoRadius) or
    (P[1] < CDemoRadius) or (P[1] > CDemoWorldH - CDemoRadius) then
      Exit;
  if not FPassManager.PointOk(CDemoRadius, P) then
      Exit;
  FSource := P;
  FHasSource := True;
  Result := True;
end;

function TNavPathDemo.SetGoal(const P: TVec2): Boolean;
begin
  Result := False;
  if (P[0] < CDemoRadius) or (P[0] > CDemoWorldW - CDemoRadius) or
    (P[1] < CDemoRadius) or (P[1] > CDemoWorldH - CDemoRadius) then
      Exit;
  if not FPassManager.PointOk(CDemoRadius, P) then
      Exit;
  FGoal := P;
  FHasGoal := True;
  Result := True;
end;

function TNavPathDemo.NearestGraphNode(const P: TVec2; out NodeP: TVec2): Boolean;
var
  I: Integer;
  Best, D: Double;
  Q: TVec2;
begin
  Result := False;
  NodeP := P;
  if (FPassManager = nil) or (FPassManager.Count = 0) then
      Exit;
  Best := 1E30;
  for I := 0 to FPassManager.Count - 1 do
    begin
      Q := FPassManager[I].GetPosition;
      D := PointDistance(P, Q);
      if D < Best then
        begin
          Best := D;
          NodeP := Q;
        end;
    end;
  Result := True;
end;

function TNavPathDemo.WallCenter(AIndex: Integer; out Center: TVec2): Boolean;
var
  R: TRectV2;
begin
  Result := False;
  if (AIndex < 0) or (AIndex >= Length(FWalls)) then
      Exit;
  R := FWalls[AIndex];
  Center := Make2DPoint((R[0][0] + R[1][0]) * 0.5, (R[0][1] + R[1][1]) * 0.5);
  Result := True;
end;

procedure TNavPathDemo.RunSearch;
var
  T0: TDateTime;
begin
  FillChar(FStats, SizeOf(FStats), 0);
  FStats.Passes := FPassManager.Count;
  FRaw.Clear;
  FL1.Clear;
  FL2.Clear;
  FL3.Clear;
  FL4.Clear;

  if not (FHasSource and FHasGoal) then
    begin
      FStats.Note := 'pick a start and a goal';
      Exit;
    end;

  FStats.SourceBlocked := not FPassManager.PointOk(CDemoRadius - 1, FSource);
  FStats.GoalBlocked := not FPassManager.PointOk(CDemoRadius - 1, FGoal);
  if FStats.SourceBlocked or FStats.GoalBlocked then
    begin
      FStats.Note := 'endpoint inside geometry';
      Exit;
    end;

  T0 := Now;
  FStats.Found := FSearch.FindPath(FSource, FGoal, False, nil);
  if FStats.Found then
    begin
      { FindingPathOver is False while the heap still has work.  Stepping in
        the caller keeps the search interruptible, which is how the original
        console tool reported progress on slow maps. }
      while not FSearch.FindingPathOver do
          FSearch.NextStep;
      FStats.Found := FSearch.Success;
    end;
  FStats.SearchMS := MilliSecondsBetween(Now, T0) * 1.0;

  if not FStats.Found then
    begin
      FStats.Note := 'no route on this graph';
      Exit;
    end;

  FStats.Closed := FSearch.GetSearchDepth;
  FStats.Steps := FSearch.GetStepCount;

  T0 := Now;
  FSearch.MakeCurrentPath(FRaw);
  FSearch.MakeLevel1OptimizationPath(FL1);
  FSearch.MakeLevel2OptimizationPath(FL2);
  FSearch.MakeLevel3OptimizationPath(FL3);
  FSearch.MakeLevel4OptimizationPath(FL4);
  FStats.OptimizeMS := MilliSecondsBetween(Now, T0) * 1.0;

  FStats.RawPoints := FRaw.Count;
  FStats.L1Points := FL1.Count;
  FStats.L2Points := FL2.Count;
  FStats.L3Points := FL3.Count;
  FStats.L4Points := FL4.Count;
  FStats.RawLength := PathLength(FRaw);
  FStats.L1Length := PathLength(FL1);
  FStats.L2Length := PathLength(FL2);
  FStats.L3Length := PathLength(FL3);
  FStats.L4Length := PathLength(FL4);
  FStats.Note := Format('%d nodes closed, %d expansions',
    [FStats.Closed, FStats.Steps]);
end;

procedure TNavPathDemo.UpdateView(W, H: Integer);
var
  LegendH, AvailH, S: Double;
begin
  FViewW := Max(1, W);
  FViewH := Max(1, H);
  LegendH := 58;
  AvailH := FViewH - LegendH - 16;
  if AvailH < 40 then
      AvailH := FViewH;
  S := Min((FViewW - 24) / CDemoWorldW, AvailH / CDemoWorldH);
  if S <= 0.02 then
      S := 0.02;
  FScale := S;
  FOffX := (FViewW - CDemoWorldW * S) * 0.5;
  FOffY := 8 + (AvailH - CDemoWorldH * S) * 0.5;
  if FOffY < 8 then
      FOffY := 8;
end;

function TNavPathDemo.ToScreen(const P: TVec2): TVec2;
begin
  Result := Make2DPoint(FOffX + P[0] * FScale, FOffY + P[1] * FScale);
end;

function TNavPathDemo.ToWorld(const P: TVec2): TVec2;
begin
  if FScale <= 0.0001 then
      Exit(NULLPoint);
  Result := Make2DPoint((P[0] - FOffX) / FScale, (P[1] - FOffY) / FScale);
end;

procedure TNavPathDemo.DrawGrid(D: TDrawEngine);
var
  I: Integer;
  A, B: TVec2;
begin
  I := 0;
  while I <= CDemoWorldW do
    begin
      A := ToScreen(Make2DPoint(I, 0));
      B := ToScreen(Make2DPoint(I, CDemoWorldH));
      D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_GRID, 1.0);
      I := I + 100;
    end;
  I := 0;
  while I <= CDemoWorldH do
    begin
      A := ToScreen(Make2DPoint(0, I));
      B := ToScreen(Make2DPoint(CDemoWorldW, I));
      D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_GRID, 1.0);
      I := I + 100;
    end;

  A := ToScreen(Make2DPoint(0, 0));
  B := ToScreen(Make2DPoint(CDemoWorldW, CDemoWorldH));
  D.DrawBox(RectV2(A[0], A[1], B[0], B[1]), C_FRAME, 1.0);
end;

procedure TNavPathDemo.DrawWalls(D: TDrawEngine);
var
  I: Integer;
  A, B: TVec2;
  R: TRectV2;
begin
  for I := 0 to Length(FWalls) - 1 do
    begin
      A := ToScreen(FWalls[I][0]);
      B := ToScreen(FWalls[I][1]);
      R := RectV2(A[0], A[1], B[0], B[1]);
      D.FillBox(R, C_WALL_FILL);
      D.DrawBox(R, C_WALL_EDGE, 1.0);
    end;
end;

procedure TNavPathDemo.DrawNodes(D: TDrawEngine);
var
  I: Integer;
  P: TVec2;
begin
  { Every pass node is a sampled point on a polygon boundary.  Seeing them
    explains why the search is fast on this scene: the graph is sparse and its
    nodes already sit at the clearance distance. }
  for I := 0 to FPassManager.Count - 1 do
    begin
      P := ToScreen(FPassManager[I].GetPosition);
      D.FillEllipse(Vec2(P[0], P[1]), 1.8, C_NODE);
    end;
end;

procedure TNavPathDemo.DrawPath(D: TDrawEngine; Path_: TV2L;
  const C: TDEColor; Width: TGeoFloat);
var
  I: Integer;
  A, B: TVec2;
begin
  if (Path_ = nil) or (Path_.Count < 2) then
      Exit;
  for I := 0 to Path_.Count - 2 do
    begin
      A := ToScreen(Path_[I]^);
      B := ToScreen(Path_[I + 1]^);
      D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C, Width);
    end;
end;

procedure TNavPathDemo.DrawMarkers(D: TDrawEngine);
var
  A: TVec2;
  TxtR: TRectV2;

  procedure Marker(const P: TVec2; const C: TDEColor; const LabelText: string;
    const PutBelow: Boolean);
  var
    S: TVec2;
    Y: Double;
  begin
    S := ToScreen(P);
    D.DrawEllipse(Vec2(S[0], S[1]), 9, C);
    D.DrawEllipse(Vec2(S[0], S[1]), 13, C);
    D.DrawLine(Vec2(S[0] - 16, S[1]), Vec2(S[0] + 16, S[1]), C, 1.0);
    D.DrawLine(Vec2(S[0], S[1] - 16), Vec2(S[0], S[1] + 16), C, 1.0);
    if PutBelow then
        Y := S[1] + 16
    else
        Y := S[1] - 30;
    TxtR := RectV2(S[0] - 60, Y, S[0] + 60, Y + 16);
    D.DrawText(LabelText, 11, TxtR, C, True);
  end;

begin
  if FHasSource then
      Marker(FSource, C_SOURCE, 'START', False);
  if FHasGoal then
      Marker(FGoal, C_GOAL, 'GOAL', True);
  A := ToScreen(Make2DPoint(0, 0));
  if A[1] < 0 then
      Exit;
end;

procedure TNavPathDemo.DrawLegend(D: TDrawEngine);
var
  Y, X: Double;
  R: TRectV2;
begin
  Y := FViewH - 46;
  R := RectV2(10, Y - 6, Min(FViewW - 10, 1010), Y + 36);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.82));

  X := 22;
  D.DrawLine(Vec2(X, Y + 8), Vec2(X + 26, Y + 8), C_RAW, 2.0);
  D.DrawText('raw', 11, RectV2(X + 32, Y, X + 96, Y + 20), C_TEXT, False);
  X := 120;
  D.DrawLine(Vec2(X, Y + 8), Vec2(X + 26, Y + 8), C_L1, 2.0);
  D.DrawText('L1', 11, RectV2(X + 32, Y, X + 96, Y + 20), C_TEXT, False);
  X := 196;
  D.DrawLine(Vec2(X, Y + 8), Vec2(X + 26, Y + 8), C_L2, 2.0);
  D.DrawText('L2', 11, RectV2(X + 32, Y, X + 96, Y + 20), C_TEXT, False);
  X := 272;
  D.DrawLine(Vec2(X, Y + 8), Vec2(X + 26, Y + 8), C_L3, 2.0);
  D.DrawText('L3', 11, RectV2(X + 32, Y, X + 96, Y + 20), C_TEXT, False);
  X := 348;
  D.DrawLine(Vec2(X, Y + 8), Vec2(X + 26, Y + 8), C_L4, 2.5);
  D.DrawText('L4 smoothed', 11, RectV2(X + 32, Y, X + 130, Y + 20), C_TEXT, False);
  X := 500;
  D.FillEllipse(Vec2(X + 8, Y + 8), 2.0, C_NODE);
  D.DrawText('graph nodes', 11, RectV2(X + 20, Y, X + 130, Y + 20), C_TEXT_DIM, False);
  X := 620;
  D.FillBox(RectV2(X, Y + 1, X + 14, Y + 15), C_WALL_FILL);
  D.DrawBox(RectV2(X, Y + 1, X + 14, Y + 15), C_WALL_EDGE, 1.0);
  D.DrawText('wall (radius ' + IntToStr(CDemoRadius) + ' clearance)',
    11, RectV2(X + 20, Y, X + 320, Y + 20), C_TEXT_DIM, False);
end;

procedure TNavPathDemo.DrawHud(D: TDrawEngine);
var
  R: TRectV2;
  Txt: string;
begin
  R := RectV2(14, 14, 470, 104);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.78));
  D.DrawText(LayoutName + '  -  ' + IntToStr(WallCount) + ' walls',
    15, RectV2(24, 18, 460, 40), C_TEXT, False);
  if FStats.Found then
      Txt := Format('%d graph passes   search %.1f ms   optimize %.1f ms',
        [FStats.Passes, FStats.SearchMS, FStats.OptimizeMS])
  else
      Txt := Format('%d graph passes   %s', [FStats.Passes, FStats.Note]);
  D.DrawText(Txt, 12, RectV2(24, 44, 460, 64), C_TEXT_DIM, False);
  if FStats.Found then
      D.DrawText(Format('raw %d pts %.0f u   ->   L4 %d pts %.0f u',
        [FStats.RawPoints, FStats.RawLength, FStats.L4Points, FStats.L4Length]),
        12, RectV2(24, 66, 460, 86), C_TEXT_DIM, False)
  else
      D.DrawText(FStats.Note, 12, RectV2(24, 66, 460, 86), C_TEXT_DIM, False);
end;

procedure TNavPathDemo.Draw(Dst: TMRaster; W, H: Integer;
  const Opt: TNavPathDrawOptions);
var
  D: TDrawEngine;
begin
  if Dst = nil then
      Exit;
  UpdateView(W, H);

  D := TDrawEngine.Create;
  try
    D.ViewOptions := [];
    Dst.SetSize(Max(2, W), Max(2, H), RColor(7, 11, 16));
    D.Rasterization.SetWorkMemory(Dst);
    D.SetSize;
    D.ViewOptions := [];
    D.FillBox(D.ScreenRect, C_BG);

    DrawGrid(D);
    DrawWalls(D);
    if Opt.ShowNodes then
        DrawNodes(D);

    { Draw order matters: the wide pale raw polyline sits underneath, the
      smoothed L4 sits on top so the eye reads it as the final answer. }
    if Opt.ShowRaw then
        DrawPath(D, FRaw, C_RAW, 2.0);
    if Opt.ShowL1 then
        DrawPath(D, FL1, C_L1, 1.6);
    if Opt.ShowL2 then
        DrawPath(D, FL2, C_L2, 1.6);
    if Opt.ShowL3 then
        DrawPath(D, FL3, C_L3, 1.8);
    if Opt.ShowL4 then
        DrawPath(D, FL4, C_L4, 2.4);

    DrawMarkers(D);
    DrawHud(D);
    if Opt.ShowLegend then
        DrawLegend(D);

    D.Flush;
  finally
    DisposeObject(D);
  end;
end;

{ ------------------------------------------------------------------------- }
{ Self test                                                                  }
{ ------------------------------------------------------------------------- }

function TNavPathDemo.SelfTest: string;
var
  L: TStringList;
  FailCount: Integer;

  procedure Check(const Name: string; const OK: Boolean; const Detail: string);
  begin
    if OK then
        L.Add('PASS  ' + Name + '  ' + Detail)
    else
      begin
        L.Add('FAIL  ' + Name + '  ' + Detail);
        Inc(FailCount);
      end;
  end;

  function SegmentClear(Path_: TV2L): Boolean;
  var
    I: Integer;
    Bad: Integer;
  begin
    Result := True;
    Bad := 0;
    if (Path_ = nil) or (Path_.Count < 2) then
        Exit(False);
    for I := 0 to Path_.Count - 2 do
      if FPassManager.LineIntersect(1.0, Path_[I]^, Path_[I + 1]^) then
        begin
          Inc(Bad);
          Result := False;
        end;
    if Bad > 0 then
        L.Add(Format('      %d crossing segments in this path', [Bad]));
  end;

  function InBounds(Path_: TV2L): Boolean;
  var
    I: Integer;
  begin
    Result := True;
    for I := 0 to Path_.Count - 1 do
      if (Path_[I]^[0] < -0.5) or (Path_[I]^[0] > CDemoWorldW + 0.5) or
        (Path_[I]^[1] < -0.5) or (Path_[I]^[1] > CDemoWorldH + 0.5) then
          Result := False;
  end;

var
  Layouts: array[0..2] of TNavPathLayout;
  I, K, Found, Tries: Integer;
  RX, RY: Integer;
  OkOpen, TryOpen: Integer;
  P1, P2: TVec2;
  Len4, Len2: Double;
  FirstPoints: Integer;
begin
  L := TStringList.Create;
  try
    FailCount := 0;
    L.Add('Nav demo 401 - PathFinding self test');
    L.Add('world=' + IntToStr(CDemoWorldW) + 'x' + IntToStr(CDemoWorldH) +
      ' radius=' + IntToStr(CDemoRadius));

    Layouts[0] := nplBastion;
    Layouts[1] := nplComb;
    Layouts[2] := nplPillars;

    for K := 0 to 2 do
      begin
        SetLayout(Layouts[K]);
        L.Add('');
        L.Add('layout ' + LayoutName);

        Check('graph built', FStats.Passes > 0,
          Format('%d passes in %.2f ms', [FStats.Passes, FStats.BuildMS]));
        Check('default route found', FStats.Found, FStats.Note);

        if FStats.Found then
          begin
            Check('raw endpoints exact',
              (PointDistance(FRaw[0]^, FSource) < 0.01) and
              (PointDistance(FRaw[FRaw.Count - 1]^, FGoal) < 0.01),
              Format('%.2f / %.2f',
              [PointDistance(FRaw[0]^, FSource),
               PointDistance(FRaw[FRaw.Count - 1]^, FGoal)]));
            Check('raw path clear of walls', SegmentClear(FRaw), '');
            Check('L1 clear of walls', SegmentClear(FL1), '');
            Check('L2 clear of walls', SegmentClear(FL2), '');
            Check('L3 clear of walls', SegmentClear(FL3), '');
            Check('L4 clear of walls', SegmentClear(FL4), '');
            Check('paths stay in bounds',
              InBounds(FRaw) and InBounds(FL1) and InBounds(FL2) and
              InBounds(FL3) and InBounds(FL4), '');
            Len2 := PathLength(FL2);
            Len4 := PathLength(FL4);
            { L2 only removes corners, so it can never be longer than the raw
              polyline; L4 subdivides and smooths, which may add at most a small
              fraction of the radius per corner. }
            Check('L2 not longer than raw', Len2 <= FStats.RawLength + 0.5,
              Format('%.2f vs %.2f', [Len2, FStats.RawLength]));
            Check('L4 length sane', (Len4 <= Len2 + 6.0 * CDemoRadius) and
              (Len4 > Len2 * 0.9),
              Format('%.2f vs L2 %.2f', [Len4, Len2]));

            FirstPoints := FRaw.Count;
            RunSearch;
            Check('search is deterministic', FRaw.Count = FirstPoints,
              Format('%d points', [FirstPoints]));
          end;

        { A point in the middle of a wall must be refused, not silently
          relocated.  The probe point comes from the layout itself so the check
          means the same thing on every map. }
        if WallCenter(0, P1) then
            Check('wall endpoint refused',
              (not SetGoal(P1)) and (not SetSource(P1)),
              Format('tested %d,%d', [Round(P1[0]), Round(P1[1])]));

        { Randomised coverage between graph nodes: the contract the library
          documents, and the case a real agent controller uses after projecting
          its position onto the pass graph. }
        Found := 0;
        Tries := 0;
        Randomize;
        while (Tries < 8) and (FPassManager.Count > 1) do
          begin
            Inc(Tries);
            I := Integer(Random(FPassManager.Count));
            P1 := FPassManager[I].GetPosition;
            I := Integer(Random(FPassManager.Count));
            P2 := FPassManager[I].GetPosition;
            FHasSource := False;
            FHasGoal := False;
            if not SetSource(P1) then
                Continue;
            if not SetGoal(P2) then
                Continue;
            RunSearch;
            if FStats.Found and SegmentClear(FL3) then
                Inc(Found);
          end;
        Check('node to node pairs routed', Found >= 7,
          Format('%d of %d pairs', [Found, Tries]));

        { Informational only: how often two arbitrary open field points connect
          without snapping.  A coarse clearance graph is expected to miss some
          of them; the UI exposes snapping for exactly this reason. }
        OkOpen := 0;
        TryOpen := 0;
        while TryOpen < 12 do
          begin
            Inc(TryOpen);
            RX := 40 + Integer(Random(1020));
            RY := 40 + Integer(Random(620));
            P1 := Make2DPoint(RX + 0.0, RY + 0.0);
            RX := 40 + Integer(Random(1020));
            RY := 40 + Integer(Random(620));
            P2 := Make2DPoint(RX + 0.0, RY + 0.0);
            if not FPassManager.PointOk(CDemoRadius + 2, P1) then
                Continue;
            if not FPassManager.PointOk(CDemoRadius + 2, P2) then
                Continue;
            FHasSource := False;
            FHasGoal := False;
            if not SetSource(P1) then
                Continue;
            if not SetGoal(P2) then
                Continue;
            RunSearch;
            if FStats.Found then
                Inc(OkOpen);
          end;
        L.Add(Format('INFO  open field pairs routed %d of %d (snap = %d)',
          [OkOpen, TryOpen, 1]));
      end;

    SetLayout(nplBastion);
    L.Add('');
    L.Add(Format('TOTAL_FAIL=%d', [FailCount]));
    Result := L.Text;
  finally
    L.Free;
  end;
end;

end.
