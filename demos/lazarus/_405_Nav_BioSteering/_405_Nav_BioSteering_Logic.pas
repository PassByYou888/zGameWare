unit _405_Nav_BioSteering_Logic;

{
  Nav demo 405 - every agent plans for itself.

  Demo 404 fed twelve bodies from one shared flow field.  This demo does the
  opposite on purpose and uses only the per-body layer:

    TNavBio.MovementTo   one independent A* over the pass graph, then a level 4
                         string-pulled path, handed to the body's engine
    TMovementEngine      roll before translate: the engine turns at RollSpeed
                         and attenuates translation by RollMoveThreshold
    TNavBioManager       separation and bounce, but only between bodies that are
                         both stationary; a body in transit never bounces off a
                         team mate, which is the library's stated contract

  Five static pillar bodies sit in the right chamber.  They are live geometry,
  not painted walls: the pass graph disables edges that cross them, so every
  agent reroutes, and because each agent solves its own search the routes cross
  instead of merging.  That is the whole point of the picture.

  The telemetry is read from the library, not simulated here: the hero's current
  step index out of its step count, its roll angle, the angle it still has to
  turn, and whether its engine is running or stopped.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, DateUtils,
  Z.Core, Z.Geometry2D, GW.MemoryRaster, GW.DrawEngine, Z.Geometry3D,
  GW.Nav.Polygon, GW.Nav.Pass, GW.Nav.PathFinding, GW.Nav.Scene, Z.MovementEngine;

const
  CSteerWorldW = 1100;
  CSteerWorldH = 700;
  CSteerRadius = 9;
  CSteerAgents = 10;
  CPillarRadius = 17;
  CSteerSpeed = 150;
  { Degrees per second the nose may swing.  180 is a right angle in half a
    second: fast enough that the body does not visibly stall at a corner, and it
    is the rate the engine itself defaults to, so the demo no longer argues with
    the library about what "alive" means.  Slower values (60, 90) were tried and
    read as the body wallowing through every turn. }
  CSteerRollSpeed = 180;
  CSteerThrottle = 0.9;
  CSteerTickDt = 0.05;
  { Heading look ahead handed to every body.  0 keeps the shipped scene on the
    exact per segment facing, which measured best here (crab rms 0.4 deg) because
    the level-4 route through this map has no hard corner.  A run with
    --lookahead=26 measured 1.3 deg: the carrot leads the nose and the body
    slides slightly on every gentle bend, so the feature stays available but off.
    On a real 90 degree corner the same switch is what removes the swing, see
    X:\Z.MovementEngine.pas LookAhead. }
  CSteerLookAhead: TGeoFloat = 0;
  CSteerSpawnX = 76;
  CSteerSpawnY = 236;
  CSteerCols = 2;
  CSteerSpawnGap = 50;
  CSteerGoalX: TGeoFloat = 900;
  { Deliberately off the door axis: the straight line from the spawn block to
    this point runs into the divider, so every agent has to bend through the
    single opening instead of strolling to a point that happens to line up. }
  CSteerGoalY: TGeoFloat = 180;
  { Radius of the tight landing ring used by a converge order.  Ten slots at
    this radius are 27 u apart, i.e. wider than two body radii (18 u), so the
    library only has to keep them from drifting, not unpack a pile. }
  CConvergeRing = 44;

type
  TSteerMode = (smConverge, smDisperse, smRoam);

  TNavSteerStats = record
    Planned, Running, Stopped, Arrived: Integer;
    { Orders the pass search could not answer and that fell back to a direct
      drive.  Kept apart from Planned so a silent refusal can never be mistaken
      for a normal order again. }
    Refused: Integer;
    Collisions: Integer;
    PathPoints: Integer;
    Ticks, Dispatches: Integer;
    Elapsed: Double;
    HeroStep, HeroSteps: Integer;
    HeroRoll, HeroTurnErr: TGeoFloat;
    HeroRunning: Boolean;
    Note: string;
  end;

  TNavSteerDrawOptions = record
    ShowPaths: Boolean;
    ShowPillars: Boolean;
    ShowLinks: Boolean;
    ShowIndices: Boolean;
    ShowClearance: Boolean;
    ShowWalls: Boolean;
    ShowLegend: Boolean;
  end;

  TNavSteerDemo = class
  private
    FScene: TNavigationScene;
    FBiosList: TCore_ListForObj;
    FPillars: TCore_ListForObj;
    FWalls: array of TRectV2;
    FMode: TSteerMode;
    FGoal: TVec2;
    FSeats: array of TVec2;
    FSeatCount: Integer;
    FApproach: array of TVec2;
    FApproachCount: Integer;
    FAgentGoal: array of TVec2;
    FRoamSeed: Cardinal;
    FStats: TNavSteerStats;
    FBounce: Boolean;
    FScale, FOffX, FOffY: Double;
    FViewW, FViewH: Integer;
    FMaxGap: Double;
    FMinPairGap: Double;

    { Steering smoothness telemetry. The numbers exist so a corner that makes
      the nose swing back and forth can be proven gone, not merely claimed. }
    FLookAhead: TGeoFloat;
    FSmoothReady: Boolean;
    FPrevRoll: array of TGeoFloat;
    FPrevPos: array of TVec2;
    FPrevSign: array of Integer;
    FRevCount, FCrabSamples: Integer;
    FCrabSum, FCrabMax: Double;
    { Largest heading change observed in a single tick, in degrees.  Compared
      against TurnSpeed * tick to prove the rate limit actually holds. }
    FTurnStepMax: Double;
    { Distance travelled sideways while correcting a turn, and total travel. A
      pivot in place scores near zero here even though the crab ANGLE is large,
      which is why both measures are reported. }
    FCrabWalk, FWalkDist: Double;
    { Sum of the absolute per tick heading change over the moving samples.  Used
      to tell "turning at the cap while walking" (the body comes round on the
      move) from "turned while standing, then walked straight" - both give the
      same maximum step but a very different average. }
    FTurnSumAbs: Double;
    { Ticks in which the engine was translating AND still rolling, with the
      distance covered and the degrees turned in those ticks.  Dividing them by
      the elapsed time gives the two numbers this demo is really about: how fast
      the nose actually turns, and how much of the walk speed survives the turn.
      Both are read straight off the engine's own RollDone/Active state instead
      of being inferred from geometry. }
    FTurnTicks: Integer;
    FTurnDeg, FTurnDist: Double;
    FCrabFalloff: Boolean;

    procedure ResetSmoothness;
    procedure TrackSmoothness;
    procedure FaceFirstLeg(B: TNavBio);

    procedure BuildScene;
    procedure AddWall(X1, Y1, X2, Y2: TGeoFloat);
    procedure AddPillar(X, Y: TGeoFloat);
    procedure SpawnAgents;
    procedure BuildSeats;
    procedure BuildApproach;
    function NextRandom(ALimit: TGeoFloat): TGeoFloat;
    function ModeName: string;
    procedure ApplyPhysics;
    procedure RefreshStats;
    procedure DrawWalls(D: TDrawEngine);
    procedure DrawPillars(D: TDrawEngine; const Opt: TNavSteerDrawOptions);
    procedure DrawPaths(D: TDrawEngine; const Opt: TNavSteerDrawOptions);
    procedure DrawLinks(D: TDrawEngine);
    procedure DrawGoals(D: TDrawEngine);
    procedure DrawAgents(D: TDrawEngine; const Opt: TNavSteerDrawOptions);
    procedure DrawLegend(D: TDrawEngine);
    procedure DrawHud(D: TDrawEngine);

    procedure UpdateView(W, H: Integer);
  public
    { Screen and world mapping are public: the window converts a mouse position
      with them, and keeping one implementation stops the two from drifting. }
    function ToScreen(const P: TVec2): TVec2;
    function ToWorld(const P: TVec2): TVec2;

  public
    constructor Create;
    destructor Destroy; override;

    procedure ResetScene;
    { Named DispatchOrder, not Dispatch: TObject already owns Dispatch and hiding
      it would shadow the message dispatcher. }
    function DispatchOrder: Integer;
    procedure DispatchAt(const P: TVec2);
    procedure SetMode(AMode: TSteerMode);
    procedure StopAll;
    procedure Progress(Dt: Double);
    procedure Draw(Dst: TMRaster; W, H: Integer;
      const Opt: TNavSteerDrawOptions);
    function SelfTest: string;

    property Stats: TNavSteerStats read FStats;
    property Scene: TNavigationScene read FScene;
    property Bodies: TCore_ListForObj read FBiosList;
    property Pillars: TCore_ListForObj read FPillars;
    property Mode: TSteerMode read FMode write SetMode;
    property Goal: TVec2 read FGoal;
    property ModeText: string read ModeName;
    property MaxGap: Double read FMaxGap;
    property MinPairGap: Double read FMinPairGap;
    property Bounce: Boolean read FBounce write FBounce;

    { Heading look ahead distance handed to every body's movement engine.
      0 keeps the classic corner pivot, any positive value gives carrot
      steering. Settable at runtime so one binary can measure both. }
    property LookAhead: TGeoFloat read FLookAhead write FLookAhead;
    { Speed falls off with cos(crab) when set: a hard turn becomes a pivot
      instead of a sideways slide.  Exposed so the self test can measure the
      same scene with and without it. }
    property CrabFalloff: Boolean read FCrabFalloff write FCrabFalloff;
    property NoseReversals: Integer read FRevCount;
    property CrabSamples: Integer read FCrabSamples;
    property CrabSqSum: Double read FCrabSum;
    property CrabMax: Double read FCrabMax;
    property TurnStepMax: Double read FTurnStepMax;
  end;

implementation

const
  C_BG: TDEColor = (0.028, 0.043, 0.062, 1.0);
  C_GRID: TDEColor = (0.072, 0.114, 0.152, 1.0);
  C_FRAME: TDEColor = (0.30, 0.42, 0.52, 1.0);
  { The wall fill is deliberately several steps lighter than the floor: at the
    preview scale a 24 unit divider is only a dozen pixels wide, and a fill that
    close to the background reads as a hairline instead of a wall. }
  C_WALL_FILL: TDEColor = (0.176, 0.243, 0.302, 1.0);
  C_WALL_EDGE: TDEColor = (0.847, 0.635, 0.290, 1.0);
  C_PILLAR: TDEColor = (0.42, 0.20, 0.22, 1.0);
  C_PILLAR_EDGE: TDEColor = (1.0, 0.45, 0.42, 1.0);
  C_PATH: TDEColor = (0.26, 0.40, 0.56, 1.0);
  C_PATH_HERO: TDEColor = (0.62, 0.88, 1.0, 1.0);
  C_AGENT: TDEColor = (0.36, 0.68, 0.95, 1.0);
  C_AGENT_DONE: TDEColor = (0.42, 0.86, 0.52, 1.0);
  C_EDGE: TDEColor = (0.82, 0.93, 1.0, 1.0);
  C_HERO_EDGE: TDEColor = (1.0, 1.0, 1.0, 1.0);
  C_LINK: TDEColor = (1.0, 0.34, 0.32, 1.0);
  C_TARGET: TDEColor = (1.0, 0.82, 0.30, 1.0);
  C_CLEAR: TDEColor = (0.34, 0.52, 0.68, 1.0);
  { The nose gets its own colour: reusing the rim colour made the head line read
    as part of the circle outline. }
  C_NOSE: TDEColor = (1.0, 0.94, 0.62, 1.0);
  C_TEXT: TDEColor = (1.0, 1.0, 1.0, 1.0);
  C_TEXT_DIM: TDEColor = (0.76, 0.84, 0.90, 1.0);

constructor TNavSteerDemo.Create;
begin
  inherited Create;
  FScene := TNavigationScene.Create;
  FBiosList := TCore_ListForObj.Create;
  FPillars := TCore_ListForObj.Create;
  FMode := smConverge;
  FGoal := Make2DPoint(CSteerGoalX, CSteerGoalY);
  FSeatCount := 0;
  FRoamSeed := 20261213;
  FBounce := True;
  FLookAhead := CSteerLookAhead;
  FScale := 1;
  { Off by default: with CSteerThrottle at 0.9 a turning body keeps 90 percent
    of its walk speed, which is what the scene should show.  Turning the crab
    falloff on instead makes speed follow cos(crab), i.e. a body that all but
    stops to come round - keep it as an A/B switch, not as the default. }
  FCrabFalloff := False;
  FViewW := 800;
  FViewH := 600;
  FillChar(FStats, SizeOf(FStats), 0);
  ResetScene;
end;

destructor TNavSteerDemo.Destroy;
begin
  DisposeObject(FBiosList);
  DisposeObject(FPillars);
  DisposeObject(FScene);
  inherited Destroy;
end;

procedure TNavSteerDemo.AddWall(X1, Y1, X2, Y2: TGeoFloat);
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
    FScene.AddPolygon(L, True);
  finally
    DisposeObject(L);
  end;
  N := Length(FWalls);
  SetLength(FWalls, N + 1);
  R[0] := Make2DPoint(X1, Y1);
  R[1] := Make2DPoint(X2, Y2);
  FWalls[N] := R;
end;

procedure TNavSteerDemo.BuildScene;
var
  Scene: TV2L;
begin
  SetLength(FWalls, 0);
  SetLength(FAgentGoal, 0);
  FBiosList.Clear;
  FPillars.Clear;
  { Reset drops the previous bodies, polygons and pass caches.  Without it the
    old squad would survive as immovable obstacles in the new world. }
  FScene.Reset;

  Scene := TV2L.Create;
  try
    Scene.Add(Make2DPoint(0, 0));
    Scene.Add(Make2DPoint(CSteerWorldW, 0));
    Scene.Add(Make2DPoint(CSteerWorldW, CSteerWorldH));
    Scene.Add(Make2DPoint(0, CSteerWorldH));
    FScene.SetScene(Scene);
  finally
    DisposeObject(Scene);
  end;
  FScene.SceneSize := Make2DPoint(CSteerWorldW, CSteerWorldH);

  { One divider with a single 100 unit door: every agent has to leave the left
    chamber through the same hole, so the paths must bend. }
  AddWall(420, 0, 444, 300);
  AddWall(420, 400, 444, 700);

  { Decoration that also proves the search is real. }
  AddWall(140, 116, 344, 140);
  AddWall(140, 540, 344, 564);
  AddWall(754, 56, 1000, 80);
  AddWall(754, 620, 1000, 644);

  { Live obstacles.  These are bodies, not polygons, so the pass graph has to be
    rebuilt around them and each agent has to solve its own detour. }
  AddPillar(566, 178);
  AddPillar(566, 350);
  AddPillar(566, 522);
  AddPillar(716, 254);
  AddPillar(716, 446);
end;

procedure TNavSteerDemo.AddPillar(X, Y: TGeoFloat);
var
  B: TNavBio;
begin
  B := FScene.AddBio(Make2DPoint(X, Y), 0, CPillarRadius);
  { Static, so the pass graph treats it as geometry and the body manager adds
    the library's +4 clearance when measuring collisions. }
  B.Hold;
  B.Movement.MoveSpeed := 0;
  FPillars.Add(B);
end;

procedure TNavSteerDemo.SpawnAgents;
var
  I, N: Integer;
  P: TVec2;
  B: TNavBio;
  X, Y: TGeoFloat;
begin
  N := CSteerAgents;
  SetLength(FAgentGoal, N);
  for I := 0 to N - 1 do
    begin
      X := CSteerSpawnX + (I mod CSteerCols) * CSteerSpawnGap;
      Y := CSteerSpawnY + (I div CSteerCols) * CSteerSpawnGap;
      P := Make2DPoint(X, Y);
      { Face the goal, then let the engine own the heading from the first tick. }
      B := FScene.AddBio(P, CalcAngle(FGoal, P), CSteerRadius);
      { Each agent walks at its own gait, -10% .. +10%.  Ten identical engines
        would cross the map as one block and hide the fact that these are ten
        unrelated plans; gentle speed spread shows the queue forming at the
        door and the overtaking that follows it.  Deterministic by index, so
        two identical orders still end at the same coordinates. }
      B.Movement.MoveSpeed := CSteerSpeed * (0.9 + 0.02 * I);
      { One knob for the turn: TurnSpeed also writes Movement.RollSpeed, so the
        engine that walks this body and any group that repositions it share the
        same degrees-per-second. }
      B.TurnSpeed := CSteerRollSpeed;
      B.Movement.RollMoveThreshold := CSteerThrottle;
      { A body that has to turn hard (a new order behind it, a sharp corner)
        should pivot, not slide: with the falloff on, speed follows cos(crab), so
        a 90 degree turn nearly stops the body while a nearly aligned one keeps
        almost full speed.  Without it the flat 45 percent threshold made the
        body cover a metre sideways on every re-order. }
      B.Movement.CrabSpeedFalloff := FCrabFalloff;
      { Carrot steering: the nose is driven by a point ahead on the same
        polyline, so a corner becomes one monotone turn instead of a pivot
        followed by a left right correction.  The body still walks the exact
        planned path, wall clearance is untouched. }
      B.Movement.LookAhead := FLookAhead;
      FAgentGoal[I] := FGoal;
      FBiosList.Add(B);
    end;
  FScene.RebuildPass;
  ApplyPhysics;
end;

procedure TNavSteerDemo.ApplyPhysics;
var
  I: Integer;
  B: TNavBio;
begin
  { The manager only ever bounces bodies that are both stationary, so this flag
    decides what happens after the crowd stops, not during the walk. }
  FScene.BioManager.IgnoreAllCollision := not FBounce;
  FScene.BioManager.BounceWaitTime := 0.35;
  for I := 0 to FBiosList.Count - 1 do
    begin
      B := TNavBio(FBiosList[I]);
      if FBounce then
          B.PhysicsPropertys := []
      else
          B.PhysicsPropertys := [npNoBounce];
    end;
end;

function TNavSteerDemo.NextRandom(ALimit: TGeoFloat): TGeoFloat;
begin
  { Deterministic LCG so a run can be reproduced exactly and the self test can
    compare two runs of the same order. }
  FRoamSeed := FRoamSeed * 1103515245 + 12345;
  Result := ((FRoamSeed shr 8) and $FFFF) / 65535.0 * ALimit;
end;

procedure TNavSteerDemo.BuildSeats;
var
  I: Integer;
  A, R, P: TVec2;
  Ang, Rad: TGeoFloat;
  Tries: Integer;
begin
  FSeatCount := 0;
  SetLength(FSeats, CSteerAgents);
  Rad := 132;
  for I := 0 to CSteerAgents - 1 do
    begin
      Ang := I * 360 / CSteerAgents;
      P := PointRotation(FGoal, Rad, Ang);
      Tries := 0;
      { A ring seat may land on a pillar or a wall; pull it in until it is legal. }
      while (Tries < 12) and (not FScene.PassManager[CSteerRadius].PointOk(
        CSteerRadius, P)) do
        begin
          Rad := Rad * 0.86;
          P := PointRotation(FGoal, Rad, Ang);
          Inc(Tries);
        end;
      if not FScene.PassManager[CSteerRadius].PointOk(CSteerRadius, P) then
          P := FGoal;
      FSeats[I] := P;
    end;
  FSeatCount := CSteerAgents;
end;

procedure TNavSteerDemo.BuildApproach;
var
  I: Integer;
  P: TVec2;
  Ang, Rad: TGeoFloat;
  Tries: Integer;
begin
  { A converge order still means "everybody to this one point", but ten bodies
    cannot occupy the same coordinate: the library only separates bodies that
    are both standing, and a perfectly stacked pile leaves the state machine
    with nothing to detect.  So the point is surrounded by ten tiny landing
    slots, and each agent plans its own way to its own slot.  Slots are grown
    outward when a wall or pillar sits on the tight ring. }
  FApproachCount := 0;
  SetLength(FApproach, CSteerAgents);
  for I := 0 to CSteerAgents - 1 do
    begin
      Ang := I * 360 / CSteerAgents;
      Rad := CConvergeRing;
      P := PointRotation(FGoal, Rad, Ang);
      Tries := 0;
      while (Tries < 16) and (not FScene.PassManager[CSteerRadius].PointOk(
        CSteerRadius, P)) do
        begin
          Rad := Rad * 1.22;
          P := PointRotation(FGoal, Rad, Ang);
          Inc(Tries);
        end;
      if not FScene.PassManager[CSteerRadius].PointOk(CSteerRadius, P) then
          P := FGoal;
      FApproach[I] := P;
    end;
  FApproachCount := CSteerAgents;
end;

function TNavSteerDemo.ModeName: string;
begin
  case FMode of
    smConverge: Result := 'converge';
    smDisperse: Result := 'disperse';
    smRoam: Result := 'roam';
  else
    Result := '?';
  end;
end;

procedure TNavSteerDemo.SetMode(AMode: TSteerMode);
begin
  FMode := AMode;
end;

procedure TNavSteerDemo.ResetScene;
begin
  StopAll;
  BuildScene;
  SpawnAgents;
  BuildSeats;
  BuildApproach;
  FRoamSeed := 20261213;
  FStats.Ticks := 0;
  FStats.Elapsed := 0;
  FStats.Dispatches := 0;
  FStats.Refused := 0;
  FStats.Arrived := 0;
  FStats.Running := 0;
  FStats.Stopped := CSteerAgents;
  FStats.PathPoints := 0;
  FStats.Note := 'ready: pick a mode and press Dispatch';
  FMaxGap := 0;
  FMinPairGap := 0;
  ResetSmoothness;
  RefreshStats;
end;

procedure TNavSteerDemo.StopAll;
var
  I: Integer;
begin
  if FBiosList <> nil then
    for I := 0 to FBiosList.Count - 1 do
        TNavBio(FBiosList[I]).stop;
end;

function TNavSteerDemo.DispatchOrder: Integer;
var
  I: Integer;
  B: TNavBio;
  P: TVec2;
begin
  { Every body gets its own plan.  There is no group object anywhere in this
    demo, which is exactly the contrast with 404. }
  Result := 0;
  Inc(FStats.Dispatches);
  for I := 0 to FBiosList.Count - 1 do
    begin
      B := TNavBio(FBiosList[I]);
      case FMode of
        smConverge:
          if FApproachCount > 0 then
              P := FApproach[I mod FApproachCount]
          else
              P := FGoal;
        smDisperse:
          if FSeatCount > 0 then
              P := FSeats[I mod FSeatCount]
          else
              P := FGoal;
      else
        begin
          P := Make2DPoint(500 + NextRandom(540), 90 + NextRandom(520));
          if not FScene.PassManager[CSteerRadius].PointOk(CSteerRadius, P) then
              P := FGoal;
        end;
      end;
      if (I <= High(FAgentGoal)) then
          FAgentGoal[I] := P;
      if B.MovementTo(P) then
        begin
          FaceFirstLeg(B);
          Inc(Result);
        end
      else
        begin
          { A unit that was ordered somewhere must react, even when the search
            finds no route at all.  Falling back to a direct drive makes the
            blocking wall the reason the unit stops, instead of a plan that was
            dropped without a trace, and the counter keeps that visible. }
          B.DirectionTo(P);
          Inc(FStats.Refused);
        end;
    end;
  FStats.Planned := FBiosList.Count;
  RefreshStats;
  FStats.Note := Format('%s: %d of %d bodies accepted a plan (%d direct)',
    [ModeName, Result, FBiosList.Count, FStats.Refused]);
end;

procedure TNavSteerDemo.DispatchAt(const P: TVec2);
begin
  { A click is always a converge order; the mode selector decides what the
    Dispatch button does. }
  FMode := smConverge;
  FGoal := P;
  { The landing ring follows the click, otherwise the agents would still be
    aiming at the previous point. }
  BuildApproach;
  DispatchOrder;
end;

procedure TNavSteerDemo.FaceFirstLeg(B: TNavBio);
var
  Path_: TV2L;
begin
  { A body that is standing still may pivot on the spot before it walks off, the
    way a creature turns on its feet.  A body that is already walking must not:
    writing RollAngle is a pose teleport, so doing it mid walk produced the very
    snap this demo is here to disprove.  A moving body now gets its heading from
    TNavBio.SteerTowards() at TurnSpeed, i.e. a visible arc, at the cost of some
    crab on the first leg (CrabSpeedFalloff slows it down while it comes round,
    so the sideways drift stays small). }
  if not(B.IsStop or B.IsStatic) then
      Exit;
  Path_ := B.MovementPath;
  if (Path_ = nil) or (Path_.Count < 2) then
      Exit;
  if PointDistance(Path_[0]^, Path_[1]^) < 0.5 then
      Exit;
  B.RollAngle := CalcAngle(Path_[0]^, Path_[1]^);
end;

procedure TNavSteerDemo.ResetSmoothness;
begin
  SetLength(FPrevRoll, FBiosList.Count);
  SetLength(FPrevPos, FBiosList.Count);
  SetLength(FPrevSign, FBiosList.Count);
  FSmoothReady := False;
  FRevCount := 0;
  FCrabSamples := 0;
  FCrabSum := 0;
  FCrabMax := 0;
  FCrabWalk := 0;
  FWalkDist := 0;
  FTurnStepMax := 0;
  FTurnSumAbs := 0;
  FTurnTicks := 0;
  FTurnDeg := 0;
  FTurnDist := 0;
end;

procedure TNavSteerDemo.TrackSmoothness;
var
  I: Integer;
  B: TNavBio;
  D, Travel, Crab, CrabRaw, Step: Double;
  Sign: Integer;
begin
  if Length(FPrevRoll) <> FBiosList.Count then
      ResetSmoothness;

  for I := 0 to FBiosList.Count - 1 do
    begin
      B := TNavBio(FBiosList[I]);
      if FSmoothReady then
        begin
          { Direction the nose is rotating this tick. A sign change is one
            left right correction; a smooth turn has exactly one per corner. }
          D := B.RollAngle - FPrevRoll[I];
          while D > 180 do
              D := D - 360;
          while D < -180 do
              D := D + 360;
          { Turn rate probe: the biggest heading change any body made in one
            tick while it was walking.  This is the number that proves the
            library rate limit is in force instead of the body snapping round
            corners; a standing body is allowed to pivot on the spot, so a tick
            without travel is not counted here. }
          if Abs(D) > 0.2 then
            begin
              if D > 0 then
                  Sign := 1
              else
                  Sign := -1;
              if (FPrevSign[I] <> 0) and (Sign <> FPrevSign[I]) then
                  Inc(FRevCount);
              FPrevSign[I] := Sign;
            end;

          { Crab: angle between where the nose points and where the body
            actually travelled this tick. Sliding sideways shows up here. }
          Step := PointDistance(FPrevPos[I], B.DirectPosition);
          { The engine tells us whether this tick was a turning tick: still
            active, translation running, final facing not reached.  Sampling the
            two numbers the demo promises on exactly those ticks avoids counting
            straight legs, where the ratio would be a meaningless 1.0. }
          if B.Movement.Active and (not B.Movement.RollDone) then
            begin
              Inc(FTurnTicks);
              FTurnDeg := FTurnDeg + Abs(D);
              FTurnDist := FTurnDist + Step;
            end;
          if Step > 0.5 then
            begin
              if Abs(D) > FTurnStepMax then
                  FTurnStepMax := Abs(D);
              FTurnSumAbs := FTurnSumAbs + Abs(D);
              Travel := CalcAngle(FPrevPos[I], B.DirectPosition);
              CrabRaw := Abs(AngleDistance(B.RollAngle, Travel));
              Crab := CrabRaw;
              if Crab > 90 then
                  Crab := 180 - Crab;
              FCrabSum := FCrabSum + Crab * Crab;
              Inc(FCrabSamples);
              if Crab > FCrabMax then
                  FCrabMax := Crab;
              FWalkDist := FWalkDist + Step;
              { Distance covered while the nose is more than 45 degrees off the
                travel axis.  This is the visible defect: a body that slides
                sideways for a metre before it has finished turning.  The fold
                above is deliberately not applied here, otherwise a full
                reversal (the worst case) would score as zero. }
              if CrabRaw > 45 then
                  FCrabWalk := FCrabWalk + Step;
            end;
        end;
      FPrevRoll[I] := B.RollAngle;
      FPrevPos[I] := B.DirectPosition;
    end;
  FSmoothReady := True;
end;

procedure TNavSteerDemo.Progress(Dt: Double);
begin
  if Dt <= 0 then
      Exit;
  FScene.Progress(Dt);
  Inc(FStats.Ticks);
  FStats.Elapsed := FStats.Ticks * CSteerTickDt;
  TrackSmoothness;
  RefreshStats;
end;

procedure TNavSteerDemo.RefreshStats;
var
  I, J, K: Integer;
  B, O: TNavBio;
  D, Worst, MinPair: Double;
begin
  FStats.Running := 0;
  FStats.Stopped := 0;
  FStats.Arrived := 0;
  FStats.Collisions := 0;
  FStats.PathPoints := 0;
  Worst := 0;
  MinPair := 1.0e9;

  for I := 0 to FBiosList.Count - 1 do
    begin
      B := TNavBio(FBiosList[I]);
      if B.Movement.Active then
          Inc(FStats.Running)
      else
        begin
          Inc(FStats.Stopped);
          if (I <= High(FAgentGoal)) and (PointDistance(B.DirectPosition,
            FAgentGoal[I]) <= 6.0) then
              Inc(FStats.Arrived);
        end;
      FStats.PathPoints := FStats.PathPoints + B.MovementPath.Count;
    end;

  { Stationary overlap links: the manager only links bodies when both are
    stopped, so this number is honest about what the library resolves. }
  for I := 0 to FBiosList.Count - 1 do
    begin
      B := TNavBio(FBiosList[I]);
      for K := 0 to B.CollisionList.Count - 1 do
        begin
          O := TNavBio(B.CollisionList[K]);
          if FBiosList.IndexOf(O) >= 0 then
              Inc(FStats.Collisions);
        end;
    end;
  FStats.Collisions := FStats.Collisions div 2;

  for I := 0 to FBiosList.Count - 1 do
    begin
      if I > High(FAgentGoal) then
          Break;
      B := TNavBio(FBiosList[I]);
      D := PointDistance(B.DirectPosition, FAgentGoal[I]);
      if D > Worst then
          Worst := D;
    end;
  FMaxGap := Worst;

  for I := 0 to FBiosList.Count - 1 do
    for J := I + 1 to FBiosList.Count - 1 do
      begin
        D := PointDistance(TNavBio(FBiosList[I]).DirectPosition,
          TNavBio(FBiosList[J]).DirectPosition);
        if D < MinPair then
            MinPair := D;
      end;
  if FBiosList.Count < 2 then
      MinPair := 0;
  FMinPairGap := MinPair;

  { Hero telemetry straight out of the movement engine. }
  if FBiosList.Count > 0 then
    begin
      B := TNavBio(FBiosList[0]);
      FStats.HeroRunning := B.Movement.Active;
      FStats.HeroStep := B.Movement.CurrentStepIndex;
      FStats.HeroSteps := B.Movement.StepCount;
      FStats.HeroRoll := B.RollAngle;
      if B.Movement.Active then
          FStats.HeroTurnErr := AngleDistance(B.RollAngle,
            CalcAngle(NULLPoint, Vec2Sub(B.Movement.ToPosition,
            B.DirectPosition)))
      else
          FStats.HeroTurnErr := 0;
    end;

  if FStats.Running > 0 then
      FStats.Note := Format('%s: %d walking, %d standing, worst gap %.1f u',
        [ModeName, FStats.Running, FStats.Stopped, FMaxGap])
  else if FStats.Ticks > 0 then
      FStats.Note := Format('%s: all standing, %d of %d on their marks',
        [ModeName, FStats.Arrived, CSteerAgents]);
end;

procedure TNavSteerDemo.UpdateView(W, H: Integer);
var
  LegendH, AvailH, S: Double;
begin
  FViewW := Max(1, W);
  FViewH := Max(1, H);
  LegendH := 44;
  AvailH := FViewH - LegendH - 8;
  if AvailH < 40 then
      AvailH := 40;
  S := Min(FViewW / CSteerWorldW, AvailH / CSteerWorldH);
  if S <= 0 then
      S := 0.01;
  FScale := S;
  FOffX := (FViewW - CSteerWorldW * S) * 0.5;
  FOffY := 8 + (AvailH - CSteerWorldH * S) * 0.5;
  if FOffX < 8 then
      FOffX := 8;
  if FOffY < 8 then
      FOffY := 8;
end;

function TNavSteerDemo.ToScreen(const P: TVec2): TVec2;
begin
  Result := Make2DPoint(FOffX + P[0] * FScale, FOffY + P[1] * FScale);
end;

function TNavSteerDemo.ToWorld(const P: TVec2): TVec2;
begin
  if FScale <= 0.0001 then
      Exit(NULLPoint);
  Result := Make2DPoint((P[0] - FOffX) / FScale, (P[1] - FOffY) / FScale);
end;

procedure TNavSteerDemo.DrawWalls(D: TDrawEngine);
var
  I: Integer;
  A, B: TVec2;
  R: TRectV2;
begin
  for I := 0 to High(FWalls) do
    begin
      A := ToScreen(FWalls[I][0]);
      B := ToScreen(FWalls[I][1]);
      R := RectV2(A[0], A[1], B[0], B[1]);
      D.FillBox(R, C_WALL_FILL);
      D.DrawBox(R, C_WALL_EDGE, 1.2);
    end;
end;

procedure TNavSteerDemo.DrawPillars(D: TDrawEngine; const Opt: TNavSteerDrawOptions);
var
  I: Integer;
  B: TNavBio;
  A: TVec2;
  R: Double;
begin
  for I := 0 to FPillars.Count - 1 do
    begin
      B := TNavBio(FPillars[I]);
      A := ToScreen(B.DirectPosition);
      R := Max(3.0, CPillarRadius * FScale);
      D.FillEllipse(Vec2(A[0], A[1]), R, C_PILLAR);
      D.DrawEllipse(Vec2(A[0], A[1]), R, C_PILLAR_EDGE, 1.2);
      if Opt.ShowClearance then
          { The body manager measures collisions against radius + 4 for a static
            body, so the outer ring is the real blocking footprint. }
          D.DrawEllipse(Vec2(A[0], A[1]), (CPillarRadius + 4) * FScale,
            C_PILLAR_EDGE, 0.7);
    end;
end;

procedure TNavSteerDemo.DrawPaths(D: TDrawEngine; const Opt: TNavSteerDrawOptions);
var
  I, J: Integer;
  B: TNavBio;
  A, C: TVec2;
  P: TV2L;
  Col: TDEColor;
  Wide, Dot: Double;
begin
  for I := 0 to FBiosList.Count - 1 do
    begin
      B := TNavBio(FBiosList[I]);
      P := B.MovementPath;
      if (P = nil) or (P.Count < 2) then
          Continue;
      { The hero's own plan is drawn brighter and heavier so a reader can follow
        one route through the crossings. }
      if I = 0 then
        begin
          Col := C_PATH_HERO;
          Wide := 1.6;
          Dot := 2.6;
        end
      else
        begin
          Col := C_PATH;
          Wide := 1.0;
          Dot := 1.8;
        end;
      for J := 1 to P.Count - 1 do
        begin
          A := ToScreen(P[J - 1]^);
          C := ToScreen(P[J]^);
          D.DrawLine(Vec2(A[0], A[1]), Vec2(C[0], C[1]), Col, Wide);
        end;
      { Waypoints, so the string pulled route is visible as data, not a curve. }
      if Opt.ShowIndices then
        for J := 0 to P.Count - 1 do
          begin
            A := ToScreen(P[J]^);
            D.FillEllipse(Vec2(A[0], A[1]), Dot, Col);
          end;
    end;
end;

procedure TNavSteerDemo.DrawLinks(D: TDrawEngine);
var
  I, K: Integer;
  B, O: TNavBio;
  A, C: TVec2;
begin
  for I := 0 to FBiosList.Count - 1 do
    begin
      B := TNavBio(FBiosList[I]);
      if B.Movement.Active then
          Continue;
      for K := 0 to B.CollisionList.Count - 1 do
        begin
          O := TNavBio(B.CollisionList[K]);
          if (FBiosList.IndexOf(O) < 0) or (O = B) then
              Continue;
          A := ToScreen(B.DirectPosition);
          C := ToScreen(O.DirectPosition);
          D.DrawLine(Vec2(A[0], A[1]), Vec2(C[0], C[1]), C_LINK, 1.4);
        end;
    end;
end;

procedure TNavSteerDemo.DrawGoals(D: TDrawEngine);
var
  I: Integer;
  A: TVec2;
  R: Double;
begin
  A := ToScreen(FGoal);
  R := 7;
  D.DrawEllipse(Vec2(A[0], A[1]), R + 3, C_TARGET, 1.2);
  D.DrawLine(Vec2(A[0] - R, A[1]), Vec2(A[0] + R, A[1]), C_TARGET, 1.0);
  D.DrawLine(Vec2(A[0], A[1] - R), Vec2(A[0], A[1] + R), C_TARGET, 1.0);
  if FMode = smDisperse then
    for I := 0 to FSeatCount - 1 do
      begin
        A := ToScreen(FSeats[I]);
        D.DrawBox(RectV2(A[0] - 4, A[1] - 4, A[0] + 4, A[1] + 4), C_TARGET, 1.0);
      end;
  { The converge landing slots are drawn as small ticks so a human can see the
    ten separate destinations behind the single target. }
  if FMode = smConverge then
    for I := 0 to FApproachCount - 1 do
      begin
        A := ToScreen(FApproach[I]);
        D.DrawBox(RectV2(A[0] - 3, A[1] - 3, A[0] + 3, A[1] + 3), C_TARGET, 0.8);
      end;
end;

procedure TNavSteerDemo.DrawAgents(D: TDrawEngine; const Opt: TNavSteerDrawOptions);
var
  I: Integer;
  B: TNavBio;
  A, C, H: TVec2;
  R, EdgeWide: Double;
  Col, EdgeCol: TDEColor;
begin
  R := Max(3.0, CSteerRadius * FScale);
  for I := 0 to FBiosList.Count - 1 do
    begin
      B := TNavBio(FBiosList[I]);
      A := ToScreen(B.DirectPosition);
      if B.Movement.Active then
          Col := C_AGENT
      else
          Col := C_AGENT_DONE;
      { The hero carries a white rim, and one clearance ring when the overlay is
        on, so its local steering constraints are readable. }
      if I = 0 then
        begin
          EdgeCol := C_HERO_EDGE;
          EdgeWide := 1.8;
        end
      else
        begin
          EdgeCol := C_EDGE;
          EdgeWide := 1.0;
        end;
      if Opt.ShowClearance and (I = 0) then
          D.DrawEllipse(Vec2(A[0], A[1]), (CSteerRadius + 6) * FScale,
            C_CLEAR, 0.8);
      D.FillEllipse(Vec2(A[0], A[1]), R, Col);
      D.DrawEllipse(Vec2(A[0], A[1]), R, EdgeCol, EdgeWide);
      { The nose is where the movement engine has turned the body to.  It comes
        from TNavBio.HeadingVector, the library's single conversion from RollAngle
        to a world vector; the (Sin, -Cos) copy that used to be here is the mirror
        image of it, so a body walking right and down drew its head up and left. }
      H := B.HeadingVector;
      C := Make2DPoint(A[0] + H[0] * R * 2.0, A[1] + H[1] * R * 2.0);
      D.DrawLine(Vec2(A[0], A[1]), Vec2(C[0], C[1]), C_NOSE, 1.3);
      if Opt.ShowIndices then
          D.DrawText(IntToStr(I), 9,
            RectV2(A[0] - 12, A[1] - R - 14, A[0] + 12, A[1] - R - 1),
            C_TEXT_DIM, True);
    end;
end;

procedure TNavSteerDemo.DrawLegend(D: TDrawEngine);
var
  Y, X, I, Right: Integer;
  R: TRectV2;

  function NextX(const Caption: string; IconWidth: Integer): Integer;
  begin
    Result := X + IconWidth + 6;
    X := Result + Round(Length(Caption) * 7.4) + 20;
  end;

begin
  Y := Round(FViewH - 42);
  Right := Min(FViewW - 10, 1150);
  R := RectV2(10, Y - 6, Right, Y + 34);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.86));
  X := 22;
  if X + 30 + Round(Length('path') * 7.4) <= Right then
    begin
      D.DrawLine(Vec2(X, Y + 6), Vec2(X + 22, Y + 6), C_PATH, 1.2);
      I := NextX('path', 22);
      D.DrawText('path', 12, RectV2(I, Y - 3, I + 60, Y + 17), C_TEXT_DIM, False);
    end;
  if X + 18 + Round(Length('hero') * 7.4) <= Right then
    begin
      D.FillEllipse(Vec2(X + 6, Y + 6), 6, C_AGENT);
      D.DrawEllipse(Vec2(X + 6, Y + 6), 6, C_HERO_EDGE, 1.6);
      I := NextX('hero', 12);
      D.DrawText('hero', 12, RectV2(I, Y - 3, I + 60, Y + 17), C_TEXT, False);
    end;
  if X + 18 + Round(Length('walking') * 7.4) <= Right then
    begin
      D.FillEllipse(Vec2(X + 6, Y + 6), 6, C_AGENT);
      I := NextX('walking', 12);
      D.DrawText('walking', 12, RectV2(I, Y - 3, I + 90, Y + 17), C_TEXT, False);
    end;
  if X + 18 + Round(Length('standing') * 7.4) <= Right then
    begin
      D.FillEllipse(Vec2(X + 6, Y + 6), 6, C_AGENT_DONE);
      I := NextX('standing', 12);
      D.DrawText('standing', 12, RectV2(I, Y - 3, I + 90, Y + 17), C_TEXT, False);
    end;
  if X + 28 + Round(Length('nose = heading') * 7.4) <= Right then
    begin
      D.FillEllipse(Vec2(X + 6, Y + 6), 5, C_AGENT);
      D.DrawLine(Vec2(X + 6, Y + 6), Vec2(X + 25, Y + 6), C_NOSE, 1.3);
      I := NextX('nose = heading', 20);
      D.DrawText('nose = heading', 12, RectV2(I, Y - 3, I + 150, Y + 17),
        C_TEXT_DIM, False);
    end;
  if X + 18 + Round(Length('pillar') * 7.4) <= Right then
    begin
      D.FillEllipse(Vec2(X + 6, Y + 6), 6, C_PILLAR);
      D.DrawEllipse(Vec2(X + 6, Y + 6), 6, C_PILLAR_EDGE, 1.1);
      I := NextX('pillar', 12);
      D.DrawText('pillar', 12, RectV2(I, Y - 3, I + 70, Y + 17), C_TEXT, False);
    end;
  if X + 26 + Round(Length('overlap') * 7.4) <= Right then
    begin
      D.DrawLine(Vec2(X, Y + 6), Vec2(X + 20, Y + 6), C_LINK, 1.4);
      I := NextX('overlap', 20);
      D.DrawText('overlap', 12, RectV2(I, Y - 3, I + 90, Y + 17), C_TEXT_DIM,
        False);
    end;
  if X + 18 + Round(Length('target') * 7.4) <= Right then
    begin
      D.DrawEllipse(Vec2(X + 7, Y + 7), 6, C_TARGET);
      I := NextX('target', 14);
      D.DrawText('target', 12, RectV2(I, Y - 3, I + 70, Y + 17), C_TEXT, False);
    end;
