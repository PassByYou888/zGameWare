unit GW.Opus.Rate;

// CELT bit allocation (port of libopus celt/rate.c, non CUSTOM_MODES build
// using the static 48 kHz mode tables and cache caps/bits).

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Opus.Types, GW.Opus.Tables, GW.Opus.EntCode, GW.Opus.Bands;

function clt_compute_allocation(start, endBand: LongInt; const offsets: TIntArray;
  const cap: TIntArray; alloc_trim: LongInt; var intensity, dual_stereo: LongInt;
  total: LongInt; var balance: LongInt; var pulses, ebits, fine_priority: TIntArray;
  C, LM: LongInt; var ec: TECState; encode, prev, signalBandwidth: LongInt): LongInt;

implementation

const
  ALLOC_STEPS = 6;

function interp_bits2pulses(start, endBand, skip_start: LongInt;
  const bits1, bits2, thresh, cap: TIntArray; total: LongInt; var _balance: LongInt;
  skip_rsv: LongInt; var intensity: LongInt; intensity_rsv: LongInt;
  var dual_stereo: LongInt; dual_stereo_rsv: LongInt;
  var bits, ebits, fine_priority: TIntArray; C, LM: LongInt; var ec: TECState;
  encode, prev, signalBandwidth: LongInt): LongInt;
var
  psum, lo, hi, i, j, logM, stereo, codedBands, alloc_floor: LongInt;
  left, percoeff: LongInt;
  done, balance, mid, tmp, band_width, band_bits, rem, depth_threshold: LongInt;
  N0, N, den, offset, NClogN: LongInt;
  excess, bit, extra_fine, extra_bits: LongInt;
  Int64Tmp: Int64;
