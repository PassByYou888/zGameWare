unit GW.FLAC.BitIO;

{ ****************************************************************************** }
{ * Z.FLAC.BitIO                                                             * }
{ * ------------------------------------------------------------------------ * }
{ * MSB-first bit writer and bit reader used by the FLAC encoder/decoder.    * }
{ *                                                                          * }
{ * FLAC packs every field starting with the most significant bit of the     * }
{ * first byte. The writer accumulates into a 64-bit cache and flushes       * }
{ * complete bytes, so a whole frame can be assembled in memory (which also  * }
{ * makes CRC-8 and CRC-16 a plain array pass over the finished bytes).      * }
{ *                                                                          * }
{ * The reader pulls bytes through a chunk buffer and a 64-bit cache. After  * }
{ * AlignToByte, RewindUnusedBytes puts every prefetched byte back so the    * }
{ * caller can read the frame footer with ordinary stream I/O.               * }
{ ****************************************************************************** }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Z.Core, GW.FLAC.Types;

type
  { Growable MSB-first bit writer. Reuse ResetState between frames to keep
    the allocated buffer. }
  TFLACBitWriter = class
  private
    FData: TBytes;
    FSize: Integer;       { number of complete bytes flushed }
    FAcc: UInt64;         { pending bits, oldest bit at position FBits-1 }
    FBits: Integer;       { pending bit count, 0..7 }
    FTotalBits: Int64;
    procedure EnsureCapacity(aExtra: Integer);
    procedure PutByte(aByte: Byte);
  public
    constructor Create;
    procedure ResetState;
    procedure WriteBits(aValue: UInt64; aCount: Integer);
    procedure WriteSignedBits(aValue: Int64; aCount: Integer);
    procedure WriteBit(aBit: Integer);
    procedure WriteZeros(aCount: Int64);
    procedure WriteUnary(aZeros: Int64);
    procedure WriteBytes(aData: PByte; aCount: Integer);
    procedure AlignToByte;
    procedure WriteToStream(aStream: TCore_Stream);
    function ByteCount: Integer;
    property TotalBits: Int64 read FTotalBits;
    property Data: TBytes read FData;
  end;

  { MSB-first bit reader over a seekable stream. Every failure records a
    code and an English message instead of raising. }
  TFLACBitReader = class
  private
    FStream: TCore_Stream;
    FCache: UInt64;
    FBits: Integer;
    FBuffer: array of Byte;
    FPos: Integer;
    FLen: Integer;
    FErrorCode: Integer;
    FErrorMessage: string;
    procedure SetError(aCode: Integer; const aMessage: string);
    function NextByte(out aByte: Byte): Boolean;
    procedure Refill;
  public
    constructor Create(aStream: TCore_Stream);
    procedure ResetState;
    function ReadBit(out aBit: Integer): Boolean;
    function ReadBits(aCount: Integer; out aValue: UInt64): Boolean;
    function ReadSignedBits(aCount: Integer; out aValue: Int64): Boolean;
    function ReadUnary(out aQuotient: Int64): Boolean;
    function AlignToByte(out aSkippedBits: Integer; out aNonZeroPad: Boolean): Boolean;
    function RewindUnusedBytes: Boolean;
    procedure ClearError;
    function HasError: Boolean;
    property ErrorCode: Integer read FErrorCode;
    property ErrorMessage: string read FErrorMessage;
  end;

implementation

const
  READER_BUFFER_BYTES = 8192;

{ ---------------------------------------------------------------------------
  TFLACBitWriter
  --------------------------------------------------------------------------- }

constructor TFLACBitWriter.Create;
begin
  inherited Create;
  SetLength(FData, 256);
  FSize := 0;
  FAcc := 0;
  FBits := 0;
  FTotalBits := 0;
end;

procedure TFLACBitWriter.ResetState;
begin
  FSize := 0;
  FAcc := 0;
  FBits := 0;
  FTotalBits := 0;
end;

procedure TFLACBitWriter.EnsureCapacity(aExtra: Integer);
var
  need, newCap: Integer;
begin
  need := FSize + aExtra;
  if need <= Length(FData) then
    Exit;
  newCap := Length(FData) * 2;
  if newCap < 256 then
    newCap := 256;
  while newCap < need do
    newCap := newCap * 2;
  SetLength(FData, newCap);
end;

procedure TFLACBitWriter.PutByte(aByte: Byte);
begin
  EnsureCapacity(1);
  FData[FSize] := aByte;
  Inc(FSize);
end;

procedure TFLACBitWriter.WriteBits(aValue: UInt64; aCount: Integer);
var
  mask: UInt64;
