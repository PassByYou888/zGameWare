{ ****************************************************************************** }
{ * Z.MiniAudio.Gain                                                        * }
{ * ------------------------------------------------------------------------ * }
{ * Volume shaping blocks of miniaudio that were still missing:              * }
{ *   - TmaGainer: ma_gainer. Per channel gains with a linear ramp over       * }
{ *     SmoothTimeInFrames frames plus a master volume, applied in place.     * }
{ *   - TmaFader: ma_fader. A linear fade between two volumes over a fixed    * }
{ *     number of frames, with the same negative cursor trick upstream uses   * }
{ *     for delayed fades (ma_fader_set_fade_ex).                            * }
{ *                                                                          * }
{ * Both blocks are f32 only, exactly like upstream (ma_fader_init rejects    * }
{ * every other format; the gainer is also only used on f32 internally).      * }
{ * The scalar path is a literal translation: the SSE2 special cases of the   * }
{ * upstream gainer only change how the same arithmetic is scheduled.         * }
{ ****************************************************************************** }

unit GW.MiniAudio.Gain;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{$POINTERMATH ON}

interface

uses
  SysUtils,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils;

type
  { ---------------------------------------------------------------------- }
  { Gainer                                                                  }
  { ---------------------------------------------------------------------- }
  ma_gainer_config = record
    Channels: ma_uint32;
    SmoothTimeInFrames: ma_uint32;
  end;

  TmaGainer = class
  private
    FConfig: ma_gainer_config;
    FT: ma_uint32;                 { interpolation cursor, $FFFFFFFF = never set }
    FOldGains: PSingle;
    FNewGains: PSingle;
    FMasterVolume: Single;
    FCallbacks: ma_allocation_callbacks;
    { Current gain of a channel, i.e. the ramp position. }
    function CurrentGain (aChannel: ma_uint32): Single;
    procedure ResetSmoothingTime;
  public
    constructor Create (const aConfig: ma_gainer_config;
      const aCallbacks: ma_allocation_callbacks);
    destructor Destroy; override;

    { Writes aFrameCount frames to aFramesOut, ramping the gains. Nil buffers
      only advance the internal ramp timer, like upstream. }
    function Process (aFramesOut, aFramesIn: Pointer; aFrameCount: ma_uint64): ma_result;
    { Sets the same gain on every channel. }
    function SetGain (aGain: Single): ma_result;
    { Sets one gain per channel (aGains must hold Config.Channels values). }
    function SetGains (aGains: PSingle): ma_result;

    function GetMasterVolume: Single;
    function SetMasterVolume (aVolume: Single): ma_result;

    property Config: ma_gainer_config read FConfig;
    property MasterVolume: Single read FMasterVolume write FMasterVolume;
  end;

  { ---------------------------------------------------------------------- }
  { Fader                                                                   }
  { ---------------------------------------------------------------------- }
  ma_fader_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
  end;

  TmaFader = class
  private
    FConfig: ma_fader_config;
    involumeBeg: Single;
    involumeEnd: Single;
    FLengthInFrames: ma_uint64;
    FCursorInFrames: ma_int64;
  public
    constructor Create (const aConfig: ma_fader_config);

    { Applies the fade. aFramesOut may equal aFramesIn for in place use. }
    function Process (aFramesOut, aFramesIn: Pointer; aFrameCount: ma_uint64): ma_result;

    procedure GetDataFormat (out aFormat: ma_format; out aChannels: ma_uint32;
      out aSampleRate: ma_uint32);
    { volumeBeg < 0 means "start from the current volume". }
    procedure SetFade (aVolumeBeg, aVolumeEnd: Single; aLengthInFrames: ma_uint64);
    procedure SetFadeEx (aVolumeBeg, aVolumeEnd: Single; aLengthInFrames: ma_uint64;
      aStartOffsetInFrames: ma_int64);
    function GetCurrentVolume: Single;

    property Config: ma_fader_config read FConfig;
    property VolumeBeg: Single read involumeBeg;
    property VolumeEnd: Single read involumeEnd;
    property LengthInFrames: ma_uint64 read FLengthInFrames;
    property CursorInFrames: ma_int64 read FCursorInFrames;
  end;

function ma_gainer_config_init (aChannels: ma_uint32;
  aSmoothTimeInFrames: ma_uint32): ma_gainer_config;
function ma_fader_config_init (aFormat: ma_format; aChannels: ma_uint32;
  aSampleRate: ma_uint32): ma_fader_config;

implementation

function MinFrame (a, b: ma_uint64): ma_uint64; inline;
begin
  if a < b then
    Result := a
  else
    Result := b;
end;

const
  { ma_gainer marks "no gain has ever been set" with an all ones counter. }
  GAINER_T_UNSET = ma_uint32($FFFFFFFF);
  { ma_fader clamps the fade cursor to 32 bits, like upstream. }
  FADER_MAX_FRAMES = ma_uint64($FFFFFFFF);

