{ ****************************************************************************** }
{ * Navigation path finding                                                    * }
{ *                                                                            * }
{ * The original search walked the pass graph with a greedy depth-first       * }
{ * decision.  It could choose a neighbour that looked close to the target     * }
{ * and then backtrack through a long dead end, and it had no global cost.     * }
{ * This implementation keeps the public TNavStepFinding API but uses A* on    * }
{ * the same clearance graph: every pass node is a graph node, every enabled   * }
{ * TPassState is an edge, and the heuristic is the straight-line distance to  * }
{ * the target.  The heuristic is admissible because an edge is only present   * }
{ * when the segment is collision free and its cost is the segment length.     * }
{ ****************************************************************************** }
unit GW.Nav.PathFinding;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Core, GW.Nav.Pass, Z.Geometry2D;

type
  TDecisionInt = -1 .. 1;

  TSearchNodeState = (snsNew, snsOpen, snsClosed);

  { * One A* record per pass.  PassIndex is kept stable by TPolyPassManager
    * while a search is active, so the heap can store integer indices instead
    * of pointers and the parent chain remains valid after a node is closed. }
  TSearchNode = record
    Pass: TBasePass;
    G: Double;
    F: Double;
    Parent: Integer;
    State: TSearchNodeState;
    HeapPos: Integer;
  end;

  TNavStepFinding = class(TCore_Persistent_Intermediate)
  private
    FPassManager: TPolyPassManager;
    FSourcePositionPass, FTargetPositionPass: TPointPass;
    FSourcePositionPassIndex, FTargetPositionPassIndex: Integer;
    FSourcePosition, FTargetPosition: TVec2;
    FPassStateID: Integer;
    FStepCount: Int64;
    FMaxStepCount: Integer;
    FDone: Boolean;
    FAbort: Boolean;
    FIgnoreDynamicPoly: TCore_ListForObj;

    FNodes: array of TSearchNode;
    FOpenHeap: array of Integer;
    FOpenCount: Integer;
    FClosedCount: Integer;
    FPath: TV2L;
    FSearchStarted: Boolean;

    procedure InitState;
    procedure FreeState;
    procedure ResetState;
    procedure PrepareNodes;
    procedure ClearSearch;

    procedure HeapSwap(const A, B: Integer);
    procedure HeapSiftUp(Index: Integer);
    procedure HeapSiftDown(Index: Integer);
    procedure HeapPush(Index: Integer);
    function HeapPop: Integer;
    procedure HeapDecrease(Index: Integer);

    function BetterNode(A, B: Integer): Boolean;
    function Heuristic(Index: Integer): Double;
    procedure StartSearch;
    function ExpandStep: Boolean;
    procedure BuildPath;

    function FindPathInternal(const Source_: TVec2; const Target_: TVec2;
      IsFlight_: Boolean): Boolean;
  public
    constructor Create(PassManager_: TPolyPassManager);
    destructor Destroy; override;

    { * Plan from the live agent.  The agent itself is ignored by the dynamic
      * clearance test so a unit never treats its own body as a wall. }
    function FindPath(Sour_: TNavBio; Dest_: TVec2): Boolean; overload;

    { * Plan from an arbitrary point.  This is used by the group planner, which
      * needs one anchor path without creating a temporary TNavBio.  Ignore_
      * may contain every member of the moving group. }
    function FindPath(const Source_: TVec2; const Target_: TVec2;
      IsFlight_: Boolean; Ignore_: TCore_ListForObj): Boolean; overload;

    procedure ResetStep;
    procedure NextStep;
    function FindingPathOver: Boolean;

    procedure MakeCurrentPath(OutPath: TV2L);
    // Remove more/spam corner nodes
    procedure MakeLevel1OptimizationPath(OutPath: TV2L);
    // remmove intersect corner nodes
    procedure MakeLevel2OptimizationPath(OutPath: TV2L);
    // remove near lerp corner nodes
    procedure MakeLevel3OptimizationPath(OutPath: TV2L);
    // subdivision and lerp
    procedure MakeLevel4OptimizationPath(OutPath: TV2L);

    function GetSearchDepth: Integer;
    function GetStepCount: Integer;

    property PassManager: TPolyPassManager read FPassManager;
    // Diagnostics: source and target point-pass indices in the current graph.
    // They are valid after FindPath has inserted the endpoint nodes.
    property SourcePassIndex: Integer read FSourcePositionPassIndex;
    property TargetPassIndex: Integer read FTargetPositionPassIndex;
    property Done: Boolean read FDone;
    property Abort: Boolean read FAbort;
    // 0 disables the safety limit; the default protects the caller from
    // pathological backtracking on dense or malformed graphs.
    property MaxStepCount: Integer read FMaxStepCount write FMaxStepCount;
    function Success: Boolean;
  end;