begin
  alloc_floor := C shl BITRES;
  if C > 1 then stereo := 1 else stereo := 0;
  logM := LM shl BITRES;
  lo := 0;
  hi := 1 shl ALLOC_STEPS;
  for i := 0 to ALLOC_STEPS - 1 do
  begin
    mid := (lo + hi) shr 1;
    psum := 0;
    done := 0;
    for j := endBand - 1 downto start do
    begin
      tmp := bits1[j] + LongInt((Int64(mid) * Int64(bits2[j])) shr ALLOC_STEPS);
      if (tmp >= thresh[j]) or (done <> 0) then
      begin
        done := 1;
        Inc(psum, IMIN(tmp, cap[j]));
      end
      else
      begin
        if tmp >= alloc_floor then
          Inc(psum, alloc_floor);
      end;
    end;
    if psum > total then hi := mid else lo := mid;
  end;
  psum := 0;
  done := 0;
  for j := endBand - 1 downto start do
  begin
    tmp := bits1[j] + LongInt((Int64(lo) * Int64(bits2[j])) shr ALLOC_STEPS);
    if (tmp < thresh[j]) and (done = 0) then
    begin
      if tmp >= alloc_floor then tmp := alloc_floor else tmp := 0;
    end
    else
      done := 1;
    tmp := IMIN(tmp, cap[j]);
    bits[j] := tmp;
    Inc(psum, tmp);
  end;

  codedBands := endBand;
  while True do
  begin
    j := codedBands - 1;
    if j <= skip_start then
    begin
      Inc(total, skip_rsv);
      Break;
    end;
    left := total - psum;
    percoeff := celt_sudiv(left, OPUS_EBAND5MS[codedBands] - OPUS_EBAND5MS[start]);
    Dec(left, (OPUS_EBAND5MS[codedBands] - OPUS_EBAND5MS[start]) * percoeff);
    rem := IMAX(left - (OPUS_EBAND5MS[j] - OPUS_EBAND5MS[start]), 0);
    band_width := OPUS_EBAND5MS[codedBands] - OPUS_EBAND5MS[j];
    band_bits := bits[j] + percoeff * band_width + rem;
    if band_bits >= IMAX(thresh[j], alloc_floor + (1 shl BITRES)) then
    begin
      if encode <> 0 then
      begin
        if codedBands > 17 then
        begin
          if j < prev then depth_threshold := 7 else depth_threshold := 9;
        end
        else
          depth_threshold := 0;
        if (codedBands <= start + 2) or
           ((band_bits > ((depth_threshold * band_width shl LM shl BITRES) shr 4)) and (j <= signalBandwidth)) then
        begin
          ec_enc_bit_logp(ec.enc, 1, 1);
          Break;
        end;
        ec_enc_bit_logp(ec.enc, 0, 1);
      end
      else if ec_dec_bit_logp(ec.dec, 1) <> 0 then
        Break;
      Inc(psum, 1 shl BITRES);
      Dec(band_bits, 1 shl BITRES);
    end;
    Dec(psum, bits[j] + intensity_rsv);
    if intensity_rsv > 0 then
      intensity_rsv := OPUS_LOG2_FRAC_TABLE[j - start];
    Inc(psum, intensity_rsv);
    if band_bits >= alloc_floor then
    begin
      Inc(psum, alloc_floor);
      bits[j] := alloc_floor;
    end
    else
      bits[j] := 0;
    Dec(codedBands);
  end;

  if intensity_rsv > 0 then
  begin
    if encode <> 0 then
    begin
      intensity := IMIN(intensity, codedBands);
      ec_enc_uint(ec.enc, LongWord(intensity - start), LongWord(codedBands + 1 - start));
    end
    else
      intensity := start + LongInt(ec_dec_uint(ec.dec, LongWord(codedBands + 1 - start)));
  end
  else
    intensity := 0;
  if intensity <= start then
  begin
    Inc(total, dual_stereo_rsv);
    dual_stereo_rsv := 0;
  end;
  if dual_stereo_rsv > 0 then
  begin
    if encode <> 0 then
      ec_enc_bit_logp(ec.enc, dual_stereo, 1)
    else
      dual_stereo := ec_dec_bit_logp(ec.dec, 1);
  end
  else
    dual_stereo := 0;

  left := total - psum;
  percoeff := celt_sudiv(left, OPUS_EBAND5MS[codedBands] - OPUS_EBAND5MS[start]);
  Dec(left, (OPUS_EBAND5MS[codedBands] - OPUS_EBAND5MS[start]) * percoeff);
  for j := start to codedBands - 1 do
    Inc(bits[j], percoeff * (OPUS_EBAND5MS[j + 1] - OPUS_EBAND5MS[j]));
  for j := start to codedBands - 1 do
  begin
    tmp := IMIN(left, OPUS_EBAND5MS[j + 1] - OPUS_EBAND5MS[j]);
    Inc(bits[j], tmp);
    Dec(left, tmp);
  end;

  balance := 0;
  j := start;
  while j < codedBands do
  begin
    N0 := OPUS_EBAND5MS[j + 1] - OPUS_EBAND5MS[j];
    N := N0 shl LM;
    bit := bits[j] + balance;
    if N > 1 then
    begin
      excess := IMAX(bit - cap[j], 0);
      bits[j] := bit - excess;
      if (C = 2) and (N > 2) and (dual_stereo = 0) and (j < intensity) then
        den := C * N + 1
      else
        den := C * N;
      NClogN := den * (OPUS_LOGN400[j] + logM);
      offset := (NClogN shr 1) - den * FINE_OFFSET;
      if N = 2 then
        Inc(offset, den shl BITRES shr 2);
      if bits[j] + offset < den * 2 shl BITRES then
        Inc(offset, NClogN shr 2)
      else if bits[j] + offset < den * 3 shl BITRES then
        Inc(offset, NClogN shr 3);
      ebits[j] := IMAX(0, bits[j] + offset + (den shl (BITRES - 1)));
      ebits[j] := celt_udiv(ebits[j], den) shr BITRES;
      if C * ebits[j] > (bits[j] shr BITRES) then
        ebits[j] := bits[j] shr stereo shr BITRES;
      ebits[j] := IMIN(ebits[j], MAX_FINE_BITS);
      if ebits[j] * (den shl BITRES) >= bits[j] + offset then
        fine_priority[j] := 1
      else
        fine_priority[j] := 0;
      Dec(bits[j], C * ebits[j] shl BITRES);
    end
    else
    begin
      excess := IMAX(0, bit - (C shl BITRES));
      bits[j] := bit - excess;
      ebits[j] := 0;
      fine_priority[j] := 1;
    end;
    if excess > 0 then
    begin
      extra_fine := IMIN(excess shr (stereo + BITRES), MAX_FINE_BITS - ebits[j]);
      Inc(ebits[j], extra_fine);
      extra_bits := extra_fine * C shl BITRES;
      if extra_bits >= excess - balance then fine_priority[j] := 1 else fine_priority[j] := 0;
      Dec(excess, extra_bits);
    end;
    balance := excess;
    Inc(j);
  end;
  _balance := balance;
  while j < endBand do
  begin
    ebits[j] := bits[j] shr stereo shr BITRES;
    bits[j] := 0;
    if ebits[j] < 1 then fine_priority[j] := 1 else fine_priority[j] := 0;
    Inc(j);
  end;
  if Int64Tmp <> 0 then Int64Tmp := 0;
  Result := codedBands;
end;

