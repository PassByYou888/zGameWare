unit GW.MiniAudio.ChannelConverter;

{ Channel conversion (port of ma_channel_converter / ma_channel_map, miniaudio 0.11.26).

  What is here:
    * ma_channel_map_* helpers: the seven standard channel tables (Microsoft,
      ALSA, RFC 3551, FLAC, Vorbis, sound4, sndio), lookup/validation/equality,
      and the mono expansion modes.
    * ma_channel_converter: builds a shuffle table or a weight matrix once, then
      converts blocks of interleaved frames in any of the five sample formats.

  Deliberate differences from upstream (all of them are consequences of the
  Pascal types, none change the audio):
    1. The heap block of the C version is replaced by dynamic arrays; there is
       no public get_heap_size/init_preallocated pair, TmaChannelConverter owns
       its storage.
    2. Channel maps are passed as pointers so that nil keeps its upstream
       meaning ("use the default map"). ma_channel_converter_config_init takes
       pointers exactly like the C API.
    3. Upstream's u8 weight path reads the (zeroed) output sample through
       ma_pcm_sample_u8_to_s16_no_scale, i.e. it starts from -128 and adds, then
       goes back through ma_clip_u8. That quirk is reproduced on purpose: it is
       what makes silence in -> 0 out for u8, and matching it keeps the byte
       streams comparable with a C build.
    4. The SSE2 fast paths of the mono expansion are not ported (plain loops);
       they only exist for speed and produce identical results. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{$POINTERMATH ON}

interface

uses
  SysUtils, Math,
  GW.MiniAudio.Types;

const
  MA_CHANNEL_CONVERTER_FIXED_POINT_SHIFT = 12;
  MA_CHANNEL_INDEX_NULL                  = 255;

  MA_PLANE_LEFT   = 0;
  MA_PLANE_RIGHT  = 1;
  MA_PLANE_FRONT  = 2;
  MA_PLANE_BACK   = 3;
  MA_PLANE_BOTTOM = 4;
  MA_PLANE_TOP    = 5;

type
  ma_standard_channel_map = Integer;
const
  ma_standard_channel_map_microsoft = 0;
  ma_standard_channel_map_alsa      = 1;
  ma_standard_channel_map_rfc3551   = 2;
  ma_standard_channel_map_flac      = 3;
  ma_standard_channel_map_vorbis    = 4;
  ma_standard_channel_map_sound4    = 5;
  ma_standard_channel_map_sndio     = 6;
  ma_standard_channel_map_webaudio  = ma_standard_channel_map_flac;
  ma_standard_channel_map_default   = ma_standard_channel_map_microsoft;

type
  ma_channel_conversion_path = Integer;
const
  ma_channel_conversion_path_unknown     = 0;
  ma_channel_conversion_path_passthrough = 1;
  ma_channel_conversion_path_mono_out    = 2;
  ma_channel_conversion_path_mono_in     = 3;
  ma_channel_conversion_path_shuffle     = 4;
  ma_channel_conversion_path_weights     = 5;

type
  ma_mono_expansion_mode = Integer;
const
  ma_mono_expansion_mode_duplicate   = 0;
  ma_mono_expansion_mode_average     = 1;
  ma_mono_expansion_mode_stereo_only = 2;
  ma_mono_expansion_mode_default     = ma_mono_expansion_mode_duplicate;

type
  ma_channel_ptr  = ^ma_channel;
  ma_map_array    = array [0 .. MA_MAX_CHANNELS - 1] of ma_channel;
  ma_weight_matrix = ^PSingle;   { ppWeights: [in][out] }

  ma_channel_converter_config = record
    Format: ma_format;
    ChannelsIn: ma_uint32;
    ChannelsOut: ma_uint32;
    ChannelMapIn: ma_channel_ptr;    { nil: standard default map }
    ChannelMapOut: ma_channel_ptr;
    MixingMode: ma_channel_mix_mode;
    { When the output has an LFE but the input does not, average the spatial
      input channels into it. Ignored when the input already has an LFE. }
    CalculateLFEFromSpatialChannels: ma_bool32;
    Weights: ma_weight_matrix;       { only for ma_channel_mix_mode_custom_weights }
  end;

function ma_channel_converter_config_init (aFormat: ma_format;
  aChannelsIn: ma_uint32; aChannelMapIn: ma_channel_ptr;
  aChannelsOut: ma_uint32; aChannelMapOut: ma_channel_ptr;
  aMixingMode: ma_channel_mix_mode): ma_channel_converter_config;

{ --- channel maps ------------------------------------------------------- }

function ma_channel_map_init_standard_channel (aStandard: ma_standard_channel_map;
  aChannels, aIndex: ma_uint32): ma_channel;

procedure ma_channel_map_init_standard (aStandard: ma_standard_channel_map;
  var aMap: ma_map_array; aCapacity, aChannels: ma_uint32);

function ma_channel_map_get_channel (aMap: ma_channel_ptr;
  aChannels, aIndex: ma_uint32): ma_channel;

procedure ma_channel_map_copy_or_default (var aOut: ma_map_array;
  const aIn: ma_map_array; aHasIn: Boolean; aChannels: ma_uint32);

function ma_channel_map_is_equal (aMapA, aMapB: ma_channel_ptr;
  aChannels: ma_uint32): Boolean;

function ma_channel_map_find_channel_position (aChannels: ma_uint32;
  aMap: ma_channel_ptr; aPosition: ma_channel; out aIndex: ma_uint32): Boolean;

function ma_channel_map_contains_channel_position (aChannels: ma_uint32;
  aMap: ma_channel_ptr; aPosition: ma_channel): Boolean;

function ma_channel_map_is_valid (aMap: ma_channel_ptr; aChannels: ma_uint32): Boolean;

function ma_channel_position_to_string (aChannel: ma_channel): string;
function ma_channel_map_to_string (aMap: ma_channel_ptr; aChannels: ma_uint32): string;

{ A spatial channel is one that carries a direction (not NONE, MONO, LFE or AUX). }
function ma_is_spatial_channel_position (aPosition: ma_channel): Boolean;

function ma_calculate_channel_position_rectangular_weight (
  aPositionA, aPositionB: ma_channel): Single;

function ma_channel_converter_float_to_fixed (aValue: Single): ma_int32; inline;

{ Generic float32 channel map application, the helper upstream exposes for
  callers that do not need the whole converter. }
procedure ma_channel_map_apply_f32 (aFramesOut: PSingle; aMapOut: ma_channel_ptr;
  aChannelsOut: ma_uint32; aFramesIn: PSingle; aMapIn: ma_channel_ptr;
  aChannelsIn: ma_uint32; aFrameCount: ma_uint64; aMode: ma_channel_mix_mode;
  aMonoExpansionMode: ma_mono_expansion_mode = ma_mono_expansion_mode_default);

type
  { ---------------------------------------------------------------------- }
  { TmaChannelConverter                                                    }
  { ---------------------------------------------------------------------- }
  TmaChannelConverter = class
  private
    FFormat: ma_format;
    FChannelsIn, FChannelsOut: ma_uint32;
    FMixingMode: ma_channel_mix_mode;
    FPath: ma_channel_conversion_path;
    FMapIn, FMapOut: ma_map_array;
    FHasMapIn, FHasMapOut: Boolean;
    FShuffle: array of Byte;
    FWeightsF32: array of Single;      { [in * ChannelsOut + out] }
    FWeightsS16: array of ma_int32;
    procedure BuildWeights (const aConfig: ma_channel_converter_config);
    function OwnWeightF32 (aIn, aOut: ma_uint32): Single;
    procedure SetWeight (aIn, aOut: ma_uint32; aValue: Single);
    function GetWeightF32 (aIn, aOut: ma_uint32): Single;
    function MapInAt (aIndex: ma_uint32): ma_channel;
    function MapOutAt (aIndex: ma_uint32): ma_channel;
    function ProcessPassthrough (aOut, aIn: Pointer; aFrames: ma_uint64): ma_result;
    function ProcessMonoOut (aOut, aIn: Pointer; aFrames: ma_uint64): ma_result;
    function ProcessMonoIn (aOut, aIn: Pointer; aFrames: ma_uint64): ma_result;
    function ProcessShuffle (aOut, aIn: Pointer; aFrames: ma_uint64): ma_result;
    function ProcessWeights (aOut, aIn: Pointer; aFrames: ma_uint64): ma_result;
  public
    constructor Create (const aConfig: ma_channel_converter_config);
    { aIn = nil silences the output, exactly like upstream. }
    function ProcessPcmFrames (aOut, aIn: Pointer; aFrameCount: ma_uint64): ma_result;
    function GetInputChannelMap: ma_map_array;
    function GetOutputChannelMap: ma_map_array;
    property Format: ma_format read FFormat;
    property ChannelsIn: ma_uint32 read FChannelsIn;
    property ChannelsOut: ma_uint32 read FChannelsOut;
    property MixingMode: ma_channel_mix_mode read FMixingMode;
    property ConversionPath: ma_channel_conversion_path read FPath;
    property WeightF32[aIn, aOut: ma_uint32]: Single read GetWeightF32;
  end;

implementation

{ The 24 bit sample helpers live in Z.MiniAudio.Convert, but using them here
  would make the two units circular (Convert wants the converter). They are ten
  lines of byte shuffling, so they are repeated privately. }
function ReadS24 (aSrc: PByte): ma_int32; inline;
begin
  Result := ma_int32(aSrc[0]) or (ma_int32(aSrc[1]) shl 8) or (ma_int32(aSrc[2]) shl 16);
  if (Result and $00800000) <> 0 then
    Result := Result or ma_int32($FF000000);
end;

procedure WriteS24 (aDst: PByte; aValue: ma_int32); inline;
begin
  aDst[0] := Byte(aValue);
  aDst[1] := Byte(aValue shr 8);
  aDst[2] := Byte(aValue shr 16);
end;

const
  { Plane ratios per channel position, from ma_channel_converter.c. Only the
    first 20 positions are non zero; the AUX channels are all zero. }
  g_maChannelPlaneRatios: array [0 .. MA_CHANNEL_POSITION_COUNT - 1, 0 .. 5] of Single = (
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),  { NONE }
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),  { MONO }
    (0.50, 0.00, 0.50, 0.00, 0.00, 0.00),  { FRONT_LEFT }
    (0.00, 0.50, 0.50, 0.00, 0.00, 0.00),  { FRONT_RIGHT }
    (0.00, 0.00, 1.00, 0.00, 0.00, 0.00),  { FRONT_CENTER }
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),  { LFE }
    (0.50, 0.00, 0.00, 0.50, 0.00, 0.00),  { BACK_LEFT }
    (0.00, 0.50, 0.00, 0.50, 0.00, 0.00),  { BACK_RIGHT }
    (0.25, 0.00, 0.75, 0.00, 0.00, 0.00),  { FRONT_LEFT_CENTER }
    (0.00, 0.25, 0.75, 0.00, 0.00, 0.00),  { FRONT_RIGHT_CENTER }
    (0.00, 0.00, 0.00, 1.00, 0.00, 0.00),  { BACK_CENTER }
    (1.00, 0.00, 0.00, 0.00, 0.00, 0.00),  { SIDE_LEFT }
    (0.00, 1.00, 0.00, 0.00, 0.00, 0.00),  { SIDE_RIGHT }
    (0.00, 0.00, 0.00, 0.00, 0.00, 1.00),  { TOP_CENTER }
    (0.33, 0.00, 0.33, 0.00, 0.00, 0.34),  { TOP_FRONT_LEFT }
    (0.00, 0.00, 0.50, 0.00, 0.00, 0.50),  { TOP_FRONT_CENTER }
    (0.00, 0.33, 0.33, 0.00, 0.00, 0.34),  { TOP_FRONT_RIGHT }
    (0.33, 0.00, 0.00, 0.33, 0.00, 0.34),  { TOP_BACK_LEFT }
    (0.00, 0.00, 0.00, 0.50, 0.00, 0.50),  { TOP_BACK_CENTER }
    (0.00, 0.33, 0.00, 0.33, 0.00, 0.34),  { TOP_BACK_RIGHT }
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00),
    (0.00, 0.00, 0.00, 0.00, 0.00, 0.00));   { AUX_0 .. AUX_31 }

