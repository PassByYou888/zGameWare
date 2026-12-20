{ ****************************************************************************** }
{ * Z.MiniAudio.Device                                                      * }
{ * ------------------------------------------------------------------------ * }
{ * Device and context layer: backend selection, format negotiation, the      * }
{ * ring buffers, the worker thread that drives the application callback and  * }
{ * the conversion between the client format and the backend native format.   * }
{ *                                                                          * }
{ * Data flow (playback):                                                    * }
{ *   worker -> app callback (client format) -> converter -> ring -> backend   * }
{ * Data flow (capture):                                                     * }
{ *   backend -> ring -> converter -> app callback (client format)            * }
{ *                                                                          * }
{ * The worker sleeps half a period between iterations, matching miniaudio's  * }
{ * default device thread behaviour.                                         * }
{ ****************************************************************************** }

unit GW.MiniAudio.Device;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils, Classes, SyncObjs,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.Convert,
  GW.MiniAudio.RingBuffer,
  GW.MiniAudio.DeviceIntf,
  GW.MiniAudio.Backend.Null
  {$IFDEF MSWINDOWS}, GW.MiniAudio.Backend.WASAPI, GW.MiniAudio.Backend.WinMM{$ENDIF}
  {$IF Defined(LINUX) and not Defined(ANDROID)}, GW.MiniAudio.Backend.ALSA{$ENDIF}
  {$IFDEF ANDROID}, GW.MiniAudio.Backend.AAudio{$ENDIF}
  {$IF Defined(MACOS) or Defined(IOS) or Defined(DARWIN)}, GW.MiniAudio.Backend.CoreAudio{$ENDIF};

type
  TmaBackendList = array of ma_backend;

  TmaContext = class;
  TmaDevice = class;

  { Worker thread that pumps the application callback. }
  TmaDeviceWorker = class (TThread)
  private
    FDevice: TmaDevice;
  protected
    procedure Execute; override;
  public
    constructor Create (aDevice: TmaDevice);
  end;

  { ---------------------------------------------------------------------- }
  { Context                                                                 }
  { ---------------------------------------------------------------------- }
  TmaContext = class
  private
    FConfig: ma_context_config;
    FBackendName: string;
  public
    constructor Create (const aConfig: ma_context_config);
    destructor Destroy; override;

    { Ordered list of backends this context will try, honouring the pinned
      backend in the context config when one is set. }
    function PreferredBackends: TmaBackendList;
    { Instantiates one backend by id; returns nil when this build does not
      implement that backend. }
    function CreateBackendById (aId: ma_backend; out aName: string): TmaDeviceBackend;
    function CreateBackend (out aName: string): TmaDeviceBackend;

    function GetDevices (out aPlayback: ma_device_info_array; out aCapture: ma_device_info_array): ma_result;

    property Config: ma_context_config read FConfig;
    property BackendName: string read FBackendName;
  end;

  { ---------------------------------------------------------------------- }
  { Device                                                                  }
  { ---------------------------------------------------------------------- }
  TmaDevice = class (TmaDeviceHost)
  private
    FContext: TmaContext;
    FConfig: ma_device_config;
    FBackend: TmaDeviceBackend;
    FBackendName: string;
    FDescriptor: ma_backend_descriptor;
    FState: ma_device_state;
    FStopFlag: Boolean;
    FWorker: TmaDeviceWorker;

    FPlaybackConverter: TmaDataConverter;
    FCaptureConverter: TmaDataConverter;
    FPlaybackRing: TmaPcmRingBuffer;
    FCaptureRing: TmaPcmRingBuffer;

    FClientFormat: ma_format;
    FClientChannels: ma_uint32;
    FClientRate: ma_uint32;
    FNativeFormat: ma_format;
    FNativeChannels: ma_uint32;
    FNativeRate: ma_uint32;

    FClientFramesPerPeriod: ma_uint32;
    FDuplexFrames: ma_uint32;    { duplex: frame count of the block in flight }
    FNativeFramesPerPeriod: ma_uint32;
    FPeriods: ma_uint32;

    FClientOut: Pointer;      { client format playback scratch }
    FClientIn: Pointer;       { client format capture scratch }
    FNativeScratch: Pointer;  { native format scratch }
    FClientOutFrames: ma_uint32;
    FClientInFrames: ma_uint32;
    FNativeScratchFrames: ma_uint32;
    FClientBpf: ma_uint32;
    FNativeBpf: ma_uint32;

    FAllocationCallbacks: ma_allocation_callbacks;
    FName: string;

    procedure FreeBuffers;
    function AllocateBuffers: ma_result;
    procedure InvokeData (aOutput, aInput: Pointer; aFrameCount: ma_uint32);
    procedure FillPlayback (aFrameHint: ma_uint32; aDuplex: Boolean);
    procedure DrainCapture (aFrameHint: ma_uint32; aKeepForDuplex: Boolean);
    procedure PumpOnce;
    procedure SetState (aState: ma_device_state);
  public
    constructor Create;
    destructor Destroy; override;

    function InitBackend (aContext: TmaContext; const aConfig: ma_device_config): ma_result;
    function Start: ma_result;
    function Stop: ma_result;

    { TmaDeviceHost }
    function BackendReadFrames (aDst: Pointer; aFrameCount: ma_uint32; out aFramesRead: ma_uint32): ma_result; override;
    function BackendWriteFrames (aSrc: Pointer; aFrameCount: ma_uint32; out aFramesWritten: ma_uint32): ma_result; override;
    procedure BackendSilence (aDst: Pointer; aFrameCount: ma_uint32); override;
    procedure BackendNotify (aNotification: ma_uint32); override;
    function BackendShouldStop: Boolean; override;
    function BackendNativeFormat: ma_format; override;
    function BackendNativeChannels: ma_uint32; override;

    function GetDeviceInfo (out aInfo: ma_device_info): ma_result;

    property DeviceType: ma_device_type read FConfig.DeviceType;
    property State: ma_device_state read FState;
    property SampleRate: ma_uint32 read FClientRate;
    property PlaybackFormat: ma_format read FClientFormat;
    property PlaybackChannels: ma_uint32 read FClientChannels;
    property CaptureFormat: ma_format read FClientFormat;
    property CaptureChannels: ma_uint32 read FClientChannels;
    property BackendName: string read FBackendName;
    property NativeFormat: ma_format read FNativeFormat;
    property NativeChannels: ma_uint32 read FNativeChannels;
    property NativeSampleRate: ma_uint32 read FNativeRate;
    property PeriodSizeInFrames: ma_uint32 read FNativeFramesPerPeriod;
    property Config: ma_device_config read FConfig;
    property Name: string read FName;
  end;

{ ---------------------------------------------------------------------- }
{ miniaudio style API                                                     }
{ ---------------------------------------------------------------------- }

function ma_context_config_init: ma_context_config;
function ma_context_init (const aConfig: ma_context_config; out aContext: TmaContext): ma_result;
procedure ma_context_uninit (var aContext: TmaContext);

function ma_device_config_init (aDeviceType: ma_device_type): ma_device_config;
function ma_device_init (aContext: TmaContext; const aConfig: ma_device_config; out aDevice: TmaDevice): ma_result;
procedure ma_device_uninit (var aDevice: TmaDevice);
function ma_device_start (aDevice: TmaDevice): ma_result;
function ma_device_stop (aDevice: TmaDevice): ma_result;

{ Fills a playback sub-config with sensible defaults. }
procedure ma_device_config_set_playback (var aConfig: ma_device_config; aFormat: ma_format; aChannels: ma_uint32);
procedure ma_device_config_set_capture (var aConfig: ma_device_config; aFormat: ma_format; aChannels: ma_uint32);

implementation

function ma_context_config_init: ma_context_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.LogLevel := ma_log_level_warning;
  Result.ThreadPriority := 0;
  Result.Backend := ma_backend_count;   { automatic }
end;

function ma_device_config_init (aDeviceType: ma_device_type): ma_device_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.DeviceType := aDeviceType;
  Result.SampleRate := 0;
  Result.PeriodSizeInFrames := 0;
  Result.PeriodSizeInMilliseconds := 10;
  Result.Periods := 2;
  Result.PerformanceProfile := ma_performance_profile_low_latency;
  Result.Playback.Format := ma_format_f32;
  Result.Playback.Channels := 2;
  Result.Playback.ShareMode := ma_share_mode_shared;
  Result.Capture.Format := ma_format_f32;
  Result.Capture.Channels := 2;
  Result.Capture.ShareMode := ma_share_mode_shared;
end;

procedure ma_device_config_set_playback (var aConfig: ma_device_config; aFormat: ma_format; aChannels: ma_uint32);
begin
  aConfig.Playback.Format := aFormat;
  aConfig.Playback.Channels := aChannels;
end;

procedure ma_device_config_set_capture (var aConfig: ma_device_config; aFormat: ma_format; aChannels: ma_uint32);
begin
  aConfig.Capture.Format := aFormat;
  aConfig.Capture.Channels := aChannels;
end;

{ ---------------------------------------------------------------------- }
{ TmaContext                                                              }
{ ---------------------------------------------------------------------- }

constructor TmaContext.Create (const aConfig: ma_context_config);
var
  list: TmaBackendList;
  probe: TmaDeviceBackend;
  nm: string;
  i: Integer;
begin
  inherited Create;
  FConfig := aConfig;
  if Assigned(FConfig.LogCallback) or Assigned(FConfig.LogProc) then
    ma_log.SetCallback(FConfig.LogCallback, FConfig.LogProc, FConfig.LogUserData, FConfig.LogLevel);
  { Pick the backend the context will advertise. The device layer repeats this
    walk per device so a failed endpoint can still fall through the list. }
  FBackendName := '';
  list := PreferredBackends;
  for i := 0 to High(list) do
  begin
    probe := CreateBackendById(list[i], nm);
    if probe <> nil then
    begin
      FBackendName := nm;
      probe.Free;
      Break;
    end;
  end;
end;

destructor TmaContext.Destroy;
begin
  inherited Destroy;
end;

function TmaContext.PreferredBackends: TmaBackendList;
begin
  if (FConfig.Backend >= 0) and (FConfig.Backend < ma_backend_count) then
  begin
    SetLength(Result, 1);
    Result[0] := FConfig.Backend;
    Exit;
  end;
  {$IF Defined(MSWINDOWS)}
  SetLength(Result, 3);
  Result[0] := ma_backend_wasapi;
  Result[1] := ma_backend_winmm;
  Result[2] := ma_backend_null;
  {$ELSEIF Defined(ANDROID)}
  SetLength(Result, 2);
  Result[0] := ma_backend_aaudio;
  Result[1] := ma_backend_null;
  {$ELSEIF Defined(LINUX)}
  SetLength(Result, 2);
  Result[0] := ma_backend_alsa;
  Result[1] := ma_backend_null;
  {$ELSEIF Defined(MACOS) or Defined(IOS) or Defined(DARWIN)}
  SetLength(Result, 2);
  Result[0] := ma_backend_coreaudio;
  Result[1] := ma_backend_null;
  {$ELSE}
  SetLength(Result, 1);
  Result[0] := ma_backend_null;
  {$IFEND}
end;

function TmaContext.CreateBackendById (aId: ma_backend; out aName: string): TmaDeviceBackend;
begin
  aName := '';
  case aId of
    ma_backend_null:
      begin
        aName := 'Null';
        Result := TmaNullBackend.Create;
      end;
    {$IFDEF MSWINDOWS}
    ma_backend_wasapi:
      begin
        aName := 'WASAPI';
        Result := ma_wasapi_backend_create;
      end;
    ma_backend_winmm:
      begin
        aName := 'WinMM';
        Result := ma_winmm_backend_create;
      end;
    {$ENDIF}
    {$IF Defined(LINUX) and not Defined(ANDROID)}
    ma_backend_alsa:
      begin
        aName := 'ALSA';
        Result := ma_alsa_backend_create;
      end;
    {$IFEND}
    {$IFDEF ANDROID}
    ma_backend_aaudio:
      begin
        aName := 'AAudio';
        Result := ma_aaudio_backend_create;
      end;
    {$ENDIF}
    {$IF Defined(MACOS) or Defined(IOS) or Defined(DARWIN)}
    ma_backend_coreaudio:
      begin
        aName := 'CoreAudio';
        Result := ma_coreaudio_backend_create;
      end;
    {$IFEND}
  else
    Result := nil;
  end;
end;

function TmaContext.CreateBackend (out aName: string): TmaDeviceBackend;
var
  list: TmaBackendList;
  i: Integer;
begin
  aName := '';
  list := PreferredBackends;
  for i := 0 to High(list) do
  begin
    Result := CreateBackendById(list[i], aName);
    if Result <> nil then
      Exit;
  end;
  Result := TmaNullBackend.Create;
  aName := 'Null';
end;

function TmaContext.GetDevices (out aPlayback: ma_device_info_array; out aCapture: ma_device_info_array): ma_result;
var
  backend: TmaDeviceBackend;
  name: string;
begin
  SetLength(aPlayback, 0);
  SetLength(aCapture, 0);
  backend := CreateBackend(name);
  if backend = nil then
    Exit(MA_NO_BACKEND);
  try
    Result := backend.Enumerate(False, aPlayback);
    backend.Enumerate(True, aCapture);
    if Result <> MA_SUCCESS then
      ma_log.Write(ma_log_level_warning, Format('Backend %s enumeration failed (%d)', [name, Result]));
  finally
    backend.Free;
  end;
end;

{ ---------------------------------------------------------------------- }
{ TmaDevice                                                               }
{ ---------------------------------------------------------------------- }

constructor TmaDevice.Create;
begin
  inherited Create;
  FState := ma_device_state_uninitialized;
  FStopFlag := False;
  FWorker := nil;
  FNativeFormat := ma_format_f32;
  FClientFormat := ma_format_f32;
end;

destructor TmaDevice.Destroy;
begin
  Stop;
  FWorker.Free;
  FPlaybackConverter.Free;
  FCaptureConverter.Free;
  FPlaybackRing.Free;
  FCaptureRing.Free;
  FreeBuffers;
  FBackend.Free;
  inherited Destroy;
end;

procedure TmaDevice.SetState (aState: ma_device_state);
begin
  FState := aState;
end;

function TmaDevice.GetDeviceInfo (out aInfo: ma_device_info): ma_result;
var
  infos: ma_device_info_array;
  i: Integer;
begin
  FillChar(aInfo, SizeOf(aInfo), 0);
  aInfo.Id := FDescriptor.ActualDeviceId;
  ma_string_to_utf8(FName, @aInfo.Name[0], SizeOf(aInfo.Name));
  aInfo.NativeFormat := FNativeFormat;
  aInfo.NativeChannels := FNativeChannels;
  aInfo.NativeSampleRate := FNativeRate;
  if FBackend <> nil then
  begin
    if FBackend.Enumerate((FConfig.DeviceType and ma_device_type_capture) <> 0, infos) = MA_SUCCESS then
      for i := 0 to High(infos) do
        if ma_device_id_equal(infos[i].Id, FDescriptor.ActualDeviceId) then
        begin
          aInfo.IsDefault := infos[i].IsDefault;
          Break;
        end;
  end;
  Result := MA_SUCCESS;
end;

function TmaDevice.InitBackend (aContext: TmaContext; const aConfig: ma_device_config): ma_result;
var
  res: ma_result;
  periods: ma_uint32;
  periodFrames: ma_uint32;
  baseDescriptor: ma_backend_descriptor;
  list: TmaBackendList;
  candidate: TmaDeviceBackend;
  candidateName: string;
  i: Integer;
begin
  FContext := aContext;
  FConfig := aConfig;
  if FConfig.DeviceType = 0 then
    FConfig.DeviceType := ma_device_type_playback;
  { Duplex runs both directions off one callback. The client side is described
    once here (format, channels, rate), so both sub configs have to agree on
    format and channel count; upstream allows them to differ because it keeps a
    converter per direction, and so does this port, but the callback frame count
    must be the same for both, which only holds when the client layouts match. }
  if FConfig.DeviceType = ma_device_type_duplex then
  begin
    if FConfig.Playback.Format <> FConfig.Capture.Format then
      Exit(MA_INVALID_DEVICE_CONFIG);
    if FConfig.Playback.Channels <> FConfig.Capture.Channels then
      Exit(MA_INVALID_DEVICE_CONFIG);
  end;

  if (FConfig.DeviceType and ma_device_type_playback) <> 0 then
  begin
    FClientFormat := FConfig.Playback.Format;
    FClientChannels := FConfig.Playback.Channels;
  end
  else
  begin
    FClientFormat := FConfig.Capture.Format;
    FClientChannels := FConfig.Capture.Channels;
  end;
  if FClientFormat = ma_format_unknown then
    FClientFormat := ma_format_f32;
  if FClientChannels = 0 then
    FClientChannels := 2;
  FClientRate := FConfig.SampleRate;
  if FClientRate = 0 then
    FClientRate := 48000;

  if aContext = nil then
    Exit(MA_INVALID_ARGS);

  FillChar(FDescriptor, SizeOf(FDescriptor), 0);
  FDescriptor.DeviceType := FConfig.DeviceType;
  FDescriptor.Format := FClientFormat;
  FDescriptor.Channels := FClientChannels;
  FDescriptor.SampleRate := FClientRate;
  periodFrames := FConfig.PeriodSizeInFrames;
  if periodFrames = 0 then
    ma_calculate_frame_count_limits(FClientRate, FConfig.PeriodSizeInMilliseconds, 1, periodFrames);
  if periodFrames = 0 then
    periodFrames := FClientRate div 100;
  FDescriptor.PeriodSizeInFrames := periodFrames;
  periods := FConfig.Periods;
  if periods = 0 then
    periods := 2;
  FDescriptor.Periods := periods;

  if (FConfig.DeviceType and ma_device_type_playback) <> 0 then
    FDescriptor.ShareMode := FConfig.Playback.ShareMode
  else
    FDescriptor.ShareMode := FConfig.Capture.ShareMode;
  if (FConfig.DeviceType and ma_device_type_playback) <> 0 then
    FDescriptor.DeviceId := FConfig.Playback.DeviceId
  else
    FDescriptor.DeviceId := FConfig.Capture.DeviceId;
  FDescriptor.Config := FConfig;

  { Try each preferred backend in order. A backend that cannot open the
    endpoint leaves the descriptor untouched, so the next candidate starts
    from the original client request. This is what makes the library usable
    on machines without any sound card: the Null backend is the last resort. }
  baseDescriptor := FDescriptor;
  res := MA_NO_BACKEND;
  list := aContext.PreferredBackends;
  FBackend := nil;
  for i := 0 to High(list) do
  begin
    FDescriptor := baseDescriptor;
    candidate := aContext.CreateBackendById(list[i], candidateName);
    if candidate = nil then
      Continue;
    res := candidate.InitDevice(Self, FDescriptor);
    if res = MA_SUCCESS then
    begin
      FBackend := candidate;
      FBackendName := candidateName;
      { The context reports the backend of the last device it opened; this is
        what miniaudio exposes through ma_context_get_backend_name. }
      FContext.FBackendName := candidateName;
      Break;
    end;
    ma_log.Write(ma_log_level_warning, Format('Backend %s failed to open device (%d)', [candidateName, res]));
    candidate.Free;
  end;
  if FBackend = nil then
    Exit(res);

  FNativeFormat := FDescriptor.Format;
  FNativeChannels := FDescriptor.Channels;
  FNativeRate := FDescriptor.SampleRate;
  FNativeFramesPerPeriod := FDescriptor.PeriodSizeInFrames;
  FPeriods := FDescriptor.Periods;
  if FNativeFramesPerPeriod = 0 then
    FNativeFramesPerPeriod := FNativeRate div 100;

  { Client period in frames after the backend may have changed the rate. }
  if FNativeRate > 0 then
    FClientFramesPerPeriod := ma_uint32(Trunc(FNativeFramesPerPeriod / FNativeRate * FClientRate)) + 2
  else
    FClientFramesPerPeriod := FNativeFramesPerPeriod + 2;
  if FClientFramesPerPeriod = 0 then
    FClientFramesPerPeriod := 64;

  FClientBpf := ma_get_bytes_per_frame(FClientFormat, FClientChannels);
  FNativeBpf := ma_get_bytes_per_frame(FNativeFormat, FNativeChannels);

  if (FConfig.DeviceType and ma_device_type_playback) <> 0 then
  begin
    FPlaybackConverter := TmaDataConverter.Create(FClientFormat, FNativeFormat,
      FClientChannels, FNativeChannels, FClientRate, FNativeRate,
      ma_channel_mix_mode_simple, ma_dither_mode_none);
    FPlaybackRing := TmaPcmRingBuffer.Create(FNativeFormat, FNativeChannels,
      FNativeFramesPerPeriod * FPeriods + 8, FAllocationCallbacks);
  end;
  if (FConfig.DeviceType and ma_device_type_capture) <> 0 then
  begin
    FCaptureConverter := TmaDataConverter.Create(FNativeFormat, FClientFormat,
      FNativeChannels, FClientChannels, FNativeRate, FClientRate,
      ma_channel_mix_mode_simple, ma_dither_mode_none);
    FCaptureRing := TmaPcmRingBuffer.Create(FNativeFormat, FNativeChannels,
      FNativeFramesPerPeriod * FPeriods * 2 + 8, FAllocationCallbacks);
  end;

  if AllocateBuffers <> MA_SUCCESS then
    Exit(MA_OUT_OF_MEMORY);

  FName := FBackendName;
  SetState(ma_device_state_stopped);
  Result := MA_SUCCESS;
end;

function TmaDevice.AllocateBuffers: ma_result;
var
  clientCap, nativeCap: ma_uint32;
begin
  FreeBuffers;
  clientCap := FClientFramesPerPeriod * 4 + 64;
  nativeCap := FNativeFramesPerPeriod * FPeriods * 2 + 64;
  FClientOutFrames := clientCap;
  FClientInFrames := clientCap;
  FNativeScratchFrames := nativeCap;
  FClientOut := ma_calloc(clientCap, FClientBpf, FAllocationCallbacks);
  FClientIn := ma_calloc(clientCap, FClientBpf, FAllocationCallbacks);
  FNativeScratch := ma_calloc(nativeCap, FNativeBpf, FAllocationCallbacks);
  if (FClientOut = nil) or (FClientIn = nil) or (FNativeScratch = nil) then
    Exit(MA_OUT_OF_MEMORY);
  Result := MA_SUCCESS;
end;

procedure TmaDevice.FreeBuffers;
begin
  if FClientOut <> nil then
  begin
    ma_free(FClientOut, FAllocationCallbacks);
    FClientOut := nil;
  end;
  if FClientIn <> nil then
  begin
    ma_free(FClientIn, FAllocationCallbacks);
    FClientIn := nil;
  end;
  if FNativeScratch <> nil then
  begin
    ma_free(FNativeScratch, FAllocationCallbacks);
    FNativeScratch := nil;
  end;
end;

function TmaDevice.Start: ma_result;
begin
  if FState = ma_device_state_started then
    Exit(MA_SUCCESS);
  if (FState = ma_device_state_uninitialized) or (FBackend = nil) then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  SetState(ma_device_state_starting);
  FStopFlag := False;
  if FBackend.Start <> MA_SUCCESS then
  begin
    SetState(ma_device_state_stopped);
    Exit(MA_FAILED_TO_START_BACKEND_DEVICE);
  end;
  if FWorker = nil then
    FWorker := TmaDeviceWorker.Create(Self)
  else
  begin
    { A TThread cannot be restarted; create a fresh one. }
    FWorker.Free;
    FWorker := TmaDeviceWorker.Create(Self);
  end;
  SetState(ma_device_state_started);
  BackendNotify(ma_device_notification_type_started);
  Result := MA_SUCCESS;
end;

function TmaDevice.Stop: ma_result;
begin
  if (FState <> ma_device_state_started) and (FState <> ma_device_state_starting) then
    Exit(MA_SUCCESS);
  SetState(ma_device_state_stopping);
  FStopFlag := True;
  if FBackend <> nil then
    FBackend.Stop;
  if FWorker <> nil then
  begin
    FWorker.Terminate;
    FWorker.WaitFor;
    FreeAndNil(FWorker);
  end;
  SetState(ma_device_state_stopped);
  BackendNotify(ma_device_notification_type_stopped);
  Result := MA_SUCCESS;
end;

procedure TmaDevice.PumpOnce;
var
  duplex: Boolean;
begin
  duplex := FConfig.DeviceType = ma_device_type_duplex;
  if duplex then
  begin
    { Playback first: it decides the block size, then capture fills the input
      side and the single duplex callback runs with both buffers. }
    FillPlayback(FNativeFramesPerPeriod, True);
    DrainCapture(FNativeFramesPerPeriod, True);
    Exit;
  end;
  if (FConfig.DeviceType and ma_device_type_playback) <> 0 then
    FillPlayback(FNativeFramesPerPeriod, False);
  if (FConfig.DeviceType and ma_device_type_capture) <> 0 then
    DrainCapture(FNativeFramesPerPeriod, False);
end;

procedure TmaDevice.InvokeData (aOutput, aInput: Pointer; aFrameCount: ma_uint32);
begin
  if Assigned(FConfig.DataCallback) then
    FConfig.DataCallback(FConfig.UserData, aOutput, aInput, aFrameCount)
  else if Assigned(FConfig.DataProc) then
    FConfig.DataProc(FConfig.UserData, aOutput, aInput, aFrameCount);
end;

procedure TmaDevice.FillPlayback (aFrameHint: ma_uint32; aDuplex: Boolean);
var
  space, wantNative, wantClient, produced, consumed: ma_uint64;
  written: ma_uint32;
begin
  if FPlaybackRing = nil then
    Exit;
  space := FPlaybackRing.AvailableWrite;
  if space < 4 then
    Exit;
  wantNative := space;
  if wantNative > aFrameHint * 2 then
    wantNative := aFrameHint * 2;
  { Client frames that map to wantNative. }
  wantClient := Trunc(wantNative * FClientRate / FNativeRate);
  if wantClient = 0 then
    wantClient := 1;
  if wantClient > FClientOutFrames then
    wantClient := FClientOutFrames;

  FillChar(FClientOut^, NativeUInt(wantClient) * FClientBpf, 0);
  if aDuplex then
    { Duplex: remember the block size, DrainCapture fires the one callback that
      sees both sides. }
    FDuplexFrames := ma_uint32(wantClient)
  else
    InvokeData(FClientOut, nil, ma_uint32(wantClient));

  if FPlaybackConverter.Process(FClientOut, wantClient, FNativeScratch,
    FNativeScratchFrames, consumed, produced) = MA_SUCCESS then
  begin
    if produced > 0 then
    begin
      FPlaybackRing.Write(FNativeScratch, ma_uint32(produced), written);
      if written < produced then
        ma_log.Write(ma_log_level_verbose, 'playback ring overflow, frames dropped');
    end;
  end;
end;

procedure TmaDevice.DrainCapture (aFrameHint: ma_uint32; aKeepForDuplex: Boolean);
var
  avail, wantNative, produced, consumed: ma_uint64;
  read: ma_uint32;
  clientFrames: ma_uint32;
  pad: PByte;
begin
  produced := 0;
  if FCaptureRing <> nil then
  begin
    avail := FCaptureRing.AvailableRead;
    if avail > 0 then
    begin
      wantNative := avail;
      if wantNative > aFrameHint then
        wantNative := aFrameHint;
      FCaptureRing.Read(FNativeScratch, ma_uint32(wantNative), read);
      if read > 0 then
        if FCaptureConverter.Process(FNativeScratch, read, FClientIn, FClientInFrames,
          consumed, produced) <> MA_SUCCESS then
          produced := 0;
    end;
  end;

  if aKeepForDuplex then
  begin
    { Duplex: the application gets output and input in one callback, so the
      input side is padded with silence up to the frame count of the block that
      FillPlayback just produced. }
    clientFrames := FDuplexFrames;
    if produced < clientFrames then
    begin
      pad := PByte(FClientIn) + NativeUInt(produced) * FClientBpf;
      FillChar(pad^, NativeUInt(clientFrames - produced) * FClientBpf, 0);
    end;
    if clientFrames > 0 then
      InvokeData(FClientOut, FClientIn, clientFrames);
    Exit;
  end;

  if produced > 0 then
    InvokeData(nil, FClientIn, ma_uint32(produced));
end;

{ ---------------------------------------------------------------------- }
{ TmaDeviceHost                                                           }
{ ---------------------------------------------------------------------- }

function TmaDevice.BackendReadFrames (aDst: Pointer; aFrameCount: ma_uint32; out aFramesRead: ma_uint32): ma_result;
var
  read: ma_uint32;
begin
  aFramesRead := 0;
  if FPlaybackRing = nil then
  begin
    BackendSilence(aDst, aFrameCount);
    aFramesRead := aFrameCount;
    Exit(MA_SUCCESS);
  end;
  FPlaybackRing.Read(aDst, aFrameCount, read);
  if read < aFrameCount then
    BackendSilence(PByte(aDst) + NativeUInt(read) * FNativeBpf, aFrameCount - read);
  aFramesRead := aFrameCount;
  Result := MA_SUCCESS;
end;

function TmaDevice.BackendWriteFrames (aSrc: Pointer; aFrameCount: ma_uint32; out aFramesWritten: ma_uint32): ma_result;
begin
  aFramesWritten := 0;
  if FCaptureRing = nil then
    Exit(MA_SUCCESS);
  Result := FCaptureRing.Write(aSrc, aFrameCount, aFramesWritten);
end;

procedure TmaDevice.BackendSilence (aDst: Pointer; aFrameCount: ma_uint32);
begin
  if aDst <> nil then
    FillChar(aDst^, NativeUInt(aFrameCount) * FNativeBpf, 0);
end;

procedure TmaDevice.BackendNotify (aNotification: ma_uint32);
begin
  if Assigned(FConfig.NotificationCallback) then
    FConfig.NotificationCallback(FConfig.UserData, aNotification);
end;

function TmaDevice.BackendShouldStop: Boolean;
begin
  Result := FStopFlag;
end;

function TmaDevice.BackendNativeFormat: ma_format;
begin
  Result := FNativeFormat;
end;

function TmaDevice.BackendNativeChannels: ma_uint32;
begin
  Result := FNativeChannels;
end;

{ ---------------------------------------------------------------------- }
{ TmaDeviceWorker                                                         }
{ ---------------------------------------------------------------------- }

constructor TmaDeviceWorker.Create (aDevice: TmaDevice);
begin
  FDevice := aDevice;
  inherited Create(False);
  FreeOnTerminate := False;
  { Only Windows exposes the full priority ladder in System.Classes; on POSIX
    the RTL keeps the default scheduling policy, which is what miniaudio does
    as well unless the caller raises the thread priority explicitly. }
  {$IFDEF MSWINDOWS}
  Priority := tpTimeCritical;
  {$ENDIF}
end;

procedure TmaDeviceWorker.Execute;
var
  sleepMs: ma_uint32;
begin
  sleepMs := ma_uint32((ma_uint64(FDevice.FNativeFramesPerPeriod) * 1000) div FDevice.FNativeRate) div 2;
  if sleepMs = 0 then
    sleepMs := 1;
  while (not Terminated) and (not FDevice.FStopFlag) do
  begin
    FDevice.PumpOnce;
    ma_sleep_ms(sleepMs);
  end;
end;

{ ---------------------------------------------------------------------- }
{ Public API                                                              }
{ ---------------------------------------------------------------------- }

function ma_context_init (const aConfig: ma_context_config; out aContext: TmaContext): ma_result;
begin
  aContext := TmaContext.Create(aConfig);
  if aContext = nil then
    Result := MA_OUT_OF_MEMORY
  else
    Result := MA_SUCCESS;
end;

procedure ma_context_uninit (var aContext: TmaContext);
begin
  FreeAndNil(aContext);
end;

function ma_device_init (aContext: TmaContext; const aConfig: ma_device_config; out aDevice: TmaDevice): ma_result;
var
  d: TmaDevice;
begin
  aDevice := nil;
  if aContext = nil then
    Exit(MA_INVALID_ARGS);
  if (not Assigned(aConfig.DataCallback)) and (not Assigned(aConfig.DataProc)) then
    Exit(MA_INVALID_ARGS);
  d := TmaDevice.Create;
  Result := d.InitBackend(aContext, aConfig);
  if Result <> MA_SUCCESS then
  begin
    d.Free;
    Exit;
  end;
  aDevice := d;
end;

procedure ma_device_uninit (var aDevice: TmaDevice);
begin
  if aDevice <> nil then
  begin
    aDevice.Stop;
    FreeAndNil(aDevice);
  end;
end;

function ma_device_start (aDevice: TmaDevice): ma_result;
begin
  if aDevice = nil then
    Result := MA_INVALID_ARGS
  else
    Result := aDevice.Start;
end;

function ma_device_stop (aDevice: TmaDevice): ma_result;
begin
  if aDevice = nil then
    Result := MA_INVALID_ARGS
  else
    Result := aDevice.Stop;
end;

end.
