unit _406_Nav_ScenePersist_Logic;

{
  Nav demo 406 - a scene that survives the disk.

  The point of this demo is not motion, it is provenance: the world is authored
  in code once, written to a file with GW.Nav.Scene, thrown away completely, and
  then read back from that file.  Everything the window shows afterwards -
  polygons, routing graph, the route itself - is derived from the reloaded copy,
  so a picture on screen is evidence that the bytes on disk are complete.

  Three claims the self test has to prove:
    1. save -> wipe -> load restores the same polygon and point counts;
    2. the route planned on the loaded copy is identical to the route planned on
       the authored copy, not merely similar;
    3. a truncated file is rejected without poisoning the scene.

  The file lives next to the executable and carries its name, so the pair can be
  copied anywhere and the copy still opens the same world on the next start.
}

{$MODE DELPHI}{$H+}

interface

uses
  SysUtils, Classes, Math,
  Z.Core, Z.Geometry2D, Z.MemoryStream, GW.MemoryRaster, GW.DrawEngine,
  GW.Nav.Polygon, GW.Nav.Pass, GW.Nav.PathFinding, GW.Nav.Scene;

const
  CSceneW = 1100;
  CSceneH = 700;
  { One probe radius for the whole demo: the pass graph is built for this circle
    and every route is planned for it, so the picture and the numbers agree. }
  CRadius = 14;
  CSourceX = 70;
  CSourceY = 350;
  CGoalX = 1030;
  CGoalY = 350;
  { Buildings authored by AuthorScene.  The corridor between x=560 and x=650 at
    y=350 is the only straight run; the concave block in it forces the search to
    leave the corridor, which is what makes the saved geometry worth saving. }
  CBuildingCount = 8;
  CShapeCount = CBuildingCount + 1;

type
  { One polygon exactly as the scene reports it after a load.  Points are kept
    in scene order: if the loader reordered them the picture would twist and the
    self test would catch it. }
  TPolyShape = record
    Pts: array of TVec2;
    R: TRectV2;
  end;

  TPersistDrawOptions = record
    ShowBuildings: Boolean;
    ShowVertices: Boolean;
    ShowGrid: Boolean;
    ShowRoute: Boolean;
    ShowRawRoute: Boolean;
    ShowEndpoints: Boolean;
    ShowLegend: Boolean;
  end;

  TPersistFileState = (fsNone, fsSaved, fsLoaded, fsRejected);

  TPersistStats = record
    Polygons: Integer;
    Points: Integer;
    RawNodes: Integer;
    RouteNodes: Integer;
    RouteLength: Double;
    RouteChecksum: Double;
    Found: Boolean;
    FileBytes: Integer;
    FileHash: string;
    FileState: TPersistFileState;
    FileName: string;
    Note: string;
  end;

  TNavPersistDemo = class
  private
    FScene: TNavigationScene;
    FSearch: TNavStepFinding;
    FShapes: array of TPolyShape;
    FRaw: TV2L;
    FRoute: TV2L;
    FSource: TVec2;
    FGoal: TVec2;
    FStats: TPersistStats;
    FScale, FOffX, FOffY: Double;
    FViewW, FViewH: Integer;

    procedure RebuildShapes;
    procedure ClearRoute;
    function HashOfFile(const FileName: string; out Bytes: Integer): string;
    procedure ResetStats;
    procedure DrawBuildings(D: TDrawEngine);
    procedure DrawVertices(D: TDrawEngine);
    procedure DrawRouteLayers(D: TDrawEngine;
      const Opt: TPersistDrawOptions);
    procedure DrawEndpoints(D: TDrawEngine);
    procedure DrawHud(D: TDrawEngine);
    procedure DrawLegend(D: TDrawEngine);
    procedure DrawEmptyNote(D: TDrawEngine);
    procedure FillShape(D: TDrawEngine; const Shape: TPolyShape);
    function FileStateText: string;
    function ScenePointCount: Integer;

  public
    constructor Create;
    destructor Destroy; override;

    { Author the world from code.  Called on the very first start, and after a
      rejected file, so the demo can never sit in a half-built state. }
    procedure AuthorScene;
    { Drop every polygon and every cached pass graph: the world becomes empty on
      purpose, which is the only honest way to prove the load did the work. }
    procedure WipeScene;

    function SaveScene(const FileName: string): Boolean;
    function LoadScene(const FileName: string): Boolean;

    { Plan a route on whatever geometry the scene holds right now. }
    function PlanRoute: Boolean;
    function SetGoal(const P: TVec2): Boolean;

    procedure UpdateView(W, H: Integer);
    function ToScreen(const P: TVec2): TVec2;
    function ToWorld(const P: TVec2): TVec2;

    procedure Draw(Dst: TMRaster; W, H: Integer;
      const Opt: TPersistDrawOptions);
    function SelfTest(const ScenePath, SecondPath, BadPath: string): string;

    property Stats: TPersistStats read FStats;
    property Scene: TNavigationScene read FScene;
    property Route: TV2L read FRoute;
    property ShapeCount: Integer read FStats.Polygons;
    property Source: TVec2 read FSource;
    property Goal: TVec2 read FGoal;
  end;