{ ---------------------------------------------------------------------- }
{ Channel maps                                                            }
{ ---------------------------------------------------------------------- }

function ma_channel_map_init_standard_channel_microsoft (aChannels,
  aIndex: ma_uint32): ma_channel;
begin
  if (aChannels = 0) or (aIndex >= aChannels) then
    Exit(ma_channel_none);

  case aChannels of
    1: Exit(ma_channel_mono);
    2: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right); end;
    { 4 channels is the Surround profile, not Quad, as upstream defaults. }
    3: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center); end;
    4: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center);
                    3: Exit(ma_channel_back_center); end;
    5: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center);
                    3: Exit(ma_channel_back_left);
                    4: Exit(ma_channel_back_right); end;
    6: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center);
                    3: Exit(ma_channel_lfe);
                    4: Exit(ma_channel_side_left);
                    5: Exit(ma_channel_side_right); end;
    7: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center);
                    3: Exit(ma_channel_lfe);
                    4: Exit(ma_channel_back_center);
                    5: Exit(ma_channel_side_left);
                    6: Exit(ma_channel_side_right); end;
  else
    if aChannels = 8 then
      case aIndex of 0: Exit(ma_channel_front_left);
                  1: Exit(ma_channel_front_right);
                  2: Exit(ma_channel_front_center);
                  3: Exit(ma_channel_lfe);
                  4: Exit(ma_channel_back_left);
                  5: Exit(ma_channel_back_right);
                  6: Exit(ma_channel_side_left);
                  7: Exit(ma_channel_side_right); end
    else if aIndex < 32 then
      Exit(ma_channel_aux0 + Integer(aIndex) - 8);
  end;

  Result := ma_channel_none;
end;

function ma_channel_map_init_standard_channel_alsa (aChannels,
  aIndex: ma_uint32): ma_channel;
begin
  if (aChannels = 0) or (aIndex >= aChannels) then
    Exit(ma_channel_none);

  case aChannels of
    1: Exit(ma_channel_mono);
    2: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right); end;
    3: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center); end;
    4: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_back_left);
                    3: Exit(ma_channel_back_right); end;
    5: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_back_left);
                    3: Exit(ma_channel_back_right);
                    4: Exit(ma_channel_front_center); end;
    6: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_back_left);
                    3: Exit(ma_channel_back_right);
                    4: Exit(ma_channel_front_center);
                    5: Exit(ma_channel_lfe); end;
    7: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_back_left);
                    3: Exit(ma_channel_back_right);
                    4: Exit(ma_channel_front_center);
                    5: Exit(ma_channel_lfe);
                    6: Exit(ma_channel_back_center); end;
  else
    if aChannels = 8 then
      case aIndex of 0: Exit(ma_channel_front_left);
                  1: Exit(ma_channel_front_right);
                  2: Exit(ma_channel_back_left);
                  3: Exit(ma_channel_back_right);
                  4: Exit(ma_channel_front_center);
                  5: Exit(ma_channel_lfe);
                  6: Exit(ma_channel_side_left);
                  7: Exit(ma_channel_side_right); end
    else if aIndex < 32 then
      Exit(ma_channel_aux0 + Integer(aIndex) - 8);
  end;

  Result := ma_channel_none;
end;

function ma_channel_map_init_standard_channel_rfc3551 (aChannels,
  aIndex: ma_uint32): ma_channel;
begin
  if (aChannels = 0) or (aIndex >= aChannels) then
    Exit(ma_channel_none);

  case aChannels of
    1: Exit(ma_channel_mono);
    2: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right); end;
    3: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center); end;
    { RFC 3551 numbers channel 3 as front center and channel 4 as back center. }
    4: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_center);
                    2: Exit(ma_channel_front_right);
                    3: Exit(ma_channel_back_center); end;
    5: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center);
                    3: Exit(ma_channel_back_left);
                    4: Exit(ma_channel_back_right); end;
  else
    if aChannels = 6 then
      case aIndex of 0: Exit(ma_channel_front_left);
                  1: Exit(ma_channel_side_left);
                  2: Exit(ma_channel_front_center);
                  3: Exit(ma_channel_front_right);
                  4: Exit(ma_channel_side_right);
                  5: Exit(ma_channel_back_center); end
    else if aIndex < 32 then
      Exit(ma_channel_aux0 + Integer(aIndex) - 6);
  end;

  Result := ma_channel_none;
