{ ****************************************************************************** }
{ * Navigation sturctor                                                        * }
{ ****************************************************************************** }
unit GW.Nav.Pass;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils, Z.Core, Math, Z.Geometry2D, GW.Nav.Polygon, Z.MovementEngine;

{ * Heading convention of the whole navigation layer.
  *
  * A heading is a CalcAngle() value: 0 points up (-Y), +90 points left (-X),
  * 180 points down (+Y) and -90 points right (+X).  The world is a top down
  * screen frame, so +Y grows downwards and the angle grows counter clockwise
  * on screen.
  *
  * PointRotation() does not use that convention: it measures from three
  * o'clock and mirrors X, which is exactly why Z.Geometry3D.FinalAngle4FMX()
  * exists.  Hand written trigonometry such as (Sin(a), -Cos(a)) is the
  * mirrored copy of the heading; it is a real bug, not a stylistic choice,
  * because the nose then points sideways for every diagonal heading.
  * NavHeadingVector() below is the one definition every caller must use. }
function NavHeadingVector(const Angle: TGeoFloat): TVec2;

type
  TPolyPassManager = class;
  TBasePass = class;
  TNavBio = class;
  TNavBioManager = class;

  TPassState = record
    Owner: TBasePass;
    passed: TBasePass;
    State: Integer;

    function Enabled: Boolean; overload;
    function Enabled(ignore: TCore_ListForObj): Boolean; overload;
  end;

  PPassState = ^TPassState;

  TBasePass = class(TCore_Object_Intermediate)
  private
    FDataList: TCore_List;
    FOwner: TPolyPassManager;
    FPassIndex: Integer;
    function GetData(index: Integer): PPassState;
    function GetState(index: Integer): Integer;
    procedure SetState(index: Integer; const Value: Integer);
  public
    constructor Create(Owner_: TPolyPassManager);
    destructor Destroy; override;

    procedure ClearPass;

    procedure Add(Pass_: TBasePass);
    procedure Delete; overload;
    procedure Delete(idx: Integer); overload;
    procedure Delete(Pass_: TBasePass); overload;
    function Count: Integer;
    function Exists(Pass_: TBasePass): Boolean;
    function IndexOf(Pass_: TBasePass): Integer;

    procedure BuildPass(ExpandDist_: TGeoFloat); virtual; abstract;
    function Pass(Pass_: TBasePass): Boolean; virtual; abstract;
    function GetPosition: TVec2; virtual; abstract;
    property Position: TVec2 read GetPosition;

    property State[index: Integer]: Integer read GetState write SetState;
    property Data[index: Integer]: PPassState read GetData; default;
    property PassIndex: Integer read FPassIndex write FPassIndex;

    property Owner: TPolyPassManager read FOwner;
  end;

  TPointPass = class(TBasePass)
  private
    FPoint: TVec2;
  public
    constructor Create(Owner_: TPolyPassManager; APoint: TVec2);
    procedure BuildPass(ExpandDist_: TGeoFloat); override;
    function Pass(Pass_: TBasePass): Boolean; override;
    function GetPosition: TVec2; override;
  end;

  TPolyPass = class(TBasePass)
  private
    FPoly: TPolyManagerChildren;
    FPolyIndex: Integer;
    FExtandDistance: TGeoFloat;
    FCachePoint: TVec2;
  public
    constructor Create(Owner_: TPolyPassManager; Poly_: TPolyManagerChildren; APolyIndex: Integer; ExpandDist_: TGeoFloat);
    procedure BuildPass(ExpandDist_: TGeoFloat); override;
    function Pass(Pass_: TBasePass): Boolean; override;
    function GetPosition: TVec2; override;
  end;

  TNavigationBioPass = class(TBasePass)
  private
    FNavBio: TNavBio;
    FNavBioIndex: Integer;
    FExtandDistance: TGeoFloat;
    FFastEdgePass: Boolean;
    FNeedUpdate: Boolean;
  public
    constructor Create(Owner_: TPolyPassManager;
      ANavBio: TNavBio; ANavBioIndex: Integer; ExpandDist_: TGeoFloat; AFastEdgePass: Boolean);
    destructor Destroy; override;
    procedure BuildPass(ExpandDist_: TGeoFloat); override;
    function Pass(Pass_: TBasePass): Boolean; override;
    function GetPosition: TVec2; override;
  end;

  TPolyPassManager = class(TCore_Object_Intermediate)
  private type
    TCacheState = (csNoCompute, csYes, csNo);
    TIntersectCache = array of array of array of array of TCacheState;
    TPointInCache = array of array of TCacheState;
  private
    FPolyManager: TPolyManager;
    FNavBioManager: TNavBioManager;

    FPassList: TCore_ListForObj;
    FExtandDistance: TGeoFloat;
    FPassStateIncremental: Integer;
  private
    FIntersectCache: TIntersectCache;
    FPointInCache: TPointInCache;
  protected
    function GetPass(index: Integer): TBasePass;
  public
    constructor Create(PolyManager_: TPolyManager; NavBioManager_: TNavBioManager; ExpandDistance_: TGeoFloat);
    destructor Destroy; override;

    function PointOk(ExpandDist_: TGeoFloat; pt: TVec2): Boolean; overload;
    // include dynamic poly,ignore object
    function PointOk(ExpandDist_: TGeoFloat; pt: TVec2; ignore: TCore_ListForObj): Boolean; overload;

    function LineIntersect(ExpandDist_: TGeoFloat; lb, le: TVec2): Boolean; overload;
    // include dynamic poly,ignore object
    function LineIntersect(ExpandDist_: TGeoFloat; lb, le: TVec2; ignore: TCore_ListForObj): Boolean; overload;

    function PointOnCache(ExpandDist_: TGeoFloat; poly1: TPolyManagerChildren; idx1: Integer): Boolean;
    function LineIntersectCache(ExpandDist_: TGeoFloat;
      poly1: TPolyManagerChildren; idx1: Integer; poly2: TPolyManagerChildren; idx2: Integer): Boolean;

    function ExistsNavBio(NavBio: TNavBio): Boolean;
    procedure AddNavBio(NavBio: TNavBio);
    // fast add navBio can auto build Pass for self
    procedure AddFastNavBio(NavBio: TNavBio);
    procedure DeleteNavBio(NavBio: TNavBio);

    procedure BuildNavBioPass;
    procedure BuildPass;
    procedure Rebuild;

    property ExtandDistance: TGeoFloat read FExtandDistance;
    function NewPassStateIncremental: Integer;

    function Add(Conn_: TBasePass; const NowBuildPass: Boolean): Integer;
    procedure Delete(idx: Integer); overload;
    procedure Delete(Conn_: TBasePass); overload;
    procedure Clear;
    function Count: Integer;
    function IndexOf(b: TBasePass): Integer;
    property Pass[index: Integer]: TBasePass read GetPass; default;

    function TotalPassNodeCount: Integer;

    property PolyManager: TPolyManager read FPolyManager;
    property NavBioManager: TNavBioManager read FNavBioManager;
  end;

  TNavState = (nsStop, nsRun, nsPause, nsStatic);
  TPhysicsPropertys = set of (npNoBounce, npIgnoreCollision, npFlight);
  TChangeSource = (csBounce, csRun, csGroupRun, csInit, csExternal);
  TLastState = (lsDetectPoint, lsDirectLerpTo, lsProcessBounce, lsIgnore);

  TNavBioProcessState = record
  private
    FLastState: TLastState;
    procedure SetLastState(const Value: TLastState);
  public
    Owner: TNavBio;
    LerpTo: TVec2;
    LerpSpeed: TGeoFloat;
    Timer: Double;
    PositionChanged: Boolean;
    ChangeSource: TChangeSource;
    LastProcessed: Boolean;
    LastStateBounceWaitTime: Double;

    property LastState: TLastState read FLastState write SetLastState;
    procedure Init(Owner_: TNavBio);
    procedure ReleaseSelf;
  end;

  PNavBioProcessState = ^TNavBioProcessState;

  INavBioNotifyInterface = interface
    procedure DoRollAngleStart(Sender: TNavBio);
    procedure DoMovementStart(Sender: TNavBio; ToPosition: TVec2);
    procedure DoMovementOver(Sender: TNavBio);
    procedure DoMovementProcess(deltaTime: Double);
  end;

  TNavBio = class(TCore_InterfacedObject_Intermediate, IMovementEngineInterface)
  private
    FOwner: TNavBioManager;
    FPassManager: TPolyPassManager;
    // in Pass manager
    FEdgePassList: TCore_ListForObj;
    FPosition: TVec2;
    FRollAngle: TGeoFloat;
    FRadius: TGeoFloat;
    FMovement: TMovementEngine;
    FMovementPath: TV2L;
    FState: TNavState;
    FPhysicsPropertys: TPhysicsPropertys;
    FInternalStates: TNavBioProcessState;
    FNotifyIntf: INavBioNotifyInterface;
    { * Nearest point around From_ that this body may legally occupy, searched
      * on rings out to MaxDist.  Gate is the clearance the point has to keep;
      * callers pass one unit more than the pass manager expands by, so the
      * chosen point is strictly outside the no-go band and the graph can link
      * an edge to it.  Ignore_ lists the bodies to skip, which is always at
      * least the body itself.
      *
      * A body can come to rest legally inside another body's clearance: it can
      * be squeezed between a pillar and a wall, pushed there by the crowd, or
      * stop one unit short of a pillar because arrival tolerance is wider than
      * the clearance.  The pass search refuses to start from an illegal cell,
      * and that refusal is what used to turn "click a new destination" into
      * "the unit stands still for the rest of the match".  The order is the
      * player's, so instead of dropping it the body launches from the nearest
      * legal cell and walks the short gap on its own feet. }
    function FindLaunchPoint(const From_: TVec2; MaxDist, Gate: TGeoFloat;
      Ignore_: TCore_ListForObj; out P: TVec2): Boolean;
  protected
    // Z.MovementEngine interface
    function GetPosition: TVec2;
    procedure SetPosition(const Value: TVec2);
    function GetRollAngle: TGeoFloat;
    procedure SetRollAngle(const Value: TGeoFloat);
    procedure DoStartMovement;
    procedure DoMovementDone;
    procedure DoRollMovementStart;
    procedure DoRollMovementOver;
    procedure DoLoop;
    procedure DoStop;
    procedure DoPause;
    procedure DoResume;
    procedure DoMovementStepChange(OldStep, NewStep: TMovementStepData);
  protected
    // return True so now execute smooth lerpto
    function SmoothBouncePosition(const OldPos: TVec2; var NewPos, NewLerpPos: TVec2): Boolean;
    procedure SetDirectPosition(const Value: TVec2);
    procedure SetState(const Value: TNavState);
    procedure SetPhysicsPropertys(const Value: TPhysicsPropertys);
    function GetSlices: Integer;
    function GetHeadingVector: TVec2;
    function GetTurnSpeed: TGeoFloat;
    procedure SetTurnSpeed(const Value: TGeoFloat);
  protected
    FCollisionList: TCore_ListForObj;
    procedure LinkCollision(p: TNavBio; const Associated: Boolean);
    procedure UnLinkCollision(p: TNavBio; const Associated: Boolean);
  public
    constructor Create(Owner_: TNavBioManager; PassManager_: TPolyPassManager);
    destructor Destroy; override;

    procedure DirectionTo(ToPosition: TVec2);
    function MovementTo(ToPosition: TVec2): Boolean;
    { * Follow a path that was planned by an external group planner.  The path
      * is copied into FMovementPath unless the caller passed that same object.
      * A path must contain at least two points; the first point may differ
      * from the current position and TMovementEngine will close that gap. }
    function FollowPath(const Path_: TV2L): Boolean;
    procedure stop;
    procedure Hold;

    function GetBouncePosition(const OldPos: TVec2; var NewPos: TVec2): Boolean;
    procedure ProcessBounce(p1: TNavBio; deltaTime: Double);
    procedure Progress(deltaTime: Double);

    function IsPause: Boolean;
    function IsStop: Boolean;
    function IsStatic: Boolean;
    function IsRun: Boolean;
    function IsFlight: Boolean;
    property IsActived: Boolean read FInternalStates.PositionChanged;

    function CanBounce: Boolean;
    function CanCollision: Boolean;

    procedure Collision(Trigger: TNavBio); virtual;
    procedure UnCollision(Trigger: TNavBio); virtual;

    property Owner: TNavBioManager read FOwner;
    property PassManager: TPolyPassManager read FPassManager;

    property State: TNavState read FState write SetState;
    property DirectState: TNavState read FState write FState;
    property PhysicsPropertys: TPhysicsPropertys read FPhysicsPropertys write SetPhysicsPropertys;

    property Position: TVec2 read GetPosition write SetPosition;
    property DirectPosition: TVec2 read GetPosition write SetDirectPosition;
    property RollAngle: TGeoFloat read GetRollAngle write SetRollAngle;

    { * Unit vector of the current drawing heading.  Anything that treats the
      * body as a directed object (nose, facing cone, muzzle offset) must use
      * this instead of converting RollAngle by hand.
      * NoseTip() returns the world point Distance away along that heading. }
    property HeadingVector: TVec2 read GetHeadingVector;
    function NoseTip(Distance: TGeoFloat): TVec2;

    { * The one knob for how fast this body may swing its nose, in degrees per
      * second.  It is a named view of Movement.RollSpeed, which is the single
      * source of truth: the engine turns the body whenever the engine is the one
      * moving it (MovementTo and FollowPath), while Z.Nav.Group turns it through
      * SteerTowards() when the group owns the step.  Two independent numbers
      * would let the nose speed change depending on which layer happened to move
      * the body that tick.  Zero means "teleport the pose", as the engine reads
      * it; that is for placing static props, never for a walking body. }
    property TurnSpeed: TGeoFloat read GetTurnSpeed write SetTurnSpeed;

    { * Rotate the heading toward TargetAngle by at most TurnSpeed * DeltaTime.
      * Movement logic must call this instead of assigning RollAngle: a direct
      * assignment is a teleport of the pose and produces the instant-snap turn
      * that looks wrong on screen. }
    procedure SteerTowards(TargetAngle: TGeoFloat; DeltaTime: Double);

    property radius: TGeoFloat read FRadius write FRadius;

    property Slices: Integer read GetSlices;

    property MovementPath: TV2L read FMovementPath;
    property Movement: TMovementEngine read FMovement;
    property NotifyIntf: INavBioNotifyInterface read FNotifyIntf write FNotifyIntf;

    property CollisionList: TCore_ListForObj read FCollisionList;

    function ExistsCollision(v: TNavBio): Boolean;

    property PositionChanged: Boolean read FInternalStates.PositionChanged write FInternalStates.PositionChanged;

    // TNavigationBioPass of list
    property EdgePassList: TCore_ListForObj read FEdgePassList;
  end;

  TNavBioNotify = procedure(Sender: TNavBio) of object;

  TNavBioManager = class(TCore_Persistent_Intermediate)
  private
    FNavBioList: TCore_ListForObj;

    FBounceWaitTime: Double;
    FSlices: Integer;
    FSmooth: Boolean;
    FIgnoreAllCollision: Boolean;

    FOnRebuildNavBioPass: TNavBioNotify;

    procedure SetSlices(const Value: Integer);
  private
    function GetItems(index: Integer): TNavBio;
  public
    constructor Create;
    destructor Destroy; override;

    function Add(PassManager: TPolyPassManager; pt: TVec2; angle: TGeoFloat): TNavBio;
    procedure Clear;
    function Count: Integer;
    function ActivtedCount: Integer;
    property Items[index: Integer]: TNavBio read GetItems; default;

    function PointOk(ExpandDist_: TGeoFloat; pt: TVec2; ignore: TCore_ListForObj): Boolean; overload;
    function PointOk(ExpandDist_: TGeoFloat; pt: TVec2): Boolean; overload;
    function LineIntersect(ExpandDist_: TGeoFloat; lb, le: TVec2; ignore: TCore_ListForObj): Boolean; overload;
    function LineIntersect(ExpandDist_: TGeoFloat; lb, le: TVec2): Boolean; overload;

    function DetectCollision(p1, p2: TNavBio): Boolean;

    procedure Progress(deltaTime: Double);

    property OnRebuildNavBioPass: TNavBioNotify read FOnRebuildNavBioPass write FOnRebuildNavBioPass;

    property BounceWaitTime: Double read FBounceWaitTime write FBounceWaitTime;
    property Smooth: Boolean read FSmooth write FSmooth;
    // slices default are 5
    property Slices: Integer read FSlices write SetSlices;
    property IgnoreAllCollision: Boolean read FIgnoreAllCollision write FIgnoreAllCollision;
  end;

