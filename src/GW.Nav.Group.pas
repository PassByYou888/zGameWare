{ ****************************************************************************** }
{ * Navigation group movement                                                 * }
{ *                                                                            * }
{ * The group layer follows a single shared flow field instead of assigning N  * }
{ * independent A* lanes.  The field is built once from the formation           * }
{ * footprint, so every agent agrees on which side of a wall is the shortest   * }
{ * reachable route.                                                            * }
{ *                                                                            * }
{ * Transit is intentionally non-blocking.  Agents use soft separation and a   * }
{ * small look-ahead brake, but a moving teammate is never a hard wall.  Hard  * }
{ * body-body collision is restored only after a unit has stopped, which is    * }
{ * the stable "stand and separate" phase requested by the project rules.      * }
{ ****************************************************************************** }
unit GW.Nav.Group;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, Math, SysUtils, Z.Geometry2D, Z.Geometry3D, GW.Nav.Pass,
  GW.Nav.PathFinding, GW.Nav.Formation, GW.Nav.FlowField;

type
  { * March labels are kept for source compatibility.  The flow-field planner
    * always reports gmmFormation; Compact and Column are no longer used. }
  TNavGroupMarchMode = (gmmFormation, gmmCompact, gmmColumn);

  TNavGroupOptions = record
    Shape: TFormationShape;
    // Centre-to-centre spacing inside the formation.  <= 0 means automatic.
    Spacing: TGeoFloat;
    // Optional explicit formation travel direction.  Zero lets the planner
    // derive it from the group centroid toward the resolved target.  Edge
    // deployment uses it to keep a line parallel to the scene boundary.
    FormationForward: TVec2;
    // Extra gap reserved by the soft separation pass.
    SeparationGap: TGeoFloat;
    // Maximum correction applied to one agent in one frame.
    MaxPushPerFrame: TGeoFloat;
    // Distance from the assigned slot that still counts as arrival.
    ArrivalTolerance: TGeoFloat;
    // Safety limit for a group that cannot finish.  <= 0 disables it.
    Timeout: Double;
    // When True the controller rotates each body toward its actual movement
    // direction at TMovementEngine.RollSpeed and attenuates translation by
    // TMovementEngine.RollMoveThreshold while the nose is still turning.  The
    // default stays False so existing deterministic group tests are unchanged.
    TurnAwareSteering: Boolean;
  end;

  TNavGroup = class(TCore_Object_Intermediate)
  private
    FBios: TCore_ListForObj;
    FFormation: TFormationLayout;
    FOptions: TNavGroupOptions;
    FTarget: TVec2;
    // Requested versus effective destination.  When the requested point is
    // inside geometry, outside the map, or behind an unreachable wall, the
    // planner resolves it to the nearest landing reachable from the group.
    FResolvedTarget: TVec2;
    FTargetAdjusted: Boolean;
    FTargetInfo: string;
    // Strict formation seats are preferred.  When the landing area is too
    // narrow, occupied, or split by a wall, the planner keeps the order alive
    // and packs the remaining agents onto nearby reachable cells.  This is the
    // StarCraft-like "the command is always accepted" behavior.
    FAdaptiveSeating: Boolean;
    FRelaxedSlotCount: Integer;
    FAnchorPath: TV2L;
    FFlowField: TNavFlowField;
    FReferenceManager: TPolyPassManager;
    FBodyManager: TNavBioManager;
    FPlannedCount: Integer;
    FUnitPlanned: array of Boolean;
    FUnitTarget: array of TVec2;
    FUnitTargetValid: array of Boolean;
    FUnitArrived: array of Boolean;
    FUnitSettled: array of Boolean;
    FUnitStatus: array of string;
    FUnitHeading: array of TVec2;
    // Per-tick visuals for the new demo: actual steering target, remaining
    // nose-to-target angle and the speed factor applied by the turn model.
    FUnitDesiredHeading: array of TVec2;
    FUnitTurnError: array of TGeoFloat;
    FUnitThrottle: array of TGeoFloat;
    FUnitArc: array of TGeoFloat;
    FLaneLen: array of TGeoFloat;
    FUnitOriginalPhysics: array of TPhysicsPropertys;
    FUnitPhysicsSaved: array of Boolean;
    FUnitBlockedTicks: array of Integer;
    // Side the unit took the last time the direct step was blocked: +1 left,
    // -1 right, 0 none.  Keeping the side across frames is what stops the
    // steering from alternating left and right around a corner.
    FUnitSteerSide: array of Integer;
    // Low passed separation push.  The raw push is recomputed from live
    // positions every frame; feeding it straight into the heading makes the body
    // chase its neighbours' jitter, which reads as a left right shiver.
    FUnitPush: array of TVec2;
    FElapsed: Double;
    // A body that has been physically blocked next to its goal for a short
    // while is treated as settled.  This is the StarCraft crowd behavior: the
    // body stays where it is, the group does not wait for an impossible exact
    // slot, and no teleport is used.
    FSettledCount: Integer;
    // Number of consecutive controller ticks with every planned body stopped.
    // Completion waits two ticks so the body manager gets one stationary
    // collision pass before a group is disposed.
    FStationaryTicks: Integer;
    FActive: Boolean;
    FTimedOut: Boolean;
    FMarchMode: TNavGroupMarchMode;
    FGroupSearchCount: Integer;
    FUnitFallbackCount: Integer;
    FModeAttempts: Integer;
    FProgressCalls: Integer;
    FArrivedCount: Integer;
    FBlockedCount: Integer;
    // Human-readable diagnostics.  These are useful for headless tests and
    // for the debug overlay, but movement never depends on them.
    FLaneRejectInfo: string;
    FModeDiag: string;
    FColumnBuildInfo: string;
    FColumnMoveInfo: string;
    FColumnPushInfo: string;
    FFlowInfo: string;
    // Diagnostic guide streamlines traced through the shared field.  They are
    // not movement paths; they exist to draw and validate the route.
    FLanePaths: TCore_ListForObj;

    procedure ResetPlan;
    procedure ClearLanePaths;
    procedure RestoreAllPhysics;
    procedure ApplyTransitPhysics;
    function BuildBounds(const Target: TVec2; MaxRadius, CellSize: TGeoFloat;
      out Bounds: TRectV2): Boolean;
    function BuildGuidePath(Bio: TNavBio; const Target: TVec2;
      out Path: TV2L): Boolean;
    function ProjectSlotWithSeparation(Bio: TNavBio; const RawSlot: TVec2;
      AcceptedCount: Integer; out Q: TVec2): Boolean;
    function ResolveGroupSideLanding(const Requested, Candidate: TVec2;
      MaxRadius: TGeoFloat; out Q: TVec2): Boolean;
    function PathStaticClear(Bio: TNavBio; Path_: TV2L): Boolean;
    function StepStaticClear(Bio: TNavBio; const FromP, ToP: TVec2): Boolean;
    function SeparationPush(UnitIndex: Integer; const P: TVec2): TVec2;
    function FrontSpeedScale(UnitIndex: Integer; const P, Dir: TVec2): TGeoFloat;
    function TrySteerStep(Bio: TNavBio; const P, Dir: TVec2; Step: TGeoFloat;
      var PreferredSide: Integer; out NewP, ActualDir: TVec2): Boolean;
    procedure ArriveUnit(UnitIndex: Integer);
    function TrySettleCrowded(UnitIndex: Integer; Dist: TGeoFloat): Boolean;
    // Local escape heading for a body the walkability grid cannot serve where
    // it stands.  See the body for the two real situations this repairs.
    function TryFieldEscape(const P: TVec2; out Dir: TVec2): Boolean;
    procedure ResolveStationaryOverlaps;
    procedure ProgressFlowGroup(deltaTime: Double);
    function AllPlannedMovementDone: Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    { * Resolve the target to a reachable landing, build formation slots, one
      * shared flow field and diagnostic streamlines, then command the group. }
    function Plan(Bios: TCore_ListForObj; const Target: TVec2;
      const Options: TNavGroupOptions): Integer;

    procedure Progress(deltaTime: Double);
    procedure Stop;

    function Done: Boolean;
    function SlotForUnit(UnitIndex: Integer): TVec2;
    function LanePathForUnit(UnitIndex: Integer): TV2L;
    function QueueUnitAt(Rank: Integer): Integer;
    function UnitArcForUnit(UnitIndex: Integer): TGeoFloat;
    function UnitLaneLengthForUnit(UnitIndex: Integer): TGeoFloat;
    function UnitDesiredHeadingForUnit(UnitIndex: Integer): TVec2;
    function UnitTurnErrorForUnit(UnitIndex: Integer): TGeoFloat;
    function UnitThrottleForUnit(UnitIndex: Integer): TGeoFloat;
    function ColumnBlockForUnit(UnitIndex: Integer): string;
    function QueueStatusForUnit(UnitIndex: Integer): string;
    function TargetValidForUnit(UnitIndex: Integer): Boolean;
    function GetLanePathCount: Integer;
    function GetQueueCount: Integer;
    property LanePathCount: Integer read GetLanePathCount;

    property Bios: TCore_ListForObj read FBios;
    property Formation: TFormationLayout read FFormation;
    property AnchorPath: TV2L read FAnchorPath;
    property Target: TVec2 read FTarget;
    property EffectiveTarget: TVec2 read FResolvedTarget;
    property TargetAdjusted: Boolean read FTargetAdjusted;
    property TargetInfo: string read FTargetInfo;
    // True when at least one rigid formation slot had to be packed onto an
    // alternate reachable cell.  The order still covers every selected body.
    property AdaptiveSeating: Boolean read FAdaptiveSeating;
    property RelaxedSlotCount: Integer read FRelaxedSlotCount;
    property PlannedCount: Integer read FPlannedCount;
    property Active: Boolean read FActive;
    property TimedOut: Boolean read FTimedOut;
    property Options: TNavGroupOptions read FOptions write FOptions;
    property MarchMode: TNavGroupMarchMode read FMarchMode;
    property GroupSearchCount: Integer read FGroupSearchCount;
    property UnitFallbackCount: Integer read FUnitFallbackCount;
    property ModeAttempts: Integer read FModeAttempts;
    property QueueCount: Integer read GetQueueCount;
    property LaneRejectInfo: string read FLaneRejectInfo;
    property ModeDiag: string read FModeDiag;
    property ColumnBuildInfo: string read FColumnBuildInfo;
    property ColumnMoveInfo: string read FColumnMoveInfo;
    property ColumnPushInfo: string read FColumnPushInfo;
    // The live shared field.  The debug view uses it for the heat map and the
    // arrows; game code may read it but must not free it.
    property FlowField: TNavFlowField read FFlowField;
    property FlowInfo: string read FFlowInfo;
    property ArrivedCount: Integer read FArrivedCount;
    property SettledCount: Integer read FSettledCount;
    property BlockedCount: Integer read FBlockedCount;
    property ProgressCalls: Integer read FProgressCalls;
  end;

