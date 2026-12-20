unit GW.MiniAudio.Generation;
{ Upstream: miniaudio 0.11.26 -- the "Generation" section: waveform, pulse wave
  and noise generators.

  What it does
  ------------
  Three endless data sources, usable directly by the engine, a node graph or a
  device callback:

  * TmaWaveform  -- sine, square, triangle or sawtooth at a fixed frequency.
  * TmaPulseWave -- a square wave with an adjustable duty cycle.
  * TmaNoise     -- white, pink or brownian noise from a Lehmer LCG, with an
                    optional per channel correlation (DuplicateChannels).

  Each one writes straight into the destination buffer for f32, s16 and s32,
  and rounds through the shared conversion helpers for u8 and s24, so the
  bytes match what Z.MiniAudio.Convert would produce from the same float.

  Deliberate differences from upstream
  ------------------------------------
  1. The generators derive from TmaDataSource directly instead of carrying a
     ma_data_source_base with a vtable; the Pascal library has one data source
     interface and everything else implements it.
  2. ma_lcg_rand_s32 multiplies in 64 bit before the modulus. Upstream relies
     on 32 bit signed overflow, which is undefined in C and differs between
     compilers; the 64 bit form gives the canonical Lehmer sequence. The
     statistics are identical, the individual samples are not (white noise is
     white either way), so tests assert distribution, determinism per seed and
     the pink/brownian spectral tilt rather than byte equality with C.
  3. ma_noise_set_type is unsupported, exactly like upstream (it asserts and
     returns MA_INVALID_OPERATION) -- recreate the generator instead.
  4. There is no ma_pulsewave_type: upstream builds the pulse wave on top of a
     square waveform and a duty cycle, which is what TmaPulseWave does. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.Convert,
  GW.MiniAudio.DataSource;

const
  ma_waveform_type_sine     = 0;
  ma_waveform_type_square   = 1;
  ma_waveform_type_triangle = 2;
  ma_waveform_type_sawtooth = 3;

  ma_noise_type_white    = 0;
  ma_noise_type_pink     = 1;
  ma_noise_type_brownian = 2;

  { Octaves of the pink noise filter bank, upstream MA_PINK_NOISE_BIN_SIZE. }
  MA_PINK_NOISE_BIN_SIZE = 16;

type
  ma_waveform_type = Integer;
  ma_noise_type = Integer;

  ma_waveform_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    WaveformType: ma_waveform_type;
    Amplitude: Double;
    Frequency: Double;
  end;

  ma_pulsewave_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    DutyCycle: Double;            { 0..1, 0.5 is a plain square wave }
    Amplitude: Double;
    Frequency: Double;
  end;

  ma_noise_config = record
    Format: ma_format;
    Channels: ma_uint32;
    NoiseType: ma_noise_type;
    Seed: ma_int32;
    Amplitude: Double;
    DuplicateChannels: Boolean;   { True: every channel gets the same samples }
  end;

function ma_waveform_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aType: ma_waveform_type; aAmplitude, aFrequency: Double): ma_waveform_config;
function ma_pulsewave_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aDutyCycle, aAmplitude, aFrequency: Double): ma_pulsewave_config;
function ma_noise_config_init (aFormat: ma_format; aChannels: ma_uint32;
  aType: ma_noise_type; aSeed: ma_int32; aAmplitude: Double): ma_noise_config;

