unit GW.Opus.QuantBands;

// Band energy analysis/synthesis, energy quantisation and anti-collapse.
// Port of libopus celt/quant_bands.c and the float-build parts of
// celt/bands.c (compute_band_energies, normalise_bands, denormalise_bands,
// anti_collapse).

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Opus.Types, GW.Opus.Tables, GW.Opus.EntCode, Math;

// Laplace entropy coder for coarse energy (celt/laplace.c)
procedure ec_laplace_encode(var enc: TECEnc; var value: LongInt; fs: LongWord; decay: LongInt);
function ec_laplace_decode(var dec: TECDec; fs: LongWord; decay: LongInt): LongInt;

procedure compute_band_energies(const X: TSingleArray; var bandE: TSingleArray;
  endBand, Ch, LM: LongInt);
procedure normalise_bands(const freq: TSingleArray; var X: TSingleArray;
  const bandE: TSingleArray; endBand, Ch, M: LongInt);
procedure denormalise_bands(const X: TSingleArray; var freq: TSingleArray;
  const bandLogE: TSingleArray; bandLogEOff, start, endBand, M, downsample, silence: LongInt);
procedure anti_collapse(const m_unused: LongInt; var X_: TSingleArray;
  const collapse_masks: TByteArray; LM, Ch, size, start, endBand: LongInt;
  const logE, prev1logE, prev2logE: TSingleArray; const pulses: TIntArray;
  seed: LongWord);

procedure amp2Log2(effEnd, endBand, Ch: LongInt; const bandE: TSingleArray;
  var bandLogE: TSingleArray);

// Decoder side energy dequantisation
procedure unquant_coarse_energy(start, endBand: LongInt; var oldEBands: TSingleArray;
  intra: LongInt; var dec: TECDec; Ch, LM: LongInt);
procedure unquant_fine_energy(start, endBand: LongInt; var oldEBands: TSingleArray;
  const fine_quant: TIntArray; var dec: TECDec; Ch: LongInt);
procedure unquant_energy_finalise(start, endBand: LongInt; var oldEBands: TSingleArray;
  const fine_quant, fine_priority: TIntArray; bits_left: LongInt;
  var dec: TECDec; Ch: LongInt);

// Encoder side energy quantisation
procedure quant_coarse_energy(start, endBand, effEnd: LongInt;
  const eBands: TSingleArray; var oldEBands: TSingleArray; budget: LongInt;
  var error: TSingleArray; var enc: TECEnc; Ch, LM, nbAvailableBytes,
  force_intra: LongInt; var delayedIntra: Single; two_pass, loss_rate, lfe: LongInt);
procedure quant_fine_energy(start, endBand: LongInt; var oldEBands, error: TSingleArray;
  const fine_quant: TIntArray; var enc: TECEnc; Ch: LongInt);
procedure quant_energy_finalise(start, endBand: LongInt; var oldEBands, error: TSingleArray;
  const fine_quant, fine_priority: TIntArray; bits_left: LongInt;
  var enc: TECEnc; Ch: LongInt);

implementation

const
  LAPLACE_LOG_MINP = 0;
  LAPLACE_MINP = 1 shl LAPLACE_LOG_MINP;
  LAPLACE_NMIN = 16;
  SMALL_ENERGY_ICDF: array[0..2] of Byte = (2, 1, 0);

function ec_laplace_get_freq1(fs0: LongWord; decay: LongInt): LongWord; inline;
var
  ft: LongWord;
begin
  ft := 32768 - LAPLACE_MINP * (2 * LAPLACE_NMIN) - fs0;
  Result := LongWord((Int64(ft) * Int64(16384 - decay)) shr 15);
end;

procedure ec_laplace_encode(var enc: TECEnc; var value: LongInt; fs: LongWord; decay: LongInt);
var
  fl, fsWork: LongWord;
  val, s, i, di, ndi_max: LongInt;