end;

function ma_channel_map_init_standard_channel_flac (aChannels,
  aIndex: ma_uint32): ma_channel;
begin
  if (aChannels = 0) or (aIndex >= aChannels) then
    Exit(ma_channel_none);

  case aChannels of
    1: Exit(ma_channel_mono);
    2: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right); end;
    3: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center); end;
    4: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_back_left);
                    3: Exit(ma_channel_back_right); end;
    5: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center);
                    3: Exit(ma_channel_back_left);
                    4: Exit(ma_channel_back_right); end;
    6: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center);
                    3: Exit(ma_channel_lfe);
                    4: Exit(ma_channel_back_left);
                    5: Exit(ma_channel_back_right); end;
    7: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center);
                    3: Exit(ma_channel_lfe);
                    4: Exit(ma_channel_back_center);
                    5: Exit(ma_channel_side_left);
                    6: Exit(ma_channel_side_right); end;
  else
    if aChannels = 8 then
      case aIndex of 0: Exit(ma_channel_front_left);
                  1: Exit(ma_channel_front_right);
                  2: Exit(ma_channel_front_center);
                  3: Exit(ma_channel_lfe);
                  4: Exit(ma_channel_back_left);
                  5: Exit(ma_channel_back_right);
                  6: Exit(ma_channel_side_left);
                  7: Exit(ma_channel_side_right); end
    else if aIndex < 32 then
      Exit(ma_channel_aux0 + Integer(aIndex) - 8);
  end;

  Result := ma_channel_none;
end;

function ma_channel_map_init_standard_channel_vorbis (aChannels,
  aIndex: ma_uint32): ma_channel;
begin
  if (aChannels = 0) or (aIndex >= aChannels) then
    Exit(ma_channel_none);

  case aChannels of
    1: Exit(ma_channel_mono);
    2: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right); end;
    3: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_center);
                    2: Exit(ma_channel_front_right); end;
    4: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_back_left);
                    3: Exit(ma_channel_back_right); end;
    5: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_center);
                    2: Exit(ma_channel_front_right);
                    3: Exit(ma_channel_back_left);
                    4: Exit(ma_channel_back_right); end;
    6: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_center);
                    2: Exit(ma_channel_front_right);
                    3: Exit(ma_channel_back_left);
                    4: Exit(ma_channel_back_right);
                    5: Exit(ma_channel_lfe); end;
    7: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_center);
                    2: Exit(ma_channel_front_right);
                    3: Exit(ma_channel_side_left);
                    4: Exit(ma_channel_side_right);
                    5: Exit(ma_channel_back_center);
                    6: Exit(ma_channel_lfe); end;
  else
    if aChannels = 8 then
      case aIndex of 0: Exit(ma_channel_front_left);
                  1: Exit(ma_channel_front_center);
                  2: Exit(ma_channel_front_right);
                  3: Exit(ma_channel_side_left);
                  4: Exit(ma_channel_side_right);
                  5: Exit(ma_channel_back_left);
                  6: Exit(ma_channel_back_right);
                  7: Exit(ma_channel_lfe); end
    else if aIndex < 32 then
      Exit(ma_channel_aux0 + Integer(aIndex) - 8);
  end;

  Result := ma_channel_none;
end;

function ma_channel_map_init_standard_channel_sound4 (aChannels,
  aIndex: ma_uint32): ma_channel;
begin
  if (aChannels = 0) or (aIndex >= aChannels) then
    Exit(ma_channel_none);

  case aChannels of
    1: Exit(ma_channel_mono);
    2: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right); end;
    3: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center); end;
    4: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_back_left);
                    3: Exit(ma_channel_back_right); end;
    5: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center);
                    3: Exit(ma_channel_back_left);
                    4: Exit(ma_channel_back_right); end;
    6: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_center);
                    2: Exit(ma_channel_front_right);
                    3: Exit(ma_channel_back_left);
                    4: Exit(ma_channel_back_right);
                    5: Exit(ma_channel_lfe); end;
    7: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_center);
                    2: Exit(ma_channel_front_right);
                    3: Exit(ma_channel_side_left);
                    4: Exit(ma_channel_side_right);
                    5: Exit(ma_channel_back_center);
                    6: Exit(ma_channel_lfe); end;
  else
    if aChannels = 8 then
      case aIndex of 0: Exit(ma_channel_front_left);
                  1: Exit(ma_channel_front_center);
                  2: Exit(ma_channel_front_right);
                  3: Exit(ma_channel_side_left);
                  4: Exit(ma_channel_side_right);
                  5: Exit(ma_channel_back_left);
                  6: Exit(ma_channel_back_right);
                  7: Exit(ma_channel_lfe); end
    else if aIndex < 32 then
      Exit(ma_channel_aux0 + Integer(aIndex) - 8);
  end;

  Result := ma_channel_none;
end;

function ma_channel_map_init_standard_channel_sndio (aChannels,
  aIndex: ma_uint32): ma_channel;
begin
  if (aChannels = 0) or (aIndex >= aChannels) then
    Exit(ma_channel_none);

  case aChannels of
    1: Exit(ma_channel_mono);
    2: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right); end;
    3: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_front_center); end;
    4: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_back_left);
                    3: Exit(ma_channel_back_right); end;
    5: case aIndex of 0: Exit(ma_channel_front_left);
                    1: Exit(ma_channel_front_right);
                    2: Exit(ma_channel_back_left);
                    3: Exit(ma_channel_back_right);
                    4: Exit(ma_channel_front_center); end;
  else
    if aChannels = 6 then
      case aIndex of 0: Exit(ma_channel_front_left);
                  1: Exit(ma_channel_front_right);
                  2: Exit(ma_channel_back_left);
                  3: Exit(ma_channel_back_right);
                  4: Exit(ma_channel_front_center);
                  5: Exit(ma_channel_lfe); end
    else if aIndex < 32 then
      Exit(ma_channel_aux0 + Integer(aIndex) - 6);
  end;

  Result := ma_channel_none;
end;

function ma_channel_map_init_standard_channel (aStandard: ma_standard_channel_map;
  aChannels, aIndex: ma_uint32): ma_channel;
begin
  if (aChannels = 0) or (aIndex >= aChannels) then
    Exit(ma_channel_none);

  case aStandard of
    ma_standard_channel_map_alsa:    Result := ma_channel_map_init_standard_channel_alsa(aChannels, aIndex);
    ma_standard_channel_map_rfc3551: Result := ma_channel_map_init_standard_channel_rfc3551(aChannels, aIndex);
    ma_standard_channel_map_flac:    Result := ma_channel_map_init_standard_channel_flac(aChannels, aIndex);
    ma_standard_channel_map_vorbis:  Result := ma_channel_map_init_standard_channel_vorbis(aChannels, aIndex);
    ma_standard_channel_map_sound4:  Result := ma_channel_map_init_standard_channel_sound4(aChannels, aIndex);
    ma_standard_channel_map_sndio:   Result := ma_channel_map_init_standard_channel_sndio(aChannels, aIndex);
  else
    Result := ma_channel_map_init_standard_channel_microsoft(aChannels, aIndex);
  end;
end;

procedure ma_channel_map_init_standard (aStandard: ma_standard_channel_map;
  var aMap: ma_map_array; aCapacity, aChannels: ma_uint32);
var
  i: ma_uint32;
begin
  FillChar(aMap[0], SizeOf(aMap), 0);
  if (aCapacity = 0) or (aChannels = 0) then
    Exit;
  for i := 0 to Min(aChannels, aCapacity) - 1 do
    aMap[i] := ma_channel_map_init_standard_channel(aStandard, aChannels, i);
end;

function ma_channel_map_get_channel (aMap: ma_channel_ptr;
  aChannels, aIndex: ma_uint32): ma_channel;
begin
  if aMap = nil then
    Exit(ma_channel_map_init_standard_channel(ma_standard_channel_map_default, aChannels, aIndex));
  if aIndex >= aChannels then
    Exit(ma_channel_none);
  Result := aMap[aIndex];
end;

procedure ma_channel_map_copy_or_default (var aOut: ma_map_array;
  const aIn: ma_map_array; aHasIn: Boolean; aChannels: ma_uint32);
