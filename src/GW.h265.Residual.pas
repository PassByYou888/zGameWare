unit GW.h265.Residual;
{ H.265/HEVC residual coefficient CABAC syntax coding and parsing (diagonal scan, FFmpeg-compatible semantics) }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Z.Core, GW.h265.Types, GW.h265.Tables, GW.h265.CABAC;

procedure EncodeCoeffs(enc: TCabacEncoder; var ctx: TH265Contexts;
  coeffs: PInt16; log2Size, cIdx: Integer);
function DecodeCoeffs(dec: TCabacDecoder; var ctx: TH265Contexts;
  coeffs: PInt16; log2Size, cIdx: Integer): Boolean;

implementation

type
  TCgMap = array[0..7, 0..7] of Boolean;

var
  { Diagnostic switches cached once at startup. Querying the environment per
    block was a measurable slowdown under FPC, where GetEnvironmentVariable
    scans the whole environment block on every call. }
  g_DiagDump, g_DiagBinLog: Boolean;

function CoeffAt(coeffs: PInt16; si: TScanInfo; pos: Integer): Int16; inline;
begin
  Result := coeffs[si.Y[pos] * si.Size + si.X[pos]];
end;

procedure PutCoeff(coeffs: PInt16; si: TScanInfo; pos: Integer; v: Int16); inline;
begin
  coeffs[si.Y[pos] * si.Size + si.X[pos]] := v;
end;

{ Index of the per-position context inside a coding group. The reference
  decoder looks the table up with the coordinates of the coefficient inside
  the 4x4 group, not with its scan position, so the same index is computed
  here (y_c << 2) + x_c on top of the sub table chosen by the neighbour flags. }
function SigCtxIndex(si: TScanInfo; cgBase, n, mapBase: Integer): Integer; inline;
var
  p: Integer;
begin
  p := cgBase + n;
  Result := mapBase + ((si.Y[p] and 3) shl 2) + (si.X[p] and 3);
end;

procedure LastPosCtx(log2Size, cIdx: Integer; out off, shift: Integer);
begin
  if cIdx = 0 then
  begin
    off := 3 * (log2Size - 2) + ((log2Size - 1) shr 2);
    shift := (log2Size + 1) shr 2;
  end
  else
  begin
    off := 15;
    shift := log2Size - 2;
  end;
end;

procedure PrefixRange(p: Integer; out base, sz: Integer);
begin
  if p <= 3 then
  begin
    base := p;
    sz := 1;
  end
  else
  begin
    base := (1 shl ((p shr 1) - 1)) * (2 + (p and 1));
    sz := 1 shl ((p shr 1) - 1);
  end;
end;

function LastPosPrefix(x, maxp: Integer): Integer;
var
  p, base, sz: Integer;
begin
  for p := 0 to maxp do
  begin
    PrefixRange(p, base, sz);
    if (x >= base) and (x < base + sz) then
    begin
      Result := p;
      Exit;
    end;
  end;
  Result := maxp;
end;

procedure EncodeLastPos(enc: TCabacEncoder; var ctx: TH265Contexts;
  x, y, log2Size, cIdx: Integer);
var
  maxp, off, shift, px, py, i, base, sz, sufLen: Integer;
begin
  maxp := (log2Size shl 1) - 1;
  LastPosCtx(log2Size, cIdx, off, shift);

  px := LastPosPrefix(x, maxp);
  py := LastPosPrefix(y, maxp);

  { The two prefixes are coded back to back and only then the two suffixes.
    That is the element order of the syntax table; writing a suffix right after
    its own prefix desynchronises the arithmetic coder for the whole slice. }
  for i := 0 to px - 1 do
    enc.EncodeBin(ctx[LAST_X_OFS + (i shr shift) + off], 1);
  if px < maxp then
    enc.EncodeBin(ctx[LAST_X_OFS + (px shr shift) + off], 0);

  for i := 0 to py - 1 do
    enc.EncodeBin(ctx[LAST_Y_OFS + (i shr shift) + off], 1);
  if py < maxp then
    enc.EncodeBin(ctx[LAST_Y_OFS + (py shr shift) + off], 0);

  if px > 3 then
  begin
    PrefixRange(px, base, sz);
    sufLen := (px shr 1) - 1;
    enc.EncodeBinsEP(x - base, sufLen);
  end;
  if py > 3 then
  begin
    PrefixRange(py, base, sz);
    sufLen := (py shr 1) - 1;
    enc.EncodeBinsEP(y - base, sufLen);
  end;