implementation

uses GW.Nav.PathFinding, Z.Geometry3D;

function NavHeadingVector(const Angle: TGeoFloat): TVec2;
begin
  // PointRotation() expects the FMX angle.  FinalAngle4FMX() maps a navigation
  // heading onto it, so heading 0 becomes (0,-1) up and heading -90 becomes
  // (1,0) right.  Never inline this conversion at a call site: a missing sign
  // silently mirrors the vector and the drawn nose points away from the motion.
  Result := PointRotation(NULLPoint, 1, FinalAngle4FMX(Angle));
end;

function InnerExpand(ExpandDist_: TGeoFloat): TGeoFloat;
begin
  { * Nearly every collision test in this unit asks for "the expansion minus one
    * unit", the slack that keeps an edge out of the no-go band.  With
    * ExtandDistance = 0 that subtraction went negative, and a negative
    * expansion makes each polygon test degenerate: the graph came out complete
    * and its edges ran straight through walls (measured on the 300x300 room
    * with one wall: 8 nodes, 18 directed edges crossing the wall, every node
    * degree 5).  Clamping at zero keeps "no clearance" meaning "walls still
    * block" while leaving every ExtandDistance >= 1 untouched, because there
    * the subtraction is already non-negative. }
  Result := ExpandDist_ - 1;
  if Result < 0 then
      Result := 0;
end;

function TPassState.Enabled: Boolean;
begin
  Result := not Owner.FOwner.FNavBioManager.LineIntersect(Owner.FOwner.ExtandDistance, Owner.Position, passed.Position);
end;

function TPassState.Enabled(ignore: TCore_ListForObj): Boolean;
begin
  Result := not Owner.FOwner.FNavBioManager.LineIntersect(Owner.FOwner.ExtandDistance, Owner.Position, passed.Position, ignore);
end;

function TBasePass.GetData(index: Integer): PPassState;
begin
  Result := FDataList[index];
end;