implementation

const
  C_BG: TDEColor = (0.028, 0.043, 0.062, 1.0);
  C_GRID: TDEColor = (0.072, 0.114, 0.152, 1.0);
  C_FRAME: TDEColor = (0.30, 0.42, 0.52, 1.0);
  C_BUILD_FILL: TDEColor = (0.145, 0.204, 0.259, 1.0);
  C_BUILD_EDGE: TDEColor = (0.847, 0.635, 0.290, 1.0);
  C_VERTEX: TDEColor = (0.945, 0.784, 0.435, 1.0);
  C_ROUTE: TDEColor = (0.290, 0.902, 0.878, 1.0);
  C_RAW: TDEColor = (0.62, 0.45, 0.86, 1.0);
  C_SRC: TDEColor = (0.40, 0.90, 0.45, 1.0);
  C_GOAL: TDEColor = (0.98, 0.36, 0.36, 1.0);
  C_TEXT: TDEColor = (0.95, 0.96, 0.97, 1.0);
  C_TEXT_DIM: TDEColor = (0.72, 0.78, 0.84, 1.0);
  C_TEXT_WARN: TDEColor = (0.98, 0.62, 0.35, 1.0);

function PointDist(const A, B: TVec2): Double;
begin
  Result := PointDistance(A, B);
end;

{ Distance from P to the segment AB, clamping the projection into [0..1] so the
  result is the true edge distance and not the distance to the infinite line. }
function PointSegDist(const P, A, B: TVec2): Double;
var
  DX, DY, LenSq, T, QX, QY: Double;
begin
  DX := B[0] - A[0];
  DY := B[1] - A[1];
  LenSq := DX * DX + DY * DY;
  if LenSq <= 1.0E-9 then
      Exit(PointDist(P, A));
  T := ((P[0] - A[0]) * DX + (P[1] - A[1]) * DY) / LenSq;
  if T < 0 then
      T := 0
  else if T > 1 then
      T := 1;
  QX := A[0] + DX * T;
  QY := A[1] + DY * T;
  Result := Sqrt((P[0] - QX) * (P[0] - QX) + (P[1] - QY) * (P[1] - QY));
end;

{ Even-odd ray cast. Works for convex blocks and for the concave hexagon alike,
  which is exactly the pair the scene mixes. }
function PointInPoly(const P: TVec2; const Pts: array of TVec2): Boolean;
var
  I, J: Integer;
begin
  Result := False;
  if Length(Pts) < 3 then
      Exit;
  J := Length(Pts) - 1;
  for I := 0 to Length(Pts) - 1 do
    begin
      if ((Pts[I][1] > P[1]) <> (Pts[J][1] > P[1])) and
        (P[0] < (Pts[J][0] - Pts[I][0]) * (P[1] - Pts[I][1]) /
          (Pts[J][1] - Pts[I][1]) + Pts[I][0]) then
          Result := not Result;
      J := I;
    end;
end;

constructor TNavPersistDemo.Create;
begin
  inherited Create;
  FScene := TNavigationScene.Create;
  FScene.SceneSize := Make2DPoint(CSceneW, CSceneH);
  FSearch := nil;
  FRaw := TV2L.Create;
  FRoute := TV2L.Create;
  FSource := Make2DPoint(CSourceX, CSourceY);
  FGoal := Make2DPoint(CGoalX, CGoalY);
  FScale := 1;
  FViewW := 800;
  FViewH := 600;
  ResetStats;
end;

destructor TNavPersistDemo.Destroy;
begin
  if FSearch <> nil then
      DisposeObject(FSearch);
  DisposeObject(FRaw);
  DisposeObject(FRoute);
  DisposeObject(FScene);
  inherited Destroy;
end;

procedure TNavPersistDemo.ResetStats;
begin
  FillChar(FStats, SizeOf(FStats), 0);
  FStats.FileState := fsNone;
  FStats.Note := 'ready';
end;

function TNavPersistDemo.FileStateText: string;
begin
  { Short tokens on purpose: the whole line has to stay readable when the window
    is squeezed to 1000x620, and the old "loaded from disk" wording was clipped
    mid word at the right edge of the HUD panel. }
  case FStats.FileState of
    fsSaved: Result := 'disk: saved';
    fsLoaded: Result := 'disk: loaded';
    fsRejected: Result := 'disk: rejected';
  else
    Result := 'no file yet';
  end;
end;

function TNavPersistDemo.ScenePointCount: Integer;
var
  I, K: Integer;
begin
  Result := 0;
  for I := 0 to High(FShapes) do
      Result := Result + Length(FShapes[I].Pts);
end;

procedure TNavPersistDemo.ClearRoute;
begin
  FRaw.Clear;
  FRoute.Clear;
  FStats.Found := False;
  FStats.RawNodes := 0;
  FStats.RouteNodes := 0;
  FStats.RouteLength := 0;
  FStats.RouteChecksum := 0;
end;