begin
  val := value;
  fl := 0;
  fsWork := fs;
  if val <> 0 then
  begin
    if val < 0 then s := -1 else s := 0;
    val := (val + s) xor s;
    fl := fs;
    fsWork := ec_laplace_get_freq1(fs, decay);
    i := 1;
    while (fsWork > 0) and (i < val) do
    begin
      fsWork := LongWord(IMUL32(fsWork, 2));
      Inc(fl, fsWork + LongWord(2 * LAPLACE_MINP));
      fsWork := LongWord((Int64(fsWork) * Int64(decay)) shr 15);
      Inc(i);
    end;
    if fsWork = 0 then
    begin
      ndi_max := LongInt((32768 - fl + LAPLACE_MINP - 1) shr LAPLACE_LOG_MINP);
      ndi_max := (ndi_max - s) shr 1;
      di := IMIN(val - i, ndi_max - 1);
      Inc(fl, LongWord((2 * di + 1 + s) * LAPLACE_MINP));
      fsWork := LongWord(IMIN(LAPLACE_MINP, LongInt(32768 - fl)));
      value := (i + di + s) xor s;
    end
    else
    begin
      Inc(fsWork, LAPLACE_MINP);
      Inc(fl, fsWork and LongWord(not s));
    end;
  end;
  ec_encode_bin(enc, fl, fl + fsWork, 15);
end;

function ec_laplace_decode(var dec: TECDec; fs: LongWord; decay: LongInt): LongInt;
var
  val, di: LongInt;
  fl, fm, fsWork: LongWord;
begin
  val := 0;
  fm := ec_decode_bin(dec, 15);
  fl := 0;
  fsWork := fs;
  if fm >= fsWork then
  begin
    Inc(val);
    fl := fsWork;
    fsWork := ec_laplace_get_freq1(fsWork, decay) + LAPLACE_MINP;
    while (fsWork > LAPLACE_MINP) and (fm >= fl + 2 * fsWork) do
    begin
      fsWork := LongWord(IMUL32(fsWork, 2));
      Inc(fl, fsWork);
      fsWork := LongWord(((Int64(fsWork - 2 * LAPLACE_MINP) * Int64(decay)) shr 15))
        + LAPLACE_MINP;
      Inc(val);
    end;
    if fsWork <= LAPLACE_MINP then
    begin
      di := LongInt((fm - fl) shr (LAPLACE_LOG_MINP + 1));
      Inc(val, di);
      Inc(fl, LongWord(2 * di * LAPLACE_MINP));
    end;
    if fm < fl + fsWork then
      val := -val
    else
      Inc(fl, fsWork);
  end;
  ec_dec_update(dec, fl, LongWord(IMIN(fl + fsWork, 32768)), 32768);
  Result := val;
end;

// ---------------- Analysis / synthesis ----------------

procedure compute_band_energies(const X: TSingleArray; var bandE: TSingleArray;
  endBand, Ch, LM: LongInt);
var
  i, c, N, j, jStart, jEnd: LongInt;
  sum: Single;
begin
  N := CELT_SHORT_MDCT_SIZE shl LM;
  for c := 0 to Ch - 1 do
  begin
    for i := 0 to endBand - 1 do
    begin
      sum := 1e-27;
      jStart := c * N + (OPUS_EBAND5MS[i] shl LM);
      jEnd := c * N + (OPUS_EBAND5MS[i + 1] shl LM);
      for j := jStart to jEnd - 1 do
        sum := sum + X[j] * X[j];
      bandE[i + c * CELT_NB_EBANDS] := celt_sqrt(sum);
    end;
  end;
end;

procedure normalise_bands(const freq: TSingleArray; var X: TSingleArray;
  const bandE: TSingleArray; endBand, Ch, M: LongInt);
var
  i, c, N, j: LongInt;
  g: Single;