function DefaultNavGroupOptions: TNavGroupOptions;

implementation

const
  // Weight of the separation push on the steering direction.  Set to 1.25 to
  // let a crowd spread out while still heading for its seat.
  CGroupPushGain = 1.25;

function DefaultNavGroupOptions: TNavGroupOptions;
begin
  Result.Shape := fsGrid;
  Result.Spacing := 0;
  Result.FormationForward := NULLPoint;
  Result.SeparationGap := 2;
  Result.MaxPushPerFrame := 6;
  Result.ArrivalTolerance := 1.0;
  Result.Timeout := 60;
  Result.TurnAwareSteering := False;
end;

function PathLength(Path_: TV2L): TGeoFloat;
var
  I: Integer;
begin
  Result := 0;
  if Path_ = nil then
      Exit;
  for I := 1 to Path_.Count - 1 do
      Result := Result + PointDistance(Path_[I - 1]^, Path_[I]^);
end;

function RotateDirection(const Dir: TVec2; Radians: TGeoFloat): TVec2;
var
  C, S: TGeoFloat;
begin
  C := Cos(Radians);
  S := Sin(Radians);
  Result := Make2DPoint(Dir[0] * C - Dir[1] * S,
    Dir[0] * S + Dir[1] * C);
end;

function SafeNormalize(const V: TVec2; const Fallback: TVec2): TVec2;
var
  L: TGeoFloat;
begin
  L := Sqrt(Sqr(V[0]) + Sqr(V[1]));
  if L <= 1.0e-9 then
      Result := Fallback
  else
      Result := Make2DPoint(V[0] / L, V[1] / L);
end;

constructor TNavGroup.Create;
begin
  inherited Create;
  FBios := TCore_ListForObj.Create;
  FFormation := TFormationLayout.Create;
  FOptions := DefaultNavGroupOptions;
  FTarget := NULLPoint;
  FResolvedTarget := NULLPoint;
  FAnchorPath := TV2L.Create;
  FFlowField := TNavFlowField.Create;
  FReferenceManager := nil;
  FBodyManager := nil;
  FPlannedCount := 0;
  FAdaptiveSeating := False;
  FRelaxedSlotCount := 0;
  SetLength(FUnitPlanned, 0);
  SetLength(FUnitTarget, 0);
  SetLength(FUnitTargetValid, 0);
  SetLength(FUnitArrived, 0);
  SetLength(FUnitSettled, 0);
  SetLength(FUnitStatus, 0);
  SetLength(FUnitHeading, 0);
  SetLength(FUnitDesiredHeading, 0);
  SetLength(FUnitTurnError, 0);
  SetLength(FUnitThrottle, 0);
  SetLength(FUnitArc, 0);
  SetLength(FLaneLen, 0);
  SetLength(FUnitOriginalPhysics, 0);
  SetLength(FUnitPhysicsSaved, 0);
  SetLength(FUnitBlockedTicks, 0);
  SetLength(FUnitSteerSide, 0);
  SetLength(FUnitPush, 0);
  FElapsed := 0;
  FStationaryTicks := 0;
  FActive := False;
  FTimedOut := False;
  FMarchMode := gmmFormation;
  FGroupSearchCount := 0;
  FUnitFallbackCount := 0;
  FModeAttempts := 0;
  FProgressCalls := 0;
  FArrivedCount := 0;
  FBlockedCount := 0;
  FSettledCount := 0;
  FLaneRejectInfo := '';
  FModeDiag := '';
  FColumnBuildInfo := '';
  FColumnMoveInfo := '';
  FColumnPushInfo := '';
  FFlowInfo := '';
  FLanePaths := TCore_ListForObj.Create;
end;

destructor TNavGroup.Destroy;
begin
  Stop;
  ClearLanePaths;
  DisposeObject(FLanePaths);
  DisposeObject(FFlowField);
  DisposeObject(FAnchorPath);
  DisposeObject(FFormation);
  DisposeObject(FBios);
  inherited Destroy;
end;

procedure TNavGroup.ClearLanePaths;
begin
  while FLanePaths.Count > 0 do
    begin
      DisposeObject(TV2L(FLanePaths[0]));
      FLanePaths.Delete(0);
    end;
end;

procedure TNavGroup.ResetPlan;
begin
  FPlannedCount := 0;
  FBodyManager := nil;
  FAdaptiveSeating := False;
  FRelaxedSlotCount := 0;
  FElapsed := 0;
  FStationaryTicks := 0;
  FActive := False;
  FTimedOut := False;
  FAnchorPath.Clear;
  FBios.Clear;
  FMarchMode := gmmFormation;
  FGroupSearchCount := 0;
  FUnitFallbackCount := 0;
  FModeAttempts := 0;
  FProgressCalls := 0;
  FArrivedCount := 0;
  FBlockedCount := 0;
  FSettledCount := 0;
  FLaneRejectInfo := '';
  FModeDiag := '';
  FColumnBuildInfo := '';
  FColumnMoveInfo := '';
  FColumnPushInfo := '';
  FFlowInfo := '';
  SetLength(FUnitPlanned, 0);
  SetLength(FUnitTarget, 0);
  SetLength(FUnitTargetValid, 0);
  SetLength(FUnitArrived, 0);
  SetLength(FUnitSettled, 0);
  SetLength(FUnitStatus, 0);
  SetLength(FUnitHeading, 0);
  SetLength(FUnitDesiredHeading, 0);
  SetLength(FUnitTurnError, 0);
  SetLength(FUnitThrottle, 0);
  SetLength(FUnitArc, 0);
  SetLength(FLaneLen, 0);
  SetLength(FUnitOriginalPhysics, 0);
  SetLength(FUnitPhysicsSaved, 0);
  SetLength(FUnitBlockedTicks, 0);
  SetLength(FUnitSteerSide, 0);
  SetLength(FUnitPush, 0);
  ClearLanePaths;
end;

procedure TNavGroup.RestoreAllPhysics;
var
  I: Integer;
begin
  if Length(FUnitPhysicsSaved) = 0 then
      Exit;
  for I := 0 to Length(FUnitPhysicsSaved) - 1 do
    if FUnitPhysicsSaved[I] then
      begin
        TNavBio(FBios[I]).PhysicsPropertys := FUnitOriginalPhysics[I];
        FUnitPhysicsSaved[I] := False;
      end;
end;

procedure TNavGroup.ApplyTransitPhysics;
var
  I: Integer;
  Bio: TNavBio;
begin
  for I := 0 to FBios.Count - 1 do
    begin
      Bio := FBios[I] as TNavBio;
      Bio.stop;
      if Bio.IsStatic then
          Continue;
      FUnitOriginalPhysics[I] := Bio.PhysicsPropertys;
      FUnitPhysicsSaved[I] := True;
      // The group controller owns motion directly, so the movement engine is
      // stopped.  npIgnoreCollision is the explicit transit contract: the body
      // manager must not bounce a group member while it is being steered.
      Bio.PhysicsPropertys := Bio.PhysicsPropertys + [npIgnoreCollision];
    end;
end;

function TNavGroup.BuildBounds(const Target: TVec2; MaxRadius,
  CellSize: TGeoFloat; out Bounds: TRectV2): Boolean;
var
  SceneBox: TRectV2;
  MinX, MinY, MaxX, MaxY, Margin: TGeoFloat;
  I: Integer;
  P: TVec2;
  HasArea: Boolean;

  procedure Include(const V: TVec2);
  begin
    if V[0] < MinX then MinX := V[0];
    if V[0] > MaxX then MaxX := V[0];
    if V[1] < MinY then MinY := V[1];
    if V[1] > MaxY then MaxY := V[1];
  end;

