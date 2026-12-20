{ ****************************************************************************** }
{ * Navigation flow field                                                      * }
{ *                                                                            * }
{ * This unit is the group-level navigation layer.  It samples the existing   * }
{ * polygon clearance test onto a uniform grid, keeps only cells that a        * }
{ * reference radius can occupy, and builds one shared distance field from a   * }
{ * set of group destinations.  Every agent reads the same field, so the group * }
{ * does not need N independent A* searches and cannot disagree about which    * }
{ * side of an obstacle is the shortest route.                                 * }
{ *                                                                            * }
{ * The grid is deliberately conservative: one blocked corner invalidates a   * }
{ * diagonal step.  That prevents a circle from cutting through a thin corner  * }
{ * even when both diagonal endpoints have clearance.                          * }
{ ****************************************************************************** }
unit GW.Nav.FlowField;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils, Math, Z.Core, Z.Geometry2D, GW.Nav.Pass;

type
  { * Per-cell data.  Distance is the integrated cost to the nearest group
    * destination.  FlowX/FlowY is the normalized direction to the next cell
    * on that route.  Clearance is a small local wall-distance bucket used as
    * a mild comfort cost, not as a replacement for the radius test. }
  TNavFlowCell = record
    Walkable: Boolean;
    Reachable: Boolean;
    Goal: Boolean;
    Clearance: Integer;
    Distance: Double;
    FlowX: Single;
    FlowY: Single;
  end;

  TNavFlowField = class(TCore_Object_Intermediate)
  private
    FPassManager: TPolyPassManager;
    FIgnore: TCore_ListForObj;
    FRadius: TGeoFloat;
    FCellSize: TGeoFloat;
    FMinX, FMinY: TGeoFloat;
    FMaxX, FMaxY: TGeoFloat;
    FCols, FRows: Integer;
    FCells: array of TNavFlowCell;
    FBuildInfo: string;
    FMaxFiniteDistance: Double;

    FHeapCell: array of Integer;
    FHeapKey: array of Double;
    FHeapCount: Integer;
    FHeapCapacity: Integer;

    function CellIndex(IX, IY: Integer): Integer; inline;
    procedure DecodeIndex(Index: Integer; out IX, IY: Integer); inline;
    function InGrid(IX, IY: Integer): Boolean; inline;
    function CellCenter(IX, IY: Integer): TVec2; inline;
    procedure WorldToCell(const P: TVec2; out IX, IY: Integer); inline;
    function IsDiagonalWalkable(IX, IY, DX, DY: Integer): Boolean;
    function StepCost(FromIndex, ToIndex: Integer): Double;
    procedure HeapPush(ACell: Integer; AKey: Double);
    function HeapPop(out ACell: Integer; out AKey: Double): Boolean;
    procedure ResetDistance;
    procedure BuildClearance;
    function ChooseFlow(Index: Integer): Boolean;
    function NearestCell(const P: TVec2; RequireReachable: Boolean;
      out IX, IY: Integer): Boolean;
  public
    constructor Create;
    destructor Destroy; override;

    { * Build the walkability grid.  All geometry and static authored bodies
      * are tested through the existing TPasManager clearance API.  The ignore
      * list normally contains the moving group, so teammates are not walls. }
    function Build(PassManager: TPolyPassManager; Radius: TGeoFloat;
      Ignore: TCore_ListForObj; const Bounds: TRectV2;
      CellSize: TGeoFloat): Boolean;

    { * Flood the grid from the live agent positions.  This is used to choose
      * a landing that is actually reachable, not merely the closest surface
      * point across a wall. }
    function BuildReachability(const Sources: array of TVec2): Boolean;

    { * Multi-source Dijkstra from every formation slot.  The result is the
      * shared group route field.  Returns False when no goal maps to a
      * walkable cell. }
    function BuildFlow(const Goals: array of TVec2): Boolean;

    function NearestWalkablePoint(const P: TVec2; out Q: TVec2): Boolean;
    function NearestReachablePoint(const P: TVec2; out Q: TVec2): Boolean;
    function PointWalkable(const P: TVec2): Boolean;
    function PointReachable(const P: TVec2): Boolean;
    function DistanceAt(const P: TVec2; out D: Double): Boolean;
    function FlowAt(const P: TVec2; out Dir: TVec2): Boolean;

    { * Return a point a few cells ahead on the flow field.  The mover uses it
      * as a look-ahead target instead of chasing one grid cell at a time. }
    function FlowWaypoint(const P: TVec2; LookAhead: TGeoFloat;
      out W: TVec2): Boolean;

    { * Trace a diagnostic streamline.  This is not a movement path; it is a
      * visualization and regression aid that proves the shared field reaches
      * a real destination. }
    function TracePath(const Start: TVec2; MaxSteps: Integer;
      OutPath: TV2L): Boolean;

    function NextCell(IX, IY: Integer; out NX, NY: Integer): Boolean;
    function CellWalkable(IX, IY: Integer): Boolean;
    function CellReachable(IX, IY: Integer): Boolean;
    function CellIsGoal(IX, IY: Integer): Boolean;
    function CellDistance(IX, IY: Integer): Double;
    function CellFlowX(IX, IY: Integer): Single;
    function CellFlowY(IX, IY: Integer): Single;
    function CellCenterAt(IX, IY: Integer): TVec2;

    property PassManager: TPolyPassManager read FPassManager;
    property Radius: TGeoFloat read FRadius;
    property CellSize: TGeoFloat read FCellSize;
    property Cols: Integer read FCols;
    property Rows: Integer read FRows;
    property MinX: TGeoFloat read FMinX;
    property MinY: TGeoFloat read FMinY;
    property MaxX: TGeoFloat read FMaxX;
    property MaxY: TGeoFloat read FMaxY;
    property BuildInfo: string read FBuildInfo;
    property MaxFiniteDistance: Double read FMaxFiniteDistance;
  end;