end;

procedure DecodeLastPos(dec: TCabacDecoder; var ctx: TH265Contexts;
  log2Size, cIdx: Integer; out x, y: Integer);
var
  maxp, off, shift, i, length, suffix, px, py: Integer;
begin
  maxp := (log2Size shl 1) - 1;
  LastPosCtx(log2Size, cIdx, off, shift);

  { Same element order as the encoder: x prefix, y prefix, x suffix, y suffix. }
  px := 0;
  while (px < maxp) and (dec.DecodeBin(ctx[LAST_X_OFS + (px shr shift) + off]) <> 0) do
    Inc(px);

  py := 0;
  while (py < maxp) and (dec.DecodeBin(ctx[LAST_Y_OFS + (py shr shift) + off]) <> 0) do
    Inc(py);

  x := px;
  if px > 3 then
  begin
    length := (px shr 1) - 1;
    suffix := dec.DecodeBinsEP(length);
    x := (1 shl ((px shr 1) - 1)) * (2 + (px and 1)) + suffix;
  end;

  y := py;
  if py > 3 then
  begin
    length := (py shr 1) - 1;
    suffix := dec.DecodeBinsEP(length);
    y := (1 shl ((py shr 1) - 1)) * (2 + (py and 1)) + suffix;
  end;
end;

function RemBase(p, rice: Integer): Integer; inline;
begin
  Result := ((1 shl (p - 3)) + 2) shl rice;
end;

procedure EncodeRemaining(enc: TCabacEncoder; r, rice: Integer);
var
  prefix, p, suffix, bits, hi, lo, ones: Integer;
begin
  if r < 0 then r := 0;
  if r < (3 shl rice) then
  begin
    prefix := r shr rice;
    ones := prefix;
    while ones > 0 do
    begin
      enc.EncodeBinEP(1);
      Dec(ones);
    end;
    enc.EncodeBinEP(0);
    if rice > 0 then
      enc.EncodeBinsEP(r and ((1 shl rice) - 1), rice);
  end
  else
  begin
    p := 3;
    while (p < 31) and (r >= RemBase(p + 1, rice)) do Inc(p);
    suffix := r - RemBase(p, rice);
    bits := (p - 3) + rice;
    ones := p;
    while ones > 0 do
    begin
      enc.EncodeBinEP(1);
      Dec(ones);
    end;
    if p < 31 then enc.EncodeBinEP(0);
    if bits > 16 then
    begin
      hi := suffix shr (bits - 16);
      lo := suffix and ((1 shl (bits - 16)) - 1);
      enc.EncodeBinsEP(hi, 16);
      enc.EncodeBinsEP(lo, bits - 16);
    end
    else if bits > 0 then
      enc.EncodeBinsEP(suffix, bits);
  end;
end;

function DecodeRemaining(dec: TCabacDecoder; rice: Integer): Integer;
var
  prefix, suffix, i, pm3, k: Integer;