begin
  Result := False;
  HasArea := False;
  MinX := 0; MinY := 0; MaxX := 0; MaxY := 0;

  if FReferenceManager <> nil then
    begin
      SceneBox := FReferenceManager.PolyManager.Scene.BoundBox;
      if (Abs(SceneBox[1][0] - SceneBox[0][0]) > 1.0) and
        (Abs(SceneBox[1][1] - SceneBox[0][1]) > 1.0) then
        begin
          MinX := Min(SceneBox[0][0], SceneBox[1][0]);
          MinY := Min(SceneBox[0][1], SceneBox[1][1]);
          MaxX := Max(SceneBox[0][0], SceneBox[1][0]);
          MaxY := Max(SceneBox[0][1], SceneBox[1][1]);
          HasArea := True;
        end;
    end;

  if not HasArea then
    begin
      if FBios.Count > 0 then
        begin
          P := TNavBio(FBios[0]).DirectPosition;
          MinX := P[0]; MaxX := P[0];
          MinY := P[1]; MaxY := P[1];
          for I := 1 to FBios.Count - 1 do
              Include(TNavBio(FBios[I]).DirectPosition);
        end
      else
        begin
          MinX := Target[0]; MaxX := Target[0];
          MinY := Target[1]; MaxY := Target[1];
        end;
      Include(Target);
      Margin := MaxRadius * 2 + CellSize * 3;
      MinX := MinX - Margin;
      MinY := MinY - Margin;
      MaxX := MaxX + Margin;
      MaxY := MaxY + Margin;
    end;

  if (MaxX - MinX <= 1.0) or (MaxY - MinY <= 1.0) then
      Exit;
  Bounds := MakeRectV2(MinX, MinY, MaxX, MaxY);
  Result := True;
end;

function TNavGroup.ResolveGroupSideLanding(const Requested, Candidate: TVec2;
  MaxRadius: TGeoFloat; out Q: TVec2): Boolean;
var
  I, LX, LY: Integer;
  Bio: TNavBio;
  Centroid, LC, Best: TVec2;
  SumX, SumY, Score, BestScore, NearRadius: TGeoFloat;
begin
  Result := False;
  Q := Candidate;
  if FBios.Count <= 0 then
      Exit;
  SumX := 0;
  SumY := 0;
  for I := 0 to FBios.Count - 1 do
    begin
      Bio := FBios[I] as TNavBio;
      SumX := SumX + Bio.DirectPosition[0];
      SumY := SumY + Bio.DirectPosition[1];
    end;
  Centroid := Make2DPoint(SumX / FBios.Count, SumY / FBios.Count);
  // A target that is already visible from the group centroid is on the same
  // side of the wall; keep the exact nearest landing.
  if not FReferenceManager.LineIntersect(0.5, Centroid, Candidate) then
      Exit;

  // The resolved target sits behind a wall as seen from the group.  Search
  // only cells immediately around the click, then pick the one that is both
  // near the click and near the group.  For a thin wall this naturally picks
  // the face on the group's side without forcing a long detour to a visible
  // point far away from the requested wall.
  NearRadius := MaxRadius * 3.0;
  Best := Candidate;
  BestScore := 1.0e30;
  for LY := 0 to FFlowField.Rows - 1 do
    for LX := 0 to FFlowField.Cols - 1 do
      begin
        if not FFlowField.CellReachable(LX, LY) then
            Continue;
        LC := FFlowField.CellCenterAt(LX, LY);
        if PointDistance(LC, Requested) > NearRadius then
            Continue;
        if PointDistance(LC, Candidate) > NearRadius * 1.5 then
            Continue;
        if not FReferenceManager.PointOk(MaxRadius, LC) then
            Continue;
        Score := PointDistance(LC, Requested) +
          0.10 * PointDistance(LC, Centroid);
        if Score < BestScore then
          begin
            BestScore := Score;
            Best := LC;
          end;
      end;
  if PointDistance(Best, Candidate) > 0.5 then
    begin
      Q := Best;
      Result := True;
    end;
end;

function TNavGroup.ProjectSlotWithSeparation(Bio: TNavBio;
  const RawSlot: TVec2; AcceptedCount: Integer; out Q: TVec2): Boolean;
var
  Best: TVec2;

  function AcceptedClear(const P: TVec2; Separated: Boolean): Boolean;
  var
    K: Integer;
    OtherP: TVec2;
    Gap: TGeoFloat;
  begin
    Result := True;
    for K := 0 to AcceptedCount - 1 do
      begin
        OtherP := FUnitTarget[K];
        if Separated then
            Gap := Bio.radius + (FBios[K] as TNavBio).radius + 0.5
        else
            Gap := Max(1.0, FFlowField.CellSize * 0.35);
        if PointDistance(P, OtherP) < Gap then
          begin
            Result := False;
            Exit;
          end;
      end;
  end;

  function FindLanding(const Query: TVec2; NeedLine, Separated: Boolean;
    out Landing: TVec2): Boolean;
  var
    LX, LY: Integer;
    LC: TVec2;
    LD, LScore, LBest: TGeoFloat;
  begin
    Result := False;
    Landing := Query;
    LBest := 1.0e30;
    for LY := 0 to FFlowField.Rows - 1 do
      for LX := 0 to FFlowField.Cols - 1 do
        begin
          if not FFlowField.CellReachable(LX, LY) then
              Continue;
          LC := FFlowField.CellCenterAt(LX, LY);
          if not Bio.PassManager.PointOk(Bio.radius, LC, FBios) then
              Continue;
          if NeedLine and Bio.PassManager.LineIntersect(0.5,
            FResolvedTarget, LC) then
              Continue;
          if not AcceptedClear(LC, Separated) then
              Continue;
          LD := PointDistance(LC, Query);
          // Keep fallback landings near the resolved target as well as the
          // requested slot.  This prevents a body from being sent to a far
          // cell on the wrong side of a wall just because that cell happened
          // to be nearest to its old formation point.
          LScore := LD + PointDistance(LC, FResolvedTarget) * 0.35;
          if LScore < LBest then
            begin
              LBest := LScore;
              Landing := LC;
              Result := True;
            end;
        end;
  end;

begin
  Result := False;
  Q := RawSlot;

  // First try the exact formation point.  This preserves the authored spacing
  // and avoids snapping a perfectly legal slot to the nearest cell centre.
  if Bio.PassManager.PointOk(Bio.radius, RawSlot, FBios) and
    (not Bio.PassManager.LineIntersect(Bio.radius, FResolvedTarget,
      RawSlot, FBios)) and AcceptedClear(RawSlot, True) then
    begin
      Q := RawSlot;
      Exit(True);
    end;

  // The raw slot is inside geometry, across a wall, or short of the required
  // spacing.  Try progressively softer landings instead of failing the entire
  // group.  This is what makes an unreachable click start a move in the demo:
  // the group still gets a real destination and every selected body gets a
  // reachable goal even when the requested formation footprint cannot fit.
  if FindLanding(RawSlot, True, True, Best) then
    begin
      Q := Best;
      Inc(FRelaxedSlotCount);
      Exit(True);
    end;
  // Prefer a cell that is on the same side of the wall as the resolved
  // landing even if the bodies must temporarily be packed tighter.  Choosing
  // a perfectly separated cell on the opposite side of a wall creates a long
  // detour (and, in a crowd, a permanently blocked body); that is not the
  // StarCraft behavior we want.
  if FindLanding(RawSlot, True, False, Best) then
    begin
      Q := Best;
      Inc(FRelaxedSlotCount);
      Exit(True);
    end;
  if FindLanding(RawSlot, False, False, Best) then
    begin
      Q := Best;
      Inc(FRelaxedSlotCount);
      Exit(True);
    end;
  if FindLanding(RawSlot, False, True, Best) then
    begin
      Q := Best;
      Inc(FRelaxedSlotCount);
      Exit(True);
    end;
  if FindLanding(FResolvedTarget, False, False, Best) then
    begin
      Q := Best;
      Inc(FRelaxedSlotCount);
      Exit(True);
    end;

  // Last-resort guarantee: the resolved target itself came from
  // NearestReachablePoint, so it is a legal landing even when every
  // separated cell around it is occupied.  Duplicate goals are acceptable;
  // soft separation will make the crowd fan out around the landing.
  Q := FResolvedTarget;
  Inc(FRelaxedSlotCount);
  Result := True;
  FTargetInfo := FTargetInfo + '; crowded landing fallback';
end;

function TNavGroup.PathStaticClear(Bio: TNavBio; Path_: TV2L): Boolean;
var
  I: Integer;
begin
  Result := False;
  if (Bio = nil) or (Path_ = nil) or (Path_.Count < 2) then
      Exit;
  for I := 0 to Path_.Count - 1 do
    if not Bio.PassManager.PointOk(Bio.radius, Path_[I]^, FBios) then
        Exit;
  for I := 1 to Path_.Count - 1 do
    if Bio.PassManager.LineIntersect(Bio.radius, Path_[I - 1]^, Path_[I]^,
      FBios) then
        Exit;
  Result := True;
