{ ****************************************************************************** }
{ * RULE                                                                       * }
{ ****************************************************************************** }
unit GW.RULE.PropsMaterial;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses SysUtils,
  Z.Core, Z.PascalStrings,
  Z.ZDB.HashField_LIB, Z.UnicodeMixedLib,
  Z.ZDB, Z.MemoryStream, Z.TextDataEngine, Z.ListEngine, Z.ZDB.HashItem_LIB,
  GW.MemoryRaster;

type
  TPropsMaterialType = (
    pmtArrow, pmtArrowBullet, pmtBelt, pmtBigbox, pmtBook, pmtBoots, pmtBracer,
    pmtBullet, pmtCloak, pmtGlove, pmtIash, pmtIWAMAR, pmtIWAMBO, pmtIWAMBU,
    pmtIWAXBT, pmtIWAXGR, pmtIWAXHN, pmtIWBLCL, pmtIWBLFH, pmtIWBLFL, pmtIWBLHL,
    pmtIWBLHW, pmtIWBLML, pmtIWBLMS, pmtIWBWLC, pmtIWBWLN, pmtIWBWSC, pmtIWBWSH,
    pmtIWBWSL, pmtIWBWXH, pmtIWBWXL, pmtIWBWXR, pmtIWDBAX, pmtIWDBMA, pmtIWDBQS,
    pmtIWDBSW, pmtIWMGRD, pmtIWMGST, pmtIWMGWN, pmtIWPLHB, pmtIWPLSC, pmtIWPLSS,
    pmtIWSPGA, pmtIWSPKA, pmtIWSPKU, pmtIWSPSC, pmtIWSPSP, pmtIWSWBS, pmtIWSWDG,
    pmtIWSWGS, pmtIWSWKA, pmtIWSWLS, pmtIWSWRP, pmtIWSWSC, pmtIWSWSS, pmtIWTHAX,
    pmtIWTHDT, pmtIWTHSH, pmtKey, pmtMidmisc, pmtNeck, pmtNWNSpellPortrait, pmtPotion,
    pmtRing, pmtSmlmisc, pmtTalmisc, pmtThnmisc, pmtTrap);
  TPropsMaterialTypes = set of TPropsMaterialType;

const
  PropsMaterialTypeOfFile: array [TPropsMaterialType] of SystemString = (
    'arrow.txt', 'ArrowBullet.txt', 'belt.txt', 'bigbox.txt', 'book.txt', 'boots.txt', 'bracer.txt',
    'Bullet.txt', 'cloak.txt', 'glove.txt', 'iash.txt', 'IWAMAR.txt', 'IWAMBO.txt', 'IWAMBU.txt',
    'IWAXBT.txt', 'IWAXGR.txt', 'IWAXHN.txt', 'IWBLCL.txt', 'IWBLFH.txt', 'IWBLFL.txt', 'IWBLHL.txt',
    'IWBLHW.txt', 'IWBLML.txt', 'IWBLMS.txt', 'IWBWLC.txt', 'IWBWLN.txt', 'IWBWSC.txt', 'IWBWSH.txt',
    'IWBWSL.txt', 'IWBWXH.txt', 'IWBWXL.txt', 'IWBWXR.txt', 'IWDBAX.txt', 'IWDBMA.txt', 'IWDBQS.txt',
    'IWDBSW.txt', 'IWMGRD.txt', 'IWMGST.txt', 'IWMGWN.txt', 'IWPLHB.txt', 'IWPLSC.txt', 'IWPLSS.txt',
    'IWSPGA.txt', 'IWSPKA.txt', 'IWSPKU.txt', 'IWSPSC.txt', 'IWSPSP.txt', 'IWSWBS.txt', 'IWSWDG.txt',
    'IWSWGS.txt', 'IWSWKA.txt', 'IWSWLS.txt', 'IWSWRP.txt', 'IWSWSC.txt', 'IWSWSS.txt', 'IWTHAX.txt',
    'IWTHDT.txt', 'IWTHSH.txt', 'key.txt', 'midmisc.txt', 'neck.txt', 'NWNSpellPortrait.txt', 'potion.txt',
    'ring.txt', 'smlmisc.txt', 'talmisc.txt', 'thnmisc.txt', 'trap.txt');

  AllPropsType: TPropsMaterialTypes = [pmtArrow, pmtArrowBullet, pmtBelt, pmtBigbox, pmtBook, pmtBoots, pmtBracer,
    pmtBullet, pmtCloak, pmtGlove, pmtIash, pmtIWAMAR, pmtIWAMBO, pmtIWAMBU,
    pmtIWAXBT, pmtIWAXGR, pmtIWAXHN, pmtIWBLCL, pmtIWBLFH, pmtIWBLFL, pmtIWBLHL,
    pmtIWBLHW, pmtIWBLML, pmtIWBLMS, pmtIWBWLC, pmtIWBWLN, pmtIWBWSC, pmtIWBWSH,
    pmtIWBWSL, pmtIWBWXH, pmtIWBWXL, pmtIWBWXR, pmtIWDBAX, pmtIWDBMA, pmtIWDBQS,
    pmtIWDBSW, pmtIWMGRD, pmtIWMGST, pmtIWMGWN, pmtIWPLHB, pmtIWPLSC, pmtIWPLSS,
    pmtIWSPGA, pmtIWSPKA, pmtIWSPKU, pmtIWSPSC, pmtIWSPSP, pmtIWSWBS, pmtIWSWDG,
    pmtIWSWGS, pmtIWSWKA, pmtIWSWLS, pmtIWSWRP, pmtIWSWSC, pmtIWSWSS, pmtIWTHAX,
    pmtIWTHDT, pmtIWTHSH, pmtKey, pmtMidmisc, pmtNeck, pmtNWNSpellPortrait, pmtPotion,
    pmtRing, pmtSmlmisc, pmtTalmisc, pmtThnmisc, pmtTrap];

