unit GW.Opus.Bands;

// CELT band quantisation layer: shared bitstream code for the decoder and
// the encoder. Port of libopus 1.5.2 celt/bands.c (float build, standard
// 48 kHz mode, start band 0, effEBands 21, complexity < 8 so the optional
// theta RDO search is not used). The bitstream layout is unchanged.

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Opus.Types, GW.Opus.Tables, GW.Opus.EntCode, GW.Opus.Cwrs, GW.Opus.VQ;

type
  // A view into a dynamic Single array. Base < 0 encodes a NULL pointer.
  TSlice = record
    A: TSingleArray;
    Base: LongInt;
  end;

  TECState = record
    isEnc: Boolean;
    enc: TECEnc;
    dec: TECDec;
  end;

// Shared entry point. X_ holds C*N samples: channel 0 in [0..N-1], channel 1
// (when C=2) in [N..2*N-1]. collapse_masks has length 21*C, pulses and tf_res
// have length 21. ec is updated in place. seed is updated in place.
procedure quant_all_bands(encode, start, endBand: LongInt;
  var X_: TSingleArray; C: LongInt;
  var collapse_masks: TByteArray;
  const bandE: TSingleArray; const pulses: TIntArray;
  shortBlocks, spread, dual_stereo, intensity: LongInt;
  const tf_res: TIntArray;
  total_bits, balance: LongInt; var ec: TECState; LM, codedBands: LongInt;
  var seed: LongWord; complexity, disable_inv: LongInt);

function MakeSlice(const A: TSingleArray; Base: LongInt): TSlice; inline;

// Bit-exact helpers shared with the encoder analysis.
function biting_cos(x: LongInt): LongInt;
function biting_log2tan(isin, icos: LongInt): LongInt;
function compute_qn(N, bBits, offset, pulse_cap, stereo: LongInt): LongInt;
function spreading_decision(const X: TSingleArray; var average: LongInt;
  last_decision: LongInt; var hf_average, tapset_decision: LongInt;
  update_hf, endBand, C, M: LongInt): LongInt;
procedure haar1_slice(var X: TSlice; N0, stride: LongInt);
procedure deinterleave_hadamard_slice(var X: TSlice; N0, stride, hadamard: LongInt);
procedure interleave_hadamard_slice(var X: TSlice; N0, stride, hadamard: LongInt);

implementation

uses
  Math;

const
  BIT_INTERLEAVE_TABLE: array[0..15] of LongInt =
    (0, 1, 1, 1, 2, 3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3);
  BIT_DEINTERLEAVE_TABLE: array[0..15] of LongInt =
    ($00, $03, $0C, $0F, $30, $33, $3C, $3F,
     $C0, $C3, $CC, $CF, $F0, $F3, $FC, $FF);
  EXP2_TABLE8: array[0..7] of LongInt =
    (16384, 17866, 19483, 21247, 23170, 25267, 27554, 30048);
  NORM_SCALING = 1.0;
  Q15ONE = 1.0;

type
  TBandCtx = record
    encode: LongInt;
    resynth: LongInt;
    i: LongInt;
    intensity: LongInt;
    spread: LongInt;
    tf_change: LongInt;
    ec: TECState;
    remaining_bits: LongInt;
    bandE: TSingleArray;
    seed: LongWord;
    theta_round: LongInt;
    disable_inv: LongInt;
    avoid_split_noise: LongInt;
  end;

  TSplitCtx = record
    inv: LongInt;
    imid: LongInt;
    iside: LongInt;
    delta: LongInt;
    itheta: LongInt;
    qalloc: LongInt;
  end;

function MakeSlice(const A: TSingleArray; Base: LongInt): TSlice; inline;
begin
  Result.A := A;
  Result.Base := Base;
end;

function SG(const S: TSlice; i: LongInt): Single; inline;
begin
  Result := S.A[S.Base + i];
end;

procedure SS(var S: TSlice; i: LongInt; v: Single); inline;
begin
  S.A[S.Base + i] := v;
end;

// Arithmetic shift right, matching C's >> on signed 32-bit integers.
function Sar32(v: LongInt; s: LongInt): LongInt; inline;
begin
  if v >= 0 then
    Result := v shr s
  else
    Result := -(((-v) + (1 shl s) - 1) shr s);
end;

function I16(v: LongInt): LongInt; inline;
begin
  v := v and $FFFF;
  if v >= 32768 then Dec(v, 65536);
  Result := v;
end;

// FRAC_MUL16(a,bBits) = (16384 + (int16)a * (int16)bBits) >> 15 (arithmetic shift)
function FRAC_MUL16(a, bBits: LongInt): LongInt; inline;
begin
  Result := Sar32(16384 + I16(a) * I16(bBits), 15);
end;

function isqrt32(v: LongWord): LongWord;
var
  r: Single;
begin
  if v = 0 then Exit(0);
  r := Sqrt(v * 1.0);
  Result := Trunc(r);
  while UInt64(Result + 1) * UInt64(Result + 1) <= UInt64(v) do Inc(Result);
  while UInt64(Result) * UInt64(Result) > UInt64(v) do Dec(Result);
end;

function celt_lcg_rand(seed: LongWord): LongWord; inline;
begin
  Result := IMUL32(seed, 1664525) + 1013904223;
end;

function biting_cos(x: LongInt): LongInt;
var
  tmp, x2: LongInt;
begin
  tmp := (4096 + x * x) shr 13;
  x2 := I16(tmp);
  x2 := (32767 - x2) + FRAC_MUL16(x2, (-7651 + FRAC_MUL16(x2, (8277 + FRAC_MUL16(-626, x2)))));
  Result := 1 + x2;
end;

function biting_log2tan(isin, icos: LongInt): LongInt;
var
  lc, ls: LongInt;
begin
  lc := OPUS_ILOG(LongWord(icos));
  ls := OPUS_ILOG(LongWord(isin));
  icos := icos shl (15 - lc);
  isin := isin shl (15 - ls);
  Result := (ls - lc) * (1 shl 11)
    + FRAC_MUL16(isin, FRAC_MUL16(isin, -2597) + 7932)
    - FRAC_MUL16(icos, FRAC_MUL16(icos, -2597) + 7932);