begin
  N := M * CELT_SHORT_MDCT_SIZE;
  for c := 0 to Ch - 1 do
  begin
    for i := 0 to endBand - 1 do
    begin
      g := 1.0 / (1e-27 + bandE[i + c * CELT_NB_EBANDS]);
      for j := M * OPUS_EBAND5MS[i] to M * OPUS_EBAND5MS[i + 1] - 1 do
        X[j + c * N] := freq[j + c * N] * g;
    end;
  end;
end;

procedure denormalise_bands(const X: TSingleArray; var freq: TSingleArray;
  const bandLogE: TSingleArray; bandLogEOff, start, endBand, M, downsample, silence: LongInt);
var
  i, N, bound, j, bandEnd, fIdx, xIdx, jStart: LongInt;
  g, lg: Single;
begin
  N := M * CELT_SHORT_MDCT_SIZE;
  bound := M * OPUS_EBAND5MS[endBand];
  if downsample <> 1 then
    bound := IMIN(bound, N div downsample);
  if silence <> 0 then
  begin
    bound := 0;
    start := 0;
    endBand := 0;
  end;
  fIdx := 0;
  xIdx := M * OPUS_EBAND5MS[start];
  for i := 0 to M * OPUS_EBAND5MS[start] - 1 do
  begin
    freq[fIdx] := 0;
    Inc(fIdx);
  end;
  for i := start to endBand - 1 do
  begin
    j := M * OPUS_EBAND5MS[i];
    bandEnd := M * OPUS_EBAND5MS[i + 1];
    lg := bandLogE[bandLogEOff + i] + OPUS_EMEANS[i];
    g := celt_exp2(MIN_F(32.0, lg));
    for jStart := j to bandEnd - 1 do
    begin
      freq[fIdx] := X[xIdx] * g;
      Inc(fIdx);
      Inc(xIdx);
    end;
  end;
  for i := bound to N - 1 do
    freq[i] := 0;
end;

procedure anti_collapse(const m_unused: LongInt; var X_: TSingleArray;
  const collapse_masks: TByteArray; LM, Ch, size, start, endBand: LongInt;
  const logE, prev1logE, prev2logE: TSingleArray; const pulses: TIntArray;
  seed: LongWord);
var
  c, i, j, k, N0, depth, blkCount: LongInt;
  thresh, sqrt_1, prev1, prev2, Ediff, r: Single;
  renormalize: LongInt;
  xBase: LongInt;
begin
  for i := start to endBand - 1 do
  begin
    N0 := OPUS_EBAND5MS[i + 1] - OPUS_EBAND5MS[i];
    depth := celt_udiv(1 + pulses[i], OPUS_EBAND5MS[i + 1] - OPUS_EBAND5MS[i]) shr LM;
    thresh := 0.5 * celt_exp2(-0.125 * depth);
    sqrt_1 := celt_rsqrt(N0 shl LM);
    for c := 0 to Ch - 1 do
    begin
      renormalize := 0;
      prev1 := prev1logE[c * CELT_NB_EBANDS + i];
      prev2 := prev2logE[c * CELT_NB_EBANDS + i];
      if Ch = 1 then
      begin
        if prev1logE[CELT_NB_EBANDS + i] > prev1 then prev1 := prev1logE[CELT_NB_EBANDS + i];
        if prev2logE[CELT_NB_EBANDS + i] > prev2 then prev2 := prev2logE[CELT_NB_EBANDS + i];
      end;
      Ediff := logE[c * CELT_NB_EBANDS + i] - MIN_F(prev1, prev2);
      if Ediff < 0 then Ediff := 0;
      r := 2.0 * celt_exp2(-Ediff);
      if LM = 3 then r := r * 1.41421356;
      if thresh < r then r := thresh;
      r := r * sqrt_1;
      xBase := c * size + (OPUS_EBAND5MS[i] shl LM);
      blkCount := 1 shl LM;
      for k := 0 to blkCount - 1 do
      begin
        if (collapse_masks[i * Ch + c] and (1 shl k)) = 0 then
        begin
          for j := 0 to N0 - 1 do
          begin
            seed := 1664525 * seed + 1013904223;
            if (seed and $8000) <> 0 then
              X_[xBase + (j shl LM) + k] := r
            else
              X_[xBase + (j shl LM) + k] := -r;
          end;
          renormalize := 1;
        end;
      end;
      if renormalize <> 0 then
      begin
        // renormalise_vector over the band (N0<<LM samples) starting at xBase
        Ediff := EPSILON_F;
        for j := 0 to (N0 shl LM) - 1 do
          Ediff := Ediff + X_[xBase + j] * X_[xBase + j];
        r := celt_rsqrt(Ediff);
        for j := 0 to (N0 shl LM) - 1 do
          X_[xBase + j] := r * X_[xBase + j];
      end;
    end;
  end;