implementation

const
  CInfinity = 1.0e30;
  CMaxGridCells = 500000;

constructor TNavFlowField.Create;
begin
  inherited Create;
  FPassManager := nil;
  FIgnore := nil;
  FRadius := 1;
  FCellSize := 1;
  FMinX := 0;
  FMinY := 0;
  FMaxX := 0;
  FMaxY := 0;
  FCols := 0;
  FRows := 0;
  SetLength(FCells, 0);
  FBuildInfo := '';
  FMaxFiniteDistance := 0;
  FHeapCount := 0;
  FHeapCapacity := 0;
  SetLength(FHeapCell, 0);
  SetLength(FHeapKey, 0);
end;

destructor TNavFlowField.Destroy;
begin
  SetLength(FCells, 0);
  SetLength(FHeapCell, 0);
  SetLength(FHeapKey, 0);
  inherited Destroy;
end;

function TNavFlowField.CellIndex(IX, IY: Integer): Integer;
begin
  Result := IY * FCols + IX;
end;

procedure TNavFlowField.DecodeIndex(Index: Integer; out IX, IY: Integer);
begin
  IY := Index div FCols;
  IX := Index - IY * FCols;
end;

function TNavFlowField.InGrid(IX, IY: Integer): Boolean;
begin
  Result := (IX >= 0) and (IX < FCols) and (IY >= 0) and (IY < FRows);
end;

function TNavFlowField.CellCenter(IX, IY: Integer): TVec2;
begin
  Result := Make2DPoint(FMinX + (IX + 0.5) * FCellSize,
    FMinY + (IY + 0.5) * FCellSize);
end;

procedure TNavFlowField.WorldToCell(const P: TVec2; out IX, IY: Integer);
begin
  IX := Floor((P[0] - FMinX) / FCellSize);
  IY := Floor((P[1] - FMinY) / FCellSize);
  if IX < 0 then
      IX := 0
  else if IX >= FCols then
      IX := FCols - 1;
  if IY < 0 then
      IY := 0
  else if IY >= FRows then
      IY := FRows - 1;
end;

