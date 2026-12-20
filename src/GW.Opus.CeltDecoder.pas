unit GW.Opus.CeltDecoder;

// CELT decoder (port of libopus 1.5.2 celt/celt_decoder.c, float build).
// Supports the standard 48 kHz CELT-only Opus mode: frame sizes 2.5/5/10/20 ms
// (LM 0..3), mono and stereo streams, 1 or 2 output channels.
// Packet loss concealment uses the noise-based CNG branch of libopus; the
// pitch/LPC extrapolation branch and the deep-PLC network are not ported.

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface
uses
  Z.Core, GW.Opus.Types, GW.Opus.Tables, GW.Opus.EntCode, GW.Opus.QuantBands,
  GW.Opus.Bands, GW.Opus.Rate, GW.Opus.Mdct, GW.Opus.VQ;

type
  TCeltDecoder = class
  public
    channels: LongInt;          // number of output channels (CC), 1 or 2
    stream_channels: LongInt;   // coded stream channels (C), set per packet
    startBand: LongInt;         // start band (start=0 for CELT-only Opus)
    endBand: LongInt;           // end band (1..21, from Opus bandwidth)
    disableInv: LongInt;        // phase inversion disable flag
    decodeMem: array[0..1] of TSingleArray; // DECODE_BUFFER_SIZE + CELT_OVERLAP
    preemphMemD: array[0..1] of Single;
    oldBandE: TSingleArray;       // 2 * CELT_NB_EBANDS
    oldLogE: TSingleArray;        // 2 * CELT_NB_EBANDS
    oldLogE2: TSingleArray;       // 2 * CELT_NB_EBANDS
    backgroundLogE: TSingleArray; // 2 * CELT_NB_EBANDS
    rng: LongWord;
    postfilterPeriod: LongInt;
    postfilterPeriodOld: LongInt;
    postfilterGain: Single;
    postfilterGainOld: Single;
    postfilterTapset: LongInt;
    postfilterTapsetOld: LongInt;
    lossDuration: LongInt;
    skipPlc: LongInt;
    prefilterAndFold: Boolean;
    constructor Create(AChannels: LongInt);
    procedure Reset;
    // Decode one CELT frame. data/len is the CELT payload (already stripped
    // of the Opus TOC byte). frameSize is in samples at 48 kHz (120..960).
    // pcm is returned interleaved, length frameSize * channels.
    function Decode(const data: PByte; len, frameSize: LongInt;
      var pcm: TSingleArray): LongInt;
    // Decode with packet loss (no payload).
    function DecodeLost(frameSize: LongInt; var pcm: TSingleArray): LongInt;
  private
    procedure ShiftDecodeMem(N: LongInt);
    procedure DoPrefilterAndFold(N: LongInt);
    procedure Synthesis(const X: TSingleArray; outBase: LongInt; endBandEff: LongInt;
      startB, endB, C, LMv, isTransient, silence: LongInt);
    procedure Deemphasis(N: LongInt; outBase: LongInt; var pcm: TSingleArray);
  end;

implementation
uses
  SysUtils;



const
  SPREAD_ICDF: array[0..3] of Byte = (25, 23, 2, 0);
  TAPSET_ICDF: array[0..2] of Byte = (2, 1, 0);
  TRIM_ICDF: array[0..10] of Byte =
    (126, 124, 119, 109, 87, 41, 19, 9, 4, 2, 0);

  // celt.c tf_select_table[4][8]
  TF_SELECT_TABLE: array[0..3, 0..7] of LongInt =
    ((0, -1, 0, -1, 0, -1, 0, -1),
     (0, -1, 0, -2, 1, 0, 1, -1),
     (0, -2, 0, -3, 2, 0, 1, -1),
     (0, -2, 0, -3, 3, 0, 1, -1));

  COMB_GAINS: array[0..2, 0..2] of Single =
    ((0.3066406250, 0.2170410156, 0.1296386719),
     (0.4638671875, 0.2680664062, 0.0),
     (0.7998046875, 0.1000976562, 0.0));

