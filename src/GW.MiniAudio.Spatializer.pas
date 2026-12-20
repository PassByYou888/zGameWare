{ ****************************************************************************** }
{ * Z.MiniAudio.Spatializer                                                    * }
{ * -------------------------------------------------------------------------- * }
{ * Panner, listener and spatializer, ported from miniaudio (0.11.26).         * }
{ *                                                                            * }
{ * What is here:                                                              * }
{ *   - ma_vec3f helpers (add/sub/scale/dot/cross/length/normalise).           * }
{ *   - TmaPanner: the stereo balance and pan modes of ma_panner.              * }
{ *   - TmaSpatializerListener and TmaSpatializer: distance attenuation        * }
{ *     (inverse / linear / exponential), cone and listener angular gain,      * }
{ *     per channel panning gains, gain smoothing through an internal gainer   * }
{ *     and the doppler pitch ratio (public as DopplerPitch, like upstream).   * }
{ *                                                                            * }
{ * Deliberate differences from upstream, stated openly:                       * }
{ *   - f32 only, like the rest of the node processing here.                   * }
{ *   - channelsIn must equal channelsOut. Upstream converts through a channel * }
{ *     map (ma_channel_map_apply_f32); the graph has a fixed channel count,   * }
{ *     so no conversion is needed and none is done.                           * }
{ *   - the channel map of the output is the miniaudio default for the given   * }
{ *     channel count (side left / side right for stereo), exposed as          * }
{ *     ChannelMapOut so callers can look at it.                               * }
{ *   - the gainer is scalar (the upstream SIMD paths are an optimisation of   * }
{ *     the same maths) and runs the same interpolation over                   * }
{ *     GainSmoothTimeInFrames frames.                                         * }
{ *   - the C atomics around the settable properties are dropped: the graph is * }
{ *     pulled from one thread.                                                * }
{ ****************************************************************************** }

unit GW.MiniAudio.Spatializer;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Math,
  GW.MiniAudio.Types;

const
  { Same values as the ma_vec3f defaults in miniaudio. }
  MA_SPATIALIZER_DEFAULT_SPEED_OF_SOUND = 343.3;
  MA_SPATIALIZER_FULL_CIRCLE          = 6.283185;

type
  ma_pan_mode = (ma_pan_mode_balance, ma_pan_mode_pan);
  ma_attenuation_model = (ma_attenuation_model_none, ma_attenuation_model_inverse,
    ma_attenuation_model_linear, ma_attenuation_model_exponential);
  ma_positioning = (ma_positioning_absolute, ma_positioning_relative);
  ma_handedness = (ma_handedness_right, ma_handedness_left);

  ma_vec3f = record
    x: Single;
    y: Single;
    z: Single;
  end;

  { ---------------------------------------------------------------------- }
  { Vector helpers (ma_vec3f_*)                                             }
  { ---------------------------------------------------------------------- }
function ma_vec3f_init_3f (aX, aY, aZ: Single): ma_vec3f;
function ma_vec3f_add (aA, aB: ma_vec3f): ma_vec3f;
function ma_vec3f_sub (aA, aB: ma_vec3f): ma_vec3f;
function ma_vec3f_neg (aA: ma_vec3f): ma_vec3f;
function ma_vec3f_scale (aA: ma_vec3f; aScale: Single): ma_vec3f;
function ma_vec3f_dot (aA, aB: ma_vec3f): Single;
function ma_vec3f_cross (aA, aB: ma_vec3f): ma_vec3f;
function ma_vec3f_len2 (aA: ma_vec3f): Single;
function ma_vec3f_len (aA: ma_vec3f): Single;
function ma_vec3f_normalize (aA: ma_vec3f): ma_vec3f;