type
  { ---------------------------------------------------------------------- }
  { TmaWaveform                                                             }
  { ---------------------------------------------------------------------- }
  TmaWaveform = class (TmaDataSource)
  private
    FConfig: ma_waveform_config;
    FAdvance: Double;             { cycles per frame }
    FTime: Double;                { position in cycles }
    procedure UpdateAdvance;
  public
    constructor Create (const aConfig: ma_waveform_config);

    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
      out aFramesRead: ma_uint64): ma_result; override;
    { The pulse wave path: same generator, explicit duty cycle. }
    function ReadPcmFramesWithDuty (aDst: Pointer; aFrameCount: ma_uint64;
      out aFramesRead: ma_uint64; aDutyCycle: Double): ma_result;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; override;
    function GetFormat (out aFormat: ma_format; out aChannels: ma_uint32;
      out aSampleRate: ma_uint32): ma_result; override;
    function GetCursorInPcmFrames: ma_uint64; override;

    procedure SetAmplitude (aAmplitude: Double);
    procedure SetFrequency (aFrequency: Double);
    procedure SetType (aType: ma_waveform_type);
    procedure SetSampleRate (aSampleRate: ma_uint32);

    property Config: ma_waveform_config read FConfig;
    property Amplitude: Double read FConfig.Amplitude;
    property Frequency: Double read FConfig.Frequency;
    property WaveformType: ma_waveform_type read FConfig.WaveformType;
    property SampleRate: ma_uint32 read FConfig.SampleRate;
    property Channels: ma_uint32 read FConfig.Channels;
    { Cycles advanced per output frame, 0 when the frequency is 0. }
    property Advance: Double read FAdvance;
  end;

  { ---------------------------------------------------------------------- }
  { TmaPulseWave                                                            }
  { ---------------------------------------------------------------------- }
  TmaPulseWave = class (TmaDataSource)
  private
    FWave: TmaWaveform;
    FConfig: ma_pulsewave_config;
  public
    constructor Create (const aConfig: ma_pulsewave_config);
    destructor Destroy; override;

    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
      out aFramesRead: ma_uint64): ma_result; override;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; override;
    function GetFormat (out aFormat: ma_format; out aChannels: ma_uint32;
      out aSampleRate: ma_uint32): ma_result; override;
    function GetCursorInPcmFrames: ma_uint64; override;

    procedure SetAmplitude (aAmplitude: Double);
    procedure SetFrequency (aFrequency: Double);
    procedure SetSampleRate (aSampleRate: ma_uint32);
    procedure SetDutyCycle (aDutyCycle: Double);

    property Config: ma_pulsewave_config read FConfig;
    property DutyCycle: Double read FConfig.DutyCycle;
    property Amplitude: Double read FConfig.Amplitude;
    property Frequency: Double read FConfig.Frequency;
    property SampleRate: ma_uint32 read FConfig.SampleRate;
  end;

  { ---------------------------------------------------------------------- }
  { TmaNoise                                                                }
  { ---------------------------------------------------------------------- }
  TmaNoise = class (TmaDataSource)
  private
    FConfig: ma_noise_config;
    FLcgState: ma_int64;
    FPinkBins: array of Double;    { Channels * MA_PINK_NOISE_BIN_SIZE }
    FPinkAccum: array of Double;
    FPinkCounter: array of ma_uint32;
    FBrownAccum: array of Double;
    function RandF64: Double;
    function WhiteSample: Single;
    function PinkSample (aChannel: Integer): Single;
    function BrownianSample (aChannel: Integer): Single;
  public
    constructor Create (const aConfig: ma_noise_config);

    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
      out aFramesRead: ma_uint64): ma_result; override;
    function GetFormat (out aFormat: ma_format; out aChannels: ma_uint32;
      out aSampleRate: ma_uint32): ma_result; override;
    function GetCursorInPcmFrames: ma_uint64; override;

    procedure SetAmplitude (aAmplitude: Double);
    procedure SetSeed (aSeed: ma_int32);
    { Upstream refuses this at runtime; so do we. }
    function SetType (aType: ma_noise_type): ma_result;

    property Config: ma_noise_config read FConfig;
    property Amplitude: Double read FConfig.Amplitude;
    property NoiseType: ma_noise_type read FConfig.NoiseType;
    property Seed: ma_int32 read FConfig.Seed;
  end;

implementation

{ ---------------------------------------------------------------------- }
{ Config helpers                                                          }
{ ---------------------------------------------------------------------- }

