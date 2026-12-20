unit _404_Nav_GroupMarch_Logic;

{
  Nav demo 404 - the whole group marches.

  This is the first demo in the suite where the agents actually move, and it
  puts three library layers in a row:

    TNavGroup.Plan     resolve the destination, seat a formation there, build
                       one shared flow field, then steer every body along it
    TNavGroup.Progress one steering tick: desired heading, turn throttle,
                       separation push, arrival test
    TNavigationScene   owns the polygon scene and the body manager, and moves
      .Progress        the bodies themselves

  The order matters and is copied from the library's own demo: the scene moves
  the bodies first, then the group decides what each body should want next.
  Doing it the other way round steers from a position that is one frame stale.

  Telemetry is deliberately exposed rather than hidden: planned / arrived /
  settled / blocked, the tick count and the elapsed simulated time are all real
  library counters, so a reader can see the crowd behaviour rather than trust a
  caption.  "Settled" is the StarCraft-like case where a body is physically
  wedged near its slot and the group accepts the landing instead of pushing
  forever.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, DateUtils,
  Z.Core, Z.Geometry2D, GW.MemoryRaster, GW.DrawEngine,
  { CalcAngle lives in the 3D unit but is the shared heading helper; the nav
    library itself pulls the descriptor through the same unit. }
  Z.Geometry3D,
  GW.Nav.Polygon, GW.Nav.Pass, GW.Nav.FlowField, GW.Nav.Formation, GW.Nav.Group,
  GW.Nav.Scene;

const
  CMarchWorldW = 1100;
  CMarchWorldH = 700;
  CMarchRadius = 9;
  CMarchUnits = 12;
  CMarchSpawnX = 92;
  CMarchSpawnY = 98;
  CMarchCols = 3;
  CMarchSpawnGap = 30;
  CMarchSpeed = 108;
  CMarchTickDt = 0.05;
  { Degrees per second a body may swing its nose.  Matches TNavBio's nav level
    default so the picture does not change when the demo stops pinning it: a
    right angle costs one second, which is the arc the eye expects. }
  CMarchTurnSpeed = 60;
  { The landing sits in the open bottom right corner so the wedge opens back
    down the approach corridor.  Aiming at the middle of the map made the seat
    ring overlap the corridor walls, which is a scene error, not a planner one. }
  CMarchGoalX: TGeoFloat = 1000;
  CMarchGoalY: TGeoFloat = 560;

type
  TNavMarchStats = record
    Planned, Arrived, Settled, Blocked: Integer;
    Ticks, ProgressCalls: Integer;
    Elapsed: Double;
    Active, Finished, TimedOut, Adjusted, Seated: Boolean;
    Relaxed: Integer;
    LanePaths: Integer;
    Note, FlowInfo: string;
  end;

  TNavMarchDrawOptions = record
    ShowSlots: Boolean;
    ShowLanes: Boolean;
    ShowIndices: Boolean;
    ShowWalls: Boolean;
    ShowLegend: Boolean;
    ShowHeadings: Boolean;
  end;

  TNavMarchDemo = class
  private
    FScene: TNavigationScene;
    FGroup: TNavGroup;
    FBiosList: TCore_ListForObj;
    FWalls: array of TRectV2;
    FShape: TFormationShape;
    FSpacing: Double;
    FTarget: TVec2;
    FRollSpeed: Double;
    FThrottle: Double;
    FTurnAware: Boolean;
    FStats: TNavMarchStats;
    { Slot of each agent as handed out by the last plan.  Kept after the group
      is disposed so the finished state can still be measured. }
    FSlots: array of TVec2;
    FScale, FOffX, FOffY: Double;
    FViewW, FViewH: Integer;
    FWorstGap: Double;
    { Wiggle telemetry. A steering model that reverses the heading every few
      ticks shows up here as a high flip count while the group still marches on
      a straight stretch. }
    FWPrevAng: array of Double;
    FWPrevPos: array of TVec2;
    FWPrevSign: array of Integer;
    { RollAngle of the previous sample, used to tell a settled nose from one that
      is still swinging.  Only settled samples may be compared with the motion:
      while a body turns, TNavGroup deliberately lets the nose lead or lag. }
    FWPrevRoll: array of Double;
    { False until a body has been seen once in this scene.  Without it the very
      first tick would measure a hop from the all zero baseline and report a
      hundred degree turn that never happened. }
    FWSeeded: array of Boolean;
    FWSampleCount, FWFlipCount: Integer;
    FWSwingSum, FWSwingMax: Double;
    { Nose telemetry.  Worst is taken over every moving sample and is expected to
      reach the turn model's lag; Steady is taken only while both the nose and the
      motion hold a direction, where the nose has to be exactly forward. }
    FNNoseSamples: Integer;
    FNNoseWorst, FNNoseSteady: Double;
    { Largest heading change in one tick while the body was walking, in degrees.
      The library promises TurnSpeed * dt, so this must stay near that number
      instead of jumping by tens of degrees at a corner. }
    FNTurnStepMax: Double;

    procedure ResetWiggle;
    procedure TrackWiggle;

    procedure BuildScene;
    procedure AddWall(X1, Y1, X2, Y2: TGeoFloat);
    procedure SpawnUnits;
    function GetShapeName: string;
    procedure RefreshStats;
    procedure DrawWalls(D: TDrawEngine);
    procedure DrawLanes(D: TDrawEngine);
    procedure DrawSlots(D: TDrawEngine);
    procedure DrawUnits(D: TDrawEngine; const Opt: TNavMarchDrawOptions);
    procedure DrawTarget(D: TDrawEngine);
    procedure DrawLegend(D: TDrawEngine);
    procedure DrawHud(D: TDrawEngine);
  public
    constructor Create;
    destructor Destroy; override;

    { Rebuild walls and agents, then drop any existing order. }
    procedure ResetScene;
    { Plan a march to P with the current shape and spacing. }
    function MarchTo(const P: TVec2): Integer;
    procedure Replan;
    procedure StopMarch;
    { One frame of the simulation.  Returns True while the group is still busy. }
    function Progress(Dt: Double): Boolean;
    procedure SetShape(AShape: TFormationShape);
    procedure SetSpacing(ASpacing: Double);
    procedure SetTurnModel(ARollSpeed, AThrottle: Double; ATurnAware: Boolean);
    procedure Rescatter;

    procedure UpdateView(W, H: Integer);
    function ToScreen(const P: TVec2): TVec2;
    function ToWorld(const P: TVec2): TVec2;

    procedure Draw(Dst: TMRaster; W, H: Integer;
      const Opt: TNavMarchDrawOptions);
    function SelfTest: string;

    property Stats: TNavMarchStats read FStats;
    property ShapeName: string read GetShapeName;
    property Shape: TFormationShape read FShape;
    property Spacing: Double read FSpacing;
    property Target: TVec2 read FTarget;
    property Group: TNavGroup read FGroup;
    property Scene: TNavigationScene read FScene;
    property UnitList: TCore_ListForObj read FBiosList;
    property WorstGap: Double read FWorstGap;
    { Steering wiggle counters: samples are moving frames, flips are left right
      heading reversals between consecutive frames. }
    property WiggleSamples: Integer read FWSampleCount;
    property WiggleFlips: Integer read FWFlipCount;
    property WiggleSwingMax: Double read FWSwingMax;
    { Worst nose-to-motion angle over every moving sample, and over the samples
      where both the nose and the motion hold still.  The steady figure is the one
      that proves the drawn head is forward. }
    property NoseWorst: Double read FNNoseWorst;
    property NoseSteadyWorst: Double read FNNoseSteady;
    property NoseSamples: Integer read FNNoseSamples;
    property TurnStepMax: Double read FNTurnStepMax;
  end;

implementation

const
  C_BG: TDEColor = (0.028, 0.043, 0.062, 1.0);
  C_GRID: TDEColor = (0.075, 0.118, 0.157, 1.0);
  C_FRAME: TDEColor = (0.30, 0.42, 0.52, 1.0);
  C_WALL_FILL: TDEColor = (0.11, 0.165, 0.215, 1.0);
  C_WALL_EDGE: TDEColor = (0.847, 0.635, 0.290, 1.0);
  C_SLOT: TDEColor = (0.40, 0.90, 0.55, 1.0);
  C_SLOT_BAD: TDEColor = (0.95, 0.32, 0.32, 1.0);
  C_LANE: TDEColor = (0.34, 0.52, 0.72, 1.0);
  C_UNIT: TDEColor = (0.36, 0.68, 0.95, 1.0);
  C_UNIT_EDGE: TDEColor = (0.80, 0.92, 1.0, 1.0);
  C_UNIT_DONE: TDEColor = (0.42, 0.86, 0.52, 1.0);
  C_TARGET: TDEColor = (1.0, 0.82, 0.30, 1.0);
  C_TARGET_ADJ: TDEColor = (1.0, 0.55, 0.35, 1.0);
  C_HEADING: TDEColor = (1.0, 0.72, 0.25, 1.0);
  { The nose is the body's own heading.  It gets a colour of its own so it cannot
    be read as part of the body outline. }
  C_NOSE: TDEColor = (1.0, 0.94, 0.62, 1.0);
  C_TEXT: TDEColor = (1.0, 1.0, 1.0, 1.0);
  C_TEXT_DIM: TDEColor = (0.76, 0.84, 0.90, 1.0);

constructor TNavMarchDemo.Create;
begin
  inherited Create;
  FScene := TNavigationScene.Create;
  FBiosList := TCore_ListForObj.Create;
  FGroup := nil;
  FShape := fsWedge;
  FSpacing := 36;
  FTarget := Make2DPoint(CMarchGoalX, CMarchGoalY);
  FRollSpeed := CMarchTurnSpeed;
  FThrottle := 1.0;
  FTurnAware := True;
  FScale := 1;
  FViewW := 800;
  FViewH := 600;
  FWorstGap := 0;
  FillChar(FStats, SizeOf(FStats), 0);
  ResetScene;
end;

destructor TNavMarchDemo.Destroy;
begin
  if FGroup <> nil then
      DisposeObject(FGroup);
  DisposeObject(FBiosList);
  DisposeObject(FScene);
  inherited Destroy;
end;

procedure TNavMarchDemo.AddWall(X1, Y1, X2, Y2: TGeoFloat);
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

procedure TNavMarchDemo.BuildScene;
var
  Scene: TV2L;
begin
  SetLength(FWalls, 0);
  { Reset, not just SetScene: the scene owns the bodies and the pass caches, so
    rebuilding the world without this leaves the previous squad standing in the
    new scene as immovable obstacles.  That trap showed up as two agents wedged
    far from their seats and as a failed determinism check. }
  FBiosList.Clear;
  FScene.Reset;
  Scene := TV2L.Create;
  try
    Scene.Add(Make2DPoint(0, 0));
    Scene.Add(Make2DPoint(CMarchWorldW, 0));
    Scene.Add(Make2DPoint(CMarchWorldW, CMarchWorldH));
    Scene.Add(Make2DPoint(0, CMarchWorldH));
    FScene.SetScene(Scene);
  finally
    DisposeObject(Scene);
  end;
  FScene.SceneSize := Make2DPoint(CMarchWorldW, CMarchWorldH);

  { A corridor pair plus scattered blocks.  The gap in the middle of each pair
    is the only way through, so the shared flow field has to funnel the whole
    group through two doors instead of letting every agent pick its own line. }
  AddWall(360, 0, 384, 200);
  AddWall(360, 500, 384, 700);
  AddWall(650, 0, 674, 260);
  AddWall(650, 440, 674, 700);
  AddWall(220, 100, 560, 124);
  AddWall(500, 300, 900, 324);
  AddWall(400, 560, 600, 584);
  AddWall(800, 400, 860, 460);
  AddWall(900, 180, 960, 240);
  AddWall(700, 80, 760, 140);
  AddWall(100, 500, 240, 524);
end;

procedure TNavMarchDemo.SpawnUnits;
var
  I: Integer;
  P: TVec2;
  B: TNavBio;
  Heading: Single;
  N: Integer;
  X, Y, DX, DY: TGeoFloat;
begin
  FBiosList.Clear;
  for I := 0 to CMarchUnits - 1 do
    begin
      { Make2DPoint is overloaded for float and integer pairs, so the column and
        row arithmetic has to land in a float local first. }
      X := CMarchSpawnX + (I mod CMarchCols) * CMarchSpawnGap;
      Y := CMarchSpawnY + (I div CMarchCols) * CMarchSpawnGap;
      P := Make2DPoint(X, Y);
      { Same heading formula the steering layer uses for its desired angle, so
        the starting poses point where the first tick will actually drive. }
      DX := FTarget[0] - P[0];
      DY := FTarget[1] - P[1];
      Heading := CalcAngle(NULLPoint, Make2DPoint(DX, DY));
      B := FScene.AddBio(P, Heading, CMarchRadius);
      B.Movement.MoveSpeed := CMarchSpeed;
      { TurnSpeed writes Movement.RollSpeed as well, so the group's own steering
        and the engine's path following agree on one number per body. }
      if FRollSpeed > 0 then
          B.TurnSpeed := FRollSpeed;
      B.Movement.RollMoveThreshold := FThrottle;
      FBiosList.Add(B);
    end;
  { The pass graph is built lazily per radius; touching it here means the first
    click does not pay for it. }
  FScene.RebuildPass;
  N := FScene.PassManager[CMarchRadius].TotalPassNodeCount;
  FStats.Note := Format('scene ready, %d agents, %d graph nodes',
    [FBiosList.Count, N]);
end;

procedure TNavMarchDemo.ResetScene;
begin
  StopMarch;
  BuildScene;
  SpawnUnits;
  { A reset throws the order away, so every counter that described that order
    has to go with it.  Without this the telemetry still reported the tick count
    of the previous march. }
  FStats.Ticks := 0;
  FStats.Elapsed := 0;
  FStats.Arrived := 0;
  FStats.Settled := 0;
  FStats.Blocked := 0;
  FStats.LanePaths := 0;
  FStats.TimedOut := False;
  FStats.Finished := False;
  FWorstGap := 0;
  SetLength(FSlots, 0);
  ResetWiggle;
  RefreshStats;
end;

procedure TNavMarchDemo.Rescatter;
begin
  ResetScene;
end;

function TNavMarchDemo.GetShapeName: string;
begin
  case FShape of
    fsGrid: Result := 'Grid';
    fsWedge: Result := 'Wedge';
    fsLine: Result := 'Line';
    fsCircle: Result := 'Circle';
  else
    Result := '?';
  end;
end;

procedure TNavMarchDemo.SetShape(AShape: TFormationShape);
begin
  FShape := AShape;
end;

procedure TNavMarchDemo.SetSpacing(ASpacing: Double);
begin
  if ASpacing < 0 then
      FSpacing := 0
  else
      FSpacing := ASpacing;
end;

procedure TNavMarchDemo.SetTurnModel(ARollSpeed, AThrottle: Double;
  ATurnAware: Boolean);
var
  I: Integer;
  B: TNavBio;
begin
  FRollSpeed := ARollSpeed;
  FThrottle := AThrottle;
  FTurnAware := ATurnAware;
  for I := 0 to FBiosList.Count - 1 do
    begin
      B := TNavBio(FBiosList[I]);
      if ARollSpeed > 0 then
          B.Movement.RollSpeed := ARollSpeed;
      B.Movement.RollMoveThreshold := AThrottle;
    end;
end;

function TNavMarchDemo.MarchTo(const P: TVec2): Integer;
var
  Options: TNavGroupOptions;
  I: Integer;
  Sum: TVec2;
begin
  FTarget := P;
  StopMarch;
  SetLength(FSlots, 0);
  FStats.Ticks := 0;
  FStats.Elapsed := 0;
  FWorstGap := 0;
  Options := DefaultNavGroupOptions;
  Options.Shape := FShape;
  Options.Spacing := FSpacing;
  Options.SeparationGap := 4;
  Options.TurnAwareSteering := FTurnAware;
  FGroup := TNavGroup.Create;
  try
    Result := FGroup.Plan(FBiosList, FTarget, Options);
  except
    on E: Exception do
      begin
        FGroup.Stop;
        FreeAndNil(FGroup);
        FStats.Note := 'planner exception: ' + E.Message;
        RefreshStats;
        Exit(0);
      end;
  end;
  if Result <= 0 then
      FreeAndNil(FGroup);
  if FGroup = nil then
    begin
      FStats.Note := 'planner could not seat the formation';
      RefreshStats;
      Exit(0);
    end;

  { Snapshot the seats now: the group object disappears when the order ends,
    but the finished picture still has to show where everyone was sent. }
  SetLength(FSlots, Result);
  for I := 0 to Result - 1 do
      FSlots[I] := FGroup.SlotForUnit(I);
  Sum := FGroup.EffectiveTarget;
  FStats.Note := Format('%s order: %d units to %s',
    [ShapeName, Result, Format('%.0f , %.0f', [Sum[0], Sum[1]])]);
  if FGroup.TargetAdjusted then
      FStats.Note := FStats.Note + ', destination moved to reachable ground';
  RefreshStats;
end;

procedure TNavMarchDemo.Replan;
begin
  MarchTo(FTarget);
end;

procedure TNavMarchDemo.StopMarch;
begin
  if FGroup <> nil then
      FreeAndNil(FGroup);
  FScene.StopAllMovement;
  FStats.Active := False;
  FStats.TimedOut := False;
end;

function TNavMarchDemo.Progress(Dt: Double): Boolean;
begin
  Result := False;
  if Dt <= 0 then
      Exit;
  { Order from the library demo: bodies move first, the group then steers from
    the position they actually reached. }
  FScene.Progress(Dt);
  if FGroup <> nil then
    begin
      if FGroup.Done then
        begin
          if FGroup.TimedOut then
            begin
              FStats.TimedOut := True;
              FStats.Note := 'order timed out, agents stopped where they were'
            end
          else
              FStats.Note := Format('order complete in %d ticks (%.1f s)',
                [FStats.Ticks + 1, (FStats.Ticks + 1) * CMarchTickDt]);
          FreeAndNil(FGroup);
        end
      else
        begin
          FGroup.Progress(Dt);
          Result := True;
        end;
    end;
  Inc(FStats.Ticks);
  TrackWiggle;
  RefreshStats;
end;

procedure TNavMarchDemo.ResetWiggle;
begin
  SetLength(FWPrevAng, FBiosList.Count);
  SetLength(FWPrevPos, FBiosList.Count);
  SetLength(FWPrevSign, FBiosList.Count);
  SetLength(FWPrevRoll, FBiosList.Count);
  SetLength(FWSeeded, FBiosList.Count);
  FWSampleCount := 0;
  FWFlipCount := 0;
  FWSwingSum := 0;
  FWSwingMax := 0;
  FNNoseSamples := 0;
  FNNoseWorst := 0;
  FNNoseSteady := 0;
  FNTurnStepMax := 0;
end;

{ Signed shortest difference, -180..180. }
function SignedDegDelta(A, B: Double): Double;
begin
  Result := B - A;
  while Result > 180 do
      Result := Result - 360;
  while Result < -180 do
      Result := Result + 360;
end;

procedure TNavMarchDemo.TrackWiggle;
var
  I: Integer;
  B: TNavBio;
  P: TVec2;
  Ang, D, Prev, RollD, NoseErr: Double;
  Sign: Integer;
begin
  if Length(FWPrevAng) <> FBiosList.Count then
      ResetWiggle;
  for I := 0 to FBiosList.Count - 1 do
    begin
      B := TNavBio(FBiosList[I]);
      P := B.DirectPosition;
      { First sighting in this scene: take a baseline and score nothing.  The
        scene reset leaves the previous arrays at zero, so comparing against
        them would invent a turn and a jump that no body ever made. }
      if not FWSeeded[I] then
        begin
          FWPrevPos[I] := P;
          FWPrevRoll[I] := B.RollAngle;
          FWPrevSign[I] := 0;
          FWSeeded[I] := True;
          Continue;
        end;
      { The pose baseline moves with every tick, even a standing one.  A body
        that turns on the spot for half a second and then walks off would
        otherwise carry five ticks of rotation into the first moving sample and
        report a snap that never happened in a single tick. }
      RollD := SignedDegDelta(FWPrevRoll[I], B.RollAngle);
      FWPrevRoll[I] := B.RollAngle;
      if PointDistance(FWPrevPos[I], P) <= 0.5 then
          Continue;
      Ang := CalcAngle(FWPrevPos[I], P);
      Prev := FWPrevAng[I];
      D := Ang - Prev;
      while D > 180 do
          D := D - 360;
      while D < -180 do
          D := D + 360;
      Inc(FWSampleCount);
      if Abs(D) > 1.0 then
        begin
          if D > 0 then
              Sign := 1
          else
              Sign := -1;
          if (FWPrevSign[I] <> 0) and (Sign <> FWPrevSign[I]) then
            begin
              Inc(FWFlipCount);
              FWSwingSum := FWSwingSum + Abs(D);
              if Abs(D) > FWSwingMax then
                  FWSwingMax := Abs(D);
            end;
          FWPrevSign[I] := Sign;
        end;

      { Nose telemetry.  Ang is where the body actually went this tick and
        RollAngle is where its head points; the difference is exactly what a
        reader sees between the nose and the motion.  RollD was measured at the
        top of this iteration, i.e. over exactly one tick. }
      if Abs(RollD) > FNTurnStepMax then
          FNTurnStepMax := Abs(RollD);
      NoseErr := AngleDistance(B.RollAngle, Ang);
      Inc(FNNoseSamples);
      if NoseErr > FNNoseWorst then
          FNNoseWorst := NoseErr;
      { Steady means neither the head nor the track is changing, which is the only
        state in which "the nose must be dead ahead" can be asserted.  A turning
        body legitimately shows its nose off the chord of its arc. }
      if (Abs(RollD) < 0.5) and (Abs(D) < 0.5) and (NoseErr > FNNoseSteady) then
          FNNoseSteady := NoseErr;

      FWPrevAng[I] := Ang;
      FWPrevPos[I] := P;
    end;
end;

procedure TNavMarchDemo.RefreshStats;
var
  I: Integer;
  B: TNavBio;
  Gap, Worst: Double;
  Pending: Integer;
begin
  FStats.ProgressCalls := FStats.Ticks;
  FStats.Active := FGroup <> nil;
  FStats.Finished := (FGroup = nil) and (FStats.Ticks > 0);
  FStats.TimedOut := (FGroup = nil) and FStats.TimedOut;
  FStats.Elapsed := FStats.Ticks * CMarchTickDt;
  FStats.Planned := Length(FSlots);

  if FGroup <> nil then
    begin
      FStats.Arrived := FGroup.ArrivedCount;
      FStats.Settled := FGroup.SettledCount;
      FStats.Blocked := FGroup.BlockedCount;
      FStats.Adjusted := FGroup.TargetAdjusted;
      FStats.Seated := FGroup.AdaptiveSeating;
      FStats.Relaxed := FGroup.RelaxedSlotCount;
      FStats.LanePaths := FGroup.LanePathCount;
      FStats.FlowInfo := FGroup.FlowInfo;
    end
  else
    begin
      FStats.LanePaths := 0;
      FStats.FlowInfo := '';
    end;

  { Distance from each body to the seat it was given.  This is measured against
    the snapshot, so the number stays meaningful after the order is finished. }
  Worst := 0;
  Pending := 0;
  for I := 0 to FBiosList.Count - 1 do
    begin
      if I > High(FSlots) then
          Break;
      B := TNavBio(FBiosList[I]);
      Gap := PointDistance(B.DirectPosition, FSlots[I]);
      if Gap > Worst then
          Worst := Gap;
      if Gap > 3 then
          Inc(Pending);
    end;
  FWorstGap := Worst;

  if FGroup <> nil then
      FStats.Note := Format(
        'marching: %d/%d arrived, %d settled, %d still walking, worst gap %.1f u',
        [FStats.Arrived, FStats.Planned, FStats.Settled, Pending, Worst])
  else if FStats.Ticks = 0 then
      FStats.Note := 'ready: click the map to give the order'
  else if FStats.Planned > 0 then
      FStats.Note := Format('order finished in %d ticks (%.1f s), worst gap %.1f u',
        [FStats.Ticks, FStats.Elapsed, Worst]);
end;

procedure TNavMarchDemo.UpdateView(W, H: Integer);
var
  LegendH, AvailH, S: Double;
begin
  FViewW := Max(1, W);
  FViewH := Max(1, H);
  LegendH := 58;
  AvailH := FViewH - LegendH - 16;
  if AvailH < 40 then
      AvailH := FViewH;
  S := Min((FViewW - 24) / CMarchWorldW, AvailH / CMarchWorldH);
  if S <= 0.02 then
      S := 0.02;
  FScale := S;
  FOffX := (FViewW - CMarchWorldW * S) * 0.5;
  FOffY := 8 + (AvailH - CMarchWorldH * S) * 0.5;
  if FOffY < 8 then
      FOffY := 8;
end;

function TNavMarchDemo.ToScreen(const P: TVec2): TVec2;
begin
  Result := Make2DPoint(FOffX + P[0] * FScale, FOffY + P[1] * FScale);
end;

function TNavMarchDemo.ToWorld(const P: TVec2): TVec2;
begin
  if FScale <= 0.0001 then
      Exit(NULLPoint);
  Result := Make2DPoint((P[0] - FOffX) / FScale, (P[1] - FOffY) / FScale);
end;

procedure TNavMarchDemo.DrawWalls(D: TDrawEngine);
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

procedure TNavMarchDemo.DrawLanes(D: TDrawEngine);
var
  I, J: Integer;
  L: TV2L;
  A, B: TVec2;
begin
  if FGroup = nil then
      Exit;
  for I := 0 to FGroup.LanePathCount - 1 do
    begin
      L := FGroup.LanePathForUnit(I);
      if (L = nil) or (L.Count < 2) then
          Continue;
      for J := 1 to L.Count - 1 do
        begin
          A := ToScreen(L[J - 1]^);
          B := ToScreen(L[J]^);
          D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_LANE, 1.0);
        end;
    end;
end;

procedure TNavMarchDemo.DrawSlots(D: TDrawEngine);
var
  I: Integer;
  A: TVec2;
  H: Double;
  R: TRectV2;
  C: TDEColor;
  Layout: TFormationLayout;
begin
  if FGroup = nil then
      Exit;
  Layout := FGroup.Formation;
  if Layout = nil then
      Exit;
  for I := 0 to Layout.Count - 1 do
    begin
      A := ToScreen(FGroup.SlotForUnit(I));
      H := Max(4.0, 0.4 * Layout.Spacing * FScale);
      if Layout[I].Valid then
          C := C_SLOT
      else
          C := C_SLOT_BAD;
      R := RectV2(A[0] - H, A[1] - H, A[0] + H, A[1] + H);
      D.DrawBox(R, C, 1.1);
    end;
end;

procedure TNavMarchDemo.DrawUnits(D: TDrawEngine; const Opt: TNavMarchDrawOptions);
var
  I: Integer;
  A, B: TVec2;
  R: Double;
  Bio: TNavBio;
  C: TDEColor;
  S: string;
begin
  R := Max(3.0, CMarchRadius * FScale);
  for I := 0 to FBiosList.Count - 1 do
    begin
      Bio := TNavBio(FBiosList[I]);
      A := ToScreen(Bio.DirectPosition);
      { The group writes DirectPosition itself, so the movement engine is idle
        even while the body marches.  Colour by the group's own per unit status
        instead, otherwise every marching body would be painted as holding. }
      if FGroup = nil then
          C := C_UNIT_DONE
      else
        begin
          S := FGroup.QueueStatusForUnit(I);
          if (S = 'arrived') or (Copy(S, 1, 7) = 'settled') then
              C := C_UNIT_DONE
          else
              C := C_UNIT;
        end;
      D.FillEllipse(Vec2(A[0], A[1]), R, C);
      D.DrawEllipse(Vec2(A[0], A[1]), R, C_UNIT_EDGE);
      { Nose from TNavBio.HeadingVector, the library's single conversion from
        RollAngle to a world vector.  The local copy that used to live here,
        (Sin(a), -Cos(a)), is the mirrored image of that vector: on a diagonal
        march it put the nose on the wrong side of the body, which is exactly the
        "the head does not lead the move" defect this demo has to disprove. }
      B := Bio.HeadingVector;
      D.DrawLine(Vec2(A[0], A[1]),
        Vec2(A[0] + B[0] * R * 2.0, A[1] + B[1] * R * 2.0), C_NOSE, 1.3);
      if Opt.ShowHeadings and (FGroup <> nil) then
        begin
          { Desired heading of the steering layer: when this arrow and the nose
            disagree the body is still turning. }
          B := FGroup.UnitDesiredHeadingForUnit(I);
          B := Make2DPoint(A[0] + B[0] * R * 2.6, A[1] + B[1] * R * 2.6);
          D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_HEADING, 1.0);
        end;
    end;
