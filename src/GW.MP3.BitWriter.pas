{ ****************************************************************************** }
{ * Z.MP3.BitWriter                                                          * }
{ * ------------------------------------------------------------------------ * }
{ * MSB-first bit writer used by the Layer III encoder.                      * }
{ *                                                                          * }
{ * MP3 main data is a plain bit stream: side information says how many bits * }
{ * each granule occupies, and Huffman codes and scalefactors follow each    * }
{ * other without any byte alignment. The writer therefore keeps a growable  * }
{ * byte buffer plus a bit cursor, and the encoder pads to a byte boundary   * }
{ * only when a frame is closed.                                             * }
{ ****************************************************************************** }

unit GW.MP3.BitWriter;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{ Range and overflow checks: the DSP code narrows deliberately and is
  bit exact with them off, which is the FPC default. Delphi defaults to on. }
{$R-}{$Q-}  { Delphi does not index pointers implicitly. }

interface

uses
  SysUtils, Classes, Z.Core,
  GW.MP3.Types;

type
  TMP3BitWriter = record
    Data: TBytes;
    BitPos: Integer;
  end;
  PMP3BitWriter = ^TMP3BitWriter;

procedure MP3BWInit(var aWriter: TMP3BitWriter; aCapacityBytes: Integer = 4096);
procedure MP3BWClear(var aWriter: TMP3BitWriter);

{ Appends the low aBits bits of aValue, most significant bit first. aBits must
  be in 0..32. }
procedure MP3BWPutBits(var aWriter: TMP3BitWriter; aValue: LongWord; aBits: Integer);
procedure MP3BWPutBit(var aWriter: TMP3BitWriter; aValue: Boolean);

{ Pads the current partial byte with zero bits; no-op when already aligned. }
procedure MP3BWAlignByte(var aWriter: TMP3BitWriter);

function MP3BWByteCount(const aWriter: TMP3BitWriter): Integer;

{ Copies the written bytes into a destination buffer. Returns the byte count. }
function MP3BWCopyTo(const aWriter: TMP3BitWriter; aDst: PByte; aCapacity: Integer): Integer;

implementation

procedure MP3BWInit(var aWriter: TMP3BitWriter; aCapacityBytes: Integer);
begin
  if aCapacityBytes < 16 then
    aCapacityBytes := 16;
  SetLength(aWriter.Data, aCapacityBytes);
  FillChar(aWriter.Data[0], aCapacityBytes, 0);
  aWriter.BitPos := 0;
end;

procedure MP3BWClear(var aWriter: TMP3BitWriter);
begin
  SetLength(aWriter.Data, 0);
  aWriter.BitPos := 0;
end;

procedure MP3BWPutBits(var aWriter: TMP3BitWriter; aValue: LongWord; aBits: Integer);
var
  needBytes, i, byteIndex, bitIndex, shift: Integer;
  mask: LongWord;
begin
  if aBits <= 0 then
    Exit;
  if aBits > 32 then
    aBits := 32;
  needBytes := (aWriter.BitPos + aBits + 7) shr 3;
  if needBytes > Length(aWriter.Data) then
  begin
    i := Length(aWriter.Data);
    if i = 0 then
      i := 4096;
    while i < needBytes do
      i := i * 2;
    SetLength(aWriter.Data, i);
    FillChar(aWriter.Data[needBytes], i - needBytes, 0);
  end;

  { Fast path: whole bytes are written by masking and shifting, the loop is
    over bytes rather than bits so the encoder stays cheap in the rate loop. }
  while aBits > 0 do
  begin
    byteIndex := aWriter.BitPos shr 3;
    bitIndex := aWriter.BitPos and 7;
    shift := 8 - bitIndex;
    if shift > aBits then
      shift := aBits;
    mask := (1 shl shift) - 1;
    aWriter.Data[byteIndex] := aWriter.Data[byteIndex] or
      Byte(((aValue shr (aBits - shift)) and mask) shl (8 - bitIndex - shift));
    Inc(aWriter.BitPos, shift);
    Dec(aBits, shift);
  end;
end;

procedure MP3BWPutBit(var aWriter: TMP3BitWriter; aValue: Boolean);
begin
  if aValue then
    MP3BWPutBits(aWriter, 1, 1)
  else
    MP3BWPutBits(aWriter, 0, 1);
end;

procedure MP3BWAlignByte(var aWriter: TMP3BitWriter);
begin
  if (aWriter.BitPos and 7) <> 0 then
    MP3BWPutBits(aWriter, 0, 8 - (aWriter.BitPos and 7));
end;

function MP3BWByteCount(const aWriter: TMP3BitWriter): Integer;
begin
  Result := (aWriter.BitPos + 7) shr 3;
end;

function MP3BWCopyTo(const aWriter: TMP3BitWriter; aDst: PByte; aCapacity: Integer): Integer;
var
  n: Integer;
begin
  { A negative capacity used to leak through as a negative count; callers that
    forward a size they computed could then index backwards. }
  if aCapacity <= 0 then
    Exit(0);
  n := MP3BWByteCount(aWriter);
  if n > aCapacity then
    n := aCapacity;
  if (n > 0) and (aDst <> nil) then
    CopyPtr(@aWriter.Data[0], aDst, n);
  Result := n;
end;

end.