function TBasePass.GetState(index: Integer): Integer;
begin
  Result := PPassState(FDataList[index])^.State;
end;

procedure TBasePass.SetState(index: Integer; const Value: Integer);
var
  i: Integer;
  p1, p2: PPassState;
begin
  p1 := FDataList[index];
  p1^.State := Value;

  for i := 0 to p1^.passed.FDataList.Count - 1 do
    begin
      p2 := p1^.passed.FDataList[i];
      if p2^.passed = Self then
        begin
          p2^.State := Value;
          Break;
        end;
    end;
end;

constructor TBasePass.Create(Owner_: TPolyPassManager);
begin
  inherited Create;
  FDataList := TCore_List.Create;
  FOwner := Owner_;
  FPassIndex := -1;
end;

destructor TBasePass.Destroy;
begin
  ClearPass;
  DisposeObject(FDataList);
  inherited;
end;

procedure TBasePass.ClearPass;
begin
  while FDataList.Count > 0 do
      Delete(FDataList.Count - 1);
end;

procedure TBasePass.Add(Pass_: TBasePass);
var
  p1, p2: PPassState;
begin
  // add to self list
  new(p1);
  p1^.Owner := Self;
  p1^.passed := Pass_;
  p1^.State := 0;
  FDataList.Add(p1);
  // add to dest conect list
  new(p2);
  p2^.Owner := Pass_;
  p2^.passed := Self;
  p2^.State := 0;
  Pass_.FDataList.Add(p2);
end;

procedure TBasePass.Delete;
begin
  if FOwner <> nil then
      FOwner.Delete(Self);
end;

procedure TBasePass.Delete(idx: Integer);
var
  p1, p2: PPassState;
  i: Integer;
begin
  p1 := FDataList[idx];

  i := 0;
  while i < p1^.passed.FDataList.Count do
    begin
      p2 := p1^.passed.FDataList[i];
      if p2^.passed = Self then
        begin
          p1^.passed.FDataList.Delete(i);
          Dispose(p2);
        end
      else
          inc(i);
    end;
  Dispose(p1);
  FDataList.Delete(idx);
end;

procedure TBasePass.Delete(Pass_: TBasePass);
var
  i: Integer;
begin
  i := 0;
  while i < FDataList.Count do
    if PPassState(FDataList[i])^.passed = Pass_ then
        Delete(i)
    else
        inc(i);
end;

function TBasePass.Count: Integer;
begin
  Result := FDataList.Count;
end;

function TBasePass.Exists(Pass_: TBasePass): Boolean;
var
  i: Integer;
begin
  Result := True;
  for i := Count - 1 downto 0 do
    if (Data[i]^.passed = Pass_) then
        Exit;
  Result := False;
end;

function TBasePass.IndexOf(Pass_: TBasePass): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := Count - 1 downto 0 do
    if (Data[i]^.passed = Pass_) then
      begin
        Result := i;
        Break;
      end;
end;

constructor TPointPass.Create(Owner_: TPolyPassManager; APoint: TVec2);
begin
  inherited Create(Owner_);
  FPoint := APoint;
end;

procedure TPointPass.BuildPass(ExpandDist_: TGeoFloat);
var
  i: Integer;
  b: TBasePass;
  pt: TVec2;
begin
  ClearPass;
  pt := GetPosition;
  for i := 0 to FOwner.Count - 1 do
    begin
      b := FOwner.Pass[i];
      if (b <> Self) and (Pass(b)) and (not Exists(b)) and (not FOwner.FPolyManager.LineIntersect(ExpandDist_, pt, b.GetPosition)) then
          Add(b);
    end;
end;

function TPointPass.Pass(Pass_: TBasePass): Boolean;
begin
  Result := True;
end;

function TPointPass.GetPosition: TVec2;
begin
  Result := FPoint;
end;

constructor TPolyPass.Create(Owner_: TPolyPassManager; Poly_: TPolyManagerChildren; APolyIndex: Integer; ExpandDist_: TGeoFloat);
begin
  inherited Create(Owner_);
  FPoly := Poly_;
  FPolyIndex := APolyIndex;
  FExtandDistance := ExpandDist_;
  FCachePoint := FPoly.Expands[FPolyIndex, FExtandDistance];
end;

procedure TPolyPass.BuildPass(ExpandDist_: TGeoFloat);
var
  pt: TVec2;
  i: Integer;
  b: TBasePass;
  p: TPolyPass;
begin
  ClearPass;
  pt := GetPosition;
  for i := 0 to FOwner.Count - 1 do
    begin
      b := FOwner.Pass[i];

      if b is TPolyPass then
        begin
          p := TPolyPass(b);
          if (p <> Self) and (Pass(p)) and (not Exists(p)) and (not FOwner.LineIntersectCache(ExpandDist_, FPoly, FPolyIndex, p.FPoly, p.FPolyIndex)) then
              Add(p);
        end
      else
        begin
          if (b <> Self) and (Pass(b)) and (not Exists(b)) and (not FOwner.LineIntersect(ExpandDist_, pt, b.GetPosition)) then
              Add(b);
        end;
    end;
end;

function TPolyPass.Pass(Pass_: TBasePass): Boolean;
begin
  Result := True;
end;

function TPolyPass.GetPosition: TVec2;
begin
  Result := FCachePoint;
end;

constructor TNavigationBioPass.Create(Owner_: TPolyPassManager;
  ANavBio: TNavBio; ANavBioIndex: Integer; ExpandDist_: TGeoFloat; AFastEdgePass: Boolean);
begin
  inherited Create(Owner_);
  FNavBio := ANavBio;
  FNavBioIndex := ANavBioIndex;
  FExtandDistance := ExpandDist_;
  FFastEdgePass := AFastEdgePass;
  FNeedUpdate := True;

  FNavBio.EdgePassList.Add(Self);
end;

destructor TNavigationBioPass.Destroy;
var
  i: Integer;
begin
  i := 0;
  while i < FNavBio.EdgePassList.Count do
    begin
      if FNavBio.EdgePassList[i] = Self then
          FNavBio.EdgePassList.Delete(i)
      else
          inc(i);
    end;
  inherited Destroy;
end;

procedure TNavigationBioPass.BuildPass(ExpandDist_: TGeoFloat);
var
  pt: TVec2;
  i: Integer;
  b: TBasePass;
begin
  ClearPass;
  pt := GetPosition;
  for i := 0 to FOwner.Count - 1 do
    begin
      b := FOwner.Pass[i];

      // b = Self would only produce a self loop (or nothing at all);
      // every other node is a candidate.
      //
      // The ring a body's samples sit on is (radius + expansion) divided by
      // sin((180 - 360 / Slices) / 2), i.e. up to 24% farther out than the
      // clearance the body itself keeps, so a sample can land on, or inside, a
      // wall.  Both build modes therefore have to test the expanded geometry:
      // skipping it (as FFastEdgePass used to) linked the samples straight
      // through solid walls and let A* route bodies through them.  Measured on
      // a body at (128,100) with radius 6 next to the x=140..160 wall: 22
      // directed edges crossed the wall with the old fast path against 2 with
      // the deferred one.  FFastEdgePass now only means "built without a global
      // rebuild", never "built without the wall test".
      if (b <> Self) and (Pass(b)) and (not Exists(b)) and
        (not FOwner.LineIntersect(ExpandDist_, pt, b.GetPosition)) and
        (not FOwner.FNavBioManager.LineIntersect(InnerExpand(ExpandDist_), pt, b.GetPosition)) then
          Add(b);
    end;
  FNeedUpdate := False;
end;

function TNavigationBioPass.Pass(Pass_: TBasePass): Boolean;
begin
  Result := True;
end;

function TNavigationBioPass.GetPosition: TVec2;
var
  r: TGeoFloat;
begin
  r := (FNavBio.radius + FExtandDistance) / Sin((180 - 360 / FNavBio.Slices) * 0.5 / 180 * pi);
  Result := PointRotation(FNavBio.DirectPosition, r, 360 / FNavBio.Slices * FNavBioIndex);
end;

function TPolyPassManager.GetPass(index: Integer): TBasePass;
begin
  Result := TBasePass(FPassList[index]);
end;

constructor TPolyPassManager.Create(PolyManager_: TPolyManager; NavBioManager_: TNavBioManager; ExpandDistance_: TGeoFloat);
begin
  inherited Create;
  FPolyManager := PolyManager_;
  FNavBioManager := NavBioManager_;
  FPassList := TCore_ListForObj.Create;
  FExtandDistance := ExpandDistance_;
  FPassStateIncremental := 0;
end;

destructor TPolyPassManager.Destroy;
begin
  Clear;
  DisposeObject(FPassList);
  inherited;
end;

function TPolyPassManager.PointOk(ExpandDist_: TGeoFloat; pt: TVec2): Boolean;
begin
  Result := FPolyManager.PointOk(ExpandDist_, pt);
end;

function TPolyPassManager.PointOk(ExpandDist_: TGeoFloat; pt: TVec2; ignore: TCore_ListForObj): Boolean;
begin
  Result := PointOk(ExpandDist_, pt);
  if Result then
      Result := FNavBioManager.PointOk(ExpandDist_, pt, ignore);
end;

function TPolyPassManager.LineIntersect(ExpandDist_: TGeoFloat; lb, le: TVec2): Boolean;
begin
  Result := FPolyManager.LineIntersect(ExpandDist_, lb, le);
end;

