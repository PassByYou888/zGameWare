{ ****************************************************************************** }
{ * Navigation formation layout                                               * }
{ *                                                                            * }
{ * StarCraft-style group movement needs two separate decisions:              * }
{ *   1. where each agent should stand relative to the group destination;     * }
{ *   2. which agent goes to which slot.                                      * }
{ *                                                                            * }
{ * This unit only solves those two geometric problems.  It deliberately does  * }
{ * not move agents or plan paths, so slot generation and assignment can be    * }
{ * tested in isolation.  Slot positions are expressed in a local frame:       * }
{ *   local.x = lateral offset (right of travel direction)                    * }
{ *   local.y = forward offset (travel direction)                             * }
{ * The world transform is target + right * local.x + forward * local.y.      * }
{ ****************************************************************************** }
unit GW.Nav.Formation;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Core, Math, Z.Geometry2D, GW.Nav.Pass;

type
  TFormationShape = (fsGrid, fsWedge, fsLine, fsCircle);

  TFormationParams = record
    Shape: TFormationShape;
    // Minimum centre-to-centre spacing.  Values <= 0 request automatic spacing
    // from the largest agent diameter plus a two unit gap.
    Spacing: TGeoFloat;
    // Travel direction.  A zero vector requests automatic direction from the
    // group centroid to the target.
    Forward: TVec2;
  end;

  TFormationSlot = record
    Local: TVec2;
    World: TVec2;
    Valid: Boolean;
  end;

  TFormationAssignment = array of Integer;
  TFormationCostMatrix = array of array of Double;

  TFormationLayout = class(TCore_Object_Intermediate)
  private
    FBios: TCore_ListForObj;
    FSlots: array of TFormationSlot;
    FAssignment: TFormationAssignment;
    FTarget: TVec2;
    FForward: TVec2;
    FRight: TVec2;
    FSpacing: TGeoFloat;
    FShape: TFormationShape;

    function GetCount: Integer;
    function GetSlot(Index: Integer): TFormationSlot;
    procedure AddLocalSlot(const X, Y: TGeoFloat);
    procedure GenerateGridSlots(Count_: Integer);
    procedure GenerateWedgeSlots(Count_: Integer);
    procedure GenerateLineSlots(Count_: Integer);
    procedure GenerateCircleSlots(Count_: Integer);
    function SolveAssignment(const Cost: TFormationCostMatrix;
      RowCount, ColCount: Integer; var Assign: TFormationAssignment): Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    { * Build slots around Target.  Forward is taken from Params or computed
      * from the live agent centroid.  Returns False for an empty agent list. }
    function Build(Bios: TCore_ListForObj; const Target: TVec2;
      const Params: TFormationParams): Boolean;

    { * Assign every agent to a distinct slot using a rectangular Hungarian
      * solver.  The cost is squared travel distance plus a large penalty when
      * the agent cannot stand in the slot with its own radius. }
    function AssignSlots: Boolean;

    function SlotWorldForUnit(UnitIndex: Integer): TVec2;
    function SlotLocalForUnit(UnitIndex: Integer): TVec2;
    function SlotIndexForUnit(UnitIndex: Integer): Integer;

    property Count: Integer read GetCount;
    property Slots[Index: Integer]: TFormationSlot read GetSlot; default;
    property Assignment: TFormationAssignment read FAssignment;
    property Target: TVec2 read FTarget;
    property Forward: TVec2 read FForward;
    property Right: TVec2 read FRight;
    property Spacing: TGeoFloat read FSpacing;
    property Shape: TFormationShape read FShape;
  end;

function DefaultFormationParams: TFormationParams;

implementation

function DefaultFormationParams: TFormationParams;
begin
  Result.Shape := fsGrid;
  Result.Spacing := 0;
  Result.Forward := NULLPoint;
end;

constructor TFormationLayout.Create;
begin
  inherited Create;
  FBios := nil;
  SetLength(FSlots, 0);
  SetLength(FAssignment, 0);
  FTarget := NULLPoint;
  FForward := Make2DPoint(0, 1);
  FRight := Make2DPoint(1, 0);
  FSpacing := 1;
  FShape := fsGrid;
end;

destructor TFormationLayout.Destroy;
begin
  SetLength(FSlots, 0);
  SetLength(FAssignment, 0);
  inherited Destroy;
end;

function TFormationLayout.GetCount: Integer;
begin
  Result := Length(FSlots);
end;

function TFormationLayout.GetSlot(Index: Integer): TFormationSlot;
begin
  Result := FSlots[Index];
end;

procedure TFormationLayout.AddLocalSlot(const X, Y: TGeoFloat);
var
  N: Integer;
  Local, World: TVec2;
begin
  N := Length(FSlots);
  SetLength(FSlots, N + 1);
  Local := Make2DPoint(X, Y);
  World := Make2DPoint(
    FTarget[0] + FRight[0] * Local[0] + FForward[0] * Local[1],
    FTarget[1] + FRight[1] * Local[0] + FForward[1] * Local[1]);
  FSlots[N].Local := Local;
  FSlots[N].World := World;
  FSlots[N].Valid := True;
end;

