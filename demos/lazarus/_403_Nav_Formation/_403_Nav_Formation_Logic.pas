unit _403_Nav_Formation_Logic;

{
  Nav demo 403 - formation slots and who goes where.

  GW.Nav.Formation solves two separate geometry problems and nothing else:
    1. given a destination and a shape, where does each slot sit;
    2. given the live agents, which agent takes which slot.
  The demo keeps the agents still on purpose.  A real group march (demo 404)
  then has three independent things to get right - slots, assignment, steering -
  and mixing them into one picture makes it impossible to see which one failed.

  The local frame is the part worth learning:
    slot.World = Target + Right * local.X + Forward * local.Y
  Right is Forward rotated by -90 degrees, Forward points at the destination.
  The demo draws both axes at the target so the numbers on screen can be checked
  by eye.

  Assignment is a rectangular Hungarian solve over squared travel distance, plus
  a 1e12 penalty when the agent's own radius cannot occupy the slot.  The ignore
  list is the group itself, because a teammate standing on a slot will move; only
  static geometry can invalidate one.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math, DateUtils,
  Z.Core, Z.Geometry2D, Z.Geometry3D, GW.MemoryRaster, GW.DrawEngine,
  GW.Nav.Polygon, GW.Nav.Pass, GW.Nav.Formation;

const
  CFormWorldW = 780;
  CFormWorldH = 520;
  CFormRadius = 9;
  CFormUnits = 12;
  { Agents start in a loose ring around this point and the default destination
    is the centre of the ring, so the assignment legs radiate in every
    direction.  A long march would draw twelve nearly parallel lines and hide
    the very thing this demo is about.  The world is deliberately small: the
    side panel takes a third of the window, and a tiny formation in a huge map
    is unreadable at that scale. }
  CFormHomeX = 400;
  CFormHomeY = 260;

type
  TNavFormStats = record
    Units, Slots, ValidSlots, AssignedUnits: Integer;
    InvalidUsed: Integer;
    TotalLeg, MaxLeg, GreedyLeg: Double;
    { The solver minimises the sum of squared distances, so optimality can only
      be judged on that objective; total and average leg are shown for humans. }
    TotalSq, GreedySq: Double;
    Spacing: Double;
    AssignMS: Double;
    LayoutOK, AssignOK: Boolean;
    Note: string;
  end;

  TNavFormDrawOptions = record
    ShowSlots: Boolean;
    ShowLinks: Boolean;
    ShowIndices: Boolean;
    ShowAxes: Boolean;
    ShowWalls: Boolean;
    ShowLegend: Boolean;
  end;

  TNavFormDemo = class
  private
    FPoly: TPolyManager;
    FBios: TNavBioManager;
    FPassManager: TPolyPassManager;
    FBiosList: TCore_ListForObj;
    FLayout: TFormationLayout;
    FWalls: array of TRectV2;
    FUnits: array of TNavBio;
    FTarget: TVec2;
    FShape: TFormationShape;
    FSpacing: Double;
    FFaceTravel: Boolean;
    FStats: TNavFormStats;
    FLegs: array of Double;
    FScale, FOffX, FOffY: Double;
    FViewW, FViewH: Integer;
    FScatterSeed: Integer;

    procedure BuildScene;
    procedure AddWall(X1, Y1, X2, Y2: TGeoFloat);
    procedure ScatterUnits(ASeed: Integer);
    function GetShapeName: string;
    function GetTargetPoint: TVec2;
    procedure DrawWalls(D: TDrawEngine);
    procedure DrawSlots(D: TDrawEngine; const Opt: TNavFormDrawOptions);
    procedure DrawLinks(D: TDrawEngine; const Opt: TNavFormDrawOptions);
    procedure DrawUnits(D: TDrawEngine; const Opt: TNavFormDrawOptions);
    { Labels are a second pass: drawn per slot or per agent in the same loop they
      would be covered by the next shape, which reads as missing numbers. }
    procedure DrawSlotLabels(D: TDrawEngine);
    procedure DrawUnitLabels(D: TDrawEngine);
    procedure DrawAxes(D: TDrawEngine);
    procedure DrawLegend(D: TDrawEngine);
    procedure DrawHud(D: TDrawEngine);
    function LegColor(T: Double): TDEColor;
  public
    constructor Create;
    destructor Destroy; override;

    { Rebuild slots and the assignment for the current shape and target. }
    procedure Rebuild;
    procedure SetShape(AShape: TFormationShape);
    procedure SetSpacing(ASpacing: Double);
    procedure SetFaceTravel(AValue: Boolean);
    procedure SetTarget(const P: TVec2);
    procedure Rescatter;

    procedure UpdateView(W, H: Integer);
    function ToScreen(const P: TVec2): TVec2;
    function ToWorld(const P: TVec2): TVec2;

    procedure Draw(Dst: TMRaster; W, H: Integer;
      const Opt: TNavFormDrawOptions);
    function SelfTest: string;

    property Stats: TNavFormStats read FStats;
    property ShapeName: string read GetShapeName;
    property Shape: TFormationShape read FShape;
    property Spacing: Double read FSpacing;
    property Target: TVec2 read GetTargetPoint;
    property Layout: TFormationLayout read FLayout;
    property Units: TNavBioManager read FBios;
    property UnitList: TCore_ListForObj read FBiosList;
  end;

implementation

const
  C_BG: TDEColor = (0.028, 0.043, 0.062, 1.0);
  C_GRID: TDEColor = (0.075, 0.118, 0.157, 1.0);
  C_FRAME: TDEColor = (0.30, 0.42, 0.52, 1.0);
  C_WALL_FILL: TDEColor = (0.11, 0.165, 0.215, 1.0);
  C_WALL_EDGE: TDEColor = (0.847, 0.635, 0.290, 1.0);
  C_SLOT_OK: TDEColor = (0.40, 0.90, 0.55, 1.0);
  C_SLOT_BAD: TDEColor = (0.95, 0.32, 0.32, 1.0);
  C_UNIT: TDEColor = (0.36, 0.68, 0.95, 1.0);
  C_UNIT_EDGE: TDEColor = (0.80, 0.92, 1.0, 1.0);
  { The nose has a colour of its own.  It used to reuse the rim colour, which made
    the head line read as an anti aliasing artefact of the circle. }
  C_NOSE: TDEColor = (1.0, 0.94, 0.62, 1.0);
  C_TARGET: TDEColor = (1.0, 0.82, 0.30, 1.0);
  C_FWD: TDEColor = (1.0, 0.72, 0.25, 1.0);
  C_RIGHT: TDEColor = (0.55, 0.80, 1.0, 1.0);
  C_TEXT: TDEColor = (1.0, 1.0, 1.0, 1.0);
  C_TEXT_DIM: TDEColor = (0.76, 0.84, 0.90, 1.0);

constructor TNavFormDemo.Create;
begin
  inherited Create;
  FPoly := TPolyManager.Create;
  FBios := TNavBioManager.Create;
  FBiosList := TCore_ListForObj.Create;
  FPassManager := nil;
  FLayout := TFormationLayout.Create;
  FShape := fsGrid;
  FSpacing := 0;
  FFaceTravel := True;
  FTarget := Make2DPoint(CFormHomeX, CFormHomeY);
  FScatterSeed := 7;
  FScale := 1;
  FViewW := 800;
  FViewH := 600;
  FillChar(FStats, SizeOf(FStats), 0);
  BuildScene;
end;

destructor TNavFormDemo.Destroy;
begin
  DisposeObject(FLayout);
  { The bio manager owns the agents it created, so the list only borrows them. }
  DisposeObject(FBiosList);
  DisposeObject(FPassManager);
  DisposeObject(FBios);
  DisposeObject(FPoly);
  inherited Destroy;
end;

procedure TNavFormDemo.AddWall(X1, Y1, X2, Y2: TGeoFloat);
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

procedure TNavFormDemo.BuildScene;
var
  Scene: TV2L;
  I: Integer;
  P: TVec2;
  PX, PY: Double;
  Bio: TNavBio;
begin
  Scene := TV2L.Create;
  try
    Scene.Add(Make2DPoint(0, 0));
    Scene.Add(Make2DPoint(CFormWorldW, 0));
    Scene.Add(Make2DPoint(CFormWorldW, CFormWorldH));
    Scene.Add(Make2DPoint(0, CFormWorldH));
    FPoly.Scene.Rebuild(Scene, True);
  finally
    DisposeObject(Scene);
  end;

  { A corridor plus a shelf, so a formation can be placed where some slots are
    genuinely illegal.  Without such geometry the "invalid slot" path would
    never be exercised by a human clicking around.  Furniture is kept out of the
    home ring so the agents always start in open space. }
  AddWall(150, 0, 172, 205);
  AddWall(150, 330, 172, 520);
  AddWall(300, 40, 470, 62);
  AddWall(300, 40, 322, 205);
  AddWall(600, 300, 760, 322);
  AddWall(600, 300, 622, 520);
  AddWall(560, 400, 600, 440);

  if FPassManager <> nil then
      DisposeObject(FPassManager);
  FPassManager := TPolyPassManager.Create(FPoly, FBios, CFormRadius);
  FPassManager.Rebuild;

  for I := 0 to FBiosList.Count - 1 do
      DisposeObject(TNavBio(FBiosList[I]));
  FBiosList.Clear;
  SetLength(FUnits, 0);
  for I := 0 to CFormUnits - 1 do
    begin
      Bio := TNavBio.Create(FBios, FPassManager);
      Bio.radius := CFormRadius;
      { Both coordinates must be floating point, otherwise the integer overload
        of Make2DPoint competes with the float one and FPC cannot choose. }
      PX := CFormHomeX - 40 + (I mod 4) * 26;
      PY := CFormHomeY - 30 + (I div 4) * 26;
      P := Make2DPoint(PX, PY);
      Bio.Position := P;
      Bio.DirectPosition := P;
      FBiosList.Add(Bio);
      SetLength(FUnits, I + 1);
      FUnits[I] := Bio;
    end;

  ScatterUnits(FScatterSeed);
  Rebuild;
end;

procedure TNavFormDemo.ScatterUnits(ASeed: Integer);
var
  I, Attempt: Integer;
  P: TVec2;
  PX, PY: Double;
  Angle, Dist: Double;
begin
  FScatterSeed := ASeed;
  RandSeed := ASeed;
  for I := 0 to Length(FUnits) - 1 do
    begin
      { Even angular spacing plus jitter: every agent gets a direction of its
        own, so the solver has crossings to untangle, and no two agents start on
        top of each other.  The ring is elliptical to fit the map proportions. }
      Angle := (I / Length(FUnits)) * 2 * Pi + (Random - 0.5) * 0.5;
      Dist := 70 + Random * 75;
      Attempt := 0;
      repeat
        PX := CFormHomeX + Cos(Angle) * Dist * 1.15;
        PY := CFormHomeY - Sin(Angle) * Dist * 0.85;
        P := Make2DPoint(PX, PY);
        if FPassManager.PointOk(CFormRadius + 4, P) then
            Break;
        Angle := Angle + 0.7;
        Dist := 70 + Random * 70;
        Inc(Attempt);
      until Attempt >= 10;
      if Attempt >= 10 then
        begin
          { Last resort, deterministic and still on a ring, so a pathological
            layout degrades into a readable picture instead of a pile. }
          Angle := (I / Length(FUnits)) * 2 * Pi + 0.5;
          PX := CFormHomeX + Cos(Angle) * 250;
          PY := CFormHomeY - Sin(Angle) * 220;
          P := Make2DPoint(PX, PY);
        end;
      FUnits[I].Position := P;
      FUnits[I].DirectPosition := P;
      { Provisional facing: toward the formation centre.  Rebuild() rewrites it
        once the solver knows the real slot, using the library CalcAngle() so the
        angle matches the convention every Z.Nav consumer reads.  The hand rolled
        ArcTan2() that used to live here negated the wrong axis and produced a
        mirrored heading. }
      FUnits[I].RollAngle := CalcAngle(P, Make2DPoint(CFormHomeX, CFormHomeY));
    end;
end;

procedure TNavFormDemo.Rescatter;
begin
  ScatterUnits(FScatterSeed + 13);
  Rebuild;
end;

function TNavFormDemo.GetShapeName: string;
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

function TNavFormDemo.GetTargetPoint: TVec2;
begin
  Result := FTarget;
end;

procedure TNavFormDemo.SetShape(AShape: TFormationShape);
begin
  FShape := AShape;
  Rebuild;
end;

procedure TNavFormDemo.SetSpacing(ASpacing: Double);
begin
  { 0 asks the library for automatic spacing: two radii plus a two unit gap.
    Any explicit value below that is raised by Build itself, so the resolved
    value is read back from the layout and reported in the HUD. }
  if ASpacing < 0 then
      FSpacing := 0
  else
      FSpacing := ASpacing;
  Rebuild;
end;

procedure TNavFormDemo.SetFaceTravel(AValue: Boolean);
begin
  FFaceTravel := AValue;
  Rebuild;
end;

procedure TNavFormDemo.SetTarget(const P: TVec2);
begin
  FTarget := P;
  Rebuild;
end;

procedure TNavFormDemo.Rebuild;
var
  Params: TFormationParams;
  I, J: Integer;
  T0: TDateTime;
  SlotP: TVec2;
  D, MaxD, GreedyTotal: Double;
  Used: array of Boolean;
  BestJ: Integer;
  BestD: Double;
begin
  FillChar(FStats, SizeOf(FStats), 0);
  Params := DefaultFormationParams;
  Params.Shape := FShape;
  Params.Spacing := FSpacing;
  if FFaceTravel then
      Params.Forward := NULLPoint
  else
      Params.Forward := Make2DPoint(1, 0);

  FStats.LayoutOK := FLayout.Build(FBiosList, FTarget, Params);
  FStats.Units := FBiosList.Count;
  FStats.Slots := FLayout.Count;
  FStats.Spacing := FLayout.Spacing;

  if FStats.LayoutOK then
    begin
      T0 := Now;
      FStats.AssignOK := FLayout.AssignSlots;
      FStats.AssignMS := MilliSecondsBetween(Now, T0) * 1.0;
    end;

  { Per unit legs, measured against the slot the solver chose. }
  SetLength(FLegs, FStats.Units);
  MaxD := 0;
  FStats.TotalLeg := 0;
  FStats.TotalSq := 0;
  FStats.ValidSlots := 0;
  FStats.InvalidUsed := 0;
  for J := 0 to FLayout.Count - 1 do
    if FLayout[J].Valid then
        Inc(FStats.ValidSlots);

  FStats.AssignedUnits := 0;
  for I := 0 to High(FLegs) do
    begin
      SlotP := FLayout.SlotWorldForUnit(I);
      D := PointDistance(FUnits[I].DirectPosition, SlotP);
      FLegs[I] := D;
      FStats.TotalLeg := FStats.TotalLeg + D;
      FStats.TotalSq := FStats.TotalSq + D * D;
      if D > MaxD then
          MaxD := D;
      if FLayout.SlotIndexForUnit(I) >= 0 then
        begin
          Inc(FStats.AssignedUnits);
          if not FLayout[FLayout.SlotIndexForUnit(I)].Valid then
              Inc(FStats.InvalidUsed);
        end;
    end;
  FStats.MaxLeg := MaxD;

  { Point every body at the slot the solver gave it, so the nose a reader sees is
    the leg that is drawn for the same pair.  Bodies without a slot face the
    requested target instead of keeping a stale heading from the previous shape.
    CalcAngle() supplies the angle and TNavBio.HeadingVector supplies the vector;
    no call site converts between the two conventions by hand any more. }
  for I := 0 to High(FLegs) do
    if FLayout.SlotIndexForUnit(I) >= 0 then
        FUnits[I].RollAngle := CalcAngle(FUnits[I].DirectPosition,
          FLayout.SlotWorldForUnit(I))
    else
        FUnits[I].RollAngle := CalcAngle(FUnits[I].DirectPosition, FTarget);

  { Greedy reference: each unit in index order takes the nearest free slot.
    Greedy is usually close but not optimal, which makes it a useful sanity
    floor; the real optimality proof is the pairwise swap check in SelfTest. }
  GreedyTotal := 0;
  FStats.GreedySq := 0;
  SetLength(Used, FLayout.Count);
  for J := 0 to High(Used) do
      Used[J] := False;
  for I := 0 to High(FLegs) do
    begin
      BestJ := -1;
      BestD := 1.0E30;
      for J := 0 to FLayout.Count - 1 do
        if not Used[J] then
          begin
            D := PointDistance(FUnits[I].DirectPosition, FLayout[J].World);
            if D < BestD then
              begin
                BestD := D;
                BestJ := J;
              end;
          end;
      if BestJ >= 0 then
        begin
          Used[BestJ] := True;
          GreedyTotal := GreedyTotal + BestD;
          FStats.GreedySq := FStats.GreedySq + BestD * BestD;
        end;
    end;
  FStats.GreedyLeg := GreedyTotal;

  if not FStats.LayoutOK then
      FStats.Note := 'layout failed: no agents'
  else if not FStats.AssignOK then
      FStats.Note := 'assignment incomplete'
  else if FStats.InvalidUsed > 0 then
      FStats.Note := Format('%d units forced into blocked slots',
        [FStats.InvalidUsed])
  else
      FStats.Note := Format('all %d units on legal slots', [FStats.AssignedUnits]);
end;

procedure TNavFormDemo.UpdateView(W, H: Integer);
var
  LegendH, AvailH, S: Double;
begin
  FViewW := Max(1, W);
  FViewH := Max(1, H);
  LegendH := 58;
  AvailH := FViewH - LegendH - 16;
  if AvailH < 40 then
      AvailH := FViewH;
  S := Min((FViewW - 24) / CFormWorldW, AvailH / CFormWorldH);
  if S <= 0.02 then
      S := 0.02;
  FScale := S;
  FOffX := (FViewW - CFormWorldW * S) * 0.5;
  FOffY := 8 + (AvailH - CFormWorldH * S) * 0.5;
  if FOffY < 8 then
      FOffY := 8;
end;

function TNavFormDemo.ToScreen(const P: TVec2): TVec2;
begin
  Result := Make2DPoint(FOffX + P[0] * FScale, FOffY + P[1] * FScale);
end;

function TNavFormDemo.ToWorld(const P: TVec2): TVec2;
begin
  if FScale <= 0.0001 then
      Exit(NULLPoint);
  Result := Make2DPoint((P[0] - FOffX) / FScale, (P[1] - FOffY) / FScale);
end;

function TNavFormDemo.LegColor(T: Double): TDEColor;
var
  U: Double;
begin
  U := EnsureRange(T, 0, 1);
  if U < 0.5 then
    begin
      T := U * 2;
      Result := DEColor(0.40 + (0.95 - 0.40) * T, 0.90 + (0.85 - 0.90) * T,
        0.55 + (0.30 - 0.55) * T, 0.85);
    end
  else
    begin
      T := (U - 0.5) * 2;
      Result := DEColor(0.95, 0.85 + (0.35 - 0.85) * T, 0.30 + (0.30 - 0.30) * T,
        0.85);
    end;
end;

procedure TNavFormDemo.DrawWalls(D: TDrawEngine);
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

procedure TNavFormDemo.DrawSlots(D: TDrawEngine; const Opt: TNavFormDrawOptions);
var
  I: Integer;
  A: TVec2;
  H: Double;
  R: TRectV2;
  C: TDEColor;
begin
  for I := 0 to FLayout.Count - 1 do
    begin
      A := ToScreen(FLayout[I].World);
      { Draw the footprint at 40 percent of the spacing, which is how the slot
        will actually look once an agent stands on it. }
      H := Max(4.0, 0.4 * FStats.Spacing * FScale);
      if FLayout[I].Valid then
          C := C_SLOT_OK
      else
          C := C_SLOT_BAD;
      R := RectV2(A[0] - H, A[1] - H, A[0] + H, A[1] + H);
      D.DrawBox(R, C, 1.2);
      if not FLayout[I].Valid then
        begin
          { A blocked slot is drawn as a cross so it cannot be mistaken for an
            empty legal slot at small zoom. }
          D.DrawLine(Vec2(R[0][0], R[0][1]), Vec2(R[1][0], R[1][1]), C, 1.2);
          D.DrawLine(Vec2(R[1][0], R[0][1]), Vec2(R[0][0], R[1][1]), C, 1.2);
        end;
    end;
end;

procedure TNavFormDemo.DrawSlotLabels(D: TDrawEngine);
var
  I: Integer;
  A: TVec2;
  H: Double;
  C: TDEColor;
begin
  for I := 0 to FLayout.Count - 1 do
    begin
      A := ToScreen(FLayout[I].World);
      H := Max(4.0, 0.4 * FStats.Spacing * FScale);
      if FLayout[I].Valid then
          C := C_SLOT_OK
      else
          C := C_SLOT_BAD;
      { Inside the box: above it would sit on the row behind and become
        unreadable exactly when the formation is dense. }
      D.DrawText(IntToStr(I), 10.5,
        RectV2(A[0] - H, A[1] - 7, A[0] + H, A[1] + 7), C, True);
    end;
end;

procedure TNavFormDemo.DrawLinks(D: TDrawEngine; const Opt: TNavFormDrawOptions);
var
  I: Integer;
  A, B: TVec2;
  MaxD: Double;
begin
  MaxD := FStats.MaxLeg;
  if MaxD < 1 then
      MaxD := 1;
  for I := 0 to High(FLegs) do
    begin
      A := ToScreen(FUnits[I].DirectPosition);
      B := ToScreen(FLayout.SlotWorldForUnit(I));
      D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]),
        LegColor(FLegs[I] / MaxD), 1.2);
    end;