end;

procedure haar1_slice(var X: TSlice; N0, stride: LongInt);
var
  i, j, idx1, idx2, half: LongInt;
  tmp1, tmp2: Single;
begin
  half := N0 shr 1;
  for i := 0 to stride - 1 do
    for j := 0 to half - 1 do
    begin
      idx1 := X.Base + stride * 2 * j + i;
      idx2 := X.Base + stride * (2 * j + 1) + i;
      tmp1 := 0.70710678 * X.A[idx1];
      tmp2 := 0.70710678 * X.A[idx2];
      X.A[idx1] := tmp1 + tmp2;
      X.A[idx2] := tmp1 - tmp2;
    end;
end;

procedure deinterleave_hadamard_slice(var X: TSlice; N0, stride, hadamard: LongInt);
var
  i, j, N, ordBase: LongInt;
  tmp: TSingleArray;
begin
  N := N0 * stride;
  SetLength(tmp, N);
  if hadamard <> 0 then
  begin
    ordBase := stride - 2;
    for i := 0 to stride - 1 do
      for j := 0 to N0 - 1 do
        tmp[OPUS_ORDERY_TABLE[ordBase + i] * N0 + j] := X.A[X.Base + j * stride + i];
  end
  else
  begin
    for i := 0 to stride - 1 do
      for j := 0 to N0 - 1 do
        tmp[i * N0 + j] := X.A[X.Base + j * stride + i];
  end;
  for i := 0 to N - 1 do
    X.A[X.Base + i] := tmp[i];
end;

procedure interleave_hadamard_slice(var X: TSlice; N0, stride, hadamard: LongInt);
var
  i, j, N, ordBase: LongInt;
  tmp: TSingleArray;
begin
  N := N0 * stride;
  SetLength(tmp, N);
  if hadamard <> 0 then
  begin
    ordBase := stride - 2;
    for i := 0 to stride - 1 do
      for j := 0 to N0 - 1 do
        tmp[j * stride + i] := X.A[X.Base + OPUS_ORDERY_TABLE[ordBase + i] * N0 + j];
  end
  else
  begin
    for i := 0 to stride - 1 do
      for j := 0 to N0 - 1 do
        tmp[j * stride + i] := X.A[X.Base + i * N0 + j];
  end;
  for i := 0 to N - 1 do
    X.A[X.Base + i] := tmp[i];
end;

function compute_qn(N, bBits, offset, pulse_cap, stereo: LongInt): LongInt;
var
  qn, qb, N2: LongInt;
begin
  N2 := 2 * N - 1;
  if (stereo <> 0) and (N = 2) then Dec(N2);
  qb := celt_sudiv(bBits + N2 * offset, N2);
  qb := IMIN(bBits - pulse_cap - (4 shl BITRES), qb);
  qb := IMIN(8 shl BITRES, qb);
  if qb < (1 shl BITRES shr 1) then
    qn := 1
  else
  begin
    qn := EXP2_TABLE8[qb and $7] shr (14 - (qb shr BITRES));
    qn := ((qn + 1) shr 1) shl 1;
  end;
  Result := qn;
end;

// ---------------- EC abstraction ----------------

function TellFrac(const ec: TECState): LongWord; inline;
var
  d: TECDec;
  e: TECEnc;
begin
  if ec.isEnc then
  begin
    e := ec.enc;
    Result := ec_tell_frac_enc(e);
  end
  else
  begin
    d := ec.dec;
    Result := ec_tell_frac(d);
  end;
end;

function Tell(const ec: TECState): LongInt; inline;
var
  d: TECDec;
  e: TECEnc;
begin
  if ec.isEnc then
  begin
    e := ec.enc;
    Result := ec_tell(e);
  end
  else
  begin
    d := ec.dec;
    Result := ec_tell(d);
  end;
end;

procedure EncBitLogp(var ec: TECState; v: LongInt; logp: LongWord);
begin
  ec_enc_bit_logp(ec.enc, v, logp);
end;

function DecBitLogp(var ec: TECState; logp: LongWord): LongInt;
begin
  Result := ec_dec_bit_logp(ec.dec, logp);
end;

procedure EncBits(var ec: TECState; v: LongWord; bits: LongWord);
begin
  ec_enc_bits(ec.enc, v, bits);
end;

function DecBits(var ec: TECState; bits: LongWord): LongWord;
begin
  Result := ec_dec_bits(ec.dec, bits);
end;

procedure EncUint(var ec: TECState; v, ft: LongWord);
begin
  ec_enc_uint(ec.enc, v, ft);
end;

function DecUint(var ec: TECState; ft: LongWord): LongWord;
begin
  Result := ec_dec_uint(ec.dec, ft);
end;

procedure EncIcdf(var ec: TECState; s: LongInt; icdf: PByte; ftb: LongWord);
begin
  ec_enc_icdf(ec.enc, s, icdf, ftb);
end;

procedure EncodeRange(var ec: TECState; fl, fh, ft: LongWord);
begin
  ec_encode(ec.enc, fl, fh, ft);
end;

function DecodeRange(var ec: TECState; ft: LongWord): LongWord;
begin
  Result := ec_decode(ec.dec, ft);
end;

procedure DecUpdate(var ec: TECState; fl, fh, ft: LongWord);
begin
  ec_dec_update(ec.dec, fl, fh, ft);
end;

// ---------------- Stereo helpers ----------------

procedure intensity_stereo(const X, Y: TSlice; const bandE: TSingleArray;
  bandID, N: LongInt);
var
  j: LongInt;
  left, right, norm, a1, a2, l, r: Single;
begin
  left := bandE[bandID];
  right := bandE[bandID + CELT_NB_EBANDS];
  norm := EPSILON_F + celt_sqrt(EPSILON_F + left * left + right * right);
  a1 := left / norm;
  a2 := right / norm;
  for j := 0 to N - 1 do
  begin
    l := X.A[X.Base + j];
    r := Y.A[Y.Base + j];
    X.A[X.Base + j] := a1 * l + a2 * r;
  end;