function clt_compute_allocation(start, endBand: LongInt; const offsets: TIntArray;
  const cap: TIntArray; alloc_trim: LongInt; var intensity, dual_stereo: LongInt;
  total: LongInt; var balance: LongInt; var pulses, ebits, fine_priority: TIntArray;
  C, LM: LongInt; var ec: TECState; encode, prev, signalBandwidth: LongInt): LongInt;
var
  lo, hi, len, j, codedBands, skip_start, skip_rsv, intensity_rsv, dual_stereo_rsv: LongInt;
  bits1, bits2, thresh, trim_offset: TIntArray;
  N, mid, psum, done, bitsj, bits1j, bits2j: LongInt;
begin
  total := IMAX(total, 0);
  len := CELT_NB_EBANDS;
  skip_start := start;
  if total >= 1 shl BITRES then skip_rsv := 1 shl BITRES else skip_rsv := 0;
  Dec(total, skip_rsv);
  intensity_rsv := 0;
  dual_stereo_rsv := 0;
  if C = 2 then
  begin
    intensity_rsv := OPUS_LOG2_FRAC_TABLE[endBand - start];
    if intensity_rsv > total then
      intensity_rsv := 0
    else
    begin
      Dec(total, intensity_rsv);
      if total >= 1 shl BITRES then dual_stereo_rsv := 1 shl BITRES else dual_stereo_rsv := 0;
      Dec(total, dual_stereo_rsv);
    end;
  end;
  SetLength(bits1, len);
  SetLength(bits2, len);
  SetLength(thresh, len);
  SetLength(trim_offset, len);
  for j := start to endBand - 1 do
  begin
    thresh[j] := IMAX(C shl BITRES, (3 * (OPUS_EBAND5MS[j + 1] - OPUS_EBAND5MS[j]) shl LM shl BITRES) shr 4);
    trim_offset[j] := LongInt((Int64(C) * (OPUS_EBAND5MS[j + 1] - OPUS_EBAND5MS[j]) *
      (alloc_trim - 5 - LM) * (endBand - j - 1) * (1 shl (LM + BITRES))) shr 6);
    if ((OPUS_EBAND5MS[j + 1] - OPUS_EBAND5MS[j]) shl LM) = 1 then
      Dec(trim_offset[j], C shl BITRES);
  end;
  lo := 1;
  hi := CELT_NB_ALLOC_VECTORS - 1;
  repeat
    done := 0;
    psum := 0;
    mid := (lo + hi) shr 1;
    for j := endBand - 1 downto start do
    begin
      N := OPUS_EBAND5MS[j + 1] - OPUS_EBAND5MS[j];
      bitsj := LongInt(Int64(C) * N * OPUS_BAND_ALLOCATION[mid * len + j]) shl LM shr 2;
      if bitsj > 0 then
        bitsj := IMAX(0, bitsj + trim_offset[j]);
      Inc(bitsj, offsets[j]);
      if (bitsj >= thresh[j]) or (done <> 0) then
      begin
        done := 1;
        Inc(psum, IMIN(bitsj, cap[j]));
      end
      else if bitsj >= C shl BITRES then
        Inc(psum, C shl BITRES);
    end;
    if psum > total then hi := mid - 1 else lo := mid + 1;
  until lo > hi;
  hi := lo;
  Dec(lo);
  for j := start to endBand - 1 do
  begin
    N := OPUS_EBAND5MS[j + 1] - OPUS_EBAND5MS[j];
    bits1j := LongInt(Int64(C) * N * OPUS_BAND_ALLOCATION[lo * len + j]) shl LM shr 2;
    if hi >= CELT_NB_ALLOC_VECTORS then
      bits2j := cap[j]
    else
      bits2j := LongInt(Int64(C) * N * OPUS_BAND_ALLOCATION[hi * len + j]) shl LM shr 2;
    if bits1j > 0 then bits1j := IMAX(0, bits1j + trim_offset[j]);
    if bits2j > 0 then bits2j := IMAX(0, bits2j + trim_offset[j]);
    if lo > 0 then Inc(bits1j, offsets[j]);
    Inc(bits2j, offsets[j]);
    if offsets[j] > 0 then skip_start := j;
    bits2j := IMAX(0, bits2j - bits1j);
    bits1[j] := bits1j;
    bits2[j] := bits2j;
  end;
  codedBands := interp_bits2pulses(start, endBand, skip_start, bits1, bits2, thresh, cap,
    total, balance, skip_rsv, intensity, intensity_rsv, dual_stereo, dual_stereo_rsv,
    pulses, ebits, fine_priority, C, LM, ec, encode, prev, signalBandwidth);
  Result := codedBands;
end;

end.