type
  TPropsMaterial = class;

  TPropsMaterialBitmap = class(TCore_Persistent_Intermediate)
  protected
    FOwner: TPropsMaterial;
    FBitmap: TMRaster;
    FKeyExpression: U_String;
    FPropsMaterialType: TPropsMaterialType;

    procedure SetKeyExpression(const Value: U_String);
    function GetBitmap: TMRaster;
  public
    constructor Create(AOwner: TPropsMaterial); virtual;
    destructor Destroy; override;

    property Owner: TPropsMaterial read FOwner;
    property Bitmap: TMRaster read GetBitmap;

    property KeyExpression: U_String read FKeyExpression write SetKeyExpression;
    property PropsMaterialType: TPropsMaterialType read FPropsMaterialType;
  end;

  TPropsMaterial = class(TCore_Persistent_Intermediate)
  protected
    FDBEng: TObjectDataManager;
    FLibMan: TObjectDataHashField;
    FIndexListOfTextEngine: THashObjectList;
    FItemBitmap: THashObjectList;
    FMemoryBitmapClass: TMemoryRasterClass;

    function GetItemBitmap(KeyExpression: U_String): TPropsMaterialBitmap;
  public
    constructor Create(stream: TCore_Stream); virtual;
    destructor Destroy; override;

    function MakePropsMaterial(aPortType: TPropsMaterialType; OnlyOnes: Boolean): TPropsMaterialBitmap; overload;
    function MakePropsMaterial(aPortType: TPropsMaterialType): TPropsMaterialBitmap; overload;
    function MakePropsMaterial(KeyExpression: U_String): TPropsMaterialBitmap; overload;

    procedure Clear;
    procedure OptimizationMemory;

    property Items[KeyExpression: U_String]: TPropsMaterialBitmap read GetItemBitmap; default;

    property LibMan: TObjectDataHashField read FLibMan;
    property MemoryBitmapClass: TMemoryRasterClass read FMemoryBitmapClass write FMemoryBitmapClass;
  published
  end;

function PortraitType2Str(t: TPropsMaterialType): U_String;
function Str2PortraitType(s: U_String): TPropsMaterialType;
function PortraitBlend(HashItem_: TCore_Strings; output: TMRaster): Boolean;
function FillPortraitKeyExpression(LibMan: TObjectDataHashField; const AExpression: U_String; OutList: TCore_Strings): TPropsMaterialType;

procedure ExportPortraitTypeToPreview(PropsMaterial: TPropsMaterial; pts: TPropsMaterialTypes; destPath: SystemString; SamplerCount: Integer);

implementation

function PortraitType2Str(t: TPropsMaterialType): U_String;
begin
  Result := PropsMaterialTypeOfFile[t];
end;