end;

procedure amp2Log2(effEnd, endBand, Ch: LongInt; const bandE: TSingleArray;
  var bandLogE: TSingleArray);
var
  c, i: LongInt;
begin
  for c := 0 to Ch - 1 do
  begin
    for i := 0 to effEnd - 1 do
      bandLogE[i + c * CELT_NB_EBANDS] :=
        celt_log2(bandE[i + c * CELT_NB_EBANDS]) - OPUS_EMEANS[i];
    for i := effEnd to endBand - 1 do
      bandLogE[c * CELT_NB_EBANDS + i] := -14.0;
  end;
end;

// ---------------- Decoder energy dequantisation ----------------

procedure unquant_coarse_energy(start, endBand: LongInt; var oldEBands: TSingleArray;
  intra: LongInt; var dec: TECDec; Ch, LM: LongInt);
var
  probBase: LongInt;
  i, c, qi, pi: LongInt;
  prev: array[0..1] of Single;
  coef, beta, tmp: Single;
  budget, tell: LongInt;
  q: Single;
begin
  probBase := (LM * 2 + intra) * 42;
  prev[0] := 0;
  prev[1] := 0;
  if intra <> 0 then
  begin
    coef := 0;
    beta := OPUS_BETA_INTRA;
  end
  else
  begin
    beta := OPUS_BETA_COEF[LM];
    coef := OPUS_PRED_COEF[LM];
  end;
  budget := LongInt(dec.storage) * 8;
  for i := start to endBand - 1 do
  begin
    for c := 0 to Ch - 1 do
    begin
      tell := ec_tell(dec);
      if budget - tell >= 15 then
      begin
        pi := 2 * IMIN(i, 20);
        qi := ec_laplace_decode(dec,
          LongWord(OPUS_E_PROB_MODEL[probBase + pi]) shl 7,
          LongInt(OPUS_E_PROB_MODEL[probBase + pi + 1]) shl 6);
      end
      else if budget - tell >= 2 then
      begin
        qi := ec_dec_icdf(dec, @SMALL_ENERGY_ICDF[0], 2);
        qi := (qi shr 1) xor (-(qi and 1));
      end
      else if budget - tell >= 1 then
      begin
        qi := -ec_dec_bit_logp(dec, 1);
      end
      else
        qi := -1;
      q := qi;
      if oldEBands[i + c * CELT_NB_EBANDS] < -9.0 then
        oldEBands[i + c * CELT_NB_EBANDS] := -9.0;
      tmp := coef * oldEBands[i + c * CELT_NB_EBANDS] + prev[c] + q;
      oldEBands[i + c * CELT_NB_EBANDS] := tmp;
      prev[c] := prev[c] + q - beta * q;
    end;
  end;
end;

procedure unquant_fine_energy(start, endBand: LongInt; var oldEBands: TSingleArray;
  const fine_quant: TIntArray; var dec: TECDec; Ch: LongInt);
var
  i, c, q2: LongInt;
  offset: Single;