var
  i: ma_uint32;
begin
  FillChar(aOut[0], SizeOf(aOut), 0);
  if aChannels = 0 then
    Exit;
  if aHasIn then
  begin
    for i := 0 to aChannels - 1 do
      aOut[i] := aIn[i];
  end
  else
    ma_channel_map_init_standard(ma_standard_channel_map_default, aOut, MA_MAX_CHANNELS, aChannels);
end;

function ma_channel_map_is_equal (aMapA, aMapB: ma_channel_ptr;
  aChannels: ma_uint32): Boolean;
var
  i: ma_uint32;
begin
  if aMapA = aMapB then
    Exit(True);
  for i := 0 to aChannels - 1 do
    if ma_channel_map_get_channel(aMapA, aChannels, i) <>
       ma_channel_map_get_channel(aMapB, aChannels, i) then
      Exit(False);
  Result := True;
end;

function ma_channel_map_find_channel_position (aChannels: ma_uint32;
  aMap: ma_channel_ptr; aPosition: ma_channel; out aIndex: ma_uint32): Boolean;
var
  i: ma_uint32;
begin
  aIndex := Cardinal(-1);
  for i := 0 to aChannels - 1 do
    if ma_channel_map_get_channel(aMap, aChannels, i) = aPosition then
    begin
      aIndex := i;
      Exit(True);
    end;
  Result := False;
end;

function ma_channel_map_contains_channel_position (aChannels: ma_uint32;
  aMap: ma_channel_ptr; aPosition: ma_channel): Boolean;
var
  idx: ma_uint32;
begin
  Result := ma_channel_map_find_channel_position(aChannels, aMap, aPosition, idx);
end;

function ma_channel_map_is_valid (aMap: ma_channel_ptr; aChannels: ma_uint32): Boolean;
var
  i: ma_uint32;
begin
  if aMap = nil then
    Exit(True);
  for i := 0 to aChannels - 1 do
    if (aMap[i] < 0) or (aMap[i] >= MA_CHANNEL_POSITION_COUNT) then
      Exit(False);
  Result := True;
end;

function ma_channel_position_to_string (aChannel: ma_channel): string;
begin
  case aChannel of
    ma_channel_none:               Result := 'CHANNEL_NONE';
    ma_channel_mono:               Result := 'CHANNEL_MONO';
    ma_channel_front_left:         Result := 'CHANNEL_FRONT_LEFT';
    ma_channel_front_right:        Result := 'CHANNEL_FRONT_RIGHT';
    ma_channel_front_center:       Result := 'CHANNEL_FRONT_CENTER';
    ma_channel_lfe:                Result := 'CHANNEL_LFE';
    ma_channel_back_left:          Result := 'CHANNEL_BACK_LEFT';
    ma_channel_back_right:         Result := 'CHANNEL_BACK_RIGHT';
    ma_channel_front_left_center:  Result := 'CHANNEL_FRONT_LEFT_CENTER';
    ma_channel_front_right_center: Result := 'CHANNEL_FRONT_RIGHT_CENTER';
    ma_channel_back_center:        Result := 'CHANNEL_BACK_CENTER';
    ma_channel_side_left:          Result := 'CHANNEL_SIDE_LEFT';
    ma_channel_side_right:         Result := 'CHANNEL_SIDE_RIGHT';
    ma_channel_top_center:         Result := 'CHANNEL_TOP_CENTER';
    ma_channel_top_front_left:     Result := 'CHANNEL_TOP_FRONT_LEFT';
    ma_channel_top_front_center:   Result := 'CHANNEL_TOP_FRONT_CENTER';
    ma_channel_top_front_right:    Result := 'CHANNEL_TOP_FRONT_RIGHT';
    ma_channel_top_back_left:      Result := 'CHANNEL_TOP_BACK_LEFT';
    ma_channel_top_back_center:    Result := 'CHANNEL_TOP_BACK_CENTER';
    ma_channel_top_back_right:     Result := 'CHANNEL_TOP_BACK_RIGHT';
  else
    if (aChannel >= ma_channel_aux0) and (aChannel <= ma_channel_aux31) then
      Result := 'CHANNEL_AUX_' + IntToStr(aChannel - ma_channel_aux0)
    else
      Result := 'CHANNEL_UNKNOWN';
  end;
end;

function ma_channel_map_to_string (aMap: ma_channel_ptr; aChannels: ma_uint32): string;
var
  i: ma_uint32;
begin
  Result := '';
  for i := 0 to aChannels - 1 do
  begin
    if i > 0 then
      Result := Result + ' ';
    Result := Result + ma_channel_position_to_string(ma_channel_map_get_channel(aMap, aChannels, i));
  end;
end;

function ma_is_spatial_channel_position (aPosition: ma_channel): Boolean;
var
  i: Integer;
begin
  if (aPosition = ma_channel_none) or (aPosition = ma_channel_mono) or
     (aPosition = ma_channel_lfe) then
    Exit(False);
  if aPosition >= ma_channel_aux0 then
    Exit(False);
  for i := 0 to 5 do
    if g_maChannelPlaneRatios[aPosition][i] <> 0 then
      Exit(True);
  Result := False;
end;

function ma_calculate_channel_position_rectangular_weight (
  aPositionA, aPositionB: ma_channel): Single;
begin
  { Contribution = Sum(volume A gives to a plane * volume B takes from it). }
  Result :=
    g_maChannelPlaneRatios[aPositionA][0] * g_maChannelPlaneRatios[aPositionB][0] +
    g_maChannelPlaneRatios[aPositionA][1] * g_maChannelPlaneRatios[aPositionB][1] +
    g_maChannelPlaneRatios[aPositionA][2] * g_maChannelPlaneRatios[aPositionB][2] +
    g_maChannelPlaneRatios[aPositionA][3] * g_maChannelPlaneRatios[aPositionB][3] +
    g_maChannelPlaneRatios[aPositionA][4] * g_maChannelPlaneRatios[aPositionB][4] +
    g_maChannelPlaneRatios[aPositionA][5] * g_maChannelPlaneRatios[aPositionB][5];
end;

function ma_channel_converter_float_to_fixed (aValue: Single): ma_int32;
begin
  Result := Trunc(aValue * (1 shl MA_CHANNEL_CONVERTER_FIXED_POINT_SHIFT));
end;

function ma_channel_converter_config_init (aFormat: ma_format;
  aChannelsIn: ma_uint32; aChannelMapIn: ma_channel_ptr;
  aChannelsOut: ma_uint32; aChannelMapOut: ma_channel_ptr;
  aMixingMode: ma_channel_mix_mode): ma_channel_converter_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Format         := aFormat;
  Result.ChannelsIn     := aChannelsIn;
  Result.ChannelsOut    := aChannelsOut;
  Result.ChannelMapIn   := aChannelMapIn;
  Result.ChannelMapOut  := aChannelMapOut;
  Result.MixingMode     := aMixingMode;
  Result.CalculateLFEFromSpatialChannels := False;
  Result.Weights        := nil;
end;

{ ---------------------------------------------------------------------- }
{ ma_channel_map_apply_f32                                               }
{ ---------------------------------------------------------------------- }

function ChannelPathFor (aMapIn: ma_channel_ptr; aChannelsIn: ma_uint32;
  aMapOut: ma_channel_ptr; aChannelsOut: ma_uint32;
  aMode: ma_channel_mix_mode): ma_channel_conversion_path;
var
  i: ma_uint32;
  allPresent: Boolean;
begin
  if (aChannelsIn = aChannelsOut) and ma_channel_map_is_equal(aMapIn, aMapOut, aChannelsOut) then
    Exit(ma_channel_conversion_path_passthrough);

  if (aChannelsOut = 1) and ((aMapOut = nil) or (aMapOut[0] = ma_channel_mono)) then
    Exit(ma_channel_conversion_path_mono_out);

  if (aChannelsIn = 1) and ((aMapIn = nil) or (aMapIn[0] = ma_channel_mono)) then
    Exit(ma_channel_conversion_path_mono_in);

  if aMode = ma_channel_mix_mode_custom_weights then
    Exit(ma_channel_conversion_path_weights);

  if aChannelsIn = aChannelsOut then
  begin
    allPresent := True;
    for i := 0 to aChannelsIn - 1 do
      if not ma_channel_map_contains_channel_position(aChannelsOut, aMapOut,
        ma_channel_map_get_channel(aMapIn, aChannelsIn, i)) then
      begin
        allPresent := False;
        Break;
      end;
    if allPresent then
      Exit(ma_channel_conversion_path_shuffle);
  end;

  Result := ma_channel_conversion_path_weights;
