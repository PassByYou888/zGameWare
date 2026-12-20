{ **************************************************************************** }
{ * Z.MiniAudio.Types                                                        * }
{ * ------------------------------------------------------------------------ * }
{ * Public type and constant definitions of the Z.MiniAudio library.         * }
{ *                                                                          * }
{ * This unit is a Pascal translation of the public API surface of           * }
{ * miniaudio 0.11.26 (https://github.com/mackron/miniaudio, MIT / public    * }
{ * domain). The translation keeps the original naming so that existing      * }
{ * miniaudio knowledge transfers directly, but replaces C idioms with       * }
{ * Pascal ones:                                                             * }
{ *   - enums are plain Integer aliases with MA_* constants (no enum-size or * }
{ *     compiler-specific enum arithmetic problems);                         * }
{ *   - ma_bool32 maps to Boolean (internal structs never cross a C ABI);    * }
{ *   - strings that miniaudio exposes as char* are UTF-8 and are stored in  * }
{ *     fixed-size buffers (ma_name256) so records stay POD and allocator    * }
{ *     free.                                                                * }
{ *                                                                          * }
{ * This unit must not depend on any other Z.MiniAudio unit so that it can be* }
{ * used by backends and by user code without pulling the whole library in.  * }
{ **************************************************************************** }

unit GW.MiniAudio.Types;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils;

type
  { ---------------------------------------------------------------------- }
  { Base integer types (exact width, matching miniaudio)                    }
  { ---------------------------------------------------------------------- }
  ma_uint8  = Byte;
  ma_int8   = ShortInt;
  ma_uint16 = Word;
  ma_int16  = SmallInt;
  ma_uint32 = Cardinal;
  ma_int32  = Integer;
  ma_uint64 = UInt64;
  ma_int64  = Int64;
  ma_bool8  = Byte;
  ma_bool32 = Boolean;   { see unit header: internal only, no C ABI crossing }
  ma_handle = Pointer;
  ma_ptr    = Pointer;

  { miniaudio's fixed-size UTF-8 name buffer. }
  ma_name256 = array [0 .. 255] of AnsiChar;

  { ---------------------------------------------------------------------- }
  { Results                                                                 }
  { ---------------------------------------------------------------------- }
  ma_result = Integer;

const
  { Values are taken verbatim from the ma_result enum of miniaudio 0.11.26.
    They are part of the public contract (logs, marshalling, comparisons), so
    they must not be renumbered. }
  MA_SUCCESS                        =    0;
  MA_ERROR                          =   -1;   { Generic error. }
  MA_INVALID_ARGS                   =   -2;
  MA_INVALID_OPERATION              =   -3;
  MA_OUT_OF_MEMORY                  =   -4;
  MA_OUT_OF_RANGE                   =   -5;
  MA_ACCESS_DENIED                  =   -6;
  MA_DOES_NOT_EXIST                 =   -7;
  MA_ALREADY_EXISTS                 =   -8;
  MA_TOO_MANY_OPEN_FILES            =   -9;
  MA_INVALID_FILE                   =  -10;
  MA_TOO_BIG                        =  -11;
  MA_PATH_TOO_LONG                  =  -12;
  MA_NAME_TOO_LONG                  =  -13;
  MA_NOT_DIRECTORY                  =  -14;
  MA_IS_DIRECTORY                   =  -15;
  MA_DIRECTORY_NOT_EMPTY            =  -16;
  MA_AT_END                         =  -17;
  MA_NO_SPACE                       =  -18;
  MA_BUSY                           =  -19;
  MA_IO_ERROR                       =  -20;
  MA_INTERRUPT                      =  -21;
  MA_UNAVAILABLE                    =  -22;
  MA_ALREADY_IN_USE                 =  -23;
  MA_BAD_ADDRESS                    =  -24;
  MA_BAD_SEEK                       =  -25;
  MA_BAD_PIPE                       =  -26;
  MA_DEADLOCK                       =  -27;
  MA_TOO_MANY_LINKS                 =  -28;
  MA_NOT_IMPLEMENTED                =  -29;
  MA_NO_MESSAGE                     =  -30;
  MA_BAD_MESSAGE                    =  -31;
  MA_NO_DATA_AVAILABLE              =  -32;
  MA_INVALID_DATA                   =  -33;
  MA_TIMEOUT                        =  -34;
  MA_NO_NETWORK                     =  -35;
  MA_NOT_UNIQUE                     =  -36;
  MA_NOT_SOCKET                     =  -37;
  MA_NO_ADDRESS                     =  -38;
  MA_BAD_PROTOCOL                   =  -39;
  MA_PROTOCOL_UNAVAILABLE           =  -40;
  MA_PROTOCOL_NOT_SUPPORTED         =  -41;
  MA_PROTOCOL_FAMILY_NOT_SUPPORTED  =  -42;
  MA_ADDRESS_FAMILY_NOT_SUPPORTED   =  -43;
  MA_SOCKET_NOT_SUPPORTED           =  -44;
  MA_CONNECTION_RESET               =  -45;
  MA_ALREADY_CONNECTED              =  -46;
  MA_NOT_CONNECTED                  =  -47;
  MA_CONNECTION_REFUSED             =  -48;
  MA_NO_HOST                        =  -49;
  MA_IN_PROGRESS                    =  -50;
  MA_CANCELLED                      =  -51;
  MA_MEMORY_ALREADY_MAPPED          =  -52;
  MA_CRC_MISMATCH                   = -100;
  MA_FORMAT_NOT_SUPPORTED           = -200;
  MA_DEVICE_TYPE_NOT_SUPPORTED      = -201;
  MA_SHARE_MODE_NOT_SUPPORTED       = -202;
  MA_NO_BACKEND                     = -203;
  MA_NO_DEVICE                      = -204;
  MA_API_NOT_FOUND                  = -205;
  MA_INVALID_DEVICE_CONFIG          = -206;
  MA_LOOP                           = -207;
  MA_BACKEND_NOT_ENABLED            = -208;
  MA_DEVICE_NOT_INITIALIZED         = -300;
  MA_DEVICE_ALREADY_INITIALIZED     = -301;
  MA_DEVICE_NOT_STARTED             = -302;
  MA_DEVICE_NOT_STOPPED             = -303;
  MA_FAILED_TO_INIT_BACKEND         = -400;
  MA_FAILED_TO_OPEN_BACKEND_DEVICE  = -401;
  MA_FAILED_TO_START_BACKEND_DEVICE = -402;
  MA_FAILED_TO_STOP_BACKEND_DEVICE  = -403;

type
  { ---------------------------------------------------------------------- }
  { Formats                                                                 }
  { ---------------------------------------------------------------------- }
  ma_format = Integer;
const
  ma_format_unknown = 0;
  ma_format_u8      = 1;
  ma_format_s16     = 2;
  ma_format_s24     = 3;   { 3 bytes per sample, little endian }
  ma_format_s32     = 4;
  ma_format_f32     = 5;
  ma_format_count   = 6;

type
  { ---------------------------------------------------------------------- }
  { Device types and state                                                  }
  { ---------------------------------------------------------------------- }
  ma_device_type = Integer;
const
  ma_device_type_playback = 1;
  ma_device_type_capture  = 2;
  ma_device_type_duplex   = 3;   { playback | capture }
  ma_device_type_loopback = 4;

type
  ma_share_mode = Integer;
const
  ma_share_mode_shared    = 0;
  ma_share_mode_exclusive = 1;

type
  ma_device_state = Integer;
const
  ma_device_state_uninitialized = 0;
  ma_device_state_stopped       = 1;
  ma_device_state_started       = 2;
  ma_device_state_starting      = 3;
  ma_device_state_stopping      = 4;

type
  { ---------------------------------------------------------------------- }
  { Channel positions                                                       }
  { The numeric values must stay stable: they are written into files and    }
  { compared across modules.                                                }
  { ---------------------------------------------------------------------- }
  ma_channel = Integer;
const
  MA_MAX_CHANNELS = 254;

  ma_channel_none               = 0;
  ma_channel_mono               = 1;
  ma_channel_front_left         = 2;
  ma_channel_front_right        = 3;
  ma_channel_front_center       = 4;
  ma_channel_lfe                = 5;
  ma_channel_back_left          = 6;
  ma_channel_back_right         = 7;
  ma_channel_front_left_center  = 8;
  ma_channel_front_right_center = 9;
  ma_channel_back_center        = 10;
  ma_channel_side_left          = 11;
  ma_channel_side_right         = 12;
  ma_channel_top_center         = 13;
  ma_channel_top_front_left     = 14;
  ma_channel_top_front_center   = 15;
  ma_channel_top_front_right    = 16;
  ma_channel_top_back_left      = 17;
  ma_channel_top_back_center    = 18;
  ma_channel_top_back_right     = 19;
  ma_channel_aux0               = 20;
  ma_channel_aux1               = 21;
  ma_channel_aux2               = 22;
  ma_channel_aux3               = 23;
  ma_channel_aux4               = 24;
  ma_channel_aux5               = 25;
  ma_channel_aux6               = 26;
  ma_channel_aux7               = 27;
  ma_channel_aux8               = 28;
  ma_channel_aux9               = 29;
  ma_channel_aux10              = 30;
  ma_channel_aux11              = 31;
  ma_channel_aux12              = 32;
  ma_channel_aux13              = 33;
  ma_channel_aux14              = 34;
  ma_channel_aux15              = 35;
  ma_channel_aux16              = 36;
  ma_channel_aux17              = 37;
  ma_channel_aux18              = 38;
  ma_channel_aux19              = 39;
  ma_channel_aux20              = 40;
  ma_channel_aux21              = 41;
  ma_channel_aux22              = 42;
  ma_channel_aux23              = 43;
  ma_channel_aux24              = 44;
  ma_channel_aux25              = 45;
  ma_channel_aux26              = 46;
  ma_channel_aux27              = 47;
  ma_channel_aux28              = 48;
  ma_channel_aux29              = 49;
  ma_channel_aux30              = 50;
  ma_channel_aux31              = 51;
  ma_channel_position_count     = 52;

type
  { ---------------------------------------------------------------------- }
  { Channel mixing / dithering / resampling                                 }
  { ---------------------------------------------------------------------- }
  ma_channel_mix_mode = Integer;
const
  ma_channel_mix_mode_rectangular   = 0;  { Drop or average channels. }
  ma_channel_mix_mode_simple        = 1;  { Standard speaker layout down/up-mix. }
  ma_channel_mix_mode_custom_weights = 2; { User supplied weights. }

type
  ma_dither_mode = Integer;
const
  ma_dither_mode_none     = 0;
  ma_dither_mode_rectangle = 1;
  ma_dither_mode_triangle = 2;

type
  ma_resample_algorithm = Integer;
const
  ma_resample_algorithm_linear = 0;
  ma_resample_algorithm_speex  = 1;   { Not ported; returns MA_NOT_IMPLEMENTED. }
  ma_resample_algorithm_custom = 2;

type
  ma_performance_profile = Integer;
const
  ma_performance_profile_low_latency   = 0;
  ma_performance_profile_conservative  = 1;

type
  ma_seek_origin = Integer;
const
  ma_seek_origin_start   = 0;
  ma_seek_origin_current = 1;
  ma_seek_origin_end     = 2;

type
  { ---------------------------------------------------------------------- }
  { Backends. The order matches miniaudio so configs stay compatible.       }
  { ---------------------------------------------------------------------- }
  ma_backend = Integer;
const
  ma_backend_wasapi     = 0;
  ma_backend_dsound     = 1;
  ma_backend_winmm      = 2;
  ma_backend_coreaudio  = 3;
  ma_backend_sndio      = 4;
  ma_backend_audio4     = 5;
  ma_backend_oss        = 6;
  ma_backend_pulseaudio = 7;
  ma_backend_alsa       = 8;
  ma_backend_jack       = 9;
  ma_backend_aaudio     = 10;
  ma_backend_opensl     = 11;
  ma_backend_webaudio   = 12;
  ma_backend_null       = 13;
  ma_backend_count      = 14;

type
  { ---------------------------------------------------------------------- }
  { File / stream encodings                                                 }
  { ---------------------------------------------------------------------- }
  ma_encoding_format = Integer;
const
  ma_encoding_format_unknown = 0;
  ma_encoding_format_wav     = 1;
  ma_encoding_format_flac    = 2;
  ma_encoding_format_mp3     = 3;
  ma_encoding_format_vorbis  = 4;
  ma_encoding_format_aac     = 5;
  ma_encoding_format_opus    = 6;

type
  ma_stream_format = Integer;
const
  ma_stream_format_pcm = 0;

{ ---------------------------------------------------------------------- }
{ Utility constants                                                       }
{ ---------------------------------------------------------------------- }
const
  MA_TRUE  = True;
  MA_FALSE = False;

  { Device id data blob size. CoreAudio UIDs are 256 bytes; other backends
    only use a prefix, so a single 256 byte blob keeps the record POD. }
  MA_DEVICE_ID_SIZE = 256;

type
  { ---------------------------------------------------------------------- }
  { Device identifier                                                       }
  { A backend tagged, fixed-size blob. Backends that use a string (ALSA     }
  { PCM name, CoreAudio UID) store it as UTF-8, zero terminated.            }
  { ---------------------------------------------------------------------- }
  ma_device_id = record
    Backend: ma_backend;
    case Integer of
      0: (Blob: array [0 .. MA_DEVICE_ID_SIZE - 1] of ma_uint8);
      1: (u32: ma_uint32);
      2: (i32: ma_int32);
  end;

  { ---------------------------------------------------------------------- }
  { Logging                                                                 }
  { ---------------------------------------------------------------------- }
  TmaLogCallback = procedure (aUserData: Pointer; aLevel: ma_uint32; const aMessage: PAnsiChar) of object;
  TmaLogProc    = procedure (aUserData: Pointer; aLevel: ma_uint32; const aMessage: PAnsiChar);

  ma_log_level = Integer;
const
  ma_log_level_error   = 1;
  ma_log_level_warning = 2;
  ma_log_level_info    = 3;
  ma_log_level_verbose = 4;

type
  { ---------------------------------------------------------------------- }
  { Allocation callbacks. When all function pointers are nil the RTL        }
  { allocator (GetMem / FreeMem / ReallocMem) is used.                      }
  { ---------------------------------------------------------------------- }
  TmaMallocProc  = function (aSizeInBytes: NativeUInt): Pointer;
  TmaReallocProc = function (aPtr: Pointer; aSizeInBytes: NativeUInt): Pointer;
  TmaFreeProc    = procedure (aPtr: Pointer);

  ma_allocation_callbacks = record
    pUserData: Pointer;
    onMalloc: TmaMallocProc;
    onRealloc: TmaReallocProc;
    onFree: TmaFreeProc;
  end;

  { ---------------------------------------------------------------------- }
  { Device descriptor / info                                                }
  { ---------------------------------------------------------------------- }
  ma_device_info = record
    Id: ma_device_id;
    Name: ma_name256;                    { UTF-8 }
    IsDefault: ma_bool32;
    NativeFormat: ma_format;             { Preferred native format of the endpoint. }
    NativeChannels: ma_uint32;
    NativeSampleRate: ma_uint32;
    ChannelMap: array [0 .. MA_MAX_CHANNELS - 1] of ma_channel;
  end;

  ma_device_info_array = array of ma_device_info;

  { ---------------------------------------------------------------------- }
  { Per-direction device configuration                                      }
  { ---------------------------------------------------------------------- }
  ma_device_sub_config = record
    Format: ma_format;                   { ma_format_unknown = native / automatic }
    Channels: ma_uint32;                 { 0 = native / automatic }
    ChannelMap: array [0 .. MA_MAX_CHANNELS - 1] of ma_channel;
    ShareMode: ma_share_mode;
    DeviceId: ma_device_id;
  end;

  { ---------------------------------------------------------------------- }
  { Backend specific options                                                }
  { Only the options that the ported backends actually honour are present.   }
  { ---------------------------------------------------------------------- }
  ma_wasapi_config = record
    Usage: ma_uint32;                    { 0 = auto }
    NoAutoConvertSRC: ma_bool32;
    NoDefaultQualitySRC: ma_bool32;
    NoAutoStreamRouting: ma_bool32;
    NoHardwareOffloading: ma_bool32;
  end;

  ma_alsa_config = record
    NoMMap: ma_bool32;
    NoAutoFormat: ma_bool32;
    NoAutoChannels: ma_bool32;
    NoAutoResample: ma_bool32;
  end;

  ma_coreaudio_config = record
    NoAudioSessionDeactivate: ma_bool32;
  end;

  ma_aaudio_config = record
    Usage: ma_uint32;
    ContentType: ma_uint32;
    InputPreset: ma_uint32;
    AllowedCapturePolicy: ma_uint32;
  end;

  ma_opensl_config = record
    StreamType: ma_uint32;
    RecordingPreset: ma_uint32;
  end;

  { ---------------------------------------------------------------------- }
  { Device callbacks                                                        }
  { The callback receives the user data pointer from the config. Use the     }
  { device object (TmaDevice) only for control operations, never for        }
  { blocking work inside the audio callback.                                }
  { ---------------------------------------------------------------------- }
  TmaDeviceDataCallback         = procedure (aUserData: Pointer; aOutput, aInput: Pointer; aFrameCount: ma_uint32) of object;
  TmaDeviceDataProc             = procedure (aUserData: Pointer; aOutput, aInput: Pointer; aFrameCount: ma_uint32);
  TmaDeviceNotificationCallback = procedure (aUserData: Pointer; aNotification: ma_uint32) of object;
  TmaDeviceStopCallback         = procedure (aUserData: Pointer) of object;

  ma_device_notification_type = Integer;
const
  ma_device_notification_type_started          = 0;
  ma_device_notification_type_stopped          = 1;
  ma_device_notification_type_rerouted         = 2;
  ma_device_notification_type_interruption_began = 3;
  ma_device_notification_type_interruption_ended = 4;

type
  { ---------------------------------------------------------------------- }
  { Device configuration                                                    }
  { ---------------------------------------------------------------------- }
  ma_device_config = record
    DeviceType: ma_device_type;

    SampleRate: ma_uint32;               { 0 = native }
    PeriodSizeInFrames: ma_uint32;       { 0 = derive from milliseconds }
    PeriodSizeInMilliseconds: ma_uint32; { 0 = backend default }
    Periods: ma_uint32;                  { 0 = default (2) }
    PerformanceProfile: ma_performance_profile;

    NoPreSilence: ma_bool32;
    NoClip: ma_bool32;
    NoDisableDenormals: ma_bool32;
    NoFixedSizedCallback: ma_bool32;

    DataCallback: TmaDeviceDataCallback;
    DataProc: TmaDeviceDataProc;
    NotificationCallback: TmaDeviceNotificationCallback;
    StopCallback: TmaDeviceStopCallback;
    UserData: Pointer;

    Playback: ma_device_sub_config;
    Capture: ma_device_sub_config;

    Wasapi: ma_wasapi_config;
    Alsa: ma_alsa_config;
    CoreAudio: ma_coreaudio_config;
    AAudio: ma_aaudio_config;
    OpenSL: ma_opensl_config;
  end;

  { ---------------------------------------------------------------------- }
  { Context configuration                                                   }
  { ---------------------------------------------------------------------- }
  ma_context_config = record
    LogLevel: ma_uint32;
    LogCallback: TmaLogCallback;
    LogProc: TmaLogProc;
    LogUserData: Pointer;
    ThreadPriority: Integer;             { 0 = default }
    AllocationCallbacks: ma_allocation_callbacks;
    { ma_backend_count selects the automatic preference list. Any other value
      pins the context to that backend, which is what the tests use to force
      the Null backend on machines without a sound card. }
    Backend: ma_backend;
  end;

  { ---------------------------------------------------------------------- }
  { Data converter configuration                                            }
  { ---------------------------------------------------------------------- }
  ma_data_converter_config = record
    FormatIn: ma_format;
    FormatOut: ma_format;
    ChannelsIn: ma_uint32;
    ChannelsOut: ma_uint32;
    ChannelMapIn: array [0 .. MA_MAX_CHANNELS - 1] of ma_channel;
    ChannelMapOut: array [0 .. MA_MAX_CHANNELS - 1] of ma_channel;
    SampleRateIn: ma_uint32;
    SampleRateOut: ma_uint32;
    DitherMode: ma_dither_mode;
    ChannelMixMode: ma_channel_mix_mode;
    ResampleAlgorithm: ma_resample_algorithm;
    AllowDynamicSampleRate: ma_bool32;
  end;

  { ---------------------------------------------------------------------- }
  { Decoder / encoder configuration                                         }
  { ---------------------------------------------------------------------- }
  ma_decoder_config = record
    Format: ma_format;                   { Desired output format; unknown = f32 }
    Channels: ma_uint32;                 { Desired output channels; 0 = native }
    SampleRate: ma_uint32;               { Desired output rate; 0 = native }
    ChannelMapOut: array [0 .. MA_MAX_CHANNELS - 1] of ma_channel;
    DitherMode: ma_dither_mode;
    ChannelMixMode: ma_channel_mix_mode;
    ResampleAlgorithm: ma_resample_algorithm;
    AllocationCallbacks: ma_allocation_callbacks;
  end;

  ma_encoder_config = record
    EncodingFormat: ma_encoding_format;
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    AllocationCallbacks: ma_allocation_callbacks;
    { Codec tuning shared by the AAC/FLAC/MP3/Opus encoders. Zero selects
      the codec default unless documented otherwise. }
    BitrateKbps: ma_uint32;       { AAC/MP3/Opus, default 128 }
    BitsPerSample: ma_uint32;     { FLAC output depth, default 16 }
    CompressionLevel: Integer;    { FLAC 0..8, default 5 }
    BlockSize: ma_uint32;         { FLAC block size, 0 = 4096 }
    FrameSamples: ma_uint32;      { Opus frame size, default 960 (20 ms) }
    OpusBandwidth: Integer;       { Z.Opus bandwidth constant, default 1105 }
    OpusPreSkip: ma_uint32;       { Ogg Opus pre-skip, default 120 }
    WriteVorbisComment: ma_bool32; { FLAC metadata flag, default false }
  end;

  { Shared dynamic-array helpers used by MiniAudio codec facades. }
  TmaSingleArray = array of Single;
  TmaInt32Array = array of Int32;
  TmaInt64Array = array of Int64;
  TmaBytesArray = array of TBytes;

{ ---------------------------------------------------------------------- }
{ Small helpers shared by every unit.                                     }
{ ---------------------------------------------------------------------- }

{ Zeroes a block of memory; tolerates nil. }
procedure ma_zero_memory (aDst: Pointer; aSizeInBytes: NativeUInt);
{ Copies memory; tolerates nil and overlapping-free contract like Move. }
procedure ma_copy_memory (aDst, aSrc: Pointer; aSizeInBytes: NativeUInt);
{ UTF-8 helpers. }
function ma_utf8_to_string (const aValue: PAnsiChar): string;
function ma_utf8_to_string_len (const aValue: PAnsiChar; aLen: NativeUInt): string;
procedure ma_string_to_utf8 (const aValue: string; aDst: PAnsiChar; aDstSizeInBytes: NativeUInt);
{ Device id helpers. }
function ma_device_id_equal (const a, b: ma_device_id): Boolean;
procedure ma_device_id_clear (var aId: ma_device_id);
{ Returns an allocation callback set that selects the RTL allocator. }
function ma_allocation_callbacks_init: ma_allocation_callbacks;
function ma_device_info_name (const aInfo: ma_device_info): string;
{ Format helpers. }
function ma_get_bytes_per_sample (aFormat: ma_format): ma_uint32;
function ma_get_bytes_per_frame (aFormat: ma_format; aChannels: ma_uint32): ma_uint32;
function ma_format_name (aFormat: ma_format): string;
function ma_get_format_name (aFormat: ma_format): PAnsiChar;
{ Upstream wording for a result code (ma_result_description). }
function ma_result_description (aResult: ma_result): PAnsiChar;
{ Returns a sample rate/period conversion, rounding up. }
function ma_calculate_frame_count_limits (aSampleRate: ma_uint32; aPeriodSizeInMilliseconds: ma_uint32; aPeriods: ma_uint32; out aPeriodSizeInFrames: ma_uint32): ma_result;

implementation

uses
  Math;

procedure ma_zero_memory (aDst: Pointer; aSizeInBytes: NativeUInt);
begin
  if (aDst <> nil) and (aSizeInBytes > 0) then
    FillChar(aDst^, aSizeInBytes, 0);
end;

procedure ma_copy_memory (aDst, aSrc: Pointer; aSizeInBytes: NativeUInt);
begin
  if (aDst <> nil) and (aSrc <> nil) and (aSizeInBytes > 0) then
    Move(aSrc^, aDst^, aSizeInBytes);
end;

function ma_utf8_to_string (const aValue: PAnsiChar): string;
begin
  if aValue = nil then
    Exit('');
  Result := string(UTF8ToString(aValue));
end;

function ma_utf8_to_string_len (const aValue: PAnsiChar; aLen: NativeUInt): string;
var
  tmp: UTF8String;
begin
  if (aValue = nil) or (aLen = 0) then
    Exit('');
  SetLength(tmp, aLen);
  Move(aValue^, tmp[1], aLen);
  Result := string(UTF8ToString(tmp));
end;

procedure ma_string_to_utf8 (const aValue: string; aDst: PAnsiChar; aDstSizeInBytes: NativeUInt);
var
  u: UTF8String;
  n: NativeUInt;
begin
  if (aDst = nil) or (aDstSizeInBytes = 0) then
    Exit;
  FillChar(aDst^, aDstSizeInBytes, 0);
  u := UTF8String(aValue);
  n := Length(u);
  if n > aDstSizeInBytes - 1 then
    n := aDstSizeInBytes - 1;
  if n > 0 then
    Move(u[1], aDst^, n);
end;

function ma_device_id_equal (const a, b: ma_device_id): Boolean;
begin
  Result := (a.Backend = b.Backend) and CompareMem(@a.Blob[0], @b.Blob[0], MA_DEVICE_ID_SIZE);
end;

procedure ma_device_id_clear (var aId: ma_device_id);
begin
  FillChar(aId, SizeOf(aId), 0);
end;

function ma_allocation_callbacks_init: ma_allocation_callbacks;
begin
  FillChar(Result, SizeOf(Result), 0);
end;

function ma_device_info_name (const aInfo: ma_device_info): string;
begin
  Result := ma_utf8_to_string(@aInfo.Name[0]);
end;

function ma_get_bytes_per_sample (aFormat: ma_format): ma_uint32;
begin
  case aFormat of
    ma_format_u8:  Result := 1;
    ma_format_s16: Result := 2;
    ma_format_s24: Result := 3;
    ma_format_s32: Result := 4;
    ma_format_f32: Result := 4;
  else
    Result := 0;
  end;
end;

function ma_get_bytes_per_frame (aFormat: ma_format; aChannels: ma_uint32): ma_uint32;
begin
  Result := ma_get_bytes_per_sample(aFormat) * aChannels;
end;

function ma_format_name (aFormat: ma_format): string;
begin
  case aFormat of
    ma_format_u8:  Result := 'u8';
    ma_format_s16: Result := 's16';
    ma_format_s24: Result := 's24';
    ma_format_s32: Result := 's32';
    ma_format_f32: Result := 'f32';
  else
    Result := 'unknown';
  end;
end;

function ma_get_format_name (aFormat: ma_format): PAnsiChar;
begin
  case aFormat of
    ma_format_u8:  Result := 'u8';
    ma_format_s16: Result := 's16';
    ma_format_s24: Result := 's24';
    ma_format_s32: Result := 's32';
    ma_format_f32: Result := 'f32';
  else
    Result := 'unknown';
  end;
end;

function ma_calculate_frame_count_limits (aSampleRate: ma_uint32; aPeriodSizeInMilliseconds: ma_uint32;
  aPeriods: ma_uint32; out aPeriodSizeInFrames: ma_uint32): ma_result;
var
  periodSize: ma_uint64;
begin
  if aSampleRate = 0 then
    Exit(MA_INVALID_ARGS);

  if aPeriodSizeInMilliseconds = 0 then
  begin
    aPeriodSizeInFrames := 0;
    Exit(MA_SUCCESS);
  end;

  periodSize := (ma_uint64(aSampleRate) * ma_uint64(aPeriodSizeInMilliseconds)) div 1000;
  if periodSize = 0 then
    periodSize := 1;
  if periodSize > High(ma_uint32) then
    Exit(MA_TOO_BIG);

  { Round up to a whole number of periods so the ring buffer never truncates. }
  if aPeriods > 1 then
  begin
    if (periodSize mod aPeriods) <> 0 then
      periodSize := periodSize + (aPeriods - (periodSize mod aPeriods));
  end;

  aPeriodSizeInFrames := ma_uint32(periodSize);
  Result := MA_SUCCESS;
end;

function ma_result_description (aResult: ma_result): PAnsiChar;
begin
  { Strings are the ones from miniaudio.h so log output matches upstream. }
  case aResult of
    MA_SUCCESS: Result := 'No error';
    MA_ERROR: Result := 'Unknown error';
    MA_INVALID_ARGS: Result := 'Invalid argument';
    MA_INVALID_OPERATION: Result := 'Invalid operation';
    MA_OUT_OF_MEMORY: Result := 'Out of memory';
    MA_OUT_OF_RANGE: Result := 'Out of range';
    MA_ACCESS_DENIED: Result := 'Permission denied';
    MA_DOES_NOT_EXIST: Result := 'Resource does not exist';
    MA_ALREADY_EXISTS: Result := 'Resource already exists';
    MA_TOO_MANY_OPEN_FILES: Result := 'Too many open files';
    MA_INVALID_FILE: Result := 'Invalid file';
    MA_TOO_BIG: Result := 'Too large';
    MA_PATH_TOO_LONG: Result := 'Path too long';
    MA_NAME_TOO_LONG: Result := 'Name too long';
    MA_NOT_DIRECTORY: Result := 'Not a directory';
    MA_IS_DIRECTORY: Result := 'Is a directory';
    MA_DIRECTORY_NOT_EMPTY: Result := 'Directory not empty';
    MA_AT_END: Result := 'At end';
    MA_NO_SPACE: Result := 'No space available';
    MA_BUSY: Result := 'Device or resource busy';
    MA_IO_ERROR: Result := 'Input/output error';
    MA_INTERRUPT: Result := 'Interrupted';
    MA_UNAVAILABLE: Result := 'Resource unavailable';
    MA_ALREADY_IN_USE: Result := 'Resource already in use';
    MA_BAD_ADDRESS: Result := 'Bad address';
    MA_BAD_SEEK: Result := 'Illegal seek';
    MA_BAD_PIPE: Result := 'Broken pipe';
    MA_DEADLOCK: Result := 'Deadlock';
    MA_TOO_MANY_LINKS: Result := 'Too many links';
    MA_NOT_IMPLEMENTED: Result := 'Not implemented';
    MA_NO_MESSAGE: Result := 'No message of desired type';
    MA_BAD_MESSAGE: Result := 'Invalid message';
    MA_NO_DATA_AVAILABLE: Result := 'No data available';
    MA_INVALID_DATA: Result := 'Invalid data';
    MA_TIMEOUT: Result := 'Timeout';
    MA_NO_NETWORK: Result := 'Network unavailable';
    MA_NOT_UNIQUE: Result := 'Not unique';
    MA_NOT_SOCKET: Result := 'Socket operation on non-socket';
    MA_NO_ADDRESS: Result := 'Destination address required';
    MA_BAD_PROTOCOL: Result := 'Protocol wrong type for socket';
    MA_PROTOCOL_UNAVAILABLE: Result := 'Protocol not available';
    MA_PROTOCOL_NOT_SUPPORTED: Result := 'Protocol not supported';
    MA_PROTOCOL_FAMILY_NOT_SUPPORTED: Result := 'Protocol family not supported';
    MA_ADDRESS_FAMILY_NOT_SUPPORTED: Result := 'Address family not supported';
    MA_SOCKET_NOT_SUPPORTED: Result := 'Socket type not supported';
    MA_CONNECTION_RESET: Result := 'Connection reset';
    MA_ALREADY_CONNECTED: Result := 'Already connected';
    MA_NOT_CONNECTED: Result := 'Not connected';
    MA_CONNECTION_REFUSED: Result := 'Connection refused';
    MA_NO_HOST: Result := 'No host';
    MA_IN_PROGRESS: Result := 'Operation in progress';
    MA_CANCELLED: Result := 'Operation cancelled';
    MA_MEMORY_ALREADY_MAPPED: Result := 'Memory already mapped';
    MA_FORMAT_NOT_SUPPORTED: Result := 'Format not supported';
    MA_DEVICE_TYPE_NOT_SUPPORTED: Result := 'Device type not supported';
    MA_SHARE_MODE_NOT_SUPPORTED: Result := 'Share mode not supported';
    MA_NO_BACKEND: Result := 'No backend';
    MA_NO_DEVICE: Result := 'No device';
    MA_API_NOT_FOUND: Result := 'API not found';
    MA_INVALID_DEVICE_CONFIG: Result := 'Invalid device config';
    MA_DEVICE_NOT_INITIALIZED: Result := 'Device not initialized';
    MA_DEVICE_NOT_STARTED: Result := 'Device not started';
    MA_FAILED_TO_INIT_BACKEND: Result := 'Failed to initialize backend';
    MA_FAILED_TO_OPEN_BACKEND_DEVICE: Result := 'Failed to open backend device';
    MA_FAILED_TO_START_BACKEND_DEVICE: Result := 'Failed to start backend device';
    MA_FAILED_TO_STOP_BACKEND_DEVICE: Result := 'Failed to stop backend device';
  else
    Result := 'Unknown error';
  end;
end;
end.