begin
  for i := start to endBand - 1 do
  begin
    if fine_quant[i] <= 0 then Continue;
    for c := 0 to Ch - 1 do
    begin
      q2 := ec_dec_bits(dec, LongWord(fine_quant[i]));
      offset := (q2 + 0.5) * (1 shl (14 - fine_quant[i])) * (1.0 / 16384.0) - 0.5;
      oldEBands[i + c * CELT_NB_EBANDS] := oldEBands[i + c * CELT_NB_EBANDS] + offset;
    end;
  end;
end;

procedure unquant_energy_finalise(start, endBand: LongInt; var oldEBands: TSingleArray;
  const fine_quant, fine_priority: TIntArray; bits_left: LongInt;
  var dec: TECDec; Ch: LongInt);
var
  i, prio, c, q2: LongInt;
  offset: Single;
begin
  for prio := 0 to 1 do
  begin
    i := start;
    while (i < endBand) and (bits_left >= Ch) do
    begin
      if (fine_quant[i] < MAX_FINE_BITS) and (fine_priority[i] = prio) then
      begin
        for c := 0 to Ch - 1 do
        begin
          q2 := ec_dec_bits(dec, 1);
          offset := (q2 - 0.5) * (1 shl (14 - fine_quant[i] - 1)) * (1.0 / 16384.0);
          oldEBands[i + c * CELT_NB_EBANDS] := oldEBands[i + c * CELT_NB_EBANDS] + offset;
          bits_left := bits_left - 1;
        end;
      end;
      Inc(i);
    end;
  end;
end;

// ---------------- Encoder energy quantisation ----------------

function loss_distortion(const eBands: TSingleArray; const oldEBands: TSingleArray;
  start, endBand, len, Ch: LongInt): Single;
var
  c, i: LongInt;
  d, dist: Single;
begin
  dist := 0;
  for c := 0 to Ch - 1 do
  begin
    for i := start to endBand - 1 do
    begin
      d := eBands[i + c * len] - oldEBands[i + c * len];
      dist := dist + d * d;
    end;
  end;
  Result := MIN_F(200.0, dist);
end;

function quant_coarse_energy_impl(start, endBand: LongInt;
  const eBands: TSingleArray; var oldEBands: TSingleArray;
  budget, tell: LongInt; probBase: LongInt; var error: TSingleArray;
  var enc: TECEnc; Ch, LM, intra: LongInt; max_decay: Single; lfe: LongInt): LongInt;
var
  i, c, qi, qi0, pi, bits_left: LongInt;
  prev: array[0..1] of Single;
  coef, beta, x, oldE, f, decay_bound, q, tmp: Single;
  badness: LongInt;
begin
  badness := 0;
  prev[0] := 0;
  prev[1] := 0;
  if tell + 3 <= budget then
    ec_enc_bit_logp(enc, intra, 3);
  if intra <> 0 then
  begin
    coef := 0;
    beta := OPUS_BETA_INTRA;
  end
  else
  begin
    beta := OPUS_BETA_COEF[LM];
    coef := OPUS_PRED_COEF[LM];
  end;
  for i := start to endBand - 1 do
  begin
    for c := 0 to Ch - 1 do
    begin
      x := eBands[i + c * CELT_NB_EBANDS];
      oldE := oldEBands[i + c * CELT_NB_EBANDS];
      if oldE < -9.0 then oldE := -9.0;
      f := x - coef * oldE - prev[c];
      qi := Floor(0.5 + f);
      decay_bound := MAX_F(-28.0, oldEBands[i + c * CELT_NB_EBANDS]) - max_decay;
      if (qi < 0) and (x < decay_bound) then
      begin
        qi := qi + Trunc((decay_bound - x));
        if qi > 0 then qi := 0;
      end;
      qi0 := qi;
      tell := ec_tell(enc);
      bits_left := budget - tell - 3 * Ch * (endBand - i);
      if (i <> start) and (bits_left < 30) then
      begin
        if bits_left < 24 then qi := IMIN(1, qi);
        if bits_left < 16 then qi := IMAX(-1, qi);
      end;
      if (lfe <> 0) and (i >= 2) then
        qi := IMIN(qi, 0);
      if budget - tell >= 15 then
      begin
        pi := 2 * IMIN(i, 20);
        ec_laplace_encode(enc, qi,
          LongWord(OPUS_E_PROB_MODEL[probBase + pi]) shl 7,
          LongInt(OPUS_E_PROB_MODEL[probBase + pi + 1]) shl 6);
      end
      else if budget - tell >= 2 then
      begin
        qi := IMAX(-1, IMIN(qi, 1));
        if qi < 0 then
          ec_enc_icdf(enc, (2 * qi) xor -1, @SMALL_ENERGY_ICDF[0], 2)
        else
          ec_enc_icdf(enc, 2 * qi, @SMALL_ENERGY_ICDF[0], 2);
      end
      else if budget - tell >= 1 then
      begin
        qi := IMIN(0, qi);
        ec_enc_bit_logp(enc, -qi, 1);
      end
      else
        qi := -1;
      error[i + c * CELT_NB_EBANDS] := f - qi;
      Inc(badness, Abs(qi0 - qi));
      q := qi;
      tmp := coef * oldE + prev[c] + q;
      oldEBands[i + c * CELT_NB_EBANDS] := tmp;
      prev[c] := prev[c] + q - beta * q;
    end;
  end;
  if lfe <> 0 then Result := 0 else Result := badness;