function ma_waveform_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aType: ma_waveform_type; aAmplitude, aFrequency: Double): ma_waveform_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.WaveformType := aType;
  Result.Amplitude := aAmplitude;
  Result.Frequency := aFrequency;
end;

function ma_pulsewave_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aDutyCycle, aAmplitude, aFrequency: Double): ma_pulsewave_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.DutyCycle := aDutyCycle;
  Result.Amplitude := aAmplitude;
  Result.Frequency := aFrequency;
end;

function ma_noise_config_init (aFormat: ma_format; aChannels: ma_uint32;
  aType: ma_noise_type; aSeed: ma_int32; aAmplitude: Double): ma_noise_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.NoiseType := aType;
  Result.Seed := aSeed;
  Result.Amplitude := aAmplitude;
  Result.DuplicateChannels := False;
end;

{ ---------------------------------------------------------------------- }
{ Shared writing                                                          }
{ ---------------------------------------------------------------------- }

{ Stores one float sample in the destination format, with exactly the rounding
  of Z.MiniAudio.Convert (u8 and s24 included, so a generator written to s24
  matches a converter run over the same floats). }
procedure StoreSample (aDst: PByte; aFormat: ma_format; aValue: Single);
var
  s24: ma_int32;
begin
  case aFormat of
    ma_format_u8:
      PByte(aDst)^ := ma_round_f32_to_u8(aValue);
    ma_format_s16:
      PSmallInt(aDst)^ := ma_round_f32_to_s16(aValue);
    ma_format_s24:
      begin
        if aValue <= -1.0 then
          s24 := -8388608
        else if aValue >= 1.0 then
          s24 := 8388607
        else
          s24 := ma_int32(Round(aValue * 8388607.0));
        ma_write_s24(aDst, s24);
      end;
    ma_format_s32:
      PInteger(aDst)^ := ma_round_f32_to_s32(aValue);
  else
    PSingle(aDst)^ := aValue;     { f32 }
  end;
end;

{ One cycle of the requested shape, upstream ma_waveform_*_f32. }
function WaveSample (aType: ma_waveform_type; aTime, aDutyCycle, aAmplitude: Double): Single;
var
  f, r: Double;
begin
  case aType of
    ma_waveform_type_square:
      begin
        f := aTime - Int(aTime);
        if f < aDutyCycle then
          r := aAmplitude
        else
          r := -aAmplitude;
        Exit(r);
      end;
    ma_waveform_type_triangle:
      begin
        f := aTime - Int(aTime);
        r := 2 * Abs(2 * (f - 0.5)) - 1;
        Exit(r * aAmplitude);
      end;
    ma_waveform_type_sawtooth:
      begin
        f := aTime - Int(aTime);
        r := 2 * (f - 0.5);
        Exit(r * aAmplitude);
      end;
  else
    Exit(Sin(2 * Pi * aTime) * aAmplitude);
  end;
end;

{ ---------------------------------------------------------------------- }
{ TmaWaveform                                                             }
{ ---------------------------------------------------------------------- }

constructor TmaWaveform.Create (const aConfig: ma_waveform_config);
begin
  inherited Create;
  FConfig := aConfig;
  FTime := 0;
  UpdateAdvance;
end;

procedure TmaWaveform.UpdateAdvance;
begin
  { Upstream: 1 / (sampleRate / frequency). Guard the zero so a stopped
    oscillator does not turn into a NaN. }
  if (FConfig.SampleRate = 0) or (FConfig.Frequency = 0) then
    FAdvance := 0
  else
    FAdvance := 1 / (FConfig.SampleRate / FConfig.Frequency);
end;

function TmaWaveform.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
begin
  Result := ReadPcmFramesWithDuty(aDst, aFrameCount, aFramesRead, 0.5);
end;

