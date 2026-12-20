unit _402_Nav_FlowField_Logic;

{
  Nav demo 402 - one shared distance field for a whole group.

  The demo answers a different question from demo 401.  Instead of "what is the
  path of this one agent", it builds a uniform walkability grid over the scene,
  floods a single multi-source Dijkstra from a set of group destinations, and
  then every cell stores a direction to walk.  Six streamlines trace that field
  back to the destinations, which is the visual proof that one build serves
  every agent and that no two agents can disagree about which side of an
  obstacle is shorter.

  What TNavFlowField needs from its caller, and what this unit therefore does:
    * a TPolyPassManager whose node list is already built (Build refuses an
      empty graph, because the grid is sampled through the same clearance API
      that the graph uses);
    * a radius, which becomes the body clearance of a walkable cell;
    * a cell size: coarser is faster, finer follows narrow corridors.

  The "sealed" layout exists on purpose.  It puts a closed room in the map: those
  cells are walkable but carry an infinite distance, and the demo paints them as
  "no route" instead of hiding them.  That difference is the honest part of a
  flow field, and the self test asserts it.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, DateUtils,
  Z.Core, Z.Geometry2D, GW.MemoryRaster, GW.DrawEngine,
  GW.Nav.Polygon, GW.Nav.Pass, GW.Nav.FlowField;

const
  CFlowWorldW = 1100;
  CFlowWorldH = 700;
  CFlowRadius = 9;

type
  TNavFlowLayout = (nflBastion, nflComb, nflSealed);

  TNavFlowStats = record
    Cols, Rows, Cells: Integer;
    WalkableCells, NoRouteCells, ReachableCells: Integer;
    GoalCount, GoalCellCount: Integer;
    BuildMS, FlowMS, TraceMS: Double;
    MaxDistance: Double;
    StreamsTraced, StreamsCompleted: Integer;
    GridOK: Boolean;
    FlowOK: Boolean;
    ReachOK: Boolean;
    Info: string;
  end;

  TNavFlowDrawOptions = record
    ShowHeat: Boolean;
    ShowArrows: Boolean;
    ShowStreams: Boolean;
    ShowNoRoute: Boolean;
    ShowWalls: Boolean;
    ShowLegend: Boolean;
  end;

  TNavFlowDemo = class
  private
    FPoly: TPolyManager;
    FBios: TNavBioManager;
    FPassManager: TPolyPassManager;
    FField: TNavFlowField;
    FWalls: array of TRectV2;
    FLayout: TNavFlowLayout;
    FGoalCenter: TVec2;
    FGoals: array of TVec2;
    FStarts: array of TVec2;
    FStreams: array of TV2L;
    FCellSize: TGeoFloat;
    FStats: TNavFlowStats;
    FShowNoRoute: Boolean;
    FScale, FOffX, FOffY: Double;
    FViewW, FViewH: Integer;

    procedure AddWall(X1, Y1, X2, Y2: TGeoFloat);
    procedure BuildBastion;
    procedure BuildComb;
    procedure BuildSealed;
    function GetLayoutName: string;
    procedure BuildGoals;
    function CountDistinctGoalCells: Integer;
    procedure TraceStreams;
    procedure DrawHeat(D: TDrawEngine);
    procedure DrawArrows(D: TDrawEngine);
    procedure DrawStreams(D: TDrawEngine);
    procedure DrawWalls(D: TDrawEngine);
    procedure DrawGoals(D: TDrawEngine);
    procedure DrawLegend(D: TDrawEngine);
    procedure DrawHud(D: TDrawEngine);
    function DistanceColor(T: Double): TDEColor;
  public
    constructor Create;
    destructor Destroy; override;

    procedure SetLayout(L: TNavFlowLayout);
    procedure SetCellSize(ASize: TGeoFloat);
    { Recreate the grid and the field at the current cell size. }
    procedure RebuildField;
    { Put the group destinations at P and rebuild the flow. }
    procedure SetGoalAt(const P: TVec2);
    { Diagnostic: which cells can reach any of a handful of probe points. }
    procedure FloodFromProbes;

    procedure UpdateView(W, H: Integer);
    function ToScreen(const P: TVec2): TVec2;
    function ToWorld(const P: TVec2): TVec2;
    procedure Draw(Dst: TMRaster; W, H: Integer;
      const Opt: TNavFlowDrawOptions);
    function SelfTest: string;

    property Stats: TNavFlowStats read FStats;
    property Layout: TNavFlowLayout read FLayout;
    property LayoutName: string read GetLayoutName;
    property CellSize: TGeoFloat read FCellSize;
    property Field: TNavFlowField read FField;
    property GoalCenter: TVec2 read FGoalCenter;
  end;

implementation

const
  C_BG: TDEColor = (0.028, 0.043, 0.062, 1.0);
  C_GRID: TDEColor = (0.075, 0.118, 0.157, 1.0);
  C_FRAME: TDEColor = (0.30, 0.42, 0.52, 1.0);
  C_WALL_FILL: TDEColor = (0.10, 0.15, 0.20, 1.0);
  C_WALL_EDGE: TDEColor = (0.847, 0.635, 0.290, 1.0);
  C_NOROUTE: TDEColor = (0.16, 0.17, 0.19, 1.0);
  C_ARROW: TDEColor = (0.85, 0.92, 1.0, 0.55);
  { Ink for arrows that land on a bright heat cell.  The ramp tops out at
    amber, and pale ink on amber is unreadable, so the arrow colour flips to
    this near black above the brightness threshold. }
  C_ARROW_DARK: TDEColor = (0.04, 0.06, 0.09, 0.85);
  C_STREAM: TDEColor = (1.0, 0.35, 0.62, 1.0);
  C_GOAL: TDEColor = (0.35, 1.0, 0.45, 1.0);
  C_TEXT: TDEColor = (1.0, 1.0, 1.0, 1.0);
  C_TEXT_DIM: TDEColor = (0.76, 0.84, 0.90, 1.0);

constructor TNavFlowDemo.Create;
begin
  inherited Create;
  FPoly := TPolyManager.Create;
  FBios := TNavBioManager.Create;
  FPassManager := nil;
  FField := nil;
  FCellSize := 18;
  FLayout := nflBastion;
  FGoalCenter := Make2DPoint(1040, 360);
  FScale := 1;
  FViewW := 800;
  FViewH := 600;
  FillChar(FStats, SizeOf(FStats), 0);
  SetLayout(nflBastion);
end;

destructor TNavFlowDemo.Destroy;
var
  I: Integer;
begin
  for I := 0 to Length(FStreams) - 1 do
      DisposeObject(FStreams[I]);
  SetLength(FStreams, 0);
  if FField <> nil then
      DisposeObject(FField);
  if FPassManager <> nil then
      DisposeObject(FPassManager);
  DisposeObject(FBios);
  DisposeObject(FPoly);
  inherited Destroy;
end;

function TNavFlowDemo.GetLayoutName: string;
begin
  case FLayout of
    nflBastion: Result := 'Bastion';
    nflComb: Result := 'Comb corridor';
    nflSealed: Result := 'Sealed room';
  else
    Result := '?';
  end;
end;

procedure TNavFlowDemo.AddWall(X1, Y1, X2, Y2: TGeoFloat);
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
  N := Length(FWalls);
  SetLength(FWalls, N + 1);
  R[0] := Make2DPoint(X1, Y1);
  R[1] := Make2DPoint(X2, Y2);
  FWalls[N] := R;
end;

procedure TNavFlowDemo.BuildBastion;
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

procedure TNavFlowDemo.BuildComb;
var
  I: Integer;
  X: TGeoFloat;
begin
  for I := 0 to 4 do
    begin
      X := 180 + I * 170;
      if Odd(I) then
          AddWall(X, 0, X + 20, 545)
      else
          AddWall(X, 155, X + 20, 700);
    end;
  AddWall(430, 300, 470, 340);
  AddWall(760, 380, 800, 420);
end;

procedure TNavFlowDemo.BuildSealed;
begin
  { A closed 180 x 180 room: four walls, no door.  Cells inside are walkable
    and still carry an infinite distance, which is exactly what the picture has
    to show instead of pretending the room is reachable. }
  AddWall(180, 400, 380, 418);
  AddWall(180, 582, 380, 600);
  AddWall(180, 400, 198, 600);
  AddWall(362, 400, 380, 600);
  AddWall(560, 120, 740, 138);
  AddWall(560, 120, 578, 320);
  AddWall(560, 520, 578, 700);
  AddWall(700, 520, 1000, 538);
  AddWall(700, 220, 718, 420);
end;

procedure TNavFlowDemo.SetLayout(L: TNavFlowLayout);
var
  Scene: TV2L;
begin
  FLayout := L;
  if FField <> nil then
    begin
      DisposeObject(FField);
      FField := nil;
    end;
  if FPassManager <> nil then
    begin
      DisposeObject(FPassManager);
      FPassManager := nil;
    end;
  DisposeObject(FPoly);
  FPoly := TPolyManager.Create;
  SetLength(FWalls, 0);

  Scene := TV2L.Create;
  try
    Scene.Add(Make2DPoint(0, 0));
    Scene.Add(Make2DPoint(CFlowWorldW, 0));
    Scene.Add(Make2DPoint(CFlowWorldW, CFlowWorldH));
    Scene.Add(Make2DPoint(0, CFlowWorldH));
    FPoly.Scene.Rebuild(Scene, True);
  finally
    DisposeObject(Scene);
  end;

  case FLayout of
    nflBastion: BuildBastion;
    nflComb: BuildComb;
    nflSealed: BuildSealed;
  end;

  FPassManager := TPolyPassManager.Create(FPoly, FBios, CFlowRadius);
  FPassManager.Rebuild;

  case FLayout of
    nflBastion: FGoalCenter := Make2DPoint(1040, 360);
    nflComb: FGoalCenter := Make2DPoint(1040, 620);
    nflSealed: FGoalCenter := Make2DPoint(1000, 640);
  end;
  RebuildField;
end;

procedure TNavFlowDemo.SetCellSize(ASize: TGeoFloat);
begin
  FCellSize := Max(8, ASize);
  RebuildField;
end;

procedure TNavFlowDemo.BuildGoals;
const
  { A 3 x 3 slot block, the same shape a small formation would occupy.  Multi
    source goals are what make this a group field rather than a single path. }
  Offsets: array[0..8, 0..1] of Integer =
    ((-26, -26), (0, -26), (26, -26),
     (-26, 0), (0, 0), (26, 0),
     (-26, 26), (0, 26), (26, 26));
var
  I: Integer;
  P: TVec2;
begin
  SetLength(FGoals, 0);
  for I := 0 to 8 do
    begin
      P := Make2DPoint(FGoalCenter[0] + Offsets[I][0],
        FGoalCenter[1] + Offsets[I][1]);
      if (FField <> nil) and (not FField.PointWalkable(P)) then
        begin
          if not FField.NearestWalkablePoint(P, P) then
              Continue;
        end;
      SetLength(FGoals, Length(FGoals) + 1);
      FGoals[Length(FGoals) - 1] := P;
    end;
end;

procedure TNavFlowDemo.TraceStreams;
const
  { Six probes spread across the map.  They are fixed so two runs can be
    compared; a random probe would make the picture unrepeatable. }
  Probes: array[0..5, 0..1] of Integer =
    ((40, 40), (520, 40), (40, 340), (1060, 40), (520, 660), (1060, 660));
var
  I, J: Integer;
  P: TVec2;
  Path: TV2L;
  T0: TDateTime;
  Done: Integer;
begin
  for I := 0 to Length(FStreams) - 1 do
      DisposeObject(FStreams[I]);
  SetLength(FStreams, 0);
  Done := 0;

  T0 := Now;
  if FField <> nil then
    for I := 0 to 5 do
      begin
        P := Make2DPoint(Probes[I][0], Probes[I][1]);
        Path := TV2L.Create;
        if FField.TracePath(P, 4000, Path) then
            Inc(Done);
        if Path.Count >= 2 then
          begin
            J := Length(FStreams);
            SetLength(FStreams, J + 1);
            FStreams[J] := Path;
          end
        else
            DisposeObject(Path);
      end;
  FStats.TraceMS := MilliSecondsBetween(Now, T0) * 1.0;
  FStats.StreamsTraced := Length(FStreams);
  FStats.StreamsCompleted := Done;
end;

procedure TNavFlowDemo.RebuildField;
var
  T0: TDateTime;
  I, J, Walkable, NoRoute: Integer;
  Bounds: TRectV2;
begin
  if FField <> nil then
      DisposeObject(FField);
  FField := TNavFlowField.Create;

  FillChar(FStats, SizeOf(FStats), 0);
  Bounds[0] := Make2DPoint(0, 0);
  Bounds[1] := Make2DPoint(CFlowWorldW, CFlowWorldH);

  T0 := Now;
  FStats.GridOK := FField.Build(FPassManager, CFlowRadius, nil, Bounds,
    FCellSize);
  FStats.BuildMS := MilliSecondsBetween(Now, T0) * 1.0;
  FStats.Cols := FField.Cols;
  FStats.Rows := FField.Rows;
  FStats.Cells := FField.Cols * FField.Rows;
  FStats.Info := FField.BuildInfo;

  if not FStats.GridOK then
    begin
      TraceStreams;
      Exit;
    end;

  { Goals are projected onto walkable cells, so they can only be resolved after
    the grid exists; the flood then runs from those cells. }
  BuildGoals;

  T0 := Now;
  FStats.FlowOK := FField.BuildFlow(FGoals);
  FStats.FlowMS := MilliSecondsBetween(Now, T0) * 1.0;
  FStats.MaxDistance := FField.MaxFiniteDistance;

  Walkable := 0;
  NoRoute := 0;
  for J := 0 to FStats.Rows - 1 do
    for I := 0 to FStats.Cols - 1 do
      if FField.CellWalkable(I, J) then
        begin
          Inc(Walkable);
          if FField.CellDistance(I, J) >= 1.0E29 then
              Inc(NoRoute);
        end;
  FStats.WalkableCells := Walkable;
  FStats.NoRouteCells := NoRoute;

  { Goal bookkeeping: the field snaps every destination to a cell centre, so a
    3x3 block can collapse onto fewer cells than it has slots.  Showing both
    numbers keeps the picture honest about what the field actually routes to. }
  FStats.GoalCount := Length(FGoals);
  FStats.GoalCellCount := CountDistinctGoalCells;

  TraceStreams;

  { Reachability belongs to the statistics panel, so it is refreshed together
    with the field.  Without this the panel showed a blank "reachable -" after
    every layout or cell size change until the flood button was pressed again,
    which reads like a broken demo rather than a deliberate probe. }
  FloodFromProbes;
end;

function TNavFlowDemo.CountDistinctGoalCells: Integer;
var
  I, J, Used: Integer;
  Q: TVec2;
  Seen: array of TVec2;
  Duplicate: Boolean;
begin
  Result := 0;
  SetLength(Seen, 0);
  if FField = nil then
      Exit;
  for I := 0 to Length(FGoals) - 1 do
    begin
      if not FField.NearestWalkablePoint(FGoals[I], Q) then
          Continue;
      Duplicate := False;
      for J := 0 to Length(Seen) - 1 do
        if PointDistance(Seen[J], Q) < 0.01 then
          begin
            Duplicate := True;
            Break;
          end;
      if not Duplicate then
        begin
          Used := Length(Seen);
          SetLength(Seen, Used + 1);
          Seen[Used] := Q;
          Inc(Result);
        end;
    end;
end;

procedure TNavFlowDemo.SetGoalAt(const P: TVec2);
var
  Q: TVec2;
begin
  if (FField = nil) or (not FStats.FlowOK) then
      Exit;
  Q := P;
  if not FField.PointWalkable(Q) then
      if not FField.NearestWalkablePoint(Q, Q) then
          Exit;
  FGoalCenter := Q;
  BuildGoals;
  RebuildField;
end;

procedure TNavFlowDemo.FloodFromProbes;
var
  I: Integer;
  Probes: array of TVec2;
  ProbePts: array[0..5, 0..1] of Integer;
begin
  if (FField = nil) or (not FStats.FlowOK) then
      Exit;
  ProbePts[0][0] := 40;  ProbePts[0][1] := 40;
  ProbePts[1][0] := 520; ProbePts[1][1] := 40;
  ProbePts[2][0] := 40;  ProbePts[2][1] := 340;
  ProbePts[3][0] := 1060; ProbePts[3][1] := 40;
  ProbePts[4][0] := 520; ProbePts[4][1] := 660;
  ProbePts[5][0] := 1060; ProbePts[5][1] := 660;
  SetLength(Probes, 6);
  for I := 0 to 5 do
      Probes[I] := Make2DPoint(ProbePts[I][0], ProbePts[I][1]);
  FStats.ReachOK := FField.BuildReachability(Probes);
  FStats.ReachableCells := 0;
  for I := 0 to FStats.Cells - 1 do
    if FField.CellReachable(I mod FField.Cols, I div FField.Cols) then
        Inc(FStats.ReachableCells);
end;

procedure TNavFlowDemo.UpdateView(W, H: Integer);
var
  LegendH, AvailH, S: Double;
begin
  FViewW := Max(1, W);
  FViewH := Max(1, H);
  LegendH := 58;
  AvailH := FViewH - LegendH - 16;
  if AvailH < 40 then
      AvailH := FViewH;
  S := Min((FViewW - 24) / CFlowWorldW, AvailH / CFlowWorldH);
  if S <= 0.02 then
      S := 0.02;
  FScale := S;
  FOffX := (FViewW - CFlowWorldW * S) * 0.5;
  FOffY := 8 + (AvailH - CFlowWorldH * S) * 0.5;
  if FOffY < 8 then
      FOffY := 8;
end;

function TNavFlowDemo.ToScreen(const P: TVec2): TVec2;
begin
  Result := Make2DPoint(FOffX + P[0] * FScale, FOffY + P[1] * FScale);
end;

function TNavFlowDemo.ToWorld(const P: TVec2): TVec2;
begin
  if FScale <= 0.0001 then
      Exit(NULLPoint);
  Result := Make2DPoint((P[0] - FOffX) / FScale, (P[1] - FOffY) / FScale);
end;

function TNavFlowDemo.DistanceColor(T: Double): TDEColor;
const
  { Five stops: dark indigo at the destination, blue, magenta, warm red, amber.
    Two rules shaped this ramp.  Luminance rises monotonically from stop to
    stop, so the distances still read in greyscale and for colour blind
    viewers.  The bright end stops at amber instead of running on to white, so
    the white stream lines never disappear into a pale cell. }
  Stop: array[0..4, 0..2] of Double = (
    (0.09, 0.11, 0.26),
    (0.24, 0.24, 0.55),
    (0.48, 0.24, 0.60),
    (0.80, 0.36, 0.38),
    (0.96, 0.72, 0.28));
var
  U, F: Double;
  I: Integer;
begin
  U := EnsureRange(T, 0, 1) * 4;
  I := Trunc(U);
  if I > 3 then
      I := 3;
  F := U - I;
  Result := DEColor(Stop[I, 0] + (Stop[I + 1, 0] - Stop[I, 0]) * F,
    Stop[I, 1] + (Stop[I + 1, 1] - Stop[I, 1]) * F,
    Stop[I, 2] + (Stop[I + 1, 2] - Stop[I, 2]) * F, 0.92);
end;



procedure TNavFlowDemo.DrawHeat(D: TDrawEngine);
var
  X, Y, Dist: Integer;
  T: Double;
  A, B, W0, W1: TVec2;
  R: TRectV2;
  MaxD: Double;
begin
  if (FField = nil) or (not FStats.FlowOK) then
      Exit;
  MaxD := FField.MaxFiniteDistance;
  if MaxD <= 0 then
      MaxD := 1;
  { The grid is a ceil() of the world size, so its last column and row stick out
    by up to one cell.  Clamping to the world rectangle keeps the picture inside
    the frame instead of painting over the page margin. }
  W0 := ToScreen(Make2DPoint(0, 0));
  W1 := ToScreen(Make2DPoint(CFlowWorldW, CFlowWorldH));
  for Y := 0 to FField.Rows - 1 do
    for X := 0 to FField.Cols - 1 do
      begin
        if not FField.CellWalkable(X, Y) then
            Continue;
        A := ToScreen(Make2DPoint(FField.MinX + X * FField.CellSize,
          FField.MinY + Y * FField.CellSize));
        B := ToScreen(Make2DPoint(FField.MinX + (X + 1) * FField.CellSize,
          FField.MinY + (Y + 1) * FField.CellSize));
        R := RectV2(Max(A[0], W0[0]), Max(A[1], W0[1]),
          Min(B[0] + 0.6, W1[0]), Min(B[1] + 0.6, W1[1]));
        if (R[1][0] - R[0][0] < 0.4) or (R[1][1] - R[0][1] < 0.4) then
            Continue;
        T := FField.CellDistance(X, Y);
        if T >= 1.0E29 then
          begin
            if FShowNoRoute then
                D.FillBox(R, C_NOROUTE);
          end
        else
          begin
            Dist := 0;
            { Colour by distance even when a reachability flood was requested
              and this cell fell outside it: the tint is added on top instead. }
            D.FillBox(R, DistanceColor(T / MaxD));
            if FStats.ReachOK and (not FField.CellReachable(X, Y)) then
                D.FillBox(R, DEColor(0, 0, 0, 0.55));
          end;
      end;
end;

function ArrowInk(T: Double): TDEColor;
begin
  if T >= 0.62 then
      Result := C_ARROW_DARK
  else
      Result := C_ARROW;
end;

procedure TNavFlowDemo.DrawArrows(D: TDrawEngine);
var
  X, Y, K: Integer;
  Dir, A, B, C: TVec2;
  Step: Integer;
  MaxD, T: Double;
  Ink: TDEColor;
begin
  if (FField = nil) or (not FStats.FlowOK) then
      Exit;
  MaxD := FField.MaxFiniteDistance;
  if MaxD <= 0 then
      MaxD := 1;
  Step := Max(1, Round(FField.CellSize / 18));
  Y := 0;
  while Y < FField.Rows do
    begin
      X := 0;
      while X < FField.Cols do
        begin
          if FField.CellWalkable(X, Y) and
            (FField.CellDistance(X, Y) < 1.0E29) and
            (not FField.CellIsGoal(X, Y)) then
            begin
              Dir := Make2DPoint(FField.CellFlowX(X, Y), FField.CellFlowY(X, Y));
              if (Abs(Dir[0]) + Abs(Dir[1]) > 0.01) then
                begin
                  T := FField.CellDistance(X, Y) / MaxD;
                  Ink := ArrowInk(T);
                  { 11 world units long, so the arrow still reads at the coarse
                    cell sizes where a whole cell is only 5 px on screen. }
                  A := ToScreen(FField.CellCenterAt(X, Y));
                  B := Make2DPoint(A[0] + Dir[0] * 11 * FScale,
                    A[1] + Dir[1] * 11 * FScale);
                  D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), Ink, 1.0);
                  { A short second stroke makes the arrow head without a
                    polygon call per cell. }
                  for K := -1 to 1 do
                      if K <> 0 then
                        begin
                          C := Make2DPoint(B[0] - Dir[0] * 4 * FScale +
                            Dir[1] * 2.6 * K * FScale,
                            B[1] - Dir[1] * 4 * FScale -
                            Dir[0] * 2.6 * K * FScale);
                          D.DrawLine(Vec2(B[0], B[1]), Vec2(C[0], C[1]),
                            Ink, 1.0);
                        end;
                end;
            end;
          Inc(X, Step);
        end;
      Inc(Y, Step);
    end;