function TNavFlowField.IsDiagonalWalkable(IX, IY, DX, DY: Integer): Boolean;
begin
  // A diagonal move is legal only when both cardinal shoulders are walkable.
  // This is the standard no-corner-cutting rule for an eight-connected grid.
  Result := InGrid(IX + DX, IY) and InGrid(IX, IY + DY) and
    FCells[CellIndex(IX + DX, IY)].Walkable and
    FCells[CellIndex(IX, IY + DY)].Walkable;
end;

function TNavFlowField.StepCost(FromIndex, ToIndex: Integer): Double;
var
  IX, IY, NX, NY, DX, DY: Integer;
  Step: Double;
  Comfort: Double;
begin
  DecodeIndex(FromIndex, IX, IY);
  DecodeIndex(ToIndex, NX, NY);
  DX := NX - IX;
  DY := NY - IY;
  if (Abs(DX) <= 1) and (Abs(DY) <= 1) and
    ((DX <> 0) or (DY <> 0)) then
    begin
      if (DX <> 0) and (DY <> 0) then
          Step := FCellSize * 1.4142135623730951
      else
          Step := FCellSize;
    end
  else
      Step := FCellSize;

  // A mild comfort cost keeps routes out of one-cell-wide wall shadows when
  // a nearly equal-length open route exists.  It never dominates the true
  // metric, so shortest-path tests still measure the shortest grid route.
  Comfort := 1.0 + 0.12 / Max(1, FCells[ToIndex].Clearance);
  Result := Step * Comfort;
end;

procedure TNavFlowField.HeapPush(ACell: Integer; AKey: Double);
var
  I, Parent: Integer;
  TmpCell: Integer;
  TmpKey: Double;
begin
  if FHeapCount >= FHeapCapacity then
    begin
      if FHeapCapacity < 16 then
          FHeapCapacity := 16
      else
          FHeapCapacity := FHeapCapacity * 2;
      SetLength(FHeapCell, FHeapCapacity);
      SetLength(FHeapKey, FHeapCapacity);
    end;

  FHeapCell[FHeapCount] := ACell;
  FHeapKey[FHeapCount] := AKey;
  I := FHeapCount;
  Inc(FHeapCount);

  while I > 0 do
    begin
      Parent := (I - 1) div 2;
      if FHeapKey[Parent] <= FHeapKey[I] then
          Break;
      TmpCell := FHeapCell[Parent];
      TmpKey := FHeapKey[Parent];
      FHeapCell[Parent] := FHeapCell[I];
      FHeapKey[Parent] := FHeapKey[I];
      FHeapCell[I] := TmpCell;
      FHeapKey[I] := TmpKey;
      I := Parent;
    end;
end;

function TNavFlowField.HeapPop(out ACell: Integer; out AKey: Double): Boolean;
var
  I, L, R, Smallest, TmpCell: Integer;
  TmpKey: Double;
begin
  Result := False;
  ACell := -1;
  AKey := CInfinity;
  if FHeapCount <= 0 then
      Exit;

  ACell := FHeapCell[0];
  AKey := FHeapKey[0];
  Dec(FHeapCount);
  if FHeapCount > 0 then
    begin
      FHeapCell[0] := FHeapCell[FHeapCount];
      FHeapKey[0] := FHeapKey[FHeapCount];
      I := 0;
      while True do
        begin
          L := I * 2 + 1;
          R := L + 1;
          Smallest := I;
          if (L < FHeapCount) and (FHeapKey[L] < FHeapKey[Smallest]) then
              Smallest := L;
          if (R < FHeapCount) and (FHeapKey[R] < FHeapKey[Smallest]) then
              Smallest := R;
          if Smallest = I then
              Break;
          TmpCell := FHeapCell[I];
          TmpKey := FHeapKey[I];
          FHeapCell[I] := FHeapCell[Smallest];
          FHeapKey[I] := FHeapKey[Smallest];
          FHeapCell[Smallest] := TmpCell;
          FHeapKey[Smallest] := TmpKey;
          I := Smallest;
        end;
    end;
  Result := True;
end;

procedure TNavFlowField.ResetDistance;
var
  I: Integer;