end;

procedure TNavMarchDemo.DrawTarget(D: TDrawEngine);
var
  A: TVec2;
  C: TDEColor;
begin
  A := ToScreen(FTarget);
  if (FGroup <> nil) and FGroup.TargetAdjusted then
      C := C_TARGET_ADJ
  else
      C := C_TARGET;
  D.DrawEllipse(Vec2(A[0], A[1]), 10, C);
  D.DrawLine(Vec2(A[0] - 8, A[1]), Vec2(A[0] + 8, A[1]), C, 1.0);
  D.DrawLine(Vec2(A[0], A[1] - 8), Vec2(A[0], A[1] + 8), C, 1.0);
end;

procedure TNavMarchDemo.DrawLegend(D: TDrawEngine);
var
  Y, X, I, Right: Integer;
  R: TRectV2;
  C: TDEColor;
  HasRelocatedSeat: Boolean;

  function LocalHasRelocated: Boolean;
  var
    K: Integer;
    Lay: TFormationLayout;
  begin
    Result := False;
    if (FGroup = nil) or (FGroup.Formation = nil) then
        Exit;
    Lay := FGroup.Formation;
    for K := 0 to Lay.Count - 1 do
      if not Lay[K].Valid then
          Exit(True);
  end;

  function NextX(const Caption: string; IconWidth: Integer): Integer;
  begin
    Result := X + IconWidth + 6;
    X := Result + Round(Length(Caption) * 6.9) + 22;
  end;