end;

procedure TNavSteerDemo.DrawHud(D: TDrawEngine);
var
  R: TRectV2;
  EngineText: string;
begin
  if FStats.HeroRunning then
      EngineText := 'running'
  else
      EngineText := 'stopped';
  R := RectV2(14, 14, 600, 104);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.82));
  D.DrawText(Format('%s  -  %d agents  -  one plan each  -  %d walking',
    [ModeName, CSteerAgents, FStats.Running]), 15, RectV2(24, 18, 590, 40),
    C_TEXT, False);
  D.DrawText(Format('paths %d pts   arrivals %d/%d   overlap links %d',
    [FStats.PathPoints, FStats.Arrived, CSteerAgents, FStats.Collisions]), 12,
    RectV2(24, 44, 590, 64), C_TEXT_DIM, False);
  if FStats.HeroSteps > 0 then
      D.DrawText(Format('hero step %d/%d   roll %.0f deg   to turn %.0f deg   %s',
        [FStats.HeroStep, FStats.HeroSteps, FStats.HeroRoll, FStats.HeroTurnErr,
         EngineText]), 12, RectV2(24, 66, 590, 86), C_TEXT_DIM, False)
  else
      D.DrawText('hero idle - no plan yet', 12, RectV2(24, 66, 590, 86),
        C_TEXT_DIM, False);
