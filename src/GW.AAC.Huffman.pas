{ ****************************************************************************** }
{ * Z.AAC.Huffman                                                            * }
{ * ------------------------------------------------------------------------ * }
{ * Huffman decoding for AAC-LC (ISO/IEC 14496-3 tables 4.50 / 4.47).        * }
{ *                                                                          * }
{ * Decoding uses full prefix lookup tables built once from the code/length  * }
{ * arrays in Z.AAC.Tables.inc. Because the largest spectral codebook uses   * }
{ * 16 bits and the scalefactor codebook 19 bits, a single table lookup per  * }
{ * decoded symbol is possible and malformed codes are detected instantly.   * }
{ *                                                                          * }
{ * The encoder uses the same code/length arrays in reverse.                 * }
{ ****************************************************************************** }

unit GW.AAC.Huffman;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{$R-}{$Q-}

interface

uses
  SysUtils, Z.Core, GW.AAC.Types, GW.AAC.Tables, GW.AAC.BitIO;

{ Builds the lookup tables. Called automatically at unit initialization;
  exported for explicit re-initialization in tests. }
procedure AACHuffmanInit;

{ Decode one scalefactor delta (-60..+60). aValid is False for an invalid
  codeword or bitstream overrun. }
function AACDecodeScalefactorDelta(var aBR: TAACBitReader; out aValid: Boolean): Integer;

{ Decode exactly aValueCount quantized spectral values for codebook
  aCodebook (1..11) into aOut. aValueCount must be a multiple of the
  codebook dimension (4 for books 1..4, 2 for books 5..11). Includes sign
  bits and codebook 11 escape sequences. Returns False on invalid code,
  escape overflow, out-of-range magnitude or bitstream overrun. }
function AACDecodeSpectralCodebook(var aBR: TAACBitReader; aCodebook,
  aValueCount: Integer; aOut: PSmallInt): Boolean;

{ Encoder helper: fetch code and bit length for a symbol index. }
procedure AACGetHuffmanCode(aCodebook, aSymbol: Integer;
  out aCode: Cardinal; out aBits: Integer);
procedure AACGetScalefactorCode(aDelta: Integer;
  out aCode: Cardinal; out aBits: Integer);

implementation

var
  GHuffReady: Boolean = False;
  GSpectTable: array of SmallInt;
  GSpectTableOffset: array [0 .. 10] of Integer;
  GSpectMaxBits: array [0 .. 10] of Integer;
  GSfTable: array [0 .. 524287] of SmallInt;

procedure AACHuffmanInit;
var
  b, tbSize, sym, code, bits, shift, count, k, base, off: Integer;
  total: Integer;
begin
  if GHuffReady then
    Exit;
  total := 0;
  for b := 0 to 10 do
  begin
    GSpectMaxBits[b] := AAC_HUFF_BOOK_MAXBITS[b];
    GSpectTableOffset[b] := total;
    tbSize := 1 shl GSpectMaxBits[b];
    Inc(total, tbSize);
  end;
  SetLength(GSpectTable, total);
  FillChar(GSpectTable[0], total * SizeOf(SmallInt), $FF);
  for b := 0 to 10 do
  begin
    off := AAC_HUFF_BOOK_OFFSET[b];
    tbSize := 1 shl GSpectMaxBits[b];
    for sym := 0 to AAC_HUFF_BOOK_SIZE[b] - 1 do
    begin
      code := Integer(AAC_HUFF_FLAT_CODE[off + sym]);
      bits := Integer(AAC_HUFF_FLAT_BITS[off + sym]);
      if (bits <= 0) or (bits > GSpectMaxBits[b]) then
        Continue;
      shift := GSpectMaxBits[b] - bits;
      base := code shl shift;
      count := 1 shl shift;
      for k := 0 to count - 1 do
        GSpectTable[GSpectTableOffset[b] + base + k] := SmallInt(sym);
    end;
  end;
  FillChar(GSfTable[0], SizeOf(GSfTable), $FF);
  for sym := 0 to 120 do
  begin
    code := Integer(AAC_SF_HUFF_CODE[sym]);
    bits := Integer(AAC_SF_HUFF_BITS[sym]);
    if (bits <= 0) or (bits > 19) then
      Continue;
    shift := 19 - bits;
    base := code shl shift;
    count := 1 shl shift;
    for k := 0 to count - 1 do
      GSfTable[base + k] := SmallInt(sym);
  end;
  GHuffReady := True;