procedure Level1OptimizationPath(CM: TPolyPassManager; ignore: TCore_ListForObj; Path_: TV2L; Radius_: TGeoFloat);
procedure Level2OptimizationPath(CM: TPolyPassManager; ignore: TCore_ListForObj; Path_: TV2L; Radius_: TGeoFloat; LowLap: Boolean);
procedure Level3OptimizationPath(CM: TPolyPassManager; ignore: TCore_ListForObj; Path_: TV2L; Radius_: TGeoFloat; LowLap: Boolean);
procedure Level4OptimizationPath(CM: TPolyPassManager; ignore: TCore_ListForObj; Path_: TV2L; Radius_: TGeoFloat; LowLap: Boolean);

implementation

procedure Level1OptimizationPath(CM: TPolyPassManager; ignore: TCore_ListForObj; Path_: TV2L; Radius_: TGeoFloat);
var
  i, j: Integer;
  pl: TV2L;
begin
  pl := TV2L.Create;
  pl.Assign(Path_);
  Path_.Clear;

  if pl.Count > 3 then
    begin
      i := 0;
      while i < pl.Count do
        begin
          Path_.Add(pl[i]^);
          j := pl.Count - 1;
          while j > i do
            begin
              if not CM.LineIntersect(Radius_, pl[i]^, pl[j]^, ignore) then
                begin
                  Path_.Add(pl[j]^);
                  i := j;
                  Break;
                end
              else
                  dec(j);
            end;
          inc(i);
        end;
    end
  else
      Path_.Assign(pl);
  DisposeObject(pl);
end;

procedure Level2OptimizationPath(CM: TPolyPassManager; ignore: TCore_ListForObj; Path_: TV2L; Radius_: TGeoFloat; LowLap: Boolean);
var
  pl: TV2L;
  B, E, ipt: TVec2;
  idx1, idx2: Integer;
begin
  pl := TV2L.Create;
  pl.Assign(Path_);
  Path_.Clear;
  if LowLap then
      Level1OptimizationPath(CM, ignore, pl, Radius_);

  if pl.Count >= 3 then
    begin
      B := pl[0]^;
      pl.Delete(0);
      Path_.Add(B);
      while pl.Count > 0 do
        begin
          E := pl[0]^;
          pl.Delete(0);

          if (pl.Line2NearIntersect(B, E, False, idx1, idx2, ipt)) then
            begin
              Path_.Add(ipt);
              E := pl[idx2]^;
              Path_.Add(E);
              B := E;
              while idx2 > 0 do
                begin
                  pl.Delete(0);
                  dec(idx2);
                end;
            end
          else
            begin
              Path_.Add(E);
              B := E;
            end;
        end;
      Level1OptimizationPath(CM, ignore, Path_, Radius_);
    end
  else
      Path_.Assign(pl);
  DisposeObject(pl);
end;