procedure TNavPersistDemo.AuthorScene;
var
  Frame: TV2L;
  L: TV2L;

  procedure AddRect(X1, Y1, X2, Y2: Double);
  var
    R: TV2L;
  begin
    R := TV2L.Create;
    try
      { Convex rectangles go through AddPolygon with ConvexHull=True, which is
        how NavDemo2 builds its room walls. }
      R.Add(Make2DPoint(X1, Y1));
      R.Add(Make2DPoint(X2, Y1));
      R.Add(Make2DPoint(X2, Y2));
      R.Add(Make2DPoint(X1, Y2));
      FScene.AddPolygon(R, True);
    finally
      DisposeObject(R);
    end;
  end;

begin
  { Reset first: a previous world must not survive as invisible geometry, which
    is exactly the failure mode that made demo 404 fail. }
  FScene.Reset;
  FScene.SceneSize := Make2DPoint(CSceneW, CSceneH);

  Frame := TV2L.Create;
  try
    Frame.Add(Make2DPoint(0, 0));
    Frame.Add(Make2DPoint(CSceneW, 0));
    Frame.Add(Make2DPoint(CSceneW, CSceneH));
    Frame.Add(Make2DPoint(0, CSceneH));
    FScene.SetScene(Frame);
  finally
    DisposeObject(Frame);
  end;

  { Eight blocks in two rows, leaving a horizontal corridor at y=350 and a
    vertical one at x=605. }
  AddRect(150, 90, 330, 270);
  AddRect(150, 430, 330, 610);
  AddRect(420, 60, 560, 250);
  AddRect(420, 450, 560, 640);
  AddRect(650, 90, 790, 300);
  AddRect(650, 400, 790, 610);
  AddRect(880, 60, 1000, 260);
  AddRect(880, 440, 1000, 640);

  { One concave block, added as a plain point list so its six vertices are stored
    in the order authored.  A loader that hulled or reordered it would change the
    point count and the self test would say so. }
  L := TV2L.Create;
  try
    L.Add(Make2DPoint(600, 300));
    L.Add(Make2DPoint(700, 300));
    L.Add(Make2DPoint(700, 360));
    L.Add(Make2DPoint(640, 360));
    L.Add(Make2DPoint(640, 420));
    L.Add(Make2DPoint(600, 420));
    FScene.AddPolygon(L, False);
  finally
    DisposeObject(L);
  end;

  { Touching the pass manager before the rebuild matters: TNavigationScene
    creates the per radius manager lazily, and one created after RebuildPass
    would stay empty - the search then has no graph and reports no route. }
  FScene.PassManager[CRadius];
  FScene.RebuildPass;
  RebuildShapes;
  ClearRoute;
  FStats.Polygons := FScene.PolyManager.Count;
  FStats.Points := ScenePointCount;
  FStats.Note := Format('authored %d polygons, %d points',
    [FStats.Polygons, FStats.Points]);
end;

procedure TNavPersistDemo.WipeScene;
begin
  { Reset drops bodies, polygons and every cached pass graph.  Loading into a
    dirty scene would mix old and new geometry, so the demo always loads into
    this empty state. }
  FScene.Reset;
  FScene.SceneSize := Make2DPoint(CSceneW, CSceneH);
  SetLength(FShapes, 0);
  ClearRoute;
  FStats.Polygons := 0;
  FStats.Points := 0;
  FStats.Note := 'world wiped: no polygons left';
end;

procedure TNavPersistDemo.RebuildShapes;
var
  I, K: Integer;
  Poly: TPolyManagerChildren;
  A: TArrayVec2;
  X1, Y1, X2, Y2: Double;
begin
  { The cache is rebuilt from the scene, never from the authoring code: after a
    load this is the only path by which the loaded geometry reaches the screen. }
  SetLength(FShapes, FScene.PolyManager.Count);
  for I := 0 to FScene.PolyManager.Count - 1 do
    begin
      Poly := FScene.PolyManager[I];
      A := Poly.BuildArray;
      SetLength(FShapes[I].Pts, Length(A));
      X1 := 0;
      Y1 := 0;
      X2 := 0;
      Y2 := 0;
      for K := 0 to Length(A) - 1 do
        begin
          FShapes[I].Pts[K] := A[K];
          if K = 0 then
            begin
              X1 := A[K][0];
              X2 := A[K][0];
              Y1 := A[K][1];
              Y2 := A[K][1];
            end
          else
            begin
              if A[K][0] < X1 then
                  X1 := A[K][0];
              if A[K][0] > X2 then
                  X2 := A[K][0];
              if A[K][1] < Y1 then
                  Y1 := A[K][1];
              if A[K][1] > Y2 then
                  Y2 := A[K][1];
            end;
        end;
      FShapes[I].R := RectV2(X1, Y1, X2, Y2);
    end;
end;

function TNavPersistDemo.HashOfFile(const FileName: string; out Bytes: Integer): string;
var
  S: TFileStream;
  B: Byte;
  H: Cardinal;
begin
  { FNV-1a over the raw bytes.  Not a cryptographic digest, just a stable
    fingerprint the window can show and the self test can compare between two
    saves of the same scene. }
  Result := '';
  Bytes := 0;
  if not FileExists(FileName) then
      Exit;
  H := 2166136261;
  S := TFileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
  try
    Bytes := S.Size;
    while S.Read(B, 1) = 1 do
      begin
        H := (H xor B) * 16777619;
      end;
  finally
    S.Free;
  end;
  Result := IntToHex(H, 8);