function Str2PortraitType(s: U_String): TPropsMaterialType;
var
  i: Integer;
begin
  Result := pmtTrap;
  for i := 0 to length(PropsMaterialTypeOfFile) do
    begin
      Result := TPropsMaterialType(i);
      if s.Same(PropsMaterialTypeOfFile[Result]) then
          Exit;
    end;
end;

function PortraitBlend(HashItem_: TCore_Strings; output: TMRaster): Boolean;

  function OpenStreamAsNewGraphic(_Name: U_String; stream: TCore_Stream): TMRaster;
  begin
    Result := TMRaster.Create;
    stream.Position := 0;
    Result.LoadFromStream(stream);
    stream.Position := 0;
  end;

var
  RepInt: Integer;
  g: TMRaster;
begin
  Result := False;
  if (HashItem_ = nil) or (output = nil) then
      Exit;
  if HashItem_.Count = 0 then
      Exit;

  output.LoadFromStream(TCore_Stream(HashItem_.Objects[0]));
  output.DrawMode := dmBlend;
  output.CombineMode := cmBlend;

  if HashItem_.Count > 1 then
    begin
      g := TMRaster.Create;
      g.DrawMode := dmBlend;
      g.CombineMode := cmBlend;
      for RepInt := 1 to HashItem_.Count - 1 do
        begin
          g.LoadFromStream(TCore_Stream(HashItem_.Objects[RepInt]));
          g.DrawTo(output);
        end;
      DisposeObject(g);
    end;

  Result := True;
end;

function FillPortraitKeyExpression(LibMan: TObjectDataHashField; const AExpression: U_String; OutList: TCore_Strings): TPropsMaterialType;
var
  n, fn: U_String;
  p: PHashItemData;
  errorflag: Boolean;
begin
  n := AExpression;
  Result := TPropsMaterialType(umlStrToInt(umlGetFirstStr(n, '#'), 0));
  n := umlDeleteFirstStr(n, '#');

  errorflag := False;
  while n <> '' do
    begin
      fn := umlGetFirstStr(n, '#');
      p := LibMan.PathItems[fn.Text];
      if p <> nil then
          OutList.AddObject(fn.Text, p^.stream)
      else
        begin
          errorflag := True;
        end;
      n := umlDeleteFirstStr(n, '#');
    end;
end;

procedure TPropsMaterialBitmap.SetKeyExpression(const Value: U_String);
var
  n, fn: U_String;
  ns: TCore_StringList;
  p: PHashItemData;
  errorflag: Boolean;
begin
  if Value = '' then
      Exit;

  ns := TCore_StringList.Create;

  n := Value;
  FPropsMaterialType := TPropsMaterialType(umlStrToInt(umlGetFirstStr(n, '#'), 0));
  n := umlDeleteFirstStr(n, '#');

  errorflag := False;
  while n <> '' do
    begin
      fn := umlGetFirstStr(n, '#');
      p := FOwner.FLibMan.PathItems[fn.Text];
      if p <> nil then
          ns.AddObject(fn.Text, p^.stream)
      else
        begin
          errorflag := True;
        end;
      n := umlDeleteFirstStr(n, '#');
    end;
  if (ns.Count > 0) and (not errorflag) then
    begin
      PortraitBlend(ns, FBitmap);
      FKeyExpression := Value;
    end;
  DisposeObject(ns);
end;

function TPropsMaterialBitmap.GetBitmap: TMRaster;
begin
  if FBitmap.Empty then
      SetKeyExpression(FKeyExpression);
  Result := FBitmap;
end;

constructor TPropsMaterialBitmap.Create(AOwner: TPropsMaterial);
begin
  inherited Create;
  FOwner := AOwner;
  FBitmap := AOwner.FMemoryBitmapClass.Create;
  FKeyExpression := '';
end;

destructor TPropsMaterialBitmap.Destroy;
begin
  DisposeObject(FBitmap);
  inherited Destroy;
end;

function TPropsMaterial.GetItemBitmap(KeyExpression: U_String): TPropsMaterialBitmap;
begin
  Result := TPropsMaterialBitmap(FItemBitmap[KeyExpression.Text]);
  if Result = nil then
    begin
      Result := TPropsMaterialBitmap.Create(Self);
      Result.KeyExpression := KeyExpression;

      if Result.KeyExpression <> '' then
          FItemBitmap[Result.KeyExpression.Text] := Result;
    end;