procedure Level3OptimizationPath(CM: TPolyPassManager; ignore: TCore_ListForObj; Path_: TV2L; Radius_: TGeoFloat; LowLap: Boolean);
  function LerpLineCheck(sour, E, B: TVec2; out OutPt: TVec2): Boolean;
  var
    i: Integer;
    ne: TVec2;
    SmoothLevel: Integer;
  begin
    Result := False;

    // Point agents may use radius 0.  Dividing by (Radius_ * 2) would produce
    // infinity and Trunc() raises ERangeError on Win64, so subdivision is
    // simply disabled for a zero radius.
    if Radius_ <= 0 then
        Exit;

    SmoothLevel := Trunc(PointDistance(B, E) / (Radius_ * 2));
    for i := 1 to SmoothLevel - 1 do
      begin
        ne := PointLerp(B, E, i * (1.0 / SmoothLevel));
        if not CM.LineIntersect(Radius_, sour, ne, ignore) then
          begin
            OutPt := ne;
            Result := True;
            Exit;
          end;
      end;
  end;

  function LerpCheck(sour: TVec2; pl: TV2L; out OutPt: TVec2; out NextIdx: Integer): Boolean;
  var
    i: Integer;
    B, E: TVec2;
  begin
    Result := False;
    if (pl.Count > 1) then
      begin
        B := pl[0]^;
        for i := 1 to pl.Count - 1 do
          begin
            E := pl[i]^;
            if (PointDistance(B, E) > (Radius_ * 2)) and (LerpLineCheck(sour, B, E, OutPt)) then
              begin
                NextIdx := i;
                Result := True;
                Exit;
              end;
            B := E;
          end;
      end;
  end;

var
  pl: TV2L;
  B, ipt: TVec2;
  idx: Integer;
begin
  pl := TV2L.Create;
  pl.Assign(Path_);
  Path_.Clear;
  if LowLap then
      Level2OptimizationPath(CM, ignore, pl, Radius_, True);

  if pl.Count >= 3 then
    begin
      while pl.Count > 0 do
        begin
          B := pl[0]^;
          Path_.Add(B);
          pl.Delete(0);

          if LerpCheck(B, pl, ipt, idx) then
            begin
              Path_.Add(ipt);
              Path_.Add(pl[idx]^);
              while idx > 0 do
                begin
                  pl.Delete(0);
                  dec(idx);
                end;
            end;
        end;

      pl.Assign(Path_);
      Path_.Clear;
      while pl.Count > 0 do
        begin
          B := pl[0]^;
          Path_.Add(B);
          pl.Delete(0);

          if LerpCheck(B, pl, ipt, idx) then
            begin
              Path_.Add(ipt);
              Path_.Add(pl[idx]^);
              while idx > 0 do
                begin
                  pl.Delete(0);
                  dec(idx);
                end;
            end;
        end;

      Level1OptimizationPath(CM, ignore, Path_, Radius_);
    end
  else
      Path_.Assign(pl);
  DisposeObject(pl);
end;

procedure Level4OptimizationPath(CM: TPolyPassManager; ignore: TCore_ListForObj; Path_: TV2L; Radius_: TGeoFloat; LowLap: Boolean);
var
  pl, pl2: TV2L;
  i: Integer;
  CanonicalReverse: Boolean;

  function LexLess(const A, B: TVec2): Boolean;
  begin
    if A[0] <> B[0] then
        Result := A[0] < B[0]
    else
        Result := A[1] < B[1];
  end;