end;

function TNavGroup.BuildGuidePath(Bio: TNavBio; const Target: TVec2;
  out Path: TV2L): Boolean;
var
  Raw, Simple: TV2L;
  Last: TVec2;
  MaxSteps: Integer;
begin
  Result := False;
  Path := nil;
  Raw := TV2L.Create;
  Simple := TV2L.Create;
  try
    MaxSteps := (FFlowField.Cols + FFlowField.Rows) * 2 + 8;
    if not FFlowField.TracePath(Bio.DirectPosition, MaxSteps, Raw) then
      begin
        FLaneRejectInfo := Format('unit trace failed at (%.2f,%.2f)',
          [Bio.DirectPosition[0], Bio.DirectPosition[1]]);
        Exit;
      end;
    if Raw.Count = 0 then
      begin
        FLaneRejectInfo := 'unit trace returned an empty path';
        Exit;
      end;
    Last := Raw[Raw.Count - 1]^;
    if PointDistance(Last, Target) > 1.0e-6 then
        Raw.Add(Target);
    if Raw.Count < 2 then
        Raw.Add(Target);
    if PathStaticClear(Bio, Raw) then
      begin
        Path := Raw;
        Raw := nil;
        Result := True;
        Exit;
      end;

    // The raw grid streamline is conservative but can zig-zag.  String
    // pulling removes redundant cells only when the shortcut is also valid.
    Simple.Assign(Raw);
    Level1OptimizationPath(Bio.PassManager, FBios, Simple, Bio.radius);
    if (Simple.Count >= 2) and PathStaticClear(Bio, Simple) then
      begin
        Path := Simple;
        Simple := nil;
        Result := True;
        Exit;
      end;

    // Final fallback: a direct clear line.  This covers a unit that starts
    // inside the goal cell where the trace has only two identical points.
    Simple.Clear;
    Simple.Add(Bio.DirectPosition);
    if PointDistance(Bio.DirectPosition, Target) > 1.0e-6 then
        Simple.Add(Target);
    if (Simple.Count >= 2) and PathStaticClear(Bio, Simple) then
      begin
        Path := Simple;
        Simple := nil;
        Result := True;
        Exit;
      end;

    FLaneRejectInfo := Format('unit guide rejected at (%.2f,%.2f)',
      [Bio.DirectPosition[0], Bio.DirectPosition[1]]);
  finally
    if Raw <> nil then
        DisposeObject(Raw);
    if Simple <> nil then
        DisposeObject(Simple);
  end;
end;

function TNavGroup.StepStaticClear(Bio: TNavBio; const FromP, ToP: TVec2): Boolean;
var
  Mid: TVec2;
begin
  // Steps are small (speed * frame time), so two circle samples plus the
  // current position prevent tunneling through the thin walls used in the
  // harness without rejecting a valid tangential slide along a wall.
  Mid := Make2DPoint((FromP[0] + ToP[0]) * 0.5, (FromP[1] + ToP[1]) * 0.5);
  Result := Bio.PassManager.PointOk(Bio.radius, Mid, FBios) and
    Bio.PassManager.PointOk(Bio.radius, ToP, FBios);
end;

function TNavGroup.SeparationPush(UnitIndex: Integer; const P: TVec2): TVec2;
var
  J: Integer;
  Other: TNavBio;
  Delta, Dir: TVec2;
  D, MinD, Weight, L: TGeoFloat;
  Angle: Double;
begin
  Result := NULLPoint;
  for J := 0 to FBios.Count - 1 do
    begin
      if J = UnitIndex then
          Continue;
      Other := FBios[J] as TNavBio;
      if Other.IsStatic then
          Continue;
      Delta := Vec2Sub(P, Other.DirectPosition);
      D := Sqrt(Sqr(Delta[0]) + Sqr(Delta[1]));
      MinD := (FBios[UnitIndex] as TNavBio).radius + Other.radius +
        Max(0.75, FOptions.SeparationGap);
      if D >= MinD then
          Continue;
      if D <= 1.0e-5 then
        begin
          Angle := UnitIndex * 2.399963229728653 + J * 0.7;
          Dir := Make2DPoint(Cos(Angle), Sin(Angle));
        end
      else
          Dir := Make2DPoint(Delta[0] / D, Delta[1] / D);
      // Quadratic falloff: the push starts at exactly zero when the bodies are
      // at the separation distance and grows smoothly.  A linear ramp has a
      // step at that boundary, and a body hovering on it would be nudged on and
      // off every other frame.
      Weight := (MinD - D) / MinD;
      Weight := Weight * Weight;
      Result := Make2DPoint(Result[0] + Dir[0] * Weight,
        Result[1] + Dir[1] * Weight);
    end;
  L := Sqrt(Sqr(Result[0]) + Sqr(Result[1]));
  if L > 1.0 then
      Result := Make2DPoint(Result[0] / L, Result[1] / L);
end;

function TNavGroup.FrontSpeedScale(UnitIndex: Integer; const P, Dir: TVec2): TGeoFloat;
var
  J: Integer;
  Other: TNavBio;
  Delta: TVec2;
  Along, Lateral, MinD, Scale: TGeoFloat;
begin
  Result := 1.0;
  for J := 0 to FBios.Count - 1 do
    begin
      if J = UnitIndex then
          Continue;
      Other := FBios[J] as TNavBio;
      if Other.IsStatic or ((J < Length(FUnitArrived)) and FUnitArrived[J]) then
          Continue;
      Delta := Vec2Sub(Other.DirectPosition, P);
      Along := Delta[0] * Dir[0] + Delta[1] * Dir[1];
      Lateral := Abs(Delta[0] * Dir[1] - Delta[1] * Dir[0]);
      MinD := (FBios[UnitIndex] as TNavBio).radius + Other.radius +
        Max(0.75, FOptions.SeparationGap);
      if (Along <= 0) or (Along > MinD * 1.5) or (Lateral > MinD * 0.8) then
          Continue;
      // A mild follower brake opens a gap before bodies overlap.  It never
      // goes to zero, so a stationary leader cannot freeze the column.
      Scale := Max(0.35, (Along - MinD * 0.55) / (MinD * 0.95));
      if Scale < Result then
          Result := Scale;
    end;
end;
function TNavGroup.TrySteerStep(Bio: TNavBio; const P, Dir: TVec2;
  Step: TGeoFloat; var PreferredSide: Integer;
  out NewP, ActualDir: TVec2): Boolean;
const
  { Escape ladder in degrees away from the desired direction.  The rungs are
    dense near zero so a body sliding along a wall keeps almost its full speed
    instead of jumping to a 25 degree crab step, and the ladder is ordered by
    deviation so the first clear rung is always the smallest correction. }
  RungDeg: array[0..10] of Double =
    (0, 8, 16, 26, 38, 52, 68, 86, 110, 140, 180);
var
  A, K, Side, SidesTried: Integer;
  BaseDir, TryDir, Candidate, LastDir: TVec2;
  Rad, Frac, Len: TGeoFloat;
  Ok: Boolean;
begin
  Result := False;
  NewP := P;
  ActualDir := Dir;
  BaseDir := SafeNormalize(Dir, Make2DPoint(1, 0));
  // Try the side the unit committed to last frame first.  Alternating the
  // escape side every frame is exactly the left right shimmy this solver has to
  // avoid, so the previous side wins ties.
  if PreferredSide < 0 then
      Side := -1
  else
      Side := 1;

  A := 0;
  while A <= High(RungDeg) do
    begin
      for SidesTried := 0 to 1 do
        begin
          if A = 0 then
            begin
              if SidesTried > 0 then
                  Continue;
              Rad := 0;
            end
          else if SidesTried = 0 then
              Rad := Side * RungDeg[A] * Pi / 180.0
          else
              Rad := -Side * RungDeg[A] * Pi / 180.0;
          TryDir := RotateDirection(BaseDir, Rad);
          // Shrink the step before widening the angle: a shorter legal step on
          // the desired line is a smoother answer than a long sideways one.
          Ok := False;
          for K := 0 to 3 do
            begin
              Frac := 1.0 / (1 shl K);
              Len := Step * Frac;
              if Len <= 1.0e-4 then
                  Continue;
              Candidate := Make2DPoint(P[0] + TryDir[0] * Len,
                P[1] + TryDir[1] * Len);
              if not StepStaticClear(Bio, P, Candidate) then
                  Continue;
              LastDir := TryDir;
              Ok := True;
              Break;
            end;
          if Ok then
            begin
              NewP := Candidate;
              ActualDir := LastDir;
              if Rad > 0 then
                  PreferredSide := 1
              else if Rad < 0 then
                  PreferredSide := -1;
              Result := True;
              Exit;
            end;
        end;
      Inc(A);
    end;
end;

procedure TNavGroup.ArriveUnit(UnitIndex: Integer);
var
  Bio: TNavBio;
  Slot, Q: TVec2;