function TmaWaveform.ReadPcmFramesWithDuty (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64; aDutyCycle: Double): ma_result;
var
  bps, bpf: ma_uint32;
  frame: ma_uint64;
  ch: ma_uint32;
  s: Single;
  p: PByte;
begin
  aFramesRead := 0;
  if aFrameCount = 0 then
    Exit(MA_INVALID_ARGS);
  if FConfig.Channels = 0 then
    Exit(MA_INVALID_ARGS);
  { A nil destination is legal upstream: nothing to write, but the time base
    must not advance silently either, so we just report success. }
  if aDst = nil then
  begin
    aFramesRead := aFrameCount;
    Exit(MA_SUCCESS);
  end;

  bps := ma_get_bytes_per_sample(FConfig.Format);
  bpf := bps * FConfig.Channels;
  p := PByte(aDst);
  for frame := 0 to aFrameCount - 1 do
  begin
    s := WaveSample(FConfig.WaveformType, FTime, aDutyCycle, FConfig.Amplitude);
    FTime := FTime + FAdvance;
    for ch := 0 to FConfig.Channels - 1 do
      StoreSample(p + frame * bpf + ch * bps, FConfig.Format, s);
  end;
  aFramesRead := aFrameCount;
  Result := MA_SUCCESS;
end;

function TmaWaveform.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  FTime := aFrameIndex * FAdvance;
  Result := MA_SUCCESS;
end;

function TmaWaveform.GetFormat (out aFormat: ma_format; out aChannels: ma_uint32;
  out aSampleRate: ma_uint32): ma_result;
begin
  aFormat := FConfig.Format;
  aChannels := FConfig.Channels;
  aSampleRate := FConfig.SampleRate;
  Result := MA_SUCCESS;
end;

function TmaWaveform.GetCursorInPcmFrames: ma_uint64;
begin
  if FAdvance = 0 then
    Exit(0);
  Result := Trunc(FTime / FAdvance);
end;

procedure TmaWaveform.SetAmplitude (aAmplitude: Double);
begin
  FConfig.Amplitude := aAmplitude;
end;

procedure TmaWaveform.SetFrequency (aFrequency: Double);
begin
  FConfig.Frequency := aFrequency;
  UpdateAdvance;
end;

procedure TmaWaveform.SetType (aType: ma_waveform_type);
begin
  FConfig.WaveformType := aType;
end;

procedure TmaWaveform.SetSampleRate (aSampleRate: ma_uint32);
begin
  FConfig.SampleRate := aSampleRate;
  UpdateAdvance;
end;

{ ---------------------------------------------------------------------- }
{ TmaPulseWave                                                            }
{ ---------------------------------------------------------------------- }

constructor TmaPulseWave.Create (const aConfig: ma_pulsewave_config);
var
  wcfg: ma_waveform_config;
begin
  inherited Create;
  FConfig := aConfig;
  wcfg := ma_waveform_config_init(aConfig.Format, aConfig.Channels, aConfig.SampleRate,
    ma_waveform_type_square, aConfig.Amplitude, aConfig.Frequency);
  FWave := TmaWaveform.Create(wcfg);
end;

destructor TmaPulseWave.Destroy;
begin
  FWave.Free;
  inherited;
end;

function TmaPulseWave.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
begin
  Result := FWave.ReadPcmFramesWithDuty(aDst, aFrameCount, aFramesRead, FConfig.DutyCycle);
end;

function TmaPulseWave.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  Result := FWave.SeekToPcmFrame(aFrameIndex);
end;

function TmaPulseWave.GetFormat (out aFormat: ma_format; out aChannels: ma_uint32;
  out aSampleRate: ma_uint32): ma_result;
begin
  Result := FWave.GetFormat(aFormat, aChannels, aSampleRate);
end;

function TmaPulseWave.GetCursorInPcmFrames: ma_uint64;
begin
  Result := FWave.GetCursorInPcmFrames;
end;