end;

constructor TPropsMaterial.Create(stream: TCore_Stream);
var
  lst: TCore_Strings;
  i: Integer;
  p: PHashItemData;
  t: TSectionTextData;
begin
  inherited Create;
  FMemoryBitmapClass := TMRaster;

  FDBEng := TObjectDataManager.CreateAsStream(stream, '', ObjectDataMarshal.ID, True, False, True);
  FLibMan := TObjectDataHashField.Create(FDBEng, '/');

  FIndexListOfTextEngine := THashObjectList.Create(True);
  FItemBitmap := THashObjectList.Create(True);

  lst := TCore_StringList.Create;

  FLibMan.ROOT.GetOriginNameListFromFilter('*.txt', lst);

  for i := 0 to lst.Count - 1 do
    begin
      p := FLibMan.ROOT[lst[i]];
      t := TSectionTextData.Create;
      t.LoadFromStream(p^.stream);
      FIndexListOfTextEngine[lst[i]] := t;
    end;

  DisposeObject(lst);
end;

destructor TPropsMaterial.Destroy;
begin
  DisposeObject(FItemBitmap);
  DisposeObject(FIndexListOfTextEngine);
  DisposeObject(FLibMan);
  DisposeObject(FDBEng);
  inherited Destroy;
end;

function TPropsMaterial.MakePropsMaterial(aPortType: TPropsMaterialType; OnlyOnes: Boolean): TPropsMaterialBitmap;
var
  IdxFile: U_String;
  t: TSectionTextData;
  lst, ns: TCore_Strings;
  blends: U_String;
  i, c: Integer;
begin
  IdxFile := PropsMaterialTypeOfFile[aPortType];
  Result := nil;

  if not FIndexListOfTextEngine.Exists(IdxFile.Text) then
      Exit;

  t := TSectionTextData(FIndexListOfTextEngine[IdxFile.Text]);

  lst := TCore_StringList.Create;
  t.GetSectionList(lst);

  c := 0;
  repeat
    blends := umlIntToStr(Integer(aPortType));
    for i := 0 to lst.Count - 1 do
      begin
        ns := t.Names[lst[i]];
        blends := blends + '#' + ns[umlRandomRange(0, ns.Count - 1)];
      end;

    Result := TPropsMaterialBitmap(FItemBitmap[blends.Text]);
    inc(c);
  until (not OnlyOnes) or (Result = nil) or (c > 100);

  DisposeObject(lst);

  if Result = nil then
    begin
      Result := TPropsMaterialBitmap.Create(Self);
      Result.KeyExpression := blends;

      if Result.KeyExpression <> '' then
          FItemBitmap[Result.KeyExpression.Text] := Result;
    end;
end;

function TPropsMaterial.MakePropsMaterial(aPortType: TPropsMaterialType): TPropsMaterialBitmap;
begin
  Result := MakePropsMaterial(aPortType, False);
end;

function TPropsMaterial.MakePropsMaterial(KeyExpression: U_String): TPropsMaterialBitmap;
begin
  Result := Items[KeyExpression];
end;

procedure TPropsMaterial.Clear;
begin
  FItemBitmap.Clear;
end;

procedure TPropsMaterial.OptimizationMemory;
var
  lst: TCore_ListForObj;
  i: Integer;
begin
  lst := TCore_ListForObj.Create;
  FItemBitmap.GetAsList(lst);
  for i := 0 to lst.Count - 1 do
      TPropsMaterialBitmap(lst[i]).FBitmap.Reset;
  DisposeObject(lst);
end;

procedure ExportPortraitTypeToPreview(PropsMaterial: TPropsMaterial; pts: TPropsMaterialTypes; destPath: SystemString; SamplerCount: Integer);
var
  t: TPropsMaterialType;
  n: SystemString;
  b: TPropsMaterialBitmap;
  i: Integer;
begin
  umlCreateDirectory(destPath);
  for t in pts do
    begin
      for i := 1 to SamplerCount do
        begin
          n := PortraitType2Str(t);
          b := PropsMaterial.MakePropsMaterial(t, True);
          n := umlDeleteLastStr(n, '.');
          n := Format('%s_%d.bmp', [n, i]);
          b.Bitmap.SaveToFile(umlCombineFileName(destPath, n));
        end;
    end;
end;

end.