end;

procedure stereo_split(const X, Y: TSlice; N: LongInt);
var
  j: LongInt;
  l, r: Single;
begin
  for j := 0 to N - 1 do
  begin
    l := 0.70710678 * X.A[X.Base + j];
    r := 0.70710678 * Y.A[Y.Base + j];
    X.A[X.Base + j] := l + r;
    Y.A[Y.Base + j] := r - l;
  end;
end;

procedure stereo_merge(const X, Y: TSlice; mid: Single; N: LongInt);
var
  j: LongInt;
  xp, side, El, Er, lgain, rgain, l, r: Single;
begin
  xp := 0;
  side := 0;
  for j := 0 to N - 1 do
  begin
    xp := xp + Y.A[Y.Base + j] * X.A[X.Base + j];
    side := side + Y.A[Y.Base + j] * Y.A[Y.Base + j];
  end;
  xp := mid * xp;
  El := mid * mid + side - 2 * xp;
  Er := mid * mid + side + 2 * xp;
  if (Er < 6e-4) or (El < 6e-4) then
  begin
    for j := 0 to N - 1 do
      Y.A[Y.Base + j] := X.A[X.Base + j];
    Exit;
  end;
  lgain := celt_rsqrt(El);
  rgain := celt_rsqrt(Er);
  for j := 0 to N - 1 do
  begin
    l := mid * X.A[X.Base + j];
    r := Y.A[Y.Base + j];
    X.A[X.Base + j] := lgain * (l - r);
    Y.A[Y.Base + j] := rgain * (l + r);
  end;
end;

// celt_encoder.ch passes the mode's band weights; the static 48 kHz table is
// spread_weights computed in modes.ch; in libopus 1.5.2 spreading_decision has
// no spread_weight parameter, weights are 1.
function spreading_decision(const X: TSingleArray; var average: LongInt;
  last_decision: LongInt; var hf_average, tapset_decision: LongInt;
  update_hf, endBand, C, M: LongInt): LongInt;
var
  i, ch, N0, j, N, tmp, sum, nbBands, decision, hf_sum: LongInt;
  tcount: array[0..2] of LongInt;
  x2N, xv: Single;
  base: LongInt;
begin
  if endBand <= 0 then
  begin
    Result := SPREAD_NONE;
    Exit;
  end;
  N0 := M * CELT_SHORT_MDCT_SIZE;
  if M * (OPUS_EBAND5MS[endBand] - OPUS_EBAND5MS[endBand - 1]) <= 8 then
  begin
    Result := SPREAD_NONE;
    Exit;
  end;
  sum := 0;
  nbBands := 0;
  hf_sum := 0;
  for ch := 0 to C - 1 do
  begin
    for i := 0 to endBand - 1 do
    begin
      tmp := 0;
      tcount[0] := 0;
      tcount[1] := 0;
      tcount[2] := 0;
      base := M * OPUS_EBAND5MS[i] + ch * N0;
      N := M * (OPUS_EBAND5MS[i + 1] - OPUS_EBAND5MS[i]);
      if N <= 8 then Continue;
      for j := 0 to N - 1 do
      begin
        xv := X[base + j];
        x2N := xv * xv * N;
        if x2N < 0.25 then Inc(tcount[0]);
        if x2N < 0.0625 then Inc(tcount[1]);
        if x2N < 0.015625 then Inc(tcount[2]);
      end;
      // Only include the four last bands (8 kHz and up).
      if i > CELT_NB_EBANDS - 4 then
        Inc(hf_sum, LongInt(celt_udiv(32 * LongWord(tcount[1] + tcount[0]), LongWord(N))));
      tmp := Ord(2 * tcount[2] >= N) + Ord(2 * tcount[1] >= N) + Ord(2 * tcount[0] >= N);
      Inc(sum, tmp);
      Inc(nbBands);
    end;
  end;
  if update_hf <> 0 then
  begin
    if hf_sum <> 0 then
      hf_sum := LongInt(celt_udiv(LongWord(hf_sum), LongWord(C * (4 - CELT_NB_EBANDS + endBand))));
    hf_average := (hf_average + hf_sum) shr 1;
    hf_sum := hf_average;
    if tapset_decision = 2 then Inc(hf_sum, 4)
    else if tapset_decision = 0 then Dec(hf_sum, 4);
    if hf_sum > 22 then tapset_decision := 2
    else if hf_sum > 18 then tapset_decision := 1
    else tapset_decision := 0;
  end;
  sum := LongInt(celt_udiv(LongWord(sum shl 8), LongWord(nbBands)));
  sum := (sum + average) shr 1;
  average := sum;
  sum := (3 * sum + (((3 - last_decision) shl 7) + 64) + 2) shr 2;
  if sum < 80 then decision := SPREAD_AGGRESSIVE
  else if sum < 256 then decision := SPREAD_NORMAL
  else if sum < 384 then decision := SPREAD_LIGHT
  else decision := SPREAD_NONE;
  Result := decision;
end;

// ---------------- Theta (band split parameter) ----------------

procedure compute_theta(var ctx: TBandCtx; var sctx: TSplitCtx;
  var X, Y: TSlice; N: LongInt; var bBits: LongInt; Blk, B0, LM,
  stereo: LongInt; var fill: LongInt);
var
  qn, itheta, delta, imid, iside, qalloc, pulse_cap, offset: LongInt;
  tell: LongWord;
  inv, i, j: LongInt;
  xTh, x0, ft, fs, fl, fm, p0, tmp, down, bias: LongInt;
  unquantized: LongInt;
  Eside, Emid, m, s: Single;