end;

procedure quant_coarse_energy(start, endBand, effEnd: LongInt;
  const eBands: TSingleArray; var oldEBands: TSingleArray; budget: LongInt;
  var error: TSingleArray; var enc: TECEnc; Ch, LM, nbAvailableBytes,
  force_intra: LongInt; var delayedIntra: Single; two_pass, loss_rate, lfe: LongInt);
var
  intra, badness1, badness2, tell, tell_intra, intra_bias: LongInt;
  max_decay, new_distortion, alpha: Single;
  oldEBands_intra, error_intra: TSingleArray;
  enc_start_state, enc_intra_state: TECEnc;
  i, nstart_bytes, nintra_bytes, save_bytes: LongWord;
  intra_bits: TByteArray;
begin
  if force_intra <> 0 then intra := 1
  else if (two_pass = 0) and (delayedIntra > 2.0 * Ch * (endBand - start)) and
    (nbAvailableBytes > (endBand - start) * Ch) then intra := 1
  else intra := 0;
  intra_bias := Trunc((budget * delayedIntra * loss_rate) / (Ch * 512));
  new_distortion := loss_distortion(eBands, oldEBands, start, effEnd, CELT_NB_EBANDS, Ch);
  tell := ec_tell(enc);
  if tell + 3 > budget then
  begin
    two_pass := 0;
    intra := 0;
  end;
  max_decay := 16.0;
  if endBand - start > 10 then
  begin
    if 0.125 * nbAvailableBytes < max_decay then
      max_decay := 0.125 * nbAvailableBytes;
  end;
  if lfe <> 0 then max_decay := 3.0;
  enc_start_state := enc;

  SetLength(oldEBands_intra, Ch * CELT_NB_EBANDS);
  SetLength(error_intra, Ch * CELT_NB_EBANDS);
  for i := 0 to Ch * CELT_NB_EBANDS - 1 do
    oldEBands_intra[i] := oldEBands[i];

  badness1 := 0;
  if (two_pass <> 0) or (intra <> 0) then
    badness1 := quant_coarse_energy_impl(start, endBand, eBands, oldEBands_intra, budget,
      tell, (LM * 2 + 1) * 42, error_intra, enc, Ch, LM, 1, max_decay, lfe);

  if intra = 0 then
  begin
    tell_intra := LongInt(ec_tell_frac_enc(enc));
    enc_intra_state := enc;
    nstart_bytes := enc_start_state.offs;
    nintra_bytes := enc_intra_state.offs;
    save_bytes := nintra_bytes - nstart_bytes;
    SetLength(intra_bits, save_bytes);
    if save_bytes > 0 then
      CopyPtr(@enc.buf[nstart_bytes], @intra_bits[0], save_bytes);
    enc := enc_start_state;
    badness2 := quant_coarse_energy_impl(start, endBand, eBands, oldEBands, budget,
      tell, (LM * 2 + intra) * 42, error, enc, Ch, LM, 0, max_decay, lfe);
    if (two_pass <> 0) and ((badness1 < badness2) or
      ((badness1 = badness2) and (LongInt(ec_tell_frac_enc(enc)) + intra_bias > tell_intra))) then
    begin
      enc := enc_intra_state;
      if save_bytes > 0 then
        CopyPtr(@intra_bits[0], @enc.buf[nstart_bytes], save_bytes);
      for i := 0 to Ch * CELT_NB_EBANDS - 1 do
      begin
        oldEBands[i] := oldEBands_intra[i];
        error[i] := error_intra[i];
      end;
      intra := 1;
    end;
  end
  else
  begin
    for i := 0 to Ch * CELT_NB_EBANDS - 1 do
    begin
      oldEBands[i] := oldEBands_intra[i];
      error[i] := error_intra[i];
    end;
  end;

  if intra <> 0 then
    delayedIntra := new_distortion
  else
  begin
    alpha := OPUS_PRED_COEF[LM] * OPUS_PRED_COEF[LM];
    delayedIntra := alpha * delayedIntra + new_distortion;
  end;
