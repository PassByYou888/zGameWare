{ **************************************************************************** }
{ * Z.MiniAudio.Backend.AAudio                                               * }
{ * ------------------------------------------------------------------------ * }
{ * Android backend on top of AAudio (libaaudio.so, Android 8.0 / API 26+).  * }
{ *                                                                          * }
{ * AAudio pushes and pulls data on its own realtime thread: the builder's   * }
{ * data callback receives the playback buffer to fill, or the capture       * }
{ * buffer to consume. The backend converts nothing: it asks for s16 or f32  * }
{ * interleaved and the device layer adapts the application format.          * }
{ *                                                                          * }
{ * AAudio has no enumeration API, so - like miniaudio - the backend reports * }
{ * a single default endpoint per direction and only after it managed to     * }
{ * actually open a probe stream.                                            * }
{ *                                                                          * }
{ * Scope of verification: compiled for android (ARM32) and android64        * }
{ * (ARM64). No Android device was attached to this machine, so it has NOT   * }
{ * been run. Linking is static against libaaudio.so, which means the        * }
{ * application must declare a minimum SDK of 26.                            * }
{ **************************************************************************** }

unit GW.MiniAudio.Backend.AAudio;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

{$IFDEF ANDROID}

uses
  SysUtils,
  GW.MiniAudio.Types,
  GW.MiniAudio.DeviceIntf;

type
  TmaAAudioBackend = class (TmaDeviceBackend)
  private
    FHost: TmaDeviceHost;
    FStream: Pointer;
    FCapture: Boolean;
    FStarted: Boolean;
    FChannels: ma_uint32;
    FSampleRate: ma_uint32;
    FPeriodFrames: ma_uint32;
    FPeriods: ma_uint32;
    FDeviceId: ma_int32;
    procedure CloseStream;
    function ConfigureBuilder (aBuilder: Pointer; var aDescriptor: ma_backend_descriptor): ma_result;
    function OpenBasicStream (aCapture: Boolean; aShareExclusive: Boolean; out aStream: Pointer): ma_result;
  public
    constructor Create; override;
    destructor Destroy; override;

    function GetName: string; override;
    function GetBackendId: ma_backend; override;

    function InitDevice (aHost: TmaDeviceHost; var aDescriptor: ma_backend_descriptor): ma_result; override;
    procedure UninitDevice; override;

    function Start: ma_result; override;
    function Stop: ma_result; override;

    function Enumerate (aCapture: Boolean; var aInfos: ma_device_info_array): ma_result; override;
    function GetDefaultDeviceId (aCapture: Boolean; out aId: ma_device_id): ma_result; override;

    { Called from the AAudio realtime thread. }
    function DataCallback (aAudioData: Pointer; aFrameCount: ma_int32): ma_int32;
    procedure HandleStreamError (aError: ma_int32);
  end;

function ma_aaudio_backend_create: TmaDeviceBackend;

{$ENDIF}

implementation

{$IFDEF ANDROID}

uses
  GW.MiniAudio.Utils;

const
  { AAudio result and enum values, copied from AAudio.h. }
  AAUDIO_OK                        = 0;
  AAUDIO_ERROR_BASE                = -890;
  AAUDIO_ERROR_DISCONNECTED        = AAUDIO_ERROR_BASE - 1;
  AAUDIO_ERROR_DEAD_OBJECT         = AAUDIO_ERROR_BASE - 3;

  AAUDIO_DIRECTION_OUTPUT          = 0;
  AAUDIO_DIRECTION_INPUT           = 1;

  AAUDIO_SHARING_MODE_EXCLUSIVE    = 0;
  AAUDIO_SHARING_MODE_SHARED       = 1;

  AAUDIO_FORMAT_INVALID            = -1;
  AAUDIO_FORMAT_UNSPECIFIED        = 0;
  AAUDIO_FORMAT_PCM_I16            = 1;
  AAUDIO_FORMAT_PCM_FLOAT          = 2;

  AAUDIO_STREAM_STATE_UNINITIALIZED = 0;
  AAUDIO_STREAM_STATE_UNKNOWN      = 1;
  AAUDIO_STREAM_STATE_OPEN         = 2;
  AAUDIO_STREAM_STATE_STARTING     = 3;
  AAUDIO_STREAM_STATE_STARTED      = 4;
  AAUDIO_STREAM_STATE_PAUSING      = 5;
  AAUDIO_STREAM_STATE_PAUSED       = 6;
  AAUDIO_STREAM_STATE_FLUSHING     = 7;
  AAUDIO_STREAM_STATE_FLUSHED      = 8;
  AAUDIO_STREAM_STATE_STOPPING     = 9;
  AAUDIO_STREAM_STATE_STOPPED      = 10;
  AAUDIO_STREAM_STATE_CLOSING      = 11;
  AAUDIO_STREAM_STATE_CLOSED       = 12;
  AAUDIO_STREAM_STATE_DISCONNECTED = 13;

  AAUDIO_PERFORMANCE_MODE_NONE        = 10;
  AAUDIO_PERFORMANCE_MODE_POWER_SAVING = 11;
  AAUDIO_PERFORMANCE_MODE_LOW_LATENCY = 12;

  AAUDIO_USAGE_MEDIA               = 1;
  AAUDIO_USAGE_VOICE_COMMUNICATION = 2;

  AAUDIO_CONTENT_TYPE_SPEECH       = 1;
  AAUDIO_CONTENT_TYPE_MUSIC        = 2;

  AAUDIO_INPUT_PRESET_GENERIC      = 1;
  AAUDIO_INPUT_PRESET_VOICE_RECOGNITION = 6;

  AAUDIO_ALLOW_CAPTURE_BY_ALL      = 1;

  AAUDIO_CALLBACK_RESULT_CONTINUE  = 0;

  AAudioLib = 'libaaudio.so';

type
  TmaAAudioDataCallback     = function (aStream, aUserData, aAudioData: Pointer; aFrameCount: ma_int32): ma_int32; cdecl;
  TmaAAudioErrorCallback    = procedure (aStream, aUserData: Pointer; aError: ma_int32); cdecl;

{ --- AAudio entry points -------------------------------------------------- }
function AAudio_createStreamBuilder (out aBuilder: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudio_createStreamBuilder';
function AAudioStreamBuilder_delete (aBuilder: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStreamBuilder_delete';
procedure AAudioStreamBuilder_setDeviceId (aBuilder: Pointer; aDeviceId: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setDeviceId';
procedure AAudioStreamBuilder_setDirection (aBuilder: Pointer; aDirection: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setDirection';
procedure AAudioStreamBuilder_setSharingMode (aBuilder: Pointer; aMode: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setSharingMode';
procedure AAudioStreamBuilder_setFormat (aBuilder: Pointer; aFormat: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setFormat';
procedure AAudioStreamBuilder_setChannelCount (aBuilder: Pointer; aChannels: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setChannelCount';
procedure AAudioStreamBuilder_setSampleRate (aBuilder: Pointer; aRate: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setSampleRate';
procedure AAudioStreamBuilder_setBufferCapacityInFrames (aBuilder: Pointer; aFrames: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setBufferCapacityInFrames';
procedure AAudioStreamBuilder_setFramesPerDataCallback (aBuilder: Pointer; aFrames: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setFramesPerDataCallback';
procedure AAudioStreamBuilder_setDataCallback (aBuilder: Pointer; aCallback: TmaAAudioDataCallback; aUserData: Pointer); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setDataCallback';
procedure AAudioStreamBuilder_setErrorCallback (aBuilder: Pointer; aCallback: TmaAAudioErrorCallback; aUserData: Pointer); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setErrorCallback';
procedure AAudioStreamBuilder_setPerformanceMode (aBuilder: Pointer; aMode: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setPerformanceMode';
procedure AAudioStreamBuilder_setUsage (aBuilder: Pointer; aUsage: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setUsage';
procedure AAudioStreamBuilder_setContentType (aBuilder: Pointer; aContentType: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setContentType';
procedure AAudioStreamBuilder_setInputPreset (aBuilder: Pointer; aPreset: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setInputPreset';
procedure AAudioStreamBuilder_setAllowedCapturePolicy (aBuilder: Pointer; aPolicy: ma_int32); cdecl;
  external AAudioLib name 'AAudioStreamBuilder_setAllowedCapturePolicy';
function AAudioStreamBuilder_openStream (aBuilder: Pointer; out aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStreamBuilder_openStream';

function AAudioStream_close (aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_close';
function AAudioStream_getState (aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_getState';
function AAudioStream_waitForStateChange (aStream: Pointer; aInputState: ma_int32;
  out aNextState: ma_int32; aTimeoutInNanoseconds: Int64): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_waitForStateChange';
function AAudioStream_getFormat (aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_getFormat';
function AAudioStream_getChannelCount (aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_getChannelCount';
function AAudioStream_getSampleRate (aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_getSampleRate';
function AAudioStream_getBufferCapacityInFrames (aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_getBufferCapacityInFrames';
function AAudioStream_getFramesPerDataCallback (aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_getFramesPerDataCallback';
function AAudioStream_getFramesPerBurst (aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_getFramesPerBurst';
function AAudioStream_requestStart (aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_requestStart';
function AAudioStream_requestStop (aStream: Pointer): ma_int32; cdecl;
  external AAudioLib name 'AAudioStream_requestStop';

{ --- helpers -------------------------------------------------------------- }
function ma_aaudio_to_result (aCode: ma_int32): ma_result;
begin
  if aCode = AAUDIO_OK then
    Result := MA_SUCCESS
  else
    Result := MA_ERROR;
end;

function ma_aaudio_to_format (aStream: Pointer): ma_format;
begin
  case AAudioStream_getFormat(aStream) of
    AAUDIO_FORMAT_PCM_I16: Result := ma_format_s16;
    AAUDIO_FORMAT_PCM_FLOAT: Result := ma_format_f32;
  else
    Result := ma_format_f32;
  end;
end;

function ma_aaudio_usage (aUsage: ma_uint32): ma_int32;
begin
  case aUsage of
    2: Result := AAUDIO_USAGE_VOICE_COMMUNICATION;
  else
    Result := AAUDIO_USAGE_MEDIA;
  end;
end;

function ma_aaudio_content_type (aType: ma_uint32): ma_int32;
begin
  case aType of
    1: Result := AAUDIO_CONTENT_TYPE_SPEECH;
  else
    Result := AAUDIO_CONTENT_TYPE_MUSIC;
  end;
end;

function ma_aaudio_input_preset (aPreset: ma_uint32): ma_int32;
begin
  case aPreset of
    6: Result := AAUDIO_INPUT_PRESET_VOICE_RECOGNITION;
  else
    Result := AAUDIO_INPUT_PRESET_GENERIC;
  end;
end;

procedure ma_aaudio_set_name (var aName: ma_name256; const aText: string);
var
  utf8: UTF8String;
  n: Integer;
begin
  FillChar(aName, SizeOf(aName), 0);
  utf8 := UTF8String(aText);
  n := Length(utf8);
  if n > High(aName) then
    n := High(aName);
  if n > 0 then
    Move(utf8[1], aName[0], n);
end;

{ Waits until the stream reaches aExpected. aFrom must be the state observed
  right after the request call (STOPPING/STARTING), as AAudio documents. }
function ma_aaudio_wait_state (aStream: Pointer; aFrom, aExpected: ma_int32): ma_result;
var
  nextState: ma_int32;
begin
  nextState := AAUDIO_STREAM_STATE_UNKNOWN;
  if AAudioStream_waitForStateChange(aStream, aFrom, nextState, 5000000000) <> AAUDIO_OK then
    Exit(MA_ERROR);   { 5 second timeout }
  if nextState <> aExpected then
    Exit(MA_ERROR);
  Result := MA_SUCCESS;
end;

{ --- C callbacks ---------------------------------------------------------- }
function ma_aaudio_data_callback (aStream, aUserData, aAudioData: Pointer; aFrameCount: ma_int32): ma_int32; cdecl;
begin
  Result := AAUDIO_CALLBACK_RESULT_CONTINUE;
  if aUserData <> nil then
    Result := TmaAAudioBackend(aUserData).DataCallback(aAudioData, aFrameCount);
end;

procedure ma_aaudio_error_callback (aStream, aUserData: Pointer; aError: ma_int32); cdecl;
begin
  if aUserData <> nil then
    TmaAAudioBackend(aUserData).HandleStreamError(aError);
end;

{ ---------------------------------------------------------------------- }
{ Backend                                                                }
{ ---------------------------------------------------------------------- }

constructor TmaAAudioBackend.Create;
begin
  inherited Create;
  FDeviceId := 0;
end;

destructor TmaAAudioBackend.Destroy;
begin
  CloseStream;
  inherited Destroy;
end;

procedure TmaAAudioBackend.CloseStream;
begin
  if FStream <> nil then
  begin
    AAudioStream_requestStop(FStream);
    AAudioStream_close(FStream);
    FStream := nil;
  end;
  FStarted := False;
end;

function TmaAAudioBackend.GetName: string;
begin
  Result := 'AAudio';
end;

function TmaAAudioBackend.GetBackendId: ma_backend;
begin
  Result := ma_backend_aaudio;
end;

function TmaAAudioBackend.ConfigureBuilder (aBuilder: Pointer;
  var aDescriptor: ma_backend_descriptor): ma_result;
var
  fmt: ma_int32;
  bufFrames: ma_int32;
begin
  if aDescriptor.DeviceId.Backend = ma_backend_aaudio then
    FDeviceId := aDescriptor.DeviceId.i32
  else
    FDeviceId := 0;
  if FDeviceId <> 0 then
    AAudioStreamBuilder_setDeviceId(aBuilder, FDeviceId);

  if FCapture then
    AAudioStreamBuilder_setDirection(aBuilder, AAUDIO_DIRECTION_INPUT)
  else
    AAudioStreamBuilder_setDirection(aBuilder, AAUDIO_DIRECTION_OUTPUT);

  { Exclusive mode exists in AAudio's API but is not available to normal
    applications on most devices; shared is what miniaudio asks for too. }
  if aDescriptor.ShareMode = ma_share_mode_exclusive then
    AAudioStreamBuilder_setSharingMode(aBuilder, AAUDIO_SHARING_MODE_EXCLUSIVE)
  else
    AAudioStreamBuilder_setSharingMode(aBuilder, AAUDIO_SHARING_MODE_SHARED);

  if aDescriptor.SampleRate <> 0 then
    AAudioStreamBuilder_setSampleRate(aBuilder, aDescriptor.SampleRate);
  if aDescriptor.Channels <> 0 then
    AAudioStreamBuilder_setChannelCount(aBuilder, aDescriptor.Channels);

  case aDescriptor.Format of
    ma_format_s16: fmt := AAUDIO_FORMAT_PCM_I16;
    ma_format_f32: fmt := AAUDIO_FORMAT_PCM_FLOAT;
  else
    fmt := AAUDIO_FORMAT_UNSPECIFIED;
  end;
  if fmt <> AAUDIO_FORMAT_UNSPECIFIED then
    AAudioStreamBuilder_setFormat(aBuilder, fmt);

  { Buffer sizing has to be guessed before the stream exists: AAudio only
    reveals the real sample rate after open. Use the descriptor as a hint. }
  if (aDescriptor.PeriodSizeInFrames <> 0) and (aDescriptor.Periods <> 0) then
  begin
    bufFrames := ma_int32(aDescriptor.PeriodSizeInFrames * aDescriptor.Periods);
    AAudioStreamBuilder_setBufferCapacityInFrames(aBuilder, bufFrames);
    AAudioStreamBuilder_setFramesPerDataCallback(aBuilder, ma_int32(aDescriptor.PeriodSizeInFrames));
  end;

  if FCapture then
  begin
    AAudioStreamBuilder_setInputPreset(aBuilder, AAUDIO_INPUT_PRESET_GENERIC);
    AAudioStreamBuilder_setAllowedCapturePolicy(aBuilder, AAUDIO_ALLOW_CAPTURE_BY_ALL);
  end
  else
  begin
    AAudioStreamBuilder_setUsage(aBuilder, AAUDIO_USAGE_MEDIA);
    AAudioStreamBuilder_setContentType(aBuilder, AAUDIO_CONTENT_TYPE_MUSIC);
  end;

  AAudioStreamBuilder_setPerformanceMode(aBuilder, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
  AAudioStreamBuilder_setDataCallback(aBuilder, @ma_aaudio_data_callback, Self);
  AAudioStreamBuilder_setErrorCallback(aBuilder, @ma_aaudio_error_callback, Self);
  Result := MA_SUCCESS;
end;

function TmaAAudioBackend.OpenBasicStream (aCapture: Boolean; aShareExclusive: Boolean;
  out aStream: Pointer): ma_result;
var
  builder: Pointer;
  rc: ma_int32;
begin
  aStream := nil;
  builder := nil;
  rc := AAudio_createStreamBuilder(builder);
  if rc <> AAUDIO_OK then
    Exit(ma_aaudio_to_result(rc));
  try
    if aCapture then
      AAudioStreamBuilder_setDirection(builder, AAUDIO_DIRECTION_INPUT)
    else
      AAudioStreamBuilder_setDirection(builder, AAUDIO_DIRECTION_OUTPUT);
    if aShareExclusive then
      AAudioStreamBuilder_setSharingMode(builder, AAUDIO_SHARING_MODE_EXCLUSIVE)
    else
      AAudioStreamBuilder_setSharingMode(builder, AAUDIO_SHARING_MODE_SHARED);
    AAudioStreamBuilder_setPerformanceMode(builder, AAUDIO_PERFORMANCE_MODE_LOW_LATENCY);
    rc := AAudioStreamBuilder_openStream(builder, aStream);
    Result := ma_aaudio_to_result(rc);
  finally
    AAudioStreamBuilder_delete(builder);
  end;
end;

function TmaAAudioBackend.InitDevice (aHost: TmaDeviceHost;
  var aDescriptor: ma_backend_descriptor): ma_result;
var
  builder: Pointer;
  rc: ma_int32;
  framesPerCallback, capacity: ma_int32;
begin
  FHost := aHost;
  FCapture := (aDescriptor.DeviceType and ma_device_type_capture) <> 0;
  Result := MA_FAILED_TO_OPEN_BACKEND_DEVICE;

  CloseStream;

  builder := nil;
  rc := AAudio_createStreamBuilder(builder);
  if rc <> AAUDIO_OK then
  begin
    ma_backend_log(ma_log_level_error, 'AAudio: createStreamBuilder failed');
    Exit(MA_NO_BACKEND);
  end;
  try
    if ConfigureBuilder(builder, aDescriptor) <> MA_SUCCESS then
      Exit;
    rc := AAudioStreamBuilder_openStream(builder, FStream);
  finally
    AAudioStreamBuilder_delete(builder);
  end;
  if rc <> AAUDIO_OK then
  begin
    FStream := nil;
    ma_backend_log(ma_log_level_error, Format('AAudio: openStream failed (%d)', [rc]));
    if rc = AAUDIO_ERROR_DISCONNECTED then
      Exit(MA_NO_DEVICE);
    Exit;
  end;

  aDescriptor.Format := ma_aaudio_to_format(FStream);
  aDescriptor.Channels := ma_uint32(AAudioStream_getChannelCount(FStream));
  aDescriptor.SampleRate := ma_uint32(AAudioStream_getSampleRate(FStream));
  framesPerCallback := AAudioStream_getFramesPerDataCallback(FStream);
  capacity := AAudioStream_getBufferCapacityInFrames(FStream);
  if framesPerCallback > 0 then
  begin
    aDescriptor.PeriodSizeInFrames := ma_uint32(framesPerCallback);
    if capacity > 0 then
      aDescriptor.Periods := ma_uint32(capacity) div aDescriptor.PeriodSizeInFrames
    else
      aDescriptor.Periods := 1;
    if aDescriptor.Periods = 0 then
      aDescriptor.Periods := 1;
  end
  else
  begin
    if capacity <= 0 then
      capacity := AAudioStream_getFramesPerBurst(FStream);
    if capacity <= 0 then
      capacity := 256;
    aDescriptor.PeriodSizeInFrames := ma_uint32(capacity);
    aDescriptor.Periods := 1;
  end;
  if aDescriptor.Channels = 0 then
    aDescriptor.Channels := 2;

  FChannels := aDescriptor.Channels;
  FSampleRate := aDescriptor.SampleRate;
  FPeriodFrames := aDescriptor.PeriodSizeInFrames;
  FPeriods := aDescriptor.Periods;

  ma_device_id_clear(aDescriptor.ActualDeviceId);
  aDescriptor.ActualDeviceId.Backend := ma_backend_aaudio;
  aDescriptor.ActualDeviceId.i32 := FDeviceId;

  if FCapture then
    ma_backend_log(ma_log_level_info, Format('AAudio: opened capture %s %d Hz %d ch, period %d x %d',
      [ma_format_name(aDescriptor.Format), FSampleRate, FChannels, FPeriodFrames, FPeriods]))
  else
    ma_backend_log(ma_log_level_info, Format('AAudio: opened playback %s %d Hz %d ch, period %d x %d',
      [ma_format_name(aDescriptor.Format), FSampleRate, FChannels, FPeriodFrames, FPeriods]));
  Result := MA_SUCCESS;
end;

procedure TmaAAudioBackend.UninitDevice;
begin
  Stop;
  CloseStream;
  FHost := nil;
end;

function TmaAAudioBackend.Start: ma_result;
var
  state: ma_int32;
  rc: ma_int32;
begin
  if FStream = nil then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FStarted then
    Exit(MA_SUCCESS);
  rc := AAudioStream_requestStart(FStream);
  if rc <> AAUDIO_OK then
  begin
    ma_backend_log(ma_log_level_error, Format('AAudio: requestStart failed (%d)', [rc]));
    Exit(MA_FAILED_TO_START_BACKEND_DEVICE);
  end;
  state := AAudioStream_getState(FStream);
  if state <> AAUDIO_STREAM_STATE_STARTED then
  begin
    if state <> AAUDIO_STREAM_STATE_STARTING then
      Exit(MA_FAILED_TO_START_BACKEND_DEVICE);
    if ma_aaudio_wait_state(FStream, state, AAUDIO_STREAM_STATE_STARTED) <> MA_SUCCESS then
      Exit(MA_FAILED_TO_START_BACKEND_DEVICE);
  end;
  FStarted := True;
  Result := MA_SUCCESS;
end;

function TmaAAudioBackend.Stop: ma_result;
var
  state: ma_int32;
  rc: ma_int32;
begin
  if FStream = nil then
    Exit(MA_SUCCESS);
  state := AAudioStream_getState(FStream);
  { A disconnected stream cannot be stopped; AAudio documents that. }
  if state = AAUDIO_STREAM_STATE_DISCONNECTED then
  begin
    FStarted := False;
    Exit(MA_SUCCESS);
  end;
  rc := AAudioStream_requestStop(FStream);
  if rc <> AAUDIO_OK then
  begin
    ma_backend_log(ma_log_level_warning, Format('AAudio: requestStop failed (%d)', [rc]));
    FStarted := False;
    Exit(MA_ERROR);
  end;
  state := AAudioStream_getState(FStream);
  if state <> AAUDIO_STREAM_STATE_STOPPED then
  begin
    if state <> AAUDIO_STREAM_STATE_STOPPING then
    begin
      FStarted := False;
      Exit(MA_ERROR);
    end;
    ma_aaudio_wait_state(FStream, state, AAUDIO_STREAM_STATE_STOPPED);
  end;
  FStarted := False;
  Result := MA_SUCCESS;
end;

function TmaAAudioBackend.DataCallback (aAudioData: Pointer; aFrameCount: ma_int32): ma_int32;
var
  frames, got: ma_uint32;
  p: PByte;
  bpf: ma_uint32;
begin
  Result := AAUDIO_CALLBACK_RESULT_CONTINUE;
  { AAudio has been seen posting a frame count of zero; ignore those. }
  if (aAudioData = nil) or (aFrameCount <= 0) or (FHost = nil) then
    Exit;
  frames := ma_uint32(aFrameCount);
  if FCapture then
  begin
    got := 0;
    FHost.BackendWriteFrames(aAudioData, frames, got);
  end
  else
  begin
    got := 0;
    FHost.BackendReadFrames(aAudioData, frames, got);
    if got < frames then
    begin
      bpf := FChannels * ma_get_bytes_per_sample(FHost.BackendNativeFormat);
      p := PByte(aAudioData) + NativeUInt(got) * bpf;
      FHost.BackendSilence(p, frames - got);
    end;
  end;
end;

procedure TmaAAudioBackend.HandleStreamError (aError: ma_int32);
begin
  { The callback runs on an AAudio thread: nothing blocking is allowed here.
    miniaudio re-opens the stream from a job thread; this port only reports
    the condition and lets the device layer decide what to do. }
  FStarted := False;
  ma_backend_log(ma_log_level_error, Format('AAudio: stream error %d, state %d',
    [aError, AAudioStream_getState(FStream)]));
  if FHost <> nil then
    FHost.BackendNotify(ma_device_notification_type_stopped);
end;

function TmaAAudioBackend.Enumerate (aCapture: Boolean;
  var aInfos: ma_device_info_array): ma_result;
var
  probe: Pointer;
  info: ma_device_info;
begin
  SetLength(aInfos, 0);
  { AAudio cannot enumerate. Report the default endpoint, but only if it can
    actually be opened. }
  if OpenBasicStream(aCapture, False, probe) <> MA_SUCCESS then
    Exit(MA_SUCCESS);
  AAudioStream_close(probe);

  FillChar(info, SizeOf(info), 0);
  info.Id.Backend := ma_backend_aaudio;
  info.Id.i32 := 0;
  if aCapture then
    ma_aaudio_set_name(info.Name, 'Default Capture Device')
  else
    ma_aaudio_set_name(info.Name, 'Default Playback Device');
  info.IsDefault := ma_bool32(-1);
  info.NativeFormat := ma_format_f32;
  info.NativeChannels := 2;
  info.NativeSampleRate := 48000;
  SetLength(aInfos, 1);
  aInfos[0] := info;
  Result := MA_SUCCESS;
end;

function TmaAAudioBackend.GetDefaultDeviceId (aCapture: Boolean; out aId: ma_device_id): ma_result;
var
  probe: Pointer;
begin
  ma_device_id_clear(aId);
  if OpenBasicStream(aCapture, False, probe) <> MA_SUCCESS then
    Exit(MA_NO_DEVICE);
  AAudioStream_close(probe);
  aId.Backend := ma_backend_aaudio;
  aId.i32 := 0;
  Result := MA_SUCCESS;
end;

function ma_aaudio_backend_create: TmaDeviceBackend;
begin
  Result := TmaAAudioBackend.Create;
end;

{$ENDIF}

end.