begin
  FHeapCount := 0;
  FMaxFiniteDistance := 0;
  for I := 0 to Length(FCells) - 1 do
    begin
      FCells[I].Distance := CInfinity;
      FCells[I].FlowX := 0;
      FCells[I].FlowY := 0;
      FCells[I].Goal := False;
    end;
end;

procedure TNavFlowField.BuildClearance;
var
  X, Y, DX, DY, IX, IY, Best: Integer;
  Found: Boolean;
begin
  // Clearance is a 0..3 bucket: blocked, touching a blocked cell, one cell
  // away, and open.  It is intentionally cheap and only shapes comfort cost.
  for Y := 0 to FRows - 1 do
    for X := 0 to FCols - 1 do
      begin
        IX := CellIndex(X, Y);
        if not FCells[IX].Walkable then
          begin
            FCells[IX].Clearance := 0;
            Continue;
          end;
        Best := 3;
        for DY := -2 to 2 do
          for DX := -2 to 2 do
            begin
              if (DX = 0) and (DY = 0) then
                  Continue;
              if not InGrid(X + DX, Y + DY) then
                begin
                  if Max(Abs(DX), Abs(DY)) < Best then
                      Best := Max(Abs(DX), Abs(DY));
                end
              else if not FCells[CellIndex(X + DX, Y + DY)].Walkable then
                begin
                  if Max(Abs(DX), Abs(DY)) < Best then
                      Best := Max(Abs(DX), Abs(DY));
                end;
            end;
        if Best < 1 then
            Best := 1;
        FCells[IX].Clearance := Best;
      end;
end;

function TNavFlowField.Build(PassManager: TPolyPassManager;
  Radius: TGeoFloat; Ignore: TCore_ListForObj; const Bounds: TRectV2;
  CellSize: TGeoFloat): Boolean;
var
  Width, Height, Area, CX, CY, IX: Integer;
  P: TVec2;
  AdjustedCell: TGeoFloat;

  { A plain Ceil turns one ulp of noise into a whole extra row or column.
    With TGeoFloat = Single the scene bound box of an exact 300 unit room can
    arrive as 300.000003, and the caller then silently gets 76 rows on one
    compiler and 75 on another.  Round the count up only when the fractional
    part is a real fraction of a cell. }
  function GridSpan(ASpan: TGeoFloat): Integer;
  var
    C, Tol: Double;
  begin
    C := ASpan / AdjustedCell;
    Tol := Max(1.0e-4, Abs(C) * 1.0e-6);
    Result := Ceil(C - Tol);
    if Result < 1 then
        Result := 1;
  end;

begin
  Result := False;
  FPassManager := PassManager;
  FIgnore := Ignore;
  FRadius := Max(1.0, Radius);
  FBuildInfo := '';

  if (PassManager = nil) or (PassManager.Count <= 0) then
    begin
      FBuildInfo := 'flow field: empty pass graph';
      Exit;
    end;

  FMinX := Min(Bounds[0][0], Bounds[1][0]);
  FMinY := Min(Bounds[0][1], Bounds[1][1]);
  FMaxX := Max(Bounds[0][0], Bounds[1][0]);
  FMaxY := Max(Bounds[0][1], Bounds[1][1]);
  if (FMaxX - FMinX < FCellSize * 2) or (FMaxY - FMinY < FCellSize * 2) then
    begin
      FBuildInfo := 'flow field: degenerate bounds';
      Exit;
    end;

  AdjustedCell := Max(4.0, CellSize);
  Width := GridSpan(FMaxX - FMinX);
  Height := GridSpan(FMaxY - FMinY);
  Area := Width * Height;
  if Area > CMaxGridCells then
    begin
      AdjustedCell := AdjustedCell * Sqrt(Area / CMaxGridCells);
      Width := GridSpan(FMaxX - FMinX);
      Height := GridSpan(FMaxY - FMinY);
    end;
  if (Width <= 1) or (Height <= 1) then
    begin
      FBuildInfo := 'flow field: grid too small';
      Exit;
    end;

  FCellSize := AdjustedCell;
  FCols := Width;
  FRows := Height;
  SetLength(FCells, FCols * FRows);

  for CY := 0 to FRows - 1 do
    for CX := 0 to FCols - 1 do
      begin
        IX := CellIndex(CX, CY);
        P := CellCenter(CX, CY);
        FCells[IX].Walkable := PassManager.PointOk(FRadius, P, FIgnore);
        FCells[IX].Reachable := False;
        FCells[IX].Goal := False;
        FCells[IX].Clearance := 0;
        FCells[IX].Distance := CInfinity;
        FCells[IX].FlowX := 0;
        FCells[IX].FlowY := 0;
      end;

  BuildClearance;
  FBuildInfo := Format('flow field: %dx%d cells, cell=%.2f radius=%.2f',
    [FCols, FRows, FCellSize, FRadius]);
  Result := True;