procedure CombFilterConst(var y: TSingleArray; yBase: LongInt;
  const x: TSingleArray; xBase: LongInt; T, N: LongInt;
  g10, g11, g12: Single);
var
  i, xi, yi: LongInt;
  x0, x1, x2, x3, x4: Single;
begin
  xi := xBase;
  yi := yBase;
  x4 := x[xi - T - 2];
  x3 := x[xi - T - 1];
  x2 := x[xi - T];
  x1 := x[xi - T + 1];
  for i := 0 to N - 1 do
  begin
    x0 := x[xi + i - T + 2];
    y[yi + i] := x[xi + i] + g10 * x2 + g11 * (x1 + x3) + g12 * (x0 + x4);
    x4 := x3;
    x3 := x2;
    x2 := x1;
    x1 := x0;
  end;
end;

// Port of comb_filter() from celt/celt.c (float build). x and y may be the
// same array at the same base (in-place post-filter, recursive).
procedure CombFilter(var y: TSingleArray; yBase: LongInt;
  const x: TSingleArray; xBase: LongInt; T0, T1, N: LongInt;
  g0, g1: Single; tapset0, tapset1: LongInt;
  useWindow: Boolean; overlap: LongInt);
var
  i, xi, yi: LongInt;
  g00, g01, g02, g10, g11, g12: Single;
  x0, x1, x2, x3, x4, f: Single;
  sameArray: Boolean;
begin
  sameArray := (Pointer(@y[0]) = Pointer(@x[0])) and (yBase = xBase);
  if (g0 = 0) and (g1 = 0) then
  begin
    if not sameArray then
      for i := 0 to N - 1 do y[yBase + i] := x[xBase + i];
    Exit;
  end;
  if T0 < COMBFILTER_MINPERIOD then T0 := COMBFILTER_MINPERIOD;
  if T1 < COMBFILTER_MINPERIOD then T1 := COMBFILTER_MINPERIOD;
  g00 := g0 * COMB_GAINS[tapset0][0];
  g01 := g0 * COMB_GAINS[tapset0][1];
  g02 := g0 * COMB_GAINS[tapset0][2];
  g10 := g1 * COMB_GAINS[tapset1][0];
  g11 := g1 * COMB_GAINS[tapset1][1];
  g12 := g1 * COMB_GAINS[tapset1][2];
  xi := xBase;
  yi := yBase;
  x1 := x[xi - T1 + 1];
  x2 := x[xi - T1];
  x3 := x[xi - T1 - 1];
  x4 := x[xi - T1 - 2];
  if (g0 = g1) and (T0 = T1) and (tapset0 = tapset1) then
    overlap := 0;
  if not useWindow then overlap := 0;
  for i := 0 to overlap - 1 do
  begin
    x0 := x[xi + i - T1 + 2];
    f := OPUS_WINDOW120[i] * OPUS_WINDOW120[i];
    y[yi + i] := x[xi + i]
      + ((1 - f) * g00) * x[xi + i - T0]
      + ((1 - f) * g01) * (x[xi + i - T0 + 1] + x[xi + i - T0 - 1])
      + ((1 - f) * g02) * (x[xi + i - T0 + 2] + x[xi + i - T0 - 2])
      + (f * g10) * x2
      + (f * g11) * (x1 + x3)
      + (f * g12) * (x0 + x4);
    x4 := x3;
    x3 := x2;
    x2 := x1;
    x1 := x0;
  end;
  if g1 = 0 then
  begin
    if not sameArray then
      for i := overlap to N - 1 do y[yi + i] := x[xi + i];
    Exit;
  end;
  CombFilterConst(y, yi + overlap, x, xi + overlap, T1, N - overlap, g10, g11, g12);
end;

procedure TfDecode(startB, endB, isTransient, LMv: LongInt;
  var tfRes: TIntArray; var dec: TECDec);
var
  i, curr, tfSelect, tfSelectRsv, tfChanged, logp: LongInt;
  budget, tell: LongWord;
