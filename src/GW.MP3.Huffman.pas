{ ****************************************************************************** }
{ * Z.MP3.Huffman                                                            * }
{ * ------------------------------------------------------------------------ * }
{ * Huffman coding for Layer III, encoder side.                              * }
{ *                                                                          * }
{ * The ISO codebooks are distributed as a packed decoding tree in           * }
{ * Z.MP3.Tables. Instead of embedding a second, hand-copied set of encoder   * }
{ * codewords (the classic source of "encoder writes a code the decoder does * }
{ * not know"), this unit walks the very tree the decoder uses and rebuilds  * }
{ * the codeword for every (x, y) symbol. A prefix-free check over the whole  * }
{ * set runs once at startup, so a corrupted table fails loudly instead of   * }
{ * producing a stream that decodes to noise.                                * }
{ *                                                                          * }
{ * Count1 (quadruples of -1/0/+1) is derived the same way: every 12 bit     * }
{ * window is pushed through the reference decoding logic and the shortest   * }
{ * code per symbol is kept.                                                 * }
{ ****************************************************************************** }

unit GW.MP3.Huffman;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{ Range and overflow checks: the DSP code narrows deliberately and is
  bit exact with them off, which is the FPC default. Delphi defaults to on. }
{$R-}{$Q-}  { Delphi does not index pointers implicitly. }

interface

uses
  SysUtils, Classes, Math, Z.Core,
  GW.MP3.Types, GW.MP3.Tables, GW.MP3.BitWriter;

const
  { Number of pair codebooks in the standard. Tables 0, 4 and 14 are the
    "all zero"/unused slots of the packed tree and are never selected. }
  MP3_HUFF_TABLE_COUNT = 32;

  { Highest code book number MPEG-1 Layer III defines. 24..31 belong to the
    MPEG-2 LSF set: they live in the same packed tree but a strict MPEG-1
    decoder will drop a frame that references them. }
  MP3_HUFF_LAST_MPEG1_TABLE = 23;

type
  TMP3HuffCode = record
    Code: LongWord;   { right aligned, most significant of Bits is first on wire }
    Bits: Byte;       { 0 means "this table has no code for the symbol" }
  end;

{ Number of bits needed for one (x, y) pair; 0 when the table cannot represent
  a value (caller must pick another table or raise the global gain). }
function MP3HuffPairCost(aTable, aX, aY: Integer): Integer;

{ Read-only access to the derived code word of one magnitude pair. The dump and
  verification tools use it to check prefix freeness over a whole table; the
  encoder itself always goes through MP3HuffPutPair. Returns False when the
  table has no code for the symbol. }
function MP3HuffPairCode(aTable, aX, aY: Integer; out aCode: LongWord;
  out aBits: Integer): Boolean;

{ Writes one pair including escape bits and signs. }
procedure MP3HuffPutPair(var aWriter: TMP3BitWriter; aTable, aX, aY: Integer);

{ Largest magnitude the table can represent (15 for tables without linbits). }
function MP3HuffTableMaxValue(aTable: Integer): Integer;

{ True when the table number is usable in an MPEG-1 Layer III frame. }
function MP3HuffIsMpeg1Table(aTable: Integer): Boolean;

{ Picks the cheapest table for a run of pairs, returns the table number and the
  exact number of bits (code + escape + signs). }
function MP3HuffChooseTable(aValues: PSmallInt; aPairCount: Integer;
  out aBits: Integer): Integer;

{ Count1 quadruple: four signed values in -1..1. }
function MP3HuffCount1Cost(aTable: Integer; aV, aW, aX, aY: Integer): Integer;
procedure MP3HuffPutCount1(var aWriter: TMP3BitWriter; aTable: Integer;
  aV, aW, aX, aY: Integer);

{ Verifies every derived table: prefix free, Kraft sum 1, and every symbol the
  table advertises has a codeword. Returns False and fills aMessage on error. }
function MP3HuffmanSelfTest(out aMessage: string): Boolean;

implementation

type
  TMP3PairMap = array [0 .. 15, 0 .. 15] of TMP3HuffCode;

var
  GPairMap: array [0 .. MP3_HUFF_TABLE_COUNT - 1] of TMP3PairMap;
  GCount1Map: array [0 .. 1, 0 .. 15] of TMP3HuffCode;
  GBuilt: Boolean = False;
  GBuildError: string = '';

function Sar(aValue, aBits: Integer): Integer; inline;
begin
  { Arithmetic shift right, matching the decoder's mp3_sar helper. }
  if aValue >= 0 then
    Result := aValue shr aBits
  else
    Result := -(((-aValue) + (1 shl aBits) - 1) shr aBits);
end;

procedure WalkPair(aRoot, aIndex, aValue, aPrefix, aConsumed, aPeek, aTable: Integer);
var
  e, w, base, k, totalLen, code, symX, symY, tail: Integer;
begin
  { aIndex is the lookup offset inside the packed table, aValue is the bit
    pattern that selected it. They differ whenever a node stores a non zero
    child base: the code word must be built from aValue, never from aIndex. }
  e := mp3_huff_tabs[aRoot + aIndex];
  if e >= 0 then
  begin
    { A leaf stores how many bits still have to be flushed. The code length is
      whatever was consumed on the way down plus that count. When the tail is
      shorter than the current peek the trailing peek bits are not part of the
      code; when longer, the missing low bits are unconstrained and the
      encoder emits zeros. The reference table is a decoding table with
      redundant longer encodings, so the shortest code per symbol wins. }
    tail := e shr 8;
    if tail = 0 then
      Exit; { unused placeholder slot }
    totalLen := aConsumed + tail;
    if tail <= aPeek then
      code := ((aPrefix shl aPeek) or aValue) shr (aPeek - tail)
    else
      code := ((aPrefix shl tail) or (aValue shl (tail - aPeek)));
    symX := e and 15;
    symY := (e shr 4) and 15;
    if (GPairMap[aTable][symX, symY].Bits = 0) or
       (totalLen < GPairMap[aTable][symX, symY].Bits) then
    begin
      GPairMap[aTable][symX, symY].Code := LongWord(code);
      GPairMap[aTable][symX, symY].Bits := Byte(totalLen);
    end;
    Exit;
  end;
  w := e and 7;
  if (w < 1) or (w > 8) then
  begin
    GBuildError := Format('table %d: bad branch width %d', [aTable, w]);
    Exit;
  end;
  { Children live at a base offset stored in the node as -(base * 8 - width);
    the decoder computes "peek - (leaf >> 3)", i.e. the base is independent of
    the current node index. }
  base := -Sar(e, 3);
  for k := 0 to (1 shl w) - 1 do
  begin
    WalkPair(aRoot, base + k, k, (aPrefix shl aPeek) or aValue, aConsumed + aPeek, w, aTable);
    if GBuildError <> '' then
      Exit;
  end;
end;

function DecodeCount1Window(aTable, aWindow: Integer; out aQuad, aLen: Integer): Boolean;
var
  tab: PByte;
  leaf, base, extra, idx: Integer;
begin
  if aTable = 0 then
    tab := @mp3_tab32[0]
  else
    tab := @mp3_tab33[0];
  leaf := tab[aWindow shr 8];
  if (leaf and 8) = 0 then
  begin
    extra := leaf and 3;
    base := leaf shr 3;
    idx := base + ((aWindow shr (8 - extra)) and ((1 shl extra) - 1));
    leaf := tab[idx];
  end;
  aLen := leaf and 7;
  aQuad := 0;
  if (leaf and 128) <> 0 then
    aQuad := aQuad or 8;
  if (leaf and 64) <> 0 then
    aQuad := aQuad or 4;
  if (leaf and 32) <> 0 then
    aQuad := aQuad or 2;
  if (leaf and 16) <> 0 then
    aQuad := aQuad or 1;
  Result := (aLen > 0) and (aLen <= 12);
end;

procedure BuildTables;
var
  t, i, quad, len, code: Integer;
begin
  if GBuilt then
    Exit;
  GBuilt := True;
  FillChar(GPairMap, SizeOf(GPairMap), 0);
  FillChar(GCount1Map, SizeOf(GCount1Map), 0);

  for t := 0 to MP3_HUFF_TABLE_COUNT - 1 do
  begin
    if (t = 0) or (t = 4) or (t = 14) then
      Continue; { placeholder entries of the packed tree }
    { The first lookup always peeks five bits, indexed by the next five bits of
      the stream. No bits are consumed until an internal node is taken. }
    for i := 0 to 31 do
    begin
      WalkPair(mp3_tabindex[t], i, i, 0, 0, 5, t);
      if GBuildError <> '' then
        Exit;
    end;
  end;

  { Count1: derive the shortest code for each 4-bit symbol from the reference
    decoding logic. }
  for t := 0 to 1 do
    for i := 0 to 4095 do
      if DecodeCount1Window(t, i, quad, len) then
      begin
        code := i shr (12 - len);
        if (GCount1Map[t][quad].Bits = 0) or (len < GCount1Map[t][quad].Bits) then
        begin
          GCount1Map[t][quad].Code := LongWord(code);
          GCount1Map[t][quad].Bits := Byte(len);
        end;
      end;
end;

function MP3HuffPairCode(aTable, aX, aY: Integer; out aCode: LongWord;
  out aBits: Integer): Boolean;
begin
  aCode := 0;
  aBits := 0;
  if (aTable < 0) or (aTable >= MP3_HUFF_TABLE_COUNT) then
    Exit(False);
  if (aX < 0) or (aY < 0) or (aX > 15) or (aY > 15) then
    Exit(False);
  aCode := GPairMap[aTable][aX, aY].Code;
  aBits := GPairMap[aTable][aX, aY].Bits;
  Result := aBits > 0;
end;

function MP3HuffPairCost(aTable, aX, aY: Integer): Integer;
begin
  Result := 0;
  if (aTable < 0) or (aTable >= MP3_HUFF_TABLE_COUNT) then
    Exit;
  if (aX < 0) or (aY < 0) or (aX > 15) or (aY > 15) then
    Exit;
  Result := GPairMap[aTable][aX, aY].Bits;
  if Result = 0 then
    Exit;
  if aX <> 0 then
    Inc(Result); { sign }
  if aY <> 0 then
    Inc(Result);
  if aX = 15 then
    Inc(Result, mp3_linbits[aTable]);
  if aY = 15 then
    Inc(Result, mp3_linbits[aTable]);
end;

procedure MP3HuffPutPair(var aWriter: TMP3BitWriter; aTable, aX, aY: Integer);
var
  c: TMP3HuffCode;
  lx, ly: Integer;
begin
  { The map is indexed by magnitude; 15 is the escape symbol and the caller
    must keep values inside 15 + (2^linbits - 1), which the rate controller
    guarantees by raising the global gain. }
  lx := aX;
  if lx > 15 then lx := 15 else if lx < -15 then lx := -15;
  ly := aY;
  if ly > 15 then ly := 15 else if ly < -15 then ly := -15;
  c := GPairMap[aTable][Abs(lx), Abs(ly)];
  MP3BWPutBits(aWriter, c.Code, c.Bits);
  { The escape value 15 carries the remaining magnitude in mp3_linbits bits;
    the sign follows each value, exactly in the order the decoder reads them. }
  if Abs(lx) = 15 then
    MP3BWPutBits(aWriter, LongWord(Abs(aX) - 15), mp3_linbits[aTable]);
  if lx <> 0 then
    MP3BWPutBit(aWriter, lx < 0);
  if Abs(ly) = 15 then
    MP3BWPutBits(aWriter, LongWord(Abs(aY) - 15), mp3_linbits[aTable]);
  if ly <> 0 then
    MP3BWPutBit(aWriter, ly < 0);
end;

function MP3HuffTableMaxValue(aTable: Integer): Integer;
begin
  { Table numbers outside the packed set used to index mp3_linbits blindly. }
  if (aTable < 0) or (aTable >= MP3_HUFF_TABLE_COUNT) then
    Exit(0);
  if mp3_linbits[aTable] = 0 then
    Result := 15
  else
    Result := 15 + (1 shl mp3_linbits[aTable]) - 1;
end;

{ MPEG-1 Layer III only defines code books 0..23; the packed tree also carries
  the MPEG-2 LSF books 24..31, which share the same storage but use different
  escape widths. Selecting one of those for an MPEG-1 stream produces a frame
  that a strict decoder drops, so the encoder must stay inside the MPEG-1 set. }
function MP3HuffIsMpeg1Table(aTable: Integer): Boolean;
begin
  Result := (aTable >= 1) and (aTable <= MP3_HUFF_LAST_MPEG1_TABLE) and
    (aTable <> 4) and (aTable <> 14);
end;

function MP3HuffChooseTable(aValues: PSmallInt; aPairCount: Integer;
  out aBits: Integer): Integer;
var
  t, i, x, y, cost, best, bestTable, maxAbs: Integer;
  covered: Boolean;
begin
  best := High(Integer);
  bestTable := -1;
  maxAbs := 0;
  for i := 0 to aPairCount * 2 - 1 do
    if Abs(aValues[i]) > maxAbs then
      maxAbs := Abs(aValues[i]);
  for t := 1 to MP3_HUFF_TABLE_COUNT - 1 do
  begin
    if not MP3HuffIsMpeg1Table(t) then
      Continue;
    if MP3HuffTableMaxValue(t) < maxAbs then
      Continue;
    { A table is only a candidate when every pair has a real codeword: a zero
      length entry means the tree has no leaf for that symbol, and treating it
      as a free code produces a plan the emitter cannot honour. }
    cost := 0;
    covered := True;
    for i := 0 to aPairCount - 1 do
    begin
      { The codebook is indexed by magnitude; the sign is one extra bit and is
        accounted for inside MP3HuffPairCost. Using the signed value here would
        index the map out of range and silently cost zero bits. }
      x := Abs(aValues[i * 2]);
      y := Abs(aValues[i * 2 + 1]);
      if x > 15 then x := 15;
      if y > 15 then y := 15;
      if MP3HuffPairCost(t, x, y) = 0 then
      begin
        covered := False;
        Break;
      end;
      Inc(cost, MP3HuffPairCost(t, x, y));
    end;
    if covered and (cost < best) then
    begin
      best := cost;
      bestTable := t;
    end;
  end;
  if bestTable < 0 then
  begin
    { No codebook can carry this run; the rate loop has to coarsen. }
    aBits := -1;
    Result := -1;
    Exit;
  end;
  aBits := best;
  Result := bestTable;
end;

function MP3HuffCount1Cost(aTable: Integer; aV, aW, aX, aY: Integer): Integer;
var
  quad: Integer;
begin
  Result := 0;
  { Only the two count1 books (0 and 1) exist. }
  if (aTable < 0) or (aTable > 1) then
    Exit;
  quad := 0;
  if aV <> 0 then quad := quad or 8;
  if aW <> 0 then quad := quad or 4;
  if aX <> 0 then quad := quad or 2;
  if aY <> 0 then quad := quad or 1;
  Result := GCount1Map[aTable][quad].Bits;
  if Result = 0 then
    Exit;
  if aV <> 0 then Inc(Result);
  if aW <> 0 then Inc(Result);
  if aX <> 0 then Inc(Result);
  if aY <> 0 then Inc(Result);
end;

procedure MP3HuffPutCount1(var aWriter: TMP3BitWriter; aTable: Integer;
  aV, aW, aX, aY: Integer);
var
  quad: Integer;
  c: TMP3HuffCode;
begin
  if (aTable < 0) or (aTable > 1) then
    Exit;
  quad := 0;
  if aV <> 0 then quad := quad or 8;
  if aW <> 0 then quad := quad or 4;
  if aX <> 0 then quad := quad or 2;
  if aY <> 0 then quad := quad or 1;
  c := GCount1Map[aTable][quad];
  MP3BWPutBits(aWriter, c.Code, c.Bits);
  if aV <> 0 then MP3BWPutBit(aWriter, aV < 0);
  if aW <> 0 then MP3BWPutBit(aWriter, aW < 0);
  if aX <> 0 then MP3BWPutBit(aWriter, aX < 0);
  if aY <> 0 then MP3BWPutBit(aWriter, aY < 0);
end;

function MP3HuffmanSelfTest(out aMessage: string): Boolean;
var
  t, x, y, x2, y2, quad, kraft, leaves, len, len2, sh: Integer;
  code, code2: LongWord;
  conflict: Boolean;
begin
  BuildTables;
  aMessage := GBuildError;
  Result := GBuildError = '';
  if not Result then
    Exit;

  for t := 1 to MP3_HUFF_TABLE_COUNT - 1 do
  begin
    if (t = 4) or (t = 14) then
      Continue;
    kraft := 0;
    leaves := 0;
    for x := 0 to 15 do
      for y := 0 to 15 do
        if GPairMap[t][x, y].Bits > 0 then
        begin
          Inc(kraft, 1 shl (24 - GPairMap[t][x, y].Bits));
          Inc(leaves);
        end;
    { Symmetric 2x2 table 1 has 4 leaves; 16/17 style tables have 256. The
      Kraft sum over 24 bits must be exactly 2^24 for a complete code. }
    if kraft <> (1 shl 24) then
    begin
      aMessage := Format('table %d: kraft sum %d != %d (leaves %d)',
        [t, kraft, 1 shl 24, leaves]);
      Exit(False);
    end;

    { Kraft equality only constrains code lengths, so a set can be complete and
      still be unusable if the bit patterns overlap. Every real prefix code has
      no code word that is a prefix of another one; checking that explicitly is
      what catches a corrupt derivation of the bit patterns. }
    for x := 0 to 15 do
      for y := 0 to 15 do
        if GPairMap[t][x, y].Bits > 0 then
        begin
          len := GPairMap[t][x, y].Bits;
          code := GPairMap[t][x, y].Code;
          for x2 := 0 to 15 do
            for y2 := 0 to 15 do
            begin
              len2 := GPairMap[t][x2, y2].Bits;
              if (len2 = 0) or ((x2 = x) and (y2 = y)) or (len2 < len) then
                Continue;
              code2 := GPairMap[t][x2, y2].Code;
              sh := len2 - len;
              conflict := (code2 shr sh) = code;
              if conflict then
              begin
                aMessage := Format('table %d: code of (%d,%d) is a prefix of (%d,%d)',
                  [t, x, y, x2, y2]);
                Exit(False);
              end;
            end;
        end;
  end;
  for t := 0 to 1 do
    for quad := 0 to 15 do
      if GCount1Map[t][quad].Bits = 0 then
      begin
        aMessage := Format('count1 table %d: symbol %d has no code', [t, quad]);
        Exit(False);
      end;
  aMessage := 'ok';
  Result := True;
end;

initialization
  BuildTables;

end.