end;

function TNavFlowField.NearestCell(const P: TVec2; RequireReachable: Boolean;
  out IX, IY: Integer): Boolean;
var
  X, Y, Index: Integer;
  C: TVec2;
  D, Best: Double;
  Found: Boolean;
begin
  Result := False;
  IX := 0;
  IY := 0;
  Best := CInfinity;
  Found := False;
  for Y := 0 to FRows - 1 do
    for X := 0 to FCols - 1 do
      begin
        Index := CellIndex(X, Y);
        if not FCells[Index].Walkable then
            Continue;
        if RequireReachable and (not FCells[Index].Reachable) then
            Continue;
        C := CellCenter(X, Y);
        D := Sqr(C[0] - P[0]) + Sqr(C[1] - P[1]);
        if D < Best then
          begin
            Best := D;
            IX := X;
            IY := Y;
            Found := True;
          end;
      end;
  Result := Found;
end;

function TNavFlowField.BuildReachability(const Sources: array of TVec2): Boolean;
var
  I, X, Y, NX, NY, Index, Head, Tail, QueueLen: Integer;
  Queue: array of Integer;
  DirX, DirY: Integer;
begin
  Result := False;
  for I := 0 to Length(FCells) - 1 do
      FCells[I].Reachable := False;

  if Length(Sources) = 0 then
      Exit;
  QueueLen := Length(FCells);
  SetLength(Queue, QueueLen);
  Head := 0;
  Tail := 0;

  for I := 0 to Length(Sources) - 1 do
    begin
      if not NearestCell(Sources[I], False, X, Y) then
          Continue;
      Index := CellIndex(X, Y);
      if FCells[Index].Reachable then
          Continue;
      FCells[Index].Reachable := True;
      Queue[Tail] := Index;
      Inc(Tail);
    end;
  if Tail = 0 then
      Exit;

  while Head < Tail do
    begin
      Index := Queue[Head];
      Inc(Head);
      X := Index mod FCols;
      Y := Index div FCols;
      for DirY := -1 to 1 do
        for DirX := -1 to 1 do
          begin
            if (DirX = 0) and (DirY = 0) then
                Continue;
            NX := X + DirX;
            NY := Y + DirY;
            if not InGrid(NX, NY) then
                Continue;
            if not FCells[CellIndex(NX, NY)].Walkable then
                Continue;
            if (DirX <> 0) and (DirY <> 0) and
              (not IsDiagonalWalkable(X, Y, DirX, DirY)) then
                Continue;
            Index := CellIndex(NX, NY);
            if FCells[Index].Reachable then
                Continue;
            FCells[Index].Reachable := True;
            Queue[Tail] := Index;
            Inc(Tail);
          end;
    end;
  Result := True;
  SetLength(Queue, 0);
end;

function TNavFlowField.BuildFlow(const Goals: array of TVec2): Boolean;
var
  I, X, Y, IX, NX, NY, Index, NIndex: Integer;
  DirX, DirY: Integer;
  P: TVec2;
  ND: Double;
  PopCell: Integer;
  PopKey: Double;
  AnyGoal: Boolean;