end;

procedure TNavFlowDemo.DrawStreams(D: TDrawEngine);
var
  I, J: Integer;
  A, B: TVec2;
begin
  for I := 0 to Length(FStreams) - 1 do
    begin
      for J := 0 to FStreams[I].Count - 2 do
        begin
          A := ToScreen(FStreams[I][J]^);
          B := ToScreen(FStreams[I][J + 1]^);
          D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_STREAM, 1.8);
        end;
      if FStreams[I].Count > 0 then
        begin
          A := ToScreen(FStreams[I][0]^);
          D.FillEllipse(Vec2(A[0], A[1]), 3.2, C_STREAM);
        end;
    end;
end;

procedure TNavFlowDemo.DrawWalls(D: TDrawEngine);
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

procedure TNavFlowDemo.DrawGoals(D: TDrawEngine);
var
  I: Integer;
  A: TVec2;
begin
  for I := 0 to Length(FGoals) - 1 do
    begin
      A := ToScreen(FGoals[I]);
      D.FillEllipse(Vec2(A[0], A[1]), 4.0, C_GOAL);
    end;
  if Length(FGoals) > 0 then
    begin
      A := ToScreen(FGoalCenter);
      D.DrawEllipse(Vec2(A[0], A[1]), 22, C_GOAL);
    end;