begin
  prefix := 0;
  while (prefix < 31) and (dec.DecodeBinEP <> 0) do
    Inc(prefix);
  if prefix < 3 then
  begin
    suffix := 0;
    for i := 0 to rice - 1 do
      suffix := (suffix shl 1) or dec.DecodeBinEP;
    Result := (prefix shl rice) + suffix;
  end
  else
  begin
    pm3 := prefix - 3;
    k := pm3 + rice;
    suffix := 0;
    if k > 16 then
    begin
      suffix := dec.DecodeBinsEP(16) shl (k - 16);
      suffix := suffix or dec.DecodeBinsEP(k - 16);
    end
    else if k > 0 then
      suffix := dec.DecodeBinsEP(k);
    Result := (((1 shl pm3) + 2) shl rice) + suffix;
  end;
end;

{ ================= Encoding ================= }

procedure EncodeCoeffs(enc: TCabacEncoder; var ctx: TH265Contexts;
  coeffs: PInt16; log2Size, cIdx: Integer);
var
  si: TScanInfo;
  n, lastPos, pos, lastX, lastY, numCoeff, numLastSubset: Integer;
  i, xcg, ycg, cgW, cgH, lastScanPos, nEnd, nn, m, p: Integer;
  ctxSet, g1ctx, rice, ctxCg, scfOff, mapBase, nbSig: Integer;
  posList: array[0..15] of Integer;
  levels: array[0..15] of Integer;
  gt1s: array[0..15] of Integer;
  cgMap: TCgMap;
  hasCoeff, sigFlag, sig0, gt1, gt2, firstGt1, base, needRem, hi: Integer;
