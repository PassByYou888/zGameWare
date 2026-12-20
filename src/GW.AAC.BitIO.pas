{ ****************************************************************************** }
{ * Z.AAC.BitIO                                                              * }
{ * ------------------------------------------------------------------------ * }
{ * MSB-first bit reader and bit writer used by the AAC bitstream syntax.    * }
{ * The reader never reads outside the caller buffer: a short read sets the  * }
{ * Overrun flag and returns zero bits, so malformed streams terminate with  * }
{ * an error instead of touching random memory.                              * }
{ ****************************************************************************** }

unit GW.AAC.BitIO;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{$R-}{$Q-}

interface

uses
  SysUtils, Z.Core;

type
  TAACBitReader = record
    Data: PByte;
    SizeBytes: Integer;
    BitPos: Int64;
    Overrun: Boolean;
    procedure Init(aData: PByte; aSize: Integer);
    function BitsLeft: Int64;
    function ReadBit: Integer;
    function ReadBits(aCount: Integer): Cardinal;
    function PeekBits(aCount: Integer): Cardinal;
    procedure SkipBits(aCount: Integer);
    procedure AlignToByte;
    function BytePosition: Integer;
  end;

  TAACBitWriter = record
    Data: array of Byte;
    Len: Integer;
    Acc: Cardinal;
    AccBits: Integer;
    TotalBits: Int64;
    procedure Init;
    procedure Reset;
    procedure EnsureCapacity(aExtra: Integer);
    procedure WriteBit(aBit: Integer);
    procedure WriteBits(aValue: Cardinal; aCount: Integer);
    procedure AlignToByte;
    function BytesWritten: Integer;
  end;

implementation

procedure TAACBitReader.Init(aData: PByte; aSize: Integer);
begin
  Data := aData;
  SizeBytes := aSize;
  BitPos := 0;
  Overrun := False;
end;

function TAACBitReader.BitsLeft: Int64;
begin
  Result := Int64(SizeBytes) * 8 - BitPos;
  if Result < 0 then
    Result := 0;
end;

function TAACBitReader.ReadBit: Integer;
var
  bytePos: Int64;
  b: Byte;
begin
  bytePos := BitPos shr 3;
  if (BitPos < 0) or (bytePos >= SizeBytes) then
  begin
    Overrun := True;
    Result := 0;
    Inc(BitPos);
    Exit;
  end;
  b := Data[bytePos];
  Result := (b shr (7 - Integer(BitPos and 7))) and 1;
  Inc(BitPos);
end;

function TAACBitReader.ReadBits(aCount: Integer): Cardinal;
var
  i: Integer;
  bytePos: Int64;
  b: Byte;
  v: Cardinal;
begin
  if aCount <= 0 then
  begin
    Result := 0;
    Exit;
  end;
  if (BitPos < 0) or (BitPos + aCount > Int64(SizeBytes) * 8) then
    Overrun := True;
  v := 0;
  for i := 0 to aCount - 1 do
  begin
    bytePos := BitPos shr 3;
    if bytePos < SizeBytes then
      b := Data[bytePos]
    else
      b := 0;
    v := (v shl 1) or Cardinal((b shr (7 - Integer(BitPos and 7))) and 1);
    Inc(BitPos);
  end;
  Result := v;
end;

function TAACBitReader.PeekBits(aCount: Integer): Cardinal;
var
  i: Integer;
  p: Int64;
  bytePos: Int64;
  b: Byte;
  v: Cardinal;
begin
  if aCount <= 0 then
  begin
    Result := 0;
    Exit;
  end;
  v := 0;
  p := BitPos;
  for i := 0 to aCount - 1 do
  begin
    bytePos := p shr 3;
    if (p >= 0) and (bytePos < SizeBytes) then
      b := Data[bytePos]
    else
      b := 0;
    v := (v shl 1) or Cardinal((b shr (7 - Integer(p and 7))) and 1);
    Inc(p);
  end;
  Result := v;
end;

procedure TAACBitReader.SkipBits(aCount: Integer);
begin
  if aCount <= 0 then
    Exit;
  if (BitPos < 0) or (BitPos + aCount > Int64(SizeBytes) * 8) then
    Overrun := True;
  Inc(BitPos, aCount);
end;

procedure TAACBitReader.AlignToByte;
var
  rem: Integer;
begin
  rem := Integer(BitPos and 7);
  if rem <> 0 then
    SkipBits(8 - rem);
end;

function TAACBitReader.BytePosition: Integer;
begin
  Result := Integer(BitPos shr 3);
end;

{ ---------------------------------------------------------------- writer }

procedure TAACBitWriter.Init;
begin
  Len := 0;
  Acc := 0;
  AccBits := 0;
  TotalBits := 0;
  SetLength(Data, 512);
end;

procedure TAACBitWriter.Reset;
begin
  Len := 0;
  Acc := 0;
  AccBits := 0;
  TotalBits := 0;
end;

procedure TAACBitWriter.EnsureCapacity(aExtra: Integer);
var
  newCap: Integer;
begin
  if Len + aExtra <= Length(Data) then
    Exit;
  newCap := Length(Data) * 2;
  if newCap < 64 then
    newCap := 64;
  while newCap < Len + aExtra do
    newCap := newCap * 2;
  SetLength(Data, newCap);
end;

procedure TAACBitWriter.WriteBit(aBit: Integer);
begin
  Acc := (Acc shl 1) or Cardinal(aBit and 1);
  Inc(AccBits);
  Inc(TotalBits);
  if AccBits = 8 then
  begin
    EnsureCapacity(1);
    Data[Len] := Byte(Acc and $FF);
    Inc(Len);
    Acc := 0;
    AccBits := 0;
  end;
end;

procedure TAACBitWriter.WriteBits(aValue: Cardinal; aCount: Integer);
var
  i: Integer;
begin
  if aCount <= 0 then
    Exit;
  if aCount > 32 then
    aCount := 32;
  for i := aCount - 1 downto 0 do
    WriteBit(Integer((aValue shr i) and 1));
end;

procedure TAACBitWriter.AlignToByte;
var
  pad: Integer;
begin
  if AccBits = 0 then
    Exit;
  pad := 8 - AccBits;
  Acc := Acc shl pad;
  EnsureCapacity(1);
  Data[Len] := Byte(Acc and $FF);
  Inc(Len);
  Acc := 0;
  AccBits := 0;
end;

function TAACBitWriter.BytesWritten: Integer;
begin
  if AccBits > 0 then
    Result := Len + 1
  else
    Result := Len;
end;

end.