begin
  pl := TV2L.Create;
  pl.Assign(Path_);
  // Make the optimizer direction-independent.  The low-lap and corner
  // refinement passes are not perfectly symmetric when they inherit the input
  // order, so optimize a canonical start-to-end orientation and flip the
  // result back afterwards.  This guarantees that optimize(P) and
  // optimize(reverse(P)) are exact mirror polylines, not merely equal lengths.
  CanonicalReverse := (pl.Count >= 2) and LexLess(pl.Last^, pl.First^);
  if CanonicalReverse then
      pl.Reverse;
  if LowLap then
    begin
      Level3OptimizationPath(CM, ignore, pl, Radius_, True);
      pl.Reverse;
      Level3OptimizationPath(CM, ignore, pl, Radius_, False);
      pl.Reverse;
    end;
  Path_.Clear;

  if pl.Count > 0 then
    begin
      pl2 := TV2L.Create;
      for i := 0 to pl.Count - 1 do
          pl2.AddSubdivision(10, pl[i]^);
      Level3OptimizationPath(CM, ignore, pl2, Radius_, False);
      pl2.Reverse;
      Level3OptimizationPath(CM, ignore, pl2, Radius_, False);
      pl2.Reverse;

      pl.Clear;
      for i := 0 to pl2.Count - 1 do
          pl.AddSubdivision(10, pl2[i]^);
      Level3OptimizationPath(CM, ignore, pl, Radius_, False);
      pl.Reverse;
      Level3OptimizationPath(CM, ignore, pl, Radius_, False);
      pl.Reverse;

      if CanonicalReverse then
          pl.Reverse;
      Path_.Assign(pl);
      DisposeObject(pl2);
    end;
  DisposeObject(pl);
end;

procedure TNavStepFinding.InitState;
begin
  // FPassManager is assigned by Create before InitState runs.  Do not clear it
  // here: doing so made the first LineIntersect call dereference nil.
  FSourcePositionPass := nil;
  FTargetPositionPass := nil;
  FSourcePositionPassIndex := -1;
  FTargetPositionPassIndex := -1;
  FSourcePosition := NULLPoint;
  FTargetPosition := NULLPoint;
  FPassStateID := 0;
  FStepCount := 0;
  FMaxStepCount := 2000000;
  FDone := False;
  FAbort := False;
  FIgnoreDynamicPoly := TCore_ListForObj.Create;
  FPath := TV2L.Create;
  FOpenCount := 0;
  FClosedCount := 0;
  FSearchStarted := False;
  SetLength(FNodes, 0);
  SetLength(FOpenHeap, 0);
end;

procedure TNavStepFinding.FreeState;
begin
  ResetState;
  DisposeObject(FPath);
  DisposeObject(FIgnoreDynamicPoly);
end;

procedure TNavStepFinding.ResetState;
begin
  ClearSearch;

  if FSourcePositionPass <> nil then
    begin
      FSourcePositionPass.Delete;
      FSourcePositionPass := nil;
    end;

  if FTargetPositionPass <> nil then
    begin
      FTargetPositionPass.Delete;
      FTargetPositionPass := nil;
    end;

  FSourcePositionPassIndex := -1;
  FTargetPositionPassIndex := -1;
  FSourcePosition := NULLPoint;
  FTargetPosition := NULLPoint;
  FPassStateID := 0;
  FStepCount := 0;
  FDone := False;
  FAbort := False;
  FSearchStarted := False;
  FIgnoreDynamicPoly.Clear;
end;

procedure TNavStepFinding.PrepareNodes;
var
  i: Integer;
begin
  SetLength(FNodes, FPassManager.Count);
  for i := 0 to FPassManager.Count - 1 do
    begin
      FNodes[i].Pass := FPassManager[i];
      FNodes[i].G := 1.0e30;
      FNodes[i].F := 1.0e30;
      FNodes[i].Parent := -1;
      FNodes[i].State := snsNew;
      FNodes[i].HeapPos := -1;
    end;
  SetLength(FOpenHeap, FPassManager.Count);
  FOpenCount := 0;
end;

procedure TNavStepFinding.ClearSearch;
var
  i: Integer;
begin
  for i := 0 to Length(FNodes) - 1 do
    begin
      FNodes[i].G := 1.0e30;
      FNodes[i].F := 1.0e30;
      FNodes[i].Parent := -1;
      FNodes[i].State := snsNew;
      FNodes[i].HeapPos := -1;
    end;
  FOpenCount := 0;
  FClosedCount := 0;
  FSearchStarted := False;
  FPath.Clear;
end;

function TNavStepFinding.BetterNode(A, B: Integer): Boolean;
begin
  // Prefer the lower f score.  If two nodes are equally promising, prefer the
  // one with the larger g score, which is closer to the target in practice.
  if Abs(FNodes[A].F - FNodes[B].F) > 1.0e-9 then
      Result := FNodes[A].F < FNodes[B].F
  else
      Result := FNodes[A].G > FNodes[B].G;