procedure TmaPulseWave.SetAmplitude (aAmplitude: Double);
begin
  FConfig.Amplitude := aAmplitude;
  FWave.SetAmplitude(aAmplitude);
end;

procedure TmaPulseWave.SetFrequency (aFrequency: Double);
begin
  FConfig.Frequency := aFrequency;
  FWave.SetFrequency(aFrequency);
end;

procedure TmaPulseWave.SetSampleRate (aSampleRate: ma_uint32);
begin
  FConfig.SampleRate := aSampleRate;
  FWave.SetSampleRate(aSampleRate);
end;

procedure TmaPulseWave.SetDutyCycle (aDutyCycle: Double);
begin
  if aDutyCycle < 0 then
    aDutyCycle := 0
  else if aDutyCycle > 1 then
    aDutyCycle := 1;
  FConfig.DutyCycle := aDutyCycle;
end;

{ ---------------------------------------------------------------------- }
{ TmaNoise                                                                }
{ ---------------------------------------------------------------------- }

const
  MA_LCG_M = 2147483647;
  MA_LCG_A = 48271;

constructor TmaNoise.Create (const aConfig: ma_noise_config);
var
  ch: ma_uint32;
begin
  inherited Create;
  if aConfig.Channels = 0 then
    raise Exception.Create('TmaNoise: channels must not be zero');
  FConfig := aConfig;
  FLcgState := aConfig.Seed;
  if FConfig.NoiseType = ma_noise_type_pink then
  begin
    SetLength(FPinkBins, FConfig.Channels * MA_PINK_NOISE_BIN_SIZE);
    SetLength(FPinkAccum, FConfig.Channels);
    SetLength(FPinkCounter, FConfig.Channels);
    FillChar(FPinkBins[0], Length(FPinkBins) * SizeOf(Double), 0);
    for ch := 0 to FConfig.Channels - 1 do
    begin
      FPinkAccum[ch] := 0;
      FPinkCounter[ch] := 1;
    end;
  end
  else if FConfig.NoiseType = ma_noise_type_brownian then
  begin
    SetLength(FBrownAccum, FConfig.Channels);
    for ch := 0 to FConfig.Channels - 1 do
      FBrownAccum[ch] := 0;
  end;
end;

function TmaNoise.RandF64: Double;
begin
  FLcgState := (ma_int64(MA_LCG_A) * FLcgState) mod MA_LCG_M;
  Result := FLcgState / 2147483647.0;
end;

function TmaNoise.WhiteSample: Single;
begin
  Result := RandF64 * FConfig.Amplitude;
end;

{ Count trailing zero bits of a 32 bit value, upstream ma_tzcnt32. }
function Tzcnt32 (aValue: ma_uint32): Integer;
var
  x: ma_uint32;
  v: Integer;
begin
  if (aValue and 1) <> 0 then
    Exit(0);
  if aValue = 0 then
    Exit(32);
  x := aValue;
  v := 1;
  if (x and $0000FFFF) = 0 then begin x := x shr 16; Inc(v, 16); end;
  if (x and $000000FF) = 0 then begin x := x shr 8; Inc(v, 8); end;
  if (x and $0000000F) = 0 then begin x := x shr 4; Inc(v, 4); end;
  if (x and $00000003) = 0 then begin x := x shr 2; Inc(v, 2); end;
  Dec(v, Integer(x and $00000001));
  Result := v;
end;

{ Pink noise from the Tonic / firstpr filter bank: one bin per octave, each
  refreshed at its own rate by the trailing zero count of a free running
  counter, and the sum of the bin differences. }
function TmaNoise.PinkSample (aChannel: Integer): Single;
var
  ibin: Integer;
  binPrev, binNext, res: Double;
  base: Integer;