function ma_gainer_config_init (aChannels: ma_uint32;
  aSmoothTimeInFrames: ma_uint32): ma_gainer_config;
begin
  Result.Channels := aChannels;
  Result.SmoothTimeInFrames := aSmoothTimeInFrames;
end;

function ma_fader_config_init (aFormat: ma_format; aChannels: ma_uint32;
  aSampleRate: ma_uint32): ma_fader_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
end;

{ ---------------------------------------------------------------------- }
{ Gainer                                                                  }
{ ---------------------------------------------------------------------- }

constructor TmaGainer.Create (const aConfig: ma_gainer_config;
  const aCallbacks: ma_allocation_callbacks);
var
  i: ma_uint32;
begin
  inherited Create;
  FConfig := aConfig;
  FCallbacks := aCallbacks;
  FMasterVolume := 1.0;
  { Upstream starts with t = -1 so the very first SetGain() is not ramped. }
  FT := GAINER_T_UNSET;
  FOldGains := PSingle(ma_calloc(aConfig.Channels, SizeOf(Single), aCallbacks));
  FNewGains := PSingle(ma_calloc(aConfig.Channels, SizeOf(Single), aCallbacks));
  if (FOldGains = nil) or (FNewGains = nil) then
  begin
    ma_free(FOldGains, aCallbacks);
    ma_free(FNewGains, aCallbacks);
    FOldGains := nil;
    FNewGains := nil;
    raise EOutOfMemory.Create('TmaGainer: cannot allocate the gain arrays');
  end;
  for i := 0 to aConfig.Channels - 1 do
  begin
    FOldGains[i] := 1.0;
    FNewGains[i] := 1.0;
  end;
end;

destructor TmaGainer.Destroy;
begin
  ma_free(FOldGains, FCallbacks);
  ma_free(FNewGains, FCallbacks);
  inherited;
end;

function TmaGainer.CurrentGain (aChannel: ma_uint32): Single;
var
  a: Single;
begin
  if (FConfig.SmoothTimeInFrames = 0) or (FT = GAINER_T_UNSET) then
    Exit(FNewGains[aChannel]);
  a := FT / FConfig.SmoothTimeInFrames;
  if a > 1.0 then
    a := 1.0;
  Result := FOldGains[aChannel] + (FNewGains[aChannel] - FOldGains[aChannel]) * a;
end;

procedure TmaGainer.ResetSmoothingTime;
begin
  { The first gain that is ever set must not be ramped. }
  if FT = GAINER_T_UNSET then
    FT := FConfig.SmoothTimeInFrames
  else
    FT := 0;
end;

function TmaGainer.Process (aFramesOut, aFramesIn: Pointer;
  aFrameCount: ma_uint64): ma_result;
label
  SkipInterpolation;
var
  iFrame: ma_uint64;
  iChannel, channels: ma_uint32;
  interpolated: ma_uint64;
  frameCount: ma_uint64;
  run, delta: PSingle;
  a, d: Single;
  inF32, outF32: PSingle;
  gainNow: Single;
begin
  if FConfig.Channels = 0 then
    Exit(MA_INVALID_ARGS);

  channels := FConfig.Channels;
  frameCount := aFrameCount;

  { How many of the frames still need the ramp. }
  if (FConfig.SmoothTimeInFrames = 0) or (FT >= FConfig.SmoothTimeInFrames) then
    interpolated := 0
  else
  begin
    interpolated := FConfig.SmoothTimeInFrames - FT;
    if interpolated > frameCount then
      interpolated := frameCount;
  end;

  if (aFramesOut = nil) or (aFramesIn = nil) then
  begin
    { Only the timer moves. }
    if FT <> GAINER_T_UNSET then
      FT := ma_uint32(MinFrame(ma_uint64(FT) + interpolated,
        ma_uint64(FConfig.SmoothTimeInFrames)));
    if FT = GAINER_T_UNSET then
      FT := ma_uint32(MinFrame(ma_uint64(FConfig.SmoothTimeInFrames), frameCount));
    Exit(MA_SUCCESS);
  end;

  if interpolated = 0 then
    goto SkipInterpolation;

  { Ramp the gains from old to new while copying. }
  GetMem(run, channels * SizeOf(Single));
  GetMem(delta, channels * SizeOf(Single));
  try
    a := FT / FConfig.SmoothTimeInFrames;
    if a > 1.0 then
      a := 1.0;
    d := 1.0 / FConfig.SmoothTimeInFrames;
    for iChannel := 0 to channels - 1 do
    begin
      gainNow := (FNewGains[iChannel] - FOldGains[iChannel]) * FMasterVolume;
      delta[iChannel] := gainNow * d;
      run[iChannel] := FOldGains[iChannel] * FMasterVolume + gainNow * a;
    end;

    inF32 := PSingle(aFramesIn);
    outF32 := PSingle(aFramesOut);
    for iFrame := 0 to interpolated - 1 do
    begin
      for iChannel := 0 to channels - 1 do
        outF32[iFrame * channels + iChannel] :=
          inF32[iFrame * channels + iChannel] * run[iChannel];
      for iChannel := 0 to channels - 1 do
        run[iChannel] := run[iChannel] + delta[iChannel];
    end;
  finally
    FreeMem(run);
    FreeMem(delta);
  end;

  { The rest of the block simply uses the new gains. }
  aFramesIn := Pointer(PByte(aFramesIn) + interpolated * channels * SizeOf(Single));
  aFramesOut := Pointer(PByte(aFramesOut) + interpolated * channels * SizeOf(Single));
  frameCount := frameCount - interpolated;