begin
  i := ctx.i;
  pulse_cap := OPUS_LOGN400[i] + LM * (1 shl BITRES);
  if (stereo <> 0) and (N = 2) then
    offset := (pulse_cap shr 1) - QTHETA_OFFSET_TWOPHASE
  else
    offset := (pulse_cap shr 1) - QTHETA_OFFSET;
  qn := compute_qn(N, bBits, offset, pulse_cap, stereo);
  if (stereo <> 0) and (i >= ctx.intensity) then qn := 1;
  itheta := 0;
  inv := 0;
  if ctx.encode <> 0 then
    itheta := stereo_itheta(X.A, X.Base, Y.A, Y.Base, stereo, N);
  tell := TellFrac(ctx.ec);
  if qn <> 1 then
  begin
    if ctx.encode <> 0 then
    begin
      if (stereo = 0) or (ctx.theta_round = 0) then
      begin
        itheta := (itheta * qn + 8192) shr 14;
        if (stereo = 0) and (ctx.avoid_split_noise <> 0) and (itheta > 0) and (itheta < qn) then
        begin
          unquantized := LongInt(celt_udiv(LongWord(itheta * 16384), LongWord(qn)));
          imid := biting_cos(unquantized);
          iside := biting_cos(16384 - unquantized);
          delta := FRAC_MUL16((N - 1) shl 7, biting_log2tan(iside, imid));
          if delta > bBits then itheta := qn
          else if delta < -bBits then itheta := 0;
        end;
      end
      else
      begin
        if itheta > 8192 then bias := 32767 div qn else bias := -(32767 div qn);
        down := IMIN(qn - 1, IMAX(0, (itheta * qn + bias) shr 14));
        if ctx.theta_round < 0 then itheta := down else itheta := down + 1;
      end;
    end;
    if (stereo <> 0) and (N > 2) then
    begin
      p0 := 3;
      xTh := itheta;
      x0 := qn shr 1;
      ft := p0 * (x0 + 1) + x0;
      if ctx.encode <> 0 then
      begin
        if xTh <= x0 then
          EncodeRange(ctx.ec, LongWord(p0 * xTh), LongWord(p0 * (xTh + 1)), LongWord(ft))
        else
          EncodeRange(ctx.ec, LongWord((xTh - 1 - x0) + (x0 + 1) * p0),
            LongWord((xTh - x0) + (x0 + 1) * p0), LongWord(ft));
      end
      else
      begin
        fs := LongInt(DecodeRange(ctx.ec, LongWord(ft)));
        if fs < (x0 + 1) * p0 then
          xTh := fs div p0
        else
          xTh := x0 + 1 + (fs - (x0 + 1) * p0);
        if xTh <= x0 then
          DecUpdate(ctx.ec, LongWord(p0 * xTh), LongWord(p0 * (xTh + 1)), LongWord(ft))
        else
          DecUpdate(ctx.ec, LongWord((xTh - 1 - x0) + (x0 + 1) * p0),
            LongWord((xTh - x0) + (x0 + 1) * p0), LongWord(ft));
        itheta := xTh;
      end;
    end
    else if (B0 > 1) or (stereo <> 0) then
    begin
      if ctx.encode <> 0 then
        EncUint(ctx.ec, LongWord(itheta), LongWord(qn + 1))
      else
        itheta := LongInt(DecUint(ctx.ec, LongWord(qn + 1)));
    end
    else
    begin
      ft := ((qn shr 1) + 1) * ((qn shr 1) + 1);
      if ctx.encode <> 0 then
      begin
        if itheta <= (qn shr 1) then
        begin
          fs := itheta + 1;
          fl := itheta * (itheta + 1) shr 1;
        end
        else
        begin
          fs := qn + 1 - itheta;
          fl := ft - ((qn + 1 - itheta) * (qn + 2 - itheta) shr 1);
        end;
        EncodeRange(ctx.ec, LongWord(fl), LongWord(fl + fs), LongWord(ft));
      end
      else
      begin
        fm := LongInt(DecodeRange(ctx.ec, LongWord(ft)));
        if fm < ((qn shr 1) * ((qn shr 1) + 1) shr 1) then
        begin
          if fm < 0 then fm := 0;
          tmp := LongInt(isqrt32(LongWord(8 * fm + 1))) - 1;
          itheta := tmp shr 1;
          fs := itheta + 1;
          fl := itheta * (itheta + 1) shr 1;
        end
        else
        begin
          tmp := 2 * (qn + 1) - LongInt(isqrt32(LongWord(8 * (ft - fm - 1) + 1)));
          itheta := tmp shr 1;
          fs := qn + 1 - itheta;
          fl := ft - ((qn + 1 - itheta) * (qn + 2 - itheta) shr 1);
        end;
        DecUpdate(ctx.ec, LongWord(fl), LongWord(fl + fs), LongWord(ft));
      end;
    end;
    itheta := LongInt(celt_udiv(LongWord(itheta * 16384), LongWord(qn)));
    if (ctx.encode <> 0) and (stereo <> 0) then
    begin
      if itheta = 0 then
        intensity_stereo(X, Y, ctx.bandE, i, N)
      else
        stereo_split(X, Y, N);
    end;
  end
  else if stereo <> 0 then
  begin
    if ctx.encode <> 0 then
    begin
      inv := Ord((itheta > 8192) and (ctx.disable_inv = 0));
      if inv <> 0 then
        for j := 0 to N - 1 do
          Y.A[Y.Base + j] := -Y.A[Y.Base + j];
      intensity_stereo(X, Y, ctx.bandE, i, N);
    end;
    if (bBits > (2 shl BITRES)) and (ctx.remaining_bits > (2 shl BITRES)) then
    begin
      if ctx.encode <> 0 then EncBitLogp(ctx.ec, inv, 2)
      else inv := DecBitLogp(ctx.ec, 2);
    end
    else
      inv := 0;
    if ctx.disable_inv <> 0 then inv := 0;
    itheta := 0;
  end;
  qalloc := LongInt(TellFrac(ctx.ec) - tell);
  Dec(bBits, qalloc);

  if itheta = 0 then
  begin
    imid := 32767;
    iside := 0;
    fill := fill and ((1 shl Blk) - 1);
    delta := -16384;
  end
  else if itheta = 16384 then
  begin
    imid := 0;
    iside := 32767;
    fill := fill and (((1 shl Blk) - 1) shl Blk);
    delta := 16384;
  end
  else
  begin
    imid := biting_cos(itheta);
    iside := biting_cos(16384 - itheta);
    delta := FRAC_MUL16((N - 1) shl 7, biting_log2tan(iside, imid));
  end;

  sctx.inv := inv;
  sctx.imid := imid;
  sctx.iside := iside;
  sctx.delta := delta;
  sctx.itheta := itheta;
  sctx.qalloc := qalloc;