begin
  if (UnitIndex < 0) or (UnitIndex >= FBios.Count) then
      Exit;
  Bio := FBios[UnitIndex] as TNavBio;
  if Bio.IsStatic then
    begin
      FUnitArrived[UnitIndex] := True;
      Exit;
    end;
  if (UnitIndex >= Length(FUnitTargetValid)) or
    (not FUnitTargetValid[UnitIndex]) then
      Exit;
  Slot := FUnitTarget[UnitIndex];

  // The tile may have become invalid because another body moved onto it.
  // Resolve the landing again against the live field before declaring arrival.
  if not Bio.PassManager.PointOk(Bio.radius, Slot, FBios) then
    begin
      if not FFlowField.NearestReachablePoint(Slot, Q) then
        begin
          FUnitStatus[UnitIndex] := 'arrival blocked: no free landing';
          Exit;
        end;
      Slot := Q;
      FUnitTarget[UnitIndex] := Slot;
    end;

  if PointDistance(Bio.DirectPosition, Slot) > 0.01 then
    begin
      if not Bio.PassManager.LineIntersect(Bio.radius, Bio.DirectPosition,
        Slot, FBios) then
          Bio.DirectPosition := Slot;
    end;
  // Never report arrival from a distant point.  The previous code marked a
  // unit arrived even when the final snap was rejected, leaving a body visibly
  // tens of units away from its slot while the group believed it was done.
  if PointDistance(Bio.DirectPosition, Slot) > Max(0.5, FOptions.ArrivalTolerance) then
    begin
      FUnitStatus[UnitIndex] := 'arrival pending: slot still out of tolerance';
      Exit;
    end;
  Bio.Movement.stop;
  if FUnitPhysicsSaved[UnitIndex] then
    begin
      Bio.PhysicsPropertys := FUnitOriginalPhysics[UnitIndex];
      FUnitPhysicsSaved[UnitIndex] := False;
    end;
  if not FUnitArrived[UnitIndex] then
    begin
      FUnitArrived[UnitIndex] := True;
      Inc(FArrivedCount);
    end;
  FUnitArc[UnitIndex] := FLaneLen[UnitIndex];
  FUnitStatus[UnitIndex] := 'arrived';
end;

function TNavGroup.TrySettleCrowded(UnitIndex: Integer;
  Dist: TGeoFloat): Boolean;
var
  Bio: TNavBio;
  Slot, P: TVec2;
  SettleLimit: TGeoFloat;
begin
  Result := False;
  if (UnitIndex < 0) or (UnitIndex >= FBios.Count) then
      Exit;
  if FUnitArrived[UnitIndex] then
      Exit;
  // Give the steering pass a moment to solve the local push.  A short block
  // during normal traffic must not freeze a body.  The counter is cumulative
  // blocked frames, not a consecutive streak: a body squeezed by a crowd can
  // alternate tiny successful nudges and hard blocks for a long time.
  if FUnitBlockedTicks[UnitIndex] < 180 then
      Exit;
  Bio := FBios[UnitIndex] as TNavBio;
  Slot := FUnitTarget[UnitIndex];
  P := Bio.DirectPosition;
  SettleLimit := Max(Bio.radius * 8.0, FFlowField.CellSize * 6.0);
  if Dist > SettleLimit then
      Exit;
  // Only settle if the goal itself is legal ground and no wall lies between
  // the body and that goal.  Other bodies may be the reason for the block;
  // that is exactly the crowd case this fallback handles.  A body stuck on
  // the wrong side of a wall keeps its order and keeps pathing.
  if not Bio.PassManager.PointOk(Bio.radius, Slot) then
      Exit;
  if Bio.PassManager.LineIntersect(0.5, P, Slot) then
      Exit;
  FUnitArrived[UnitIndex] := True;
  FUnitSettled[UnitIndex] := True;
  Inc(FArrivedCount);
  Inc(FSettledCount);
  Bio.Movement.stop;
  if FUnitPhysicsSaved[UnitIndex] then
    begin
      Bio.PhysicsPropertys := FUnitOriginalPhysics[UnitIndex];
      FUnitPhysicsSaved[UnitIndex] := False;
    end;
  FUnitStatus[UnitIndex] := 'settled: crowded landing';
  FUnitArc[UnitIndex] := FLaneLen[UnitIndex];
  Result := True;
end;

{ Escape heading for a body that the walkability grid cannot serve where it
  stands.  Two real situations produce this, and both used to freeze the body
  for the rest of the order:

  1. The body stands in a legal sliver that is thinner than one flow cell.  The
     body itself clears the wall, but the cell it sits in is marked blocked, so
     the field has no direction there.
  2. The body stands on another unit's goal cell.  The flood stops at a goal,
     so that cell legitimately has no flow vector and NextCell refuses to leave
     it.

  In both cases the body is not actually trapped, only the lookup at that exact
  point fails.  Ask the field for the nearest reachable cell, prefer its flow,
  and when that cell is itself a goal, aim at the neighbouring cell with the
  lowest distance.  The step itself is still validated by TrySteerStep, so this
  can never push a body through geometry. }
function TNavGroup.TryFieldEscape(const P: TVec2; out Dir: TVec2): Boolean;
var
  Q, C, Flow: TVec2;
  X, Y, NX, NY, DX, DY, BestX, BestY: Integer;
  D, BestD: Double;
begin
  Result := False;
  Dir := NULLPoint;
  if FFlowField = nil then
      Exit;
  // NearestReachablePoint keeps the exact point when it is already valid, so a
  // clear body is never teleported onto a cell centre by this path.
  if not FFlowField.NearestReachablePoint(P, Q) then
      Exit;
  // Only a local correction is allowed here; a far snap would steer the body
  // at a cell across a wall.
  if PointDistance(P, Q) > FFlowField.CellSize * 4.0 then
      Exit;

  if FFlowField.FlowAt(Q, Flow) then
    begin
      Dir := SafeNormalize(Flow, NULLPoint);
      if Sqrt(Sqr(Dir[0]) + Sqr(Dir[1])) > 0.5 then
        begin
          Result := True;
          Exit;
        end;
    end;

  // The cell is a goal cell (zero flow).  Leave it through the neighbour with
  // the smallest remaining distance instead of waiting for a vector that will
  // never exist.
  X := Trunc((Q[0] - FFlowField.MinX) / FFlowField.CellSize);
  Y := Trunc((Q[1] - FFlowField.MinY) / FFlowField.CellSize);
  BestD := 1.0e30;
  BestX := -1;
  BestY := -1;
  for DY := -1 to 1 do
    for DX := -1 to 1 do
      begin
        if (DX = 0) and (DY = 0) then
            Continue;
        NX := X + DX;
        NY := Y + DY;
        if (NX < 0) or (NY < 0) or (NX >= FFlowField.Cols) or
          (NY >= FFlowField.Rows) then
            Continue;
        if not FFlowField.CellWalkable(NX, NY) then
            Continue;
        D := FFlowField.CellDistance(NX, NY);
        if D >= 1.0e29 then
            Continue;
        if D < BestD then
          begin
            BestD := D;
            BestX := NX;
            BestY := NY;
          end;
      end;
  if BestX >= 0 then
    begin
      C := FFlowField.CellCenterAt(BestX, BestY);
      Dir := SafeNormalize(Vec2Sub(C, P), NULLPoint);
      Result := Sqrt(Sqr(Dir[0]) + Sqr(Dir[1])) > 0.5;
    end;
end;

procedure TNavGroup.ProgressFlowGroup(deltaTime: Double);
var
  I, J, DirA, DirB, K: Integer;
  Bio, Other: TNavBio;
  Slot, P, W, FlowDir, DirectDir, Push, Desired, NewP, ActualDir: TVec2;
  Dist, Remaining, Step, SpeedScale, LookAhead: TGeoFloat;
  DesiredAngle, MoveAngle, TurnErr, Throttle: TGeoFloat;
  HasDir, HasFlow, TurnAware: Boolean;