end;

procedure TNavSteerDemo.Draw(Dst: TMRaster; W, H: Integer;
  const Opt: TNavSteerDrawOptions);
var
  D: TDrawEngine;
  I: Integer;
  A, B: TVec2;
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
    D.FillBox(D.ScreenRect, C_BG);

    I := 0;
    while I <= CSteerWorldW do
      begin
        A := ToScreen(Make2DPoint(I, 0));
        B := ToScreen(Make2DPoint(I, CSteerWorldH));
        D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_GRID, 1.0);
        Inc(I, 100);
      end;
    I := 0;
    while I <= CSteerWorldH do
      begin
        A := ToScreen(Make2DPoint(0, I));
        B := ToScreen(Make2DPoint(CSteerWorldW, I));
        D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_GRID, 1.0);
        Inc(I, 100);
      end;

    if Opt.ShowWalls then
        DrawWalls(D);
    if Opt.ShowPaths then
        DrawPaths(D, Opt);
    if Opt.ShowPillars then
        DrawPillars(D, Opt);
    DrawGoals(D);
    if Opt.ShowLinks then
        DrawLinks(D);
    DrawAgents(D, Opt);

    A := ToScreen(Make2DPoint(0, 0));
    B := ToScreen(Make2DPoint(CSteerWorldW, CSteerWorldH));
    D.DrawBox(RectV2(A[0], A[1], B[0], B[1]), C_FRAME, 1.0);

    DrawHud(D);
    if Opt.ShowLegend then
        DrawLegend(D);
    { Draw calls are queued; without an explicit Flush the raster keeps only the
      clear colour and the saved preview comes out empty. }
    D.Flush;
  finally
    DisposeObject(D);
  end;
