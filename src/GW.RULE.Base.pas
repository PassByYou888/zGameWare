{ ****************************************************************************** }
{ * RULE                                                                       * }
{ ****************************************************************************** }
unit GW.RULE.Base;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses Z.Core;

type
  TRegionBase = class(TCore_Persistent_Intermediate)
  public
    UserObject: TCore_Object;
    constructor Create;
  end;

  TBattleBase = class(TCore_Persistent_Intermediate)
  public
    UserObject: TCore_Object;
    constructor Create;
  end;

  TPropsBase = class(TCore_Persistent_Intermediate)
  public
    UserObject: TCore_Object;
    constructor Create;
  end;

  TPropsBagBase = class(TCore_Persistent_Intermediate)
  public
    UserObject: TCore_Object;
    constructor Create;
  end;

implementation

constructor TRegionBase.Create;
begin
  inherited Create;
  UserObject := nil;
end;

constructor TBattleBase.Create;
begin
  inherited Create;
  UserObject := nil;
end;

constructor TPropsBase.Create;
begin
  inherited Create;
  UserObject := nil;
end;

constructor TPropsBagBase.Create;
begin
  inherited Create;
  UserObject := nil;
end;

end.