end;

procedure TNavFlowDemo.DrawLegend(D: TDrawEngine);
var
  Y, X: Double;
  R: TRectV2;
  I: Integer;
  C: TDEColor;
begin
  Y := FViewH - 46;
  R := RectV2(10, Y - 6, Min(FViewW - 10, 1010), Y + 36);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.86));

  { Ramp swatch: 24 small blocks from cold to warm. }
  X := 22;
  for I := 0 to 23 do
    begin
      C := DistanceColor(I / 23);
      D.FillBox(RectV2(X + I * 6, Y, X + I * 6 + 6, Y + 14), C);
    end;
  D.DrawText('distance to goal', 11, RectV2(X + 150, Y - 2, X + 300, Y + 18),
    C_TEXT_DIM, False);

  X := 340;
  D.DrawLine(Vec2(X, Y + 7), Vec2(X + 24, Y + 7), C_STREAM, 2.0);
  D.DrawText('streamline', 11, RectV2(X + 30, Y - 2, X + 140, Y + 18),
    C_TEXT, False);
  X := 470;
  D.FillEllipse(Vec2(X + 6, Y + 7), 4.0, C_GOAL);
  D.DrawText('goal cells', 11, RectV2(X + 18, Y - 2, X + 140, Y + 18),
    C_TEXT, False);
  X := 590;
  D.FillBox(RectV2(X, Y, X + 14, Y + 14), C_NOROUTE);
  D.DrawText('walkable, no route', 11, RectV2(X + 20, Y - 2, X + 220, Y + 18),
    C_TEXT_DIM, False);
  X := 750;
  D.FillBox(RectV2(X, Y, X + 14, Y + 14), C_WALL_FILL);
  D.DrawBox(RectV2(X, Y, X + 14, Y + 14), C_WALL_EDGE, 1.0);
  D.DrawText('wall', 11, RectV2(X + 20, Y - 2, X + 100, Y + 18), C_TEXT_DIM, False);