function TPolyPassManager.LineIntersect(ExpandDist_: TGeoFloat; lb, le: TVec2; ignore: TCore_ListForObj): Boolean;
begin
  Result := LineIntersect(ExpandDist_, lb, le);
  if not Result then
      Result := FNavBioManager.LineIntersect(ExpandDist_, lb, le, ignore);
end;

function TPolyPassManager.PointOnCache(ExpandDist_: TGeoFloat; poly1: TPolyManagerChildren; idx1: Integer): Boolean;
begin
  if FPointInCache[poly1.index][idx1] = csNoCompute then
    begin
      Result := PointOk(InnerExpand(ExpandDist_), poly1.Expands[idx1, ExpandDist_ + 1]);

      if Result then
          FPointInCache[poly1.index][idx1] := csYes
      else
          FPointInCache[poly1.index][idx1] := csNo;
    end
  else
    begin
      Result := (FPointInCache[poly1.index][idx1] = csYes);
    end;
end;

function TPolyPassManager.LineIntersectCache(ExpandDist_: TGeoFloat;
  poly1: TPolyManagerChildren; idx1: Integer; poly2: TPolyManagerChildren; idx2: Integer): Boolean;
begin
  if FIntersectCache[poly1.index][idx1][poly2.index][idx2] = csNoCompute then
    begin
      Result := LineIntersect(ExpandDist_, poly1.Expands[idx1, ExpandDist_ + 1], poly2.Expands[idx2, ExpandDist_ + 1]);

      if Result then
        begin
          FIntersectCache[poly1.index][idx1][poly2.index][idx2] := csYes;
          FIntersectCache[poly2.index][idx2][poly1.index][idx1] := csYes;
        end
      else
        begin
          FIntersectCache[poly1.index][idx1][poly2.index][idx2] := csNo;
          FIntersectCache[poly2.index][idx2][poly1.index][idx1] := csNo;
        end;
    end
  else
    begin
      Result := (FIntersectCache[poly1.index][idx1][poly2.index][idx2] = csYes);
    end;
end;

function TPolyPassManager.ExistsNavBio(NavBio: TNavBio): Boolean;
var
  i: Integer;
begin
  Result := True;
  for i := 0 to Count - 1 do
    if (Pass[i] is TNavigationBioPass) and (TNavigationBioPass(Pass[i]).FNavBio = NavBio) then
        Exit;
  Result := False;
end;

procedure TPolyPassManager.AddNavBio(NavBio: TNavBio);
var
  i: Integer;
  d: TNavigationBioPass;
begin
  if ExistsNavBio(NavBio) then
      Exit;

  DeleteNavBio(NavBio);

  for i := 0 to NavBio.Slices - 1 do
    begin
      d := TNavigationBioPass.Create(Self, NavBio, i, FExtandDistance + 1, False);
      FPassList.Add(d);
    end;
end;

procedure TPolyPassManager.AddFastNavBio(NavBio: TNavBio);
var
  i: Integer;
  d: TNavigationBioPass;
  List: TCore_ListForObj;
begin
  DeleteNavBio(NavBio);

  List := TCore_ListForObj.Create;

  for i := 0 to NavBio.Slices - 1 do
    begin
      d := TNavigationBioPass.Create(Self, NavBio, i, FExtandDistance + 1, True);
      FPassList.Add(d);
      List.Add(d);
    end;

  for i := 0 to List.Count - 1 do
      TNavigationBioPass(List[i]).BuildPass(InnerExpand(FExtandDistance));

  DisposeObject(List);
end;

procedure TPolyPassManager.DeleteNavBio(NavBio: TNavBio);
var
  i: Integer;
begin
  i := 0;
  while i < Count do
    begin
      if (Pass[i] is TNavigationBioPass) and (TNavigationBioPass(Pass[i]).FNavBio = NavBio) then
          Pass[i].Delete
      else
          inc(i);
    end;
end;

procedure TPolyPassManager.BuildNavBioPass;
var
  i: Integer;
  p: TNavBio;
begin
  for i := 0 to FNavBioManager.Count - 1 do
    begin
      p := FNavBioManager[i];
      if (p.IsStatic) then
          AddNavBio(p)
      else
          DeleteNavBio(p);
    end;
  for i := 0 to Count - 1 do
    begin
      if (Pass[i] is TNavigationBioPass) and (TNavigationBioPass(Pass[i]).FNeedUpdate) then
          Pass[i].BuildPass(InnerExpand(FExtandDistance));
    end;
end;

procedure TPolyPassManager.BuildPass;

  function ReBuildCalcCache: Boolean;

  type
    TCache = array of array of TCacheState;
    PCache = ^TCache;

    procedure Build(const Cache_: PCache);
    var
      i, j: Integer;
    begin
      SetLength(Cache_^, FPolyManager.Count + 1);

      SetLength(Cache_^[0], FPolyManager.Scene.Count);
      for i := 0 to FPolyManager.Scene.Count - 1 do
          Cache_^[0][i] := csNoCompute;

      for i := 0 to FPolyManager.Count - 1 do
        begin
          SetLength(Cache_^[1 + i], FPolyManager[i].Count);
          for j := 0 to FPolyManager[i].Count - 1 do
              Cache_^[1 + i][j] := csNoCompute;
        end;
    end;

  var
    i, j: Integer;
    needRebuild: Boolean;
  begin
    needRebuild := False;

    if length(FIntersectCache) <> FPolyManager.Count + 1 then
        needRebuild := True;

    if not needRebuild then
      begin
        for i := 0 to FPolyManager.Count - 1 do
          begin
            if length(FIntersectCache[i + 1]) <> FPolyManager[i].Count then
              begin
                needRebuild := True;
                Break;
              end;
          end;
      end;

    if not needRebuild then
      if (length(FIntersectCache[0]) <> FPolyManager.Scene.Count) then
          needRebuild := True;

    Result := needRebuild;
    if not needRebuild then
        Exit;

    // rebuild intersect cache
    SetLength(FIntersectCache, FPolyManager.Count + 1);

    SetLength(FIntersectCache[0], FPolyManager.Scene.Count);
    for i := 0 to FPolyManager.Scene.Count - 1 do
        Build(@FIntersectCache[0][i]);

    for i := 0 to FPolyManager.Count - 1 do
      begin
        SetLength(FIntersectCache[1 + i], FPolyManager[i].Count);
        for j := 0 to FPolyManager[i].Count - 1 do
            Build(@FIntersectCache[1 + i][j]);
      end;

    // rebuild PointIn cache
    SetLength(FPointInCache, FPolyManager.Count + 1);

    SetLength(FPointInCache[0], FPolyManager.Scene.Count);
    for i := 0 to FPolyManager.Scene.Count - 1 do
        FPointInCache[0][i] := csNoCompute;

    for i := 0 to FPolyManager.Count - 1 do
      begin
        SetLength(FPointInCache[1 + i], FPolyManager[i].Count);
        for j := 0 to FPolyManager[i].Count - 1 do
            FPointInCache[1 + i][j] := csNoCompute;
      end;
  end;

  procedure ProcessPoly(Poly_: TPolyManagerChildren);
  var
    i: Integer;
    b: TPolyPass;
  begin
    for i := 0 to Poly_.Count - 1 do
      if PointOnCache(FExtandDistance, Poly_, i) then
        begin
          b := TPolyPass.Create(Self, Poly_, i, FExtandDistance + 1);
          b.BuildPass(InnerExpand(FExtandDistance));
          FPassList.Add(b);
        end;
  end;

var
  i: Integer;
begin
  if ReBuildCalcCache() then
    begin
      Clear;
      ProcessPoly(FPolyManager.Scene);
      for i := 0 to FPolyManager.Count - 1 do
          ProcessPoly(FPolyManager[i]);
    end;
end;

procedure TPolyPassManager.Rebuild;
begin
  SetLength(FIntersectCache, 0);
  BuildPass;
  BuildNavBioPass;
end;

function TPolyPassManager.NewPassStateIncremental: Integer;
begin
  inc(FPassStateIncremental);
  Result := FPassStateIncremental;
end;

function TPolyPassManager.Add(Conn_: TBasePass; const NowBuildPass: Boolean): Integer;
begin
  Assert(Conn_.FOwner = Self);
  if (Conn_ is TPointPass) then
    begin
      if (PointOk(InnerExpand(FExtandDistance), Conn_.GetPosition)) and (NowBuildPass) then
          Conn_.BuildPass(InnerExpand(FExtandDistance));
    end
  else if (Conn_ is TPolyPass) then
    begin
      if (PointOnCache(FExtandDistance, TPolyPass(Conn_).FPoly, TPolyPass(Conn_).FPolyIndex)) and (NowBuildPass) then
          Conn_.BuildPass(InnerExpand(FExtandDistance));
    end;
  Result := FPassList.Add(Conn_);
end;

procedure TPolyPassManager.Delete(idx: Integer);
begin
  DisposeObject(TBasePass(FPassList[idx]));
  FPassList.Delete(idx);
end;

procedure TPolyPassManager.Delete(Conn_: TBasePass);
var
  i: Integer;
begin
  for i := 0 to Count - 1 do
    if FPassList[i] = Conn_ then
      begin
        Delete(i);
        Break;
      end;
end;

procedure TPolyPassManager.Clear;
begin
  while Count > 0 do
      Delete(Count - 1);
end;

function TPolyPassManager.Count: Integer;
begin
  Result := FPassList.Count;