begin
  budget := dec.storage * 8;
  tell := ec_tell(dec);
  if isTransient <> 0 then logp := 2 else logp := 4;
  if (LMv > 0) and (tell + LongWord(logp + 1) <= budget) then
    tfSelectRsv := 1
  else
    tfSelectRsv := 0;
  budget := budget - LongWord(tfSelectRsv);
  tfChanged := 0;
  curr := 0;
  for i := startB to endB - 1 do
  begin
    if tell + LongWord(logp) <= budget then
    begin
      if ec_dec_bit_logp(dec, logp) <> 0 then curr := curr xor 1;
      tell := ec_tell(dec);
      tfChanged := tfChanged or curr;
    end;
    tfRes[i] := curr;
    if isTransient <> 0 then logp := 4 else logp := 5;
  end;
  tfSelect := 0;
  if (tfSelectRsv <> 0) and
    (TF_SELECT_TABLE[LMv][4 * isTransient + 0 + tfChanged] <>
     TF_SELECT_TABLE[LMv][4 * isTransient + 2 + tfChanged]) then
  begin
    tfSelect := ec_dec_bit_logp(dec, 1);
  end;
  for i := startB to endB - 1 do
    tfRes[i] := TF_SELECT_TABLE[LMv][4 * isTransient + 2 * tfSelect + tfRes[i]];
end;

constructor TCeltDecoder.Create(AChannels: LongInt);
begin
  inherited Create;
  if (AChannels < 1) or (AChannels > 2) then
    raise Core_Exception.Create('TCeltDecoder: channels must be 1 or 2');
  channels := AChannels;
  stream_channels := AChannels;
  startBand := 0;
  endBand := CELT_NB_EBANDS;
  disableInv := Ord(AChannels = 1);
  SetLength(decodeMem[0], DECODE_BUFFER_SIZE + CELT_OVERLAP);
  SetLength(decodeMem[1], DECODE_BUFFER_SIZE + CELT_OVERLAP);
  SetLength(oldBandE, 2 * CELT_NB_EBANDS);
  SetLength(oldLogE, 2 * CELT_NB_EBANDS);
  SetLength(oldLogE2, 2 * CELT_NB_EBANDS);
  SetLength(backgroundLogE, 2 * CELT_NB_EBANDS);
  Reset;
end;

procedure TCeltDecoder.Reset;
var
  k: LongInt;
begin
  FillChar(decodeMem[0][0], Length(decodeMem[0]) * SizeOf(Single), 0);
  FillChar(decodeMem[1][0], Length(decodeMem[1]) * SizeOf(Single), 0);
  preemphMemD[0] := 0;
  preemphMemD[1] := 0;
  for k := 0 to Length(oldBandE) - 1 do
  begin
    oldBandE[k] := 0;
    oldLogE[k] := -28.0;
    oldLogE2[k] := -28.0;
    backgroundLogE[k] := 0;
  end;
  rng := 0;
  postfilterPeriod := 0;
  postfilterPeriodOld := 0;
  postfilterGain := 0;
  postfilterGainOld := 0;
  postfilterTapset := 0;
  postfilterTapsetOld := 0;
  lossDuration := 0;
  skipPlc := 1;
  prefilterAndFold := False;
end;

procedure TCeltDecoder.ShiftDecodeMem(N: LongInt);
var
  c, k, total: LongInt;
begin
  total := DECODE_BUFFER_SIZE - N + CELT_OVERLAP;
  for c := 0 to channels - 1 do
    for k := 0 to total - 1 do
      decodeMem[c][k] := decodeMem[c][k + N];
end;

procedure TCeltDecoder.DoPrefilterAndFold(N: LongInt);
var
  c, i, base: LongInt;
  etmp: TSingleArray;
