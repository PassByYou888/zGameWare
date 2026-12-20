unit GW.h265.BitStream;
{ H.265 bitstream I/O: bit reader/writer, Exp-Golomb codes, RBSP emulation prevention }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Z.Core;

type
  TBitWriter = class
  private
    FBuf   : array of Byte;
    FLen   : Integer;      // bytes written so far
    FBitPos: Integer;      // bits used in the current byte, 0..7
    FCapacity: Integer;
    procedure Grow;
  public
    constructor Create;
    procedure Reset;
    procedure WriteBit(b: Integer);
    procedure WriteBits(v, n: Integer);
    procedure WriteBits64(v: Int64; n: Integer);
    procedure WriteUE(v: Integer);
    procedure WriteSE(v: Integer);
    procedure ByteAlign;
    procedure RbspTrailingBits;
    procedure PutByte(b: Byte);
    procedure AppendBytes(p: PByte; n: Integer);
    function  BitsWritten: Int64;
    function  ToBytes: TBytes;
    property  Len: Integer read FLen;
  end;

  TBitReader = class
  private
    FData  : PByte;
    FSize  : Integer;
    FBytePos: Integer;
    FBitPos : Integer;
    FOverrun: Boolean;
  public
    constructor Create(data: PByte; size: Integer);
    function ReadBit: Integer;
    function ReadBits(n: Integer): Integer;
    function ReadBits64(n: Integer): Int64;
    function ReadUE: Integer;
    function ReadSE: Integer;
    procedure ByteAlign;
    function BitsLeft: Int64;
    function Position: Integer;
    property BytePos: Integer read FBytePos;
    property Overrun: Boolean read FOverrun;
  end;

function UnescapeRBSP(src: PByte; size: Integer; dst: PByte): Integer;
function EscapeRBSP(src: PByte; size: Integer; dst: PByte): Integer;

implementation

{ TBitWriter }

constructor TBitWriter.Create;
begin
  inherited Create;
  FCapacity := 4096;
  SetLength(FBuf, FCapacity);
  FLen := 0;
  FBitPos := 0;
end;

procedure TBitWriter.Reset;
begin
  FLen := 0;
  FBitPos := 0;
end;

procedure TBitWriter.Grow;
begin
  FCapacity := FCapacity * 2;
  SetLength(FBuf, FCapacity);
end;

procedure TBitWriter.WriteBit(b: Integer);
begin
  if FLen >= FCapacity then Grow;
  if FBitPos = 0 then FBuf[FLen] := 0;
  if (b and 1) <> 0 then
    FBuf[FLen] := FBuf[FLen] or (1 shl (7 - FBitPos));
  Inc(FBitPos);
  if FBitPos = 8 then
  begin
    FBitPos := 0;
    Inc(FLen);
  end;
end;

procedure TBitWriter.WriteBits(v, n: Integer);
var
  i: Integer;
begin
  for i := n - 1 downto 0 do
    WriteBit((v shr i) and 1);
end;

procedure TBitWriter.WriteBits64(v: Int64; n: Integer);
var
  i: Integer;
begin
  for i := n - 1 downto 0 do
    WriteBit(Integer((v shr i) and 1));
end;

procedure TBitWriter.WriteUE(v: Integer);
var
  n, i: Integer;
begin
  if v < 0 then v := 0;
  n := 0;
  while (Int64(1) shl (n + 1)) <= Int64(v) + 1 do Inc(n);
  // n leading zero bits, then the value in n+1 bits (Exp-Golomb order 0)
  for i := 0 to n - 1 do WriteBit(0);
  WriteBits(v + 1, n + 1);
end;

procedure TBitWriter.WriteSE(v: Integer);
begin
  if v <= 0 then WriteUE(-v * 2)
  else WriteUE(v * 2 - 1);
end;

procedure TBitWriter.ByteAlign;
begin
  while FBitPos <> 0 do WriteBit(0);
end;

procedure TBitWriter.RbspTrailingBits;
begin
  WriteBit(1);
  while FBitPos <> 0 do WriteBit(0);