procedure TFormationLayout.GenerateGridSlots(Count_: Integer);
var
  Cols, Rows, Row, Col: Integer;
  X, Y: TGeoFloat;
begin
  if Count_ <= 0 then
      Exit;

  // A grid is a real rectangular formation, not concentric rings.  SC2-style
  // group moves keep a stable frontage: widen sideways first, then add rows.
  Cols := Ceil(Sqrt(Count_));
  if Cols < 1 then
      Cols := 1;
  Rows := Ceil(Count_ / Cols);
  for Row := 0 to Rows - 1 do
    for Col := 0 to Cols - 1 do
      begin
        X := (Col - (Cols - 1) * 0.5) * FSpacing;
        // The command point is the front edge of the formation; additional
        // ranks echelon behind it along -forward.  This matches the way RTS
        // move orders keep the destination in front of the arriving squad.
        Y := -Row * FSpacing;
        AddLocalSlot(X, Y);
        if Length(FSlots) >= Count_ then
            Exit;
      end;
end;

procedure TFormationLayout.GenerateWedgeSlots(Count_: Integer);
var
  Row, Col, RowCount: Integer;
  X, Y: TGeoFloat;
begin
  // A wedge has one leader in front and progressively wider rows behind.
  Row := 0;
  while Length(FSlots) < Count_ do
    begin
      RowCount := Row + 1;
      Y := -Row * FSpacing;
      for Col := 0 to RowCount - 1 do
        begin
          X := (Col - (RowCount - 1) * 0.5) * FSpacing;
          AddLocalSlot(X, Y);
          if Length(FSlots) >= Count_ then
              Break;
        end;
      Inc(Row);
    end;
end;

procedure TFormationLayout.GenerateLineSlots(Count_: Integer);
var
  I: Integer;
  X: TGeoFloat;
begin
  // A line is perpendicular to the travel direction, centred on the target.
  for I := 0 to Count_ - 1 do
    begin
      X := (I - (Count_ - 1) * 0.5) * FSpacing;
      AddLocalSlot(X, 0);
    end;
end;

procedure TFormationLayout.GenerateCircleSlots(Count_: Integer);
var
  Ring, K, J: Integer;
  Radius, Angle: TGeoFloat;
begin
  AddLocalSlot(0, 0);
  Ring := 1;
  while Length(FSlots) < Count_ do
    begin
      Radius := Ring * FSpacing;
      K := Max(6, Round(2 * Pi * Ring));
      for J := 0 to K - 1 do
        begin
          Angle := 2 * Pi * J / K;
          AddLocalSlot(Cos(Angle) * Radius, Sin(Angle) * Radius);
          if Length(FSlots) >= Count_ then
              Break;
        end;
      Inc(Ring);
    end;
end;

function TFormationLayout.Build(Bios: TCore_ListForObj; const Target: TVec2;
  const Params: TFormationParams): Boolean;
var
  I: Integer;
  Bio: TNavBio;
  MaxRadius, AutoSpacing: TGeoFloat;
  Centroid, Dir: TVec2;
begin
  Result := False;
  FBios := Bios;
  FTarget := Target;
  FShape := Params.Shape;
  SetLength(FAssignment, 0);
  SetLength(FSlots, 0);

  if (Bios = nil) or (Bios.Count <= 0) then
      Exit;

  MaxRadius := 0;
  Centroid := NULLPoint;
  for I := 0 to Bios.Count - 1 do
    begin
      Bio := Bios[I] as TNavBio;
      MaxRadius := Max(MaxRadius, Bio.radius);
      Centroid := Make2DPoint(Centroid[0] + Bio.DirectPosition[0],
        Centroid[1] + Bio.DirectPosition[1]);
    end;
  Centroid := Make2DPoint(Centroid[0] / Bios.Count, Centroid[1] / Bios.Count);

  // Two agents must never start with overlapping bodies.  A two unit gap also
  // prevents the collision pass from constantly pushing neighbours apart.
  AutoSpacing := MaxRadius * 2 + 6;
  FSpacing := Params.Spacing;
  if FSpacing <= 0 then
      FSpacing := AutoSpacing;
  if FSpacing < AutoSpacing then
      FSpacing := AutoSpacing;

  Dir := Params.Forward;
  if (Abs(Dir[0]) < 1.0e-6) and (Abs(Dir[1]) < 1.0e-6) then
      Dir := Vec2Sub(Target, Centroid);
  if (Abs(Dir[0]) < 1.0e-6) and (Abs(Dir[1]) < 1.0e-6) then
      Dir := Make2DPoint(0, 1);
  FForward := PointNormalize(Dir);
  // Right is the forward vector rotated by -90 degrees.  This is independent
  // of the visual angle convention used by TMovementEngine.
  FRight := Make2DPoint(FForward[1], -FForward[0]);

  case FShape of
    fsGrid: GenerateGridSlots(Bios.Count);
    fsWedge: GenerateWedgeSlots(Bios.Count);
    fsLine: GenerateLineSlots(Bios.Count);
    fsCircle: GenerateCircleSlots(Bios.Count);
  end;

  Result := Length(FSlots) >= Bios.Count;
end;

