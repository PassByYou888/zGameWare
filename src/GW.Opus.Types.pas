unit GW.Opus.Types;

// Shared types, constants and small numeric helpers for the pure Pascal
// Opus implementation (CELT layer + Ogg Opus container).
// The numeric model mirrors libopus 1.5.2 built in floating-point mode:
// every opus_val16/opus_val32/celt_norm/celt_sig quantity is a Single.

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

const
  OPUS_VERSION = '1.5.2-pascal-1.0';

  OPUS_OK = 0;
  OPUS_BAD_ARG = -1;
  OPUS_BUFFER_TOO_SMALL = -2;
  OPUS_INTERNAL_ERROR = -3;
  OPUS_INVALID_PACKET = -4;
  OPUS_UNIMPLEMENTED = -5;
  OPUS_INVALID_STATE = -6;
  OPUS_ALLOC_FAIL = -7;

  OPUS_BANDWIDTH_NARROWBAND = 1101;
  OPUS_BANDWIDTH_MEDIUMBAND = 1102;
  OPUS_BANDWIDTH_WIDEBAND = 1103;
  OPUS_BANDWIDTH_SUPERWIDEBAND = 1104;
  OPUS_BANDWIDTH_FULLBAND = 1105;

  // Range coder constants (celt/mfrngcod.h, entcode.h)
  EC_SYM_BITS = 8;
  EC_CODE_BITS = 32;
  EC_SYM_MAX = (1 shl EC_SYM_BITS) - 1;
  EC_CODE_SHIFT = 23;
  EC_CODE_TOP = $80000000;
  EC_CODE_BOT = $00800000;
  EC_CODE_EXTRA = 7;
  EC_UINT_BITS = 8;
  EC_WINDOW_SIZE = 32;
  BITRES = 3;

  // Fixed 48 kHz CELT mode parameters (celt/static_modes_float.h)
  CELT_FS = 48000;
  CELT_OVERLAP = 120;
  CELT_NB_EBANDS = 21;
  CELT_EFF_EBANDS = 21;
  CELT_MAX_LM = 3;
  CELT_NB_SHORT_MDCTS = 8;
  CELT_SHORT_MDCT_SIZE = 120;
  CELT_NB_ALLOC_VECTORS = 11;

  // Decoder / encoder constants
  DECODE_BUFFER_SIZE = 2048;
  MAX_PERIOD = 1024;
  COMBFILTER_MINPERIOD = 15;
  PLC_PITCH_LAG_MAX = 720;
  PLC_PITCH_LAG_MIN = 100;
  CELT_LPC_ORDER = 24;

  SPREAD_NONE = 0;
  SPREAD_LIGHT = 1;
  SPREAD_NORMAL = 2;
  SPREAD_AGGRESSIVE = 3;

  MAX_PSEUDO = 40;
  LOG_MAX_PSEUDO = 6;
  CELT_MAX_PULSES = 128;
  MAX_FINE_BITS = 8;
  FINE_OFFSET = 21;
  QTHETA_OFFSET = 4;
  QTHETA_OFFSET_TWOPHASE = 16;

  EPSILON_F = 1e-15;
  VERY_SMALL_F = 1e-30;
  DB_SHIFT = 10;
  SIG_SHIFT = 12;

  // Encoder application modes
  OPUS_APPLICATION_VOIP = 2048;
  OPUS_APPLICATION_AUDIO = 2049;
  OPUS_APPLICATION_RESTRICTED_LOWDELAY = 2051;

type
  TSingleArray = array of Single;
  TIntArray = array of LongInt;
  TByteArray = array of Byte;
  TWordArray = array of LongWord;

  TComplex = record
    Re: Single;
    Im: Single;
  end;
  TComplexArray = array of TComplex;

  TECDec = record
    buf: PByte;
    storage: LongWord;
    end_offs: LongWord;
    end_window: LongWord;
    nend_bits: LongInt;
    nbits_total: LongInt;
    offs: LongWord;
    rng: LongWord;
    val: LongWord;
    ext: LongWord;
    rem: LongInt;
    error: LongInt;
  end;

  TECEnc = record
    buf: PByte;
    storage: LongWord;
    end_offs: LongWord;
    end_window: LongWord;
    nend_bits: LongInt;
    nbits_total: LongInt;
    offs: LongWord;
    rng: LongWord;
    val: LongWord;
    ext: LongWord;
    rem: LongInt;
    error: LongInt;
  end;

function OPUS_ILOG(v: LongWord): LongInt; inline;
function IMUL32(a, b: LongWord): LongWord; inline;
function IMIN(a, b: LongInt): LongInt; inline;
function IMAX(a, b: LongInt): LongInt; inline;
function MIN_F(a, b: Single): Single; inline;
function MAX_F(a, b: Single): Single; inline;
function celt_sqrt(x: Single): Single; inline;
function celt_rsqrt(x: Single): Single; inline;
function celt_exp2(x: Single): Single;
function celt_log2(x: Single): Single;
function celt_cos_norm(x: Single): Single;
function frac_div32(a, b: Single): Single;
function celt_udiv(n, d: LongWord): LongWord; inline;
function celt_sudiv(n, d: LongInt): LongInt; inline;

implementation

uses Math, Z.Core;

function OPUS_ILOG(v: LongWord): LongInt; inline;
begin
  Result := 0;
  while v <> 0 do
  begin
    Inc(Result);
    v := v shr 1;
  end;
end;

function IMUL32(a, b: LongWord): LongWord; inline;
begin
  Result := LongWord(UInt64(a) * UInt64(b));
end;

function IMIN(a, b: LongInt): LongInt; inline;
begin
  if a < b then Result := a else Result := b;
end;

function IMAX(a, b: LongInt): LongInt; inline;
begin
  if a > b then Result := a else Result := b;
end;

function MIN_F(a, b: Single): Single; inline;
begin
  if a < b then Result := a else Result := b;
end;

function MAX_F(a, b: Single): Single; inline;
begin
  if a > b then Result := a else Result := b;
end;

function celt_sqrt(x: Single): Single; inline;
begin
  if x <= 0 then
    Result := 0
  else
    Result := Sqrt(x);
end;

function celt_rsqrt(x: Single): Single; inline;
begin
  if x <= 0 then
    Result := 0
  else
    Result := 1.0 / Sqrt(x);
end;

function celt_exp2(x: Single): Single;
begin
  if x < -50.0 then
    Result := 0
  else if x > 50.0 then
    Result := 1.0e15
  else
    Result := Exp(x * 0.69314718055994530941723212145818);
end;

function celt_log2(x: Single): Single;
begin
  if x <= 0 then
    Result := -100
  else
    Result := Ln(x) * 1.4426950408889634073599246810019;
end;

// cos(0.5*pi*x); matches libopus celt_cos_norm for the range used here.
function celt_cos_norm(x: Single): Single;
begin
  Result := Cos(0.5 * 3.14159265358979323846 * x);
end;

// Float mode: a/b with epsilon guard identical to the 32-bit frac_div32
// helper when used in float builds.
function frac_div32(a, b: Single): Single;
begin
  if b <= 0 then
    Result := 0
  else
    Result := a / b;
end;

function celt_udiv(n, d: LongWord): LongWord; inline;
begin
  if d = 0 then Result := 0 else Result := n div d;
end;

function celt_sudiv(n, d: LongInt): LongInt; inline;
begin
  if d = 0 then Result := 0 else Result := n div d;
end;

end.