end;

procedure TNavFormDemo.DrawUnits(D: TDrawEngine; const Opt: TNavFormDrawOptions);
var
  I: Integer;
  A, B: TVec2;
  R: Double;
  H: TVec2;
begin
  R := Max(3.0, CFormRadius * FScale);
  for I := 0 to Length(FUnits) - 1 do
    begin
      A := ToScreen(FUnits[I].DirectPosition);
      D.FillEllipse(Vec2(A[0], A[1]), R, C_UNIT);
      D.DrawEllipse(Vec2(A[0], A[1]), R, C_UNIT_EDGE);
      { A short nose shows the body heading, so a reader can tell that the
        formation faces the travel direction rather than the map axes.  The
        vector comes from TNavBio.HeadingVector: converting RollAngle here by
        hand with (Sin, -Cos) mirrored the nose in X and pointed every diagonal
        heading the wrong way. }
      H := FUnits[I].HeadingVector;
      B := Make2DPoint(A[0] + H[0] * R * 1.7, A[1] + H[1] * R * 1.7);
      D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_NOSE, 1.2);
    end;
end;

procedure TNavFormDemo.DrawUnitLabels(D: TDrawEngine);
var
  I: Integer;
  A: TVec2;
  R: Double;
begin
  R := Max(3.0, CFormRadius * FScale);
  for I := 0 to Length(FUnits) - 1 do
    begin
      A := ToScreen(FUnits[I].DirectPosition);
      D.DrawText(IntToStr(I), 10.5,
        RectV2(A[0] - 12, A[1] + R + 1, A[0] + 12, A[1] + R + 15),
        C_TEXT_DIM, True);
    end;