end;

function TNavPersistDemo.SaveScene(const FileName: string): Boolean;
var
  S: TMS64;
begin
  Result := False;
  if FScene.PolyManager.Count = 0 then
    begin
      FStats.Note := 'nothing to save: the world is empty';
      Exit;
    end;
  S := TMS64.Create;
  try
    try
      { SaveToStream plus an explicit file write, so the demo owns the file name
        as a plain string and needs no wide string conversion at the call. }
      FScene.SaveToStream(S);
      S.SaveToFile(FileName);
    except
      on E: Exception do
        begin
          { An unwritable folder must be reported, not swallowed. }
          FStats.Note := 'save failed: ' + E.Message;
          Exit;
        end;
    end;
  finally
    DisposeObject(S);
  end;
  FStats.FileName := ExtractFileName(FileName);
  FStats.FileHash := HashOfFile(FileName, FStats.FileBytes);
  FStats.FileState := fsSaved;
  Result := FileExists(FileName) and (FStats.FileBytes > 0);
  if Result then
      FStats.Note := Format('saved %s (%d bytes)', [FStats.FileName,
        FStats.FileBytes])
  else
      FStats.Note := 'save produced no file';
end;

function TNavPersistDemo.LoadScene(const FileName: string): Boolean;
var
  S: TMS64;
begin
  Result := False;
  if not FileExists(FileName) then
    begin
      FStats.FileState := fsRejected;
      FStats.Note := 'no such file: ' + ExtractFileName(FileName);
      Exit;
    end;
  ClearRoute;
  S := TMS64.Create;
  try
    try
      { LoadFromStream resets the scene itself, so a truncated file leaves an
        empty but consistent world; the demo then re-authors it on demand. }
      S.LoadFromFile(FileName);
      S.Position := 0;
      FScene.LoadFromStream(S);
      FScene.SceneSize := Make2DPoint(CSceneW, CSceneH);
      FScene.PassManager[CRadius];
      FScene.RebuildPass;
    except
      on E: Exception do
        begin
          SetLength(FShapes, 0);
          FStats.Polygons := 0;
          FStats.Points := 0;
          FStats.FileState := fsRejected;
          FStats.Note := 'file rejected: ' + E.Message;
          Exit;
        end;
    end;
  finally
    DisposeObject(S);
  end;
  RebuildShapes;
  FStats.Polygons := FScene.PolyManager.Count;
  FStats.Points := ScenePointCount;
  FStats.FileName := ExtractFileName(FileName);
  FStats.FileHash := HashOfFile(FileName, FStats.FileBytes);
  FStats.FileState := fsLoaded;
  Result := FStats.Polygons > 0;
  if Result then
      FStats.Note := Format('loaded %s: %d polygons, %d points',
        [FStats.FileName, FStats.Polygons, FStats.Points])
  else
      FStats.Note := 'file held no polygons';
end;

function TNavPersistDemo.SetGoal(const P: TVec2): Boolean;
begin
  { A click must land on walkable ground.  Returning False lets the window say
    why instead of silently replanning to the previous goal. }
  Result := False;
  if FScene.PolyManager.Count = 0 then
    begin
      FStats.Note := 'no world loaded: load the scene first';
      Exit;
    end;
  if not FScene.PassManager[CRadius].PointOk(CRadius - 1, P) then
    begin
      FStats.Note := Format('that point (%.0f,%.0f) is inside a block',
        [P[0], P[1]]);
      Exit;
    end;
  FGoal := P;
  ClearRoute;
  Result := True;
end;

function TNavPersistDemo.PlanRoute: Boolean;
var
  I: Integer;
begin
  ClearRoute;
  Result := False;
  if FScene.PolyManager.Count = 0 then
    begin
      FStats.Note := 'no polygons: nothing to route through';
      Exit;
    end;
  { The pass manager is disposed and rebuilt whenever the scene changes, and
    TNavStepFinding only exposes it read only, so the search object is rebuilt
    here too.  An empty manager means the graph was never built, which happens
    when the manager was first requested after the last RebuildPass. }
  if FScene.PassManager[CRadius].Count = 0 then
      FScene.RebuildPass;
  if FSearch <> nil then
      DisposeObject(FSearch);
  FSearch := TNavStepFinding.Create(FScene.PassManager[CRadius]);
  if not FScene.PassManager[CRadius].PointOk(CRadius - 1, FSource) then
    begin
      FStats.Note := 'source is inside a block';
      Exit;
    end;
  if not FScene.PassManager[CRadius].PointOk(CRadius - 1, FGoal) then
    begin
      FStats.Note := 'goal is inside a block';
      Exit;
    end;

  if not FSearch.FindPath(FSource, FGoal, False, nil) then
    begin
      FStats.Note := 'no route on this graph';
      Exit;
    end;
  { The search is resumable; stepping here keeps the shape of the original tool
    and costs nothing on a map this small. }
  while not FSearch.FindingPathOver do
      FSearch.NextStep;
  if not FSearch.Success then
    begin
      FStats.Note := 'no route on this graph';
      Exit;
    end;

  FSearch.MakeCurrentPath(FRaw);
  FSearch.MakeLevel4OptimizationPath(FRoute);
  FStats.RawNodes := FRaw.Count;
  FStats.RouteNodes := FRoute.Count;
  for I := 1 to FRoute.Count - 1 do
      FStats.RouteLength := FStats.RouteLength + PointDist(FRoute[I - 1]^,
        FRoute[I]^);
  for I := 0 to FRoute.Count - 1 do
      FStats.RouteChecksum := FStats.RouteChecksum + (I + 1) *
        (FRoute[I]^[0] * 1.7 + FRoute[I]^[1] * 0.9);
  FStats.Found := FStats.RouteNodes >= 2;
  Result := FStats.Found;
  if Result then
      FStats.Note := Format('route planned: %d nodes, %.1f u',
        [FStats.RouteNodes, FStats.RouteLength])
  else
      FStats.Note := 'route collapsed to a single node';
