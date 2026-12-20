{ ****************************************************************************** }
{ * Z.MiniAudio.Backend.WASAPI                                              * }
{ * ------------------------------------------------------------------------ * }
{ * Windows Audio Session API backend (shared mode, event driven).          * }
{ *                                                                          * }
{ * WASAPI is the preferred Windows backend: it has much lower latency than  * }
{ * WinMM, follows the system sample rate without resampling surprises and   * }
{ * exposes endpoint names and default-device roles.                         * }
{ *                                                                          * }
{ * Implementation notes                                                     * }
{ *   - The COM interfaces are declared here instead of using Winapi.ActiveX  * }
{ *     so the vtable order is explicit and identical for Win32 and Win64.   * }
{ *   - Only shared mode is used; exclusive mode is a later step.            * }
{ *   - Only 32 bit IEEE float is accepted as the native format, which is    * }
{ *     what the shared-mode mixer always provides. The device layer's       * }
{ *     converter handles every other client format.                         * }
{ *   - The pump thread waits on the audio event, so no polling loop burns    * }
{ *     CPU and the callback cadence follows the endpoint period.            * }
{ ****************************************************************************** }

unit GW.MiniAudio.Backend.WASAPI;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

{$IFDEF MSWINDOWS}

uses
  SysUtils, Classes,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.DeviceIntf;

type
  TmaWASAPIPump = class;

  TmaWASAPIBackend = class (TmaDeviceBackend)
  private
    FHost: TmaDeviceHost;
    FIsPlayback: Boolean;
    FEnumerator: IUnknown;
    FDevice: IUnknown;
    FClient: IUnknown;
    FRender: IUnknown;
    FCapture: IUnknown;
    FEvent: THandle;
    FComInitialised: Boolean;
    FBufferFrames: ma_uint32;
    FPeriodFrames: ma_uint32;
    FChannels: ma_uint32;
    FSampleRate: ma_uint32;
    FScratch: Pointer;
    FPump: TmaWASAPIPump;
    FStarted: Boolean;
    FDeviceName: string;
    FDeviceId: ma_device_id;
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

    { One event driven iteration, called by the pump thread. }
    function PumpOnce: Boolean;
    { Fills the whole buffer before the client starts, so the first event
      arrives after a full period instead of an underrun. }
    procedure PrefillPlayback;
    { Creates the device enumerator on first use. Enumeration and default
      device queries can happen before any device is opened, so they cannot
      rely on InitDevice having run. }
    function EnsureEnumerator: Boolean;
  end;

  TmaWASAPIPump = class (TThread)
  private
    FBackend: TmaWASAPIBackend;
  protected
    procedure Execute; override;
  public
    constructor Create (aBackend: TmaWASAPIBackend);
  end;

function ma_wasapi_backend_create: TmaDeviceBackend;

{$ENDIF}

implementation

{$IFDEF MSWINDOWS}

uses
  {$IFDEF FPC}
  Windows;
  {$ELSE}
  Winapi.Windows;
  {$ENDIF}

const
  { HRESULT values are declared locally so the unit does not depend on the
    ActiveX unit being in scope. }
  MA_S_OK = HResult(0);
  MA_S_FALSE = HResult(1);

  CLSID_MMDeviceEnumerator: TGUID = '{BCDE0395-E52F-467C-8E3D-C4579291692E}';
  IID_IMMDeviceEnumerator: TGUID = '{A95664D2-9614-4F35-A746-DE8DB63617E6}';
  IID_IMMDevice: TGUID = '{D666063F-1587-4E43-81F1-B948E807363F}';
  IID_IMMDeviceCollection: TGUID = '{0BD7A1BE-7A1A-44DB-8397-CC5392387B5E}';
  IID_IAudioClient: TGUID = '{1CB9AD4C-DBFA-4C32-B178-C2F568A703B2}';
  IID_IAudioRenderClient: TGUID = '{F294ACFC-3146-4483-A7BF-ADDCA7C260E2}';
  IID_IAudioCaptureClient: TGUID = '{C8ADBD64-E71E-48A0-A4DE-185C395CD317}';
  IID_IPropertyStore: TGUID = '{886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99}';

  PKEY_Device_FriendlyName: TGUID = '{A45C254E-DF1C-4EFD-8020-67D146A850E0}';

  { KSDATAFORMAT_SUBTYPE_IEEE_FLOAT, used as the SubFormat of WAVEFORMATEXTENSIBLE. }
  KSDATAFORMAT_SUBTYPE_IEEE_FLOAT: TGUID = '{00000003-0000-0010-8000-00AA00389B71}';

  eRender = 0;
  eCapture = 1;
  eConsole = 0;
  DEVICE_STATE_ACTIVE = 1;
  STGM_READ = 0;
  CLSCTX_ALL_ = $17;
  COINIT_MULTITHREADED_ = 0;
  AUDCLNT_SHAREMODE_SHARED = 0;
  AUDCLNT_STREAMFLAGS_EVENTCALLBACK = $00040000;
  WAVE_FORMAT_IEEE_FLOAT_ = 3;
  WAVE_FORMAT_EXTENSIBLE_ = 65534;
  AUDCLNT_BUFFERFLAGS_SILENT = 2;
  REFTIMES_PER_SEC = 10000000;

type
  PGUID = ^TGUID;

  { WAVEFORMATEX without the packed suffix: the device layer already aligns
    everything to 8 bytes and this is what WASAPI expects. }
  PWaveFormatEx = ^TWaveFormatEx;
  TWaveFormatEx = record
    wFormatTag: Word;
    nChannels: Word;
    nSamplesPerSec: DWORD;
    nAvgBytesPerSec: DWORD;
    nBlockAlign: Word;
    wBitsPerSample: Word;
    cbSize: Word;
  end;

  { WAVEFORMATEXTENSIBLE: shared mode reports the mix format with this wrapper,
    and the real sample type lives in SubFormat. }
  PWaveFormatExtensible = ^TWaveFormatExtensible;
  { Must stay packed: without it the compiler pads WAVEFORMATEX to 20 bytes and
    SubFormat lands in the wrong place. }
  TWaveFormatExtensible = packed record
    Format: TWaveFormatEx;
    wValidBitsPerSample: Word;
    dwChannelMask: DWORD;
    SubFormat: TGUID;
  end;

  TPropertyKey = record
    fmtid: TGUID;
    pid: DWORD;
  end;

  { PROPVARIANT is 24 bytes on both x86 and x64 in this layout: 8 bytes of
    header followed by a 16 byte union big enough for every type we read. }
  TPropVariant = record
    vt: Word;
    r1, r2, r3: Word;
    data: array [0 .. 15] of Byte;
  end;

  IMMDevice = interface(IUnknown)
    ['{D666063F-1587-4E43-81F1-B948E807363F}']
    function Activate (const aIid: TGUID; aClsCtx: DWORD; aParams: Pointer; out aInterface: IUnknown): HResult; stdcall;
    function OpenPropertyStore (aAccess: DWORD; out aStore: IUnknown): HResult; stdcall;
    function GetId (out aId: PWideChar): HResult; stdcall;
    function GetState (out aState: DWORD): HResult; stdcall;
  end;

  IMMDeviceCollection = interface(IUnknown)
    ['{0BD7A1BE-7A1A-44DB-8397-CC5392387B5E}']
    function GetCount (out aCount: UINT): HResult; stdcall;
    function Item (aIndex: UINT; out aDevice: IMMDevice): HResult; stdcall;
  end;

  IMMDeviceEnumerator = interface(IUnknown)
    ['{A95664D2-9614-4F35-A746-DE8DB63617E6}']
    function EnumAudioEndpoints (aFlow: Integer; aStateMask: DWORD; out aCollection: IMMDeviceCollection): HResult; stdcall;
    function GetDefaultAudioEndpoint (aFlow, aRole: Integer; out aDevice: IMMDevice): HResult; stdcall;
    function GetDevice (const aId: PWideChar; out aDevice: IMMDevice): HResult; stdcall;
    function RegisterEndpointNotificationCallback (aClient: IUnknown): HResult; stdcall;
    function UnregisterEndpointNotificationCallback (aClient: IUnknown): HResult; stdcall;
  end;

  IPropertyStore = interface(IUnknown)
    ['{886D8EEB-8CF2-4446-8D02-CDBA1DBDCF99}']
    function GetCount (out aCount: DWORD): HResult; stdcall;
    function GetAt (aIndex: DWORD; out aKey: TPropertyKey): HResult; stdcall;
    function GetValue (const aKey: TPropertyKey; out aValue: TPropVariant): HResult; stdcall;
    function SetValue (const aKey: TPropertyKey; const aValue: TPropVariant): HResult; stdcall;
    function Commit: HResult; stdcall;
  end;

  IAudioClient = interface(IUnknown)
    ['{1CB9AD4C-DBFA-4C32-B178-C2F568A703B2}']
    function Initialize (aShareMode: Integer; aStreamFlags: DWORD; aBufferDuration, aPeriodicity: Int64;
      aFormat: PWaveFormatEx; aSessionGuid: PGUID): HResult; stdcall;
    function GetBufferSize (out aFrames: UINT): HResult; stdcall;
    function GetStreamLatency (out aLatency: Int64): HResult; stdcall;
    function GetCurrentPadding (out aPadding: UINT): HResult; stdcall;
    function IsFormatSupported (aShareMode: Integer; aFormat: PWaveFormatEx; out aClosest: PWaveFormatEx): HResult; stdcall;
    function GetMixFormat (out aFormat: PWaveFormatEx): HResult; stdcall;
    function GetDevicePeriod (out aDefault, aMinimum: Int64): HResult; stdcall;
    function Start: HResult; stdcall;
    function Stop: HResult; stdcall;
    function Reset: HResult; stdcall;
    function SetEventHandle (aEvent: THandle): HResult; stdcall;
    function GetService (const aIid: TGUID; out aService: IUnknown): HResult; stdcall;
  end;

  IAudioRenderClient = interface(IUnknown)
    ['{F294ACFC-3146-4483-A7BF-ADDCA7C260E2}']
    function GetBuffer (aFrames: UINT; out aData: PByte): HResult; stdcall;
    function ReleaseBuffer (aFrames: UINT; aFlags: DWORD): HResult; stdcall;
  end;

  IAudioCaptureClient = interface(IUnknown)
    ['{C8ADBD64-E71E-48A0-A4DE-185C395CD317}']
    function GetBuffer (out aData: PByte; out aFrames: UINT; out aFlags: DWORD;
      out aDevicePosition, aQpcPosition: UInt64): HResult; stdcall;
    function ReleaseBuffer (aFrames: UINT): HResult; stdcall;
    function GetNextPacketSize (out aFrames: UINT): HResult; stdcall;
  end;

function CoInitializeEx (aReserved: Pointer; aCoInit: DWORD): HResult; stdcall;
  external 'ole32.dll' name 'CoInitializeEx';
procedure CoUninitialize; stdcall; external 'ole32.dll' name 'CoUninitialize';
function CoCreateInstance (const aClsid: TGUID; aUnkOuter: IUnknown; aClsCtx: DWORD;
  const aIid: TGUID; out aInstance: IUnknown): HResult; stdcall;
  external 'ole32.dll' name 'CoCreateInstance';
procedure CoTaskMemFree (aPtr: Pointer); stdcall; external 'ole32.dll' name 'CoTaskMemFree';
function PropVariantClear (var aValue: TPropVariant): HResult; stdcall;
  external 'ole32.dll' name 'PropVariantClear';

{ ---------------------------------------------------------------------- }
{ Helpers                                                                }
{ ---------------------------------------------------------------------- }

function ma_wasapi_format (aChannels, aRate: ma_uint32): TWaveFormatEx;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.wFormatTag := WAVE_FORMAT_IEEE_FLOAT_;
  Result.nChannels := Word(aChannels);
  Result.nSamplesPerSec := aRate;
  Result.wBitsPerSample := 32;
  Result.nBlockAlign := Word(aChannels * 4);
  Result.nAvgBytesPerSec := aRate * Result.nBlockAlign;
  Result.cbSize := 0;
end;

procedure ma_set_info_name (var aDst: ma_name256; const aName: string);
var
  u: UTF8String;
  n: Integer;
begin
  FillChar(aDst, SizeOf(aDst), 0);
  u := UTF8String(aName);
  n := Length(u);
  if n > SizeOf(aDst) - 1 then
    n := SizeOf(aDst) - 1;
  if n > 0 then
    Move(u[1], aDst[0], n);
end;

{ True when the format is 32-bit IEEE float, either reported as plain 3 or
  wrapped in WAVEFORMATEXTENSIBLE (the usual case in shared mode). The
  sub-format is read by raw offset because the compiler pads a nested
  WAVEFORMATEX to 20 bytes, which would shift the GUID by two bytes. }
function ma_wasapi_is_float32 (aFormat: PWaveFormatEx): Boolean;
var
  sub: TGUID;
begin
  Result := False;
  if aFormat = nil then
    Exit;
  if aFormat.wBitsPerSample <> 32 then
    Exit;
  if aFormat.wFormatTag = WAVE_FORMAT_IEEE_FLOAT_ then
    Exit(True);
  if (aFormat.wFormatTag = WAVE_FORMAT_EXTENSIBLE_) and (aFormat.cbSize >= 22) then
  begin
    Move(PByte(aFormat)[24], sub, SizeOf(sub));
    Result := IsEqualGUID(sub, KSDATAFORMAT_SUBTYPE_IEEE_FLOAT);
  end;
end;
{ Reads the friendly name of an endpoint; falls back to the endpoint id. }
function ma_wasapi_device_name (const aDevice: IMMDevice): string;
var
  store: IUnknown;
  props: IPropertyStore;
  key: TPropertyKey;
  pv: TPropVariant;
  idPtr: PWideChar;
begin
  Result := '';
  if aDevice = nil then
    Exit;
  if aDevice.OpenPropertyStore(STGM_READ, store) = MA_S_OK then
  begin
    if store.QueryInterface(IID_IPropertyStore, props) = MA_S_OK then
    begin
      key.fmtid := PKEY_Device_FriendlyName;
      key.pid := 14;
      FillChar(pv, SizeOf(pv), 0);
      if props.GetValue(key, pv) = MA_S_OK then
      begin
        if (pv.vt = 31) and (pv.data[0] <> 0) then
          Result := string(PPWideChar(@pv.data[0])^);  { VT_LPWSTR }
        PropVariantClear(pv);
      end;
    end;
  end;
  if Result = '' then
  begin
    idPtr := nil;
    if aDevice.GetId(idPtr) = MA_S_OK then
    begin
      Result := string(idPtr);
      CoTaskMemFree(idPtr);
    end;
  end;
end;

procedure ma_id_from_wide (var aId: ma_device_id; const aText: string);
begin
  ma_device_id_clear(aId);
  aId.Backend := ma_backend_wasapi;
  ma_string_to_utf8(aText, PAnsiChar(@aId.Blob[0]), SizeOf(aId.Blob));
end;

{ ---------------------------------------------------------------------- }
{ Pump                                                                   }
{ ---------------------------------------------------------------------- }

constructor TmaWASAPIPump.Create (aBackend: TmaWASAPIBackend);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FBackend := aBackend;
end;

procedure TmaWASAPIPump.Execute;
begin
  CoInitializeEx(nil, COINIT_MULTITHREADED_);
  try
    while (not Terminated) and FBackend.PumpOnce do
      ;
  except
    on E: Exception do
      ma_backend_log(ma_log_level_error, 'wasapi: pump died: ' + E.ClassName + ': ' + E.Message);
  end;
  CoUninitialize;
end;

{ ---------------------------------------------------------------------- }
{ Backend                                                                }
{ ---------------------------------------------------------------------- }

constructor TmaWASAPIBackend.Create;
begin
  inherited Create;
  FEvent := 0;
end;

destructor TmaWASAPIBackend.Destroy;
begin
  UninitDevice;
  inherited Destroy;
end;

function TmaWASAPIBackend.GetName: string;
begin
  Result := 'WASAPI';
end;

function TmaWASAPIBackend.GetBackendId: ma_backend;
begin
  Result := ma_backend_wasapi;
end;

function TmaWASAPIBackend.InitDevice (aHost: TmaDeviceHost; var aDescriptor: ma_backend_descriptor): ma_result;
var
  hr: HResult;
  enumerator: IMMDeviceEnumerator;
  collection: IMMDeviceCollection;
  device: IMMDevice;
  client: IAudioClient;
  wfx: TWaveFormatEx;
  closest: PWaveFormatEx;
  usedFormat: PWaveFormatEx;
  defaultPeriod, minPeriod, bufferDuration: Int64;
  deviceIdPtr: PWideChar;
  devIdWide: string;
  i, count: Integer;
begin
  FHost := aHost;
  FIsPlayback := (aDescriptor.DeviceType and ma_device_type_playback) <> 0;
  Result := MA_FAILED_TO_OPEN_BACKEND_DEVICE;

  if not EnsureEnumerator then
    Exit;
  if FEnumerator.QueryInterface(IID_IMMDeviceEnumerator, enumerator) <> MA_S_OK then
    Exit;

  { Resolve the endpoint: an explicit device id wins, otherwise the default. }
  device := nil;
  devIdWide := '';
  if aDescriptor.DeviceId.Backend = ma_backend_wasapi then
    devIdWide := ma_utf8_to_string(PAnsiChar(@aDescriptor.DeviceId.Blob[0]));
  if devIdWide <> '' then
  begin
    if enumerator.GetDevice(PWideChar(devIdWide), device) <> MA_S_OK then
      device := nil;
  end;
  if device = nil then
  begin
    if FIsPlayback then
      hr := enumerator.GetDefaultAudioEndpoint(eRender, eConsole, device)
    else
      hr := enumerator.GetDefaultAudioEndpoint(eCapture, eConsole, device);
    if hr <> MA_S_OK then
      Exit;
  end;
  FDevice := device;
  FDeviceName := ma_wasapi_device_name(device);
  deviceIdPtr := nil;
  if device.GetId(deviceIdPtr) = MA_S_OK then
  begin
    ma_id_from_wide(FDeviceId, string(deviceIdPtr));
    CoTaskMemFree(deviceIdPtr);
  end;

  if device.Activate(IID_IAudioClient, CLSCTX_ALL_, nil, FClient) <> MA_S_OK then
    Exit;
  if FClient.QueryInterface(IID_IAudioClient, client) <> MA_S_OK then
    Exit;

  { Shared mode always mixes to float32. Ask for the client rate; when the
    endpoint refuses it, fall back to the endpoint mix format so the device
    layer can still open the device and convert. }
  wfx := ma_wasapi_format(aDescriptor.Channels, aDescriptor.SampleRate);
  closest := nil;
  usedFormat := nil;
  hr := client.IsFormatSupported(AUDCLNT_SHAREMODE_SHARED, @wfx, closest);
  if hr = MA_S_OK then
    usedFormat := @wfx
  else
  begin
    if closest = nil then
    begin
      if client.GetMixFormat(closest) <> MA_S_OK then
        Exit(MA_FORMAT_NOT_SUPPORTED);
    end;
    if not ma_wasapi_is_float32(closest) then
      Exit(MA_FORMAT_NOT_SUPPORTED);
    usedFormat := closest;
  end;
  { The endpoint may have a fixed rate (very common on HDMI and Bluetooth). }
  aDescriptor.SampleRate := usedFormat.nSamplesPerSec;
  aDescriptor.Channels := usedFormat.nChannels;

  client.GetDevicePeriod(defaultPeriod, minPeriod);
  if aDescriptor.PeriodSizeInFrames = 0 then
    aDescriptor.PeriodSizeInFrames := ma_uint32((UInt64(defaultPeriod) * aDescriptor.SampleRate) div REFTIMES_PER_SEC);
  if aDescriptor.Periods < 2 then
    aDescriptor.Periods := 2;
  if aDescriptor.Periods > 8 then
    aDescriptor.Periods := 8;

  bufferDuration := Int64(aDescriptor.PeriodSizeInFrames) * aDescriptor.Periods * REFTIMES_PER_SEC div aDescriptor.SampleRate;
  hr := client.Initialize(AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
    bufferDuration, 0, usedFormat, nil);
  if closest <> nil then
    CoTaskMemFree(closest);
  if hr <> MA_S_OK then
  begin
    ma_backend_log(ma_log_level_error, Format('WASAPI Initialize failed: 0x%.8x', [hr]));
    Exit;
  end;
  ma_backend_log(ma_log_level_verbose, 'WASAPI: client initialized');

  FEvent := CreateEvent(nil, False, False, nil);
  if FEvent = 0 then
    Exit(MA_ERROR);
  if client.SetEventHandle(FEvent) <> MA_S_OK then
    Exit(MA_FAILED_TO_OPEN_BACKEND_DEVICE);

  if client.GetBufferSize(FBufferFrames) <> MA_S_OK then
    Exit(MA_FAILED_TO_OPEN_BACKEND_DEVICE);
  FPeriodFrames := aDescriptor.PeriodSizeInFrames;
  if FPeriodFrames > FBufferFrames then
    FPeriodFrames := FBufferFrames;
  FChannels := aDescriptor.Channels;
  FSampleRate := aDescriptor.SampleRate;
  FScratch := ma_malloc(NativeUInt(FPeriodFrames) * FChannels * 4, ma_allocation_callbacks_init);
  if FScratch = nil then
    Exit(MA_OUT_OF_MEMORY);

  if FIsPlayback then
  begin
    if client.GetService(IID_IAudioRenderClient, FRender) <> MA_S_OK then
      Exit(MA_FAILED_TO_OPEN_BACKEND_DEVICE);
  end
  else
  begin
    if client.GetService(IID_IAudioCaptureClient, FCapture) <> MA_S_OK then
      Exit(MA_FAILED_TO_OPEN_BACKEND_DEVICE);
  end;

  aDescriptor.Format := ma_format_f32;
  aDescriptor.Channels := FChannels;
  aDescriptor.SampleRate := FSampleRate;
  aDescriptor.PeriodSizeInFrames := FPeriodFrames;
  aDescriptor.Periods := aDescriptor.Periods;
  aDescriptor.ActualDeviceId := FDeviceId;
  Result := MA_SUCCESS;
  ma_backend_log(ma_log_level_info, Format('WASAPI: opened "%s" %d Hz %d ch, buffer %d frames',
    [FDeviceName, FSampleRate, FChannels, FBufferFrames]));
end;

procedure TmaWASAPIBackend.UninitDevice;
begin
  Stop;
  FRender := nil;
  FCapture := nil;
  FClient := nil;
  FDevice := nil;
  FEnumerator := nil;
  if FEvent <> 0 then
  begin
    CloseHandle(FEvent);
    FEvent := 0;
  end;
  if FScratch <> nil then
  begin
    ma_free(FScratch, ma_allocation_callbacks_init);
    FScratch := nil;
  end;
  if FComInitialised then
  begin
    CoUninitialize;
    FComInitialised := False;
  end;
end;

function TmaWASAPIBackend.Start: ma_result;
var
  client: IAudioClient;
  hr: HResult;
begin
  if FClient = nil then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FStarted then
    Exit(MA_SUCCESS);
  if FClient.QueryInterface(IID_IAudioClient, client) <> MA_S_OK then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FIsPlayback then
    PrefillPlayback;
  hr := client.Start;
  if hr <> MA_S_OK then
  begin
    ma_backend_log(ma_log_level_error, Format('WASAPI Start failed: 0x%.8x', [hr]));
    Exit(MA_FAILED_TO_START_BACKEND_DEVICE);
  end;
  FPump := TmaWASAPIPump.Create(Self);
  FPump.Start;
  FStarted := True;
  Result := MA_SUCCESS;
end;

function TmaWASAPIBackend.Stop: ma_result;
var
  client: IAudioClient;
begin
  Result := MA_SUCCESS;
  if not FStarted then
    Exit;
  FStarted := False;
  if FPump <> nil then
  begin
    FPump.Terminate;
    if FEvent <> 0 then
      SetEvent(FEvent);
    FPump.WaitFor;
    FreeAndNil(FPump);
  end;
  if FClient.QueryInterface(IID_IAudioClient, client) = MA_S_OK then
  begin
    client.Stop;
    client.Reset;
  end;
end;

{ Pulls as many periods as the endpoint will accept before playback starts. }
procedure TmaWASAPIBackend.PrefillPlayback;
var
  client: IAudioClient;
  render: IAudioRenderClient;
  padding, writable: UINT;
  data: PByte;
  got: ma_uint32;
  p: PByte;
begin
  if FClient.QueryInterface(IID_IAudioClient, client) <> MA_S_OK then
    Exit;
  render := nil;
  if (FRender = nil) or (FRender.QueryInterface(IID_IAudioRenderClient, render) <> MA_S_OK) then
    Exit;
  if render = nil then
    Exit;
  while True do
  begin
    if client.GetCurrentPadding(padding) <> MA_S_OK then
      Exit;
    if FBufferFrames <= padding then
      Exit;
    writable := FBufferFrames - padding;
    if writable > FPeriodFrames then
      writable := FPeriodFrames;
    data := nil;
    if render.GetBuffer(writable, data) <> MA_S_OK then
      Exit;
    got := 0;
    if FHost <> nil then
      FHost.BackendReadFrames(data, writable, got);
    if got < writable then
    begin
      p := data;
      FillChar(p[NativeUInt(got) * FChannels * 4], NativeUInt(writable - got) * FChannels * 4, 0);
    end;
    render.ReleaseBuffer(writable, 0);
  end;
end;

function TmaWASAPIBackend.PumpOnce: Boolean;
var
  client: IAudioClient;
  render: IAudioRenderClient;
  capture: IAudioCaptureClient;
  padding, writable, frames, flags, nextPacket: UINT;
  data: PByte;
  got: ma_uint32;
  hr: HResult;
  pos, qpc: UInt64;
  p: PByte;
begin
  Result := True;
  if FClient = nil then
    Exit(False);
  if (FHost <> nil) and FHost.BackendShouldStop then
    Exit(False);

  WaitForSingleObject(FEvent, 100);
  if FClient.QueryInterface(IID_IAudioClient, client) <> MA_S_OK then
    Exit(False);

  if FIsPlayback then
  begin
    if client.GetCurrentPadding(padding) <> MA_S_OK then
      Exit(True);
    if FBufferFrames <= padding then
      Exit(True);
    writable := FBufferFrames - padding;
    if writable > FPeriodFrames then
      writable := FPeriodFrames;
    render := nil;
    if (FRender = nil) or (FRender.QueryInterface(IID_IAudioRenderClient, render) <> MA_S_OK) then
      Exit(False);
    data := nil;
    if render.GetBuffer(writable, data) <> MA_S_OK then
      Exit(True);
    got := 0;
    FHost.BackendReadFrames(data, writable, got);
    if got < writable then
    begin
      p := data;
      FillChar(p[NativeUInt(got) * FChannels * 4], NativeUInt(writable - got) * FChannels * 4, 0);
    end;
    render.ReleaseBuffer(writable, 0);
  end
  else
  begin
    if FClient.QueryInterface(IID_IAudioCaptureClient, capture) <> MA_S_OK then
      Exit(False);
    if capture.GetNextPacketSize(nextPacket) <> MA_S_OK then
      Exit(True);
    while nextPacket > 0 do
    begin
      data := nil;
      frames := 0;
      flags := 0;
      hr := capture.GetBuffer(data, frames, flags, pos, qpc);
      if hr <> MA_S_OK then
        Break;
      if (frames > 0) and ((flags and AUDCLNT_BUFFERFLAGS_SILENT) = 0) and (data <> nil) then
        FHost.BackendWriteFrames(data, frames, got);
      capture.ReleaseBuffer(frames);
      if capture.GetNextPacketSize(nextPacket) <> MA_S_OK then
        Break;
    end;
  end;
end;

function TmaWASAPIBackend.EnsureEnumerator: Boolean;
var
  hr: HResult;
begin
  if FEnumerator <> nil then
    Exit(True);
  hr := CoInitializeEx(nil, COINIT_MULTITHREADED_);
  if (hr = MA_S_OK) or (hr = MA_S_FALSE) then
    FComInitialised := True;
  hr := CoCreateInstance(CLSID_MMDeviceEnumerator, nil, CLSCTX_ALL_,
    IID_IMMDeviceEnumerator, FEnumerator);
  Result := (hr = MA_S_OK) and (FEnumerator <> nil);
end;

function TmaWASAPIBackend.Enumerate (aCapture: Boolean; var aInfos: ma_device_info_array): ma_result;
var
  enumerator: IMMDeviceEnumerator;
  collection: IMMDeviceCollection;
  device: IMMDevice;
  count, i: UINT;
  idPtr: PWideChar;
  flow: Integer;
begin
  SetLength(aInfos, 0);
  if not EnsureEnumerator then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FEnumerator.QueryInterface(IID_IMMDeviceEnumerator, enumerator) <> MA_S_OK then
    Exit(MA_ERROR);
  if aCapture then
    flow := eCapture
  else
    flow := eRender;
  if enumerator.EnumAudioEndpoints(flow, DEVICE_STATE_ACTIVE, collection) <> MA_S_OK then
    Exit(MA_ERROR);
  if collection.GetCount(count) <> MA_S_OK then
    Exit(MA_ERROR);
  SetLength(aInfos, count);
  { count is unsigned, so a descending bound of count-1 would underflow when the
    endpoint list is empty; walk upwards instead. }
  i := 0;
  while i < count do
  begin
    device := nil;
    ma_device_id_clear(aInfos[i].Id);
    aInfos[i].Id.Backend := ma_backend_wasapi;
    aInfos[i].IsDefault := False;
    aInfos[i].NativeFormat := ma_format_f32;
    aInfos[i].NativeChannels := 2;
    aInfos[i].NativeSampleRate := 48000;
    if collection.Item(i, device) = MA_S_OK then
    begin
      idPtr := nil;
      if device.GetId(idPtr) = MA_S_OK then
      begin
        ma_id_from_wide(aInfos[i].Id, string(idPtr));
        CoTaskMemFree(idPtr);
      end;
      ma_set_info_name(aInfos[i].Name, ma_wasapi_device_name(device));
    end
    else
      ma_backend_log(ma_log_level_warning, Format('WASAPI: endpoint %d could not be opened', [Integer(i)]));
    Inc(i);
  end;
  Result := MA_SUCCESS;
  enumerator := nil;
  collection := nil;
  device := nil;
end;

function TmaWASAPIBackend.GetDefaultDeviceId (aCapture: Boolean; out aId: ma_device_id): ma_result;
var
  enumerator: IMMDeviceEnumerator;
  device: IMMDevice;
  idPtr: PWideChar;
begin
  ma_device_id_clear(aId);
  aId.Backend := ma_backend_wasapi;
  if not EnsureEnumerator then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FEnumerator.QueryInterface(IID_IMMDeviceEnumerator, enumerator) <> MA_S_OK then
    Exit(MA_ERROR);
  if aCapture then
  begin
    if enumerator.GetDefaultAudioEndpoint(eCapture, eConsole, device) <> MA_S_OK then
      Exit(MA_NO_DEVICE);
  end
  else
  begin
    if enumerator.GetDefaultAudioEndpoint(eRender, eConsole, device) <> MA_S_OK then
      Exit(MA_NO_DEVICE);
  end;
  idPtr := nil;
  if device.GetId(idPtr) = MA_S_OK then
  begin
    ma_id_from_wide(aId, string(idPtr));
    CoTaskMemFree(idPtr);
  end;
  Result := MA_SUCCESS;
end;

function ma_wasapi_backend_create: TmaDeviceBackend;
begin
  Result := TmaWASAPIBackend.Create;
end;

{$ENDIF}

end.