end;

procedure ApplyMonoOutF32 (aOut, aIn: PSingle; aMapIn: ma_channel_ptr;
  aChannelsIn: ma_uint32; aFrames: ma_uint64);
var
  frame, ch: ma_uint32;
  accumCount: ma_uint32;
  accum: Single;
  dst: PSingle;
begin
  { Average of all channels, ignoring NONE, exactly like upstream. }
  accumCount := 0;
  for ch := 0 to aChannelsIn - 1 do
    if ma_channel_map_get_channel(aMapIn, aChannelsIn, ch) <> ma_channel_none then
      Inc(accumCount);

  dst := aOut;
  for frame := 0 to aFrames - 1 do
  begin
    if accumCount > 0 then
    begin
      accum := 0;
      for ch := 0 to aChannelsIn - 1 do
        if ma_channel_map_get_channel(aMapIn, aChannelsIn, ch) <> ma_channel_none then
          accum := accum + aIn[ch];
      dst^ := accum / accumCount;
    end
    else
      dst^ := 0;
    Inc(dst);
    Inc(aIn, aChannelsIn);
  end;
end;

procedure ApplyMonoInF32 (aOut, aIn: PSingle; aMapOut: ma_channel_ptr;
  aChannelsOut: ma_uint32; aFrames: ma_uint64; aMode: ma_mono_expansion_mode);
var
  frame, ch, iLeft, iRight: ma_uint32;
  weight: Single;
  validCount: ma_uint32;
  value: Single;
  outPos: PSingle;
begin
  case aMode of
    ma_mono_expansion_mode_average:
    begin
      validCount := 0;
      for ch := 0 to aChannelsOut - 1 do
        if ma_channel_map_get_channel(aMapOut, aChannelsOut, ch) <> ma_channel_none then
          Inc(validCount);
      if validCount = 0 then
        weight := 0
      else
        weight := 1 / validCount;
      outPos := aOut;
      for frame := 0 to aFrames - 1 do
      begin
        value := aIn^ * weight;
        for ch := 0 to aChannelsOut - 1 do
          if ma_channel_map_get_channel(aMapOut, aChannelsOut, ch) <> ma_channel_none then
            outPos[ch] := value
          else
            outPos[ch] := 0;
        Inc(outPos, aChannelsOut);
        Inc(aIn);
      end;
      Exit;
    end;

    ma_mono_expansion_mode_stereo_only:
    begin
      iLeft := Cardinal(-1);
      iRight := Cardinal(-1);
      if aChannelsOut >= 2 then
      begin
        for ch := 0 to aChannelsOut - 1 do
        begin
          if ma_channel_map_get_channel(aMapOut, aChannelsOut, ch) = ma_channel_side_left then
            iLeft := ch;
          if ma_channel_map_get_channel(aMapOut, aChannelsOut, ch) = ma_channel_side_right then
            iRight := ch;
        end;
        for ch := 0 to aChannelsOut - 1 do
        begin
          if ma_channel_map_get_channel(aMapOut, aChannelsOut, ch) = ma_channel_front_left then
            iLeft := ch;
          if ma_channel_map_get_channel(aMapOut, aChannelsOut, ch) = ma_channel_front_right then
            iRight := ch;
        end;
        if (iLeft <> Cardinal(-1)) and (iRight <> Cardinal(-1)) then
        begin
          outPos := aOut;
          for frame := 0 to aFrames - 1 do
          begin
            for ch := 0 to aChannelsOut - 1 do
              if ma_channel_map_get_channel(aMapOut, aChannelsOut, ch) <> ma_channel_none then
              begin
                if (ch = iLeft) or (ch = iRight) then
                  outPos[ch] := aIn^
                else
                  outPos[ch] := 0;
              end;
            Inc(outPos, aChannelsOut);
            Inc(aIn);
          end;
          Exit;
        end;
      end;
      { No stereo pair: fall through to the duplicate behaviour. }
      ApplyMonoInF32(aOut, aIn, aMapOut, aChannelsOut, aFrames, ma_mono_expansion_mode_duplicate);
      Exit;
    end;
  end;

  { duplicate (default) }
  outPos := aOut;
  for frame := 0 to aFrames - 1 do
  begin
    for ch := 0 to aChannelsOut - 1 do
      if ma_channel_map_get_channel(aMapOut, aChannelsOut, ch) <> ma_channel_none then
        outPos[ch] := aIn^;
    Inc(outPos, aChannelsOut);
    Inc(aIn);
  end;
end;

procedure ma_channel_map_apply_f32 (aFramesOut: PSingle; aMapOut: ma_channel_ptr;
  aChannelsOut: ma_uint32; aFramesIn: PSingle; aMapIn: ma_channel_ptr;
  aChannelsIn: ma_uint32; aFrameCount: ma_uint64; aMode: ma_channel_mix_mode;
  aMonoExpansionMode: ma_mono_expansion_mode);
var
  path: ma_channel_conversion_path;
  frame, chIn, chOut: ma_uint32;
  weights: array of array of Single;
  accum: Single;
  outPos: PSingle;
  shuffle: array [0 .. MA_MAX_CHANNELS - 1] of Byte;
  i, j: ma_uint32;
  found: Boolean;
begin
  path := ChannelPathFor(aMapIn, aChannelsIn, aMapOut, aChannelsOut, aMode);

  case path of
    ma_channel_conversion_path_passthrough:
    begin
      Move(aFramesIn^, aFramesOut^, aFrameCount * aChannelsOut * SizeOf(Single));
      Exit;
    end;

    ma_channel_conversion_path_mono_out:
    begin
      ApplyMonoOutF32(aFramesOut, aFramesIn, aMapIn, aChannelsIn, aFrameCount);
      Exit;
    end;

    ma_channel_conversion_path_mono_in:
    begin
      ApplyMonoInF32(aFramesOut, aFramesIn, aMapOut, aChannelsOut, aFrameCount, aMonoExpansionMode);
      Exit;
    end;

    ma_channel_conversion_path_shuffle:
    begin
      { 1:1 by position, with the relaxed front/side left and right pairing. }
      for i := 0 to aChannelsOut - 1 do
      begin
        shuffle[i] := MA_CHANNEL_INDEX_NULL;
        found := False;
        for j := 0 to aChannelsIn - 1 do
        begin
          if ma_channel_map_get_channel(aMapIn, aChannelsIn, j) =
             ma_channel_map_get_channel(aMapOut, aChannelsOut, i) then
          begin
            shuffle[i] := Byte(j);
            found := True;
            Break;
          end;
          case ma_channel_map_get_channel(aMapOut, aChannelsOut, i) of
            ma_channel_front_left, ma_channel_side_left:
              if (ma_channel_map_get_channel(aMapIn, aChannelsIn, j) = ma_channel_front_left) or
                 (ma_channel_map_get_channel(aMapIn, aChannelsIn, j) = ma_channel_side_left) then
                shuffle[i] := Byte(j);
            ma_channel_front_right, ma_channel_side_right:
              if (ma_channel_map_get_channel(aMapIn, aChannelsIn, j) = ma_channel_front_right) or
                 (ma_channel_map_get_channel(aMapIn, aChannelsIn, j) = ma_channel_side_right) then
                shuffle[i] := Byte(j);
          end;
        end;
        if not found and (shuffle[i] = MA_CHANNEL_INDEX_NULL) then
          shuffle[i] := MA_CHANNEL_INDEX_NULL;
      end;

      outPos := aFramesOut;
      for frame := 0 to aFrameCount - 1 do
      begin
        for chOut := 0 to aChannelsOut - 1 do
          if shuffle[chOut] < aChannelsIn then
            outPos[chOut] := aFramesIn[shuffle[chOut]]
          else
            outPos[chOut] := 0;
        Inc(outPos, aChannelsOut);
        Inc(aFramesIn, aChannelsIn);
      end;
      Exit;
    end;
  end;

  { Weights path. }
  SetLength(weights, aChannelsOut, aChannelsIn);
  for chOut := 0 to aChannelsOut - 1 do
    for chIn := 0 to aChannelsIn - 1 do
      weights[chOut][chIn] := ma_calculate_channel_position_rectangular_weight(
        ma_channel_map_get_channel(aMapOut, aChannelsOut, chOut),
        ma_channel_map_get_channel(aMapIn, aChannelsIn, chIn));

  outPos := aFramesOut;
  for frame := 0 to aFrameCount - 1 do
  begin
    for chOut := 0 to aChannelsOut - 1 do
    begin
      accum := 0;
      for chIn := 0 to aChannelsIn - 1 do
        accum := accum + aFramesIn[chIn] * weights[chOut][chIn];
      outPos[chOut] := accum;
    end;
    Inc(outPos, aChannelsOut);
    Inc(aFramesIn, aChannelsIn);
  end;