end;

procedure TNavStepFinding.HeapSwap(const A, B: Integer);
var
  T: Integer;
begin
  T := FOpenHeap[A];
  FOpenHeap[A] := FOpenHeap[B];
  FOpenHeap[B] := T;
  FNodes[FOpenHeap[A]].HeapPos := A;
  FNodes[FOpenHeap[B]].HeapPos := B;
end;

procedure TNavStepFinding.HeapSiftUp(Index: Integer);
var
  Parent: Integer;
begin
  while Index > 0 do
    begin
      Parent := (Index - 1) div 2;
      if not BetterNode(FOpenHeap[Index], FOpenHeap[Parent]) then
          Break;
      HeapSwap(Index, Parent);
      Index := Parent;
    end;
end;

procedure TNavStepFinding.HeapSiftDown(Index: Integer);
var
  Left, Right, Best: Integer;
begin
  while True do
    begin
      Left := Index * 2 + 1;
      Right := Index * 2 + 2;
      Best := Index;

      if (Left < FOpenCount) and BetterNode(FOpenHeap[Left], FOpenHeap[Best]) then
          Best := Left;
      if (Right < FOpenCount) and BetterNode(FOpenHeap[Right], FOpenHeap[Best]) then
          Best := Right;

      if Best = Index then
          Break;

      HeapSwap(Index, Best);
      Index := Best;
    end;
end;

procedure TNavStepFinding.HeapPush(Index: Integer);
begin
  FOpenHeap[FOpenCount] := Index;
  FNodes[Index].HeapPos := FOpenCount;
  FNodes[Index].State := snsOpen;
  Inc(FOpenCount);
  HeapSiftUp(FOpenCount - 1);
end;

function TNavStepFinding.HeapPop: Integer;
begin
  Result := FOpenHeap[0];
  FNodes[Result].HeapPos := -1;
  Dec(FOpenCount);
  if FOpenCount > 0 then
    begin
      FOpenHeap[0] := FOpenHeap[FOpenCount];
      FNodes[FOpenHeap[0]].HeapPos := 0;
      HeapSiftDown(0);
    end;
end;

procedure TNavStepFinding.HeapDecrease(Index: Integer);
begin
  if FNodes[Index].State = snsOpen then
      HeapSiftUp(FNodes[Index].HeapPos);
end;

function TNavStepFinding.Heuristic(Index: Integer): Double;
begin
  Result := PointDistance(FNodes[Index].Pass.GetPosition, FTargetPosition);
end;

procedure TNavStepFinding.StartSearch;
begin
  FDone := False;
  FAbort := False;
  FSearchStarted := True;

  if (FSourcePositionPassIndex < 0) or (FSourcePositionPassIndex >= Length(FNodes)) then
    begin
      FAbort := True;
      Exit;
    end;
  if (FTargetPositionPassIndex < 0) or (FTargetPositionPassIndex >= Length(FNodes)) then
    begin
      FAbort := True;
      Exit;
    end;

  FNodes[FSourcePositionPassIndex].G := 0;
  FNodes[FSourcePositionPassIndex].F := Heuristic(FSourcePositionPassIndex);
  FNodes[FSourcePositionPassIndex].Parent := -1;
  HeapPush(FSourcePositionPassIndex);
end;

function TNavStepFinding.ExpandStep: Boolean;
var
  U, V, I: Integer;
  Edge: PPassState;
  Tentative: Double;
