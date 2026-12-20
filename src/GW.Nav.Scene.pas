{ ****************************************************************************** }
{ * Navigation scene                                                           * }
{ ****************************************************************************** }
unit GW.Nav.Scene;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Core, Z.Geometry2D, GW.Nav.Pass, GW.Nav.Polygon, GW.Nav.PathFinding,
  GW.Nav.Group, Math, Types,
  Z.DFE, Z.MemoryStream, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib;

type
  TNavigationScene = class(TCore_Persistent_Intermediate)
  private
    FPolyManager: TPolyManager;
    FBioManager: TNavBioManager;
    FPassManagerList: TCore_ListForObj;
    FGroupList: TCore_ListForObj;
    FSceneSize: TVec2;
    FLastGroupTimedOut: Boolean;

    function GetPassManager(ExtandDistance: TGeoFloat): TPolyPassManager;
    procedure RebuildNavBioPass(Sender: TNavBio);
    procedure StopGroups;
    procedure RemoveGroupsUsing(BioList: TCore_ListForObj);
  public
    constructor Create;
    destructor Destroy; override;

    procedure Reset;

    property PassManager[ExtandDistance: TGeoFloat]: TPolyPassManager read GetPassManager;
    property PolyManager: TPolyManager read FPolyManager;
    property BioManager: TNavBioManager read FBioManager;
    property SceneSize: TVec2 read FSceneSize write FSceneSize;
    property PassManagerList: TCore_ListForObj read FPassManagerList;
    property GroupList: TCore_ListForObj read FGroupList;
    // True when the most recently completed group finished because its
    // Timeout expired rather than because every agent reached its slot.
    property LastGroupTimedOut: Boolean read FLastGroupTimedOut;

    procedure Progress(deltaTime: Double); virtual;

    function GroupMovementTo(BioList: TCore_ListForObj; ToPosition: TVec2): Integer; overload;
    function GroupMovementTo(BioList: TCore_ListForObj; ToPosition: TVec2;
      const Options: TNavGroupOptions): Integer; overload;

    procedure AddPolygon(PointList: TV2L; ConvexHull: Boolean);
    procedure SetScene(PointList: TV2L);
    function AddBio(pt: TVec2; angle, radius: TGeoFloat): TNavBio;

    procedure ClearPass;

    procedure RebuildCoordinate;
    procedure RebuildPass;
    procedure ResetCollisionState;
    procedure StopAllMovement;

    procedure LoadFromStream(stream: TCore_Stream);
    procedure SaveToStream(stream: TCore_Stream);

    procedure LoadFromFile(FileName: U_String);
    procedure SaveToFile(FileName: U_String);
  end;

implementation

function TNavigationScene.GetPassManager(ExtandDistance: TGeoFloat): TPolyPassManager;
var
  i: Integer;
  p: TPolyPassManager;
begin
  for i := 0 to FPassManagerList.Count - 1 do
    begin
      p := FPassManagerList[i] as TPolyPassManager;
      if IsEqual(ExtandDistance, p.ExtandDistance) then
        begin
          Result := p;
          Exit;
        end;
    end;
  Result := TPolyPassManager.Create(FPolyManager, FBioManager, ExtandDistance);
  FPassManagerList.Add(Result);
end;

procedure TNavigationScene.RebuildNavBioPass(Sender: TNavBio);
var
  i: Integer;
  p: TPolyPassManager;
begin
  for i := 0 to FPassManagerList.Count - 1 do
    begin
      p := FPassManagerList[i] as TPolyPassManager;
      p.BuildNavBioPass;
    end;
  ResetCollisionState;
end;

constructor TNavigationScene.Create;
begin
  inherited Create;
  FPolyManager := TPolyManager.Create;
  FBioManager := TNavBioManager.Create;
  FBioManager.OnRebuildNavBioPass := RebuildNavBioPass;
  FPassManagerList := TCore_ListForObj.Create;
  FGroupList := TCore_ListForObj.Create;
  FSceneSize := PointMake(1000, 1000);
  FLastGroupTimedOut := False;
