unit GW.h265.CABAC;
{ H.265/HEVC CABAC arithmetic engine (bit-exact with x265/FFmpeg) }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Z.Core, GW.h265.Types, GW.h265.Tables, GW.h265.BitStream;

type
  TH265Contexts = array[0..H265_NUM_CONTEXTS - 1] of Byte;

  TCabacEncoder = class
  private
    FLow       : Int64;
    FRange     : Integer;
    FBitsLeft  : Integer;
    FNumBufferedBytes: Integer;
    FBufferedByte: Integer;
    FWriter    : TBitWriter;
    procedure WriteOut;
  public
    procedure Start(w: TBitWriter);
    procedure EncodeBin(var ctx: Byte; bin: Integer);
    procedure EncodeBinEP(bin: Integer);
    procedure EncodeBinsEP(v, n: Integer);
    procedure EncodeBinTrm(bin: Integer);
    procedure Finish;
  end;

  TCabacDecoder = class
  private
    FData   : PByte;
    FSize   : Integer;
    FBytePos: Integer;
    FLow    : Cardinal;
    FRange  : Integer;
    FOverrun: Boolean;
    procedure Refill;
    procedure Refill2;
    function  DecodeBinTraced(var ctx: Byte): Integer;
    function  DecodeBinEPTraced: Integer;
  public
    procedure Start(data: PByte; size: Integer);
    function  DecodeBin(var ctx: Byte): Integer;
    function  DecodeBinEP: Integer;
    function  DecodeBinsEP(n: Integer): Integer;
    function  DecodeBinTrm: Integer;
    property  Overrun: Boolean read FOverrun;
  end;

procedure CabacInitContexts(var ctx: TH265Contexts; sliceType, qp: Integer);

implementation

{$I GW.h265.CabacDec.Data.inc}

var
  { 0 = tracing off, 1 = on. Initialised once from the environment so slice
    workers never race on a lazy first call. }
  g_Trace: Integer = 0;

threadvar
  { Base address of the context array in use by the current thread. Only the
    binary trace reads it, but keeping it thread-local lets several slice
    workers call CabacInitContexts without sharing a global pointer. }
  g_CtxBase: PByte;

function TraceBins: Boolean; inline;
begin
  Result := g_Trace = 1;
end;

function FloorDivPow2(v, n: Integer): Integer; inline;
begin
  if v >= 0 then Result := v shr n
  else Result := -(((-v) + (1 shl n) - 1) shr n);
end;

procedure CabacInitContexts(var ctx: TH265Contexts; sliceType, qp: Integer);
var
  i, initType, iv, m, n, pre: Integer;
begin
  { slice_type is 0 for B, 1 for P and 2 for I, so the table row selector used
    by the reference decoder (init_type = 2 - slice_type) is reproduced here. }
  initType := 2 - sliceType;
  if initType < 0 then initType := 0;
  if initType > 2 then initType := 2;
  g_CtxBase := @ctx[0];
  for i := 0 to H265_NUM_CONTEXTS - 1 do
  begin
    iv := g_initValues[initType][i];
    m := (iv shr 4) * 5 - 45;
    n := ((iv and 15) shl 3) - 16;
    pre := 2 * (FloorDivPow2(m * qp, 4) + n) - 127;
    { The reference decoder folds the sign with pre ^= pre >> 31. For a
      negative pre that is the bitwise complement, which equals -pre - 1, not
      -pre. The difference is one state (and, when it changes the low bit, the
      MPS), so a plain absolute value desynchronises every context that starts
      from a negative pre and makes the whole bitstream undecodable. }
    if pre < 0 then pre := -pre - 1;
    if pre > 124 then pre := 124 + (pre and 1);
    ctx[i] := Byte(pre);
  end;
end;

{ TCabacEncoder }

procedure TCabacEncoder.Start(w: TBitWriter);
begin
  FWriter := w;
  FLow := 0;
  FRange := 510;
  FBitsLeft := -12;
  FNumBufferedBytes := 0;
  FBufferedByte := $FF;
end;

procedure TCabacEncoder.WriteOut;
var
  leadByte: Int64;
  lowMask : Int64;
  numBufferedBytes, carry, byteToWrite: Integer;