end;

procedure TNavFormDemo.DrawAxes(D: TDrawEngine);
var
  A, B: TVec2;
  C: TVec2;
  Fwd, Right: TVec2;
begin
  A := ToScreen(FTarget);
  Fwd := FLayout.Forward;
  Right := FLayout.Right;
  B := Make2DPoint(A[0] + Fwd[0] * 70 * FScale, A[1] + Fwd[1] * 70 * FScale);
  D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_FWD, 2.0);
  C := Make2DPoint(A[0] + Right[0] * 70 * FScale, A[1] + Right[1] * 70 * FScale);
  D.DrawLine(Vec2(A[0], A[1]), Vec2(C[0], C[1]), C_RIGHT, 2.0);
  D.DrawText('F', 12, RectV2(B[0] + 3, B[1] - 9, B[0] + 22, B[1] + 9), C_FWD,
    False);
  D.DrawText('R', 12, RectV2(C[0] + 3, C[1] - 9, C[0] + 22, C[1] + 9), C_RIGHT,
    False);
  { A small crosshair, not filled rings: the target sits in the middle of the
    slot row and anything bigger hides the slot numbers. }
  D.DrawEllipse(Vec2(A[0], A[1]), 7, C_TARGET);
  D.DrawLine(Vec2(A[0] - 6, A[1]), Vec2(A[0] + 6, A[1]), C_TARGET, 1.0);
  D.DrawLine(Vec2(A[0], A[1] - 6), Vec2(A[0], A[1] + 6), C_TARGET, 1.0);