end;

function TPolyPassManager.IndexOf(b: TBasePass): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to Count - 1 do
    if FPassList[i] = b then
      begin
        Result := i;
        Break;
      end;
end;

function TPolyPassManager.TotalPassNodeCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to Count - 1 do
      Result := Result + GetPass(i).Count;
end;

procedure TNavBioProcessState.SetLastState(const Value: TLastState);
begin
  FLastState := Value;
  LastStateBounceWaitTime := 0;
end;

procedure TNavBioProcessState.Init(Owner_: TNavBio);
begin
  Owner := Owner_;
  LastState := lsDetectPoint;
  LerpTo := NULLPoint;
  LerpSpeed := 0;
  Timer := 0;
  PositionChanged := True;
  ChangeSource := csInit;
  LastProcessed := False;
  LastStateBounceWaitTime := 0;
end;

procedure TNavBioProcessState.ReleaseSelf;
begin
end;

function TNavBio.GetPosition: TVec2;
begin
  Result := FPosition;
end;

procedure TNavBio.SetPosition(const Value: TVec2);
var
  oldpt, newpt: TVec2;
begin
  if FMovement.Active then
    begin
      DirectPosition := Value;
      Exit;
    end;

  FInternalStates.LastState := lsIgnore;

  oldpt := FPosition;
  newpt := Value;

  if Owner.Smooth then
    begin
      if SmoothBouncePosition(oldpt, newpt, FInternalStates.LerpTo) then
        begin
          FInternalStates.LastState := lsDirectLerpTo;
          FInternalStates.LerpSpeed := FMovement.RollMoveThreshold * FMovement.MoveSpeed;
        end
      else
        begin
        end;
      DirectPosition := newpt;
    end
  else
    begin
      if GetBouncePosition(oldpt, newpt) then
          DirectPosition := newpt;
    end;
end;

function TNavBio.GetRollAngle: TGeoFloat;
begin
  Result := FRollAngle;
end;

procedure TNavBio.SetRollAngle(const Value: TGeoFloat);
begin
  if IsNan(Value) then
      raise Exception.Create('float is nan');

  FInternalStates.PositionChanged := True;

  if not(IsEqual(Value, FRollAngle)) then
      FRollAngle := Value;
end;

function TNavBio.GetHeadingVector: TVec2;
begin
  Result := NavHeadingVector(FRollAngle);
end;

function TNavBio.GetTurnSpeed: TGeoFloat;
begin
  if FMovement = nil then
      Result := 0
  else
      Result := FMovement.RollSpeed;
end;

procedure TNavBio.SetTurnSpeed(const Value: TGeoFloat);
begin
  if IsNan(Value) then
      raise Exception.Create('float is nan');
  { RollSpeed is the single source of truth; see the property comment. }
  if FMovement <> nil then
      FMovement.RollSpeed := Value;
end;

procedure TNavBio.SteerTowards(TargetAngle: TGeoFloat; DeltaTime: Double);
begin
  if IsNan(TargetAngle) then
      raise Exception.Create('float is nan');
  { Delegation on purpose.  How fast a body may swing its nose, how the shortest
    direction is chosen and how a zero RollSpeed means "teleport the pose" are
    all facts owned by TMovementEngine; a second copy of that arithmetic here is
    how the two layers drifted apart in the first place.  The engine writes the
    angle back through this object, so the result is identical to the engine's
    own path following. }
  if FMovement <> nil then
      FMovement.SteerTowards(TargetAngle, DeltaTime)
  else
      RollAngle := TargetAngle;
end;

function TNavBio.NoseTip(Distance: TGeoFloat): TVec2;
var
  v: TVec2;
begin
  v := GetHeadingVector;
  Result := Make2DPoint(FPosition[0] + v[0] * Distance,
    FPosition[1] + v[1] * Distance);
end;

procedure TNavBio.DoStartMovement;
begin
  State := nsRun;
  if FNotifyIntf <> nil then
      FNotifyIntf.DoMovementStart(Self, FMovement.ToPosition);
end;

procedure TNavBio.DoMovementDone;
begin
  State := nsStop;
  if FNotifyIntf <> nil then
      FNotifyIntf.DoMovementOver(Self);
  FMovementPath.Clear;
end;

procedure TNavBio.DoRollMovementStart;
begin

end;

procedure TNavBio.DoRollMovementOver;
begin

end;

procedure TNavBio.DoLoop;
begin

end;

procedure TNavBio.DoStop;
begin
  State := nsStop;
  if (FNotifyIntf <> nil) then
      FNotifyIntf.DoMovementOver(Self);
end;

procedure TNavBio.DoPause;
begin
  State := nsPause;
  if (FNotifyIntf <> nil) then
      FNotifyIntf.DoMovementOver(Self);
end;

procedure TNavBio.DoResume;
begin
  State := nsRun;
  if FNotifyIntf <> nil then
      FNotifyIntf.DoMovementStart(Self, FMovement.ToPosition);
end;

procedure TNavBio.DoMovementStepChange(OldStep, NewStep: TMovementStepData);
begin

end;

function TNavBio.SmoothBouncePosition(const OldPos: TVec2; var NewPos, NewLerpPos: TVec2): Boolean;
var
  LineList: TDeflectionPolygonLines;

  function LineIsLink: Boolean;
  var
    i: Integer;
    L1, l2: PDeflectionPolygonLine;
  begin
    Result := True;
    if LineList.Count = 1 then
        Exit;

    L1 := LineList[0];
    Result := False;
    for i := 1 to LineList.Count - 1 do
      begin
        l2 := LineList[i];
        if l2^.OwnerDeflectionPolygon <> L1^.OwnerDeflectionPolygon then
            Exit;
        if not((L1^.OwnerDeflectionPolygonIndex[1] = l2^.OwnerDeflectionPolygonIndex[0]) or (L1^.OwnerDeflectionPolygonIndex[0] = l2^.OwnerDeflectionPolygonIndex[1]) or
            (L1^.OwnerDeflectionPolygonIndex[1] = l2^.OwnerDeflectionPolygonIndex[1]) or (L1^.OwnerDeflectionPolygonIndex[0] = l2^.OwnerDeflectionPolygonIndex[0])) then
            Exit;
        L1 := l2;
      end;
    Result := True;
  end;

  function ProcessOfLinkMode: Boolean;
  var
    dir: TVec2;
    totaldist, Dist, a1, a2, a3: TGeoFloat;
    LastPos: TVec2;
    L: TDeflectionPolygonLine;
  begin
    LastPos := NewPos;

    totaldist := PointDistance(OldPos, LastPos);

    L := LineList.NearLine(radius + 1, LastPos)^;

    LastPos := L.ExpandPoly(radius + 1).ClosestPointFromLine(LastPos);
    Dist := PointDistance(OldPos, LastPos);

    if Dist > totaldist then
      begin
        NewLerpPos := LastPos;
        NewPos := PointLerpTo(OldPos, LastPos, totaldist);
        Result := True;
      end
    else
      begin
        totaldist := totaldist - Dist;

        dir := PointNormalize(Vec2Sub(LastPos, OldPos));
        a1 := PointAngle(L.buff[0], L.buff[1]);
        a2 := PointAngle(L.buff[1], L.buff[0]);
        a3 := PointAngle(NULLPoint, dir);

        if AngleDistance(a1, a3) < AngleDistance(a2, a3) then
          // dir to index 0..1
            LastPos := L.OwnerDeflectionPolygon.LerpToEdge(LastPos, totaldist, radius + 1, L.OwnerDeflectionPolygonIndex[0], L.OwnerDeflectionPolygonIndex[1])
        else
          // dir to index 1..0
            LastPos := L.OwnerDeflectionPolygon.LerpToEdge(LastPos, totaldist, radius + 1, L.OwnerDeflectionPolygonIndex[1], L.OwnerDeflectionPolygonIndex[0]);

        NewLerpPos := LastPos;
        NewPos := LastPos;
        Result := False;
      end;
  end;

begin
  Result := False;
  NewLerpPos := NewPos;

  if (IsFlight) or (IsRun) or (FPassManager.PointOk(radius, NewPos)) then
      Exit;

  LineList := TDeflectionPolygonLines.Create;
  if FPassManager.PolyManager.Collision2Circle(NewPos, radius, LineList) then
    begin
      if LineIsLink then
          Result := ProcessOfLinkMode
      else
        begin
          NewLerpPos := OldPos;
          NewPos := OldPos;
          Result := False;
        end;
    end
  else
    begin
      NewLerpPos := FPassManager.PolyManager.GetNearLine(radius + 2, NewPos);
      Result := True;
    end;
  DisposeObject(LineList);
end;

procedure TNavBio.SetDirectPosition(const Value: TVec2);
begin
  if IsNan(Value) then
      raise Exception.Create('float is nan');

  FInternalStates.PositionChanged := True;

  // if not(IsEqual(Value, FPosition)) then
  FPosition := Value;
end;

procedure TNavBio.SetState(const Value: TNavState);
var
  OldState: TNavState;
  i: Integer;
begin
  if Value <> FState then
    begin
      OldState := FState;
      FState := Value;

      if OldState = nsStatic then
        begin
          if (Assigned(FOwner.OnRebuildNavBioPass)) then
              FOwner.OnRebuildNavBioPass(Self);
        end;

      FInternalStates.PositionChanged := True;

      for i := 0 to FCollisionList.Count - 1 do
          TNavBio(FCollisionList[i]).FInternalStates.PositionChanged := True;
    end;