function TFormationLayout.SolveAssignment(const Cost: TFormationCostMatrix;
  RowCount, ColCount: Integer; var Assign: TFormationAssignment): Boolean;
var
  U, V, MinV: array of Double;
  P, Way: array of Integer;
  I, J, J0, J1, I0: Integer;
  Delta, Cur: Double;
  Used: array of Boolean;
begin
  Result := False;
  if (RowCount <= 0) or (ColCount < RowCount) then
      Exit;

  SetLength(Assign, RowCount);
  for I := 0 to RowCount - 1 do
      Assign[I] := -1;

  SetLength(U, RowCount + 1);
  SetLength(V, ColCount + 1);
  SetLength(P, ColCount + 1);
  SetLength(Way, ColCount + 1);
  SetLength(MinV, ColCount + 1);
  SetLength(Used, ColCount + 1);

  for I := 0 to RowCount - 1 do
    begin
      P[0] := I + 1;
      J0 := 0;
      for J := 0 to ColCount - 1 do
        begin
          MinV[J + 1] := 1.0e100;
          Way[J + 1] := 0;
        end;
      for J := 0 to ColCount do
          Used[J] := False;

      repeat
        Used[J0] := True;
        I0 := P[J0];
        Delta := 1.0e100;
        J1 := 0;
        for J := 1 to ColCount do
          if not Used[J] then
            begin
              Cur := Cost[I0 - 1][J - 1] - U[I0] - V[J];
              if Cur < MinV[J] then
                begin
                  MinV[J] := Cur;
                  Way[J] := J0;
                end;
              if MinV[J] < Delta then
                begin
                  Delta := MinV[J];
                  J1 := J;
                end;
            end;

        if J1 = 0 then
            Exit;

        for J := 0 to ColCount do
          if Used[J] then
            begin
              U[P[J]] := U[P[J]] + Delta;
              V[J] := V[J] - Delta;
            end
          else
              MinV[J] := MinV[J] - Delta;

        J0 := J1;
      until P[J0] = 0;

      repeat
        J1 := Way[J0];
        P[J0] := P[J1];
        J0 := J1;
      until J0 = 0;
    end;

  for J := 1 to ColCount do
    if P[J] <> 0 then
        Assign[P[J] - 1] := J - 1;

  Result := True;
  for I := 0 to RowCount - 1 do
    if Assign[I] < 0 then
        Result := False;
end;

function TFormationLayout.AssignSlots: Boolean;
var
  I, J: Integer;
  Bio: TNavBio;
  Cost: TFormationCostMatrix;
  D: Double;
begin
  Result := False;
  if (FBios = nil) or (FBios.Count <= 0) or (Length(FSlots) < FBios.Count) then
      Exit;

  SetLength(Cost, FBios.Count);
  // A slot can be legal for a small agent while illegal for a large one.
  // Valid therefore means "legal for at least one group member", not
  // "legal for the agent that happened to be visited last".
  for J := 0 to Length(FSlots) - 1 do
      FSlots[J].Valid := False;
  for I := 0 to FBios.Count - 1 do
    begin
      SetLength(Cost[I], Length(FSlots));
      Bio := FBios[I] as TNavBio;
      for J := 0 to Length(FSlots) - 1 do
        begin
          D := PointDistance(Bio.DirectPosition, FSlots[J].World);
          Cost[I][J] := D * D;

          // A slot that violates clearance must not win merely because it is
          // close.  The large constant is much bigger than any scene distance,
          // but still finite so the solver can finish on a fully blocked map.
          // Slots are formation destinations for this same group.  Another
          // member standing there right now is not a wall; it will move to its
          // own slot.  Only static geometry invalidates a slot here.
          if not Bio.PassManager.PointOk(Bio.radius, FSlots[J].World, FBios) then
              Cost[I][J] := Cost[I][J] + 1.0e12
          else
              FSlots[J].Valid := True;
        end;
    end;

  Result := SolveAssignment(Cost, FBios.Count, Length(FSlots), FAssignment);
end;

function TFormationLayout.SlotWorldForUnit(UnitIndex: Integer): TVec2;
begin
  if (UnitIndex < 0) or (UnitIndex >= Length(FAssignment)) then
      Exit(NULLPoint);
  if (FAssignment[UnitIndex] < 0) or (FAssignment[UnitIndex] >= Length(FSlots)) then
      Exit(NULLPoint);
  Result := FSlots[FAssignment[UnitIndex]].World;
end;

function TFormationLayout.SlotLocalForUnit(UnitIndex: Integer): TVec2;
begin
  if (UnitIndex < 0) or (UnitIndex >= Length(FAssignment)) then
      Exit(NULLPoint);
  if (FAssignment[UnitIndex] < 0) or (FAssignment[UnitIndex] >= Length(FSlots)) then
      Exit(NULLPoint);
  Result := FSlots[FAssignment[UnitIndex]].Local;
end;

function TFormationLayout.SlotIndexForUnit(UnitIndex: Integer): Integer;
begin
  if (UnitIndex < 0) or (UnitIndex >= Length(FAssignment)) then
      Exit(-1);
  Result := FAssignment[UnitIndex];
end;

end.