end;

procedure TNavFlowDemo.DrawHud(D: TDrawEngine);
var
  R: TRectV2;
  Txt: string;
begin
  R := RectV2(14, 14, 500, 118);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.80));
  if FField <> nil then
      Txt := LayoutName + Format('  -  %dx%d grid at %.0f u',
        [FStats.Cols, FStats.Rows, FField.CellSize])
  else
      Txt := LayoutName;
  D.DrawText(Txt, 15, RectV2(24, 18, 490, 40), C_TEXT, False);
  if FStats.FlowOK then
      Txt := Format('walkable %d of %d   max distance %.0f u',
        [FStats.WalkableCells, FStats.Cells, FStats.MaxDistance])
  else
      Txt := FStats.Info;
  D.DrawText(Txt, 12, RectV2(24, 44, 490, 64), C_TEXT_DIM, False);
  D.DrawText(Format('build %.1f ms   flow %.1f ms   streams %d/%d',
    [FStats.BuildMS, FStats.FlowMS, FStats.StreamsCompleted,
     FStats.StreamsTraced]), 12, RectV2(24, 66, 490, 86), C_TEXT_DIM, False);
  D.DrawText(Format('%d destinations on %d goal cells',
    [FStats.GoalCount, FStats.GoalCellCount]), 12,
    RectV2(24, 86, 490, 104), C_TEXT_DIM, False);