end;

procedure TNavBio.SetPhysicsPropertys(const Value: TPhysicsPropertys);
var
  i: Integer;
begin
  if FPhysicsPropertys <> Value then
    begin
      FPhysicsPropertys := Value;

      FInternalStates.PositionChanged := True;

      for i := 0 to FCollisionList.Count - 1 do
          TNavBio(FCollisionList[i]).FInternalStates.PositionChanged := True;
    end;
end;

function TNavBio.GetSlices: Integer;
begin
  Result := FOwner.FSlices;
end;

procedure TNavBio.LinkCollision(p: TNavBio; const Associated: Boolean);
var
  i: Integer;
begin
  if p <> Self then
    begin
      if Associated then
          p.LinkCollision(Self, False);

      for i := FCollisionList.Count - 1 downto 0 do
        if FCollisionList[i] = p then
            Exit;

      FCollisionList.Add(p);

      if Associated then
          Collision(p);
    end;
end;

procedure TNavBio.UnLinkCollision(p: TNavBio; const Associated: Boolean);
var
  i: Integer;
begin
  if p <> Self then
    begin
      i := 0;
      while i < FCollisionList.Count do
        begin
          if FCollisionList[i] = p then
            begin
              FCollisionList.Delete(i);
              if Associated then
                  UnCollision(p);
            end
          else
              inc(i);
        end;

      if Associated then
          p.UnLinkCollision(Self, False);
    end;
end;

constructor TNavBio.Create(Owner_: TNavBioManager; PassManager_: TPolyPassManager);
begin
  inherited Create;
  FOwner := Owner_;
  FPassManager := PassManager_;
  FEdgePassList := TCore_ListForObj.Create;

  FMovementPath := TV2L.Create;

  FPosition := Make2DPoint(0, 0);
  FRadius := FPassManager.ExtandDistance;
  FMovement := TMovementEngine.Create;
  FMovement.OnInterface := Self;
  { 90 degrees per second: a right angle takes one second, which is slow enough
    to read as a turn and fast enough not to look like a stuck body.  The engine
    default of 180 is left alone for callers outside Z.Nav; the nav layer is
    where a body has to look alive.  RollSpeed is the single source of truth for
    the rate: the TurnSpeed property is only a named view of it, so a caller that
    pokes Movement.RollSpeed directly still gets the rate it asked for. }
  FMovement.RollSpeed := 90;
  FNotifyIntf := nil;

  FState := nsStop;
  FPhysicsPropertys := [];

  FInternalStates.Init(Self);

  FCollisionList := TCore_ListForObj.Create;

  FOwner.FNavBioList.Add(Self);
end;

destructor TNavBio.Destroy;
var
  i: Integer;
begin
  DisposeObject(FMovement);
  FMovement := nil;

  DisposeObject(FMovementPath);

  while FEdgePassList.Count > 0 do
      TBasePass(FEdgePassList[0]).Delete;

  for i := 0 to FCollisionList.Count - 1 do
      TNavBio(FCollisionList[i]).UnLinkCollision(Self, False);

  i := 0;
  while i < FOwner.FNavBioList.Count do
    begin
      if Self = FOwner.FNavBioList[i] then
          FOwner.FNavBioList.Delete(i)
      else
          inc(i);
    end;

  DisposeObject(FCollisionList);
  DisposeObject(FEdgePassList);
  FInternalStates.ReleaseSelf;

  inherited Destroy;
end;

procedure TNavBio.DirectionTo(ToPosition: TVec2);
begin
  if FMovement.Active then
      FMovement.stop;
  FInternalStates.LastState := lsIgnore;

  FMovementPath.Clear;
  FMovement.Start(ToPosition);
end;

function TNavBio.FindLaunchPoint(const From_: TVec2; MaxDist, Gate: TGeoFloat;
  Ignore_: TCore_ListForObj; out P: TVec2): Boolean;
const
  CBearings = 24;
  CRingStep = 2.0;
var
  D, A: TGeoFloat;
  I: Integer;
  Q: TVec2;
begin
  Result := False;
  P := From_;
  D := CRingStep;
  while D <= MaxDist do
    begin
      for I := 0 to CBearings - 1 do
        begin
          A := I * (2 * Pi / CBearings);
          Q := Make2DPoint(From_[0] + Cos(A) * D, From_[1] + Sin(A) * D);
          if FPassManager.PointOk(Gate, Q, Ignore_) then
            begin
              P := Q;
              Result := True;
              Exit;
            end;
        end;
      D := D + CRingStep;
    end;
end;

function TNavBio.MovementTo(ToPosition: TVec2): Boolean;
var
  nsf: TNavStepFinding;
  Ignore_: TCore_ListForObj;
  StartPos, LaunchPos: TVec2;
  Gate: TGeoFloat;
begin
  if FMovement.Active then
      FMovement.stop;

  FInternalStates.LastState := lsIgnore;

  FMovementPath.Clear;

  if IsFlight then
    begin
      FMovementPath.Add(Position);
      FMovementPath.Add(ToPosition);
      FMovement.Start(FMovementPath);
      Result := True;
      Exit;
    end;
  Result := False;

  nsf := TNavStepFinding.Create(PassManager);
  Ignore_ := TCore_ListForObj.Create;
  try
    Ignore_.Add(Self);

    if nsf.PassManager.Count = 0 then
        nsf.PassManager.Rebuild;

    { A point only counts as usable when it is clear of the expanded no-go band
      by one more unit.  The pass graph disables every edge that touches the
      band, so a cell sitting exactly on its border accepts a node but no edge,
      and A* aborts on it - the "unit next to a pillar never gets a path" bug.
      One extra unit puts the cell safely inside the reachable area. }
    Gate := nsf.PassManager.ExtandDistance + 1;

    { The click may land inside a wall or inside a pillar.  Pull it onto the
      nearest wall line first (that keeps the old, exact behaviour for walls),
      then, if a static body still covers it, onto the nearest cell clear of
      that body.  Both cases mean "go as close as you physically can", never
      "the order is ignored". }
    if not nsf.PassManager.PointOk(radius, ToPosition) then
        ToPosition := nsf.PassManager.PolyManager.GetNearLine(radius + 1, ToPosition);
    if not nsf.PassManager.PointOk(Gate, ToPosition, Ignore_) then
        FindLaunchPoint(ToPosition, radius * 2 + 48, Gate, Ignore_, ToPosition);

    { The body itself may be standing inside a wall: that is a broken state, so
      put it back on the nearest legal wall line, as before. }
    StartPos := DirectPosition;
    if not nsf.PassManager.PointOk(radius, StartPos) then
      begin
        DirectPosition := nsf.PassManager.PolyManager.GetNearLine(radius + 1, StartPos);
        StartPos := DirectPosition;
      end;

    { Standing inside a pillar's clearance is a legal, everyday state: nothing
      pushed the body through solid geometry, it simply stopped touching it.
      Launch the search from the nearest clear cell and keep the real position
      as the first path point, so the engine drives the body out of the pocket
      on its own feet instead of teleporting it. }
    LaunchPos := StartPos;
    if not nsf.PassManager.PointOk(Gate, StartPos, Ignore_) then
        FindLaunchPoint(StartPos, radius * 3 + 16, Gate, Ignore_, LaunchPos);

    if nsf.FindPath(LaunchPos, ToPosition, False, Ignore_) then
      begin
        while not nsf.FindingPathOver do
            nsf.NextStep;
        if (nsf.Success) then
          begin
            nsf.MakeLevel4OptimizationPath(FMovementPath);
            if (FMovementPath.Count > 0) and
              (PointDistance(StartPos, LaunchPos) > 0.05) then
                FMovementPath.Insert(0, StartPos);
            Result := FMovementPath.Count >= 2;
          end;
      end;
  finally
    DisposeObject(Ignore_);
    DisposeObject(nsf);
  end;

  if Result then
      Result := FollowPath(FMovementPath);
end;

function TNavBio.FollowPath(const Path_: TV2L): Boolean;
begin
  Result := False;
  if (Path_ = nil) or (Path_.Count < 2) then
      Exit;

  if FMovement.Active then
      FMovement.stop;

  FInternalStates.LastState := lsIgnore;

  // MovementTo already writes into FMovementPath.  Avoid clearing the source
  // when Path_ is that very object: Clear would destroy the path we are about
  // to copy.
  if Path_ <> FMovementPath then
    begin
      FMovementPath.Clear;
      FMovementPath.Assign(Path_);
    end;

  if FMovementPath.Count < 2 then
      Exit;

  FMovement.Start(FMovementPath);
  Result := FMovement.Active;
end;

procedure TNavBio.stop;
begin
  FMovement.stop;
end;

procedure TNavBio.Hold;
begin
  // A held unit must stop following its previous path.  Otherwise Progress
  // keeps taking the moving branch, the unit never becomes a static obstacle
  // for other agents, and it silently drifts away from the hold position.
  FMovement.stop;
  FMovementPath.Clear;

  State := nsStatic;
end;

