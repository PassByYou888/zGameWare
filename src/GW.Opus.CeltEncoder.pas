unit GW.Opus.CeltEncoder;

// CELT encoder (simplified port of libopus 1.5.2 celt/celt_encoder.c,
// float build). Produces standard CELT-only Opus frame payloads that are
// decodable by libopus: 48 kHz, frame sizes 2.5/5/10/20 ms, mono/stereo,
// configurable bitrate (CBR), configurable coded bandwidth.
//
// Simplifications that do not affect bitstream validity:
//   - constant bitrate, fixed payload size per frame (no VBR/CVBR)
//   - pitch postfilter disabled (its flag is explicitly coded as 0)
//   - transient switching disabled (all frames long blocks, isTransient=0)
//   - temporal VBR / TF analysis fixed to zero change flags
//   - spreading fixed to SPREAD_NORMAL, dynalloc offsets all zero
//   - alloc_trim fixed to 5
//   - stereo: no intensity stereo collapse (intensity=end), MS stereo only

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Opus.Types, GW.Opus.Tables, GW.Opus.EntCode, GW.Opus.Mdct,
  GW.Opus.QuantBands, GW.Opus.Bands, GW.Opus.Rate;

type
  TCeltEncoder = class
  public
    Fs: LongInt;
    Channels: LongInt;
    EndBand: LongInt;       // 13 (NB), 17 (WB), 19 (SWB), 21 (FB)
    Complexity: LongInt;    // kept < 8 so theta RDO is not used
    DisableInv: LongInt;
    OverlapBuf: array[0..1] of TSingleArray; // CELT_OVERLAP
    PreemphMem: array[0..1] of Single;
    OldBandE: TSingleArray;   // 2 * CELT_NB_EBANDS
    ErrorQ: TSingleArray;     // 2 * CELT_NB_EBANDS
    EnergyError: TSingleArray; // 2 * CELT_NB_EBANDS
    DelayedIntra: Single;
    Rng: LongWord;
    LastCodedBands: LongInt;
    constructor Create(AFs, AChannels: LongInt);
    procedure Reset;
    // Encode one frame. pcm holds interleaved Samples*Channels floats in
    // [-1, 1], where Samples = 120 shl LMv. Writes a CELT payload of exactly
    // payloadBytes bytes into payload (length >= payloadBytes) and returns
    // the number of payload bytes written, or a negative OPUS_* error.
    function EncodeFrame(const pcm: TSingleArray; LMv, payloadBytes: LongInt;
      var payload: TByteArray): LongInt;
  end;

implementation

uses
  Math;


const
  SPREAD_ICDF_ENC: array[0..3] of Byte = (25, 23, 2, 0);
  TRIM_ICDF_ENC: array[0..10] of Byte =
    (126, 124, 119, 109, 87, 41, 19, 9, 4, 2, 0);

constructor TCeltEncoder.Create(AFs, AChannels: LongInt);
begin
  inherited Create;
  Fs := AFs;
  Channels := AChannels;
  EndBand := CELT_NB_EBANDS;
  Complexity := 5;
  DisableInv := Ord(AChannels = 1);
  SetLength(OverlapBuf[0], CELT_OVERLAP);
  SetLength(OverlapBuf[1], CELT_OVERLAP);
  SetLength(OldBandE, 2 * CELT_NB_EBANDS);
  SetLength(ErrorQ, 2 * CELT_NB_EBANDS);
  SetLength(EnergyError, 2 * CELT_NB_EBANDS);
  Reset;
end;

procedure TCeltEncoder.Reset;
var
  i: LongInt;
begin
  for i := 0 to CELT_OVERLAP - 1 do
  begin
    OverlapBuf[0][i] := 0;
    OverlapBuf[1][i] := 0;
  end;
  PreemphMem[0] := 0;
  PreemphMem[1] := 0;
  for i := 0 to 2 * CELT_NB_EBANDS - 1 do
  begin
    OldBandE[i] := 0;
    ErrorQ[i] := 0;
    EnergyError[i] := 0;
  end;
  DelayedIntra := 1.0;
  Rng := 0;
  LastCodedBands := 0;