begin
  Y := Round(FViewH - 46);
  Right := Min(FViewW - 10, 1150);
  HasRelocatedSeat := LocalHasRelocated;
  R := RectV2(10, Y - 6, Right, Y + 36);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.86));

  X := 22;
  if X + 19 + Round(Length('slot') * 6.9) <= Right then
    begin
      D.DrawBox(RectV2(X, Y, X + 13, Y + 13), C_SLOT, 1.1);
      I := NextX('slot', 13);
      D.DrawText('slot', 11, RectV2(I, Y - 3, I + 80, Y + 17), C_TEXT, False);
    end;
  { A red seat only appears when the rigid slot landed on geometry and the
    planner had to pack that agent onto another cell.  Say so, otherwise the red
    box looks like a rendering fault. }
  if HasRelocatedSeat and (X + 19 + Round(Length('relocated seat') * 6.9) <=
    Right) then
    begin
      D.DrawBox(RectV2(X, Y, X + 13, Y + 13), C_SLOT_BAD, 1.1);
      I := NextX('relocated seat', 13);
      D.DrawText('relocated seat', 11, RectV2(I, Y - 3, I + 140, Y + 17),
        C_TEXT_DIM, False);
    end;
  if X + 18 + Round(Length('marching') * 6.9) <= Right then
    begin
      D.FillEllipse(Vec2(X + 6, Y + 6), 6, C_UNIT);
      I := NextX('marching', 12);
      D.DrawText('marching', 11, RectV2(I, Y - 3, I + 100, Y + 17), C_TEXT,
        False);
    end;
  if X + 18 + Round(Length('holding') * 6.9) <= Right then
    begin
      D.FillEllipse(Vec2(X + 6, Y + 6), 6, C_UNIT_DONE);
      I := NextX('holding', 12);
      D.DrawText('holding', 11, RectV2(I, Y - 3, I + 100, Y + 17), C_TEXT,
        False);
    end;
  if X + 26 + Round(Length('nose = actual heading') * 6.9) <= Right then
    begin
      D.FillEllipse(Vec2(X + 6, Y + 6), 5, C_UNIT);
      D.DrawLine(Vec2(X + 6, Y + 6), Vec2(X + 24, Y + 6), C_NOSE, 1.3);
      I := NextX('nose = actual heading', 20);
      D.DrawText('nose = actual heading', 11,
        RectV2(I, Y - 3, I + 190, Y + 17), C_TEXT_DIM, False);
    end;
  if X + 30 + Round(Length('wanted heading') * 6.9) <= Right then
    begin
      D.DrawLine(Vec2(X, Y + 6), Vec2(X + 24, Y + 6), C_HEADING, 1.2);
      I := NextX('wanted heading', 24);
      D.DrawText('wanted heading', 11, RectV2(I, Y - 3, I + 140, Y + 17),
        C_TEXT_DIM, False);
    end;
  if X + 30 + Round(Length('guide lane') * 6.9) <= Right then
    begin
      D.DrawLine(Vec2(X, Y + 6), Vec2(X + 24, Y + 6), C_LANE, 1.0);
      I := NextX('guide lane', 24);
      D.DrawText('guide lane', 11, RectV2(I, Y - 3, I + 120, Y + 17),
        C_TEXT_DIM, False);
    end;
  if X + 19 + Round(Length('target') * 6.9) <= Right then
    begin
      D.DrawEllipse(Vec2(X + 7, Y + 7), 6, C_TARGET);
      I := NextX('target', 14);
      D.DrawText('target', 11, RectV2(I, Y - 3, I + 80, Y + 17), C_TEXT, False);
    end;