SkipInterpolation:
  if (frameCount > 0) and (aFramesOut <> nil) and (aFramesIn <> nil) then
  begin
    GetMem(run, channels * SizeOf(Single));
    try
      for iChannel := 0 to channels - 1 do
        run[iChannel] := FNewGains[iChannel] * FMasterVolume;
      inF32 := PSingle(aFramesIn);
      outF32 := PSingle(aFramesOut);
      for iFrame := 0 to frameCount - 1 do
        for iChannel := 0 to channels - 1 do
          outF32[iFrame * channels + iChannel] :=
            inF32[iFrame * channels + iChannel] * run[iChannel];
    finally
      FreeMem(run);
    end;
  end;

  { Move the ramp cursor, then make sure a later gain change is interpolated. }
  if FT <> GAINER_T_UNSET then
    FT := ma_uint32(MinFrame(ma_uint64(FT) + interpolated,
      ma_uint64(FConfig.SmoothTimeInFrames)));
  if FT = GAINER_T_UNSET then
    FT := ma_uint32(MinFrame(ma_uint64(FConfig.SmoothTimeInFrames), aFrameCount));

  Result := MA_SUCCESS;
end;

function TmaGainer.SetGain (aGain: Single): ma_result;
var
  i: ma_uint32;
begin
  if FConfig.Channels = 0 then
    Exit(MA_INVALID_ARGS);
  for i := 0 to FConfig.Channels - 1 do
  begin
    FOldGains[i] := CurrentGain(i);
    FNewGains[i] := aGain;
  end;
  ResetSmoothingTime;
  Result := MA_SUCCESS;
end;

function TmaGainer.SetGains (aGains: PSingle): ma_result;
var
  i: ma_uint32;
begin
  if (FConfig.Channels = 0) or (aGains = nil) then
    Exit(MA_INVALID_ARGS);
  for i := 0 to FConfig.Channels - 1 do
  begin
    FOldGains[i] := CurrentGain(i);
    FNewGains[i] := aGains[i];
  end;
  ResetSmoothingTime;
  Result := MA_SUCCESS;
end;

function TmaGainer.GetMasterVolume: Single;
begin
  Result := FMasterVolume;
end;

function TmaGainer.SetMasterVolume (aVolume: Single): ma_result;
begin
  FMasterVolume := aVolume;
  Result := MA_SUCCESS;
end;

{ ---------------------------------------------------------------------- }
{ Fader                                                                   }
{ ---------------------------------------------------------------------- }

constructor TmaFader.Create (const aConfig: ma_fader_config);
begin
  inherited Create;
  FConfig := aConfig;
  { Upstream zeroes the object and then sets begin = end = 1, i.e. no fade. }
  involumeBeg := 1.0;
  involumeEnd := 1.0;
  FLengthInFrames := 0;
  FCursorInFrames := 0;
end;

function TmaFader.Process (aFramesOut, aFramesIn: Pointer;
  aFrameCount: ma_uint64): ma_result;
var
  frameCount: ma_uint64;
  iFrame: ma_uint64;
  iChannel: ma_uint32;
  absCursor: ma_uint64;
  a, volume: Single;
  posF, lenF: Double;
  bytesPerFrame: ma_uint32;
  inF32, outF32: PSingle;