begin
  Result := False;
  if FDone or FAbort then
      Exit;

  if FOpenCount = 0 then
    begin
      FAbort := True;
      Exit;
    end;

  U := HeapPop;

  if U = FTargetPositionPassIndex then
    begin
      FDone := True;
      BuildPath;
      Result := True;
      Exit;
    end;

  Inc(FClosedCount);
  Inc(FStepCount);
  FNodes[U].State := snsClosed;

  if (FMaxStepCount > 0) and (FStepCount > FMaxStepCount) then
    begin
      FAbort := True;
      Exit;
    end;

  for I := 0 to FNodes[U].Pass.Count - 1 do
    begin
      Edge := FNodes[U].Pass.Data[I];
      if Edge = nil then
          Continue;
      if not Edge^.Enabled(FIgnoreDynamicPoly) then
          Continue;

      V := Edge^.passed.PassIndex;
      if (V < 0) or (V >= Length(FNodes)) then
          Continue;
      if FNodes[V].State = snsClosed then
          Continue;

      Tentative := FNodes[U].G + PointDistance(FNodes[U].Pass.GetPosition, Edge^.passed.GetPosition);
      if Tentative + 1.0e-9 < FNodes[V].G then
        begin
          FNodes[V].Parent := U;
          FNodes[V].G := Tentative;
          FNodes[V].F := Tentative + Heuristic(V);

          if FNodes[V].State = snsNew then
              HeapPush(V)
          else
              HeapDecrease(V);
        end;
    end;

  Result := True;
end;

procedure TNavStepFinding.BuildPath;
var
  Idx: Integer;
  Rev: TV2L;
begin
  Rev := TV2L.Create;
  try
    Idx := FTargetPositionPassIndex;
    while Idx >= 0 do
      begin
        if (Idx >= Length(FNodes)) or (FNodes[Idx].Pass = nil) then
            Break;
        Rev.Add(FNodes[Idx].Pass.GetPosition);
        Idx := FNodes[Idx].Parent;
      end;
    Rev.Reverse;

    FPath.Assign(Rev);
    // Preserve the exact agent position and the exact destination.  The graph
    // nodes use sampled boundary points and can be a fraction of a unit away.
    FPath.Insert(0, FSourcePosition);
    FPath.Add(FTargetPosition);
    FPath.RemoveSame;
  finally
    DisposeObject(Rev);
  end;
end;

constructor TNavStepFinding.Create(PassManager_: TPolyPassManager);
begin
  inherited Create;
  FPassManager := PassManager_;
  InitState;
end;

destructor TNavStepFinding.Destroy;
begin
  FreeState;
  inherited Destroy;
end;

function TNavStepFinding.FindPathInternal(const Source_: TVec2; const Target_: TVec2;
  IsFlight_: Boolean): Boolean;
var
  I: Integer;
  Direct: Boolean;
begin
  Result := False;
  FSourcePosition := Source_;
  FTargetPosition := Target_;
  FDone := False;
  FAbort := False;

  Direct := IsFlight_;
  if not Direct then
      Direct := not FPassManager.LineIntersect(FPassManager.ExtandDistance, Source_, Target_, FIgnoreDynamicPoly);

  if (not IsFlight_) then
    begin
      if not FPassManager.PointOk(FPassManager.ExtandDistance - 1, Source_, FIgnoreDynamicPoly) then
          Exit;
      if not FPassManager.PointOk(FPassManager.ExtandDistance - 1, Target_, FIgnoreDynamicPoly) then
          Exit;
    end;

  FSourcePositionPass := TPointPass.Create(FPassManager, Source_);
  FTargetPositionPass := TPointPass.Create(FPassManager, Target_);

  if Direct then
    begin
      FSourcePositionPassIndex := FPassManager.Add(FSourcePositionPass, False);
      FTargetPositionPassIndex := FPassManager.Add(FTargetPositionPass, False);

      FPath.Clear;
      FPath.Add(Source_);
      FPath.Add(Target_);
      FDone := True;
      Result := True;
      Exit;
    end;

  FSourcePositionPassIndex := FPassManager.Add(FSourcePositionPass, True);
  FTargetPositionPassIndex := FPassManager.Add(FTargetPositionPass, True);

  for I := 0 to FPassManager.Count - 1 do
      FPassManager[I].PassIndex := I;

  PrepareNodes;
  StartSearch;
  Result := not FAbort;