function TNavBio.GetBouncePosition(const OldPos: TVec2; var NewPos: TVec2): Boolean;
var
  LineList: TDeflectionPolygonLines;

  function LineIsLink: Boolean;
  var
    i: Integer;
    L1, l2: PDeflectionPolygonLine;
  begin
    Result := True;
    if LineList.Count = 1 then
        Exit;

    L1 := LineList[0];
    Result := False;
    for i := 1 to LineList.Count - 1 do
      begin
        l2 := LineList[i];
        if l2^.OwnerDeflectionPolygon <> L1^.OwnerDeflectionPolygon then
            Exit;
        if not((L1^.OwnerDeflectionPolygonIndex[1] = l2^.OwnerDeflectionPolygonIndex[0]) or (L1^.OwnerDeflectionPolygonIndex[0] = l2^.OwnerDeflectionPolygonIndex[1]) or
            (L1^.OwnerDeflectionPolygonIndex[1] = l2^.OwnerDeflectionPolygonIndex[1]) or (L1^.OwnerDeflectionPolygonIndex[0] = l2^.OwnerDeflectionPolygonIndex[0])) then
            Exit;
        L1 := l2;
      end;
    Result := True;
  end;

  function ProcessOfLinkMode: Boolean;
  var
    dir: TVec2;
    totaldist, Dist, a1, a2, a3: TGeoFloat;
    LastPos: TVec2;
    L: TDeflectionPolygonLine;
  begin
    LastPos := NewPos;

    totaldist := PointDistance(OldPos, LastPos);

    L := LineList.NearLine(radius + 1, LastPos)^;

    LastPos := L.ExpandPoly(radius + 1).ClosestPointFromLine(LastPos);

    Dist := PointDistance(OldPos, LastPos);

    if (Dist <= totaldist) and (Dist > 0) then
      begin
        totaldist := totaldist - Dist;

        dir := PointNormalize(Vec2Sub(LastPos, OldPos));
        a1 := PointAngle(L.buff[0], L.buff[1]);
        a2 := PointAngle(L.buff[1], L.buff[0]);
        a3 := PointAngle(NULLPoint, dir);

        if AngleDistance(a1, a3) < AngleDistance(a2, a3) then
          // dir to index 0..1
            LastPos := L.OwnerDeflectionPolygon.LerpToEdge(LastPos, totaldist, radius + 1, L.OwnerDeflectionPolygonIndex[0], L.OwnerDeflectionPolygonIndex[1])
        else
          // dir to index 1..0
            LastPos := L.OwnerDeflectionPolygon.LerpToEdge(LastPos, totaldist, radius + 1, L.OwnerDeflectionPolygonIndex[1], L.OwnerDeflectionPolygonIndex[0]);
      end;

    NewPos := LastPos;
    Result := True;
  end;

begin
  Result := True;

  if (IsFlight) or (IsRun) or (FPassManager.PointOk(radius, NewPos)) then
      Exit;

  LineList := TDeflectionPolygonLines.Create;
  if FPassManager.PolyManager.Collision2Circle(NewPos, radius, LineList) then
    begin
      if LineIsLink then
          Result := ProcessOfLinkMode
      else
          Result := False;
    end
  else
    begin
      NewPos := FPassManager.PolyManager.GetNearLine(radius + 2, NewPos);
      Result := True;
    end;
  DisposeObject(LineList);
end;

procedure TNavBio.ProcessBounce(p1: TNavBio; deltaTime: Double);
var
  d: TGeoFloat;
  pt: TVec2;
begin
  if (not CanBounce) or (not p1.CanBounce) then
      Exit;

  if p1.FInternalStates.LastState = lsDirectLerpTo then
    begin
      if p1.FInternalStates.LastStateBounceWaitTime + deltaTime > Owner.BounceWaitTime then
          p1.FInternalStates.LastState := lsDetectPoint
      else
        begin
          p1.FInternalStates.LastStateBounceWaitTime := p1.FInternalStates.LastStateBounceWaitTime + deltaTime;
          Exit;
        end;
    end;
  if FInternalStates.LastState = lsDirectLerpTo then
    begin
      if FInternalStates.LastStateBounceWaitTime + deltaTime > Owner.BounceWaitTime then
          FInternalStates.LastState := lsDetectPoint
      else
        begin
          FInternalStates.LastStateBounceWaitTime := FInternalStates.LastStateBounceWaitTime + deltaTime;
          Exit;
        end;
    end;

  if not CircleCollision(DirectPosition, p1.DirectPosition, radius, p1.radius) then
      Exit;

  FInternalStates.LastStateBounceWaitTime := 0;

  if (IsRun) and (p1.IsRun) then
    begin
    end
  else if (not p1.IsRun) and (p1.IsStop) and (p1.FInternalStates.LastState <> lsDirectLerpTo) then
    begin
      if IsEqual(p1.DirectPosition, DirectPosition) then
        begin
          // Exactly coincident bodies: push p1 one body-diameter backwards
          // along its own nose so the pair separates without a random side.
          // The old code fed -RollAngle straight into PointRotation(), which
          // measures from three o'clock, so the push went along a mirrored
          // axis instead of along the heading.
          d := (radius + p1.radius + 1);
          pt := PointLerpTo(p1.DirectPosition, p1.NoseTip(1), -d);
        end
      else
        begin
          d := (radius + p1.radius + 1) - PointDistance(p1.DirectPosition, DirectPosition);
          pt := PointLerpTo(p1.DirectPosition, DirectPosition, -d);
        end;

      if p1.GetBouncePosition(p1.DirectPosition, pt) then
        begin
          p1.FInternalStates.ChangeSource := csBounce;
          if (Owner.Smooth) then
            begin
              p1.FInternalStates.LastState := lsDirectLerpTo;
              p1.FInternalStates.LerpTo := pt;
              p1.FInternalStates.LerpSpeed := p1.FMovement.RollMoveThreshold * p1.FMovement.MoveSpeed;

              if p1.FNotifyIntf <> nil then
                  p1.FNotifyIntf.DoMovementStart(p1, pt);
            end
          else
            begin
              p1.DirectPosition := pt;
              p1.FInternalStates.LastState := lsProcessBounce;
            end;
        end
      else
        begin
          p1.FInternalStates.LastState := lsDetectPoint;
        end;
    end;
end;

procedure TNavBio.Progress(deltaTime: Double);
var
  i: Integer;
  p: TNavBio;
  d: TGeoFloat;
begin
  FMovement.Progress(deltaTime);

  FInternalStates.ChangeSource := csExternal;

  if (IsRun) or (FMovement.Active) then
    begin
      if (not PassManager.PointOk(radius, DirectPosition)) and (not IsFlight) then
        begin
          FInternalStates.ChangeSource := csBounce;
          DirectPosition := PassManager.PolyManager.GetNearLine(radius + 2, DirectPosition);
        end;

      if IsFlight then
        begin
          if (CollisionList.Count > 0) and (CanBounce) then
            for i := 0 to CollisionList.Count - 1 do
              begin
                p := CollisionList[i] as TNavBio;
                if p.IsFlight then
                    ProcessBounce(p, deltaTime);
              end;
        end
      else
        begin
          if (CollisionList.Count > 0) and (CanBounce) then
            for i := 0 to CollisionList.Count - 1 do
              begin
                p := CollisionList[i] as TNavBio;
                if not p.IsFlight then
                    ProcessBounce(p, deltaTime);
              end;
        end;

      if FNotifyIntf <> nil then
          FNotifyIntf.DoMovementProcess(deltaTime);

    end
  else
    begin
      if IsStatic then
        begin
          if (FEdgePassList.Count = 0) and (FCollisionList.Count = 0) then
            begin
              if Assigned(FOwner.OnRebuildNavBioPass) then
                  FOwner.OnRebuildNavBioPass(Self);
            end
          else
            begin
              d := 4;
              FRadius := FRadius + d;
              if (CollisionList.Count > 0) and (CanBounce) then
                for i := 0 to CollisionList.Count - 1 do
                  begin
                    ProcessBounce(CollisionList[i] as TNavBio, deltaTime);
                  end;
              FRadius := FRadius - d;
            end;
        end
      else if (IsStop) then
        begin
          case FInternalStates.LastState of
            lsDetectPoint:
              begin
                if not IsFlight then
                  begin
                    if (FPassManager.PointOk(radius, DirectPosition)) then
                      begin
                        FInternalStates.LastState := lsProcessBounce;
                      end
                    else
                      begin
                        FInternalStates.ChangeSource := csBounce;
                        if Owner.Smooth then
                          begin
                            FInternalStates.LastState := lsDirectLerpTo;
                            FInternalStates.LerpTo := FPassManager.PolyManager.GetNearLine(radius + 1, DirectPosition);
                            FInternalStates.LerpSpeed := FMovement.RollMoveThreshold * FMovement.MoveSpeed;
                          end
                        else
                          begin
                            DirectPosition := FPassManager.PolyManager.GetNearLine(radius + 1, DirectPosition);
                            FInternalStates.LastState := lsProcessBounce;
                          end;
                      end;
                  end
                else
                  begin
                    FInternalStates.LastState := lsProcessBounce;
                  end;
              end;
            lsDirectLerpTo:
              begin
                FInternalStates.ChangeSource := csBounce;
                d := PointDistance(DirectPosition, FInternalStates.LerpTo);
                if FInternalStates.LerpSpeed * deltaTime >= d then
                  begin
                    SteerTowards(CalcAngle(DirectPosition, FInternalStates.LerpTo),
                      deltaTime);

                    DirectPosition := FInternalStates.LerpTo;
                    FInternalStates.LastState := lsProcessBounce;

                    if FNotifyIntf <> nil then
                        FNotifyIntf.DoMovementOver(Self);
                  end
                else
                  begin
                    SteerTowards(CalcAngle(DirectPosition, FInternalStates.LerpTo),
                      deltaTime);

                    DirectPosition := PointLerpTo(DirectPosition, FInternalStates.LerpTo, FInternalStates.LerpSpeed * deltaTime);
                  end;

                if IsFlight then
                  begin
                    if (CollisionList.Count > 0) and (CanBounce) then
                      for i := 0 to CollisionList.Count - 1 do
                        begin
                          p := CollisionList[i] as TNavBio;
                          if p.IsFlight then
                              ProcessBounce(p, deltaTime);
                        end;
                  end
                else
                  begin
                    if (CollisionList.Count > 0) and (CanBounce) then
                      for i := 0 to CollisionList.Count - 1 do
                        begin
                          p := CollisionList[i] as TNavBio;
                          if (not p.IsFlight) then
                              ProcessBounce(p, deltaTime);
                        end;
                  end;

                if FNotifyIntf <> nil then
                    FNotifyIntf.DoMovementProcess(deltaTime);
              end;
            lsProcessBounce:
              begin
                if IsFlight then
                  begin
                    if (CollisionList.Count > 0) and (CanBounce) then
                      for i := 0 to CollisionList.Count - 1 do
                        begin
                          p := CollisionList[i] as TNavBio;
                          if p.IsFlight then
                              ProcessBounce(p, deltaTime);
                        end;
                  end
                else
                  begin
                    if (CollisionList.Count > 0) and (CanBounce) then
                      for i := 0 to CollisionList.Count - 1 do
                        begin
                          p := CollisionList[i] as TNavBio;
                          if not p.IsFlight then
                              ProcessBounce(p, deltaTime);
                        end;
                  end;
                FInternalStates.LastState := lsIgnore;
              end;
            lsIgnore:
              begin
                if FInternalStates.PositionChanged then
                  begin
                    FInternalStates.Timer := FInternalStates.Timer + deltaTime;
                    if FInternalStates.Timer >= 0.1 then
                      begin
                        FInternalStates.Timer := 0;
                        FInternalStates.LastState := lsDetectPoint;

                        FInternalStates.PositionChanged := False;
                      end;
                  end
                else
                    FInternalStates.Timer := 0
              end;
          end;
        end;
    end;