end;

// ---------------- Band quantisation primitives ----------------

function quant_band_n1(var ctx: TBandCtx; X, Y, lowband_out: TSlice): LongWord;
var
  c, stereo, sign: LongInt;
  xCur: TSlice;
begin
  stereo := Ord(Y.Base >= 0);
  xCur := X;
  c := 0;
  while c < 1 + stereo do
  begin
    sign := 0;
    if ctx.remaining_bits >= (1 shl BITRES) then
    begin
      if ctx.encode <> 0 then
      begin
        if SG(xCur, 0) < 0 then sign := 1 else sign := 0;
        EncBits(ctx.ec, LongWord(sign), 1);
      end
      else
        sign := LongInt(DecBits(ctx.ec, 1));
      Dec(ctx.remaining_bits, 1 shl BITRES);
    end;
    if ctx.resynth <> 0 then
    begin
      if sign <> 0 then SS(xCur, 0, -NORM_SCALING) else SS(xCur, 0, NORM_SCALING);
    end;
    xCur := Y;
    Inc(c);
  end;
  if lowband_out.Base >= 0 then
    SS(lowband_out, 0, SG(X, 0));
  Result := 1;
end;

function seed_shift20(s: LongWord): Single; inline;
begin
  Result := Sar32(LongInt(s), 20);
end;

function quant_partition(var ctx: TBandCtx; X: TSlice; N, bBits, Blk: LongInt;
  lowband: TSlice; LM: LongInt; gain: Single; fill: LongInt): LongWord;
var
  idxBase: LongInt;
  q, curr_bits, imid, iside, B0, mbits, sbits, delta, itheta, j, K: LongInt;
  mid, side, tmp: Single;
  cm, cm2, cm_mask: LongWord;
  Y, next_lowband2: TSlice;
  sctx: TSplitCtx;
  rebalance: LongInt;
  qalloc: LongInt;
begin
  B0 := Blk;
  idxBase := OPUS_CACHE_INDEX50[(LM + 1) * CELT_NB_EBANDS + ctx.i];
  if (LM <> -1) and (bBits > LongInt(OPUS_CACHE_BITS50[idxBase + OPUS_CACHE_BITS50[idxBase]]) + 12) and (N > 2) then
  begin
    N := N shr 1;
    Y := MakeSlice(X.A, X.Base + N);
    Dec(LM);
    if Blk = 1 then
      fill := (fill and 1) or (fill shl 1);
    Blk := (Blk + 1) shr 1;
    compute_theta(ctx, sctx, X, Y, N, bBits, Blk, B0, LM, 0, fill);
    imid := sctx.imid;
    iside := sctx.iside;
    delta := sctx.delta;
    itheta := sctx.itheta;
    qalloc := sctx.qalloc;
    mid := (1.0 / 32768.0) * imid;
    side := (1.0 / 32768.0) * iside;
    // Give more bits to low-energy MDCTs than they would otherwise deserve.
    if (B0 > 1) and ((itheta and $3fff) <> 0) then
    begin
      if itheta > 8192 then
        delta := delta - Sar32(delta, 4 - LM)
      else
        delta := IMIN(0, delta + (N shl BITRES) shr (5 - LM));
    end;
    mbits := IMAX(0, IMIN(bBits, Sar32(bBits - delta, 1)));
    sbits := bBits - mbits;
    Dec(ctx.remaining_bits, qalloc);
    if lowband.Base >= 0 then
      next_lowband2 := MakeSlice(lowband.A, lowband.Base + N)
    else
      next_lowband2 := MakeSlice(lowband.A, -1);
    rebalance := ctx.remaining_bits;
    if mbits >= sbits then
    begin
      cm := quant_partition(ctx, X, N, mbits, Blk, lowband, LM, gain * mid, fill);
      rebalance := mbits - (rebalance - ctx.remaining_bits);
      if (rebalance > (3 shl BITRES)) and (itheta <> 0) then
        sbits := sbits + rebalance - (3 shl BITRES);
      cm2 := quant_partition(ctx, Y, N, sbits, Blk, next_lowband2, LM, gain * side, fill shr Blk);
      cm := cm or (cm2 shl (B0 shr 1));
    end
    else
    begin
      cm := quant_partition(ctx, Y, N, sbits, Blk, next_lowband2, LM, gain * side, fill shr Blk);
      cm := cm shl (B0 shr 1);
      rebalance := sbits - (rebalance - ctx.remaining_bits);
      if (rebalance > (3 shl BITRES)) and (itheta <> 16384) then
        mbits := mbits + rebalance - (3 shl BITRES);
      cm2 := quant_partition(ctx, X, N, mbits, Blk, lowband, LM, gain * mid, fill);
      cm := cm or cm2;
    end;
  end
  else
  begin
    q := bits2pulses(ctx.i, LM, bBits);
    curr_bits := pulses2bits(ctx.i, LM, q);
    Dec(ctx.remaining_bits, curr_bits);
    // Ensures we can never bust the budget.
    while (ctx.remaining_bits < 0) and (q > 0) do
    begin
      Inc(ctx.remaining_bits, curr_bits);
      Dec(q);
      curr_bits := pulses2bits(ctx.i, LM, q);
      Dec(ctx.remaining_bits, curr_bits);
    end;
    if q <> 0 then
    begin
      K := get_pulses(q);
      if ctx.encode <> 0 then
        cm := alg_quant(X.A, X.Base, N, K, ctx.spread, Blk, ctx.ec.enc, gain)
      else
        cm := alg_unquant(X.A, X.Base, N, K, ctx.spread, Blk, ctx.ec.dec, gain);
    end
    else
    begin
      cm := 0;
      if ctx.resynth <> 0 then
      begin
        cm_mask := (LongWord(1) shl Blk) - 1;
        fill := fill and LongInt(cm_mask);
        if fill = 0 then
        begin
          for j := 0 to N - 1 do SS(X, j, 0);
        end
        else
        begin
          if lowband.Base < 0 then
          begin
            for j := 0 to N - 1 do
            begin
              ctx.seed := celt_lcg_rand(ctx.seed);
              SS(X, j, seed_shift20(ctx.seed));
            end;
            cm := cm_mask;
          end
          else
          begin
            for j := 0 to N - 1 do
            begin
              ctx.seed := celt_lcg_rand(ctx.seed);
              tmp := 1.0 / 256.0;
              if (ctx.seed and $8000) = 0 then tmp := -tmp;
              SS(X, j, SG(lowband, j) + tmp);
            end;
            cm := LongWord(fill);
          end;
          renormalise_vector(X.A, X.Base, N, gain);
        end;
      end;
    end;
  end;
  Result := cm;
