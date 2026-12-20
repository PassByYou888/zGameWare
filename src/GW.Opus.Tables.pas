unit GW.Opus.Tables;

// Static tables of the 48 kHz / 960-sample CELT mode extracted verbatim from
// libopus 1.5.2 (celt/static_modes_float.h, modes.c, quant_bands.c, rate.c,
// cwrs.c, bands.c). The data include files are machine generated from the
// reference sources; see README.md for the exact upstream revision.

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Opus.Types;

const
{$I GW.Opus.ModeData.inc}
{$I GW.Opus.BandData.inc}
{$I GW.Opus.QuantData.inc}
{$I GW.Opus.RateData.inc}
{$I GW.Opus.CwrsData.inc}
{$I GW.Opus.BandsData.inc}

  // Pre-emphasis coefficients of the 48 kHz mode (mode->preemph[0..3]).
  OPUS_PREEMPH0: Single = 0.85000610;
  OPUS_PREEMPH1: Single = 0.0;
  OPUS_PREEMPH2: Single = 1.0;
  OPUS_PREEMPH3: Single = 1.0;

function get_pulses(i: LongInt): LongInt; inline;
function bits2pulses(band, LM, bits: LongInt): LongInt;
function pulses2bits(band, LM, pulses: LongInt): LongInt;
procedure init_caps(cap: TIntArray; LM, C: LongInt);
function e_prob_get(LM, intra, idx: LongInt): Byte; inline;

implementation

function get_pulses(i: LongInt): LongInt; inline;
begin
  if i < 8 then
    Result := i
  else
    Result := (8 + (i and 7)) shl ((i shr 3) - 1);
end;

// Port of bits2pulses() from celt/rate.h using the static cache tables.
function bits2pulses(band, LM, bits: LongInt): LongInt;
var
  i, lo, hi, mid, idxBase, c: LongInt;
begin
  Inc(LM);
  idxBase := OPUS_CACHE_INDEX50[LM * CELT_NB_EBANDS + band];
  lo := 0;
  hi := OPUS_CACHE_BITS50[idxBase];
  Dec(bits);
  for i := 0 to LOG_MAX_PSEUDO - 1 do
  begin
    mid := (lo + hi + 1) shr 1;
    if LongInt(OPUS_CACHE_BITS50[idxBase + mid]) >= bits then
      hi := mid
    else
      lo := mid;
  end;
  if lo = 0 then c := -1 else c := OPUS_CACHE_BITS50[idxBase + lo];
  if bits - c <= LongInt(OPUS_CACHE_BITS50[idxBase + hi]) - bits then
    Result := lo
  else
    Result := hi;
end;

function pulses2bits(band, LM, pulses: LongInt): LongInt;
var
  idxBase: LongInt;
begin
  Inc(LM);
  idxBase := OPUS_CACHE_INDEX50[LM * CELT_NB_EBANDS + band];
  if pulses = 0 then
    Result := 0
  else
    Result := OPUS_CACHE_BITS50[idxBase + pulses] + 1;
end;

procedure init_caps(cap: TIntArray; LM, C: LongInt);
var
  i, N: LongInt;
begin
  for i := 0 to CELT_NB_EBANDS - 1 do
  begin
    N := (OPUS_EBAND5MS[i + 1] - OPUS_EBAND5MS[i]) shl LM;
    cap[i] := ((LongInt(OPUS_CACHE_CAPS50[CELT_NB_EBANDS * (2 * LM + C - 1) + i]) + 64) * C * N) shr 2;
  end;
end;

function e_prob_get(LM, intra, idx: LongInt): Byte; inline;
begin
  Result := OPUS_E_PROB_MODEL[(LM * 2 + intra) * 42 + idx];
end;

end.