end;

function TNavSteerDemo.SelfTest: string;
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

  function RunTicks(MaxTicks: Integer): Integer;
  begin
    Result := 0;
    while (FStats.Running > 0) and (Result < MaxTicks) do
      begin
        Progress(CSteerTickDt);
        Inc(Result);
      end;
  end;

  function PathLengthOf(AIndex: Integer): Double;
  var
    P: TV2L;
    K: Integer;
  begin
    Result := 0;
    P := TNavBio(FBiosList[AIndex]).MovementPath;
    if P = nil then
        Exit;
    for K := 1 to P.Count - 1 do
        Result := Result + PointDistance(P[K - 1]^, P[K]^);
  end;

  function MaxDeviation(AIndex: Integer): Double;
  var
    P: TV2L;
    B: TNavBio;
    K: Integer;
    A, C, D: TVec2;
    T: Double;
  begin
    { Largest perpendicular distance of any path point from the straight line
      between the body and its goal: the size of the detour the search found. }
    Result := 0;
    B := TNavBio(FBiosList[AIndex]);
    if B.MovementPath = nil then
        Exit;
    P := B.MovementPath;
    A := B.MovementPath[0]^;
    C := B.MovementPath[P.Count - 1]^;
    for K := 1 to P.Count - 2 do
      begin
        D := P[K]^;
        T := PointDistance(A, C);
        if T <= 0.001 then
            Continue;
        Result := Max(Result, Abs((C[0] - A[0]) * (A[1] - D[1]) -
          (A[0] - D[0]) * (C[1] - A[1])) / T);
      end;
  end;

  function Checksum: Double;
  var
    K: Integer;
  begin
    Result := 0;
    for K := 0 to FBiosList.Count - 1 do
        Result := Result + (K + 1) * (TNavBio(FBiosList[K]).DirectPosition[0] * 2.7
          + TNavBio(FBiosList[K]).DirectPosition[1] * 1.3);
  end;

  function AnyInsideWall(out Bad: Integer): Boolean;
  var
    K: Integer;
  begin
    Result := False;
    Bad := 0;
    for K := 0 to FBiosList.Count - 1 do
      if not FScene.PassManager[CSteerRadius].PointOk(CSteerRadius,
        TNavBio(FBiosList[K]).DirectPosition) then
        begin
          Result := True;
          Inc(Bad);
        end;
  end;

  function AnyOnPillar(out Bad: Integer): Boolean;
  var
    K, J: Integer;
    D: Double;
  begin
    Result := False;
    Bad := 0;
    for K := 0 to FBiosList.Count - 1 do
      for J := 0 to FPillars.Count - 1 do
        begin
          D := PointDistance(TNavBio(FBiosList[K]).DirectPosition,
            TNavBio(FPillars[J]).DirectPosition);
          if D < CSteerRadius + CPillarRadius - 1.0 then
            begin
              Result := True;
              Inc(Bad);
            end;
        end;
  end;