end;

procedure TNavMarchDemo.DrawHud(D: TDrawEngine);
var
  R: TRectV2;
  State: string;
begin
  R := RectV2(14, 14, 560, 104);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.82));
  if FGroup = nil then
    begin
      if FStats.Ticks = 0 then
          State := 'ready'
      else
          State := 'holding';
    end
  else
      State := 'marching';
  D.DrawText(Format('%s order  -  %d units  -  spacing %.0f  -  %s',
    [ShapeName, FStats.Planned, FSpacing, State]), 15,
    RectV2(24, 18, 550, 40), C_TEXT, False);
  D.DrawText(Format('arrived %d   settled %d   blocked %d   worst gap %.1f u',
    [FStats.Arrived, FStats.Settled, FStats.Blocked, FWorstGap]), 12,
    RectV2(24, 44, 550, 64), C_TEXT_DIM, False);
  D.DrawText(Format('ticks %d   simulated %.1f s   lanes %d',
    [FStats.Ticks, FStats.Elapsed, FStats.LanePaths]), 12,
    RectV2(24, 66, 550, 86), C_TEXT_DIM, False);
  { The nose figures are measured, not captioned.  "steady" is the number that
    matters: on a settled straight leg the head has to be 0.0 degrees off the
    motion.  "lag max" is the worst the turn model produced anywhere, which is the
    spawn heading versus the first flow direction plus every corner. }
  D.DrawText(Format('nose steady %.1f deg   nose lag max %.0f deg',
    [FNNoseSteady, FNNoseWorst]), 12,
    RectV2(24, 86, 550, 102), C_TEXT_DIM, False);