{ Direction of a speaker position, from miniaudio's g_maChannelDirections. }
function ma_get_channel_direction (aChannel: ma_channel): ma_vec3f;

{ Distance attenuation models of the OpenAL spec, as ma_attenuation_* does. }
function ma_attenuation_inverse (aDistance, aMinDistance, aMaxDistance, aRolloff: Single): Single;
function ma_attenuation_linear (aDistance, aMinDistance, aMaxDistance, aRolloff: Single): Single;
function ma_attenuation_exponential (aDistance, aMinDistance, aMaxDistance, aRolloff: Single): Single;

{ Conical gain between two directions, as ma_calculate_angular_gain. }
function ma_calculate_angular_gain (aDirA, aDirB: ma_vec3f;
  aConeInnerAngleInRadians, aConeOuterAngleInRadians, aConeOuterGain: Single): Single;

{ Doppler ratio from the OpenAL spec, as ma_doppler_pitch. }
function ma_doppler_pitch (aRelativePosition, aSourceVelocity, aListenerVelocity: ma_vec3f;
  aSpeedOfSound, aDopplerFactor: Single): Single;

{ Volume helpers, the same maths as ma_volume_db_to_linear and friends. }
function ma_volume_db_to_linear (aGainDB: Single): Single;
function ma_volume_linear_to_db (aFactor: Single): Single;
function ma_gain_db_to_linear (aGainDB: Single): Single;

{ ---------------------------------------------------------------------- }
{ Panner                                                                  }
{ ---------------------------------------------------------------------- }
type
  ma_panner_config = record
    Format: ma_format;
    Channels: ma_uint32;
    Mode: ma_pan_mode;
    Pan: Single;
  end;

function ma_panner_config_init (aFormat: ma_format; aChannels: ma_uint32): ma_panner_config;

type
  TmaPanner = class
  private
    FConfig: ma_panner_config;
  public
    constructor Create (const aConfig: ma_panner_config);
    procedure Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
    property Pan: Single read FConfig.Pan write FConfig.Pan;
    property Mode: ma_pan_mode read FConfig.Mode write FConfig.Mode;
    property Channels: ma_uint32 read FConfig.Channels;
  end;

{ ---------------------------------------------------------------------- }
{ Spatializer                                                             }
{ ---------------------------------------------------------------------- }
type
  ma_spatializer_config = record
    ChannelsIn: ma_uint32;
    ChannelsOut: ma_uint32;
    AttenuationModel: ma_attenuation_model;
    Positioning: ma_positioning;
    Handedness: ma_handedness;
    MinGain: Single;
    MaxGain: Single;
    MinDistance: Single;
    MaxDistance: Single;
    Rolloff: Single;
    ConeInnerAngleInRadians: Single;
    ConeOuterAngleInRadians: Single;
    ConeOuterGain: Single;
    DopplerFactor: Single;
    DirectionalAttenuationFactor: Single;
    MinSpatializationChannelGain: Single;
    GainSmoothTimeInFrames: ma_uint32;
  end;

function ma_spatializer_config_init (aChannelsIn, aChannelsOut: ma_uint32): ma_spatializer_config;

type
  ma_spatializer_listener_config = record
    ChannelsOut: ma_uint32;
    Handedness: ma_handedness;
    WorldUp: ma_vec3f;
    ConeInnerAngleInRadians: Single;
    ConeOuterAngleInRadians: Single;
    ConeOuterGain: Single;
    SpeedOfSound: Single;
  end;

function ma_spatializer_listener_config_init (aChannelsOut: ma_uint32): ma_spatializer_listener_config;

type
  TmaSpatializerListener = class
  private
    FConfig: ma_spatializer_listener_config;
    FPosition: ma_vec3f;
    FDirection: ma_vec3f;
    FVelocity: ma_vec3f;
    FEnabled: Boolean;
    function GetHandedness: ma_handedness;
    procedure SetHandedness (aValue: ma_handedness);
  public
    constructor Create (const aConfig: ma_spatializer_listener_config);
    { Same as ma_spatializer_listener_set_cone. }
    procedure SetCone (aInnerAngleInRadians, aOuterAngleInRadians, aOuterGain: Single);
    { Copies the whole hearing state (position, direction, velocity, cone,
      handedness, speed of sound, world up) from another listener. A spatializer
      node owns its listener and frees it on destroy, so listeners are never
      shared: this copy is how a fresh node starts in the same room as the ones
      that are already playing. }
    procedure Assign (aSource: TmaSpatializerListener);
    property Config: ma_spatializer_listener_config read FConfig;
    property Handedness: ma_handedness read GetHandedness write SetHandedness;
    property Position: ma_vec3f read FPosition write FPosition;
    property Direction: ma_vec3f read FDirection write FDirection;
    property Velocity: ma_vec3f read FVelocity write FVelocity;
    property Enabled: Boolean read FEnabled write FEnabled;
    property SpeedOfSound: Single read FConfig.SpeedOfSound write FConfig.SpeedOfSound;
    property WorldUp: ma_vec3f read FConfig.WorldUp write FConfig.WorldUp;
  end;

type
  { Output side channel map, needed to compute the per channel panning gains. }
  ma_channel_map_array = array [0 .. MA_MAX_CHANNELS - 1] of ma_channel;

function ma_spatializer_get_default_channel_map (aChannelCount: ma_uint32): ma_channel_map_array;

type
  TmaSpatializer = class
  private
    FConfig: ma_spatializer_config;
    FPosition: ma_vec3f;
    FDirection: ma_vec3f;
    FVelocity: ma_vec3f;
    FDopplerPitch: Single;
    FChannelMapOut: ma_channel_map_array;
    FTargetGains: TArray<Single>;
    FNewChannelGains: TArray<Single>;
    { Gainer state: the current gains move towards the new ones. }
    FOldGains: TArray<Single>;
    FGains: TArray<Single>;
    FSmoothTimer: ma_uint32;   { MA_UINT32_MAX = no interpolation }
    FMasterVolume: Single;
    procedure SetGains (aGains: PSingle; aCount: Integer);
    procedure ApplyGains (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
  public
    constructor Create (const aConfig: ma_spatializer_config);
    procedure Process (aListener: TmaSpatializerListener; aFramesOut, aFramesIn: PSingle;
      aFrameCount: ma_uint64);
    { Source position and direction in listener space, the same transform the
      process path uses (ma_spatializer_get_relative_position_and_direction). }
    procedure GetRelativePositionAndDirection (aListener: TmaSpatializerListener;
      out aRelativePos, aRelativeDir: ma_vec3f);
    property Config: ma_spatializer_config read FConfig;
    property Position: ma_vec3f read FPosition write FPosition;
    property Direction: ma_vec3f read FDirection write FDirection;
    property Velocity: ma_vec3f read FVelocity write FVelocity;
    property AttenuationModel: ma_attenuation_model read FConfig.AttenuationModel write FConfig.AttenuationModel;
    property Positioning: ma_positioning read FConfig.Positioning write FConfig.Positioning;
    property Rolloff: Single read FConfig.Rolloff write FConfig.Rolloff;
    property MinDistance: Single read FConfig.MinDistance write FConfig.MinDistance;
    property MaxDistance: Single read FConfig.MaxDistance write FConfig.MaxDistance;
    property MinGain: Single read FConfig.MinGain write FConfig.MinGain;
    property MaxGain: Single read FConfig.MaxGain write FConfig.MaxGain;
    property DopplerFactor: Single read FConfig.DopplerFactor write FConfig.DopplerFactor;
    { Same as ma_spatializer_set_cone. }
    procedure SetCone (aInnerAngleInRadians, aOuterAngleInRadians, aOuterGain: Single);
    property DopplerPitch: Single read FDopplerPitch;
    property ChannelMapOut: ma_channel_map_array read FChannelMapOut;
    property MasterVolume: Single read FMasterVolume write FMasterVolume;
  end;

implementation

{ ---------------------------------------------------------------------- }
{ Vector helpers                                                          }
{ ---------------------------------------------------------------------- }

function ma_vec3f_init_3f (aX, aY, aZ: Single): ma_vec3f;
begin
  Result.x := aX;
  Result.y := aY;
  Result.z := aZ;
end;

function ma_vec3f_add (aA, aB: ma_vec3f): ma_vec3f;
begin
  Result := ma_vec3f_init_3f(aA.x + aB.x, aA.y + aB.y, aA.z + aB.z);
end;

function ma_vec3f_sub (aA, aB: ma_vec3f): ma_vec3f;
begin
  Result := ma_vec3f_init_3f(aA.x - aB.x, aA.y - aB.y, aA.z - aB.z);
end;

function ma_vec3f_neg (aA: ma_vec3f): ma_vec3f;
begin
  Result := ma_vec3f_init_3f(-aA.x, -aA.y, -aA.z);
end;

function ma_vec3f_scale (aA: ma_vec3f; aScale: Single): ma_vec3f;
begin
  Result := ma_vec3f_init_3f(aA.x * aScale, aA.y * aScale, aA.z * aScale);
end;

function ma_vec3f_dot (aA, aB: ma_vec3f): Single;
begin
  Result := aA.x * aB.x + aA.y * aB.y + aA.z * aB.z;
end;

function ma_vec3f_cross (aA, aB: ma_vec3f): ma_vec3f;
begin
  Result := ma_vec3f_init_3f(
    aA.y * aB.z - aA.z * aB.y,
    aA.z * aB.x - aA.x * aB.z,
    aA.x * aB.y - aA.y * aB.x);
end;

function ma_vec3f_len2 (aA: ma_vec3f): Single;
begin
  Result := ma_vec3f_dot(aA, aA);
end;

function ma_vec3f_len (aA: ma_vec3f): Single;
begin
  Result := Sqrt(ma_vec3f_len2(aA));
end;

function ma_vec3f_normalize (aA: ma_vec3f): ma_vec3f;
var
  rcp: Single;
begin
  rcp := ma_vec3f_len(aA);
  if rcp = 0 then
    Exit(ma_vec3f_init_3f(0, 0, 0));
  rcp := 1 / rcp;
  Result := ma_vec3f_scale(aA, rcp);
end;

{ ---------------------------------------------------------------------- }
{ Channel directions and attenuation                                      }
{ ---------------------------------------------------------------------- }

function ma_get_channel_direction (aChannel: ma_channel): ma_vec3f;
begin
  case aChannel of
    ma_channel_front_left:         Result := ma_vec3f_init_3f(-0.7071, 0, -0.7071);
    ma_channel_front_right:        Result := ma_vec3f_init_3f(+0.7071, 0, -0.7071);
    ma_channel_back_left:          Result := ma_vec3f_init_3f(-0.7071, 0, +0.7071);
    ma_channel_back_right:         Result := ma_vec3f_init_3f(+0.7071, 0, +0.7071);
    ma_channel_front_left_center:  Result := ma_vec3f_init_3f(-0.3162, 0, -0.9487);
    ma_channel_front_right_center: Result := ma_vec3f_init_3f(+0.3162, 0, -0.9487);
    ma_channel_back_center:        Result := ma_vec3f_init_3f(0, 0, +1.0);
    ma_channel_side_left:          Result := ma_vec3f_init_3f(-1.0, 0, 0);
    ma_channel_side_right:         Result := ma_vec3f_init_3f(+1.0, 0, 0);
    ma_channel_top_center:         Result := ma_vec3f_init_3f(0, +1.0, 0);
    ma_channel_top_front_left:     Result := ma_vec3f_init_3f(-0.5774, +0.5774, -0.5774);
    ma_channel_top_front_center:   Result := ma_vec3f_init_3f(0, +0.7071, -0.7071);
    ma_channel_top_front_right:    Result := ma_vec3f_init_3f(+0.5774, +0.5774, -0.5774);
    ma_channel_top_back_left:      Result := ma_vec3f_init_3f(-0.5774, +0.5774, +0.5774);
    ma_channel_top_back_center:    Result := ma_vec3f_init_3f(0, +0.7071, +0.7071);
    ma_channel_top_back_right:     Result := ma_vec3f_init_3f(+0.5774, +0.5774, +0.5774);
  else
    { mono, front center, LFE, the aux channels and anything unnamed. }
    Result := ma_vec3f_init_3f(0, 0, -1.0);
  end;
end;

function ma_attenuation_inverse (aDistance, aMinDistance, aMaxDistance, aRolloff: Single): Single;
var
  d: Single;
begin
  if aMinDistance >= aMaxDistance then
    Exit(1);
  d := aDistance;
  if d < aMinDistance then d := aMinDistance;
  if d > aMaxDistance then d := aMaxDistance;
  Result := aMinDistance / (aMinDistance + aRolloff * (d - aMinDistance));
end;

function ma_attenuation_linear (aDistance, aMinDistance, aMaxDistance, aRolloff: Single): Single;
var
  d: Single;
begin
  if aMinDistance >= aMaxDistance then
    Exit(1);
  d := aDistance;
  if d < aMinDistance then d := aMinDistance;
  if d > aMaxDistance then d := aMaxDistance;
  Result := 1 - aRolloff * (d - aMinDistance) / (aMaxDistance - aMinDistance);
end;

function ma_attenuation_exponential (aDistance, aMinDistance, aMaxDistance, aRolloff: Single): Single;
var
  d: Single;
begin
  if aMinDistance >= aMaxDistance then
    Exit(1);
  d := aDistance;
  if d < aMinDistance then d := aMinDistance;
  if d > aMaxDistance then d := aMaxDistance;
  Result := Power(d / aMinDistance, -aRolloff);
end;

function ma_calculate_angular_gain (aDirA, aDirB: ma_vec3f;
  aConeInnerAngleInRadians, aConeOuterAngleInRadians, aConeOuterGain: Single): Single;
var
  cutoffInner, cutoffOuter, d, a: Single;
begin
  if aConeInnerAngleInRadians >= MA_SPATIALIZER_FULL_CIRCLE then
    Exit(1);

  cutoffInner := Cos(aConeInnerAngleInRadians * 0.5);
  cutoffOuter := Cos(aConeOuterAngleInRadians * 0.5);
  d := ma_vec3f_dot(aDirA, aDirB);

  if d > cutoffInner then
    Result := 1
  else if d > cutoffOuter then
  begin
    { Between the inner and outer cone: lerp between 1 and coneOuterGain. }
    a := (d - cutoffOuter) / (cutoffInner - cutoffOuter);
    Result := aConeOuterGain + (1 - aConeOuterGain) * a;
  end
  else
    Result := aConeOuterGain;
end;

function ma_doppler_pitch (aRelativePosition, aSourceVelocity, aListenerVelocity: ma_vec3f;
  aSpeedOfSound, aDopplerFactor: Single): Single;
var
  len, vls, vss, limit: Single;
begin
  len := ma_vec3f_len(aRelativePosition);
  if len = 0 then
    Exit(1);

  vls := ma_vec3f_dot(aRelativePosition, aListenerVelocity) / len;
  vss := ma_vec3f_dot(aRelativePosition, aSourceVelocity) / len;

  limit := aSpeedOfSound / aDopplerFactor;
  if vls > limit then vls := limit;
  if vss > limit then vss := limit;

  Result := (aSpeedOfSound - aDopplerFactor * vls) / (aSpeedOfSound - aDopplerFactor * vss);
end;

function ma_volume_db_to_linear (aGainDB: Single): Single;
begin
  Result := Power(10.0, aGainDB / 20);
end;

function ma_volume_linear_to_db (aFactor: Single): Single;
begin
  Result := 20 * Log10(aFactor);
end;

function ma_gain_db_to_linear (aGainDB: Single): Single;
begin
  Result := ma_volume_db_to_linear(aGainDB);
end;

{ ---------------------------------------------------------------------- }
{ Panner                                                                  }
{ ---------------------------------------------------------------------- }

function ma_panner_config_init (aFormat: ma_format; aChannels: ma_uint32): ma_panner_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.Mode := ma_pan_mode_balance;
  Result.Pan := 0;
end;

constructor TmaPanner.Create (const aConfig: ma_panner_config);
begin
  inherited Create;
  FConfig := aConfig;
end;

procedure TmaPanner.Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
var
  i: ma_uint64;
  pan, factor, sample0, sample1: Single;
begin
  if (aFramesOut = nil) or (aFramesIn = nil) then
    Exit;
  if FConfig.Channels <> 2 then
  begin
    { Upstream only pans stereo; anything else is copied. }
    if aFramesOut <> aFramesIn then
      Move(aFramesIn^, aFramesOut^, NativeUInt(aFrameCount) * FConfig.Channels * SizeOf(Single));
    Exit;
  end;

  pan := FConfig.Pan;
  if pan > 1 then pan := 1;
  if pan < -1 then pan := -1;
  if pan = 0 then
  begin
    if aFramesOut <> aFramesIn then
      Move(aFramesIn^, aFramesOut^, NativeUInt(aFrameCount) * 2 * SizeOf(Single));
    Exit;
  end;

  if FConfig.Mode = ma_pan_mode_balance then
  begin
    if pan > 0 then
    begin
      factor := 1 - pan;
      for i := 0 to aFrameCount - 1 do
        aFramesOut[i * 2] := aFramesIn[i * 2] * factor;
      if aFramesOut <> aFramesIn then
        for i := 0 to aFrameCount - 1 do
          aFramesOut[i * 2 + 1] := aFramesIn[i * 2 + 1];
    end
    else
    begin
      factor := 1 + pan;
      for i := 0 to aFrameCount - 1 do
        aFramesOut[i * 2 + 1] := aFramesIn[i * 2 + 1] * factor;
      if aFramesOut <> aFramesIn then
        for i := 0 to aFrameCount - 1 do
          aFramesOut[i * 2] := aFramesIn[i * 2];
    end;
  end
  else
  begin
    { True pan: one side bleeds into the other. }
    if pan > 0 then
    begin
      for i := 0 to aFrameCount - 1 do
      begin
        sample0 := aFramesIn[i * 2] * (1 - pan);
        sample1 := aFramesIn[i * 2] * pan + aFramesIn[i * 2 + 1];
        aFramesOut[i * 2] := sample0;
        aFramesOut[i * 2 + 1] := sample1;
      end;
    end
    else
    begin
      for i := 0 to aFrameCount - 1 do
      begin
        sample0 := aFramesIn[i * 2] + aFramesIn[i * 2 + 1] * (-pan);
        sample1 := aFramesIn[i * 2 + 1] * (1 + pan);
        aFramesOut[i * 2] := sample0;
        aFramesOut[i * 2 + 1] := sample1;
      end;
    end;
  end;
end;

{ ---------------------------------------------------------------------- }
{ Listener                                                                }
{ ---------------------------------------------------------------------- }

function ma_spatializer_listener_config_init (aChannelsOut: ma_uint32): ma_spatializer_listener_config;
begin
  Result.ChannelsOut := aChannelsOut;
  Result.Handedness := ma_handedness_right;
  Result.WorldUp := ma_vec3f_init_3f(0, 1, 0);
  Result.ConeInnerAngleInRadians := MA_SPATIALIZER_FULL_CIRCLE;
  Result.ConeOuterAngleInRadians := MA_SPATIALIZER_FULL_CIRCLE;
  Result.ConeOuterGain := 0;
  Result.SpeedOfSound := MA_SPATIALIZER_DEFAULT_SPEED_OF_SOUND;
end;

constructor TmaSpatializerListener.Create (const aConfig: ma_spatializer_listener_config);
begin
  inherited Create;
  FConfig := aConfig;
  FPosition := ma_vec3f_init_3f(0, 0, 0);
  FDirection := ma_vec3f_init_3f(0, 0, -1);
  FVelocity := ma_vec3f_init_3f(0, 0, 0);
  FEnabled := True;
end;

function TmaSpatializerListener.GetHandedness: ma_handedness;
begin
  Result := FConfig.Handedness;
end;

procedure TmaSpatializerListener.SetHandedness (aValue: ma_handedness);
begin
  FConfig.Handedness := aValue;
end;

procedure TmaSpatializerListener.SetCone (aInnerAngleInRadians, aOuterAngleInRadians,
  aOuterGain: Single);
begin
  FConfig.ConeInnerAngleInRadians := aInnerAngleInRadians;
  FConfig.ConeOuterAngleInRadians := aOuterAngleInRadians;
  FConfig.ConeOuterGain := aOuterGain;
end;

procedure TmaSpatializerListener.Assign (aSource: TmaSpatializerListener);
begin
  if (aSource = nil) or (aSource = Self) then
    Exit;
  FPosition := aSource.FPosition;
  FDirection := aSource.FDirection;
  FVelocity := aSource.FVelocity;
  FEnabled := aSource.FEnabled;
  FConfig.ChannelsOut := aSource.FConfig.ChannelsOut;
  FConfig.Handedness := aSource.FConfig.Handedness;
  FConfig.WorldUp := aSource.FConfig.WorldUp;
  FConfig.ConeInnerAngleInRadians := aSource.FConfig.ConeInnerAngleInRadians;
  FConfig.ConeOuterAngleInRadians := aSource.FConfig.ConeOuterAngleInRadians;
  FConfig.ConeOuterGain := aSource.FConfig.ConeOuterGain;
  FConfig.SpeedOfSound := aSource.FConfig.SpeedOfSound;
end;

{ ---------------------------------------------------------------------- }
{ Spatializer                                                             }
{ ---------------------------------------------------------------------- }

function ma_spatializer_config_init (aChannelsIn, aChannelsOut: ma_uint32): ma_spatializer_config;
begin
  Result.ChannelsIn := aChannelsIn;
  Result.ChannelsOut := aChannelsOut;
  Result.AttenuationModel := ma_attenuation_model_inverse;
  Result.Positioning := ma_positioning_absolute;
  Result.Handedness := ma_handedness_right;
  Result.MinGain := 0;
  Result.MaxGain := 1;
  Result.MinDistance := 1;
  Result.MaxDistance := 3.402823466e+38;   { MA_FLT_MAX }
  Result.Rolloff := 1;
  Result.ConeInnerAngleInRadians := MA_SPATIALIZER_FULL_CIRCLE;
  Result.ConeOuterAngleInRadians := MA_SPATIALIZER_FULL_CIRCLE;
  Result.ConeOuterGain := 0;
  Result.DopplerFactor := 1;
  Result.DirectionalAttenuationFactor := 1;
  Result.MinSpatializationChannelGain := 0.2;
  Result.GainSmoothTimeInFrames := 360;
end;

function ma_spatializer_get_default_channel_map (aChannelCount: ma_uint32): ma_channel_map_array;
begin
  FillChar(Result, SizeOf(Result), 0);
  if aChannelCount = 1 then
  begin
    Result[0] := ma_channel_mono;
    Exit;
  end;
  if aChannelCount = 2 then
  begin
    { The default speakers face down the X axis, as in miniaudio. }
    Result[0] := ma_channel_side_left;
    Result[1] := ma_channel_side_right;
    Exit;
  end;

  Result[0] := ma_channel_front_left;
  Result[1] := ma_channel_front_right;
  if aChannelCount > 2 then Result[2] := ma_channel_front_center;
  if aChannelCount > 3 then Result[3] := ma_channel_lfe;
  if aChannelCount > 4 then Result[4] := ma_channel_back_left;
  if aChannelCount > 5 then Result[5] := ma_channel_back_right;
  if aChannelCount > 6 then Result[6] := ma_channel_side_left;
  if aChannelCount > 7 then Result[7] := ma_channel_side_right;
  { Anything beyond 8 channels has no standard direction here; the entries stay
    at ma_channel_none, which the panning code treats as a non spatial channel. }
end;

procedure TmaSpatializer.SetCone (aInnerAngleInRadians, aOuterAngleInRadians,
  aOuterGain: Single);
begin
  FConfig.ConeInnerAngleInRadians := aInnerAngleInRadians;
  FConfig.ConeOuterAngleInRadians := aOuterAngleInRadians;
  FConfig.ConeOuterGain := aOuterGain;
end;

constructor TmaSpatializer.Create (const aConfig: ma_spatializer_config);
var
  i, n: Integer;
begin
  inherited Create;
  FConfig := aConfig;
  if FConfig.ChannelsIn = 0 then FConfig.ChannelsIn := 1;
  if FConfig.ChannelsOut = 0 then FConfig.ChannelsOut := FConfig.ChannelsIn;
  FPosition := ma_vec3f_init_3f(0, 0, 0);
  FDirection := ma_vec3f_init_3f(0, 0, -1);
  FVelocity := ma_vec3f_init_3f(0, 0, 0);
  FDopplerPitch := 1;
  FMasterVolume := 1;
  FSmoothTimer := $FFFFFFFF;   { no interpolation until the first gain change }

  FChannelMapOut := ma_spatializer_get_default_channel_map(FConfig.ChannelsOut);
  n := Integer(FConfig.ChannelsOut);
  SetLength(FTargetGains, n);
  SetLength(FNewChannelGains, n);
  SetLength(FOldGains, n);
  SetLength(FGains, n);
  for i := 0 to n - 1 do
  begin
    FTargetGains[i] := 1;
    FNewChannelGains[i] := 1;
    FOldGains[i] := 1;
    FGains[i] := 1;
  end;
end;

procedure TmaSpatializer.SetGains (aGains: PSingle; aCount: Integer);
var
  i: Integer;
  target: Single;
begin
  for i := 0 to aCount - 1 do
  begin
    { Old gains start from the current interpolated value, like
      ma_gainer_set_gain_by_index. }
    if FSmoothTimer >= FConfig.GainSmoothTimeInFrames then
      FOldGains[i] := FNewChannelGains[i]
    else if FConfig.GainSmoothTimeInFrames > 0 then
      FOldGains[i] := FOldGains[i] + (FNewChannelGains[i] - FOldGains[i]) *
        (FSmoothTimer / FConfig.GainSmoothTimeInFrames)
    else
      FOldGains[i] := FNewChannelGains[i];

    target := aGains[i];
    FNewChannelGains[i] := target;
  end;

  { ma_gainer_reset_smoothing_time: the very first setting is not interpolated. }
  if FSmoothTimer = $FFFFFFFF then
    FSmoothTimer := FConfig.GainSmoothTimeInFrames
  else
    FSmoothTimer := 0;
end;

procedure TmaSpatializer.ApplyGains (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
var
  iFrame: ma_uint64;
  iChannel, channels, smooth: Integer;
  interpolated, fastFrames: ma_uint64;
  a, d, g: Single;
begin
  channels := Integer(FConfig.ChannelsOut);
  smooth := Integer(FConfig.GainSmoothTimeInFrames);
  if smooth <= 0 then
    interpolated := 0
  else if FSmoothTimer >= ma_uint32(smooth) then
    interpolated := 0
  else
  begin
    interpolated := ma_uint64(smooth - FSmoothTimer);
    if interpolated > aFrameCount then
      interpolated := aFrameCount;
  end;

  if interpolated > 0 then
  begin
    a := FSmoothTimer / smooth;
    d := 1 / smooth;
    for iFrame := 0 to Integer(interpolated) - 1 do
    begin
      for iChannel := 0 to channels - 1 do
      begin
        g := FOldGains[iChannel] + (FNewChannelGains[iChannel] - FOldGains[iChannel]) * a;
        aFramesOut[iFrame * channels + iChannel] :=
          aFramesIn[iFrame * channels + iChannel] * g * FMasterVolume;
      end;
      a := a + d;
      if a > 1 then
        a := 1;
    end;
    Inc(aFramesOut, NativeUInt(interpolated) * channels);
    Inc(aFramesIn, NativeUInt(interpolated) * channels);
    FSmoothTimer := ma_uint32(Min(FSmoothTimer + ma_uint32(interpolated), ma_uint32(smooth)));
  end;

  { No more interpolation: apply the new gains straight. }
  fastFrames := aFrameCount - interpolated;
  if fastFrames > 0 then
    for iFrame := 0 to fastFrames - 1 do
      for iChannel := 0 to channels - 1 do
        aFramesOut[iFrame * channels + iChannel] :=
          aFramesIn[iFrame * channels + iChannel] * FNewChannelGains[iChannel] * FMasterVolume;

  if FSmoothTimer = $FFFFFFFF then
    FSmoothTimer := ma_uint32(Min(Integer(aFrameCount), smooth));
end;

procedure TmaSpatializer.GetRelativePositionAndDirection (aListener: TmaSpatializerListener;
  out aRelativePos, aRelativeDir: ma_vec3f);
var
  axisX, axisY, axisZ, v: ma_vec3f;
begin
  if FConfig.Positioning = ma_positioning_relative then
  begin
    aRelativePos := FPosition;
    aRelativeDir := FDirection;
    Exit;
  end;

  { Absolute: transform the source into listener space (look at matrix). }
  axisZ := ma_vec3f_normalize(aListener.Direction);
  axisX := ma_vec3f_normalize(ma_vec3f_cross(axisZ, aListener.Config.WorldUp));
  if ma_vec3f_len2(axisX) = 0 then
    axisX := ma_vec3f_init_3f(1, 0, 0);
  axisY := ma_vec3f_cross(axisX, axisZ);
  if aListener.Config.Handedness = ma_handedness_left then
    axisX := ma_vec3f_neg(axisX);

  v := ma_vec3f_sub(FPosition, aListener.Position);
  aRelativePos := ma_vec3f_init_3f(
    ma_vec3f_dot(axisX, v),
    ma_vec3f_dot(axisY, v),
    -ma_vec3f_dot(axisZ, v));

  { The direction only needs the rotation, not the translation. }
  aRelativeDir := ma_vec3f_init_3f(
    ma_vec3f_dot(axisX, FDirection),
    ma_vec3f_dot(axisY, FDirection),
    -ma_vec3f_dot(axisZ, FDirection));
end;

procedure TmaSpatializer.Process (aListener: TmaSpatializerListener;
  aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
var
  relativePos, relativeDir, listenerVel, listenerDir: ma_vec3f;
  distance, gain, speedOfSound, d, dMin, unitScale: Single;
  iChannel, channelsOut: Integer;
  channelOut: ma_channel;
begin
  if (aListener = nil) or (aFramesOut = nil) or (aFramesIn = nil) then
    Exit;
  channelsOut := Integer(FConfig.ChannelsOut);

  { Attenuation model none: no doppler, no panning, just a copy. }
  if FConfig.AttenuationModel = ma_attenuation_model_none then
  begin
    if aListener.Enabled then
    begin
      if aFramesOut <> aFramesIn then
        Move(aFramesIn^, aFramesOut^, NativeUInt(aFrameCount) * FConfig.ChannelsIn * SizeOf(Single));
    end
    else
      FillChar(aFramesOut^, NativeUInt(aFrameCount) * channelsOut * SizeOf(Single), 0);
    FDopplerPitch := 1;
    Exit;
  end;

  listenerVel := aListener.Velocity;
  speedOfSound := aListener.Config.SpeedOfSound;

  GetRelativePositionAndDirection(aListener, relativePos, relativeDir);

  distance := ma_vec3f_len(relativePos);

  case FConfig.AttenuationModel of
    ma_attenuation_model_linear:
      gain := ma_attenuation_linear(distance, FConfig.MinDistance, FConfig.MaxDistance, FConfig.Rolloff);
    ma_attenuation_model_exponential:
      gain := ma_attenuation_exponential(distance, FConfig.MinDistance, FConfig.MaxDistance, FConfig.Rolloff);
    ma_attenuation_model_inverse:
      gain := ma_attenuation_inverse(distance, FConfig.MinDistance, FConfig.MaxDistance, FConfig.Rolloff);
  else
    gain := 1;
  end;

  { Cone attenuation for the source, then for the listener. }
  if distance > 0 then
  begin
    unitScale := 1 / distance;
    gain := gain * ma_calculate_angular_gain(relativeDir,
      ma_vec3f_scale(relativePos, -unitScale),
      FConfig.ConeInnerAngleInRadians, FConfig.ConeOuterAngleInRadians, FConfig.ConeOuterGain);

    if aListener.Config.ConeInnerAngleInRadians < MA_SPATIALIZER_FULL_CIRCLE then
    begin
      { The listener looks down -Z when right handed, +Z when left handed. }
      if aListener.Config.Handedness = ma_handedness_right then
        listenerDir := ma_vec3f_init_3f(0, 0, -1)
      else
        listenerDir := ma_vec3f_init_3f(0, 0, +1);
      gain := gain * ma_calculate_angular_gain(listenerDir, ma_vec3f_scale(relativePos, unitScale),
        aListener.Config.ConeInnerAngleInRadians, aListener.Config.ConeOuterAngleInRadians,
        aListener.Config.ConeOuterGain);
    end;
  end;

  if gain < FConfig.MinGain then gain := FConfig.MinGain;
  if gain > FConfig.MaxGain then gain := FConfig.MaxGain;

  for iChannel := 0 to channelsOut - 1 do
    FTargetGains[iChannel] := gain;

  if aListener.Enabled then
  begin
    if aFramesOut <> aFramesIn then
      Move(aFramesIn^, aFramesOut^, NativeUInt(aFrameCount) * FConfig.ChannelsIn * SizeOf(Single));
  end
  else
    FillChar(aFramesOut^, NativeUInt(aFrameCount) * channelsOut * SizeOf(Single), 0);

  { Panning: dot the unit vector towards the sound with each speaker direction,
    map -1..1 onto 0..1 and clamp at MinSpatializationChannelGain. }
  if (distance > 0) and aListener.Enabled then
  begin
    unitScale := 1 / distance;
    dMin := FConfig.MinSpatializationChannelGain;
    for iChannel := 0 to channelsOut - 1 do
    begin
      channelOut := FChannelMapOut[iChannel];
      if channelOut <> ma_channel_none then
      begin
        d := ma_vec3f_dot(ma_vec3f_scale(relativePos, unitScale), ma_get_channel_direction(channelOut));
        if FConfig.DirectionalAttenuationFactor <> 1 then
          d := 1 + (d - 1) * FConfig.DirectionalAttenuationFactor;
        d := (d + 1) * 0.5;
        if d < dMin then d := dMin;
        FTargetGains[iChannel] := FTargetGains[iChannel] * d;
      end;
    end;
  end;

  { The gains go through the smoothing gainer. }
  SetGains(PSingle(@FTargetGains[0]), channelsOut);
  ApplyGains(aFramesOut, aFramesOut, aFrameCount);

  { Doppler ratio for whoever wants to pitch shift (upstream exposes it the
    same way). The vector is listener-to-source here, so it is negated. }
  if FConfig.DopplerFactor > 0 then
    FDopplerPitch := ma_doppler_pitch(
      ma_vec3f_sub(aListener.Position, FPosition), FVelocity, listenerVel,
      speedOfSound, FConfig.DopplerFactor)
  else
    FDopplerPitch := 1;
end;

end.