begin
  SetLength(etmp, CELT_OVERLAP);
  base := DECODE_BUFFER_SIZE - N;
  for c := 0 to channels - 1 do
  begin
    CombFilter(etmp, 0, decodeMem[c], base, postfilterPeriodOld, postfilterPeriod,
      CELT_OVERLAP, -postfilterGainOld, -postfilterGain,
      postfilterTapsetOld, postfilterTapset, False, 0);
    for i := 0 to (CELT_OVERLAP shr 1) - 1 do
      decodeMem[c][base + i] :=
        OPUS_WINDOW120[i] * etmp[CELT_OVERLAP - 1 - i] +
        OPUS_WINDOW120[CELT_OVERLAP - i - 1] * etmp[i];
  end;
end;

procedure TCeltDecoder.Deemphasis(N: LongInt; outBase: LongInt; var pcm: TSingleArray);
var
  c, j, base: LongInt;
  m, tmp: Single;
begin
  for c := 0 to channels - 1 do
  begin
    base := outBase;
    m := preemphMemD[c];
    for j := 0 to N - 1 do
    begin
      tmp := decodeMem[c][base + j] + VERY_SMALL_F + m;
      m := OPUS_PREEMPH0 * tmp;
      pcm[j * channels + c] := tmp * (1.0 / 32768.0);
    end;
    preemphMemD[c] := m;
  end;
end;

procedure TCeltDecoder.Synthesis(const X: TSingleArray; outBase: LongInt; endBandEff: LongInt;
  startB, endB, C, LMv, isTransient, silence: LongInt);
var
  N, M, B, NB, shift, ch, i, blk: LongInt;
  freq, freq2, tmpX: TSingleArray;
begin
  N := CELT_SHORT_MDCT_SIZE shl LMv;
  M := 1 shl LMv;
  SetLength(freq, N);
  SetLength(freq2, N);
  SetLength(tmpX, N);
  if isTransient <> 0 then
  begin
    B := M;
    NB := CELT_SHORT_MDCT_SIZE;
    shift := CELT_MAX_LM;
  end
  else
  begin
    B := 1;
    NB := CELT_SHORT_MDCT_SIZE shl LMv;
    shift := CELT_MAX_LM - LMv;
  end;

  if (channels = 2) and (C = 1) then
  begin
    // Mono stream decoded to stereo: both output channels get channel 0.
    for i := 0 to N - 1 do tmpX[i] := X[i];
    denormalise_bands(tmpX, freq, oldBandE, 0, startB, endBandEff, M, 1, silence);
    for i := 0 to N - 1 do freq2[i] := freq[i];
    for blk := 0 to B - 1 do
      MdctBackward(freq2, blk, decodeMem[0], outBase + NB * blk, CELT_OVERLAP, shift, B);
    for blk := 0 to B - 1 do
      MdctBackward(freq, blk, decodeMem[1], outBase + NB * blk, CELT_OVERLAP, shift, B);
  end
  else if (channels = 1) and (C = 2) then
  begin
    // Stereo stream downmixed to mono.
    for i := 0 to N - 1 do tmpX[i] := X[i];
    denormalise_bands(tmpX, freq, oldBandE, 0, startB, endBandEff, M, 1, silence);
    for i := 0 to N - 1 do tmpX[i] := X[N + i];
    denormalise_bands(tmpX, freq2, oldBandE, CELT_NB_EBANDS, startB, endBandEff, M, 1, silence);
    for i := 0 to N - 1 do freq[i] := 0.5 * freq[i] + 0.5 * freq2[i];
    for blk := 0 to B - 1 do
      MdctBackward(freq, blk, decodeMem[0], outBase + NB * blk, CELT_OVERLAP, shift, B);
  end
  else
  begin
    for ch := 0 to channels - 1 do
    begin
      for i := 0 to N - 1 do tmpX[i] := X[ch * N + i];
      denormalise_bands(tmpX, freq, oldBandE, ch * CELT_NB_EBANDS, startB, endBandEff, M, 1, silence);
      for blk := 0 to B - 1 do
        MdctBackward(freq, blk, decodeMem[ch], outBase + NB * blk, CELT_OVERLAP, shift, B);
    end;
  end;
  if endB <> 0 then ;
end;