begin
  ibin := Tzcnt32(FPinkCounter[aChannel]) and (MA_PINK_NOISE_BIN_SIZE - 1);
  base := aChannel * MA_PINK_NOISE_BIN_SIZE + ibin;
  binPrev := FPinkBins[base];
  binNext := RandF64;
  FPinkBins[base] := binNext;
  FPinkAccum[aChannel] := FPinkAccum[aChannel] + (binNext - binPrev);
  Inc(FPinkCounter[aChannel]);
  res := (RandF64 + FPinkAccum[aChannel]) / 10;
  Result := res * FConfig.Amplitude;
end;

function TmaNoise.BrownianSample (aChannel: Integer): Single;
var
  res: Double;
begin
  res := (RandF64 + FBrownAccum[aChannel]) / 1.005;   { stay inside -1..1 }
  FBrownAccum[aChannel] := res;
  res := res / 20;
  Result := res * FConfig.Amplitude;
end;

function TmaNoise.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
var
  bps, bpf: ma_uint32;
  frame: ma_uint64;
  ch: ma_uint32;
  s: Single;
  p: PByte;
begin
  aFramesRead := 0;
  if aFrameCount = 0 then
    Exit(MA_INVALID_ARGS);
  if aDst = nil then
  begin
    aFramesRead := aFrameCount;
    Exit(MA_SUCCESS);
  end;

  bps := ma_get_bytes_per_sample(FConfig.Format);
  bpf := bps * FConfig.Channels;
  p := PByte(aDst);
  for frame := 0 to aFrameCount - 1 do
  begin
    case FConfig.NoiseType of
      ma_noise_type_pink:
        if FConfig.DuplicateChannels then
        begin
          s := PinkSample(0);
          for ch := 0 to FConfig.Channels - 1 do
            StoreSample(p + frame * bpf + ch * bps, FConfig.Format, s);
        end
        else
          for ch := 0 to FConfig.Channels - 1 do
            StoreSample(p + frame * bpf + ch * bps, FConfig.Format, PinkSample(ch));
      ma_noise_type_brownian:
        if FConfig.DuplicateChannels then
        begin
          s := BrownianSample(0);
          for ch := 0 to FConfig.Channels - 1 do
            StoreSample(p + frame * bpf + ch * bps, FConfig.Format, s);
        end
        else
          for ch := 0 to FConfig.Channels - 1 do
            StoreSample(p + frame * bpf + ch * bps, FConfig.Format, BrownianSample(ch));
    else
      if FConfig.DuplicateChannels then
      begin
        s := WhiteSample;
        for ch := 0 to FConfig.Channels - 1 do
          StoreSample(p + frame * bpf + ch * bps, FConfig.Format, s);
      end
      else
        for ch := 0 to FConfig.Channels - 1 do
          StoreSample(p + frame * bpf + ch * bps, FConfig.Format, WhiteSample);
    end;
  end;
  aFramesRead := aFrameCount;
  Result := MA_SUCCESS;
end;

function TmaNoise.GetFormat (out aFormat: ma_format; out aChannels: ma_uint32;
  out aSampleRate: ma_uint32): ma_result;
begin
  aFormat := FConfig.Format;
  aChannels := FConfig.Channels;
  aSampleRate := 0;   { Noise is rate independent; upstream's config has no rate. }
  Result := MA_SUCCESS;
end;

function TmaNoise.GetCursorInPcmFrames: ma_uint64;
begin
  Result := 0;   { Noise has no position, like upstream. }
end;

procedure TmaNoise.SetAmplitude (aAmplitude: Double);
begin
  FConfig.Amplitude := aAmplitude;
end;

procedure TmaNoise.SetSeed (aSeed: ma_int32);
begin
  FConfig.Seed := aSeed;
  FLcgState := aSeed;
end;

function TmaNoise.SetType (aType: ma_noise_type): ma_result;
begin
  { Upstream: asserting stub that returns MA_INVALID_OPERATION; changing the
    type would need a different state layout. }
  if aType = FConfig.NoiseType then
    Exit(MA_SUCCESS);
  Result := MA_INVALID_OPERATION;
end;

end.
