unit GW.FLAC.CRC;

{ ****************************************************************************** }
{ * Z.FLAC.CRC                                                               * }
{ * ------------------------------------------------------------------------ * }
{ * The two check codes that guard every FLAC frame header and frame:        * }
{ *   - CRC-8  polynomial x^8 + x^2 + x + 1 (0x07), init 0, MSB first        * }
{ *   - CRC-16 polynomial x^16 + x^15 + x^2 + 1 (0x8005), init 0, MSB first  * }
{ *                                                                          * }
{ * Both are table driven. The tables are built once at unit initialization  * }
{ * by the same bit-serial definition the polynomial describes, so there is  * }
{ * no hand-maintained magic constant that could disagree with the spec.     * }
{ ****************************************************************************** }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Z.Core;

var
  FLACCRC8Table: array [0 .. 255] of Byte;
  FLACCRC16Table: array [0 .. 255] of Word;

{ Incremental CRC-8: pass the previous result as aCrc (0 for the first byte). }
function FLACCRC8Update(aCrc: Byte; aData: PByte; aLen: Integer): Byte;
function FLACCRC8Calc(aData: PByte; aLen: Integer): Byte;

{ Incremental CRC-16 in the FLAC variant (poly 0x8005, init 0, big-endian). }
function FLACCRC16Update(aCrc: Word; aData: PByte; aLen: Integer): Word;
function FLACCRC16Calc(aData: PByte; aLen: Integer): Word;

procedure FLACInitCRCTables;

implementation

procedure FLACInitCRCTables;
var
  i, j: Integer;
  c8: Byte;
  c16: Word;
begin
  for i := 0 to 255 do
  begin
    c8 := Byte(i);
    for j := 0 to 7 do
      if (c8 and $80) <> 0 then
        c8 := Byte(((c8 shl 1) xor $07) and $FF)
      else
        c8 := Byte((c8 shl 1) and $FF);
    FLACCRC8Table[i] := c8;

    c16 := Word(i shl 8);
    for j := 0 to 7 do
      if (c16 and $8000) <> 0 then
        c16 := Word(((c16 shl 1) xor $8005) and $FFFF)
      else
        c16 := Word((c16 shl 1) and $FFFF);
    FLACCRC16Table[i] := c16;
  end;
end;

function FLACCRC8Update(aCrc: Byte; aData: PByte; aLen: Integer): Byte;
var
  i: Integer;
  crc: Byte;
begin
  crc := aCrc;
  if (aData = nil) or (aLen <= 0) then
    Exit(crc);
  for i := 0 to aLen - 1 do
    crc := FLACCRC8Table[crc xor aData[i]];
  Result := crc;
end;

function FLACCRC8Calc(aData: PByte; aLen: Integer): Byte;
begin
  Result := FLACCRC8Update(0, aData, aLen);
end;

function FLACCRC16Update(aCrc: Word; aData: PByte; aLen: Integer): Word;
var
  i: Integer;
  crc: Word;
begin
  crc := aCrc;
  if (aData = nil) or (aLen <= 0) then
    Exit(crc);
  for i := 0 to aLen - 1 do
    crc := FLACCRC16Table[((crc shr 8) xor aData[i]) and $FF] xor
      Word((crc shl 8) and $FFFF);
  Result := crc;
end;

function FLACCRC16Calc(aData: PByte; aLen: Integer): Word;
begin
  Result := FLACCRC16Update(0, aData, aLen);
end;

initialization
  FLACInitCRCTables;
end.
