{ ****************************************************************************** }
{ * RULE                                                                       * }
{ ****************************************************************************** }
unit GW.RULE.PropsEquipment.PrimaryWeapon;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses GW.RULE.Props, GW.RULE.Bio, Z.Core, GW.RULE.SpellBase, GW.RULE.BioDM,
  GW.RULE.PropsEquipment, GW.RULE.PropsMaterial;

const
  PrimaryWeaponType: TPropsMaterialTypes = [
    pmtIash,
    pmtIWAXBT, pmtIWAXGR, pmtIWAXHN, pmtIWBLCL, pmtIWBLFH, pmtIWBLFL, pmtIWBLHL,
    pmtIWBLHW, pmtIWBLML, pmtIWBLMS, pmtIWBWLC, pmtIWBWLN, pmtIWBWSC, pmtIWBWSH,
    pmtIWBWSL, pmtIWBWXH, pmtIWBWXL, pmtIWBWXR, pmtIWDBAX, pmtIWDBMA, pmtIWDBQS,
    pmtIWDBSW, pmtIWMGRD, pmtIWMGST, pmtIWMGWN, pmtIWPLHB, pmtIWPLSC, pmtIWPLSS,
    pmtIWSPKA, pmtIWSPKU, pmtIWSPSC, pmtIWSWBS, pmtIWSWDG,
    pmtIWSWGS, pmtIWSWKA, pmtIWSWLS, pmtIWSWRP, pmtIWSWSC, pmtIWSWSS, pmtIWTHAX];

type
  TProps_Equipment_PrimaryWeapon = class(TProps_Equipment)
  private
    FMinAttack: Integer;
    FMaxAttack: Integer;
    FDamageType: TDamageType;
  public
    constructor Create(AOwner: TCore_Persistent_Intermediate); override;
    destructor Destroy; override;

    procedure SaveToStream(stream: TCore_Stream); override;
    procedure LoadFromStream(stream: TCore_Stream); override;

    property MinAttack: Integer read FMinAttack write FMinAttack;
    property MaxAttack: Integer read FMaxAttack write FMaxAttack;
    property DamageType: TDamageType read FDamageType write FDamageType;
  end;

implementation

constructor TProps_Equipment_PrimaryWeapon.Create(AOwner: TCore_Persistent_Intermediate);
begin
  inherited Create(AOwner);
  FMinAttack := 1;
  FMaxAttack := 1;
end;

destructor TProps_Equipment_PrimaryWeapon.Destroy;
begin
  inherited Destroy;
end;

procedure TProps_Equipment_PrimaryWeapon.SaveToStream(stream: TCore_Stream);
begin
  inherited SaveToStream(stream);
end;

procedure TProps_Equipment_PrimaryWeapon.LoadFromStream(stream: TCore_Stream);
begin
  inherited LoadFromStream(stream);
end;

initialization

finalization

end.