end;

{ ---------------------------------------------------------------------- }
{ TmaChannelConverter                                                    }
{ ---------------------------------------------------------------------- }

constructor TmaChannelConverter.Create (const aConfig: ma_channel_converter_config);
var
  i, j: ma_uint32;
  path: ma_channel_conversion_path;
begin
  inherited Create;

  if (aConfig.ChannelsIn = 0) or (aConfig.ChannelsOut = 0) then
    raise Exception.Create('TmaChannelConverter: channelsIn/channelsOut must be > 0');
  if not ma_channel_map_is_valid(aConfig.ChannelMapIn, aConfig.ChannelsIn) then
    raise Exception.Create('TmaChannelConverter: invalid input channel map');
  if not ma_channel_map_is_valid(aConfig.ChannelMapOut, aConfig.ChannelsOut) then
    raise Exception.Create('TmaChannelConverter: invalid output channel map');

  FFormat      := aConfig.Format;
  FChannelsIn  := aConfig.ChannelsIn;
  FChannelsOut := aConfig.ChannelsOut;
  FMixingMode  := aConfig.MixingMode;

  FHasMapIn  := aConfig.ChannelMapIn <> nil;
  FHasMapOut := aConfig.ChannelMapOut <> nil;
  if FHasMapIn then
    for i := 0 to FChannelsIn - 1 do
      FMapIn[i] := aConfig.ChannelMapIn[i]
  else
    ma_channel_map_init_standard(ma_standard_channel_map_default, FMapIn, MA_MAX_CHANNELS, FChannelsIn);
  if FHasMapOut then
    for i := 0 to FChannelsOut - 1 do
      FMapOut[i] := aConfig.ChannelMapOut[i]
  else
    ma_channel_map_init_standard(ma_standard_channel_map_default, FMapOut, MA_MAX_CHANNELS, FChannelsOut);

  path := ChannelPathFor(aConfig.ChannelMapIn, FChannelsIn,
    aConfig.ChannelMapOut, FChannelsOut, FMixingMode);
  FPath := path;

  if FPath = ma_channel_conversion_path_shuffle then
  begin
    SetLength(FShuffle, FChannelsOut);
    for i := 0 to FChannelsOut - 1 do
      FShuffle[i] := MA_CHANNEL_INDEX_NULL;
    for i := 0 to FChannelsOut - 1 do
      for j := 0 to FChannelsIn - 1 do
      begin
        if FMapOut[i] = FMapIn[j] then
        begin
          FShuffle[i] := Byte(j);
          Break;
        end;
        case FMapOut[i] of
          ma_channel_front_left, ma_channel_side_left:
            if (FMapIn[j] = ma_channel_front_left) or (FMapIn[j] = ma_channel_side_left) then
              FShuffle[i] := Byte(j);
          ma_channel_front_right, ma_channel_side_right:
            if (FMapIn[j] = ma_channel_front_right) or (FMapIn[j] = ma_channel_side_right) then
              FShuffle[i] := Byte(j);
        end;
      end;
  end;

  if FPath = ma_channel_conversion_path_weights then
    BuildWeights(aConfig);
end;

procedure TmaChannelConverter.SetWeight (aIn, aOut: ma_uint32; aValue: Single);
begin
  FWeightsF32[aIn * FChannelsOut + aOut] := aValue;
  FWeightsS16[aIn * FChannelsOut + aOut] := ma_channel_converter_float_to_fixed(aValue);
end;

function TmaChannelConverter.OwnWeightF32 (aIn, aOut: ma_uint32): Single;
begin
  Result := FWeightsF32[aIn * FChannelsOut + aOut];
end;

function TmaChannelConverter.GetWeightF32 (aIn, aOut: ma_uint32): Single;
begin
  if FPath = ma_channel_conversion_path_weights then
    Result := FWeightsF32[aIn * FChannelsOut + aOut]
  else if FPath = ma_channel_conversion_path_passthrough then
    Result := Ord(aIn = aOut)
  else
    Result := 0;
end;

function TmaChannelConverter.MapInAt (aIndex: ma_uint32): ma_channel;
begin
  Result := FMapIn[aIndex];
end;

function TmaChannelConverter.MapOutAt (aIndex: ma_uint32): ma_channel;
begin
  Result := FMapOut[aIndex];
end;

procedure TmaChannelConverter.BuildWeights (const aConfig: ma_channel_converter_config);
var
  chIn, chOut: ma_uint32;
  spatialCount: ma_uint32;
  idxLFE: ma_uint32;
  weight: Single;
begin
  SetLength(FWeightsF32, FChannelsIn * FChannelsOut);
  SetLength(FWeightsS16, FChannelsIn * FChannelsOut);
  FillChar(FWeightsF32[0], Length(FWeightsF32) * SizeOf(Single), 0);
  FillChar(FWeightsS16[0], Length(FWeightsS16) * SizeOf(ma_int32), 0);

  { 1:1 for every position present in both maps. }
  for chIn := 0 to FChannelsIn - 1 do
    for chOut := 0 to FChannelsOut - 1 do
      if FMapIn[chIn] = FMapOut[chOut] then
        SetWeight(chIn, chOut, 1);

  case FMixingMode of
    ma_channel_mix_mode_custom_weights:
    begin
      if aConfig.Weights = nil then
        raise Exception.Create('TmaChannelConverter: custom weights mode without weights');
      for chIn := 0 to FChannelsIn - 1 do
        for chOut := 0 to FChannelsOut - 1 do
          SetWeight(chIn, chOut, aConfig.Weights[chIn][chOut]);
    end;

    ma_channel_mix_mode_simple:
      { Only the exact matches above; everything else stays zero. }
      ;

  else
  begin
    { Input channels that are not in the output map spread over the spatial
      output channels by their shared planes. }
    for chIn := 0 to FChannelsIn - 1 do
      if ma_is_spatial_channel_position(FMapIn[chIn]) then
        if not ma_channel_map_contains_channel_position(FChannelsOut, @FMapOut[0], FMapIn[chIn]) then
          for chOut := 0 to FChannelsOut - 1 do
            if ma_is_spatial_channel_position(FMapOut[chOut]) then
            begin
              weight := 0;
              if FMixingMode = ma_channel_mix_mode_rectangular then
                weight := ma_calculate_channel_position_rectangular_weight(FMapIn[chIn], FMapOut[chOut]);
              if OwnWeightF32(chIn, chOut) = 0 then
                SetWeight(chIn, chOut, weight);
            end;

    { Output channels that are missing from the input map pull from the
      spatial input channels. }
    for chOut := 0 to FChannelsOut - 1 do
      if ma_is_spatial_channel_position(FMapOut[chOut]) then
        if not ma_channel_map_contains_channel_position(FChannelsIn, @FMapIn[0], FMapOut[chOut]) then
          for chIn := 0 to FChannelsIn - 1 do
            if ma_is_spatial_channel_position(FMapIn[chIn]) then
            begin
              weight := 0;
              if FMixingMode = ma_channel_mix_mode_rectangular then
                weight := ma_calculate_channel_position_rectangular_weight(FMapIn[chIn], FMapOut[chOut]);
              if OwnWeightF32(chIn, chOut) = 0 then
                SetWeight(chIn, chOut, weight);
            end;

    { Optional LFE synthesis. }
    if aConfig.CalculateLFEFromSpatialChannels then
      if not ma_channel_map_contains_channel_position(FChannelsIn, @FMapIn[0], ma_channel_lfe) then
      begin
        spatialCount := 0;
        for chIn := 0 to FChannelsIn - 1 do
          if ma_is_spatial_channel_position(FMapIn[chIn]) then
            Inc(spatialCount);
        if (spatialCount > 0) and
           ma_channel_map_find_channel_position(FChannelsOut, @FMapOut[0], ma_channel_lfe, idxLFE) then
        begin
          weight := 1 / spatialCount;
          for chIn := 0 to FChannelsIn - 1 do
            if ma_is_spatial_channel_position(FMapIn[chIn]) then
              if OwnWeightF32(chIn, idxLFE) = 0 then
                SetWeight(chIn, idxLFE, weight);
        end;
      end;
  end;
  end;