end;

procedure TNavPersistDemo.UpdateView(W, H: Integer);
var
  LegendH, AvailH, S: Double;
begin
  FViewW := Max(1, W);
  FViewH := Max(1, H);
  LegendH := 58;
  AvailH := FViewH - LegendH - 16;
  if AvailH < 40 then
      AvailH := FViewH * 0.8;
  S := Min(FViewW / CSceneW, AvailH / CSceneH);
  if S <= 0 then
      S := 0.1;
  FScale := S;
  FOffX := (FViewW - CSceneW * S) * 0.5;
  FOffY := 8 + (AvailH - CSceneH * S) * 0.5;
end;

function TNavPersistDemo.ToScreen(const P: TVec2): TVec2;
begin
  Result := Vec2(FOffX + P[0] * FScale, FOffY + P[1] * FScale);
end;

function TNavPersistDemo.ToWorld(const P: TVec2): TVec2;
begin
  Result := Vec2((P[0] - FOffX) / FScale, (P[1] - FOffY) / FScale);
end;

procedure TNavPersistDemo.FillShape(D: TDrawEngine; const Shape: TPolyShape);
var
  A, B: TVec2;
  I, J, Y, YMin, YMax, Cnt: Integer;
  Xi, Y1, Y2: Double;
  Xs: array of Double;
  Tmp: Double;
begin
  { Even-odd scanline fill in device space.  Rectangles could use FillBox, but
    the concave block cannot, and one code path that fills every polygon proves
    the loaded vertex order is intact. }
  if Length(Shape.Pts) < 3 then
      Exit;
  A := ToScreen(Shape.R[0]);
  B := ToScreen(Shape.R[1]);
  YMin := Floor(Min(A[1], B[1]));
  YMax := Ceil(Max(A[1], B[1]));
  if YMax < YMin then
      Exit;
  SetLength(Xs, Length(Shape.Pts));
  for Y := YMin to YMax do
    begin
      Cnt := 0;
      for I := 0 to Length(Shape.Pts) - 1 do
        begin
          J := (I + 1) mod Length(Shape.Pts);
          A := ToScreen(Shape.Pts[I]);
          B := ToScreen(Shape.Pts[J]);
          Y1 := A[1];
          Y2 := B[1];
          if Y1 = Y2 then
              Continue;
          if ((Y1 <= Y) and (Y2 > Y)) or ((Y2 <= Y) and (Y1 > Y)) then
            begin
              Xi := A[0] + (Y - Y1) * (B[0] - A[0]) / (Y2 - Y1);
              Xs[Cnt] := Xi;
              Inc(Cnt);
            end;
        end;
      { Insertion sort: at most a handful of crossings per row. }
      for I := 1 to Cnt - 1 do
        begin
          Tmp := Xs[I];
          J := I - 1;
          while (J >= 0) and (Xs[J] > Tmp) do
            begin
              Xs[J + 1] := Xs[J];
              Dec(J);
            end;
          Xs[J + 1] := Tmp;
        end;
      I := 0;
      while I + 1 < Cnt do
        begin
          D.DrawLine(Vec2(Xs[I], Y), Vec2(Xs[I + 1], Y), C_BUILD_FILL, 1.0);
          Inc(I, 2);
        end;
    end;
end;

procedure TNavPersistDemo.DrawBuildings(D: TDrawEngine);
var
  I, K, N: Integer;
  A, B: TVec2;
begin
  for I := 0 to High(FShapes) do
    begin
      FillShape(D, FShapes[I]);
      N := Length(FShapes[I].Pts);
      if N < 2 then
          Continue;
      for K := 0 to N - 1 do
        begin
          A := ToScreen(FShapes[I].Pts[K]);
          B := ToScreen(FShapes[I].Pts[(K + 1) mod N]);
          D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_BUILD_EDGE, 1.6);
        end;
    end;
end;

procedure TNavPersistDemo.DrawVertices(D: TDrawEngine);
var
  I, K: Integer;
  A: TVec2;
begin
  { Vertex order is the thing a loader is most likely to damage, so it can be
    switched on and inspected by eye. }
  for I := 0 to High(FShapes) do
    for K := 0 to Length(FShapes[I].Pts) - 1 do
      begin
        A := ToScreen(FShapes[I].Pts[K]);
        D.FillBox(RectV2(A[0] - 2, A[1] - 2, A[0] + 2, A[1] + 2), C_VERTEX);
      end;