end;

procedure TNavFormDemo.DrawLegend(D: TDrawEngine);
var
  Y, X, I, Right: Integer;
  R: TRectV2;
  C: TDEColor;
  HasRamp: Boolean;

  { The legend has to survive being drawn into an 894 pixel page (the window)
    and a 1200 pixel page (the preview), so every item is laid out from a
    running cursor instead of hard coded columns. }
  function NextX(const Caption: string; IconWidth: Integer): Integer;
  begin
    { 6.9 pixels per character at size 11 is a deliberately pessimistic
      estimate; the cost of guessing low is visible overlap. }
    Result := X + IconWidth + 6;
    X := Result + Round(Length(Caption) * 6.9) + 22;
  end;

begin
  Y := Round(FViewH - 46);
  Right := Min(FViewW - 10, 1150);
  R := RectV2(10, Y - 6, Right, Y + 36);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.86));

  { Items are drawn left to right and simply stop when the page runs out; a
    clipped legend is worse than a shorter one. }
  X := 22;

  if X + 19 + Round(Length('legal slot') * 6.9) <= Right then
    begin
      D.DrawBox(RectV2(X, Y, X + 13, Y + 13), C_SLOT_OK, 1.2);
      I := NextX('legal slot', 13);
      D.DrawText('legal slot', 11, RectV2(I, Y - 3, I + 120, Y + 17), C_TEXT,
        False);
    end;

  if X + 19 + Round(Length('blocked slot') * 6.9) <= Right then
    begin
      D.DrawBox(RectV2(X, Y, X + 13, Y + 13), C_SLOT_BAD, 1.2);
      D.DrawLine(Vec2(X, Y), Vec2(X + 13, Y + 13), C_SLOT_BAD, 1.0);
      D.DrawLine(Vec2(X + 13, Y), Vec2(X, Y + 13), C_SLOT_BAD, 1.0);
      I := NextX('blocked slot', 13);
      D.DrawText('blocked slot', 11, RectV2(I, Y - 3, I + 130, Y + 17),
        C_TEXT, False);
    end;

  if X + 18 + Round(Length('agent') * 6.9) <= Right then
    begin
      D.FillEllipse(Vec2(X + 6, Y + 6), 6, C_UNIT);
      I := NextX('agent', 12);
      D.DrawText('agent', 11, RectV2(I, Y - 3, I + 80, Y + 17), C_TEXT, False);
    end;

  if X + 26 + Round(Length('nose = leg') * 6.9) <= Right then
    begin
      D.FillEllipse(Vec2(X + 7, Y + 6), 5, C_UNIT);
      D.DrawLine(Vec2(X + 7, Y + 6), Vec2(X + 25, Y + 6), C_NOSE, 1.2);
      I := NextX('nose = leg', 20);
      D.DrawText('nose = leg', 11, RectV2(I, Y - 3, I + 120, Y + 17),
        C_TEXT_DIM, False);
    end;

  if X + 30 + Round(Length('forward') * 6.9) <= Right then
    begin
      D.DrawLine(Vec2(X, Y + 6), Vec2(X + 24, Y + 6), C_FWD, 2.0);
      I := NextX('forward', 24);
      D.DrawText('forward', 11, RectV2(I, Y - 3, I + 90, Y + 17), C_TEXT_DIM,
        False);
    end;

  if X + 30 + Round(Length('right') * 6.9) <= Right then
    begin
      D.DrawLine(Vec2(X, Y + 6), Vec2(X + 24, Y + 6), C_RIGHT, 2.0);
      I := NextX('right', 24);
      D.DrawText('right', 11, RectV2(I, Y - 3, I + 80, Y + 17), C_TEXT_DIM,
        False);
    end;

  if X + 86 + Round(Length('assignment leg') * 6.9) <= Right then
    begin
      for I := 0 to 15 do
        begin
          C := LegColor(I / 15);
          D.FillBox(RectV2(X + I * 5, Y + 1, X + I * 5 + 5, Y + 12), C);
        end;
      Inc(X, 80);
      I := NextX('assignment leg', 0);
      D.DrawText('assignment leg', 11, RectV2(I, Y - 3, I + 140, Y + 17),
        C_TEXT_DIM, False);
      HasRamp := True;
    end
  else
      HasRamp := False;

  { Say it out loud: the legs are straight lines on purpose.  Routing around
    the walls is demo 401's subject, not this one's.  It only makes sense next
    to the leg colour ramp, so it goes away with it. }
  if HasRamp and (X + 6 + Round(Length('routing: demo 401') * 6.9) <= Right) then
      D.DrawText('routing: demo 401', 11, RectV2(X, Y - 3, Right - 6, Y + 17),
        C_TEXT_DIM, False);