end;

function quant_band(var ctx: TBandCtx; X: TSlice; N, bBits, Blk: LongInt;
  lowband: TSlice; LM: LongInt; lowband_out: TSlice; gain: Single;
  lowband_scratch: TSlice; fill: LongInt): LongWord;
var
  N0, N_B, N_B0, B0, time_divide, recombine, longBlocks, k, j: LongInt;
  cm: LongWord;
  nScale: Single;
  tf_change: LongInt;
begin
  N0 := N;
  N_B := N;
  B0 := Blk;
  time_divide := 0;
  recombine := 0;
  tf_change := ctx.tf_change;
  longBlocks := Ord(B0 = 1);
  N_B := LongInt(celt_udiv(LongWord(N_B), LongWord(Blk)));
  if N = 1 then
  begin
    Result := quant_band_n1(ctx, X, MakeSlice(X.A, -1), lowband_out);
    Exit;
  end;
  if tf_change > 0 then recombine := tf_change;
  if (lowband_scratch.Base >= 0) and (lowband.Base >= 0) and
     ((recombine <> 0) or (((N_B and 1) = 0) and (tf_change < 0)) or (B0 > 1)) then
  begin
    for k := 0 to N - 1 do
      lowband_scratch.A[lowband_scratch.Base + k] := SG(lowband, k);
    lowband := lowband_scratch;
  end;
  for k := 0 to recombine - 1 do
  begin
    if ctx.encode <> 0 then haar1_slice(X, N shr k, 1 shl k);
    if lowband.Base >= 0 then haar1_slice(lowband, N shr k, 1 shl k);
    fill := BIT_INTERLEAVE_TABLE[fill and $F] or (BIT_INTERLEAVE_TABLE[(fill shr 4) and $F] shl 2);
  end;
  Blk := Blk shr recombine;
  N_B := N_B shl recombine;
  while ((N_B and 1) = 0) and (tf_change < 0) do
  begin
    if ctx.encode <> 0 then haar1_slice(X, N_B, Blk);
    if lowband.Base >= 0 then haar1_slice(lowband, N_B, Blk);
    fill := fill or (fill shl Blk);
    Blk := Blk shl 1;
    N_B := N_B shr 1;
    Inc(time_divide);
    Inc(tf_change);
  end;
  B0 := Blk;
  N_B0 := N_B;
  if B0 > 1 then
  begin
    if ctx.encode <> 0 then
      deinterleave_hadamard_slice(X, N_B shr recombine, B0 shl recombine, longBlocks);
    if lowband.Base >= 0 then
      deinterleave_hadamard_slice(lowband, N_B shr recombine, B0 shl recombine, longBlocks);
  end;

  cm := quant_partition(ctx, X, N, bBits, Blk, lowband, LM, gain, fill);

  if ctx.resynth <> 0 then
  begin
    if B0 > 1 then
      interleave_hadamard_slice(X, N_B shr recombine, B0 shl recombine, longBlocks);
    N_B := N_B0;
    Blk := B0;
    for k := 0 to time_divide - 1 do
    begin
      Blk := Blk shr 1;
      N_B := N_B shl 1;
      cm := cm or (cm shr Blk);
      haar1_slice(X, N_B, Blk);
    end;
    for k := 0 to recombine - 1 do
    begin
      cm := LongWord(BIT_DEINTERLEAVE_TABLE[cm and $F]);
      haar1_slice(X, N0 shr k, 1 shl k);
    end;
    Blk := Blk shl recombine;
    if lowband_out.Base >= 0 then
    begin
      nScale := celt_sqrt(N0 * 1.0);
      for j := 0 to N0 - 1 do
        SS(lowband_out, j, nScale * SG(X, j));
    end;
    cm := cm and ((LongWord(1) shl Blk) - 1);
  end;
  Result := cm;
end;

function quant_band_stereo(var ctx: TBandCtx; X, Y: TSlice; N, bBits, Blk: LongInt;
  lowband: TSlice; LM: LongInt; lowband_out: TSlice;
  lowband_scratch: TSlice; fill: LongInt): LongWord;
var
  imid, iside, inv, mbits, sbits, delta, itheta, qalloc, orig_fill: LongInt;
  mid, side, tmp: Single;
  cm: LongWord;
  sctx: TSplitCtx;
  c, sign, j: LongInt;
  x2, y2, nullSlice: TSlice;
  rebalance: LongInt;
  cr: Single;