begin
  Result := False;
  ResetDistance;
  if Length(Goals) = 0 then
    begin
      FBuildInfo := 'flow field: no goals';
      Exit;
    end;

  AnyGoal := False;
  for I := 0 to Length(Goals) - 1 do
    begin
      if not NearestCell(Goals[I], False, X, Y) then
          Continue;
      Index := CellIndex(X, Y);
      FCells[Index].Goal := True;
      FCells[Index].Distance := 0;
      HeapPush(Index, 0);
      AnyGoal := True;
    end;
  if not AnyGoal then
    begin
      FBuildInfo := 'flow field: no walkable goal';
      Exit;
    end;

  while HeapPop(PopCell, PopKey) do
    begin
      if PopKey > FCells[PopCell].Distance + 1.0e-9 then
          Continue;
      X := PopCell mod FCols;
      Y := PopCell div FCols;
      for DirY := -1 to 1 do
        for DirX := -1 to 1 do
          begin
            if (DirX = 0) and (DirY = 0) then
                Continue;
            NX := X + DirX;
            NY := Y + DirY;
            if not InGrid(NX, NY) then
                Continue;
            NIndex := CellIndex(NX, NY);
            if not FCells[NIndex].Walkable then
                Continue;
            if (DirX <> 0) and (DirY <> 0) and
              (not IsDiagonalWalkable(X, Y, DirX, DirY)) then
                Continue;
            ND := FCells[PopCell].Distance + StepCost(PopCell, NIndex);
            if ND < FCells[NIndex].Distance then
              begin
                FCells[NIndex].Distance := ND;
                HeapPush(NIndex, ND);
              end;
          end;
    end;

  FMaxFiniteDistance := 0;
  for I := 0 to Length(FCells) - 1 do
    begin
      FCells[I].FlowX := 0;
      FCells[I].FlowY := 0;
      if not FCells[I].Walkable then
          Continue;
      if FCells[I].Distance >= CInfinity * 0.5 then
          Continue;
      if FCells[I].Distance > FMaxFiniteDistance then
          FMaxFiniteDistance := FCells[I].Distance;
      ChooseFlow(I);
    end;
  Result := True;
end;

function TNavFlowField.ChooseFlow(Index: Integer): Boolean;
var
  X, Y, NX, NY, NIndex, DirX, DirY, BestIndex: Integer;
  BestCost, Total: Double;
  FromP, ToP: TVec2;
begin
  Result := False;
  X := Index mod FCols;
  Y := Index div FCols;
  if FCells[Index].Distance >= CInfinity * 0.5 then
      Exit;
  if FCells[Index].Goal then
      Exit;

  BestIndex := -1;
  BestCost := CInfinity;
  for DirY := -1 to 1 do
    for DirX := -1 to 1 do
      begin
        if (DirX = 0) and (DirY = 0) then
            Continue;
        NX := X + DirX;
        NY := Y + DirY;
        if not InGrid(NX, NY) then
            Continue;
        NIndex := CellIndex(NX, NY);
        if not FCells[NIndex].Walkable then
            Continue;
        if FCells[NIndex].Distance >= CInfinity * 0.5 then
            Continue;
        if (DirX <> 0) and (DirY <> 0) and
          (not IsDiagonalWalkable(X, Y, DirX, DirY)) then
            Continue;
        Total := FCells[NIndex].Distance + StepCost(Index, NIndex);
        if Total < BestCost then
          begin
            BestCost := Total;
            BestIndex := NIndex;
          end;
      end;

  if BestIndex < 0 then
      Exit;
  DecodeIndex(BestIndex, NX, NY);
  FromP := CellCenter(X, Y);
  ToP := CellCenter(NX, NY);
  Total := PointDistance(FromP, ToP);
  if Total <= 1.0e-9 then
      Exit;
  FCells[Index].FlowX := (ToP[0] - FromP[0]) / Total;
  FCells[Index].FlowY := (ToP[1] - FromP[1]) / Total;
  Result := True;
end;

function TNavFlowField.NearestWalkablePoint(const P: TVec2;
  out Q: TVec2): Boolean;
var
  X, Y: Integer;
  C: TVec2;
begin
  Result := NearestCell(P, False, X, Y);
  if Result then
    begin
      C := CellCenter(X, Y);
      Q := C;
    end
  else
      Q := P;