end;

procedure TNavFormDemo.DrawHud(D: TDrawEngine);
var
  R: TRectV2;
begin
  R := RectV2(14, 14, 520, 100);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.82));
  D.DrawText(Format('%s formation  -  %d slots  -  spacing %.0f',
    [ShapeName, FStats.Slots, FStats.Spacing]), 15,
    RectV2(24, 18, 510, 40), C_TEXT, False);
  { The cost is a sum of squared distances, so it is large; k units keep it
    readable without changing what it means. }
  D.DrawText(Format('cost %.1f k u2   greedy %.1f k u2   avg leg %.0f u',
    [FStats.TotalSq / 1000, FStats.GreedySq / 1000,
     FStats.TotalLeg / Max(1, FStats.Units)]),
    12, RectV2(24, 44, 510, 64), C_TEXT_DIM, False);
  D.DrawText(Format('%d units   %d legal slots   assign %.1f ms',
    [FStats.Units, FStats.ValidSlots, FStats.AssignMS]), 12,
    RectV2(24, 66, 510, 86), C_TEXT_DIM, False);
end;

procedure TNavFormDemo.Draw(Dst: TMRaster; W, H: Integer;
  const Opt: TNavFormDrawOptions);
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

    { Grid first, so slots and bodies sit on a reference the eye can measure. }
    I := 0;
    while I <= CFormWorldW do
      begin
        A := ToScreen(Make2DPoint(I, 0));
        B := ToScreen(Make2DPoint(I, CFormWorldH));
        D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_GRID, 1.0);
        Inc(I, 100);
      end;
    I := 0;
    while I <= CFormWorldH do
      begin
        A := ToScreen(Make2DPoint(0, I));
        B := ToScreen(Make2DPoint(CFormWorldW, I));
        D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_GRID, 1.0);
        Inc(I, 100);
      end;

    if Opt.ShowWalls then
        DrawWalls(D);
    if Opt.ShowAxes then
        DrawAxes(D);
    if Opt.ShowSlots then
        DrawSlots(D, Opt);
    if Opt.ShowLinks then
        DrawLinks(D, Opt);
    DrawUnits(D, Opt);
    if Opt.ShowIndices then
      begin
        DrawSlotLabels(D);
        DrawUnitLabels(D);
      end;

    A := ToScreen(Make2DPoint(0, 0));
    B := ToScreen(Make2DPoint(CFormWorldW, CFormWorldH));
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