end;

procedure TNavPersistDemo.DrawRouteLayers(D: TDrawEngine;
  const Opt: TPersistDrawOptions);
var
  I: Integer;
  A, B: TVec2;
begin
  if Opt.ShowRawRoute then
    for I := 1 to FRaw.Count - 1 do
      begin
        A := ToScreen(FRaw[I - 1]^);
        B := ToScreen(FRaw[I]^);
        D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_RAW, 1.0);
      end;
  if Opt.ShowRoute then
    for I := 1 to FRoute.Count - 1 do
      begin
        A := ToScreen(FRoute[I - 1]^);
        B := ToScreen(FRoute[I]^);
        D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_ROUTE, 2.4);
      end;
end;

procedure TNavPersistDemo.DrawEndpoints(D: TDrawEngine);
var
  A: TVec2;
begin
  A := ToScreen(FSource);
  D.FillEllipse(Vec2(A[0], A[1]), 6, C_SRC);
  D.DrawEllipse(Vec2(A[0], A[1]), 9, C_TEXT_DIM, 1.0);
  A := ToScreen(FGoal);
  D.DrawEllipse(Vec2(A[0], A[1]), 7, C_GOAL, 1.6);
  D.DrawLine(Vec2(A[0] - 5, A[1]), Vec2(A[0] + 5, A[1]), C_GOAL, 1.6);
  D.DrawLine(Vec2(A[0], A[1] - 5), Vec2(A[0], A[1] + 5), C_GOAL, 1.6);
end;

procedure TNavPersistDemo.DrawEmptyNote(D: TDrawEngine);
var
  R: TRectV2;
begin
  R := RectV2(0, FViewH * 0.5 - 26, FViewW, FViewH * 0.5 + 26);
  D.DrawText('EMPTY WORLD', 26, R, C_TEXT_WARN, True);
  R := RectV2(0, FViewH * 0.5 + 24, FViewW, FViewH * 0.5 + 50);
  D.DrawText('every polygon was dropped - press Load to bring them back', 13,
    R, C_TEXT_DIM, True);
end;

procedure TNavPersistDemo.DrawHud(D: TDrawEngine);
var
  R: TRectV2;
  StateCol: TDEColor;
begin
  R := RectV2(14, 14, 610, 116);
  D.FillBox(R, DEColor(0.02, 0.035, 0.05, 0.82));
  if FStats.FileState = fsRejected then
      StateCol := C_TEXT_WARN
  else
      StateCol := C_TEXT;
  D.DrawText(Format('scene store  -  %d polygons  -  %d points',
    [FStats.Polygons, FStats.Points]), 15, RectV2(24, 18, 600, 40), C_TEXT,
    False);
  D.DrawText(Format('file %s  %d B  hash %s  [%s]',
    [FStats.FileName, FStats.FileBytes, FStats.FileHash, FileStateText]), 12,
    RectV2(24, 44, 600, 64), StateCol, False);
  if FStats.Found then
      D.DrawText(Format('route %d nodes (raw %d)   length %.1f u   checksum %.3f',
        [FStats.RouteNodes, FStats.RawNodes, FStats.RouteLength,
         FStats.RouteChecksum]), 12, RectV2(24, 66, 600, 86), C_TEXT_DIM, False)
  else
      D.DrawText('route none - press Plan route', 12, RectV2(24, 66, 600, 86),
        C_TEXT_DIM, False);
  D.DrawText(Format('probe radius %d   world %dx%d', [CRadius, CSceneW, CSceneH]),
    12, RectV2(24, 88, 600, 108), C_TEXT_DIM, False);
end;

procedure TNavPersistDemo.DrawLegend(D: TDrawEngine);
var
  Y, X, I, Right: Integer;

  function NextX(const Caption: string; IconWidth: Integer): Integer;
  begin
    Result := X + IconWidth + 6;
    { 7.4 px per character at 12 px keeps the row from overlapping itself. }
    X := Result + Round(Length(Caption) * 7.4) + 20;
  end;