begin
  if FConfig.Format <> ma_format_f32 then
    Exit(MA_NOT_IMPLEMENTED);
  if (FConfig.Channels = 0) or (aFramesOut = nil) or (aFramesIn = nil) then
    Exit(MA_INVALID_ARGS);

  bytesPerFrame := ma_get_bytes_per_frame(FConfig.Format, FConfig.Channels);
  frameCount := aFrameCount;

  { A negative cursor means the fade has not started yet: copy untouched. }
  if FCursorInFrames < 0 then
  begin
    absCursor := ma_uint64(0) - ma_uint64(FCursorInFrames);
    if absCursor > frameCount then
      absCursor := frameCount;
    Move(PSingle(aFramesIn)^, PSingle(aFramesOut)^, absCursor * bytesPerFrame);
    FCursorInFrames := FCursorInFrames + ma_int64(absCursor);
    frameCount := frameCount - absCursor;
    aFramesOut := Pointer(PByte(aFramesOut) + absCursor * bytesPerFrame);
    aFramesIn := Pointer(PByte(aFramesIn) + absCursor * bytesPerFrame);
    if frameCount = 0 then
      Exit(MA_SUCCESS);
  end;

  { Keep the cursor inside 32 bits, exactly like upstream. }
  if (frameCount + ma_uint64(FCursorInFrames)) > FADER_MAX_FRAMES then
    frameCount := FADER_MAX_FRAMES - ma_uint64(FCursorInFrames);

  if involumeBeg = involumeEnd then
  begin
    if involumeBeg = 1.0 then
    begin
      Move(PSingle(aFramesIn)^, PSingle(aFramesOut)^, frameCount * bytesPerFrame);
    end
    else
    begin
      inF32 := PSingle(aFramesIn);
      outF32 := PSingle(aFramesOut);
      for iFrame := 0 to frameCount * FConfig.Channels - 1 do
        outF32[iFrame] := inF32[iFrame] * involumeBeg;
    end;
  end
  else if ma_uint64(FCursorInFrames) >= FLengthInFrames then
  begin
    { Past the end of the fade: hold the end volume. }
    inF32 := PSingle(aFramesIn);
    outF32 := PSingle(aFramesOut);
    for iFrame := 0 to frameCount * FConfig.Channels - 1 do
      outF32[iFrame] := inF32[iFrame] * involumeEnd;
  end
  else
  begin
    inF32 := PSingle(aFramesIn);
    outF32 := PSingle(aFramesOut);
    for iFrame := 0 to frameCount - 1 do
    begin
      { a is the position inside the fade, clamped at its end. }
      { FPC 3.2.2 miscompiles Single(CardinalExpr) as a bit reinterpretation, so
        the position is built from Double locals (see Z.MiniAudio.Mp3). }
      posF := ma_uint64(MinFrame(ma_uint64(FCursorInFrames) + ma_uint64(iFrame),
        FLengthInFrames));
      lenF := FLengthInFrames;
      a := posF / lenF;
      volume := involumeBeg + (involumeEnd - involumeBeg) * a;
      for iChannel := 0 to FConfig.Channels - 1 do
        outF32[iFrame * FConfig.Channels + iChannel] :=
          inF32[iFrame * FConfig.Channels + iChannel] * volume;
    end;
  end;

  FCursorInFrames := FCursorInFrames + ma_int64(frameCount);
  Result := MA_SUCCESS;
end;

procedure TmaFader.GetDataFormat (out aFormat: ma_format; out aChannels: ma_uint32;
  out aSampleRate: ma_uint32);
begin
  aFormat := FConfig.Format;
  aChannels := FConfig.Channels;
  aSampleRate := FConfig.SampleRate;
end;

procedure TmaFader.SetFade (aVolumeBeg, aVolumeEnd: Single;
  aLengthInFrames: ma_uint64);
begin
  SetFadeEx(aVolumeBeg, aVolumeEnd, aLengthInFrames, 0);
end;

procedure TmaFader.SetFadeEx (aVolumeBeg, aVolumeEnd: Single;
  aLengthInFrames: ma_uint64; aStartOffsetInFrames: ma_int64);
begin
  if aVolumeBeg < 0 then
    aVolumeBeg := GetCurrentVolume;
  if aLengthInFrames > FADER_MAX_FRAMES then
    aLengthInFrames := FADER_MAX_FRAMES;
  if aStartOffsetInFrames > High(Integer) then
    aStartOffsetInFrames := High(Integer);

  involumeBeg := aVolumeBeg;
  involumeEnd := aVolumeEnd;
  FLengthInFrames := aLengthInFrames;
  { A positive start offset rewinds the cursor so the fade begins later. }
  FCursorInFrames := -aStartOffsetInFrames;
end;

function TmaFader.GetCurrentVolume: Single;
var
  a: Single;
  posF, lenF: Double;
  cursor: ma_int64;
begin
  if (FLengthInFrames = 0) or (involumeBeg = involumeEnd) then
    Exit(involumeEnd);
  cursor := FCursorInFrames;
  if cursor < 0 then
    Exit(involumeBeg);
  if ma_uint64(cursor) >= FLengthInFrames then
    Exit(involumeEnd);
  { Same FPC cast caveat as in Process: divide in Double, store in Single. }
  posF := ma_uint64(cursor);
  lenF := FLengthInFrames;
  a := posF / lenF;
  Result := involumeBeg + (involumeEnd - involumeBeg) * a;
end;

end.
