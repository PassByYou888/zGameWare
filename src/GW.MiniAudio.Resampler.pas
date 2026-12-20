unit GW.MiniAudio.Resampler;
{ Upstream: miniaudio 0.11.26 -- the linear resampler (the default algorithm)
  and the ma_resampler facade that selects between algorithms.

  What is ported here
  -------------------
  * ma_linear_resampler: config, init, set_rate, set_rate_ratio, reset,
    process, input/output latency, required input frame count and expected
    output frame count. The interpolation math and the timer bookkeeping are a
    frame for frame port of the upstream f32 path, including the low-pass
    filter that upstream runs either on the input side (downsampling) or on the
    output side (upsampling).
  * ma_resampler: a thin facade over the algorithm enum in Z.MiniAudio.Types.

  Deliberate differences from upstream
  ------------------------------------
  1. f32 only. Upstream also has an s16 path with fixed point interpolation;
     the rest of this library is f32 only, so the s16 path is not ported and
     init returns MA_INVALID_ARGS for other formats.
  2. The sample rates stored in the config are the *reduced* ones (divided by
     their greatest common factor), exactly like upstream. Reading them back
     therefore reports the reduced values, not what was passed in.
  3. Upstream initialises the low-pass filter even for a 1:1 ratio, which
     requests a cutoff of exactly Nyquist. ma_lpf_get_coefficients in this
     library validates the cutoff strictly (cutoff < sampleRate / 2) and would
     reject it. Since upstream itself bypasses filtering whenever the reduced
     rates are equal, a 1:1 resampler here simply has no filter at all.
  4. Upstream re-scales the timer against the *old* output rate without
     guarding against a zero denominator on the first init; that would divide
     by zero. The very first init always has inTimeFrac = 0, so the adjustment
     is skipped in that case.
  5. ma_resample_algorithm_speex and ma_resample_algorithm_custom are accepted
     by the config but a TmaResampler built for them returns
     MA_NOT_IMPLEMENTED from process (no custom vtable machinery in Pascal).

  Units: "frames" are interleaved frames; every buffer is f32 interleaved with
  config.channels channels. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.NodeGraph;   { TmaLpf + ma_lpf_config }

const
  { Upstream: MA_DEFAULT_RESAMPLER_LPF_ORDER (4 while MA_MAX_FILTER_ORDER >= 4). }
  MA_DEFAULT_RESAMPLER_LPF_ORDER = 4;

type
  ma_linear_resampler_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRateIn: ma_uint32;
    SampleRateOut: ma_uint32;
    { 0 disables the low-pass filter. }
    LpfOrder: ma_uint32;
    { Fraction of Nyquist; 1 = Nyquist, 0.5 = half Nyquist. Must be <= 1. }
    LpfNyquistFactor: Double;
  end;

function ma_linear_resampler_config_init (aFormat: ma_format; aChannels,
  aSampleRateIn, aSampleRateOut: ma_uint32): ma_linear_resampler_config;

type
  TmaLinearResampler = class
  private
    FConfig: ma_linear_resampler_config;
    FInAdvanceInt: ma_uint32;
    FInAdvanceFrac: ma_uint32;
    FInTimeInt: ma_uint32;
    FInTimeFrac: ma_uint32;
    FX0: TArray<Single>;          { previous input frame }
    FX1: TArray<Single>;          { next input frame }
    FLpf: TmaLpf;
    FFilterActive: Boolean;       { sections exist and the reduced rates differ }
    procedure AdjustTimerForNewRate (aOldSampleRateOut, aNewSampleRateOut: ma_uint32);
    function SetRateInternal (aSampleRateIn, aSampleRateOut: ma_uint32;
      aAlreadyInitialized: Boolean): ma_result;
  public
    constructor Create (const aConfig: ma_linear_resampler_config);
    destructor Destroy; override;

    { Changing the rate keeps the cached input frames and the filter state
      (upstream re-inits the filter instead of recreating it). }
    function SetRate (aSampleRateIn, aSampleRateOut: ma_uint32): ma_result;
    { aRatioInOut is sampleRateIn / sampleRateOut, i.e. > 1 speeds playback up
      (higher pitch), < 1 slows it down. }
    function SetRateRatio (aRatioInOut: Single): ma_result;
    procedure Reset;

    { aFramesIn is the number of frames available at aIn, aFramesOut the space
      available at aOut; both are replaced with the counts actually used.
      Either pointer may be nil to advance the resampler without producing or
      consuming data, exactly like upstream. }
    function Process (aIn: PSingle; var aFramesIn: ma_uint64;
      aOut: PSingle; var aFramesOut: ma_uint64): ma_result;

    function InputLatency: ma_uint64;
    function OutputLatency: ma_uint64;
    function RequiredInputFrameCount (aOutputFrameCount: ma_uint64): ma_uint64;
    function ExpectedOutputFrameCount (aInputFrameCount: ma_uint64): ma_uint64;

    property Config: ma_linear_resampler_config read FConfig;
    property Channels: ma_uint32 read FConfig.Channels;
    property SampleRateIn: ma_uint32 read FConfig.SampleRateIn;
    property SampleRateOut: ma_uint32 read FConfig.SampleRateOut;
    property FilterActive: Boolean read FFilterActive;
    property Filter: TmaLpf read FLpf;
  end;

  ma_resampler_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRateIn: ma_uint32;
    SampleRateOut: ma_uint32;
    Algorithm: ma_resample_algorithm;
    { linear.lpfOrder upstream. }
    LpfOrder: ma_uint32;
  end;

function ma_resampler_config_init (aFormat: ma_format; aChannels,
  aSampleRateIn, aSampleRateOut: ma_uint32;
  aAlgorithm: ma_resample_algorithm = ma_resample_algorithm_linear): ma_resampler_config;

type
  { Facade matching upstream's ma_resampler: same config, dispatch by
    algorithm. Only the linear algorithm is implemented. }
  TmaResampler = class
  private
    FConfig: ma_resampler_config;
    FLinear: TmaLinearResampler;
    function GetSupported: Boolean;
  public
    constructor Create (const aConfig: ma_resampler_config);
    destructor Destroy; override;
    function SetRate (aSampleRateIn, aSampleRateOut: ma_uint32): ma_result;
    function SetRateRatio (aRatioInOut: Single): ma_result;
    procedure Reset;
    function Process (aIn: PSingle; var aFramesIn: ma_uint64;
      aOut: PSingle; var aFramesOut: ma_uint64): ma_result;
    function InputLatency: ma_uint64;
    function OutputLatency: ma_uint64;
    function RequiredInputFrameCount (aOutputFrameCount: ma_uint64): ma_uint64;
    function ExpectedOutputFrameCount (aInputFrameCount: ma_uint64): ma_uint64;

    property Config: ma_resampler_config read FConfig;
    property Supported: Boolean read GetSupported;
    property Linear: TmaLinearResampler read FLinear;
  end;

implementation

function ma_linear_resampler_config_init (aFormat: ma_format; aChannels,
  aSampleRateIn, aSampleRateOut: ma_uint32): ma_linear_resampler_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRateIn := aSampleRateIn;
  Result.SampleRateOut := aSampleRateOut;
  Result.LpfOrder := MA_DEFAULT_RESAMPLER_LPF_ORDER;
  Result.LpfNyquistFactor := 1;
end;

function ma_resampler_config_init (aFormat: ma_format; aChannels,
  aSampleRateIn, aSampleRateOut: ma_uint32;
  aAlgorithm: ma_resample_algorithm): ma_resampler_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRateIn := aSampleRateIn;
  Result.SampleRateOut := aSampleRateOut;
  Result.Algorithm := aAlgorithm;
  Result.LpfOrder := MA_DEFAULT_RESAMPLER_LPF_ORDER;
end;

{ ---------------------------------------------------------------------- }
{ TmaLinearResampler                                                      }
{ ---------------------------------------------------------------------- }

constructor TmaLinearResampler.Create (const aConfig: ma_linear_resampler_config);
begin
  inherited Create;
  FConfig := aConfig;
  if (FConfig.Format <> ma_format_f32) or (FConfig.Channels = 0) or
     (FConfig.SampleRateIn = 0) or (FConfig.SampleRateOut = 0) or
     (FConfig.LpfOrder > 8) then
    raise Exception.Create('TmaLinearResampler: invalid configuration');
  if FConfig.LpfNyquistFactor <= 0 then
    FConfig.LpfNyquistFactor := 1;

  SetLength(FX0, FConfig.Channels);
  SetLength(FX1, FConfig.Channels);
  FLpf := TmaLpf.Create(ma_lpf_config_init(ma_format_f32, FConfig.Channels,
    FConfig.SampleRateIn, FConfig.SampleRateIn / 4, 0));

  FInTimeInt := 0;
  FInTimeFrac := 0;
  FInAdvanceInt := 0;
  FInAdvanceFrac := 0;
  FFilterActive := False;

  if SetRateInternal(FConfig.SampleRateIn, FConfig.SampleRateOut, False) <> MA_SUCCESS then
    raise Exception.Create('TmaLinearResampler: cannot set rate');

  { Force one input frame to be loaded for the first output frame. }
  FInTimeInt := 1;
  FInTimeFrac := 0;
end;

destructor TmaLinearResampler.Destroy;
begin
  FLpf.Free;
  inherited;
end;

procedure TmaLinearResampler.AdjustTimerForNewRate (aOldSampleRateOut,
  aNewSampleRateOut: ma_uint32);
var
  whole, fract: ma_uint32;
begin
  { First init: the timer is empty, so there is nothing to rescale. Upstream
    divides by the old rate unconditionally here, which would trap on the very
    first call. }
  if aOldSampleRateOut = 0 then
    Exit;
  if aNewSampleRateOut = 0 then
    Exit;

  whole := FInTimeFrac div aOldSampleRateOut;
  fract := FInTimeFrac mod aOldSampleRateOut;

  FInTimeFrac := (whole * aNewSampleRateOut) +
    ((fract * aNewSampleRateOut) div aOldSampleRateOut);

  { Keep the fractional part below the output rate. }
  Inc(FInTimeInt, FInTimeFrac div aNewSampleRateOut);
  FInTimeFrac := FInTimeFrac mod aNewSampleRateOut;
end;

function TmaLinearResampler.SetRateInternal (aSampleRateIn,
  aSampleRateOut: ma_uint32; aAlreadyInitialized: Boolean): ma_result;
var
  gcf, lpfRate: ma_uint32;
  cutoff: Double;
  lpfConfig: ma_lpf_config;
  oldSampleRateOut: ma_uint32;
begin
  if (aSampleRateIn = 0) or (aSampleRateOut = 0) then
    Exit(MA_INVALID_ARGS);
  if FConfig.LpfOrder > 8 then
    Exit(MA_INVALID_ARGS);

  oldSampleRateOut := FConfig.SampleRateOut;

  FConfig.SampleRateIn := aSampleRateIn;
  FConfig.SampleRateOut := aSampleRateOut;

  { Simplify the ratio. }
  gcf := ma_gcd(FConfig.SampleRateIn, FConfig.SampleRateOut);
  if gcf = 0 then
    gcf := 1;
  FConfig.SampleRateIn := FConfig.SampleRateIn div gcf;
  FConfig.SampleRateOut := FConfig.SampleRateOut div gcf;

  if FConfig.SampleRateIn = FConfig.SampleRateOut then
  begin
    { 1:1 -- upstream never filters in this case (it would glitch), and our
      coefficient routine rejects a Nyquist cutoff, so build an empty cascade. }
    FFilterActive := False;
    lpfConfig := ma_lpf_config_init(ma_format_f32, FConfig.Channels,
      FConfig.SampleRateIn, FConfig.SampleRateIn / 4, 0);
    if aAlreadyInitialized then
      Result := FLpf.Reinit(lpfConfig)
    else
    begin
      FLpf.Free;
      FLpf := TmaLpf.Create(lpfConfig);
      Result := MA_SUCCESS;
    end;
    if Result <> MA_SUCCESS then
      Exit;
  end
  else
  begin
    if FConfig.SampleRateIn > FConfig.SampleRateOut then
      lpfRate := FConfig.SampleRateIn
    else
      lpfRate := FConfig.SampleRateOut;
    if FConfig.SampleRateIn < FConfig.SampleRateOut then
      cutoff := FConfig.SampleRateIn * 0.5 * FConfig.LpfNyquistFactor
    else
      cutoff := FConfig.SampleRateOut * 0.5 * FConfig.LpfNyquistFactor;

    lpfConfig := ma_lpf_config_init(ma_format_f32, FConfig.Channels, lpfRate,
      cutoff, FConfig.LpfOrder);
    if aAlreadyInitialized then
      Result := FLpf.Reinit(lpfConfig)
    else
    begin
      FLpf.Free;
      FLpf := TmaLpf.Create(lpfConfig);
      Result := MA_SUCCESS;
    end;
    if Result <> MA_SUCCESS then
      Exit;
    FFilterActive := FLpf.SectionCount > 0;
  end;

  FInAdvanceInt := FConfig.SampleRateIn div FConfig.SampleRateOut;
  FInAdvanceFrac := FConfig.SampleRateIn mod FConfig.SampleRateOut;

  AdjustTimerForNewRate(oldSampleRateOut, FConfig.SampleRateOut);
  Result := MA_SUCCESS;
end;

function TmaLinearResampler.SetRate (aSampleRateIn,
  aSampleRateOut: ma_uint32): ma_result;
begin
  Result := SetRateInternal(aSampleRateIn, aSampleRateOut, True);
end;

function TmaLinearResampler.SetRateRatio (aRatioInOut: Single): ma_result;
var
  n, d: ma_uint32;
  ratio: Double;
begin
  if aRatioInOut <= 0 then
    Exit(MA_INVALID_ARGS);
  d := 1000000;
  ratio := aRatioInOut * d;
  if ratio < 1 then
    Exit(MA_INVALID_ARGS);    { Ratio too small. }
  if ratio > 4294967295 then
    Exit(MA_INVALID_ARGS);
  n := ma_uint32(Trunc(ratio));
  if n = 0 then
    Exit(MA_INVALID_ARGS);
  Result := SetRate(n, d);
end;

procedure TmaLinearResampler.Reset;
begin
  FInTimeInt := 1;   { upstream forces an input sample to be loaded first }
  FInTimeFrac := 0;
  if Length(FX0) > 0 then
    FillChar(FX0[0], Length(FX0) * SizeOf(Single), 0);
  if Length(FX1) > 0 then
    FillChar(FX1[0], Length(FX1) * SizeOf(Single), 0);
  FLpf.Reset;
end;

function TmaLinearResampler.Process (aIn: PSingle; var aFramesIn: ma_uint64;
  aOut: PSingle; var aFramesOut: ma_uint64): ma_result;
var
  frameCountIn, frameCountOut, processedIn, processedOut: ma_uint64;
  inPtr, outPtr: PSingle;
  ch, channels: Integer;
  down: Boolean;
  timeInt, timeFrac, rateOut: ma_uint32;
  a: Single;
begin
  channels := Integer(FConfig.Channels);
  if channels <= 0 then
    Exit(MA_INVALID_ARGS);

  frameCountIn := aFramesIn;
  frameCountOut := aFramesOut;
  processedIn := 0;
  processedOut := 0;
  inPtr := aIn;
  outPtr := aOut;
  rateOut := FConfig.SampleRateOut;
  down := FConfig.SampleRateIn > FConfig.SampleRateOut;
  timeInt := FInTimeInt;
  timeFrac := FInTimeFrac;

  while processedOut < frameCountOut do
  begin
    { Load the next input frame(s). While downsampling every input frame has
      to go through the filter, even the ones that never reach the output. }
    while (timeInt > 0) and (frameCountIn > processedIn) do
    begin
      if inPtr <> nil then
      begin
        for ch := 0 to channels - 1 do
        begin
          FX0[ch] := FX1[ch];
          FX1[ch] := inPtr[ch];
        end;
        Inc(inPtr, channels);
      end
      else
      begin
        for ch := 0 to channels - 1 do
        begin
          FX0[ch] := FX1[ch];
          FX1[ch] := 0;
        end;
      end;

      if FFilterActive and down then
        FLpf.Process(PSingle(@FX1[0]), PSingle(@FX1[0]), 1);

      Inc(processedIn);
      Dec(timeInt);
    end;

    if timeInt > 0 then
      Break;   { Ran out of input data. }

    { The frames are loaded and filtered; emit the interpolated output frame. }
    if outPtr <> nil then
    begin
      a := timeFrac / rateOut;
      for ch := 0 to channels - 1 do
        outPtr[ch] := FX0[ch] + (FX1[ch] - FX0[ch]) * a;

      if FFilterActive and (not down) then
        FLpf.Process(outPtr, outPtr, 1);

      Inc(outPtr, channels);
    end;

    Inc(processedOut);

    { Advance time forward. }
    Inc(timeInt, FInAdvanceInt);
    Inc(timeFrac, FInAdvanceFrac);
    if timeFrac >= rateOut then
    begin
      Dec(timeFrac, rateOut);
      Inc(timeInt);
    end;
  end;

  FInTimeInt := timeInt;
  FInTimeFrac := timeFrac;
  aFramesIn := processedIn;
  aFramesOut := processedOut;

  Result := MA_SUCCESS;
end;

function TmaLinearResampler.InputLatency: ma_uint64;
begin
  { Upstream: 1 + ma_lpf_get_latency(), and the cascade latency of an
    odd/even Butterworth order is exactly the order itself. }
  if FFilterActive then
    Result := 1 + FConfig.LpfOrder
  else
    Result := 1;
end;

function TmaLinearResampler.OutputLatency: ma_uint64;
begin
  Result := InputLatency * FConfig.SampleRateOut div FConfig.SampleRateIn;
end;

function TmaLinearResampler.RequiredInputFrameCount (aOutputFrameCount: ma_uint64): ma_uint64;
var
  outCount: ma_uint64;
begin
  if aOutputFrameCount = 0 then
    Exit(0);

  { Any whole input frames are consumed before the first output frame. }
  Result := FInTimeInt;
  outCount := aOutputFrameCount - 1;
  Inc(Result, outCount * FInAdvanceInt);
  Inc(Result, (ma_uint64(FInTimeFrac) + outCount * FInAdvanceFrac) div FConfig.SampleRateOut);
end;

function TmaLinearResampler.ExpectedOutputFrameCount (aInputFrameCount: ma_uint64): ma_uint64;
var
  outCount: ma_uint64;
  preliminaryInput: ma_uint64;
begin
  outCount := (aInputFrameCount * FConfig.SampleRateOut) div FConfig.SampleRateIn;
  preliminaryInput := FInTimeInt + outCount * FInAdvanceInt +
    (ma_uint64(FInTimeFrac) + outCount * FInAdvanceFrac) div FConfig.SampleRateOut;
  if preliminaryInput <= aInputFrameCount then
    Inc(outCount);
  Result := outCount;
end;

{ ---------------------------------------------------------------------- }
{ TmaResampler                                                            }
{ ---------------------------------------------------------------------- }

constructor TmaResampler.Create (const aConfig: ma_resampler_config);
var
  lcfg: ma_linear_resampler_config;
begin
  inherited Create;
  FConfig := aConfig;
  FLinear := nil;
  if FConfig.Algorithm = ma_resample_algorithm_linear then
  begin
    lcfg := ma_linear_resampler_config_init(FConfig.Format, FConfig.Channels,
      FConfig.SampleRateIn, FConfig.SampleRateOut);
    lcfg.LpfOrder := FConfig.LpfOrder;
    FLinear := TmaLinearResampler.Create(lcfg);
  end;
end;

destructor TmaResampler.Destroy;
begin
  FLinear.Free;
  inherited;
end;

function TmaResampler.GetSupported: Boolean;
begin
  Result := FLinear <> nil;
end;

function TmaResampler.SetRate (aSampleRateIn, aSampleRateOut: ma_uint32): ma_result;
begin
  if FLinear = nil then
    Exit(MA_NOT_IMPLEMENTED);
  FConfig.SampleRateIn := aSampleRateIn;
  FConfig.SampleRateOut := aSampleRateOut;
  Result := FLinear.SetRate(aSampleRateIn, aSampleRateOut);
end;

function TmaResampler.SetRateRatio (aRatioInOut: Single): ma_result;
begin
  if FLinear = nil then
    Exit(MA_NOT_IMPLEMENTED);
  Result := FLinear.SetRateRatio(aRatioInOut);
end;

procedure TmaResampler.Reset;
begin
  if FLinear <> nil then
    FLinear.Reset;
end;

function TmaResampler.Process (aIn: PSingle; var aFramesIn: ma_uint64;
  aOut: PSingle; var aFramesOut: ma_uint64): ma_result;
begin
  if FLinear = nil then
    Exit(MA_NOT_IMPLEMENTED);
  Result := FLinear.Process(aIn, aFramesIn, aOut, aFramesOut);
end;

function TmaResampler.InputLatency: ma_uint64;
begin
  if FLinear = nil then
    Exit(0);
  Result := FLinear.InputLatency;
end;

function TmaResampler.OutputLatency: ma_uint64;
begin
  if FLinear = nil then
    Exit(0);
  Result := FLinear.OutputLatency;
end;

function TmaResampler.RequiredInputFrameCount (aOutputFrameCount: ma_uint64): ma_uint64;
begin
  if FLinear = nil then
    Exit(0);
  Result := FLinear.RequiredInputFrameCount(aOutputFrameCount);
end;

function TmaResampler.ExpectedOutputFrameCount (aInputFrameCount: ma_uint64): ma_uint64;
begin
  if FLinear = nil then
    Exit(0);
  Result := FLinear.ExpectedOutputFrameCount(aInputFrameCount);
end;

end.