end;

procedure TNavFlowDemo.Draw(Dst: TMRaster; W, H: Integer;
  const Opt: TNavFlowDrawOptions);
var
  D: TDrawEngine;
  I: Integer;
  A, B: TVec2;
begin
  if Dst = nil then
      Exit;
  UpdateView(W, H);
  FShowNoRoute := Opt.ShowNoRoute;
  D := TDrawEngine.Create;
  try
    D.ViewOptions := [];
    Dst.SetSize(Max(2, W), Max(2, H), RColor(7, 11, 16));
    D.Rasterization.SetWorkMemory(Dst);
    D.SetSize;
    D.ViewOptions := [];
    D.FillBox(D.ScreenRect, C_BG);

    if Opt.ShowHeat then
        DrawHeat(D);
    if Opt.ShowArrows then
        DrawArrows(D);
    if Opt.ShowStreams then
        DrawStreams(D);
    if Opt.ShowWalls then
        DrawWalls(D);
    DrawGoals(D);

    A := ToScreen(Make2DPoint(0, 0));
    B := ToScreen(Make2DPoint(CFlowWorldW, CFlowWorldH));
    D.DrawBox(RectV2(A[0], A[1], B[0], B[1]), C_FRAME, 1.0);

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

function TNavFlowDemo.SelfTest: string;
var
  L: TStringList;
  FailCount: Integer;
  { Colour ramp sampling state, declared here because nested functions below
    share this single var block. }
  RampT, RampCellLum, RampInkLum, RampPrevLum, RampWorst: Double;
  RampCell, RampInk: TDEColor;
  RampMono, RampOK: Boolean;
  RampI: Integer;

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

  { Distance must not increase while a streamline walks toward the goal: a
    single uphill step means the field has a local trap. }
  function StreamMonotonic(P: TV2L; out BadSteps: Integer;
    out MaxClimb: Double): Boolean;
  var
    J: Integer;
    D1, D2: Double;
    OK1, OK2: Boolean;
  begin
    Result := True;
    BadSteps := 0;
    MaxClimb := 0;
    for J := 0 to P.Count - 1 do
      begin
        OK1 := FField.DistanceAt(P[J]^, D1);
        if J + 1 < P.Count then
          begin
            OK2 := FField.DistanceAt(P[J + 1]^, D2);
            if OK1 and OK2 then
              if D2 > D1 + FField.CellSize * 1.5 then
                begin
                  Inc(BadSteps);
                  Result := False;
                  if D2 - D1 > MaxClimb then
                      MaxClimb := D2 - D1;
                end;
          end;
      end;
  end;