begin
  if deltaTime <= 0 then
      Exit;
  if Length(FUnitPlanned) < FBios.Count then
      Exit;

  TurnAware := FOptions.TurnAwareSteering;

  for I := 0 to FBios.Count - 1 do
    begin
      if (not FUnitPlanned[I]) or (not FUnitTargetValid[I]) then
          Continue;
      Bio := FBios[I] as TNavBio;
      if Bio.IsStatic or FUnitArrived[I] then
          Continue;

      Slot := FUnitTarget[I];
      P := Bio.DirectPosition;
      Dist := PointDistance(P, Slot);
      DirectDir := SafeNormalize(Vec2Sub(Slot, P), FUnitHeading[I]);
      if Dist <= Max(0.5, FOptions.ArrivalTolerance) then
        begin
          if TurnAware then
              Bio.SteerTowards(CalcAngle(NULLPoint, DirectDir), deltaTime);
          FUnitDesiredHeading[I] := DirectDir;
          FUnitTurnError[I] := AngleDistance(Bio.RollAngle,
            CalcAngle(NULLPoint, DirectDir));
          FUnitThrottle[I] := 1.0;
          ArriveUnit(I);
          Continue;
        end;

      DirectDir := SafeNormalize(Vec2Sub(Slot, P), FUnitHeading[I]);
      HasDir := False;
      HasFlow := False;
      FlowDir := NULLPoint;

      // A clear straight line is always the shortest local connection.  Do not
      // limit this to the immediate goal area: a member can be promoted into a
      // different slot by the shared field and then still owe its assigned
      // slot a long, completely open move.  The segment test remains the guard;
      // independent path searches are still never performed.
      if not Bio.PassManager.LineIntersect(Bio.radius, P, Slot, FBios) then
        begin
          FlowDir := DirectDir;
          HasDir := True;
        end
      else
        begin
          LookAhead := Max(FFlowField.CellSize * 7.0, Bio.radius * 4.0);
          if FFlowField.FlowWaypoint(P, LookAhead, W) then
            begin
              FlowDir := SafeNormalize(Vec2Sub(W, P), DirectDir);
              HasDir := True;
              HasFlow := True;
            end
          else if FFlowField.FlowAt(P, FlowDir) then
            begin
              HasDir := True;
              HasFlow := True;
            end;
        end;

      if not HasDir then
        begin
          if not Bio.PassManager.LineIntersect(Bio.radius, P, Slot, FBios) then
            begin
              FlowDir := DirectDir;
              HasDir := True;
            end
          else if TryFieldEscape(P, FlowDir) then
              // The grid could not serve this point, but the body is not
              // trapped: borrow the nearest reachable cell's heading.
              HasDir := True
          else
            begin
              if TrySettleCrowded(I, Dist) then
                  Continue;
              Inc(FUnitBlockedTicks[I]);
              Inc(FBlockedCount);
              FUnitStatus[I] := 'blocked: no flow direction';
              Continue;
            end;
        end;

      Push := SeparationPush(I, P);
      // Damp the push over time so a neighbour that sits exactly on the
      // separation distance cannot toggle the steering direction every frame.
      Push := Make2DPoint(FUnitPush[I][0] * 0.6 + Push[0] * 0.4,
        FUnitPush[I][1] * 0.6 + Push[1] * 0.4);
      FUnitPush[I] := Push;
      Desired := Make2DPoint(FlowDir[0] + Push[0] * CGroupPushGain,
        FlowDir[1] + Push[1] * CGroupPushGain);
      Desired := SafeNormalize(Desired, FlowDir);

      // A fixed weight blend of the last heading with the field direction: a
      // first order low pass on the steering direction that keeps normal motion
      // smooth.  A rate limited heading was tried and made units unable to
      // recover from a blocked step, so the blend stays.  A pure dead band was
      // also tried and made the steering stiffer without removing reversals.
      Desired := SafeNormalize(Make2DPoint(FUnitHeading[I][0] * 0.35 +
        Desired[0] * 0.65, FUnitHeading[I][1] * 0.35 + Desired[1] * 0.65),
        FlowDir);

      Remaining := Dist;
      Step := Bio.Movement.MoveSpeed * deltaTime;
      if Step <= 0 then
          Step := 0.1;
      SpeedScale := FrontSpeedScale(I, P, Desired);
      Throttle := 1.0;
      if TurnAware then
        begin
          DesiredAngle := CalcAngle(NULLPoint, Desired);
          TurnErr := AngleDistance(Bio.RollAngle, DesiredAngle);
          FUnitDesiredHeading[I] := Desired;
          FUnitTurnError[I] := TurnErr;
          if TurnErr > 2.0 then
            begin
              Throttle := EnsureRange(Bio.Movement.RollMoveThreshold,
                0.05, 1.0);
              if SpeedScale > Throttle then
                  SpeedScale := Throttle;
            end;
        end
      else
        begin
          FUnitDesiredHeading[I] := Desired;
          FUnitTurnError[I] := 0;
        end;
      FUnitThrottle[I] := SpeedScale;
      Step := Min(Step * SpeedScale, Remaining);
      if Step < 0.05 then
          Step := 0.05;

      if not TrySteerStep(Bio, P, Desired, Step, FUnitSteerSide[I], NewP, ActualDir) then
        begin
          if not TrySteerStep(Bio, P, FlowDir, Step, FUnitSteerSide[I], NewP, ActualDir) then
            begin
              if TrySettleCrowded(I, Dist) then
                  Continue;
              Inc(FUnitBlockedTicks[I]);
              Inc(FBlockedCount);
              FUnitStatus[I] := 'blocked: steering found no legal step';
              Continue;
            end;
        end;

      // FUnitBlockedTicks is cumulative on purpose; see TrySettleCrowded.
      Bio.DirectPosition := NewP;
      MoveAngle := CalcAngle(NULLPoint, ActualDir);
      { The nose always swings at the body's TurnSpeed, in both steering modes.
        Turn-aware steering decides whether translation is throttled while the
        body is still coming round (the throttle block above); it is not a
        licence to snap the pose.  The hard assignment that used to sit in the
        non turn aware branch is exactly why every corner looked like a flick of
        the head instead of a turn. }
      Bio.SteerTowards(MoveAngle, deltaTime);
      FUnitDesiredHeading[I] := ActualDir;
      if TurnAware then
          FUnitTurnError[I] := AngleDistance(Bio.RollAngle, MoveAngle)
      else
          FUnitTurnError[I] := 0;
      FUnitHeading[I] := ActualDir;
      FUnitArc[I] := Min(FLaneLen[I],
        FUnitArc[I] + PointDistance(P, NewP));
      FUnitStatus[I] := Format('flow d=%.1f spd=%.2f', [Dist, SpeedScale]);

      if PointDistance(NewP, Slot) <= Max(0.5, FOptions.ArrivalTolerance) then
        begin
          if not Bio.PassManager.LineIntersect(Bio.radius, NewP, Slot, FBios) then
              Bio.DirectPosition := Slot;
          ArriveUnit(I);
        end;
    end;

  // Hard separation is legal only when both bodies are already stopped.  The
  // group never pushes a body that is still in transit.
  if AllPlannedMovementDone then
      ResolveStationaryOverlaps;
end;

procedure TNavGroup.ResolveStationaryOverlaps;
var
  I, J, K, TryIndex, Pushed: Integer;
  A, B: TNavBio;
  Dir, Candidate: TVec2;
  D, MinD, StepLen, L: TGeoFloat;
  Free: Boolean;
begin
  for K := 0 to 2 do
    begin
      for I := 0 to FBios.Count - 1 do
        begin
          if (I >= Length(FUnitArrived)) or (not FUnitArrived[I]) then
              Continue;
          A := FBios[I] as TNavBio;
          if A.IsStatic then
              Continue;
          for J := 0 to FBios.Count - 1 do
            begin
              if I = J then
                  Continue;
              if (J >= Length(FUnitArrived)) or (not FUnitArrived[J]) then
                  Continue;
              B := FBios[J] as TNavBio;
              if B.IsStatic then
                  Continue;
              D := PointDistance(A.DirectPosition, B.DirectPosition);
              MinD := A.radius + B.radius;
              // Only resolve an actual overlap.  The extra comfort gap is a
              // steering preference, not a hard constraint; enforcing it here
              // pushed perfectly spaced formation slots apart every frame.
              if D >= MinD - 0.5 then
                  Continue;
              // Higher unit index yields.  The ordering is deterministic and
              // independent of frame timing, which prevents separation jitter.
              if I > J then
                  Pushed := I
              else
                  Pushed := J;
              A := FBios[Pushed] as TNavBio;
              B := FBios[I + J - Pushed] as TNavBio;
              Dir := SafeNormalize(Vec2Sub(A.DirectPosition, B.DirectPosition),
                Make2DPoint(1, 0));
              StepLen := Max(0.5, Min(A.radius, B.radius) * 0.05);
              for TryIndex := 1 to 30 do
                begin
                  Candidate := Make2DPoint(A.DirectPosition[0] + Dir[0] * StepLen * TryIndex,
                    A.DirectPosition[1] + Dir[1] * StepLen * TryIndex);
                  Free := A.PassManager.PointOk(A.radius, Candidate, FBios);
                  if Free then
                    begin
                      L := PointDistance(B.DirectPosition, Candidate);
                      if L >= A.radius + B.radius + 0.5 then
                        begin
                          A.DirectPosition := Candidate;
                          FUnitTarget[Pushed] := Candidate;
                          FUnitTargetValid[Pushed] := True;
                          FUnitStatus[Pushed] := 'separated';
                          Break;
                        end;
                    end;
                end;
            end;
        end;
    end;
end;

function TNavGroup.AllPlannedMovementDone: Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to FBios.Count - 1 do
    begin
      if (I >= Length(FUnitPlanned)) or (not FUnitPlanned[I]) then
          Continue;
      if (FBios[I] as TNavBio).IsStatic then
          Continue;
      if not FUnitArrived[I] then
          Exit(False);
    end;
end;

function TNavGroup.Plan(Bios: TCore_ListForObj; const Target: TVec2;
  const Options: TNavGroupOptions): Integer;
var
  I, AnchorIndex: Integer;
  Bio, RefBio: TNavBio;
  Params: TFormationParams;
  Bounds: TRectV2;
  SlotWorld, Projected, FreeTarget, GroupSide: TVec2;
  MaxRadius, CellSize, D, Dist: TGeoFloat;
  FlowDistance: Double;
  Starts: array of TVec2;
  FlowOK, ReachOK, FormationOK: Boolean;
  Path_, AnchorCopy: TV2L;
  ClosestDistance: TGeoFloat;