end;

procedure quant_fine_energy(start, endBand: LongInt; var oldEBands, error: TSingleArray;
  const fine_quant: TIntArray; var enc: TECEnc; Ch: LongInt);
var
  i, c, q2, frac: LongInt;
  offset: Single;
begin
  for i := start to endBand - 1 do
  begin
    frac := 1 shl fine_quant[i];
    if fine_quant[i] <= 0 then Continue;
    for c := 0 to Ch - 1 do
    begin
      q2 := Floor((error[i + c * CELT_NB_EBANDS] + 0.5) * frac);
      if q2 > frac - 1 then q2 := frac - 1;
      if q2 < 0 then q2 := 0;
      ec_enc_bits(enc, LongWord(q2), LongWord(fine_quant[i]));
      offset := (q2 + 0.5) * (1 shl (14 - fine_quant[i])) * (1.0 / 16384.0) - 0.5;
      oldEBands[i + c * CELT_NB_EBANDS] := oldEBands[i + c * CELT_NB_EBANDS] + offset;
      error[i + c * CELT_NB_EBANDS] := error[i + c * CELT_NB_EBANDS] - offset;
    end;
  end;
end;

procedure quant_energy_finalise(start, endBand: LongInt; var oldEBands, error: TSingleArray;
  const fine_quant, fine_priority: TIntArray; bits_left: LongInt;
  var enc: TECEnc; Ch: LongInt);
var
  i, prio, c, q2: LongInt;
  offset: Single;
begin
  for prio := 0 to 1 do
  begin
    i := start;
    while (i < endBand) and (bits_left >= Ch) do
    begin
      if (fine_quant[i] < MAX_FINE_BITS) and (fine_priority[i] = prio) then
      begin
        for c := 0 to Ch - 1 do
        begin
          if error[i + c * CELT_NB_EBANDS] < 0 then q2 := 0 else q2 := 1;
          ec_enc_bits(enc, LongWord(q2), 1);
          offset := (q2 - 0.5) * (1 shl (14 - fine_quant[i] - 1)) * (1.0 / 16384.0);
          oldEBands[i + c * CELT_NB_EBANDS] := oldEBands[i + c * CELT_NB_EBANDS] + offset;
          error[i + c * CELT_NB_EBANDS] := error[i + c * CELT_NB_EBANDS] - offset;
          bits_left := bits_left - 1;
        end;
      end;
      Inc(i);
    end;
  end;
end;

end.