end;

function TNavFlowField.NearestReachablePoint(const P: TVec2;
  out Q: TVec2): Boolean;
var
  X, Y: Integer;
  C: TVec2;
begin
  Result := False;
  Q := P;
  // Preserve the exact point when the point itself is clear.  A cell centre
  // being blocked must not collapse several valid formation slots onto the
  // same grid cell; that produced overlapping destinations in early runs.
  if PointWalkable(P) and PointReachable(P) then
    begin
      Result := True;
      Exit;
    end;
  Result := NearestCell(P, True, X, Y);
  if Result then
    begin
      C := CellCenter(X, Y);
      Q := C;
    end;
end;

function TNavFlowField.PointWalkable(const P: TVec2): Boolean;
var
  X, Y: Integer;
begin
  if (P[0] < FMinX) or (P[0] > FMaxX) or
    (P[1] < FMinY) or (P[1] > FMaxY) then
      Exit(False);
  if FPassManager = nil then
      Exit(False);
  // Exact body clearance, not merely the nearest cell centre.  The grid is
  // conservative for routing; destination validation must respect the real
  // point so narrow but legal landing spots are not lost.
  Result := FPassManager.PointOk(FRadius, P, FIgnore);
  if Result then
    begin
      WorldToCell(P, X, Y);
      Result := FCells[CellIndex(X, Y)].Walkable;
    end;
end;

function TNavFlowField.PointReachable(const P: TVec2): Boolean;
var
  X, Y: Integer;
begin
  if (P[0] < FMinX) or (P[0] > FMaxX) or
    (P[1] < FMinY) or (P[1] > FMaxY) then
      Exit(False);
  WorldToCell(P, X, Y);
  Result := FCells[CellIndex(X, Y)].Reachable;
end;

function TNavFlowField.DistanceAt(const P: TVec2; out D: Double): Boolean;
var
  X, Y, Index: Integer;
begin
  if (P[0] < FMinX) or (P[0] > FMaxX) or
    (P[1] < FMinY) or (P[1] > FMaxY) then
    begin
      D := CInfinity;
      Exit(False);
    end;
  WorldToCell(P, X, Y);
  Index := CellIndex(X, Y);
  D := FCells[Index].Distance;
  Result := FCells[Index].Walkable and (D < CInfinity * 0.5);
end;

function TNavFlowField.FlowAt(const P: TVec2; out Dir: TVec2): Boolean;
var
  X, Y, Index: Integer;
  L: Double;
begin
  Dir := NULLPoint;
  if (P[0] < FMinX) or (P[0] > FMaxX) or
    (P[1] < FMinY) or (P[1] > FMaxY) then
      Exit(False);
  WorldToCell(P, X, Y);
  Index := CellIndex(X, Y);
  if not FCells[Index].Walkable then
      Exit(False);
  if FCells[Index].Distance >= CInfinity * 0.5 then
      Exit(False);
  L := Sqrt(Sqr(FCells[Index].FlowX) + Sqr(FCells[Index].FlowY));
  if L <= 1.0e-9 then
      Exit(False);
  Dir := Make2DPoint(FCells[Index].FlowX / L, FCells[Index].FlowY / L);
  Result := True;
end;

function TNavFlowField.FlowWaypoint(const P: TVec2; LookAhead: TGeoFloat;
  out W: TVec2): Boolean;
var
  X, Y, NX, NY, K, Steps: Integer;
  LastC, C: TVec2;
begin
  Result := False;
  W := P;
  if not NearestCell(P, False, X, Y) then
      Exit;
  Steps := Max(1, Round(LookAhead / FCellSize));
  LastC := CellCenter(X, Y);
  for K := 0 to Steps - 1 do
    begin
      if not NextCell(X, Y, NX, NY) then
          Break;
      X := NX;
      Y := NY;
      LastC := CellCenter(X, Y);
      Result := True;
    end;
  if Result then
    begin
      C := CellCenter(X, Y);
      W := C;
    end;
end;

function TNavFlowField.TracePath(const Start: TVec2; MaxSteps: Integer;
  OutPath: TV2L): Boolean;