begin
  Result := 0;
  ResetPlan;
  FOptions := Options;
  FTarget := Target;
  FResolvedTarget := Target;
  FTargetAdjusted := False;
  FTargetInfo := '';

  if (Bios = nil) or (Bios.Count <= 0) then
    begin
      FTargetInfo := 'group plan: empty agent list';
      Exit;
    end;

  for I := 0 to Bios.Count - 1 do
    if Bios[I] is TNavBio then
      if FBios.IndexOf(Bios[I]) < 0 then
          FBios.Add(Bios[I]);
  if FBios.Count = 0 then
    begin
      FTargetInfo := 'group plan: no navigation bodies';
      Exit;
    end;

  RefBio := FBios[0] as TNavBio;
  FBodyManager := RefBio.Owner;
  FReferenceManager := RefBio.PassManager;
  if FReferenceManager.Count = 0 then
      FReferenceManager.Rebuild;

  MaxRadius := 0;
  for I := 0 to FBios.Count - 1 do
      MaxRadius := Max(MaxRadius, (FBios[I] as TNavBio).radius);

  // A smaller cell relative to the body radius gives robust narrow-passage
  // behavior; the field itself enlarges the cell if the scene is very large.
  CellSize := Max(4.0, MaxRadius * 0.8);
  if not BuildBounds(Target, MaxRadius, CellSize, Bounds) then
    begin
      FTargetInfo := 'group plan: cannot determine navigation bounds';
      Exit;
    end;

  if not FFlowField.Build(FReferenceManager, MaxRadius, FBios, Bounds, CellSize) then
    begin
      FTargetInfo := FFlowField.BuildInfo;
      Exit;
    end;
  FFlowInfo := FFlowField.BuildInfo;

  SetLength(Starts, FBios.Count);
  for I := 0 to FBios.Count - 1 do
      Starts[I] := (FBios[I] as TNavBio).DirectPosition;
  ReachOK := FFlowField.BuildReachability(Starts);
  if not ReachOK then
    begin
      FTargetInfo := 'group plan: no reachable start cell';
      Exit;
    end;

  // Resolve the requested destination against the group's actual connected
  // component.  This is the "nearest legal landing" rule, not a raw geometric
  // nearest-point projection that can land behind a wall.
  FlowOK := FFlowField.NearestReachablePoint(Target, FreeTarget);
  if not FlowOK then
    begin
      FTargetInfo := Format('target (%.2f,%.2f) has no reachable landing',
        [Target[0], Target[1]]);
      Exit;
    end;
  D := PointDistance(Target, FreeTarget);
  if D > 0.5 then
    begin
      FTargetAdjusted := True;
      FTargetInfo := Format('target moved (%.2f,%.2f)->(%.2f,%.2f) dist=%.2f',
        [Target[0], Target[1], FreeTarget[0], FreeTarget[1], D]);
    end
  else
      FTargetInfo := Format('target accepted (%.2f,%.2f)',
        [FreeTarget[0], FreeTarget[1]]);
  FResolvedTarget := FreeTarget;
  FTarget := FreeTarget;
  if (D <= MaxRadius * 3.0) and
    (FTargetAdjusted or (not FReferenceManager.PointOk(MaxRadius, Target))) then
    if ResolveGroupSideLanding(Target, FreeTarget, MaxRadius, GroupSide) then
      begin
        FResolvedTarget := GroupSide;
        FTarget := GroupSide;
        FTargetInfo := FTargetInfo + Format('; group-side landing (%.2f,%.2f)',
          [GroupSide[0], GroupSide[1]]);
      end;

  Params := DefaultFormationParams;
  Params.Shape := Options.Shape;
  Params.Spacing := Options.Spacing;
  Params.Forward := Options.FormationForward;
  FormationOK := FFormation.Build(FBios, FResolvedTarget, Params);
  if FormationOK then
      FormationOK := FFormation.AssignSlots;
  if not FormationOK then
    begin
      // A layout failure is no longer an order failure.  Every body will be
      // seated directly from the reachable landing field below.
      FTargetInfo := FTargetInfo + '; formation layout unavailable';
      Inc(FRelaxedSlotCount);
    end;

  SetLength(FUnitPlanned, FBios.Count);
  SetLength(FUnitTarget, FBios.Count);
  SetLength(FUnitTargetValid, FBios.Count);
  SetLength(FUnitArrived, FBios.Count);
  SetLength(FUnitSettled, FBios.Count);
  SetLength(FUnitStatus, FBios.Count);
  SetLength(FUnitHeading, FBios.Count);
  SetLength(FUnitDesiredHeading, FBios.Count);
  SetLength(FUnitTurnError, FBios.Count);
  SetLength(FUnitThrottle, FBios.Count);
  SetLength(FUnitArc, FBios.Count);
  SetLength(FLaneLen, FBios.Count);
  SetLength(FUnitOriginalPhysics, FBios.Count);
  SetLength(FUnitPhysicsSaved, FBios.Count);
  SetLength(FUnitBlockedTicks, FBios.Count);
  SetLength(FUnitSteerSide, FBios.Count);
  SetLength(FUnitPush, FBios.Count);

  ClosestDistance := 0;
  for I := 0 to FBios.Count - 1 do
    begin
      FUnitPlanned[I] := False;
      FUnitTargetValid[I] := False;
      FUnitArrived[I] := False;
      FUnitSettled[I] := False;
      FUnitStatus[I] := 'planned';
      FUnitHeading[I] := Make2DPoint(1, 0);
      FUnitDesiredHeading[I] := FUnitHeading[I];
      FUnitTurnError[I] := 0;
      FUnitThrottle[I] := 1.0;
      FUnitArc[I] := 0;
      FLaneLen[I] := 0;
      FUnitPhysicsSaved[I] := False;
      FUnitBlockedTicks[I] := 0;
      FUnitSteerSide[I] := 0;
      FUnitPush[I] := NULLPoint;
      Bio := FBios[I] as TNavBio;
      if FFormation.SlotIndexForUnit(I) < 0 then
        begin
          // Assignment failure must not reject the order.  The resolved target
          // is always a legal shared backup landing.
          SlotWorld := FResolvedTarget;
          Inc(FRelaxedSlotCount);
        end
      else
          SlotWorld := FFormation.SlotWorldForUnit(I);
      // A formation slot is a landing.  Preserve its exact geometry when it
      // is clear and separated; otherwise find the nearest reachable cell that
      // still respects inter-agent spacing.  ProjectSlotWithSeparation now
      // degrades to a packed landing instead of failing the whole group.
      if not ProjectSlotWithSeparation(Bio, SlotWorld, I, Projected) then
        begin
          Projected := FResolvedTarget;
          Inc(FRelaxedSlotCount);
        end;
      if PointDistance(SlotWorld, Projected) > 0.5 then
          ClosestDistance := Max(ClosestDistance, PointDistance(SlotWorld, Projected));
      FUnitTarget[I] := Projected;
      FUnitTargetValid[I] := True;
    end;
  if ClosestDistance > 0.5 then
      FTargetInfo := FTargetInfo + Format('; slots shifted max=%.2f', [ClosestDistance]);
  if FRelaxedSlotCount > 0 then
    begin
      FAdaptiveSeating := True;
      FTargetInfo := FTargetInfo + Format('; packed landing=%d/%d',
        [FRelaxedSlotCount, FBios.Count]);
    end;

  // One multi-source Dijkstra from every formation slot is the actual group
  // search.  There is no per-agent A* and no per-agent fallback.
  Inc(FGroupSearchCount);
  if not FFlowField.BuildFlow(FUnitTarget) then
    begin
      // A crowded fallback can map several goals to one cell, but the resolved
      // target itself is guaranteed walkable.  Retry with that shared landing
      // before rejecting anything.
      for I := 0 to FBios.Count - 1 do
          FUnitTarget[I] := FResolvedTarget;
      if not FFlowField.BuildFlow(FUnitTarget) then
        begin
          FTargetInfo := 'group plan: shared flow field failed';
          Exit;
        end;
    end;
  for I := 0 to FBios.Count - 1 do
    begin
      if not FFlowField.DistanceAt((FBios[I] as TNavBio).DirectPosition,
        FlowDistance) then
        begin
          // A body can be standing on a cell centre that is blocked while its
          // actual circle is still clear.  Reachability was seeded from the
          // same bodies above, so do not turn this cell-centre mismatch into a
          // dead command.  Keep the order and let the mover resolve its first
          // legal step through the same field.
          FTargetInfo := FTargetInfo + Format('; unit %d starts off-grid', [I]);
        end;
    end;

  // Trace one representative route from the farthest start and one guide for
  // every unit.  These are diagnostics only; all motion reads the same field.
  AnchorIndex := 0;
  D := -1;
  for I := 0 to FBios.Count - 1 do
    begin
      if FFlowField.DistanceAt((FBios[I] as TNavBio).DirectPosition,
        FlowDistance) then
        begin
          Dist := FlowDistance;
          if Dist > D then
            begin
              D := Dist;
              AnchorIndex := I;
            end;
        end;
    end;
  Path_ := nil;
  if not BuildGuidePath(FBios[AnchorIndex] as TNavBio,
    FUnitTarget[AnchorIndex], Path_) then
    begin
      // Guide streamlines are diagnostics only.  A trace can legitimately fail
      // when a body starts on a blocked cell centre beside a wall, but that is
      // not a reason to reject an otherwise valid shared-field order.
      FModeDiag := FLaneRejectInfo;
      Path_ := TV2L.Create;
      Path_.Add((FBios[AnchorIndex] as TNavBio).DirectPosition);
      Path_.Add(FUnitTarget[AnchorIndex]);
    end;
  try
    AnchorCopy := TV2L.Create;
    try
      AnchorCopy.Assign(Path_);
      FAnchorPath.Assign(AnchorCopy);
    finally
      DisposeObject(AnchorCopy);
    end;
    FLaneLen[AnchorIndex] := PathLength(Path_);
    FLanePaths.Add(Path_);
    Path_ := nil;
  finally
    if Path_ <> nil then
        DisposeObject(Path_);
  end;

  for I := 0 to FBios.Count - 1 do
    begin
      if I = AnchorIndex then
          Continue;
      if not BuildGuidePath(FBios[I] as TNavBio, FUnitTarget[I], Path_) then
        begin
          // Same rule as the anchor: keep the order alive.  The guide is only
          // an overlay; movement still reads the shared flow field.
          FModeDiag := FLaneRejectInfo;
          Path_ := TV2L.Create;
          Path_.Add((FBios[I] as TNavBio).DirectPosition);
          Path_.Add(FUnitTarget[I]);
        end;
      FLaneLen[I] := PathLength(Path_);
      FLanePaths.Add(Path_);
      Path_ := nil;
    end;
  // Keep diagnostics and tests stable even when an anchor happens to be the
  // only unit or a path consists of a single repeated point.
  if FAnchorPath.Count < 2 then
    begin
      FAnchorPath.Clear;
      FAnchorPath.Add((FBios[AnchorIndex] as TNavBio).DirectPosition);
      FAnchorPath.Add(FUnitTarget[AnchorIndex]);
    end;

  FMarchMode := gmmFormation;
  FModeAttempts := 1;
  FUnitFallbackCount := 0;
  for I := 0 to FBios.Count - 1 do
      FUnitPlanned[I] := True;
  FPlannedCount := FBios.Count;
  ApplyTransitPhysics;
  FActive := FPlannedCount > 0;
  Result := FPlannedCount;
  FFlowInfo := Format('%s; goals=%d; anchor=%d; lanes=%d',
    [FFlowField.BuildInfo, FBios.Count, AnchorIndex, FLanePaths.Count]);