begin
  si := GetScanInfo(log2Size);
  n := si.Size;
  lastPos := -1;
  for pos := n * n - 1 downto 0 do
    if CoeffAt(coeffs, si, pos) <> 0 then
    begin
      lastPos := pos;
      Break;
    end;
  if lastPos < 0 then Exit;

  { TEMP DIAGNOSTIC: dump the quantised coefficient map so it can be compared
    one to one with the map an external decoder reconstructs. }
  if g_DiagDump then
  begin
    Write(Format('ENCCOEF log2=%d nz:', [log2Size]));
    for pos := 0 to n * n - 1 do
      if CoeffAt(coeffs, si, pos) <> 0 then
        Write(Format(' %d,%d,%d', [si.X[pos], si.Y[pos], CoeffAt(coeffs, si, pos)]));
    WriteLn;
  end;

  lastX := si.X[lastPos];
  lastY := si.Y[lastPos];
  EncodeLastPos(enc, ctx, lastX, lastY, log2Size, cIdx);

  numCoeff := lastPos + 1;
  if g_DiagBinLog then
    WriteLn(Format('BLK log2=%d cIdx=%d last=%d,%d num=%d nsub=%d', [log2Size, cIdx, lastX, lastY, numCoeff, (numCoeff - 1) shr 4]));
  numLastSubset := (numCoeff - 1) shr 4;
  cgW := n div 4;
  cgH := cgW;
  FillChar(cgMap, SizeOf(cgMap), 0);
  g1ctx := 1;

  for i := numLastSubset downto 0 do
  begin
    xcg := si.CgX[i];
    ycg := si.CgY[i];

    if g_DiagBinLog then WriteLn(Format('CG i=%d nsub=%d cg=%d,%d', [i, numLastSubset, si.CgX[i], si.CgY[i]]));
    hasCoeff := 0;
    for p := i * 16 to i * 16 + 15 do
      if CoeffAt(coeffs, si, p) <> 0 then
      begin
        hasCoeff := 1;
        Break;
      end;

    if (i < numLastSubset) and (i > 0) then
    begin
      ctxCg := 0;
      if xcg < cgW - 1 then
        if cgMap[xcg + 1, ycg] then Inc(ctxCg);
      if ycg < cgH - 1 then
        if cgMap[xcg, ycg + 1] then Inc(ctxCg);
      if ctxCg > 1 then ctxCg := 1;
      if cIdx > 0 then Inc(ctxCg, 2);
      enc.EncodeBin(ctx[SIG_CG_OFS + ctxCg], hasCoeff);
      cgMap[xcg, ycg] := hasCoeff <> 0;
    end
    else
      cgMap[xcg, ycg] := True;

    { The DC sub-block always codes its significance flags: its group flag is
      inferred to one by the syntax and by the reference decoder, so an empty
      DC sub-block still emits fifteen zero flags plus the DC flag itself.
      Only the other empty sub-blocks skip the flag block entirely. }
    if (hasCoeff = 0) and (i > 0) then Continue;

    // ---- scf_offset ----
    scfOff := 0;
    if cIdx <> 0 then scfOff := 27;
    mapBase := 0;
    if log2Size > 2 then
    begin
      nbSig := 0;
      if xcg < cgW - 1 then
        if cgMap[xcg + 1, ycg] then Inc(nbSig);
      if ycg < cgH - 1 then
        if cgMap[xcg, ycg + 1] then Inc(nbSig, 2);
      mapBase := (nbSig + 1) * 16;
      if cIdx = 0 then
      begin
        if (xcg > 0) or (ycg > 0) then Inc(scfOff, 3);
        if log2Size = 3 then Inc(scfOff, 9)
        else Inc(scfOff, 21);
      end
      else
      begin
        if log2Size = 3 then Inc(scfOff, 9)
        else Inc(scfOff, 12);
      end;
    end;

    // ---- significant coefficient position and flags ----
    nEnd := 0;
    if i = numLastSubset then
    begin
      lastScanPos := numCoeff - (numLastSubset shl 4) - 1;
      posList[0] := lastScanPos;
      nEnd := 1;
      if lastScanPos >= 1 then
      begin
        for nn := lastScanPos - 1 downto 1 do
        begin
          sigFlag := 0;
          if CoeffAt(coeffs, si, i * 16 + nn) <> 0 then sigFlag := 1;
          if log2Size = 2 then
            enc.EncodeBin(ctx[SIG_OFS + scfOff + g_ctxIdxMap[1][SigCtxIndex(si, i * 16, nn, 0)]], sigFlag)
          else
            enc.EncodeBin(ctx[SIG_OFS + scfOff + g_ctxIdxMap[1][SigCtxIndex(si, i * 16, nn, mapBase)]], sigFlag);
          posList[nEnd] := nn;
          Inc(nEnd, sigFlag);
        end;
        { The sub-block that holds the DC coefficient codes it with the base
          offset pair (zero for luma, 27 for chroma). Any other sub-block - and
          the last sub-block is "other" whenever it is not the DC one - shifts
          the offset by two, because that coefficient is then signalled as a
          plain significant_coeff_flag inside an already non-zero group. Using
          the DC offset there sends the decoder to a context with a different
          state and the residual is lost from that coefficient on. }
        if i = 0 then
        begin
          scfOff := 0;
          if cIdx <> 0 then scfOff := 27;
        end
        else
          Inc(scfOff, 2);
        sig0 := 0;
        if CoeffAt(coeffs, si, i * 16) <> 0 then sig0 := 1;
        enc.EncodeBin(ctx[SIG_OFS + scfOff], sig0);
        if sig0 <> 0 then
        begin
          posList[nEnd] := 0; Inc(nEnd);
        end;
      end;
    end
    else
    begin
      for nn := 15 downto 1 do
      begin
        sigFlag := 0;
        if CoeffAt(coeffs, si, i * 16 + nn) <> 0 then sigFlag := 1;
        if log2Size = 2 then
          enc.EncodeBin(ctx[SIG_OFS + scfOff + g_ctxIdxMap[1][SigCtxIndex(si, i * 16, nn, 0)]], sigFlag)
        else
          enc.EncodeBin(ctx[SIG_OFS + scfOff + g_ctxIdxMap[1][SigCtxIndex(si, i * 16, nn, mapBase)]], sigFlag);
        posList[nEnd] := nn;
        Inc(nEnd, sigFlag);
      end;
      sig0 := 0;
      if CoeffAt(coeffs, si, i * 16) <> 0 then sig0 := 1;
      if i = 0 then
      begin
        scfOff := 0;
        if cIdx <> 0 then scfOff := 27;
        enc.EncodeBin(ctx[SIG_OFS + scfOff], sig0);
      end
      else if nEnd > 0 then
        enc.EncodeBin(ctx[SIG_OFS + 2 + scfOff], sig0)
      else
        sig0 := 1;   // implied non-zero, no flag is coded
      if sig0 <> 0 then
      begin
        posList[nEnd] := 0; Inc(nEnd);
      end;
    end;

    for m := 0 to nEnd - 1 do
      levels[m] := AbsI(CoeffAt(coeffs, si, i * 16 + posList[m]));

    // ---- greater1 flags ----
    ctxSet := 0;
    if (i > 0) and (cIdx = 0) then ctxSet := 2;
    if (i <> numLastSubset) and (g1ctx = 0) then Inc(ctxSet);
    g1ctx := 1;
    firstGt1 := -1;
    for m := 0 to nEnd - 1 do
    begin
      if m > 7 then Break;
      gt1 := 0;
      if levels[m] > 1 then gt1 := 1;
      gt1s[m] := gt1;
      enc.EncodeBin(ctx[GT1_OFS + (ctxSet shl 2) + g1ctx + Ord(cIdx > 0) * 16], gt1);
      if (gt1 <> 0) and (firstGt1 < 0) then firstGt1 := m;
      if gt1 <> 0 then g1ctx := 0
      { The reference decoder advances this context only while it is strictly
        positive: once a coefficient with absolute level above one has been
        seen the context sticks at zero for the remaining coefficients of the
        sub-block instead of ramping up again. }
      else if (g1ctx > 0) and (g1ctx < 3) then Inc(g1ctx);
    end;

    gt2 := 0;
    if firstGt1 >= 0 then
    begin
      if levels[firstGt1] > 2 then gt2 := 1;
      enc.EncodeBin(ctx[GT2_OFS + ctxSet + Ord(cIdx > 0) * 4], gt2);
    end;

    // ---- sign bits, coded before the remaining level ----
    for m := 0 to nEnd - 1 do
      if CoeffAt(coeffs, si, i * 16 + posList[m]) < 0 then
        enc.EncodeBinEP(1)
      else
        enc.EncodeBinEP(0);

    // ---- remaining level ----
    rice := 0;
    for m := 0 to nEnd - 1 do
    begin
      if m < 8 then
      begin
        base := 1 + gt1s[m];
        if (m = firstGt1) and (gt2 <> 0) then Inc(base);
        needRem := 0;
        if (m = firstGt1) and (gt2 <> 0) then needRem := 1
        else if (m <> firstGt1) and (gt1s[m] <> 0) then needRem := 1;
        // FFmpeg-equivalent: the remainder starts at base 3 (firstGt1) or 2 (otherwise)
        if needRem <> 0 then
        begin
          hi := levels[m] - base;
          EncodeRemaining(enc, hi, rice);
          if levels[m] > (3 shl rice) then
            if rice < 4 then Inc(rice);
        end;
      end
      else
      begin
        EncodeRemaining(enc, levels[m] - 1, rice);
        if levels[m] > (3 shl rice) then
          if rice < 4 then Inc(rice);
      end;
    end;
  end;