end;

function TCeltEncoder.EncodeFrame(const pcm: TSingleArray; LMv, payloadBytes: LongInt;
  var payload: TByteArray): LongInt;
var
  M, N, ch, i, c, j, bi, ans: LongInt;
  maxAbs, xv, mem: Single;
  silence, tp, codedBands, intensity, dualStereo, allocTrim, spreadDecision: LongInt;
  totalBits, budget, tellTf, logp, tfSelectRsv, curr, tfChanged: LongInt;
  dynallocLogp, dynLoopLogp, width, quanta, totalBits3: LongInt;
  bits, balance, signalBandwidth: LongInt;
  antiCollapseRsv, shortBlocks, antiCollapseOn: LongInt;
  inBuf: array[0..1] of TSingleArray;
  freq, Xnorm, bandE, bandLogE, eBandsLocal: TSingleArray;
  tfRes, offsets, cap, pulses, fineQuant, finePriority: TIntArray;
  collapseMasks: GW.Opus.Types.TByteArray;
  tmpArr, tmpOut: TSingleArray;
  enc: TECEnc;
  ecWrap: TECState;
  seed: LongWord;
begin
  if (payloadBytes < 2) or (payloadBytes > 1275) then Exit(OPUS_BAD_ARG);
  if LMv < 0 then Exit(OPUS_BAD_ARG);
  if LMv > CELT_MAX_LM then Exit(OPUS_BAD_ARG);
  M := 1 shl LMv;
  N := CELT_SHORT_MDCT_SIZE shl LMv;
  if Length(pcm) < N * Channels then Exit(OPUS_BAD_ARG);
  if Length(payload) < payloadBytes then Exit(OPUS_BUFFER_TOO_SMALL);

  ec_enc_init(enc, @payload[0], LongWord(payloadBytes));

  // Silence detection (matches libopus float build with lsb_depth=24).
  maxAbs := 0;
  for i := 0 to N * Channels - 1 do
  begin
    xv := Abs(pcm[i]);
    if xv > maxAbs then maxAbs := xv;
  end;
  if maxAbs <= 1.0 / 16777216.0 then silence := 1 else silence := 0;
  ec_enc_bit_logp(enc, silence, 15);
  if silence <> 0 then
  begin
    for i := 0 to Channels * CELT_NB_EBANDS - 1 do OldBandE[i] := -28.0;
    ec_enc_done(enc);
    Exit(payloadBytes);
  end;

  totalBits := payloadBytes * 8;
  budget := totalBits;

  // Pitch postfilter flag (disabled, coded as 0 when enough bits remain).
  if ec_tell(enc) + 16 <= totalBits then
    ec_enc_bit_logp(enc, 0, 1);

  // Pre-emphasis and overlap assembly for the 48 kHz fast path.
  for ch := 0 to Channels - 1 do
  begin
    SetLength(inBuf[ch], N + CELT_OVERLAP);
    for i := 0 to CELT_OVERLAP - 1 do
      inBuf[ch][i] := OverlapBuf[ch][i];
    mem := PreemphMem[ch];
    for i := 0 to N - 1 do
    begin
      xv := pcm[i * Channels + ch] * 32768.0;
      inBuf[ch][CELT_OVERLAP + i] := xv - mem;
      mem := OPUS_PREEMPH0 * xv;
    end;
    PreemphMem[ch] := mem;
    for i := 0 to CELT_OVERLAP - 1 do
      OverlapBuf[ch][i] := inBuf[ch][N + i];
  end;

  // MDCT of the long block (isTransient is fixed to 0).
  SetLength(freq, Channels * N);
  for ch := 0 to Channels - 1 do
    MdctForward(inBuf[ch], 0, freq, ch * N, CELT_OVERLAP, CELT_MAX_LM - LMv, 1);

  // Band energies and log energies.
  SetLength(bandE, 2 * CELT_NB_EBANDS);
  SetLength(bandLogE, 2 * CELT_NB_EBANDS);
  for i := 0 to 2 * CELT_NB_EBANDS - 1 do
  begin
    bandE[i] := 0;
    bandLogE[i] := 0;
  end;
  compute_band_energies(freq, bandE, EndBand, Channels, LMv);
  amp2Log2(EndBand, EndBand, Channels, bandE, bandLogE);
  SetLength(eBandsLocal, 2 * CELT_NB_EBANDS);
  for i := 0 to 2 * CELT_NB_EBANDS - 1 do eBandsLocal[i] := bandLogE[i];

  // Bias coarse energy quantization toward the previous error on stable bands.
  for ch := 0 to Channels - 1 do
    for i := 0 to EndBand - 1 do
      if Abs(eBandsLocal[i + ch * CELT_NB_EBANDS] - OldBandE[i + ch * CELT_NB_EBANDS]) < 2.0 then
        eBandsLocal[i + ch * CELT_NB_EBANDS] :=
          eBandsLocal[i + ch * CELT_NB_EBANDS] -
          0.25 * EnergyError[i + ch * CELT_NB_EBANDS];

  // Normalised MDCTs.
  SetLength(Xnorm, Channels * N);
  for i := 0 to Channels * N - 1 do Xnorm[i] := 0;
  normalise_bands(freq, Xnorm, bandE, EndBand, Channels, M);

  // Transient flag: this simplified encoder always uses long blocks.
  if (LMv > 0) and (ec_tell(enc) + 3 <= totalBits) then
    ec_enc_bit_logp(enc, 0, 3);

  // Coarse energy (includes the intra-energy flag).
  if Complexity >= 4 then tp := 1 else tp := 0;
  quant_coarse_energy(0, EndBand, EndBand, eBandsLocal, OldBandE, budget,
    ErrorQ, enc, Channels, LMv, payloadBytes, 0, DelayedIntra, tp, 0, 0);

  // Temporal resolution: all zero change flags, tf_select=0.
  SetLength(tfRes, CELT_NB_EBANDS);
  for i := 0 to CELT_NB_EBANDS - 1 do tfRes[i] := 0;
  logp := 4;
  tellTf := ec_tell(enc);
  if (LMv > 0) and (tellTf + logp + 1 <= budget) then tfSelectRsv := 1 else tfSelectRsv := 0;
  budget := budget - tfSelectRsv;
  curr := 0;
  tfChanged := 0;
  for i := 0 to EndBand - 1 do
  begin
    if tellTf + logp <= budget then
    begin
      ec_enc_bit_logp(enc, tfRes[i] xor curr, LongWord(logp));
      tellTf := ec_tell(enc);
      curr := tfRes[i];
      tfChanged := tfChanged or curr;
    end;
    if tfChanged <> 0 then ; // keep compiler quiet
    logp := 5;
  end;
  budget := budget + tfSelectRsv;
  // tf_select is only coded when it changes the resolution (never for all-zero flags).

  // Spreading decision (fixed to normal).
  if ec_tell(enc) + 4 <= totalBits then
  begin
    spreadDecision := SPREAD_NORMAL;
    ec_enc_icdf(enc, spreadDecision, @SPREAD_ICDF_ENC[0], 5);
  end
  else
    spreadDecision := SPREAD_NORMAL;

  // Caps and dynalloc (all offsets zero, flags explicitly coded).
  SetLength(cap, CELT_NB_EBANDS);
  init_caps(cap, LMv, Channels);
  SetLength(offsets, CELT_NB_EBANDS);
  for i := 0 to CELT_NB_EBANDS - 1 do offsets[i] := 0;
  dynallocLogp := 6;
  totalBits3 := totalBits shl BITRES;
  tellTf := LongInt(ec_tell_frac_enc(enc));
  for bi := 0 to EndBand - 1 do
  begin
    width := Channels * (OPUS_EBAND5MS[bi + 1] - OPUS_EBAND5MS[bi]) shl LMv;
    quanta := IMIN(width shl BITRES, IMAX(6 shl BITRES, width));
    dynLoopLogp := dynallocLogp;
    if (tellTf + (dynLoopLogp shl BITRES) < totalBits3) and (cap[bi] > 0) then
    begin
      ec_enc_bit_logp(enc, 0, LongWord(dynLoopLogp));
      tellTf := LongInt(ec_tell_frac_enc(enc));
    end;
    if quanta = 0 then ; // quanta unused when no boosting
  end;

  // Allocation trim.
  allocTrim := 5;
  if LongInt(ec_tell_frac_enc(enc)) + (6 shl BITRES) <= totalBits3 then
    ec_enc_icdf(enc, allocTrim, @TRIM_ICDF_ENC[0], 7);

  // Bit allocation budget in 1/8 bits.
  bits := (totalBits shl BITRES) - LongInt(ec_tell_frac_enc(enc)) - 1;
  antiCollapseRsv := 0; // isTransient is always 0
  bits := bits - antiCollapseRsv;

  if Channels = 2 then intensity := EndBand else intensity := 0;
  dualStereo := 0;
  signalBandwidth := EndBand - 1;
  SetLength(pulses, CELT_NB_EBANDS);
  SetLength(fineQuant, CELT_NB_EBANDS);
  SetLength(finePriority, CELT_NB_EBANDS);
  for i := 0 to CELT_NB_EBANDS - 1 do
  begin
    pulses[i] := 0;
    fineQuant[i] := 0;
    finePriority[i] := 0;
  end;
  balance := 0;
  ecWrap.isEnc := True;
  ecWrap.enc := enc;
  codedBands := clt_compute_allocation(0, EndBand, offsets, cap, allocTrim,
    intensity, dualStereo, bits, balance, pulses, fineQuant, finePriority,
    Channels, LMv, ecWrap, 1, 0, signalBandwidth);
  enc := ecWrap.enc;

  quant_fine_energy(0, EndBand, OldBandE, ErrorQ, fineQuant, enc, Channels);

  // Residual quantization.
  shortBlocks := 0;
  SetLength(collapseMasks, CELT_NB_EBANDS * Channels);
  for i := 0 to Length(collapseMasks) - 1 do collapseMasks[i] := 0;
  seed := Rng;
  ecWrap.enc := enc;
  quant_all_bands(1, 0, EndBand, Xnorm, Channels, collapseMasks, bandE, pulses,
    shortBlocks, spreadDecision, dualStereo, intensity, tfRes,
    totalBits shl BITRES - antiCollapseRsv, balance, ecWrap, LMv, codedBands,
    seed, Complexity, DisableInv);
  Rng := seed;

  // No anti-collapse bits are written because antiCollapseRsv = 0.
  antiCollapseOn := 0;
  if antiCollapseOn <> 0 then ;

  quant_energy_finalise(0, EndBand, OldBandE, ErrorQ, fineQuant, finePriority,
    totalBits - ec_tell(ecWrap.enc), ecWrap.enc, Channels);

  // Update the energy quantization error memory.
  for i := 0 to Channels * CELT_NB_EBANDS - 1 do
  begin
    if ErrorQ[i] > 0.5 then EnergyError[i] := 0.5
    else if ErrorQ[i] < -0.5 then EnergyError[i] := -0.5
    else EnergyError[i] := ErrorQ[i];
  end;

  if codedBands < 0 then codedBands := 0;
  LastCodedBands := codedBands;

  ec_enc_done(ecWrap.enc);
  ans := payloadBytes;
  Result := ans;
end;

end.