function TNavFormDemo.SelfTest: string;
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

  { The local frame contract: world = target + right * x + forward * y. }
  function FrameConsistent(out Worst: Double): Boolean;
  var
    K: Integer;
    Expect, Diff: Double;
  begin
    Result := True;
    Worst := 0;
    for K := 0 to FLayout.Count - 1 do
      begin
        Expect := (FLayout.Target[0] + FLayout.Right[0] * FLayout[K].Local[0] +
          FLayout.Forward[0] * FLayout[K].Local[1]) - FLayout[K].World[0];
        Diff := Abs(Expect);
        Expect := (FLayout.Target[1] + FLayout.Right[1] * FLayout[K].Local[0] +
          FLayout.Forward[1] * FLayout[K].Local[1]) - FLayout[K].World[1];
        Diff := Max(Diff, Abs(Expect));
        if Diff > Worst then
            Worst := Diff;
        if Diff > 0.01 then
            Result := False;
      end;
  end;

  { The drawn nose must point along the leg that is drawn for the same pair.

    The comparison is between two angles derived independently: the angle of the
    unit vector the renderer actually uses (TNavBio.HeadingVector) and the angle
    of the geometric leg.  A mirrored heading conversion passes a tautological
    "RollAngle equals the leg angle" test, but it cannot pass this one: on a
    diagonal leg the two angles then differ by twice the leg angle. }
  function NoseAim(out Worst: Double): Boolean;
  var
    K: Integer;
    Dir: TVec2;
    Ang: Double;
  begin
    Worst := 0;
    for K := 0 to High(FLegs) do
      begin
        if FLayout.SlotIndexForUnit(K) < 0 then
            Continue;
        Dir := Vec2Sub(FLayout.SlotWorldForUnit(K), FUnits[K].DirectPosition);
        if Sqrt(Sqr(Dir[0]) + Sqr(Dir[1])) < 1 then
            Continue;
        Ang := AngleDistance(CalcAngle(NULLPoint, FUnits[K].HeadingVector),
          CalcAngle(NULLPoint, Dir));
        if Ang > Worst then
            Worst := Ang;
      end;
    Result := Worst <= 0.5;
  end;

  { Squared distance from agent I to slot J - the solver's cost term. }
  function DistSq(I, J: Integer): Double;
  var
    DX, DY: Double;
  begin
    DX := FUnits[I].DirectPosition[0] - FLayout[J].World[0];
    DY := FUnits[I].DirectPosition[1] - FLayout[J].World[1];
    Result := DX * DX + DY * DY;
  end;

  { An optimal assignment admits no pairwise swap that lowers the cost.  This is
    an independent check of the solver: it never looks at the solver's own
    numbers, only at the assignment it produced.  The reported figure is the
    smallest delta found, so a comfortable margin is visible. }
  function NoImprovingSwap(out MinDelta: Double): Boolean;
  var
    A, B, AI, AJ: Integer;
    Delta, Cur: Double;
  begin
    Result := True;
    MinDelta := 1.0E30;
    for A := 0 to FStats.Units - 1 do
      begin
        AI := FLayout.SlotIndexForUnit(A);
        if AI < 0 then
            Continue;
        for B := A + 1 to FStats.Units - 1 do
          begin
            AJ := FLayout.SlotIndexForUnit(B);
            if AJ < 0 then
                Continue;
            Cur := DistSq(A, AI) + DistSq(B, AJ);
            Delta := DistSq(A, AJ) + DistSq(B, AI) - Cur;
            if Delta < MinDelta then
                MinDelta := Delta;
            if Delta < -1.0E-6 then
                Result := False;
          end;
      end;
    if MinDelta > 1.0E29 then
        MinDelta := 0;
  end;

  function AssignmentIsPermutation: Boolean;
  var
    K, J: Integer;
    Seen: array of Boolean;
    Idx: Integer;
  begin
    Result := True;
    SetLength(Seen, FLayout.Count);
    for K := 0 to High(Seen) do
        Seen[K] := False;
    for K := 0 to High(FLegs) do
      begin
        Idx := FLayout.SlotIndexForUnit(K);
        if (Idx < 0) or (Idx >= FLayout.Count) then
            Exit(False);
        if Seen[Idx] then
            Exit(False);
        Seen[Idx] := True;
      end;
    for J := 0 to High(Seen) do
        if not Seen[J] then
            Result := False;
  end;

  procedure CountValid(out Total, Valid: Integer);
  var
    K: Integer;
  begin
    Total := FLayout.Count;
    Valid := 0;
    for K := 0 to FLayout.Count - 1 do
      if FLayout[K].Valid then
          Inc(Valid);
  end;

var
  Shapes: array[0..3] of TFormationShape;
  K, I, Total, Valid, InvalidAssigned, BlockedAssigned: Integer;
  Worst, Before, After, AutoSpacing: Double;
  WorstDelta, NoseWorst: Double;
  AssignOk, PermOk, FrameOk, SwapOk, NoseOk: Boolean;
  StoredTarget: TVec2;
begin
  L := TStringList.Create;
  try
    FailCount := 0;
    L.Add('Nav demo 403 - Formation self test');
    L.Add(Format('world=%dx%d units=%d radius=%d',
      [CFormWorldW, CFormWorldH, CFormUnits, CFormRadius]));

    Shapes[0] := fsGrid;
    Shapes[1] := fsWedge;
    Shapes[2] := fsLine;
    Shapes[3] := fsCircle;

    for K := 0 to 3 do
      begin
        SetShape(Shapes[K]);
        L.Add('');
        L.Add('shape ' + ShapeName + Format(' (%d slots, spacing %.1f)',
          [FStats.Slots, FStats.Spacing]));

        Check('layout built', FStats.LayoutOK and
          (FStats.Slots = FStats.Units),
          Format('%d slots for %d units', [FStats.Slots, FStats.Units]));

        AssignOk := FStats.AssignOK and (FStats.AssignedUnits = FStats.Units);
        PermOk := AssignmentIsPermutation;
        Check('assignment complete and injective', AssignOk and PermOk,
          Format('%d assigned, permutation %d',
            [FStats.AssignedUnits, Ord(PermOk)]));

        FrameOk := FrameConsistent(Worst);
        Check('local frame contract', FrameOk,
          Format('worst deviation %.4f u', [Worst]));

        NoseOk := NoseAim(NoseWorst);
        Check('nose points along the assigned leg', NoseOk,
          Format('worst %.2f deg off', [NoseWorst]));

        Check('spacing honours two radii plus gap',
          FStats.Spacing >= 2 * CFormRadius + 6 - 0.01,
          Format('%.1f u', [FStats.Spacing]));

        { The solver's own objective is the sum of squared distances, so greedy
          is only a floor for that metric, never for the linear total. }
        Check('cost not worse than greedy',
          FStats.TotalSq <= FStats.GreedySq + 1.0,
          Format('%.0f vs greedy %.0f u2', [FStats.TotalSq, FStats.GreedySq]));

        SwapOk := NoImprovingSwap(WorstDelta);
        Check('no improving pairwise swap', SwapOk,
          Format('smallest swap delta %.0f u2', [WorstDelta]));

        Before := FStats.TotalLeg;
        Rebuild;
        After := FStats.TotalLeg;
        Check('assignment is deterministic', Abs(After - Before) < 0.001,
          Format('%.1f u', [After]));
      end;

    { Forced blockage: centring the formation on a wall has to leave some slots
      illegal, and only the surplus units may then occupy them. }
    SetShape(fsGrid);
    StoredTarget := FTarget;
    SetTarget(Make2DPoint(161, 120));
    CountValid(Total, Valid);
    InvalidAssigned := 0;
    for I := 0 to FStats.Units - 1 do
      if FLayout.SlotIndexForUnit(I) >= 0 then
        if not FLayout[FLayout.SlotIndexForUnit(I)].Valid then
            Inc(InvalidAssigned);
    BlockedAssigned := FStats.Units - Valid;
    if BlockedAssigned < 0 then
        BlockedAssigned := 0;
    L.Add('');
    L.Add('forced blockage at 313,150');
    Check('blocked slots detected', (Total > 0) and (Valid < Total),
      Format('%d of %d slots legal', [Valid, Total]));
    Check('blocked slots used only as overflow',
      InvalidAssigned = BlockedAssigned,
      Format('%d overflow units, expected %d', [InvalidAssigned,
       BlockedAssigned]));
    Check('every unit still has a slot', FStats.AssignedUnits = FStats.Units,
      Format('%d of %d', [FStats.AssignedUnits, FStats.Units]));

    SetTarget(StoredTarget);

    { Fixed forward: with face-travel off the frame must be the map axes. }
    SetFaceTravel(False);
    L.Add('');
    L.Add('fixed forward');
    Check('forward locked to +x',
      (Abs(FLayout.Forward[0] - 1) < 0.001) and
      (Abs(FLayout.Forward[1]) < 0.001),
      Format('%.3f , %.3f', [FLayout.Forward[0], FLayout.Forward[1]]));
    AutoSpacing := FLayout.Spacing;
    Check('spacing resolved above minimum',
      AutoSpacing >= 2 * CFormRadius + 6 - 0.01,
      Format('%.1f u', [AutoSpacing]));
    SetFaceTravel(True);

    SetShape(fsGrid);
    L.Add('');
    L.Add(Format('TOTAL_FAIL=%d', [FailCount]));
    Result := L.Text;
  finally
    L.Free;
  end;
end;

end.