var
  X, Y, NX, NY, Step: Integer;
  C: TVec2;
begin
  Result := False;
  if (OutPath = nil) or (not NearestCell(Start, False, X, Y)) then
      Exit;
  OutPath.Clear;
  OutPath.Add(Start);
  C := CellCenter(X, Y);
  if PointDistance(Start, C) > 1.0e-6 then
      OutPath.Add(C);
  Step := 0;
  while Step < MaxSteps do
    begin
      if FCells[CellIndex(X, Y)].Goal then
        begin
          Result := True;
          Break;
        end;
      if not NextCell(X, Y, NX, NY) then
          Break;
      X := NX;
      Y := NY;
      C := CellCenter(X, Y);
      if OutPath.Count > 0 then
        begin
          if PointDistance(OutPath[OutPath.Count - 1]^, C) > 1.0e-6 then
              OutPath.Add(C);
        end
      else
          OutPath.Add(C);
      Inc(Step);
    end;
  if Step >= MaxSteps then
      Result := False;
end;

function TNavFlowField.NextCell(IX, IY: Integer; out NX, NY: Integer): Boolean;
var
  X, Y, NIndex, DirX, DirY, BestIndex: Integer;
  Total, BestCost: Double;
  Cell: TNavFlowCell;
begin
  Result := False;
  NX := IX;
  NY := IY;
  if not InGrid(IX, IY) then
      Exit;
  Cell := FCells[CellIndex(IX, IY)];
  if (not Cell.Walkable) or (Cell.Distance >= CInfinity * 0.5) then
      Exit;
  if Cell.Goal then
      Exit;

  BestIndex := -1;
  BestCost := CInfinity;
  for DirY := -1 to 1 do
    for DirX := -1 to 1 do
      begin
        if (DirX = 0) and (DirY = 0) then
            Continue;
        X := IX + DirX;
        Y := IY + DirY;
        if not InGrid(X, Y) then
            Continue;
        NIndex := CellIndex(X, Y);
        if not FCells[NIndex].Walkable then
            Continue;
        if FCells[NIndex].Distance >= CInfinity * 0.5 then
            Continue;
        if (DirX <> 0) and (DirY <> 0) and
          (not IsDiagonalWalkable(IX, IY, DirX, DirY)) then
            Continue;
        Total := FCells[NIndex].Distance + StepCost(CellIndex(IX, IY), NIndex);
        if Total < BestCost then
          begin
            BestCost := Total;
            BestIndex := NIndex;
          end;
      end;
  if BestIndex < 0 then
      Exit;
  NY := BestIndex div FCols;
  NX := BestIndex - NY * FCols;
  Result := True;
end;

function TNavFlowField.CellWalkable(IX, IY: Integer): Boolean;
begin
  Result := InGrid(IX, IY) and FCells[CellIndex(IX, IY)].Walkable;
end;

function TNavFlowField.CellReachable(IX, IY: Integer): Boolean;
begin
  Result := InGrid(IX, IY) and FCells[CellIndex(IX, IY)].Reachable;
end;

function TNavFlowField.CellIsGoal(IX, IY: Integer): Boolean;
begin
  Result := InGrid(IX, IY) and FCells[CellIndex(IX, IY)].Goal;
end;

function TNavFlowField.CellDistance(IX, IY: Integer): Double;
begin
  if InGrid(IX, IY) then
      Result := FCells[CellIndex(IX, IY)].Distance
  else
      Result := CInfinity;
end;

function TNavFlowField.CellFlowX(IX, IY: Integer): Single;
begin
  if InGrid(IX, IY) then
      Result := FCells[CellIndex(IX, IY)].FlowX
  else
      Result := 0;
end;

function TNavFlowField.CellFlowY(IX, IY: Integer): Single;
begin
  if InGrid(IX, IY) then
      Result := FCells[CellIndex(IX, IY)].FlowY
  else
      Result := 0;
end;

function TNavFlowField.CellCenterAt(IX, IY: Integer): TVec2;
begin
  Result := CellCenter(IX, IY);
end;

end.