end;

{ ================= Decoding ================= }

function DecodeCoeffs(dec: TCabacDecoder; var ctx: TH265Contexts;
  coeffs: PInt16; log2Size, cIdx: Integer): Boolean;
var
  si: TScanInfo;
  n, x, y, lastPos, numCoeff, numLastSubset, i, xcg, ycg, cgW, cgH: Integer;
  lastScanPos, nEnd, nn, m, pos, rice, ctxSet, g1ctx: Integer;
  ctxCg, scfOff, mapBase, cgFlag, implicit: Integer;
  posList: array[0..15] of Integer;
  levels: array[0..15] of Integer;
  gt1s: array[0..15] of Integer;
  signs: array[0..15] of Integer;
  cgMap: TCgMap;
  sigFlag, sig0, gt1, gt2, firstGt1, base, nbSig: Integer;
begin
  Result := False;
  FillChar(coeffs^, (1 shl (log2Size * 2)) * SizeOf(Int16), 0);
  si := GetScanInfo(log2Size);
  n := si.Size;
  DecodeLastPos(dec, ctx, log2Size, cIdx, x, y);
  lastPos := si.ScanIndexOf(x, y);
  if lastPos < 0 then
  begin
    lastPos := 0;
    Result := False;
  end
  else
    Result := True;

  numCoeff := lastPos + 1;
  numLastSubset := (numCoeff - 1) shr 4;
  cgW := n div 4;
  cgH := cgW;
  FillChar(cgMap, SizeOf(cgMap), 0);
  g1ctx := 1;

  for i := numLastSubset downto 0 do
  begin
    xcg := si.CgX[i];
    ycg := si.CgY[i];
    implicit := 0;

    if (i < numLastSubset) and (i > 0) then
    begin
      ctxCg := 0;
      if xcg < cgW - 1 then
        if cgMap[xcg + 1, ycg] then Inc(ctxCg);
      if ycg < cgH - 1 then
        if cgMap[xcg, ycg + 1] then Inc(ctxCg);
      if ctxCg > 1 then ctxCg := 1;
      if cIdx > 0 then Inc(ctxCg, 2);
      cgFlag := dec.DecodeBin(ctx[SIG_CG_OFS + ctxCg]);
      cgMap[xcg, ycg] := cgFlag <> 0;
      if cgFlag = 0 then Continue;
      implicit := 1;
    end
    else
    begin
      cgFlag := 1;
      cgMap[xcg, ycg] := True;
    end;

    scfOff := 0;
    if cIdx <> 0 then scfOff := 27;
    mapBase := 0;
    if log2Size > 2 then
    begin
      nbSig := 0;
      if xcg < cgW - 1 then
        if cgMap[xcg + 1, ycg] then Inc(nbSig);
      if ycg < cgH - 1 then
        if cgMap[xcg, ycg + 1] then Inc(nbSig, 2);
      mapBase := (nbSig + 1) * 16;
      if cIdx = 0 then
      begin
        if (xcg > 0) or (ycg > 0) then Inc(scfOff, 3);
        if log2Size = 3 then Inc(scfOff, 9)
        else Inc(scfOff, 21);
      end
      else
      begin
        if log2Size = 3 then Inc(scfOff, 9)
        else Inc(scfOff, 12);
      end;
    end;

    nEnd := 0;
    if i = numLastSubset then
    begin
      lastScanPos := numCoeff - (numLastSubset shl 4) - 1;
      posList[0] := lastScanPos;
      nEnd := 1;
      if lastScanPos >= 1 then
      begin
        for nn := lastScanPos - 1 downto 1 do
        begin
          if log2Size = 2 then
            sigFlag := dec.DecodeBin(ctx[SIG_OFS + scfOff + g_ctxIdxMap[1][SigCtxIndex(si, i * 16, nn, 0)]])
          else
            sigFlag := dec.DecodeBin(ctx[SIG_OFS + scfOff + g_ctxIdxMap[1][SigCtxIndex(si, i * 16, nn, mapBase)]]);
          posList[nEnd] := nn;
          Inc(nEnd, sigFlag);
          if sigFlag <> 0 then implicit := 0;
        end;
        { Same offset rule as the encoder: only the DC sub-block uses the base
          pair, every other sub-block uses offset plus two. }
        if i = 0 then
        begin
          scfOff := 0;
          if cIdx <> 0 then scfOff := 27;
        end
        else
          Inc(scfOff, 2);
        sig0 := dec.DecodeBin(ctx[SIG_OFS + scfOff]);
        if sig0 <> 0 then
        begin
          posList[nEnd] := 0; Inc(nEnd);
        end;
      end;
    end
    else
    begin
      for nn := 15 downto 1 do
      begin
        if log2Size = 2 then
          sigFlag := dec.DecodeBin(ctx[SIG_OFS + scfOff + g_ctxIdxMap[1][SigCtxIndex(si, i * 16, nn, 0)]])
        else
          sigFlag := dec.DecodeBin(ctx[SIG_OFS + scfOff + g_ctxIdxMap[1][SigCtxIndex(si, i * 16, nn, mapBase)]]);
        posList[nEnd] := nn;
        Inc(nEnd, sigFlag);
        if sigFlag <> 0 then implicit := 0;
      end;
      sig0 := 0;
      if i = 0 then
      begin
        scfOff := 0;
        if cIdx <> 0 then scfOff := 27;
        sig0 := dec.DecodeBin(ctx[SIG_OFS + scfOff]);
      end
      else if implicit = 0 then
        sig0 := dec.DecodeBin(ctx[SIG_OFS + 2 + scfOff])
      else
        sig0 := 1;
      if sig0 <> 0 then
      begin
        posList[nEnd] := 0; Inc(nEnd);
      end;
    end;

    // ---- greater1 / greater2 ----
    ctxSet := 0;
    if (i > 0) and (cIdx = 0) then ctxSet := 2;
    if (i <> numLastSubset) and (g1ctx = 0) then Inc(ctxSet);
    g1ctx := 1;
    firstGt1 := -1;
    for m := 0 to nEnd - 1 do
    begin
      if m > 7 then Break;
      gt1 := dec.DecodeBin(ctx[GT1_OFS + (ctxSet shl 2) + g1ctx + Ord(cIdx > 0) * 16]);
      gt1s[m] := gt1;
      if (gt1 <> 0) and (firstGt1 < 0) then firstGt1 := m;
      if gt1 <> 0 then g1ctx := 0
      { The reference decoder advances this context only while it is strictly
        positive: once a coefficient with absolute level above one has been
        seen the context sticks at zero for the remaining coefficients of the
        sub-block instead of ramping up again. }
      else if (g1ctx > 0) and (g1ctx < 3) then Inc(g1ctx);
    end;

    gt2 := 0;
    if firstGt1 >= 0 then
      gt2 := dec.DecodeBin(ctx[GT2_OFS + ctxSet + Ord(cIdx > 0) * 4]);

    // ---- signs ----
    for m := 0 to nEnd - 1 do
      signs[m] := dec.DecodeBinEP;

    // ---- levels ----
    rice := 0;
    for m := 0 to nEnd - 1 do
    begin
      if m < 8 then
      begin
        base := 1 + gt1s[m];
        if (m = firstGt1) and (gt2 <> 0) then Inc(base);
        if ((m = firstGt1) and (gt2 <> 0)) or ((m <> firstGt1) and (gt1s[m] <> 0)) then
        begin
          levels[m] := base + DecodeRemaining(dec, rice);
          if levels[m] > (3 shl rice) then
            if rice < 4 then Inc(rice);
        end
        else
          levels[m] := base;
      end
      else
      begin
        levels[m] := 1 + DecodeRemaining(dec, rice);
        if levels[m] > (3 shl rice) then
          if rice < 4 then Inc(rice);
      end;
    end;

    for m := 0 to nEnd - 1 do
    begin
      pos := i * 16 + posList[m];
      if signs[m] <> 0 then
        PutCoeff(coeffs, si, pos, Int16(-levels[m]))
      else
        PutCoeff(coeffs, si, pos, Int16(levels[m]));
    end;
  end;
end;

initialization
  g_DiagDump := GetEnvironmentVariable('H265_DUMP') <> '';
  g_DiagBinLog := GetEnvironmentVariable('H265_BINLOG') <> '';

end.