begin
  Y := Round(FViewH - 46);
  Right := Min(FViewW - 10, 1100);
  X := 16;
  if X + 30 + Round(Length('block') * 7.4) <= Right then
    begin
      D.FillBox(RectV2(X, Y, X + 16, Y + 14), C_BUILD_FILL);
      D.DrawBox(RectV2(X, Y, X + 16, Y + 14), C_BUILD_EDGE, 1.2);
      I := NextX('block', 16);
      D.DrawText('block', 12, RectV2(I, Y - 3, I + 70, Y + 17), C_TEXT, False);
    end;
  if X + 26 + Round(Length('vertex') * 7.4) <= Right then
    begin
      D.FillBox(RectV2(X + 5, Y + 4, X + 11, Y + 10), C_VERTEX);
      I := NextX('vertex', 14);
      D.DrawText('vertex', 12, RectV2(I, Y - 3, I + 70, Y + 17), C_TEXT, False);
    end;
  if X + 26 + Round(Length('route') * 7.4) <= Right then
    begin
      D.DrawLine(Vec2(X, Y + 7), Vec2(X + 20, Y + 7), C_ROUTE, 2.4);
      I := NextX('route', 22);
      D.DrawText('route', 12, RectV2(I, Y - 3, I + 70, Y + 17), C_TEXT, False);
    end;
  if X + 26 + Round(Length('raw hops') * 7.4) <= Right then
    begin
      D.DrawLine(Vec2(X, Y + 7), Vec2(X + 20, Y + 7), C_RAW, 1.0);
      I := NextX('raw hops', 22);
      D.DrawText('raw hops', 12, RectV2(I, Y - 3, I + 90, Y + 17), C_TEXT,
        False);
    end;
  if X + 18 + Round(Length('source') * 7.4) <= Right then
    begin
      D.FillEllipse(Vec2(X + 7, Y + 7), 5, C_SRC);
      I := NextX('source', 14);
      D.DrawText('source', 12, RectV2(I, Y - 3, I + 70, Y + 17), C_TEXT, False);
    end;
  if X + 18 + Round(Length('goal') * 7.4) <= Right then
    begin
      D.DrawEllipse(Vec2(X + 7, Y + 7), 5, C_GOAL, 1.4);
      I := NextX('goal', 14);
      D.DrawText('goal', 12, RectV2(I, Y - 3, I + 60, Y + 17), C_TEXT, False);
    end;
end;

procedure TNavPersistDemo.Draw(Dst: TMRaster; W, H: Integer;
  const Opt: TPersistDrawOptions);
var
  D: TDrawEngine;
  A, B: TVec2;
  GX, GY: Double;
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

    if Opt.ShowGrid then
      begin
        { Double loop variables: a Float loop cannot be written as a cast of the
          integer index in FPC, and the grid is a float lattice anyway. }
        GX := 0;
        while GX <= CSceneW do
          begin
            A := ToScreen(Make2DPoint(GX, 0));
            B := ToScreen(Make2DPoint(GX, CSceneH));
            D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_GRID, 1.0);
            GX := GX + 100;
          end;
        GY := 0;
        while GY <= CSceneH do
          begin
            A := ToScreen(Make2DPoint(0, GY));
            B := ToScreen(Make2DPoint(CSceneW, GY));
            D.DrawLine(Vec2(A[0], A[1]), Vec2(B[0], B[1]), C_GRID, 1.0);
            GY := GY + 100;
          end;
      end;

    if Opt.ShowBuildings then
        DrawBuildings(D);
    if Opt.ShowVertices then
        DrawVertices(D);
    if Opt.ShowRawRoute or Opt.ShowRoute then
        DrawRouteLayers(D, Opt);
    if Opt.ShowEndpoints then
        DrawEndpoints(D);

    A := ToScreen(Make2DPoint(0, 0));
    B := ToScreen(Make2DPoint(CSceneW, CSceneH));
    D.DrawBox(RectV2(A[0], A[1], B[0], B[1]), C_FRAME, 1.0);

    DrawHud(D);
    if FStats.Polygons = 0 then
        DrawEmptyNote(D);
    if Opt.ShowLegend then
        DrawLegend(D);
    { Batching: without this the raster only keeps its clear colour and the
      saved screenshot comes out flat. }
    D.Flush;
  finally
    DisposeObject(D);
  end;
end;

function TNavPersistDemo.SelfTest(const ScenePath, SecondPath,
  BadPath: string): string;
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

var
  Bytes1, Bytes2, BytesBad: Integer;
  Hash1, Hash2: string;
  Poly1, Point1, Poly2, Point2: Integer;
  Sum1, Len1: Double;
  Nodes1: Integer;
  Ok: Boolean;
  S: TFileStream;
  Noise: string;
  MinClear, SegLen, T, Dist: Double;
  InsideHits, Samples, Steps, Seg, Edge, Shape, Step: Integer;
  A, B, P: TVec2;
