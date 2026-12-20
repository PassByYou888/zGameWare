{ ****************************************************************************** }
{ * RULE                                                                       * }
{ ****************************************************************************** }
unit GW.RULE.Spell.Attack;

{$I ..\dep\Z.Define.inc}

interface

uses GW.RULE.SpellBase, GW.RULE.Bio, GW.RULE.BioDM, Z.Number, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib,
  Z.Core;

type
  TSpellBase_Attack = class(TSpellBase)
  public
    constructor Create(AOwner: TBioBase); override;
    destructor Destroy; override;

    class function Description: U_String; override;
    class function Name: U_String; override;
    class function Category: U_String; override;
    class function CanInstall: Boolean; override;

    procedure RecalcCooldown;
  end;

  TSpellBase_Attack_Melee = class(TSpellBase_Attack)
  end;

  TSpellBase_Attack_Range = class(TSpellBase_Attack)
  end;

implementation

uses GW.RULE.Base, GW.RULE.Core, Z.MediaCenter;

constructor TSpellBase_Attack.Create(AOwner: TBioBase);
begin
  inherited Create(AOwner);
  RecalcCooldown;
end;

destructor TSpellBase_Attack.Destroy;
begin
  inherited Destroy;
end;

class function TSpellBase_Attack.Description: U_String;
begin

end;

class function TSpellBase_Attack.Name: U_String;
begin

end;

class function TSpellBase_Attack.Category: U_String;
begin

end;

class function TSpellBase_Attack.CanInstall: Boolean;
begin

end;

procedure TSpellBase_Attack.RecalcCooldown;
begin

end;

end.