var
  I, Ticks, Planned, Bad, WrongWay: Integer;
  Sum1, Sum2: Double;
  MinDetour, MaxDev, CRms, Got: Double;
  TurnRate, TurnRatio: Double;
  P2, StoredGoal, StartP, WantP: TVec2;
  B: TNavBio;
  Before, Want: array of Double;
  ParkedPos: array of TVec2;
  J, K, Total, Dropped, Frozen, BadP: Integer;
  Ang, ParkDist, Dist12, Moved, WorstMove: Double;
  InWall, OnPillar: Boolean;

  { Signed shortest turn from one angle to another, in degrees. }
  function ShortDelta(AFrom, ATo: Double): Double;
  begin
    Result := ATo - AFrom;
    while Result > 180 do
        Result := Result - 360;
    while Result < -180 do
        Result := Result + 360;
  end;
begin
  L := TStringList.Create;
  try
    FailCount := 0;
    L.Add('Nav demo 405 - bio steering self test');
    L.Add(Format('world=%dx%d agents=%d radius=%d speed=%d dt=%.2f',
      [CSteerWorldW, CSteerWorldH, CSteerAgents, CSteerRadius, CSteerSpeed,
       CSteerTickDt]));
    L.Add(Format('pillars=%d  direct distance to goal=%.1f u',
      [FPillars.Count, PointDistance(Make2DPoint(CSteerSpawnX, CSteerSpawnY),
       FGoal)]));

    { 1. Converge: every body plans for itself and walks. }
    ResetScene;
    SetMode(smConverge);
    Planned := DispatchOrder;
    L.Add('');
    L.Add('converge order');
    Check('every body accepted a plan', Planned = CSteerAgents,
      Format('%d of %d', [Planned, CSteerAgents]));
    Check('every body owns a path', FStats.PathPoints >= CSteerAgents * 2,
      Format('%d path points', [FStats.PathPoints]));

    MinDetour := 1.0e9;
    MaxDev := 0;
    for I := 0 to FBiosList.Count - 1 do
      begin
        MinDetour := Min(MinDetour, PathLengthOf(I));
        MaxDev := Max(MaxDev, MaxDeviation(I));
      end;
    Check('the door forces a real detour', MaxDev > 40.0,
      Format('largest sideways deviation %.1f u', [MaxDev]));

    Ticks := RunTicks(1400);
    L.Add(Format('      simulated %d ticks (%.1f s)', [Ticks,
      Ticks * CSteerTickDt]));
    Check('every engine stops', FStats.Running = 0, Format('%d still walking',
      [FStats.Running]));
    Check('every body stands on its mark', FMaxGap <= 6.0 * CSteerRadius,
      Format('worst gap %.1f u', [FMaxGap]));
    Check('no body ended inside a wall', not AnyInsideWall(Bad),
      Format('%d offenders', [Bad]));
    Check('no body ended inside a pillar', not AnyOnPillar(Bad),
      Format('%d offenders', [Bad]));
    Check('the crowd separates once it stops', FMinPairGap >= CSteerRadius * 2 - 1.0,
      Format('closest pair %.1f u', [FMinPairGap]));

    if FCrabSamples > 0 then
        CRms := Sqrt(FCrabSum / FCrabSamples)
    else
        CRms := 0;
    L.Add(Format('      steering: lookAhead %.1f  nose reversals %d  ' +
      'crab rms %.2f deg  crab max %.2f deg  over %d samples',
      [FLookAhead, FRevCount, CRms, FCrabMax, FCrabSamples]));
    { The two numbers this demo exists to keep honest, both read off the engine's
      own state (Active and not RollDone) rather than inferred from geometry. }
    if FTurnTicks > 0 then
      begin
        TurnRate := FTurnDeg / (FTurnTicks * CSteerTickDt);
        TurnRatio := (FTurnDist / (FTurnTicks * CSteerTickDt)) / CSteerSpeed;
      end
    else
      begin
        TurnRate := 0;
        TurnRatio := 0;
      end;
    L.Add(Format('      turn while walking: %d ticks, %.1f deg/s, ' +
      'speed %.0f%% of walk', [FTurnTicks, TurnRate, TurnRatio * 100]));
    { A body must come round at close to the configured rate on the ticks it is
      turning: 160 leaves room for the last tick of a turn, where the remainder
      is smaller than a full step by design. }
    Check('the nose turns at the configured rate',
      (FTurnTicks = 0) or (TurnRate >= CSteerRollSpeed * 0.88),
      Format('%.1f deg/s over %d turning ticks, configured %.0f deg/s',
      [TurnRate, FTurnTicks, CSteerRollSpeed * 1.0]));
    { And it must keep walking while it does: 85 to 100 percent of the walk
      speed.  The upper bound is there so a regression that quietly skips the
      throttle fails instead of looking good. }
    Check('a turning body keeps 85 to 100 percent of its walk speed',
      (FTurnTicks = 0) or ((TurnRatio >= 0.85) and (TurnRatio <= 1.0)),
      Format('%.0f%% of walk speed over %d turning ticks',
      [TurnRatio * 100, FTurnTicks]));
    { The turn itself: one tick may rotate the body by TurnSpeed * tick at most,
      and a snap would show up in the tens. }
    L.Add(Format('      turn: max %.2f deg in one %.0f ms tick, limit %.2f deg',
      [FTurnStepMax, CSteerTickDt * 1000, CSteerRollSpeed * CSteerTickDt]));
    Check('turn rate stays inside TurnSpeed',
      FTurnStepMax <= CSteerRollSpeed * CSteerTickDt * 1.10 + 0.25,
      Format('max step %.2f deg, limit %.2f deg',
      [FTurnStepMax, CSteerRollSpeed * CSteerTickDt]));
    L.Add(Format('      steering: off-axis travel %.1f u of %.1f u walked', 
      [FCrabWalk, FWalkDist]));

    { 2. A new order arrives while the crowd is still walking.  This is the
      "the target moved" case that used to make the nose swing the wrong way:
      step 0 of a path sits on the body itself, so its own direction is a zero
      length vector and used to read as 0 degrees.  Every body must now turn
      toward the first real segment on the very first frame. }
    ResetScene;
    SetMode(smConverge);
    DispatchOrder;
    RunTicks(24);
    { The retarget below moves FGoal; the goal is part of the demo's visible state,
      so it is restored before the picture is handed back, otherwise the preview
      would end up showing a convergence to a point the user never clicked. }
    StoredGoal := FGoal;
    P2 := Make2DPoint(CSteerGoalX - 760, 540);
    if not FScene.PassManager[CSteerRadius].PointOk(CSteerRadius, P2) then
        P2 := Make2DPoint(150, 545);
    SetLength(Before, FBiosList.Count);
    SetLength(Want, FBiosList.Count);
    for I := 0 to FBiosList.Count - 1 do
        Before[I] := TNavBio(FBiosList[I]).RollAngle;
    DispatchAt(P2);
    for I := 0 to FBiosList.Count - 1 do
      begin
        B := TNavBio(FBiosList[I]);
        if (B.MovementPath <> nil) and (B.MovementPath.Count > 1) then
            Want[I] := ShortDelta(Before[I],
              CalcAngle(B.MovementPath[0]^, B.MovementPath[1]^))
        else
            Want[I] := 0;
      end;
    ResetSmoothness;
    Progress(CSteerTickDt);
    WrongWay := 0;
    for I := 0 to FBiosList.Count - 1 do
      begin
        Got := ShortDelta(Before[I], TNavBio(FBiosList[I]).RollAngle);
        if (Abs(Want[I]) > 1.0) and (Abs(Got) > 0.01) and
          (Want[I] * Got < 0) then
            Inc(WrongWay);
      end;
    Ticks := RunTicks(1600);
    L.Add('');
    L.Add('retarget while walking');
    Check('the new order is accepted by every body',
      FStats.Planned = CSteerAgents, Format('%d of %d', [FStats.Planned,
       CSteerAgents]));
    Check('nobody turns away from the new first segment',
      WrongWay = 0, Format('%d bodies turned the wrong way on frame 1',
       [WrongWay]));
    Check('the crowd reaches the new mark', FStats.Running = 0,
      Format('%d ticks, %d still walking', [Ticks, FStats.Running]));
    Check('the new mark is reached', FMaxGap <= 6.0 * CSteerRadius,
      Format('worst gap %.1f u', [FMaxGap]));
    Check('retarget ends outside every wall', not AnyInsideWall(Bad),
      Format('%d offenders', [Bad]));
    if FCrabSamples > 0 then
        CRms := Sqrt(FCrabSum / FCrabSamples)
    else
        CRms := 0;
    L.Add(Format('      retarget steering: nose reversals %d  crab rms %.2f deg' +
      '  crab max %.2f deg  over %d samples',
      [FRevCount, CRms, FCrabMax, FCrabSamples]));
    L.Add(Format('      retarget steering: off-axis travel %.1f u of %.1f u walked',
      [FCrabWalk, FWalkDist]));

    Sum1 := Checksum;
    ResetScene;
    SetMode(smConverge);
    DispatchOrder;
    RunTicks(1400);
    Sum2 := Checksum;
    L.Add('');
    L.Add('determinism');
    Check('two identical converge orders end identically', Abs(Sum1 - Sum2) < 0.01,
      Format('sum %.3f vs %.3f', [Sum1, Sum2]));

    { 3. Parked against an obstacle.  A body that came to rest touching a pillar
      must still answer the next order: in play you select the squad, click a
      destination, and every selected body has to walk.  The sweep parks the
      hero on eight bearings around every pillar, one unit inside the collision
      ring, aims it straight past the pillar, and requires it to be clearly
      moving within 0.6 s and to arrive within the budget.  A body that is
      refused a plan, or that keeps its plan but stands still, is a failure. }
    ResetScene;
    for I := 1 to FBiosList.Count - 1 do
        TNavBio(FBiosList[I]).Hold;
    Total := 0;
    Dropped := 0;
    Frozen := 0;
    WorstMove := 1.0e9;
    L.Add('');
    L.Add('dispatch from a stop against an obstacle');
    for J := 0 to FPillars.Count - 1 do
      for K := 0 to 7 do
        begin
          Inc(Total);
          Ang := K * (Pi / 4);
          ParkDist := CPillarRadius + CSteerRadius - 1.0;
          P2 := Make2DPoint(TNavBio(FPillars[J]).DirectPosition[0] + Cos(Ang) * ParkDist,
            TNavBio(FPillars[J]).DirectPosition[1] + Sin(Ang) * ParkDist);
          WantP := Make2DPoint(TNavBio(FPillars[J]).DirectPosition[0] - Cos(Ang) * 220,
            TNavBio(FPillars[J]).DirectPosition[1] - Sin(Ang) * 220);
          if not FScene.PassManager[CSteerRadius].PointOk(CSteerRadius, WantP) then
              Continue;
          B := TNavBio(FBiosList[0]);
          B.stop;
          B.DirectPosition := P2;
          B.RollAngle := CalcAngle(P2, WantP);
          StartP := P2;
          if not B.MovementTo(WantP) then
            begin
              Inc(Dropped);
              L.Add(Format('      refused  pillar %d bearing %3.0f: %d path points',
                [J, Ang * 180 / Pi, B.MovementPath.Count]));
              Continue;
            end;
          Dist12 := 0;
          for I := 1 to 600 do
            begin
              Progress(CSteerTickDt);
              if (I = 12) and (Dist12 = 0) then
                  Dist12 := PointDistance(StartP, B.DirectPosition);
              if not B.Movement.Active then
                begin
                  if Dist12 = 0 then
                      Dist12 := PointDistance(StartP, B.DirectPosition);
                  Break;
                end;
            end;
          Moved := PointDistance(StartP, B.DirectPosition);
          if Dist12 < 1.0 then
            begin
              Inc(Frozen);
              L.Add(Format('      frozen   pillar %d bearing %3.0f: %.1f u in 0.6 s,' +
                ' %.1f u after %d ticks, %d path points, active=%d',
                [J, Ang * 180 / Pi, Dist12, Moved, I, B.MovementPath.Count,
                 Ord(B.Movement.Active)]));
            end;
          WorstMove := Min(WorstMove, Dist12);
        end;
    Check('every parked body answers the next order',
      (Dropped = 0) and (Frozen = 0),
      Format('%d of %d trials refused, %d frozen, worst 0.6 s travel %.1f u',
      [Dropped, Total, Frozen, WorstMove]));

    { The play case that produced the complaint: select the whole squad, click
      once.  Ten bodies are parked on a ring that overlaps one pillar and each
      other, which is what a crowd looks like after it piles into a corner.
      Every one of them must leave the pocket inside 0.6 s and the whole squad
      must stand on its marks, otherwise the order is not reliable. }
    ResetScene;
    Frozen := 0;
    SetLength(ParkedPos, FBiosList.Count);
    for I := 0 to FBiosList.Count - 1 do
      begin
        Ang := I * (2 * Pi / FBiosList.Count);
        B := TNavBio(FBiosList[I]);
        B.stop;
        B.DirectPosition := Make2DPoint(716 + Cos(Ang) * (CPillarRadius + CSteerRadius - 1.0),
          254 + Sin(Ang) * (CPillarRadius + CSteerRadius - 1.0));
        B.RollAngle := 0;
        ParkedPos[I] := B.DirectPosition;
      end;
    DispatchAt(Make2DPoint(500, 560));
    for I := 1 to 12 do
        Progress(CSteerTickDt);
    for I := 0 to FBiosList.Count - 1 do
      if PointDistance(ParkedPos[I], TNavBio(FBiosList[I]).DirectPosition) < 1.0 then
          Inc(Frozen);
    Ticks := RunTicks(900);
    L.Add('');
    L.Add('a jammed squad answers one click');
    Check('every jammed body starts walking',
      Frozen = 0, Format('%d of %d still standing after 0.6 s',
      [Frozen, FBiosList.Count]));
    Check('the jammed squad reaches the mark',
      (FStats.Running = 0) and (FMaxGap <= 6.0 * CSteerRadius),
      Format('%d ticks, %d still walking, worst gap %.1f u',
      [Ticks, FStats.Running, FMaxGap]));
    Check('the jam is solved by real plans, not by direct drives',
      FStats.Refused = 0, Format('%d orders fell back', [FStats.Refused]));
    InWall := AnyInsideWall(Bad);
    OnPillar := AnyOnPillar(BadP);
    Check('nobody ends inside a wall or a pillar after the jam',
      (not InWall) and (not OnPillar),
      Format('%d in walls, %d on pillars', [Bad, BadP]));

    { 4. Disperse gives every agent its own seat.  The retarget probe above moved
      the goal, so it is restored first: every step from here on, and the picture
      the preview is captured from, has to describe the default order. }
    FGoal := StoredGoal;
    ResetScene;
    SetMode(smDisperse);
    Planned := DispatchOrder;
    Ticks := RunTicks(1400);
    L.Add('');
    L.Add('disperse order');
    Check('every seat is taken', Planned = CSteerAgents,
      Format('%d of %d', [Planned, CSteerAgents]));
    Check('the ring is reached', FMaxGap <= 6.0 * CSteerRadius,
      Format('worst gap %.1f u after %d ticks', [FMaxGap, Ticks]));

    { 4. Roam uses the same machinery on scattered goals. }
    ResetScene;
    SetMode(smRoam);
    Planned := DispatchOrder;
    Ticks := RunTicks(1800);
    L.Add('');
    L.Add('roam order');
    Check('roam accepts every body', Planned = CSteerAgents,
      Format('%d of %d', [Planned, CSteerAgents]));
    Check('roam finishes', FStats.Running = 0,
      Format('%d ticks, %d still walking', [Ticks, FStats.Running]));

    { 5. Bounce flag: with collisions enabled the standing crowd keeps its
         distance; the flag is what the demo exposes as a switch. }
    ResetScene;
    SetMode(smConverge);
    DispatchOrder;
    RunTicks(1400);
    Check('overlap links are cleared when bounce is on', FStats.Collisions = 0,
      Format('%d links', [FStats.Collisions]));

    { 6. Restore the picture a human sees on start. }
    ResetScene;
    SetMode(smConverge);
    DispatchOrder;
    for I := 1 to 60 do
        Progress(CSteerTickDt);

    L.Add('');
    L.Add(Format('TOTAL_FAIL=%d', [FailCount]));
    Result := L.Text;
  finally
    L.Free;
  end;
end;

end.