var
  Layouts: array[0..2] of TNavFlowLayout;
  K, I, BadSteps, TotalUphill: Integer;
  MaxClimb, WorstClimb: Double;
  D: Double;
  Dir, DirX2: TVec2;
  DirX, DirY: Single;
  DirOK: Boolean;  P, Q: TVec2;
  GoalCells, NoRoute, Walkable: Integer;
begin
  L := TStringList.Create;
  try
    FailCount := 0;
    TotalUphill := 0;
    WorstClimb := 0;
    L.Add('Nav demo 402 - FlowField self test');
    L.Add(Format('world=%dx%d radius=%d cell=%.0f',
      [CFlowWorldW, CFlowWorldH, CFlowRadius, FCellSize]));

    Layouts[0] := nflBastion;
    Layouts[1] := nflComb;
    Layouts[2] := nflSealed;

    for K := 0 to 2 do
      begin
        SetLayout(Layouts[K]);
        L.Add('');
        L.Add('layout ' + LayoutName + Format(' (%dx%d cells)',
          [FStats.Cols, FStats.Rows]));

        Check('grid built', FStats.GridOK and (FStats.Cells > 100),
          FStats.Info);
        Check('walkable fraction sane',
          (FStats.WalkableCells > FStats.Cells * 0.30) and
          (FStats.WalkableCells < FStats.Cells * 0.99),
          Format('%d of %d cells', [FStats.WalkableCells, FStats.Cells]));
        Check('flow built', FStats.FlowOK and (FStats.MaxDistance > 100),
          Format('max distance %.0f u', [FStats.MaxDistance]));

        { Every destination must resolve to a zero distance cell after the snap
          to a cell centre; a non-zero value would mean the flood started
          somewhere other than where the marker is drawn. }
        GoalCells := 0;
        for I := 0 to Length(FGoals) - 1 do
          begin
            P := FGoals[I];
            if FField.NearestWalkablePoint(P, Q) then
              if FField.DistanceAt(Q, D) then
                if D < 1.0E-6 then
                    Inc(GoalCells);
          end;
        Check('goal cells at distance zero', GoalCells = Length(FGoals),
          Format('%d of %d destinations on %d cells',
            [GoalCells, Length(FGoals), FStats.GoalCellCount]));

        { A point far from the goal must produce a usable direction.  The
          result is stored first: FPC may evaluate arguments right to left, so
          formatting Dir inside the same call would print a stale vector. }
        P := Make2DPoint(60, 60);
        DirOK := FField.FlowAt(P, Dir);
        DirX := Dir[0];
        DirY := Dir[1];
        Check('flow direction available', DirOK,
          Format('dir %.2f , %.2f', [DirX, DirY]));

        Check('streamlines reach the goal',
          (FStats.StreamsTraced >= 5) and
          (FStats.StreamsCompleted >= FStats.StreamsTraced - 1),
          Format('%d of %d completed', [FStats.StreamsCompleted,
           FStats.StreamsTraced]));

        BadSteps := 0;
        MaxClimb := 0;
        for I := 0 to Length(FStreams) - 1 do
          begin
            BadSteps := 0;
            MaxClimb := 0;
            if not StreamMonotonic(FStreams[I], BadSteps, MaxClimb) then
                Inc(TotalUphill, BadSteps);
            if MaxClimb > WorstClimb then
                WorstClimb := MaxClimb;
          end;
        Check('streamlines never climb', TotalUphill = 0,
          Format('%d uphill steps, worst +%.1f u', [TotalUphill, WorstClimb]));

        { Reachability flood must report a plausible subset. }
        FloodFromProbes;
        Check('reachability flood', FStats.ReachOK and
          (FStats.ReachableCells > 0) and
          (FStats.ReachableCells <= FStats.WalkableCells),
          Format('%d of %d walkable', [FStats.ReachableCells,
           FStats.WalkableCells]));

        if FLayout = nflSealed then
          begin
            NoRoute := FStats.NoRouteCells;
            Check('sealed room is unreachable', NoRoute > 20,
              Format('%d walkable cells without a route', [NoRoute]));
          end
        else
            Check('no phantom unreachable region', FStats.NoRouteCells = 0,
              Format('%d cells without a route', [FStats.NoRouteCells]));

        { Determinism: the same inputs must produce the same grid. }
        Walkable := FStats.WalkableCells;
        RebuildField;
        Check('rebuild is deterministic', FStats.WalkableCells = Walkable,
          Format('%d cells', [Walkable]));
      end;

    { Cell size sweep: the grid must stay coherent when it gets coarser. }
    SetLayout(nflBastion);
    L.Add('');
    L.Add('cell size sweep');
    for I := 0 to 2 do
      begin
        case I of
          0: SetCellSize(12);
          1: SetCellSize(18);
          else
            SetCellSize(26);
        end;
        P := Make2DPoint(60, 640);
        Q := Make2DPoint(1040, 360);
        { Stored before formatting: FPC may evaluate the detail string first,
          which would print the distance of the previous iteration. }
        DirOK := FField.DistanceAt(P, D);
        Check(Format('cell %.0f routes from corner to goal', [FCellSize]),
          DirOK and (D > 1),
          Format('distance %.1f u, walkable %d', [D, FStats.WalkableCells]));
      end;
    SetCellSize(18);

    { Colour ramp audit.  The heat map is what a person actually reads, so the
      luminance has to rise monotonically along the ramp (no muddy mid stop) and
      the arrow ink has to keep a real luminance gap against every cell colour it
      can land on, including the amber end of the ramp. }
    L.Add('');
    L.Add('colour ramp');
    RampPrevLum := -1;
    RampWorst := 1.0;
    RampMono := True;
    for RampI := 0 to 25 do
      begin
        RampT := RampI / 25;
        RampCell := DistanceColor(RampT);
        RampCellLum := 0.2126 * RampCell[0] + 0.7152 * RampCell[1] +
          0.0722 * RampCell[2];
        RampInk := ArrowInk(RampT);
        RampInkLum := 0.2126 * RampInk[0] + 0.7152 * RampInk[1] +
          0.0722 * RampInk[2];
        if Abs(RampCellLum - RampInkLum) < RampWorst then
            RampWorst := Abs(RampCellLum - RampInkLum);
        if RampCellLum <= RampPrevLum then
            RampMono := False;
        RampPrevLum := RampCellLum;
      end;
    RampOK := RampWorst >= 0.20;
    Check('heat ramp luminance rises', RampMono, '26 samples, 0 to 1');
    Check('arrow ink readable on every cell', RampOK,
      Format('worst luminance gap %.2f', [RampWorst]));

    SetLayout(nflBastion);
    L.Add('');
    L.Add(Format('TOTAL_FAIL=%d', [FailCount]));
    Result := L.Text;
  finally
    L.Free;
  end;
end;

end.