end;

destructor TNavigationScene.Destroy;
var
  i: Integer;
begin
  StopGroups;
  DisposeObject(FGroupList);

  for i := 0 to FPassManagerList.Count - 1 do
      DisposeObject(TPolyPassManager(FPassManagerList[i]));

  DisposeObject(FPassManagerList);
  DisposeObject(FPolyManager);
  DisposeObject(FBioManager);
  inherited Destroy;
end;

procedure TNavigationScene.StopGroups;
begin
  while FGroupList.Count > 0 do
    begin
      TNavGroup(FGroupList[0]).Stop;
      DisposeObject(TNavGroup(FGroupList[0]));
      FGroupList.Delete(0);
    end;
end;

procedure TNavigationScene.RemoveGroupsUsing(BioList: TCore_ListForObj);
var
  i, j: Integer;
  G: TNavGroup;
  UsesMember: Boolean;
begin
  if BioList = nil then
      Exit;
  i := 0;
  while i < FGroupList.Count do
    begin
      G := TNavGroup(FGroupList[i]);
      UsesMember := False;
      for j := 0 to BioList.Count - 1 do
        if G.Bios.IndexOf(BioList[j]) >= 0 then
          begin
            UsesMember := True;
            Break;
          end;
      if UsesMember then
        begin
          G.Stop;
          DisposeObject(G);
          FGroupList.Delete(i);
        end
      else
          inc(i);
    end;
end;

procedure TNavigationScene.Reset;
var
  i: Integer;
begin
  StopGroups;
  for i := 0 to FPassManagerList.Count - 1 do
      DisposeObject(TPolyPassManager(FPassManagerList[i]));
  FPassManagerList.Clear;
  FPolyManager.Clear;
  FBioManager.Clear;
end;

procedure TNavigationScene.Progress(deltaTime: Double);
var
  i: Integer;
  G: TNavGroup;
begin
  FBioManager.Progress(deltaTime);

  // Separation runs after the movement engines have advanced.  The next
  // frame's path following starts from the corrected position, so this is a
  // stable steering offset rather than a second simulation step.
  i := 0;
  while i < FGroupList.Count do
    begin
      G := TNavGroup(FGroupList[i]);
      G.Progress(deltaTime);
      if G.Done then
        begin
          FLastGroupTimedOut := G.TimedOut;
          DisposeObject(G);
          FGroupList.Delete(i);
        end
      else
          inc(i);
    end;
end;

function TNavigationScene.GroupMovementTo(BioList: TCore_ListForObj;
  ToPosition: TVec2): Integer;
begin
  Result := GroupMovementTo(BioList, ToPosition, DefaultNavGroupOptions);
end;

function TNavigationScene.GroupMovementTo(BioList: TCore_ListForObj;
  ToPosition: TVec2; const Options: TNavGroupOptions): Integer;
var
  G: TNavGroup;
begin
  Result := 0;
  if (BioList = nil) or (BioList.Count = 0) then
      Exit;

  // A new order for the same agents supersedes their previous formation.
  // Independent groups are left untouched.
  RemoveGroupsUsing(BioList);
  FLastGroupTimedOut := False;

  G := TNavGroup.Create;
  try
    Result := G.Plan(BioList, ToPosition, Options);
    if Result > 0 then
        FGroupList.Add(G)
    else
        DisposeObject(G);
  except
    // A planner exception must not leave half-commanded agents moving
    // without a group owner.
    G.Stop;
    DisposeObject(G);
    raise;
  end;
end;

procedure TNavigationScene.AddPolygon(PointList: TV2L; ConvexHull: Boolean);
begin
  PointList.RemoveSame;
  if ConvexHull then
      FPolyManager.AddConvexHullPointList(PointList)
  else
      FPolyManager.AddPointList(PointList);

  ResetCollisionState;
  ClearPass;
end;

procedure TNavigationScene.SetScene(PointList: TV2L);
begin
  PointList.RemoveSame;
  FPolyManager.Scene.Rebuild(PointList, True);
  ResetCollisionState;
  ClearPass;