begin
  leadByte := FLow shr (13 + FBitsLeft);
  lowMask := (Int64($FFFFFFFF)) shr (11 + 8 - FBitsLeft);

  Dec(FBitsLeft, 8);
  FLow := FLow and lowMask;

  if leadByte = $FF then
    Inc(FNumBufferedBytes)
  else
  begin
    numBufferedBytes := FNumBufferedBytes;
    if numBufferedBytes > 0 then
    begin
      carry := Integer(leadByte shr 8);
      byteToWrite := FBufferedByte + carry;
      FWriter.PutByte(Byte(byteToWrite));
      byteToWrite := ($FF + carry) and $FF;
      while numBufferedBytes > 1 do
      begin
        FWriter.PutByte(Byte(byteToWrite));
        Dec(numBufferedBytes);
      end;
    end;
    FNumBufferedBytes := 1;
    FBufferedByte := Integer(leadByte and $FF);
  end;
end;

procedure TCabacEncoder.EncodeBin(var ctx: Byte; bin: Integer);
var
  mstate, state, lps, range, numBits, low: Integer;
  tmp, idx: Integer;
begin
  mstate := ctx;
  if TraceBins then
    WriteLn('EB ', NativeUInt(@ctx) - NativeUInt(g_CtxBase), ' ', bin,
      ' st=', mstate, ' r=', FRange, ' l=', FLow, ' bl=', FBitsLeft);
  ctx := g_nextState[mstate][bin];

  range := FRange;
  state := mstate shr 1;
  lps := g_lpsTable[state][(range shr 6) and 3];
  range := range - lps;
  numBits := 0;

  if (bin xor (mstate and 1)) <> 0 then
  begin
    // LPS branch
    tmp := lps;
    idx := 0;
    while tmp > 1 do
    begin
      tmp := tmp shr 1;
      Inc(idx);
    end;
    numBits := 8 - idx;
    if state >= 63 then numBits := 6;

    low := range;            // range after the LPS interval has been removed
    FLow := FLow + low;
    range := lps;
  end
  else
  begin
    if range < 256 then numBits := 1;
  end;

  FLow := FLow shl numBits;
  FRange := range shl numBits;
  Inc(FBitsLeft, numBits);

  if FBitsLeft >= 0 then WriteOut;
end;

procedure TCabacEncoder.EncodeBinEP(bin: Integer);
begin
  if TraceBins then WriteLn('EP ', bin);
  FLow := FLow shl 1;
  if bin <> 0 then FLow := FLow + FRange;
  Inc(FBitsLeft);
  if FBitsLeft >= 0 then WriteOut;
end;

procedure TCabacEncoder.EncodeBinsEP(v, n: Integer);
var
  numBins, pattern, i: Integer;
begin
  numBins := n;
  if numBins <= 0 then Exit;
  if TraceBins then
    for i := numBins - 1 downto 0 do
      WriteLn('EP ', (v shr i) and 1);
  while numBins > 8 do
  begin
    Dec(numBins, 8);
    pattern := (v shr numBins) and $FF;
    FLow := (FLow shl 8) + Int64(FRange) * pattern;
    Inc(FBitsLeft, 8);
    if FBitsLeft >= 0 then WriteOut;
  end;
  pattern := v and ((1 shl numBins) - 1);
  FLow := (FLow shl numBins) + Int64(FRange) * pattern;
  Inc(FBitsLeft, numBins);
  if FBitsLeft >= 0 then WriteOut;
end;

procedure TCabacEncoder.EncodeBinTrm(bin: Integer);
begin
  if TraceBins then WriteLn('ET ', bin, ' r=', FRange, ' bl=', FBitsLeft);
  Dec(FRange, 2);
  if bin <> 0 then
  begin
    FLow := FLow + FRange;
    FLow := FLow shl 7;
    FRange := 2 shl 7;
    Inc(FBitsLeft, 7);
  end
  else if FRange >= 256 then
    Exit
  else
  begin
    FLow := FLow shl 1;
    FRange := FRange shl 1;
    Inc(FBitsLeft);
  end;
  if FBitsLeft >= 0 then WriteOut;
end;

procedure TCabacEncoder.Finish;
var
  mask: Int64;