end;

procedure TNavGroup.Progress(deltaTime: Double);
begin
  Inc(FProgressCalls);
  if not FActive then
      Exit;
  if deltaTime > 0 then
      FElapsed := FElapsed + deltaTime;
  ProgressFlowGroup(deltaTime);
  if AllPlannedMovementDone then
      Inc(FStationaryTicks)
  else
      FStationaryTicks := 0;
end;

procedure TNavGroup.Stop;
var
  I: Integer;
begin
  if Length(FUnitPlanned) > 0 then
    for I := 0 to FBios.Count - 1 do
      begin
        if (I >= Length(FUnitPlanned)) or (not FUnitPlanned[I]) then
            Continue;
        if FUnitPhysicsSaved[I] then
          begin
            TNavBio(FBios[I]).PhysicsPropertys := FUnitOriginalPhysics[I];
            FUnitPhysicsSaved[I] := False;
          end;
        TNavBio(FBios[I]).stop;
      end;
  FActive := False;
end;

function TNavGroup.Done: Boolean;
var
  I, J, K: Integer;
  Bio, Other: TNavBio;
  Slot: TVec2;
  D, Tolerance: TGeoFloat;
begin
  if not FActive then
      Exit(True);
  if (FOptions.Timeout > 0) and (FElapsed >= FOptions.Timeout) then
    begin
      FTimedOut := True;
      Stop;
      Exit(True);
    end;

  Tolerance := FOptions.ArrivalTolerance;
  if Tolerance <= 0 then
      Tolerance := 1.0;
  if FStationaryTicks < 2 then
      Exit(False);

  for I := 0 to FBios.Count - 1 do
    begin
      if (I >= Length(FUnitPlanned)) or (not FUnitPlanned[I]) then
          Continue;
      Bio := FBios[I] as TNavBio;
      if Bio.IsStatic then
          Continue;
      if not FUnitArrived[I] then
          Exit(False);
      if (I >= Length(FUnitTargetValid)) or (not FUnitTargetValid[I]) then
          Continue;
      Slot := FUnitTarget[I];
      D := PointDistance(Bio.DirectPosition, Slot);
      if (I < Length(FUnitSettled)) and FUnitSettled[I] then
        begin
          // A crowded body may settle short of the exact slot.  It still has
          // to be genuinely near the landing; a body left across a wall does
          // not qualify.
          if D > Max(Bio.radius * 8.0, FFlowField.CellSize * 6.0) then
              Exit(False);
          Continue;
        end;
      if D > Tolerance then
          Exit(False);
    end;

  // Do not finish while a stopped group member is embedded in another stopped
  // body.  Moving external bodies are exempt; transit collision is ignored by
  // the group contract.
  if FBodyManager <> nil then
    for I := 0 to FBios.Count - 1 do
      begin
        if (I >= Length(FUnitPlanned)) or (not FUnitPlanned[I]) then
            Continue;
        Bio := FBios[I] as TNavBio;
        if Bio.IsStatic then
            Continue;
        // A body that settled into a crowd is allowed to remain packed; the
        // order is complete and the body is visually next to its landing.
        if (I < Length(FUnitSettled)) and FUnitSettled[I] then
            Continue;
        for J := 0 to FBodyManager.Count - 1 do
          begin
            Other := FBodyManager.Items[J];
            if (Other = Bio) or Other.Movement.Active then
                Continue;
            K := FBios.IndexOf(Other);
            if (K >= 0) and (K < Length(FUnitSettled)) and
              FUnitSettled[K] then
                Continue;
            if PointDistance(Bio.DirectPosition, Other.DirectPosition) <
              Bio.radius + Other.radius - 0.5 then
                Exit(False);
          end;
      end;
  Result := True;
end;

function TNavGroup.SlotForUnit(UnitIndex: Integer): TVec2;
begin
  if (UnitIndex >= 0) and (UnitIndex < Length(FUnitTargetValid)) and
    FUnitTargetValid[UnitIndex] then
      Result := FUnitTarget[UnitIndex]
  else
      Result := FFormation.SlotWorldForUnit(UnitIndex);
end;

function TNavGroup.LanePathForUnit(UnitIndex: Integer): TV2L;
begin
  if (UnitIndex >= 0) and (UnitIndex < FLanePaths.Count) then
      Result := TV2L(FLanePaths[UnitIndex])
  else
      Result := nil;
end;

function TNavGroup.GetLanePathCount: Integer;
begin
  Result := FLanePaths.Count;
end;

function TNavGroup.GetQueueCount: Integer;
begin
  Result := 0;
end;

function TNavGroup.QueueUnitAt(Rank: Integer): Integer;
begin
  Result := -1;
end;

function TNavGroup.UnitArcForUnit(UnitIndex: Integer): TGeoFloat;
begin
  if (UnitIndex >= 0) and (UnitIndex < Length(FUnitArc)) then
      Result := FUnitArc[UnitIndex]
  else
      Result := 0;
end;

function TNavGroup.UnitLaneLengthForUnit(UnitIndex: Integer): TGeoFloat;
begin
  if (UnitIndex >= 0) and (UnitIndex < Length(FLaneLen)) then
      Result := FLaneLen[UnitIndex]
  else
      Result := 0;
end;

function TNavGroup.UnitDesiredHeadingForUnit(UnitIndex: Integer): TVec2;
begin
  if (UnitIndex >= 0) and (UnitIndex < Length(FUnitDesiredHeading)) then
      Result := FUnitDesiredHeading[UnitIndex]
  else
      Result := NULLPoint;
end;

function TNavGroup.UnitTurnErrorForUnit(UnitIndex: Integer): TGeoFloat;
begin
  if (UnitIndex >= 0) and (UnitIndex < Length(FUnitTurnError)) then
      Result := FUnitTurnError[UnitIndex]
  else
      Result := 0;
end;

function TNavGroup.UnitThrottleForUnit(UnitIndex: Integer): TGeoFloat;
begin
  if (UnitIndex >= 0) and (UnitIndex < Length(FUnitThrottle)) then
      Result := FUnitThrottle[UnitIndex]
  else
      Result := 1.0;
end;

function TNavGroup.ColumnBlockForUnit(UnitIndex: Integer): string;
begin
  if (UnitIndex >= 0) and (UnitIndex < Length(FUnitStatus)) then
      Result := FUnitStatus[UnitIndex]
  else
      Result := '';
end;

function TNavGroup.QueueStatusForUnit(UnitIndex: Integer): string;
begin
  Result := ColumnBlockForUnit(UnitIndex);
end;

function TNavGroup.TargetValidForUnit(UnitIndex: Integer): Boolean;
begin
  Result := (UnitIndex >= 0) and (UnitIndex < Length(FUnitTargetValid)) and
    FUnitTargetValid[UnitIndex];
end;

end.