begin
  if aCount <= 0 then
    Exit;
  { Long requests are split so the 64-bit accumulator never overflows. }
  if aCount > 32 then
  begin
    WriteBits(aValue shr 32, aCount - 32);
    WriteBits(aValue and $FFFFFFFF, 32);
    Exit;
  end;
  if aCount < 64 then
  begin
    mask := (UInt64(1) shl aCount) - 1;
    aValue := aValue and mask;
  end;
  { FBits is at most 7 here, so FBits + aCount <= 39 fits comfortably. }
  FAcc := (FAcc shl aCount) or aValue;
  Inc(FBits, aCount);
  Inc(FTotalBits, aCount);
  while FBits >= 8 do
  begin
    Dec(FBits, 8);
    PutByte(Byte((FAcc shr FBits) and $FF));
    if FBits = 0 then
      FAcc := 0
    else
      FAcc := FAcc and ((UInt64(1) shl FBits) - 1);
  end;
end;

procedure TFLACBitWriter.WriteSignedBits(aValue: Int64; aCount: Integer);
begin
  { Two's-complement truncation to aCount bits happens in WriteBits. }
  WriteBits(UInt64(aValue), aCount);
end;

procedure TFLACBitWriter.WriteBit(aBit: Integer);
begin
  WriteBits(UInt64(aBit and 1), 1);
end;

procedure TFLACBitWriter.WriteZeros(aCount: Int64);
var
  n: Integer;
  bytes: Int64;
begin
  while aCount > 0 do
  begin
    if (FBits = 0) and (aCount >= 8) then
    begin
      { Byte aligned: punch whole zero bytes in one move. }
      bytes := aCount shr 3;
      if bytes > 65536 then
        bytes := 65536;
      n := Integer(bytes);
      EnsureCapacity(n);
      FillChar(FData[FSize], n, 0);
      Inc(FSize, n);
      Inc(FTotalBits, Int64(n) * 8);
      Dec(aCount, Int64(n) * 8);
    end
    else
    begin
      if aCount > 32 then
        n := 32
      else
        n := Integer(aCount);
      WriteBits(0, n);
      Dec(aCount, n);
    end;
  end;
end;

procedure TFLACBitWriter.WriteUnary(aZeros: Int64);
begin
  { Rice quotient: aZeros zero bits followed by a one bit. }
  WriteZeros(aZeros);
  WriteBit(1);
end;

procedure TFLACBitWriter.WriteBytes(aData: PByte; aCount: Integer);
begin
  if aCount <= 0 then
    Exit;
  if FBits <> 0 then
    AlignToByte;
  EnsureCapacity(aCount);
  CopyPtr(aData, @FData[FSize], aCount);
  Inc(FSize, aCount);
  Inc(FTotalBits, Int64(aCount) * 8);
end;

procedure TFLACBitWriter.AlignToByte;
begin
  if FBits > 0 then
    WriteBits(0, 8 - FBits);
end;

procedure TFLACBitWriter.WriteToStream(aStream: TCore_Stream);
begin
  if FSize > 0 then
    aStream.WriteBuffer(FData[0], FSize);
end;

function TFLACBitWriter.ByteCount: Integer;
begin
  { Only meaningful after AlignToByte; FBits is 0 then. }
  Result := FSize;
end;

{ ---------------------------------------------------------------------------
  TFLACBitReader
  --------------------------------------------------------------------------- }

constructor TFLACBitReader.Create(aStream: TCore_Stream);
begin
  inherited Create;
  FStream := aStream;
  SetLength(FBuffer, READER_BUFFER_BYTES);
  FPos := 0;
  FLen := 0;
  FCache := 0;
  FBits := 0;
  FErrorCode := 0;
  FErrorMessage := '';
end;

procedure TFLACBitReader.SetError(aCode: Integer; const aMessage: string);
begin
  if FErrorCode = 0 then
  begin
    FErrorCode := aCode;
    FErrorMessage := aMessage;
  end;
end;

procedure TFLACBitReader.ClearError;
begin
  FErrorCode := 0;
  FErrorMessage := '';
end;

function TFLACBitReader.HasError: Boolean;
begin
  Result := FErrorCode <> 0;
end;

procedure TFLACBitReader.ResetState;
begin
  { Discard cache and chunk buffer; the stream position is assumed to be the
    frame start (the caller positioned it). }
  FCache := 0;
  FBits := 0;
  FPos := 0;
  FLen := 0;
  ClearError;
end;

function TFLACBitReader.NextByte(out aByte: Byte): Boolean;
var
  n: Integer;
begin
  if FPos >= FLen then
  begin
    n := FStream.Read(FBuffer[0], READER_BUFFER_BYTES);
    if n <= 0 then
    begin
      aByte := 0;
      Exit(False);
    end;
    FLen := n;
    FPos := 0;
  end;
  aByte := FBuffer[FPos];
  Inc(FPos);
  Result := True;
end;

procedure TFLACBitReader.Refill;
var
  b: Byte;
begin
  while FBits <= 56 do
  begin
    if not NextByte(b) then
      Break;
    FCache := (FCache shl 8) or UInt64(b);
    Inc(FBits, 8);
  end;
end;

function TFLACBitReader.ReadBit(out aBit: Integer): Boolean;
var
  v: UInt64;
begin
  aBit := 0;
  if FBits < 1 then
    Refill;
  if FBits < 1 then
  begin
    SetError(FLAC_ERR_TRUNCATED, 'unexpected end of stream while reading a bit');
    Exit(False);
  end;
  Dec(FBits);
  aBit := Integer((FCache shr FBits) and 1);
  Result := True;
end;

function TFLACBitReader.ReadBits(aCount: Integer; out aValue: UInt64): Boolean;
var
  mask: UInt64;
begin
  aValue := 0;
  if aCount <= 0 then
    Exit(True);
  if aCount > 56 then
  begin
    { Split wide reads (not used by the codec itself, kept for completeness). }
    if not ReadBits(aCount - 32, aValue) then
      Exit(False);
    Result := ReadBits(32, mask);
    aValue := (aValue shl 32) or mask;
    Exit;
  end;
  if FBits < aCount then
    Refill;
  if FBits < aCount then
  begin
    SetError(FLAC_ERR_TRUNCATED, 'unexpected end of stream while reading bits');
    Exit(False);
  end;
  Dec(FBits, aCount);
  mask := (UInt64(1) shl aCount) - 1;
  aValue := (FCache shr FBits) and mask;
  Result := True;
end;

function TFLACBitReader.ReadSignedBits(aCount: Integer; out aValue: Int64): Boolean;
var
  u: UInt64;
begin
  aValue := 0;
  if (aCount <= 0) or (aCount > 56) then
  begin
    SetError(FLAC_ERR_INVALID_DATA, 'invalid signed bit width');
    Exit(False);
  end;
  if not ReadBits(aCount, u) then
    Exit(False);
  if (u and (UInt64(1) shl (aCount - 1))) <> 0 then
    u := u or (not UInt64(0) shl aCount);
  aValue := Int64(u);
  Result := True;
end;

function TFLACBitReader.ReadUnary(out aQuotient: Int64): Boolean;
var
  q: Int64;
  v: UInt64;
  z: Integer;
begin
  aQuotient := 0;
  q := 0;
  while True do
  begin
    if FBits = 0 then
    begin
      Refill;
      if FBits = 0 then
      begin
        SetError(FLAC_ERR_TRUNCATED, 'unexpected end of stream while reading unary code');
        Exit(False);
      end;
    end;
    { Move the valid bits to the top of the cache and count leading zeros.
      Stale bits above FBits are shifted out by this move. }
    if FBits >= 64 then
      v := FCache
    else
      v := FCache shl (64 - FBits);
    z := FLACCountLeadingZeros64(v);
    if z < FBits then
    begin
      { z zeros followed by the terminating one bit. }
      Dec(FBits, z + 1);
      Inc(q, z);
      aQuotient := q;
      Exit(True);
    end;
    { The whole valid window is zeros; consume it and refill. }
    Inc(q, FBits);
    FBits := 0;
    if q > FLAC_MAX_UNARY_QUOTIENT then
    begin
      SetError(FLAC_ERR_INVALID_DATA, 'unary quotient exceeds the sanity limit');
      Exit(False);
    end;
  end;
end;

function TFLACBitReader.AlignToByte(out aSkippedBits: Integer;
  out aNonZeroPad: Boolean): Boolean;
var
  skip: Integer;
  v: UInt64;
begin
  aSkippedBits := 0;
  aNonZeroPad := False;
  skip := FBits and 7;
  if skip > 0 then
  begin
    if not ReadBits(skip, v) then
      Exit(False);
    aSkippedBits := skip;
    aNonZeroPad := v <> 0;
  end;
  Result := True;
end;

function TFLACBitReader.RewindUnusedBytes: Boolean;
var
  unreadCache, unreadBuffer, total: Int64;
  target: Int64;
begin
  { After AlignToByte the cache holds whole prefetched bytes that have not
    been consumed. The chunk buffer may hold further bytes read from the
    stream. Both are pushed back so that stream.Position is the first byte
    that was never consumed. }
  unreadCache := FBits shr 3;
  unreadBuffer := FLen - FPos;
  total := unreadCache + unreadBuffer;
  if total > 0 then
  begin
    target := FStream.Position - total;
    if target < 0 then
    begin
      SetError(FLAC_ERR_IO, 'stream cannot rewind prefetched bytes');
      Exit(False);
    end;
    FStream.Position := target;
  end;
  FCache := 0;
  FBits := 0;
  FPos := 0;
  FLen := 0;
  Result := True;
end;

end.