end;

function TNavigationScene.AddBio(pt: TVec2; angle, radius: TGeoFloat): TNavBio;
begin
  Result := FBioManager.Add(PassManager[radius], pt, angle);
end;

procedure TNavigationScene.ClearPass;
var
  i: Integer;
  p: TPolyPassManager;
begin
  // Any active group path points into this graph.  Stop those agents before
  // their waypoints become invalid.
  StopGroups;
  for i := 0 to FPassManagerList.Count - 1 do
    begin
      p := FPassManagerList[i] as TPolyPassManager;
      p.Clear;
    end;
end;

procedure TNavigationScene.RebuildCoordinate;
begin
  // Polygons changed in place.  Rebuilding only their cached geometry is not
  // enough: TPolyPass keeps FCachePoint from construction, so every pass
  // graph must be rebuilt as well.
  FPolyManager.Rebuild;
  RebuildPass;
end;

procedure TNavigationScene.RebuildPass;
var
  i: Integer;
  p: TPolyPassManager;
begin
  // Rebuilding invalidates cached pass positions.  Stop groups that were
  // following paths built from the previous graph.
  StopGroups;
  for i := 0 to FPassManagerList.Count - 1 do
    begin
      p := FPassManagerList[i] as TPolyPassManager;
      p.Rebuild;
    end;
end;

procedure TNavigationScene.ResetCollisionState;
var
  i: Integer;
begin
  for i := 0 to FBioManager.Count - 1 do
      FBioManager[i].PositionChanged := True;
end;

procedure TNavigationScene.StopAllMovement;
var
  i: Integer;
begin
  StopGroups;
  for i := 0 to FBioManager.Count - 1 do
      FBioManager[i].stop;
end;

procedure TNavigationScene.LoadFromStream(stream: TCore_Stream);
var
  r: TDataReader;
  s: TMS64;

  c, i: Integer;
  Poly: TPolyManagerChildren;
begin
  // Loading replaces the whole scene.  Keeping old agents or per-radius
  // graphs alive would leave passes pointing at freed polygons and would
  // silently mix the loaded geometry with the previous one.
  Reset;

  r := TDataReader.Create(stream);

  c := r.ReadInteger;

  s := TMS64.Create;
  r.ReadStream(s);
  PolyManager.Scene.LoadFromStream(s);
  PolyManager.Scene.RemoveSame;
  DisposeObject(s);

  for i := 0 to c - 1 do
    begin
      s := TMS64.Create;
      r.ReadStream(s);
      Poly := TPolyManagerChildren.Create(PolyManager);
      Poly.LoadFromStream(s);
      Poly.RemoveSame;
      Poly.ExpandMode := emConvex;
      PolyManager.Add(Poly);
      DisposeObject(s);
    end;

  DisposeObject(r);
end;

procedure TNavigationScene.SaveToStream(stream: TCore_Stream);
var
  w: TDataWriter;
  s: TMS64;
  i: Integer;
begin
  w := TDataWriter.Create(stream);

  w.WriteInteger(PolyManager.Count);

  s := TMS64.Create;
  PolyManager.Scene.SaveToStream(s);
  w.WriteStream(s);
  DisposeObject(s);

  for i := 0 to PolyManager.Count - 1 do
    begin
      s := TMS64.Create;
      PolyManager[i].SaveToStream(s);
      w.WriteStream(s);
      DisposeObject(s);
    end;

  DisposeObject(w);
end;

procedure TNavigationScene.LoadFromFile(FileName: U_String);
var
  s: TMS64;
begin
  s := TMS64.Create;
  s.LoadFromFile(FileName.Text);
  s.Position := 0;
  LoadFromStream(s);
  DisposeObject(s);
end;

procedure TNavigationScene.SaveToFile(FileName: U_String);
var
  s: TMS64;
begin
  s := TMS64.Create;
  SaveToStream(s);
  s.SaveToFile(FileName.Text);
  DisposeObject(s);
end;

end.