end;

procedure TBitWriter.PutByte(b: Byte);
begin
  if FBitPos <> 0 then ByteAlign;
  if FLen >= FCapacity then Grow;
  FBuf[FLen] := b;
  Inc(FLen);
end;

procedure TBitWriter.AppendBytes(p: PByte; n: Integer);
var
  i: Integer;
begin
  if FBitPos <> 0 then ByteAlign;
  for i := 0 to n - 1 do PutByte(p[i]);
end;

function TBitWriter.BitsWritten: Int64;
begin
  Result := Int64(FLen) * 8 + FBitPos;
end;

function TBitWriter.ToBytes: TBytes;
var
  n: Integer;
begin
  n := FLen;
  if FBitPos <> 0 then Inc(n);
  SetLength(Result, n);
  if n > 0 then CopyPtr(@FBuf[0], @Result[0], n);
end;

{ TBitReader }

constructor TBitReader.Create(data: PByte; size: Integer);
begin
  inherited Create;
  FData := data;
  FSize := size;
  FBytePos := 0;
  FBitPos := 0;
  FOverrun := False;
end;

function TBitReader.ReadBit: Integer;
begin
  if FBytePos >= FSize then
  begin
    FOverrun := True;
    Result := 0;
    Exit;
  end;
  Result := (FData[FBytePos] shr (7 - FBitPos)) and 1;
  Inc(FBitPos);
  if FBitPos = 8 then
  begin
    FBitPos := 0;
    Inc(FBytePos);
  end;
end;

function TBitReader.ReadBits(n: Integer): Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to n - 1 do
    Result := (Result shl 1) or ReadBit;
end;

function TBitReader.ReadBits64(n: Integer): Int64;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to n - 1 do
    Result := (Result shl 1) or Int64(ReadBit);
end;

function TBitReader.ReadUE: Integer;
var
  zeros: Integer;
begin
  zeros := 0;
  while (ReadBit = 0) and (not FOverrun) do
  begin
    Inc(zeros);
    if zeros > 32 then Break;
  end;
  if zeros = 0 then Result := 0
  else Result := (1 shl zeros) - 1 + ReadBits(zeros);
end;

function TBitReader.ReadSE: Integer;
var
  k: Integer;
begin
  k := ReadUE;
  if (k and 1) = 0 then Result := -(k div 2)
  else Result := (k + 1) div 2;
end;

procedure TBitReader.ByteAlign;
begin
  if FBitPos <> 0 then
  begin
    FBitPos := 0;
    Inc(FBytePos);
  end;
end;

function TBitReader.Position: Integer;
begin
  Result := FBytePos * 8 + FBitPos;
end;

function TBitReader.BitsLeft: Int64;
begin
  Result := Int64(FSize - FBytePos) * 8 - FBitPos;
end;

{ RBSP emulation prevention }

function UnescapeRBSP(src: PByte; size: Integer; dst: PByte): Integer;
var
  i, n: Integer;
  zeros: Integer;
begin
  n := 0;
  zeros := 0;
  i := 0;
  while i < size do
  begin
    dst[n] := src[i];
    Inc(n);
    if src[i] = 0 then Inc(zeros) else zeros := 0;
    if (zeros = 2) and (i + 1 < size) and (src[i + 1] = 3) then
    begin
      // skip emulation_prevention_three_byte
      Inc(i);
      zeros := 0;
    end;
    Inc(i);
  end;
  Result := n;
end;

function EscapeRBSP(src: PByte; size: Integer; dst: PByte): Integer;
var
  i, n: Integer;
  zeros: Integer;
begin
  n := 0;
  zeros := 0;
  for i := 0 to size - 1 do
  begin
    dst[n] := src[i];
    Inc(n);
    if src[i] = 0 then Inc(zeros) else zeros := 0;
    if (zeros = 2) and (i + 1 <= size - 1) and (src[i + 1] <= 3) then
    begin
      dst[n] := 3;
      Inc(n);
      zeros := 0;
    end;
  end;
  Result := n;
end;

end.
