{ ****************************************************************************** }
{ * RULE                                                                       * }
{ ****************************************************************************** }
unit GW.RULE.PropsConsume;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses GW.RULE.Props, GW.RULE.Bio, Z.Core, GW.RULE.SpellBase, Z.PascalStrings, Z.UPascalStrings, Z.UnicodeMixedLib;

type
  TProps_Consume = class(TProps)
  private
    FMaxUsed: Integer;
    FUsed: Integer;
    FInfinite: Boolean;
  public
    constructor Create(AOwner: TCore_Persistent_Intermediate); override;
    destructor Destroy; override;

    procedure SaveToStream(stream: TCore_Stream); override;
    procedure LoadFromStream(stream: TCore_Stream); override;

    procedure Execute; virtual;

    property MaxUsed: Integer read FMaxUsed write FMaxUsed;
    property Used: Integer read FUsed write FUsed;
    property Infinite: Boolean read FInfinite write FInfinite;
  end;

  TProps_ConsumeOfSpell = class(TProps_Consume)
  private
    FSpell: TSpellBase;
    FSpellRegName: U_String;
  public
    constructor Create(AOwner: TCore_Persistent_Intermediate); override;
    destructor Destroy; override;

    procedure Execute; override;

    property Spell: TSpellBase read FSpell;

    property SpellRegName: U_String read FSpellRegName write FSpellRegName;
  end;

implementation

uses Z.DFE, Z.MemoryStream;

constructor TProps_Consume.Create(AOwner: TCore_Persistent_Intermediate);
begin
  inherited Create(AOwner);
  FMaxUsed := 1;
  FUsed := 0;
  FInfinite := True;
end;

destructor TProps_Consume.Destroy;
begin
  inherited Destroy;
end;

procedure TProps_Consume.SaveToStream(stream: TCore_Stream);
var
  df: TDFE;
  ms: TMS64;
begin
  df := TDFE.Create;

  ms := TMS64.Create;
  inherited SaveToStream(ms);
  ms.Position := 0;
  df.WriteStream(ms);
  DisposeObject(ms);

  //
  df.WriteInteger(FMaxUsed);
  df.WriteInteger(FUsed);
  df.WriteBool(FInfinite);

  df.EncodeTo(stream);
  DisposeObject(df);
end;

procedure TProps_Consume.LoadFromStream(stream: TCore_Stream);
var
  df: TDFE;
  ms: TMS64;
begin
  df := TDFE.Create;
  df.DecodeFrom(stream);

  ms := TMS64.Create;
  df.Reader.ReadStream(ms);
  ms.Position := 0;
  inherited LoadFromStream(stream);
  DisposeObject(ms);

  //
  FMaxUsed := df.Reader.ReadInteger;
  FUsed := df.Reader.ReadInteger;
  FInfinite := df.Reader.ReadBool;

  DisposeObject(df);
end;

procedure TProps_Consume.Execute;
begin
end;

constructor TProps_ConsumeOfSpell.Create(AOwner: TCore_Persistent_Intermediate);
begin
  inherited Create(AOwner);
end;

destructor TProps_ConsumeOfSpell.Destroy;
begin
  inherited Destroy;
end;

procedure TProps_ConsumeOfSpell.Execute;
begin
  inherited Execute;
end;

end.