end;

function TNavStepFinding.FindPath(Sour_: TNavBio; Dest_: TVec2): Boolean;
begin
  ResetState;
  if Sour_ = nil then
      Exit(False);
  FIgnoreDynamicPoly.Add(Sour_);
  Result := FindPathInternal(Sour_.DirectPosition, Dest_, Sour_.IsFlight);
end;

function TNavStepFinding.FindPath(const Source_: TVec2; const Target_: TVec2;
  IsFlight_: Boolean; Ignore_: TCore_ListForObj): Boolean;
var
  I: Integer;
begin
  ResetState;
  if Ignore_ <> nil then
    for I := 0 to Ignore_.Count - 1 do
        FIgnoreDynamicPoly.Add(Ignore_[I]);
  Result := FindPathInternal(Source_, Target_, IsFlight_);
end;

procedure TNavStepFinding.ResetStep;
begin
  if FTargetPositionPassIndex < 0 then
      Exit;
  if FSourcePositionPassIndex < 0 then
      Exit;
  if FSourcePositionPass = nil then
      Exit;
  if FTargetPositionPass = nil then
      Exit;

  ClearSearch;
  PrepareNodes;
  StartSearch;
end;

procedure TNavStepFinding.NextStep;
begin
  if FDone then
      Exit;
  if FAbort then
      Exit;
  if not FSearchStarted then
    begin
      FAbort := True;
      Exit;
    end;
  if not ExpandStep then
      FAbort := True;
end;

function TNavStepFinding.FindingPathOver: Boolean;
begin
  Result := FDone or FAbort;
end;

procedure TNavStepFinding.MakeCurrentPath(OutPath: TV2L);
begin
  OutPath.Clear;
  OutPath.Assign(FPath);
end;

procedure TNavStepFinding.MakeLevel1OptimizationPath(OutPath: TV2L);
var
  pl: TV2L;
begin
  pl := TV2L.Create;
  MakeCurrentPath(pl);
  if pl.Count = 0 then
    begin
      DisposeObject(pl);
      Exit;
    end;
  OutPath.Assign(pl);
  Level1OptimizationPath(FPassManager, FIgnoreDynamicPoly, OutPath, FPassManager.ExtandDistance);
  DisposeObject(pl);
end;

procedure TNavStepFinding.MakeLevel2OptimizationPath(OutPath: TV2L);
var
  pl: TV2L;
begin
  pl := TV2L.Create;
  MakeCurrentPath(pl);
  if pl.Count = 0 then
    begin
      DisposeObject(pl);
      Exit;
    end;
  OutPath.Assign(pl);
  Level2OptimizationPath(FPassManager, FIgnoreDynamicPoly, OutPath, FPassManager.ExtandDistance, True);
  DisposeObject(pl);
end;

procedure TNavStepFinding.MakeLevel3OptimizationPath(OutPath: TV2L);
begin
  MakeCurrentPath(OutPath);
  if OutPath.Count = 0 then
      Exit;
  Level3OptimizationPath(FPassManager, FIgnoreDynamicPoly, OutPath, FPassManager.ExtandDistance, True);
  OutPath.Reverse;
  Level3OptimizationPath(FPassManager, FIgnoreDynamicPoly, OutPath, FPassManager.ExtandDistance, True);
  OutPath.Reverse;
end;

procedure TNavStepFinding.MakeLevel4OptimizationPath(OutPath: TV2L);
begin
  MakeCurrentPath(OutPath);
  if OutPath.Count = 0 then
      Exit;
  Level4OptimizationPath(FPassManager, FIgnoreDynamicPoly, OutPath, FPassManager.ExtandDistance, True);
end;

function TNavStepFinding.GetSearchDepth: Integer;
begin
  Result := FClosedCount;
end;

function TNavStepFinding.GetStepCount: Integer;
begin
  Result := FStepCount;
end;

function TNavStepFinding.Success: Boolean;
begin
  Result := (not Abort) and FDone;
end;

end.