end;

function TmaChannelConverter.GetInputChannelMap: ma_map_array;
begin
  FillChar(Result, SizeOf(Result), 0);
  Move(FMapIn[0], Result[0], FChannelsIn * SizeOf(ma_channel));
end;

function TmaChannelConverter.GetOutputChannelMap: ma_map_array;
begin
  FillChar(Result, SizeOf(Result), 0);
  Move(FMapOut[0], Result[0], FChannelsOut * SizeOf(ma_channel));
end;

function TmaChannelConverter.ProcessPassthrough (aOut, aIn: Pointer;
  aFrames: ma_uint64): ma_result;
begin
  Move(aIn^, aOut^, aFrames * ma_get_bytes_per_frame(FFormat, FChannelsOut));
  Result := MA_SUCCESS;
end;

function TmaChannelConverter.ProcessMonoOut (aOut, aIn: Pointer;
  aFrames: ma_uint64): ma_result;
var
  frame, ch: ma_uint32;
  t: Double;
  pOutU8: PByte;
  pInU8: PByte;
  pOutS16: PSmallInt;
  pInS16: PSmallInt;
  pOutS24: PByte;
  pInS24: PByte;
  pOutS32: PInteger;
  pInS32: PInteger;
  pOutF32: PSingle;
  pInF32: PSingle;
begin
  case FFormat of
    ma_format_u8:
    begin
      pOutU8 := PByte(aOut);
      pInU8 := PByte(aIn);
      for frame := 0 to aFrames - 1 do
      begin
        t := 0;
        for ch := 0 to FChannelsIn - 1 do
          t := t + (Integer(pInU8[frame * FChannelsIn + ch]) - 128);
        pOutU8[frame] := Byte(Min(255, Max(0, Round(t / FChannelsIn) + 128)));
      end;
    end;
    ma_format_s16:
    begin
      pOutS16 := PSmallInt(aOut);
      pInS16 := PSmallInt(aIn);
      for frame := 0 to aFrames - 1 do
      begin
        t := 0;
        for ch := 0 to FChannelsIn - 1 do
          t := t + pInS16[frame * FChannelsIn + ch];
        pOutS16[frame] := SmallInt(Round(t / FChannelsIn));
      end;
    end;
    ma_format_s24:
    begin
      pOutS24 := PByte(aOut);
      pInS24 := PByte(aIn);
      for frame := 0 to aFrames - 1 do
      begin
        t := 0;
        for ch := 0 to FChannelsIn - 1 do
          t := t + ReadS24(pInS24 + (frame * FChannelsIn + ch) * 3);
        WriteS24(pOutS24 + frame * 3, Round(t / FChannelsIn));
      end;
    end;
    ma_format_s32:
    begin
      pOutS32 := PInteger(aOut);
      pInS32 := PInteger(aIn);
      for frame := 0 to aFrames - 1 do
      begin
        t := 0;
        for ch := 0 to FChannelsIn - 1 do
          t := t + pInS32[frame * FChannelsIn + ch];
        pOutS32[frame] := Round(t / FChannelsIn);
      end;
    end;
    ma_format_f32:
    begin
      pOutF32 := PSingle(aOut);
      pInF32 := PSingle(aIn);
      for frame := 0 to aFrames - 1 do
      begin
        t := 0;
        for ch := 0 to FChannelsIn - 1 do
          t := t + pInF32[frame * FChannelsIn + ch];
        pOutF32[frame] := t / FChannelsIn;
      end;
    end;
  else
    Exit(MA_INVALID_OPERATION);
  end;
  Result := MA_SUCCESS;
end;

function TmaChannelConverter.ProcessMonoIn (aOut, aIn: Pointer;
  aFrames: ma_uint64): ma_result;
var
  frame, ch: ma_uint32;
  pOutU8: PByte;
  pInU8: PByte;
  pOutS16: PSmallInt;
  pInS16: PSmallInt;
  pOutS24: PByte;
  pInS24: PByte;
  pOutS32: PInteger;
  pInS32: PInteger;
  pOutF32: PSingle;
  pInF32: PSingle;
begin
  case FFormat of
    ma_format_u8:
    begin
      pOutU8 := PByte(aOut);
      pInU8 := PByte(aIn);
      for frame := 0 to aFrames - 1 do
        for ch := 0 to FChannelsOut - 1 do
          pOutU8[frame * FChannelsOut + ch] := pInU8[frame];
    end;
    ma_format_s16:
    begin
      pOutS16 := PSmallInt(aOut);
      pInS16 := PSmallInt(aIn);
      for frame := 0 to aFrames - 1 do
        for ch := 0 to FChannelsOut - 1 do
          pOutS16[frame * FChannelsOut + ch] := pInS16[frame];
    end;
    ma_format_s24:
    begin
      pOutS24 := PByte(aOut);
      pInS24 := PByte(aIn);
      for frame := 0 to aFrames - 1 do
        for ch := 0 to FChannelsOut - 1 do
        begin
          pOutS24[(frame * FChannelsOut + ch) * 3 + 0] := pInS24[frame * 3 + 0];
          pOutS24[(frame * FChannelsOut + ch) * 3 + 1] := pInS24[frame * 3 + 1];
          pOutS24[(frame * FChannelsOut + ch) * 3 + 2] := pInS24[frame * 3 + 2];
        end;
    end;
    ma_format_s32:
    begin
      pOutS32 := PInteger(aOut);
      pInS32 := PInteger(aIn);
      for frame := 0 to aFrames - 1 do
        for ch := 0 to FChannelsOut - 1 do
          pOutS32[frame * FChannelsOut + ch] := pInS32[frame];
    end;
    ma_format_f32:
    begin
      pOutF32 := PSingle(aOut);
      pInF32 := PSingle(aIn);
      for frame := 0 to aFrames - 1 do
        for ch := 0 to FChannelsOut - 1 do
          pOutF32[frame * FChannelsOut + ch] := pInF32[frame];
    end;
  else
    Exit(MA_INVALID_OPERATION);
  end;
  Result := MA_SUCCESS;
end;

function TmaChannelConverter.ProcessShuffle (aOut, aIn: Pointer;
  aFrames: ma_uint64): ma_result;
var
  frame, chOut: ma_uint32;
  src: Byte;
  pOutU8, pInU8: PByte;
  pOutS16, pInS16: PSmallInt;
  pOutS24, pInS24: PByte;
  pOutS32, pInS32: PInteger;
  pOutF32, pInF32: PSingle;