begin
  if N = 1 then
  begin
    Result := quant_band_n1(ctx, X, Y, lowband_out);
    Exit;
  end;
  orig_fill := fill;
  compute_theta(ctx, sctx, X, Y, N, bBits, Blk, Blk, LM, 1, fill);
  inv := sctx.inv;
  imid := sctx.imid;
  iside := sctx.iside;
  delta := sctx.delta;
  itheta := sctx.itheta;
  qalloc := sctx.qalloc;
  mid := (1.0 / 32768.0) * imid;
  side := (1.0 / 32768.0) * iside;

  if N = 2 then
  begin
    sign := 0;
    mbits := bBits;
    sbits := 0;
    if (itheta <> 0) and (itheta <> 16384) then
      sbits := 1 shl BITRES;
    Dec(mbits, sbits);
    if itheta > 8192 then c := 1 else c := 0;
    Dec(ctx.remaining_bits, qalloc + sbits);
    if c <> 0 then x2 := Y else x2 := X;
    if c <> 0 then y2 := X else y2 := Y;
    if sbits <> 0 then
    begin
      if ctx.encode <> 0 then
      begin
        cr := SG(x2, 0) * SG(y2, 1) - SG(x2, 1) * SG(y2, 0);
        if cr < 0 then sign := 1 else sign := 0;
        EncBits(ctx.ec, LongWord(sign), 1);
      end
      else
        sign := LongInt(DecBits(ctx.ec, 1));
    end;
    sign := 1 - 2 * sign;
    cm := quant_band(ctx, x2, N, mbits, Blk, lowband, LM, lowband_out,
      Q15ONE, lowband_scratch, orig_fill);
    SS(y2, 0, -sign * SG(x2, 1));
    SS(y2, 1, sign * SG(x2, 0));
    if ctx.resynth <> 0 then
    begin
      tmp := SG(X, 0); SS(X, 0, mid * tmp);
      tmp := SG(X, 1); SS(X, 1, mid * tmp);
      tmp := SG(Y, 0); SS(Y, 0, side * tmp);
      tmp := SG(Y, 1); SS(Y, 1, side * tmp);
      tmp := SG(X, 0);
      SS(X, 0, tmp - SG(Y, 0));
      SS(Y, 0, tmp + SG(Y, 0));
      tmp := SG(X, 1);
      SS(X, 1, tmp - SG(Y, 1));
      SS(Y, 1, tmp + SG(Y, 1));
    end;
  end
  else
  begin
    nullSlice := MakeSlice(X.A, -1);
    mbits := IMAX(0, IMIN(bBits, Sar32(bBits - delta, 1)));
    sbits := bBits - mbits;
    Dec(ctx.remaining_bits, qalloc);
    rebalance := ctx.remaining_bits;
    if mbits >= sbits then
    begin
      cm := quant_band(ctx, X, N, mbits, Blk, lowband, LM, lowband_out,
        Q15ONE, lowband_scratch, fill);
      rebalance := mbits - (rebalance - ctx.remaining_bits);
      if (rebalance > (3 shl BITRES)) and (itheta <> 0) then
        sbits := sbits + rebalance - (3 shl BITRES);
      cm := cm or quant_band(ctx, Y, N, sbits, Blk, nullSlice, LM, nullSlice,
        side, nullSlice, fill shr Blk);
    end
    else
    begin
      cm := quant_band(ctx, Y, N, sbits, Blk, nullSlice, LM, nullSlice,
        side, nullSlice, fill shr Blk);
      rebalance := sbits - (rebalance - ctx.remaining_bits);
      if (rebalance > (3 shl BITRES)) and (itheta <> 16384) then
        mbits := mbits + rebalance - (3 shl BITRES);
      cm := cm or quant_band(ctx, X, N, mbits, Blk, lowband, LM, lowband_out,
        Q15ONE, lowband_scratch, fill);
    end;
  end;

  if ctx.resynth <> 0 then
  begin
    if N <> 2 then
      stereo_merge(X, Y, mid, N);
    if inv <> 0 then
      for j := 0 to N - 1 do
        SS(Y, j, -SG(Y, j));
  end;
  Result := cm;
end;

procedure quant_all_bands(encode, start, endBand: LongInt;
  var X_: TSingleArray; C: LongInt;
  var collapse_masks: TByteArray;
  const bandE: TSingleArray; const pulses: TIntArray;
  shortBlocks, spread, dual_stereo, intensity: LongInt;
  const tf_res: TIntArray;
  total_bits, balance: LongInt; var ec: TECState; LM, codedBands: LongInt;
  var seed: LongWord; complexity, disable_inv: LongInt);
var
  ctx: TBandCtx;
  resynth, M, B, norm_offset, normLen, N, N0Frame: LongInt;
  norm, norm2, scratchArr: TSingleArray;
  lowband_scratch, X, Y, lb, lbOut, emptySlice, normSlice, norm2Slice: TSlice;
  hasY, thetaRdo: Boolean;
  lowband_offset, update_lowband, effective_lowband: LongInt;
  i, j, bBits, last, fold_start, fold_end, fold_i: LongInt;
  tf_change, tell_f, curr_balance, remaining_bits: LongInt;
  x_cm, y_cm: LongWord;
  n1, n2: LongInt;