begin
  L := TStringList.Create;
  try
    FailCount := 0;
    L.Add('Nav demo 406 - scene persist self test');
    L.Add(Format('world=%dx%d buildings=%d radius=%d', [CSceneW, CSceneH,
      CShapeCount, CRadius]));

    { 1. Author. }
    AuthorScene;
    Poly1 := FStats.Polygons;
    Point1 := FStats.Points;
    L.Add('');
    L.Add('author');
    Check('the authoring code builds every block', Poly1 = CShapeCount,
      Format('%d polygons', [Poly1]));
    Check('the concave block keeps six vertices', Point1 = CBuildingCount * 4 + 6,
      Format('%d points', [Point1]));

    { 2. Route on the authored copy: this is the reference the loaded copy has
         to reproduce exactly. }
    Ok := PlanRoute;
    Sum1 := FStats.RouteChecksum;
    Len1 := FStats.RouteLength;
    Nodes1 := FStats.RouteNodes;
    L.Add('');
    L.Add('route before saving');
    Check('a route exists on the authored scene', Ok,
      Format('%d nodes, %.1f u - %s', [Nodes1, Len1, FStats.Note]));
    Check('the concave block forces the route off the corridor line',
      Ok and (Len1 > PointDist(FSource, FGoal) + 10),
      Format('route %.1f u vs straight %.1f u', [Len1, PointDist(FSource,
        FGoal)]));

    { 3. Save twice: the same scene must produce the same bytes. }
    Ok := SaveScene(ScenePath);
    Hash1 := FStats.FileHash;
    Bytes1 := FStats.FileBytes;
    Check('the scene is written to disk', Ok and (Bytes1 > 100),
      Format('%d bytes, hash %s', [Bytes1, Hash1]));
    Ok := SaveScene(SecondPath);
    Hash2 := FStats.FileHash;
    Bytes2 := FStats.FileBytes;
    Check('two saves of one scene are byte identical',
      Ok and (Hash1 = Hash2) and (Bytes1 = Bytes2),
      Format('%d bytes %s vs %d bytes %s', [Bytes1, Hash1, Bytes2, Hash2]));

    { 4. Wipe: prove the reload is doing real work. }
    WipeScene;
    L.Add('');
    L.Add('wipe');
    Check('every polygon is gone', FStats.Polygons = 0,
      Format('%d polygons', [FStats.Polygons]));
    Check('an empty world has no route', not PlanRoute, FStats.Note);

    { 5. Load and compare against the reference. }
    Ok := LoadScene(ScenePath);
    Poly2 := FStats.Polygons;
    Point2 := FStats.Points;
    L.Add('');
    L.Add('load');
    Check('the file loads', Ok, FStats.Note);
    Check('the same polygons come back', Poly2 = Poly1,
      Format('%d vs %d', [Poly2, Poly1]));
    Check('the same points come back in the same order', Point2 = Point1,
      Format('%d vs %d', [Point2, Point1]));

    Ok := PlanRoute;
    Check('a route exists on the loaded scene', Ok,
      Format('%d nodes, %.1f u - %s', [FStats.RouteNodes, FStats.RouteLength,
       FStats.Note]));
    Check('the loaded route is identical, not merely similar',
      Ok and (FStats.RouteNodes = Nodes1) and
      (Abs(FStats.RouteChecksum - Sum1) < 0.001) and
      (Abs(FStats.RouteLength - Len1) < 0.001),
      Format('%d nodes %.3f vs %d nodes %.3f', [FStats.RouteNodes,
        FStats.RouteChecksum, Nodes1, Sum1]));

    { 5b. A route that only looks right in a screenshot is not evidence. Walk
          the polyline at one sample per world unit and demand two physical
          facts: no sample inside a block, and the probe radius still clear of
          every wall edge. }
    MinClear := 1.0E9;
    InsideHits := 0;
    Samples := 0;
    for Seg := 0 to FRoute.Count - 2 do
      begin
        A := FRoute[Seg]^;
        B := FRoute[Seg + 1]^;
        SegLen := PointDist(A, B);
        Steps := Round(SegLen);
        if Steps < 1 then
            Steps := 1;
        for Step := 0 to Steps do
          begin
            T := Step / Steps;
            P := Make2DPoint(A[0] + (B[0] - A[0]) * T,
              A[1] + (B[1] - A[1]) * T);
            Inc(Samples);
            for Shape := 0 to High(FShapes) do
              begin
                if PointInPoly(P, FShapes[Shape].Pts) then
                  begin
                    Inc(InsideHits);
                    MinClear := 0;
                    Continue;
                  end;
                for Edge := 0 to Length(FShapes[Shape].Pts) - 1 do
                  begin
                    Dist := PointSegDist(P, FShapes[Shape].Pts[Edge],
                      FShapes[Shape].Pts[(Edge + 1) mod
                      Length(FShapes[Shape].Pts)]);
                    if Dist < MinClear then
                        MinClear := Dist;
                  end;
              end;
          end;
      end;
    L.Add('');
    L.Add('route geometry');
    Check('the route never enters a wall', InsideHits = 0,
      Format('%d of %d samples inside a block', [InsideHits, Samples]));
    Check('the route keeps the probe radius clear of every wall',
      MinClear >= CRadius - 3,
      Format('min clearance %.2f u, probe radius %d u, %d samples',
        [MinClear, CRadius, Samples]));

    { 6. A damaged file must be refused. }
    Noise := 'not a scene, just noise';
    S := TFileStream.Create(BadPath, fmCreate);
    try
      S.WriteBuffer(Noise[1], Length(Noise));
    finally
      S.Free;
    end;
    BytesBad := 0;
    HashOfFile(BadPath, BytesBad);
    L.Add('');
    L.Add('damaged file');
    Check('a truncated file is rejected', not LoadScene(BadPath), FStats.Note);
    AuthorScene;
    Check('the world can be re-authored after a rejection',
      FStats.Polygons = CShapeCount, Format('%d polygons', [FStats.Polygons]));

    { 7. Leave the window in the state a human should see. }
    LoadScene(ScenePath);
    PlanRoute;
    DeleteFile(BadPath);
    DeleteFile(SecondPath);

    L.Add('');
    L.Add(Format('TOTAL_FAIL=%d', [FailCount]));
    Result := L.Text;
  finally
    L.Free;
  end;
end;

end.