begin
  { Round the flushed value up so it stays inside the final interval. After the
    terminate bin sets range to 256 (2 << 7) the low part is written in units of
    256; truncating it downwards could land just below the interval start, which
    makes a terminate bin of 1 decode as 0 in a strict decoder (multi-slice
    streams hit that on some frames). Adding 255 keeps the value inside
    [low, low + 256) and carries propagate through the normal carry path. }
  FLow := FLow + 255;
  if (FLow shr (21 + FBitsLeft)) <> 0 then
  begin
    FWriter.PutByte(Byte(FBufferedByte + 1));
    while FNumBufferedBytes > 1 do
    begin
      FWriter.PutByte($00);
      Dec(FNumBufferedBytes);
    end;
    mask := Int64(1) shl (21 + FBitsLeft);
    FLow := FLow - mask;
  end
  else
  begin
    if FNumBufferedBytes > 0 then
      FWriter.PutByte(Byte(FBufferedByte));
    while FNumBufferedBytes > 1 do
    begin
      FWriter.PutByte($FF);
      Dec(FNumBufferedBytes);
    end;
  end;
  FWriter.WriteBits64(FLow shr 8, 13 + FBitsLeft);
end;

{ TCabacDecoder }

{ The decoder mirrors the reference implementation instead of inventing its own
  arithmetic: a nine bit range with a seventeen bit fraction carried in "low",
  normalisation driven by a table and two byte refills. Every deviation tried so
  far shifted one decision by one bin after a few dozen symbols, which is why the
  value/range sketch used earlier could never decode a real slice past the first
  coding tree unit. }

procedure TCabacDecoder.Start(data: PByte; size: Integer);
begin
  FData := data;
  FSize := size;
  FBytePos := 0;
  FOverrun := False;
  FRange := $1FE;
  FLow := 0;
  if size <= 0 then
  begin
    FOverrun := True;
    Exit;
  end;
  FLow := (Cardinal(data[0]) shl 18) + (Cardinal(data[1]) shl 10) + (1 shl 9);
  FBytePos := 2;
end;

procedure TCabacDecoder.Refill;
var
  b0, b1: Cardinal;
begin
  if TraceBins then WriteLn('RF pos=', FBytePos, ' size=', FSize);
  if FBytePos < FSize then b0 := FData[FBytePos] else begin b0 := 0; FOverrun := True; end;
  if FBytePos + 1 < FSize then b1 := FData[FBytePos + 1] else begin b1 := 0; FOverrun := True; end;
  FLow := FLow + (b0 shl 9) + (b1 shl 1) - $FFFF;
  Inc(FBytePos, 2);
end;

procedure TCabacDecoder.Refill2;
var
  i: Integer;
  x: Int64;
  b0, b1: Cardinal;
  tv: Cardinal;
begin
  if FBytePos < FSize then b0 := FData[FBytePos] else begin b0 := 0; FOverrun := True; end;
  if FBytePos + 1 < FSize then b1 := FData[FBytePos + 1] else begin b1 := 0; FOverrun := True; end;
  { Only the bits below the lowest set bit of low have to be replenished, so the
    refill is shifted up to where the existing ones are, exactly like the
    reference does with refill2. Count trailing zeros in five branch steps
    instead of a bit-at-a-time loop: cold data in refill2 is otherwise a
    measurable part of the CABAC cost on high-bitrate slices. }
  tv := FLow;
  i := 0;
  if tv = 0 then
    i := 32
  else
  begin
    if (tv and $FFFF) = 0 then begin tv := tv shr 16; Inc(i, 16); end;
    if (tv and $FF) = 0 then begin tv := tv shr 8; Inc(i, 8); end;
    if (tv and $F) = 0 then begin tv := tv shr 4; Inc(i, 4); end;
    if (tv and 3) = 0 then begin tv := tv shr 2; Inc(i, 2); end;
    if (tv and 1) = 0 then Inc(i);
  end;
  Dec(i, 16);
  if i < 0 then i := 0;
  x := -Int64($FFFF) + (Int64(b0) shl 9) + (Int64(b1) shl 1);
  FLow := Cardinal(Int64(FLow) + (x shl i));
  Inc(FBytePos, 2);
end;

function TCabacDecoder.DecodeBinTraced(var ctx: Byte): Integer;
var
  s, rlps, mask, shift, bit: Integer;