function TCeltDecoder.DecodeLost(frameSize: LongInt; var pcm: TSingleArray): LongInt;
var
  LMv, M, N, c, i, j, blen, boffs, effEnd, v: LongInt;
  decay, tmp: Single;
  seed: LongWord;
  X: TSingleArray;
begin
  LMv := 0;
  while (LMv <= CELT_MAX_LM) and ((CELT_SHORT_MDCT_SIZE shl LMv) <> frameSize) do
    Inc(LMv);
  if LMv > CELT_MAX_LM then Exit(OPUS_BAD_ARG);
  M := 1 shl LMv;
  N := CELT_SHORT_MDCT_SIZE shl LMv;

  effEnd := IMAX(startBand, IMIN(endBand, CELT_EFF_EBANDS));
  SetLength(X, channels * N);
  for i := 0 to channels * N - 1 do X[i] := 0;

  ShiftDecodeMem(N);
  if prefilterAndFold then
    DoPrefilterAndFold(N);

  if lossDuration = 0 then decay := 1.5 else decay := 0.5;
  for c := 0 to channels - 1 do
    for i := startBand to endBand - 1 do
    begin
      tmp := oldBandE[c * CELT_NB_EBANDS + i] - decay;
      if backgroundLogE[c * CELT_NB_EBANDS + i] > tmp then
        tmp := backgroundLogE[c * CELT_NB_EBANDS + i];
      oldBandE[c * CELT_NB_EBANDS + i] := tmp;
    end;
  seed := rng;
  for c := 0 to channels - 1 do
    for i := startBand to effEnd - 1 do
    begin
      boffs := N * c + (OPUS_EBAND5MS[i] shl LMv);
      blen := (OPUS_EBAND5MS[i + 1] - OPUS_EBAND5MS[i]) shl LMv;
      for j := 0 to blen - 1 do
      begin
        seed := IMUL32(seed, 1664525) + 1013904223;
        v := LongInt(seed shr 20);
        if v > 2047 then v := v - 4096;
        X[boffs + j] := v;
      end;
      renormalise_vector(X, boffs, blen, 1.0);
    end;
  rng := seed;
  Synthesis(X, DECODE_BUFFER_SIZE - N, effEnd, startBand, endBand,
    channels, LMv, 0, 0);
  prefilterAndFold := False;
  skipPlc := 1;

  lossDuration := IMIN(10000, lossDuration + M);
  SetLength(pcm, N * channels);
  Deemphasis(N, DECODE_BUFFER_SIZE - N, pcm);
  Result := N;
end;

function TCeltDecoder.Decode(const data: PByte; len, frameSize: LongInt;
  var pcm: TSingleArray): LongInt;
var
  LMv, M, N, C, CC, startB, endB, effEnd: LongInt;
  i, ch, bi, codedBands, allocTrim: LongInt;
  isTransient, shortBlocks, intraEner, silence: LongInt;
  antiCollapseRsv, antiCollapseOn: LongInt;
  spreadDecision, pfPitch, pfTapset, dynallocLogp: LongInt;
  width, quanta, dynLoopLogp, boost: LongInt;
  totalBits, tell, bits, balance: LongInt;
  intensity, dualStereo: LongInt;
  pfGain, safety, missing, slope, e0, e1, e2, maxBackgroundIncrease: Single;
  dec: TECDec;
  ec: TECState;
  X: TSingleArray;
  tfRes, offsets, fineQuant, pulses, cap, finePriority: TIntArray;
  collapseMasks: GW.Opus.Types.TByteArray;
  seed: LongWord;
  base: LongInt;