begin
  case FFormat of
    ma_format_u8:
    begin
      pOutU8 := PByte(aOut);
      pInU8 := PByte(aIn);
      for frame := 0 to aFrames - 1 do
        for chOut := 0 to FChannelsOut - 1 do
        begin
          src := FShuffle[chOut];
          if src < FChannelsIn then
            pOutU8[frame * FChannelsOut + chOut] := pInU8[frame * FChannelsIn + src]
          else
            pOutU8[frame * FChannelsOut + chOut] := 0;
        end;
    end;
    ma_format_s16:
    begin
      pOutS16 := PSmallInt(aOut);
      pInS16 := PSmallInt(aIn);
      for frame := 0 to aFrames - 1 do
        for chOut := 0 to FChannelsOut - 1 do
        begin
          src := FShuffle[chOut];
          if src < FChannelsIn then
            pOutS16[frame * FChannelsOut + chOut] := pInS16[frame * FChannelsIn + src]
          else
            pOutS16[frame * FChannelsOut + chOut] := 0;
        end;
    end;
    ma_format_s24:
    begin
      pOutS24 := PByte(aOut);
      pInS24 := PByte(aIn);
      for frame := 0 to aFrames - 1 do
        for chOut := 0 to FChannelsOut - 1 do
        begin
          src := FShuffle[chOut];
          if src < FChannelsIn then
          begin
            pOutS24[(frame * FChannelsOut + chOut) * 3 + 0] := pInS24[(frame * FChannelsIn + src) * 3 + 0];
            pOutS24[(frame * FChannelsOut + chOut) * 3 + 1] := pInS24[(frame * FChannelsIn + src) * 3 + 1];
            pOutS24[(frame * FChannelsOut + chOut) * 3 + 2] := pInS24[(frame * FChannelsIn + src) * 3 + 2];
          end
          else
          begin
            pOutS24[(frame * FChannelsOut + chOut) * 3 + 0] := 0;
            pOutS24[(frame * FChannelsOut + chOut) * 3 + 1] := 0;
            pOutS24[(frame * FChannelsOut + chOut) * 3 + 2] := 0;
          end;
        end;
    end;
    ma_format_s32:
    begin
      pOutS32 := PInteger(aOut);
      pInS32 := PInteger(aIn);
      for frame := 0 to aFrames - 1 do
        for chOut := 0 to FChannelsOut - 1 do
        begin
          src := FShuffle[chOut];
          if src < FChannelsIn then
            pOutS32[frame * FChannelsOut + chOut] := pInS32[frame * FChannelsIn + src]
          else
            pOutS32[frame * FChannelsOut + chOut] := 0;
        end;
    end;
    ma_format_f32:
    begin
      pOutF32 := PSingle(aOut);
      pInF32 := PSingle(aIn);
      for frame := 0 to aFrames - 1 do
        for chOut := 0 to FChannelsOut - 1 do
        begin
          src := FShuffle[chOut];
          if src < FChannelsIn then
            pOutF32[frame * FChannelsOut + chOut] := pInF32[frame * FChannelsIn + src]
          else
            pOutF32[frame * FChannelsOut + chOut] := 0;
        end;
    end;
  else
    Exit(MA_INVALID_OPERATION);
  end;
  Result := MA_SUCCESS;
end;

function TmaChannelConverter.ProcessWeights (aOut, aIn: Pointer;
  aFrames: ma_uint64): ma_result;
var
  frame, chIn, chOut: ma_uint32;
  w: ma_int32;
  pOutU8, pInU8: PByte;
  pOutS16, pInS16: PSmallInt;
  pOutS24, pInS24: PByte;
  pOutS32, pInS32: PInteger;
  pOutF32, pInF32: PSingle;
  s, s64: Int64;
  outIdx, inIdx: ma_uint32;
begin
  case FFormat of
    ma_format_u8:
    begin
      pOutU8 := PByte(aOut);
      pInU8 := PByte(aIn);
      FillChar(pOutU8^, aFrames * FChannelsOut, 0);
      for frame := 0 to aFrames - 1 do
        for chIn := 0 to FChannelsIn - 1 do
          for chOut := 0 to FChannelsOut - 1 do
          begin
            outIdx := frame * FChannelsOut + chOut;
            inIdx  := frame * FChannelsIn + chIn;
            w := FWeightsS16[chIn * FChannelsOut + chOut];
            { Same arithmetic as upstream: the zeroed byte is read through
              u8->s16 (so it starts at -128), accumulate, clip, back to u8. }
            s := (Integer(pOutU8[outIdx]) - 128) +
                 (((Integer(pInU8[inIdx]) - 128) * w) shr MA_CHANNEL_CONVERTER_FIXED_POINT_SHIFT);
            s := Max(-128, Min(127, s));
            pOutU8[outIdx] := Byte(Max(0, Min(255, s + 128)));
          end;
    end;
    ma_format_s16:
    begin
      pOutS16 := PSmallInt(aOut);
      pInS16 := PSmallInt(aIn);
      FillChar(pOutS16^, aFrames * FChannelsOut * SizeOf(SmallInt), 0);
      for frame := 0 to aFrames - 1 do
        for chIn := 0 to FChannelsIn - 1 do
          for chOut := 0 to FChannelsOut - 1 do
          begin
            outIdx := frame * FChannelsOut + chOut;
            inIdx  := frame * FChannelsIn + chIn;
            w := FWeightsS16[chIn * FChannelsOut + chOut];
            s := Integer(pOutS16[outIdx]) +
                 ((Integer(pInS16[inIdx]) * w) shr MA_CHANNEL_CONVERTER_FIXED_POINT_SHIFT);
            pOutS16[outIdx] := SmallInt(Max(-32768, Min(32767, s)));
          end;
    end;
    ma_format_s24:
    begin
      pOutS24 := PByte(aOut);
      pInS24 := PByte(aIn);
      FillChar(pOutS24^, aFrames * FChannelsOut * 3, 0);
      for frame := 0 to aFrames - 1 do
        for chIn := 0 to FChannelsIn - 1 do
          for chOut := 0 to FChannelsOut - 1 do
          begin
            outIdx := (frame * FChannelsOut + chOut) * 3;
            inIdx  := (frame * FChannelsIn + chIn) * 3;
            w := FWeightsS16[chIn * FChannelsOut + chOut];
            s64 := ReadS24(pOutS24 + outIdx) +
                   ((Int64(ReadS24(pInS24 + inIdx)) * w) shr MA_CHANNEL_CONVERTER_FIXED_POINT_SHIFT);
            s64 := Max(-8388608, Min(8388607, s64));
            WriteS24(pOutS24 + outIdx, s64);
          end;
    end;
    ma_format_s32:
    begin
      pOutS32 := PInteger(aOut);
      pInS32 := PInteger(aIn);
      FillChar(pOutS32^, aFrames * FChannelsOut * SizeOf(Integer), 0);
      for frame := 0 to aFrames - 1 do
        for chIn := 0 to FChannelsIn - 1 do
          for chOut := 0 to FChannelsOut - 1 do
          begin
            outIdx := frame * FChannelsOut + chOut;
            inIdx  := frame * FChannelsIn + chIn;
            w := FWeightsS16[chIn * FChannelsOut + chOut];
            s64 := Int64(pOutS32[outIdx]) +
                   ((Int64(pInS32[inIdx]) * w) shr MA_CHANNEL_CONVERTER_FIXED_POINT_SHIFT);
            pOutS32[outIdx] := Integer(Max(-2147483648, Min(2147483647, s64)));
          end;
    end;
    ma_format_f32:
    begin
      pOutF32 := PSingle(aOut);
      pInF32 := PSingle(aIn);
      FillChar(pOutF32^, aFrames * FChannelsOut * SizeOf(Single), 0);
      for frame := 0 to aFrames - 1 do
        for chIn := 0 to FChannelsIn - 1 do
          for chOut := 0 to FChannelsOut - 1 do
            pOutF32[frame * FChannelsOut + chOut] :=
              pOutF32[frame * FChannelsOut + chOut] +
              pInF32[frame * FChannelsIn + chIn] * FWeightsF32[chIn * FChannelsOut + chOut];
    end;
  else
    Exit(MA_INVALID_OPERATION);
  end;
  Result := MA_SUCCESS;
end;

function TmaChannelConverter.ProcessPcmFrames (aOut, aIn: Pointer;
  aFrameCount: ma_uint64): ma_result;
begin
  if aOut = nil then
    Exit(MA_INVALID_ARGS);

  if aIn = nil then
  begin
    FillChar(aOut^, aFrameCount * ma_get_bytes_per_frame(FFormat, FChannelsOut), 0);
    Exit(MA_SUCCESS);
  end;

  case FPath of
    ma_channel_conversion_path_passthrough: Result := ProcessPassthrough(aOut, aIn, aFrameCount);
    ma_channel_conversion_path_mono_out:    Result := ProcessMonoOut(aOut, aIn, aFrameCount);
    ma_channel_conversion_path_mono_in:     Result := ProcessMonoIn(aOut, aIn, aFrameCount);
    ma_channel_conversion_path_shuffle:     Result := ProcessShuffle(aOut, aIn, aFrameCount);
  else
    Result := ProcessWeights(aOut, aIn, aFrameCount);
  end;
end;

end.