end;

function AACDecodeScalefactorDelta(var aBR: TAACBitReader; out aValid: Boolean): Integer;
var
  peek: Cardinal;
  s: SmallInt;
begin
  peek := aBR.PeekBits(19);
  s := GSfTable[Integer(peek)];
  if s < 0 then
  begin
    aValid := False;
    Result := 0;
    Exit;
  end;
  aBR.SkipBits(Integer(AAC_SF_HUFF_BITS[Integer(s)]));
  aValid := not aBR.Overrun;
  Result := Integer(s) - 60;
end;

function AACDecodeSpectralCodebook(var aBR: TAACBitReader; aCodebook,
  aValueCount: Integer; aOut: PSmallInt): Boolean;
var
  bookIdx, off, maxBits, dim, remaining, sym, i, j: Integer;
  peek: Cardinal;
  s: SmallInt;
  d0, d1, d2, d3, nnz, signBits, k: Integer;
  v: array [0 .. 3] of Integer;
  mag, nbits, val: Integer;
  sign: Integer;
begin
  Result := False;
  if (aCodebook < 1) or (aCodebook > 11) or (aValueCount < 0) then
    Exit;
  if aValueCount = 0 then
  begin
    Result := True;
    Exit;
  end;
  bookIdx := aCodebook - 1;
  off := AAC_HUFF_BOOK_OFFSET[bookIdx];
  maxBits := GSpectMaxBits[bookIdx];
  if bookIdx < 4 then
    dim := 4
  else
    dim := 2;
  if (aValueCount mod dim) <> 0 then
    Exit;
  remaining := 0;
  while remaining < aValueCount do
  begin
    { Lookup one Huffman symbol. }
    peek := aBR.PeekBits(maxBits);
    s := GSpectTable[GSpectTableOffset[bookIdx] + Integer(peek)];
    if s < 0 then
      Exit;
    aBR.SkipBits(Integer(AAC_HUFF_FLAT_BITS[off + Integer(s)]));
    if aBR.Overrun then
      Exit;
    sym := Integer(s);
    case bookIdx of
      0, 1:
        begin
          { Books 1/2: four signed values in (-1,0,1), base-3 digits. }
          d0 := sym div 27;
          sym := sym - d0 * 27;
          d1 := sym div 9;
          sym := sym - d1 * 9;
          d2 := sym div 3;
          d3 := sym - d2 * 3;
          aOut[remaining + 0] := SmallInt(d0 - 1);
          aOut[remaining + 1] := SmallInt(d1 - 1);
          aOut[remaining + 2] := SmallInt(d2 - 1);
          aOut[remaining + 3] := SmallInt(d3 - 1);
        end;
      2, 3:
        begin
          { Books 3/4: four magnitudes in (0,1,2) plus sign bits. }
          d0 := sym div 27;
          sym := sym - d0 * 27;
          d1 := sym div 9;
          sym := sym - d1 * 9;
          d2 := sym div 3;
          d3 := sym - d2 * 3;
          v[0] := d0; v[1] := d1; v[2] := d2; v[3] := d3;
          nnz := 0;
          for i := 0 to 3 do
            if v[i] <> 0 then
              Inc(nnz);
          signBits := Integer(aBR.ReadBits(nnz));
          if aBR.Overrun then
            Exit;
          k := 0;
          for i := 0 to 3 do
          begin
            if v[i] <> 0 then
            begin
              sign := (signBits shr (nnz - 1 - k)) and 1;
              Inc(k);
              if sign <> 0 then
                v[i] := -v[i];
            end;
            aOut[remaining + i] := SmallInt(v[i]);
          end;
        end;
      4, 5:
        begin
          { Books 5/6: two signed values in (-4..4), first is high digit. }
          d0 := sym div 9;
          d1 := sym - d0 * 9;
          aOut[remaining + 0] := SmallInt(d0 - 4);
          aOut[remaining + 1] := SmallInt(d1 - 4);
        end;
      6, 7:
        begin
          { Books 7/8: two magnitudes in (0..7) plus sign bits. }
          v[0] := sym div 8;
          v[1] := sym - v[0] * 8;
          nnz := 0;
          if v[0] <> 0 then Inc(nnz);
          if v[1] <> 0 then Inc(nnz);
          signBits := Integer(aBR.ReadBits(nnz));
          if aBR.Overrun then
            Exit;
          k := 0;
          for i := 0 to 1 do
          begin
            if v[i] <> 0 then
            begin
              sign := (signBits shr (nnz - 1 - k)) and 1;
              Inc(k);
              if sign <> 0 then
                v[i] := -v[i];
            end;
            aOut[remaining + i] := SmallInt(v[i]);
          end;
        end;
      8, 9:
        begin
          { Books 9/10: two unsigned magnitudes 0..12 plus sign bits. }
          v[0] := sym div 13;
          v[1] := sym - v[0] * 13;
          nnz := 0;
          if v[0] <> 0 then Inc(nnz);
          if v[1] <> 0 then Inc(nnz);
          signBits := Integer(aBR.ReadBits(nnz));
          if aBR.Overrun then
            Exit;
          k := 0;
          for i := 0 to 1 do
          begin
            if v[i] <> 0 then
            begin
              sign := (signBits shr (nnz - 1 - k)) and 1;
              Inc(k);
              if sign <> 0 then
                v[i] := -v[i];
            end;
            aOut[remaining + i] := SmallInt(v[i]);
          end;
        end;
      else
        begin
          { Book 11: two unsigned magnitudes 0..16 with escape, then signs.
            Sign bits precede the escape sequences, matching the reference
            decoder and ISO table 4.50. }
          v[0] := sym div 17;
          v[1] := sym - v[0] * 17;
          nnz := 0;
          if v[0] <> 0 then Inc(nnz);
          if v[1] <> 0 then Inc(nnz);
          signBits := Integer(aBR.ReadBits(nnz));
          if aBR.Overrun then
            Exit;
          k := 0;
          for i := 0 to 1 do
          begin
            mag := v[i];
            if mag = 16 then
            begin
              { Escape: unary count of leading ones k, then k+4 bits. }
              mag := 0;
              while aBR.ReadBit = 1 do
              begin
                Inc(mag);
                if (mag > 8) or aBR.Overrun then
                  Exit;
              end;
              if aBR.Overrun then
                Exit;
              nbits := mag + 4;
              val := (1 shl nbits) or Integer(aBR.ReadBits(nbits));
              if aBR.Overrun or (val > AAC_MAX_QUANT) then
                Exit;
              mag := val;
            end;
            if mag <> 0 then
            begin
              sign := (signBits shr (nnz - 1 - k)) and 1;
              Inc(k);
              if sign <> 0 then
                mag := -mag;
            end;
            aOut[remaining + i] := SmallInt(mag);
          end;
        end;
    end;
    Inc(remaining, dim);
  end;
  Result := True;
end;

procedure AACGetHuffmanCode(aCodebook, aSymbol: Integer;
  out aCode: Cardinal; out aBits: Integer);
var
  idx: Integer;
begin
  aCode := 0;
  aBits := 0;
  if (aCodebook < 1) or (aCodebook > 11) then
    Exit;
  idx := AAC_HUFF_BOOK_OFFSET[aCodebook - 1] + aSymbol;
  if (aSymbol < 0) or (aSymbol >= AAC_HUFF_BOOK_SIZE[aCodebook - 1]) then
    Exit;
  aCode := AAC_HUFF_FLAT_CODE[idx];
  aBits := Integer(AAC_HUFF_FLAT_BITS[idx]);
end;

procedure AACGetScalefactorCode(aDelta: Integer;
  out aCode: Cardinal; out aBits: Integer);
var
  sym: Integer;
begin
  sym := aDelta + 60;
  if (sym < 0) or (sym > 120) then
  begin
    aCode := 0;
    aBits := 0;
    Exit;
  end;
  aCode := AAC_SF_HUFF_CODE[sym];
  aBits := Integer(AAC_SF_HUFF_BITS[sym]);
end;

initialization
  AACHuffmanInit;

end.