begin
  M := 1 shl LM;
  N0Frame := M * CELT_SHORT_MDCT_SIZE;
  if shortBlocks <> 0 then B := M else B := 1;
  hasY := C >= 2;
  // This port always uses resynthesis on decode and encoder analysis pass
  // without running the resynthesis (resynth=0 for encode with complexity<8).
  thetaRdo := False;
  if encode <> 0 then resynth := Ord(thetaRdo) else resynth := 1;

  norm_offset := M * OPUS_EBAND5MS[start];
  normLen := M * OPUS_EBAND5MS[CELT_NB_EBANDS - 1] - norm_offset;
  SetLength(norm, normLen);
  SetLength(norm2, normLen);
  for i := 0 to normLen - 1 do
  begin
    norm[i] := 0;
    norm2[i] := 0;
  end;

  // Scratch space: 22*M samples, equal to the last band in CELT-only mode.
  SetLength(scratchArr, M * (OPUS_EBAND5MS[CELT_NB_EBANDS] - OPUS_EBAND5MS[CELT_NB_EBANDS - 1]));
  for i := 0 to Length(scratchArr) - 1 do scratchArr[i] := 0;
  lowband_scratch := MakeSlice(scratchArr, 0);

  ctx.bandE := bandE;
  ctx.ec := ec;
  ctx.encode := encode;
  ctx.resynth := resynth;
  ctx.intensity := intensity;
  ctx.seed := seed;
  ctx.spread := spread;
  ctx.disable_inv := disable_inv;
  ctx.theta_round := 0;
  ctx.avoid_split_noise := Ord(B > 1);

  lowband_offset := 0;
  update_lowband := 1;
  emptySlice := MakeSlice(X_, -1);
  normSlice := MakeSlice(norm, 0);
  norm2Slice := MakeSlice(norm2, 0);

  for i := start to endBand - 1 do
  begin
    ctx.i := i;
    last := Ord(i = endBand - 1);
    X := MakeSlice(X_, M * OPUS_EBAND5MS[i]);
    if hasY then
      Y := MakeSlice(X_, N0Frame + M * OPUS_EBAND5MS[i])
    else
      Y := MakeSlice(X_, -1);
    N := M * OPUS_EBAND5MS[i + 1] - M * OPUS_EBAND5MS[i];
    tell_f := LongInt(TellFrac(ctx.ec));
    if i <> start then
      Dec(balance, tell_f);
    remaining_bits := total_bits - tell_f - 1;
    ctx.remaining_bits := remaining_bits;
    if i <= codedBands - 1 then
    begin
      curr_balance := celt_sudiv(balance, IMIN(3, codedBands - i));
      bBits := IMAX(0, IMIN(16383, IMIN(remaining_bits + 1, pulses[i] + curr_balance)));
    end
    else
      bBits := 0;

    if (resynth <> 0) and
       ((M * OPUS_EBAND5MS[i] - N >= M * OPUS_EBAND5MS[start]) or (i = start + 1)) and
       ((update_lowband <> 0) or (lowband_offset = 0)) then
      lowband_offset := i;

    if i = start + 1 then
    begin
      // special_hybrid_folding: no-op for CELT-only (start=0), kept for parity.
      if start + 2 <= CELT_NB_EBANDS then
      begin
        n1 := M * (OPUS_EBAND5MS[start + 1] - OPUS_EBAND5MS[start]);
        n2 := M * (OPUS_EBAND5MS[start + 2] - OPUS_EBAND5MS[start + 1]);
        if n2 > n1 then
        begin
          for j := 0 to n2 - n1 - 1 do
            norm[n1 + j] := norm[2 * n1 - n2 + j];
          if dual_stereo <> 0 then
            for j := 0 to n2 - n1 - 1 do
              norm2[n1 + j] := norm2[2 * n1 - n2 + j];
        end;
      end;
    end;

    tf_change := tf_res[i];
    ctx.tf_change := tf_change;
    if last <> 0 then lowband_scratch := emptySlice;

    effective_lowband := -1;
    if (lowband_offset <> 0) and ((spread <> SPREAD_AGGRESSIVE) or (B > 1) or (tf_change < 0)) then
    begin
      effective_lowband := IMAX(0, M * OPUS_EBAND5MS[lowband_offset] - norm_offset - N);
      fold_start := lowband_offset;
      while True do
      begin
        Dec(fold_start);
        if not (M * OPUS_EBAND5MS[fold_start] > effective_lowband + norm_offset) then Break;
      end;
      fold_end := lowband_offset - 1;
      while True do
      begin
        Inc(fold_end);
        if (fold_end >= i) or not (M * OPUS_EBAND5MS[fold_end] < effective_lowband + norm_offset + N) then Break;
      end;
      x_cm := 0;
      y_cm := 0;
      fold_i := fold_start;
      repeat
        x_cm := x_cm or collapse_masks[fold_i * C + 0];
        y_cm := y_cm or collapse_masks[fold_i * C + C - 1];
        Inc(fold_i);
      until fold_i >= fold_end;
    end
    else
    begin
      x_cm := (LongWord(1) shl B) - 1;
      y_cm := x_cm;
    end;

    if (dual_stereo <> 0) and (i = intensity) then
    begin
      // Switch off dual stereo to do intensity.
      dual_stereo := 0;
      if resynth <> 0 then
        for j := 0 to M * OPUS_EBAND5MS[i] - norm_offset - 1 do
          norm[j] := 0.5 * (norm[j] + norm2[j]);
    end;
    if dual_stereo <> 0 then
    begin
      if last <> 0 then lbOut := emptySlice
      else lbOut := MakeSlice(norm, M * OPUS_EBAND5MS[i] - norm_offset);
      if effective_lowband <> -1 then lb := MakeSlice(norm, effective_lowband)
      else lb := emptySlice;
      x_cm := quant_band(ctx, X, N, bBits div 2, B, lb, LM, lbOut, Q15ONE,
        lowband_scratch, LongInt(x_cm));
      if last <> 0 then lbOut := emptySlice
      else lbOut := MakeSlice(norm2, M * OPUS_EBAND5MS[i] - norm_offset);
      if effective_lowband <> -1 then lb := MakeSlice(norm2, effective_lowband)
      else lb := emptySlice;
      y_cm := quant_band(ctx, Y, N, bBits div 2, B, lb, LM, lbOut, Q15ONE,
        lowband_scratch, LongInt(y_cm));
    end
    else
    begin
      if effective_lowband <> -1 then lb := MakeSlice(norm, effective_lowband)
      else lb := emptySlice;
      if last <> 0 then lbOut := emptySlice
      else lbOut := MakeSlice(norm, M * OPUS_EBAND5MS[i] - norm_offset);
      if hasY then
        x_cm := quant_band_stereo(ctx, X, Y, N, bBits, B, lb, LM, lbOut,
          lowband_scratch, LongInt(x_cm or y_cm))
      else
        x_cm := quant_band(ctx, X, N, bBits, B, lb, LM, lbOut, Q15ONE,
          lowband_scratch, LongInt(x_cm or y_cm));
      y_cm := x_cm;
    end;
    collapse_masks[i * C + 0] := Byte(x_cm);
    collapse_masks[i * C + C - 1] := Byte(y_cm);
    Inc(balance, pulses[i] + tell_f);
    update_lowband := Ord(bBits > (N shl BITRES));
    ctx.avoid_split_noise := 0;
  end;
  seed := ctx.seed;
  ec := ctx.ec;
  if complexity <> 0 then ;
end;

end.