begin
  if (len < 0) or (len > 1275) then Exit(OPUS_BAD_ARG);
  if data = nil then Exit(DecodeLost(frameSize, pcm));
  LMv := 0;
  while (LMv <= CELT_MAX_LM) and ((CELT_SHORT_MDCT_SIZE shl LMv) <> frameSize) do
    Inc(LMv);
  if LMv > CELT_MAX_LM then Exit(OPUS_BAD_ARG);
  M := 1 shl LMv;
  N := CELT_SHORT_MDCT_SIZE shl LMv;
  CC := channels;
  C := stream_channels;
  startB := startBand;
  endB := endBand;
  effEnd := IMIN(endB, CELT_EFF_EBANDS);

  if len <= 1 then
  begin
    // libopus treats payloads shorter than 2 bytes as a lost/DTX frame.
    Result := DecodeLost(frameSize, pcm);
    Exit;
  end;

  if lossDuration = 0 then skipPlc := 0;

  ec_dec_init(dec, data, len);

  if C = 1 then
    for i := 0 to CELT_NB_EBANDS - 1 do
      if oldBandE[CELT_NB_EBANDS + i] > oldBandE[i] then
        oldBandE[i] := oldBandE[CELT_NB_EBANDS + i];

  totalBits := len * 8;
  tell := ec_tell(dec);

  if tell >= totalBits then silence := 1
  else if tell = 1 then silence := ec_dec_bit_logp(dec, 15)
  else silence := 0;

  if silence <> 0 then
  begin
    tell := len * 8;
    // Pretend we've read all remaining bits.
    dec.nbits_total := dec.nbits_total + (tell - ec_tell(dec));
  end;

  pfGain := 0;
  pfPitch := 0;
  pfTapset := 0;
  if (startB = 0) and (tell + 16 <= totalBits) then
  begin
    if ec_dec_bit_logp(dec, 1) <> 0 then
    begin
      bi := ec_dec_uint(dec, 6);
      pfPitch := (16 shl bi) + LongInt(ec_dec_bits(dec, LongWord(4 + bi))) - 1;
      i := ec_dec_bits(dec, 3); // qg
      if ec_tell(dec) + 2 <= totalBits then
        pfTapset := ec_dec_icdf(dec, @TAPSET_ICDF[0], 2);
      pfGain := 0.09375 * (i + 1);
    end;
    tell := ec_tell(dec);
  end;

  if (LMv > 0) and (tell + 3 <= totalBits) then
  begin
    isTransient := ec_dec_bit_logp(dec, 3);
    tell := ec_tell(dec);
  end
  else
    isTransient := 0;

  if isTransient <> 0 then shortBlocks := M else shortBlocks := 0;

  if tell + 3 <= totalBits then intraEner := ec_dec_bit_logp(dec, 3)
  else intraEner := 0;

  // Recovering from packet loss: keep the energy predictor safe.
  if (intraEner = 0) and (lossDuration <> 0) then
  begin
    for ch := 0 to 1 do
    begin
      if LMv = 0 then safety := 1.5
      else if LMv = 1 then safety := 0.5
      else safety := 0;
      missing := IMIN(10, lossDuration shr LMv);
      for i := startB to endB - 1 do
      begin
        e0 := oldBandE[ch * CELT_NB_EBANDS + i];
        e1 := oldLogE[ch * CELT_NB_EBANDS + i];
        e2 := oldLogE2[ch * CELT_NB_EBANDS + i];
        if e0 < MAX_F(e1, e2) then
        begin
          slope := MAX_F(e1 - e0, 0.5 * (e2 - e0));
          if slope < 0 then slope := 0;
          e0 := e0 - (1 + missing) * slope;
          if e0 < -20.0 then e0 := -20.0;
          oldBandE[ch * CELT_NB_EBANDS + i] := e0;
        end
        else
          oldBandE[ch * CELT_NB_EBANDS + i] := MIN_F(MIN_F(e0, e1), e2);
        oldBandE[ch * CELT_NB_EBANDS + i] := oldBandE[ch * CELT_NB_EBANDS + i] - safety;
      end;
    end;
  end;

  unquant_coarse_energy(startB, endB, oldBandE, intraEner, dec, C, LMv);

  SetLength(tfRes, CELT_NB_EBANDS);
  for i := 0 to CELT_NB_EBANDS - 1 do tfRes[i] := 0;
  TfDecode(startB, endB, isTransient, LMv, tfRes, dec);

  tell := ec_tell(dec);
  spreadDecision := SPREAD_NORMAL;
  if tell + 4 <= totalBits then
    spreadDecision := ec_dec_icdf(dec, @SPREAD_ICDF[0], 5);

  SetLength(cap, CELT_NB_EBANDS);
  init_caps(cap, LMv, C);

  SetLength(offsets, CELT_NB_EBANDS);
  for i := 0 to CELT_NB_EBANDS - 1 do offsets[i] := 0;

  dynallocLogp := 6;
  totalBits := totalBits shl BITRES;
  tell := LongInt(ec_tell_frac(dec));
  for bi := startB to endB - 1 do
  begin
    width := C * (OPUS_EBAND5MS[bi + 1] - OPUS_EBAND5MS[bi]) shl LMv;
    quanta := IMIN(width shl BITRES, IMAX(6 shl BITRES, width));
    dynLoopLogp := dynallocLogp;
    boost := 0;
    while (tell + (dynLoopLogp shl BITRES) < totalBits) and (boost < cap[bi]) do
    begin
      if ec_dec_bit_logp(dec, dynLoopLogp) = 0 then
    begin
      tell := LongInt(ec_tell_frac(dec));
      Break;
    end;
      tell := LongInt(ec_tell_frac(dec));
      Inc(boost, quanta);
      totalBits := totalBits - quanta;
      dynLoopLogp := 1;
    end;
    offsets[bi] := boost;
    if boost > 0 then dynallocLogp := IMAX(2, dynallocLogp - 1);
  end;

  SetLength(fineQuant, CELT_NB_EBANDS);
  for i := 0 to CELT_NB_EBANDS - 1 do fineQuant[i] := 0;
  if tell + (6 shl BITRES) <= totalBits then
    allocTrim := ec_dec_icdf(dec, @TRIM_ICDF[0], 7)
  else
    allocTrim := 5;

  bits := ((len * 8) shl BITRES) - LongInt(ec_tell_frac(dec)) - 1;
  if (isTransient <> 0) and (LMv >= 2) and (bits >= ((LMv + 2) shl BITRES)) then
    antiCollapseRsv := 1 shl BITRES
  else
    antiCollapseRsv := 0;
  bits := bits - antiCollapseRsv;

  SetLength(pulses, CELT_NB_EBANDS);
  SetLength(finePriority, CELT_NB_EBANDS);
  for i := 0 to CELT_NB_EBANDS - 1 do
  begin
    pulses[i] := 0;
    finePriority[i] := 0;
  end;

  ec.isEnc := False;
  ec.dec := dec;
  intensity := 0;
  dualStereo := 0;
  balance := 0;
  codedBands := clt_compute_allocation(startB, endB, offsets, cap, allocTrim,
    intensity, dualStereo, bits, balance, pulses, fineQuant, finePriority,
    C, LMv, ec, 0, 0, 0);

  unquant_fine_energy(startB, endB, oldBandE, fineQuant, ec.dec, C);

  ShiftDecodeMem(N);

  SetLength(collapseMasks, C * CELT_NB_EBANDS);
  for i := 0 to Length(collapseMasks) - 1 do collapseMasks[i] := 0;
  SetLength(X, C * N);
  for i := 0 to Length(X) - 1 do X[i] := 0;
  seed := rng;

  quant_all_bands(0, startB, endB, X, C, collapseMasks, oldBandE, pulses,
    shortBlocks, spreadDecision, dualStereo, intensity, tfRes,
    len * (8 shl BITRES) - antiCollapseRsv, balance, ec, LMv, codedBands,
    seed, 0, disableInv);

  antiCollapseOn := 0;
  if antiCollapseRsv > 0 then
    antiCollapseOn := ec_dec_bits(ec.dec, 1);

  unquant_energy_finalise(startB, endB, oldBandE, fineQuant, finePriority,
    len * 8 - ec_tell(ec.dec), ec.dec, C);

  if antiCollapseOn <> 0 then
    anti_collapse(0, X, collapseMasks, LMv, C, N, startB, endB,
      oldBandE, oldLogE, oldLogE2, pulses, seed);

  if silence <> 0 then
    for i := 0 to C * CELT_NB_EBANDS - 1 do
      oldBandE[i] := -28.0;

  if prefilterAndFold then
    DoPrefilterAndFold(N);

  Synthesis(X, DECODE_BUFFER_SIZE - N, effEnd, startB, endB, C, LMv, isTransient, silence);

  base := DECODE_BUFFER_SIZE - N;
  for ch := 0 to CC - 1 do
  begin
    if postfilterPeriod < COMBFILTER_MINPERIOD then
      postfilterPeriod := COMBFILTER_MINPERIOD;
    if postfilterPeriodOld < COMBFILTER_MINPERIOD then
      postfilterPeriodOld := COMBFILTER_MINPERIOD;
    CombFilter(decodeMem[ch], base, decodeMem[ch], base,
      postfilterPeriodOld, postfilterPeriod, CELT_SHORT_MDCT_SIZE,
      postfilterGainOld, postfilterGain,
      postfilterTapsetOld, postfilterTapset, True, CELT_OVERLAP);
    if LMv <> 0 then
      CombFilter(decodeMem[ch], base + CELT_SHORT_MDCT_SIZE,
        decodeMem[ch], base + CELT_SHORT_MDCT_SIZE,
        postfilterPeriod, pfPitch, N - CELT_SHORT_MDCT_SIZE,
        postfilterGain, pfGain, postfilterTapset, pfTapset, True, CELT_OVERLAP);
  end;
  postfilterPeriodOld := postfilterPeriod;
  postfilterGainOld := postfilterGain;
  postfilterTapsetOld := postfilterTapset;
  postfilterPeriod := pfPitch;
  postfilterGain := pfGain;
  postfilterTapset := pfTapset;
  if LMv <> 0 then
  begin
    postfilterPeriodOld := postfilterPeriod;
    postfilterGainOld := postfilterGain;
    postfilterTapsetOld := postfilterTapset;
  end;

  if C = 1 then
    for i := 0 to CELT_NB_EBANDS - 1 do
      oldBandE[CELT_NB_EBANDS + i] := oldBandE[i];

  if isTransient = 0 then
  begin
    for i := 0 to 2 * CELT_NB_EBANDS - 1 do
    begin
      oldLogE2[i] := oldLogE[i];
      oldLogE[i] := oldBandE[i];
    end;
  end
  else
    for i := 0 to 2 * CELT_NB_EBANDS - 1 do
      oldLogE[i] := MIN_F(oldLogE[i], oldBandE[i]);

  // Noise floor may rise by at most 2.4 dB/s (less in DTX).
  maxBackgroundIncrease := IMIN(160, lossDuration + M) * 0.001;
  for i := 0 to 2 * CELT_NB_EBANDS - 1 do
    backgroundLogE[i] := MIN_F(backgroundLogE[i] + maxBackgroundIncrease, oldBandE[i]);

  // In case start or end band changed.
  for ch := 0 to 1 do
  begin
    for i := 0 to startB - 1 do
    begin
      oldBandE[ch * CELT_NB_EBANDS + i] := 0;
      oldLogE[ch * CELT_NB_EBANDS + i] := -28.0;
      oldLogE2[ch * CELT_NB_EBANDS + i] := -28.0;
    end;
    for i := endB to CELT_NB_EBANDS - 1 do
    begin
      oldBandE[ch * CELT_NB_EBANDS + i] := 0;
      oldLogE[ch * CELT_NB_EBANDS + i] := -28.0;
      oldLogE2[ch * CELT_NB_EBANDS + i] := -28.0;
    end;
  end;
  rng := ec.dec.rng;

  SetLength(pcm, N * CC);
  Deemphasis(N, DECODE_BUFFER_SIZE - N, pcm);
  lossDuration := 0;
  prefilterAndFold := False;

  if ec_tell(ec.dec) > 8 * len then
    Result := OPUS_INTERNAL_ERROR
  else
    Result := N;
end;

end.