begin
  s := ctx;
  WriteLn('DB ', NativeUInt(@ctx) - NativeUInt(g_CtxBase), ' ', s,
    ' v=', FLow, ' r=', FRange);
  rlps := g_lpsRange[2 * (FRange and $C0) + s];
  FRange := FRange - rlps;
  if Int64(FRange) shl 17 < Int64(FLow) then mask := -1 else mask := 0;
  if mask = -1 then
  begin
    FLow := FLow - Cardinal(FRange shl 17);
    FRange := rlps;
    s := -(s + 1);
  end;
  ctx := g_mlpsState[128 + s];
  bit := s and 1;
  shift := g_normShift[FRange];
  FRange := FRange shl shift;
  FLow := Cardinal(Int64(FLow) shl shift);
  if (FLow and $FFFF) = 0 then Refill2;
  WriteLn('DBB ', bit);
  Result := bit;
end;

function TCabacDecoder.DecodeBin(var ctx: Byte): Integer;
var
  s, rlps, reduced, shift, bit, mask: Integer;
begin
  if g_Trace <> 0 then
  begin
    Result := DecodeBinTraced(ctx);
    Exit;
  end;
  s := ctx;
  rlps := g_lpsRange[2 * (FRange and $C0) + s];
  reduced := FRange - rlps;
  { Branchless MPS/LPS decision. The arithmetic bin is effectively random, so
    a conditional jump here mispredicts on a large share of bins; arithmetic
    masks keep the critical path straight-line. A negative mask also turns
    s into -(s+1) via XOR with all ones, exactly the state flip the traced
    version performs. }
  mask := -Ord(Int64(reduced) shl 17 < Int64(FLow));
  FLow := FLow - (Cardinal(reduced shl 17) and Cardinal(mask));
  FRange := reduced + ((rlps - reduced) and mask);
  s := s xor mask;
  ctx := g_mlpsState[128 + s];
  bit := s and 1;
  shift := g_normShift[FRange];
  FRange := FRange shl shift;
  FLow := Cardinal(Int64(FLow) shl shift);
  if (FLow and $FFFF) = 0 then Refill2;
  Result := bit;
end;

function TCabacDecoder.DecodeBinEPTraced: Integer;
var
  r: Cardinal;
begin
  FLow := FLow + FLow;
  if (FLow and $FFFF) = 0 then Refill;
  r := Cardinal(FRange) shl 17;
  if FLow < r then
    Result := 0
  else
  begin
    FLow := FLow - r;
    Result := 1;
  end;
  WriteLn('DP ', Result, ' v=', FLow, ' r=', FRange);
end;

function TCabacDecoder.DecodeBinEP: Integer;
var
  r: Cardinal;
  mask: Integer;
begin
  if g_Trace <> 0 then
  begin
    Result := DecodeBinEPTraced;
    Exit;
  end;
  FLow := FLow + FLow;
  if (FLow and $FFFF) = 0 then Refill;
  r := Cardinal(FRange) shl 17;
  mask := -Ord(FLow >= r);
  FLow := FLow - (r and Cardinal(mask));
  Result := mask and 1;
end;

function TCabacDecoder.DecodeBinsEP(n: Integer): Integer;
var
  i: Integer;
  r: Cardinal;
  mask: Integer;
begin
  Result := 0;
  if g_Trace <> 0 then
  begin
    for i := 0 to n - 1 do
      Result := (Result shl 1) or DecodeBinEPTraced;
    Exit;
  end;
  for i := 0 to n - 1 do
  begin
    FLow := FLow + FLow;
    if (FLow and $FFFF) = 0 then Refill;
    r := Cardinal(FRange) shl 17;
    mask := -Ord(FLow >= r);
    FLow := FLow - (r and Cardinal(mask));
    Result := (Result shl 1) or (mask and 1);
  end;
end;

function TCabacDecoder.DecodeBinTrm: Integer;
begin
  if TraceBins then
  begin
    WriteLn('DT r=', FRange, ' v=', FLow, ' pos=', FBytePos, ' size=', FSize);
    Flush(Output);
  end;
  FRange := FRange - 2;
  if Int64(FLow) >= (Int64(FRange) shl 17) then
  begin
    Result := 1;
    Exit;
  end;
  if FRange < $100 then
  begin
    FRange := FRange shl 1;
    FLow := FLow + FLow;
    if (FLow and $FFFF) = 0 then Refill;
  end;
  Result := 0;
end;

initialization
  if GetEnvironmentVariable('H265_BINLOG') <> '' then
    g_Trace := 1
  else
    g_Trace := 0;

end.