end;

function TNavBio.IsPause: Boolean;
begin
  Result := (FState = nsPause);
end;

function TNavBio.IsStop: Boolean;
begin
  Result := (FState = nsStop);
end;

function TNavBio.IsStatic: Boolean;
begin
  Result := (FState = nsStatic);
end;

function TNavBio.IsRun: Boolean;
begin
  Result := (FState = nsRun) or (FState = nsPause);
end;

function TNavBio.IsFlight: Boolean;
begin
  if IsStatic then
      Result := False
  else
      Result := (npFlight in FPhysicsPropertys);
end;

function TNavBio.CanBounce: Boolean;
begin
  if IsStatic then
      Result := True
  else if (npNoBounce in FPhysicsPropertys) then
      Result := False
  else
      Result := True;
end;

function TNavBio.CanCollision: Boolean;
begin
  if IsStatic then
      Result := True
  else if (npIgnoreCollision in FPhysicsPropertys) then
      Result := False
  else
      Result := True;
end;

procedure TNavBio.Collision(Trigger: TNavBio);
begin
end;

procedure TNavBio.UnCollision(Trigger: TNavBio);
begin
end;

function TNavBio.ExistsCollision(v: TNavBio): Boolean;
var
  i: Integer;
begin
  Result := True;
  for i := 0 to FCollisionList.Count - 1 do
    if FCollisionList[i] = v then
        Exit;
  Result := False;
end;

function TNavBioManager.GetItems(index: Integer): TNavBio;
begin
  Result := FNavBioList[index] as TNavBio;
end;

constructor TNavBioManager.Create;
begin
  inherited Create;
  FNavBioList := TCore_ListForObj.Create;
  FBounceWaitTime := 5.0;
  FSlices := 5;
  FSmooth := True;
  FIgnoreAllCollision := False;

  FOnRebuildNavBioPass := nil;
end;

procedure TNavBioManager.SetSlices(const Value: Integer);
begin
  // TNavigationBioPass.GetPosition divides by sin((180 - 360 / Slices) / 2).
  // Slices = 2 makes that denominator zero and produces infinite coordinates.
  if Value < 3 then
      FSlices := 3
  else
      FSlices := Value;
end;

destructor TNavBioManager.Destroy;
begin
  Clear;
  DisposeObject(FNavBioList);
  inherited Destroy;
end;

function TNavBioManager.Add(PassManager: TPolyPassManager; pt: TVec2; angle: TGeoFloat): TNavBio;
begin
  Result := TNavBio.Create(Self, PassManager);
  Result.FPosition := pt;
  Result.FRollAngle := angle;
end;

procedure TNavBioManager.Clear;
begin
  while FNavBioList.Count > 0 do
      DisposeObject(TNavBio(FNavBioList[0]));
end;

function TNavBioManager.Count: Integer;
begin
  Result := FNavBioList.Count;
end;

function TNavBioManager.ActivtedCount: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to Count - 1 do
    if Items[i].IsActived then
        inc(Result);
end;

function TNavBioManager.PointOk(ExpandDist_: TGeoFloat; pt: TVec2; ignore: TCore_ListForObj): Boolean;
  function IsIgnore(v: TNavBio): Boolean;
  begin
    Result := (ignore <> nil) and (ignore.IndexOf(v) >= 0);
  end;

var
  i: Integer;
begin
  for i := 0 to Count - 1 do
    if not IsIgnore(Items[i]) then
      with Items[i] do
        if (IsStatic) and (Detect_Circle2Circle(pt, DirectPosition, ExpandDist_, radius)) then
          begin
            Result := False;
            Exit;
          end;
  Result := True;
end;

function TNavBioManager.PointOk(ExpandDist_: TGeoFloat; pt: TVec2): Boolean;
var
  i: Integer;
begin
  for i := 0 to Count - 1 do
    with Items[i] do
      if (IsStatic) and (Detect_Circle2Circle(pt, DirectPosition, ExpandDist_, radius)) then
        begin
          Result := False;
          Exit;
        end;
  Result := True;
end;

function TNavBioManager.LineIntersect(ExpandDist_: TGeoFloat; lb, le: TVec2; ignore: TCore_ListForObj): Boolean;
  function IsIgnore(v: TNavBio): Boolean;
  begin
    Result := (ignore <> nil) and (ignore.IndexOf(v) >= 0);
  end;

var
  i: Integer;
begin
  for i := 0 to Count - 1 do
    if not IsIgnore(Items[i]) then
      with Items[i] do
        if (IsStatic) and (Detect_Circle2Line(DirectPosition, radius + ExpandDist_, lb, le)) then
          begin
            Result := True;
            Exit;
          end;
  Result := False;
end;

function TNavBioManager.LineIntersect(ExpandDist_: TGeoFloat; lb, le: TVec2): Boolean;
var
  i: Integer;
begin
  for i := 0 to Count - 1 do
    with Items[i] do
      if (IsStatic) and (Detect_Circle2Line(DirectPosition, radius + ExpandDist_, lb, le)) then
        begin
          Result := True;
          Exit;
        end;
  Result := False;
end;

function TNavBioManager.DetectCollision(p1, p2: TNavBio): Boolean;
var
  r1, r2: TGeoFloat;
begin
  if p1.IsStatic then
      r1 := p1.radius + 4
  else
      r1 := p1.radius;

  if p2.IsStatic then
      r2 := p2.radius + 4
  else
      r2 := p2.radius;

  if (p1.CanCollision) and (p2.CanCollision) then
      Result := Detect_Circle2Circle(p1.DirectPosition, p2.DirectPosition, r1, r2)
  else
      Result := False;
end;

procedure TNavBioManager.Progress(deltaTime: Double);
var
  j, i: Integer;
  p1, p2: TNavBio;
begin
  if not FIgnoreAllCollision then
    for i := 0 to FNavBioList.Count - 1 do
      begin
        p1 := FNavBioList[i] as TNavBio;
        p1.FInternalStates.LastProcessed := False;
        if p1.CanCollision then
          for j := i + 1 to FNavBioList.Count - 1 do
            begin
              p2 := FNavBioList[j] as TNavBio;
              // Group transit intentionally ignores body-body collision.
              // A body with an active movement engine is in transit; blocking
              // or bouncing it against a teammate creates convoy stalls.
              // Collision is resolved only when both bodies are stationary,
              // which is the stable "stand and separate" phase.  Movement.Active
              // is used instead of IsRun because Pause retains nsPause state
              // even when the group controller has stopped the body.
              if p1.Movement.Active or p2.Movement.Active then
                  p1.UnLinkCollision(p2, True)
              else if DetectCollision(p1, p2) then
                  p1.LinkCollision(p2, True)
              else
                  p1.UnLinkCollision(p2, True);
            end;
      end;

  for i := 0 to FNavBioList.Count - 1 do
    begin
      p1 := FNavBioList[i] as TNavBio;
      if FIgnoreAllCollision then
          p1.FInternalStates.LastProcessed := False;
      p1.Progress(deltaTime);
      p1.FInternalStates.LastProcessed := True;
    end;
end;

end.