end;

procedure TNavMarchDemo.Draw(Dst: TMRaster; W, H: Integer;
  const Opt: TNavMarchDrawOptions);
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
    D.ViewOptions := [];
    D.FillBox(D.ScreenRect, C_BG);

    I := 0;
    while I <= CMarchWorldW do
      begin
        A := ToScreen(Make2DPoint(I, 0));
        B := ToScreen(Make2DPoint(I, CMarchWorldH));
        D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_GRID, 1.0);
        Inc(I, 100);
      end;
    I := 0;
    while I <= CMarchWorldH do
      begin
        A := ToScreen(Make2DPoint(0, I));
        B := ToScreen(Make2DPoint(CMarchWorldW, I));
        D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_GRID, 1.0);
        Inc(I, 100);
      end;

    if Opt.ShowWalls then
        DrawWalls(D);
    if Opt.ShowLanes then
        DrawLanes(D);
    if Opt.ShowSlots then
        DrawSlots(D);
    DrawTarget(D);
    DrawUnits(D, Opt);

    A := ToScreen(Make2DPoint(0, 0));
    B := ToScreen(Make2DPoint(CMarchWorldW, CMarchWorldH));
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

function TNavMarchDemo.SelfTest: string;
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

  { Runs the simulation at the timer rate until the order completes. }
  function RunOrder(MaxTicks: Integer): Integer;
  begin
    Result := 0;
    while (FGroup <> nil) and (Result < MaxTicks) do
      begin
        Progress(CMarchTickDt);
        Inc(Result);
      end;
  end;

  { Per unit dump for an order that did not finish.  A bare failure count hides
    whether the body was stuck behind a wall, starved of flow, or simply slow,
    so the report has to carry the library's own per unit status line. }
  procedure DumpUnits(const Title: string);
  var
    K, NP, IX, IY: Integer;
    B: TNavBio;
    LP: TV2L;
    D, RDist: Double;
    Dir: TVec2;
    Walk, Reach, HasDist, HasDir: Boolean;
    Fld: TNavFlowField;
  begin
    L.Add('      ' + Title);
    if FGroup = nil then
      begin
        L.Add('      group released');
        Exit;
      end;
    Fld := FGroup.FlowField;
    L.Add('      flow: ' + FGroup.FlowInfo);
    L.Add('      mode: ' + FGroup.ModeDiag);
    L.Add('      lane reject: ' + FGroup.LaneRejectInfo);
    for K := 0 to FGroup.Bios.Count - 1 do
      begin
        B := TNavBio(FGroup.Bios[K]);
        LP := FGroup.LanePathForUnit(K);
        if LP <> nil then
            NP := LP.Count
        else
            NP := 0;
        D := PointDistance(B.DirectPosition, FGroup.SlotForUnit(K));
        L.Add(Format('      #%2d pos %6.1f,%6.1f d %6.1f lane %3d | %s',
          [K, B.DirectPosition[0], B.DirectPosition[1], D, NP,
           FGroup.QueueStatusForUnit(K)]));
        { Probe the shared field exactly where the body stands: walkable tells
          clearance, reachable tells flood coverage, distance tells whether the
          multi-source flood ever saw this cell. }
        Walk := Fld.PointWalkable(B.DirectPosition);
        Reach := Fld.PointReachable(B.DirectPosition);
        HasDist := Fld.DistanceAt(B.DirectPosition, RDist);
        HasDir := Fld.FlowAt(B.DirectPosition, Dir);
        IX := Trunc((B.DirectPosition[0] - Fld.MinX) / Fld.CellSize);
        IY := Trunc((B.DirectPosition[1] - Fld.MinY) / Fld.CellSize);
        L.Add(Format('          walk=%s reach=%s dist=%s(%.1f) dir=%s cell %d,%d',
          [BoolToStr(Walk, True), BoolToStr(Reach, True),
           BoolToStr(HasDist, True), RDist, BoolToStr(HasDir, True), IX, IY]));
      end;
  end;

  { A body must never end up inside static geometry; that would mean the
    steering layer lost the clearance contract somewhere. }
  function AnyUnitInsideWall(out Bad: Integer): Boolean;
  var
    K: Integer;
    B: TNavBio;
  begin
    Result := False;
    Bad := 0;
    for K := 0 to FBiosList.Count - 1 do
      begin
        B := TNavBio(FBiosList[K]);
        if not FScene.PassManager[CMarchRadius].PointOk(B.radius,
          B.DirectPosition) then
          begin
            Result := True;
            Inc(Bad);
          end;
      end;
  end;

  function PositionsChecksum: Double;
  var
    K: Integer;
    B: TNavBio;
  begin
    Result := 0;
    for K := 0 to FBiosList.Count - 1 do
      begin
        B := TNavBio(FBiosList[K]);
        Result := Result + (K + 1) * (B.DirectPosition[0] * 3.1 +
          B.DirectPosition[1] * 1.7);
      end;
  end;

  function WorstSlotGap(out Over: Integer): Double;
  var
    K: Integer;
    B: TNavBio;
    D: Double;
  begin
    Result := 0;
    Over := 0;
    for K := 0 to FBiosList.Count - 1 do
      begin
        if K > High(FSlots) then
            Break;
        B := TNavBio(FBiosList[K]);
        D := PointDistance(B.DirectPosition, FSlots[K]);
        if D > Result then
            Result := D;
        if D > CMarchRadius * 8 + 1 then
            Inc(Over);
      end;
  end;

var
  Planned, Ticks, Over, Bad, I: Integer;
  Sum1, Sum2, Gap: Double;
  K: Integer;
  Shapes: array[0..3] of TFormationShape;
begin
  L := TStringList.Create;
  try
    FailCount := 0;
    L.Add('Nav demo 404 - group march self test');
    L.Add(Format('world=%dx%d units=%d radius=%d speed=%d dt=%.2f',
      [CMarchWorldW, CMarchWorldH, CMarchUnits, CMarchRadius, CMarchSpeed,
       CMarchTickDt]));

    { 1. A full order to an open target. }
    SetShape(fsWedge);
    Planned := MarchTo(Make2DPoint(CMarchGoalX, CMarchGoalY));
    L.Add('');
    L.Add(Format('wedge order to %.0f,%.0f', [CMarchGoalX, CMarchGoalY]));
    Check('planner seats every unit', Planned = CMarchUnits,
      Format('%d of %d', [Planned, CMarchUnits]));
    Check('one guide lane per unit',
      (FGroup <> nil) and (FGroup.LanePathCount = Planned),
      Format('%d lanes', [FGroup.LanePathCount]));
    Check('destination accepted as given',
      (FGroup <> nil) and (not FGroup.TargetAdjusted),
      'target inside free space');

    Ticks := RunOrder(900);
    L.Add(Format('      simulated %d ticks (%.1f s)', [Ticks,
      Ticks * CMarchTickDt]));
    Check('order completes', FGroup = nil, Format('%d ticks', [Ticks]));
    Check('did not hit the timeout', not FStats.TimedOut,
      Format('%.1f s simulated', [FStats.Elapsed]));

    Gap := WorstSlotGap(Over);
    Check('every body stopped near the landing',
      (FGroup = nil) and (Gap < CMarchRadius * 8 + 1) and (Over = 0),
      Format('worst gap %.1f u, %d over the settled limit', [Gap, Over]));
    Check('no body ended inside a wall', not AnyUnitInsideWall(Bad),
      Format('%d offenders', [Bad]));
    { Steering smoothness: a unit that answers a corner with left then right
      corrections shows up as consecutive heading reversals. }
    L.Add(Format('      steering wiggle: %d heading reversals over %d moving ' +
      'samples, worst swing %.2f deg', [FWFlipCount, FWSampleCount, FWSwingMax]));
    { Nose checks.  "Steady" is the honest one: it only looks at frames where the
      body neither turns its head nor bends its track, and there the nose has to be
      dead ahead.  "Worst" covers the corner, where TNavGroup lets the nose lag on
      purpose (TurnAwareSteering), and only has to stay inside a right angle. }
    L.Add(Format('      nose: steady %.2f deg, worst %.1f deg over %d samples',
      [FNNoseSteady, FNNoseWorst, FNNoseSamples]));
    Check('nose is dead ahead on a settled leg', FNNoseSteady <= 3.0,
      Format('worst %.2f deg', [FNNoseSteady]));
    Check('nose lag stays inside a right angle', FNNoseWorst <= 92.0,
      Format('worst %.1f deg', [FNNoseWorst]));
    { Turn rate: the group must rotate a body by at most TurnSpeed * tick.  With
      the nav default of 90 deg/s and a 50 ms tick the budget is 4.5 deg; a snap
      would report tens of degrees here. }
    L.Add(Format('      turn: max %.2f deg in one %.0f ms tick, limit %.2f deg',
      [FNTurnStepMax, CMarchTickDt * 1000, CMarchTurnSpeed * CMarchTickDt]));
    Check('turn rate stays inside TurnSpeed',
      FNTurnStepMax <= CMarchTurnSpeed * CMarchTickDt * 1.10 + 0.25,
      Format('max step %.2f deg, limit %.2f deg',
      [FNTurnStepMax, CMarchTurnSpeed * CMarchTickDt]));
    if FGroup <> nil then
        DumpUnits('units that are still walking');

    { 2. The same order twice must produce the same final positions: the whole
         pipeline is deterministic, which is what makes the demo teachable. }
    ResetScene;
    MarchTo(Make2DPoint(CMarchGoalX, CMarchGoalY));
    RunOrder(900);
    Sum1 := PositionsChecksum;
    ResetScene;
    MarchTo(Make2DPoint(CMarchGoalX, CMarchGoalY));
    RunOrder(900);
    Sum2 := PositionsChecksum;
    L.Add('');
    L.Add('determinism');
    Check('two identical orders end identically', Abs(Sum1 - Sum2) < 0.01,
      Format('sum %.3f vs %.3f', [Sum1, Sum2]));

    { 3. A target inside a wall must be resolved, not refused. }
    ResetScene;
    Planned := MarchTo(Make2DPoint(660, 300));
    L.Add('');
    L.Add('order into the wall at 660,300');
    Check('order still accepted', Planned = CMarchUnits,
      Format('%d of %d seated', [Planned, CMarchUnits]));
    Check('destination moved to a reachable landing',
      (FGroup <> nil) and FGroup.TargetAdjusted,
      'target adjusted flag');
    Ticks := RunOrder(900);
    Check('resolved order completes', FGroup = nil, Format('%d ticks', [Ticks]));
    Check('no body inside a wall after the resolved order',
      not AnyUnitInsideWall(Bad), Format('%d offenders', [Bad]));

    { 4. Every shape must seat the group; seating is the only contract here,
         the landing quality is what demo 403 dissects. }
    Shapes[0] := fsGrid;
    Shapes[1] := fsWedge;
    Shapes[2] := fsLine;
    Shapes[3] := fsCircle;
    L.Add('');
    L.Add('all shapes seat a landing');
    for K := 0 to 3 do
      begin
        ResetScene;
        SetShape(Shapes[K]);
        Planned := MarchTo(Make2DPoint(CMarchGoalX, CMarchGoalY));
        Check('shape ' + ShapeName + ' seats every unit',
          Planned = CMarchUnits, Format('%d of %d', [Planned, CMarchUnits]));
      end;

    { 5. Restore the demo state a human would see on start. }
    ResetScene;
    SetShape(fsWedge);
    MarchTo(Make2DPoint(CMarchGoalX, CMarchGoalY));

    L.Add('');
    L.Add(Format('TOTAL_FAIL=%d', [FailCount]));
    Result := L.Text;
  finally
    L.Free;
  end;
end;

end.
