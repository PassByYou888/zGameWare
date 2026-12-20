{ ****************************************************************************** }
{ * Z.MiniAudio.DeviceIntf                                                  * }
{ * ------------------------------------------------------------------------ * }
{ * The contract between the platform independent device (TmaDevice) and the  * }
{ * platform backends (WinMM, WASAPI, ALSA, CoreAudio, AAudio, Null).        * }
{ *                                                                          * }
{ * Putting the abstract classes in their own unit breaks the otherwise       * }
{ * unavoidable circular dependency:  Device -> Backend.X -> Device.          * }
{ *                                                                          * }
{ * Threading:                                                               * }
{ *   - Start() may spawn the backend's own realtime/callback thread.        * }
{ *   - That thread calls the host's BackendReadFrames (playback) or          * }
{ *     BackendWriteFrames (capture) to exchange native-format PCM with the   * }
{ *     device's ring buffer.                                                * }
{ *   - Backends must never call the application callback directly.          * }
{ ****************************************************************************** }

unit GW.MiniAudio.DeviceIntf;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils,
  GW.MiniAudio.Types;

type
  { ---------------------------------------------------------------------- }
  { Descriptor negotiated between the device and a backend.                  }
  { Format/Channels/SampleRate are in/out: the backend may adjust them to    }
  { what the endpoint really supports; the device then builds its converter   }
  { from the final values.                                                    }
  { ---------------------------------------------------------------------- }
  ma_backend_descriptor = record
    DeviceType: ma_device_type;
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    PeriodSizeInFrames: ma_uint32;
    Periods: ma_uint32;
    ShareMode: ma_share_mode;
    DeviceId: ma_device_id;
    Config: ma_device_config;   { backend specific options live here }
    { Set by the backend: the device id that was actually opened. }
    ActualDeviceId: ma_device_id;
  end;

  { ---------------------------------------------------------------------- }
  { Host interface implemented by TmaDevice.                                 }
  { ---------------------------------------------------------------------- }
  TmaDeviceHost = class
  public
    { Playback: fills aDst (native format) with up to aFrameCount frames.
      Returns MA_AT_END when the device is stopping and no more data exists. }
    function BackendReadFrames (aDst: Pointer; aFrameCount: ma_uint32; out aFramesRead: ma_uint32): ma_result; virtual; abstract;
    { Capture: consumes up to aFrameCount frames from aSrc (native format). }
    function BackendWriteFrames (aSrc: Pointer; aFrameCount: ma_uint32; out aFramesWritten: ma_uint32): ma_result; virtual; abstract;
    { Fills aDst with silence in the native format. }
    procedure BackendSilence (aDst: Pointer; aFrameCount: ma_uint32); virtual; abstract;
    { Notifications are forwarded to the application callback. }
    procedure BackendNotify (aNotification: ma_uint32); virtual;
    { True once stop has been requested; backends use it to exit loops. }
    function BackendShouldStop: Boolean; virtual; abstract;
    { Current native format, for silence generation. }
    function BackendNativeFormat: ma_format; virtual; abstract;
    function BackendNativeChannels: ma_uint32; virtual; abstract;
  end;

  { ---------------------------------------------------------------------- }
  { Backend base class.                                                      }
  { ---------------------------------------------------------------------- }
  TmaDeviceBackend = class
  public
    constructor Create; virtual;
    destructor Destroy; override;

    { Human readable backend name, e.g. 'WASAPI'. }
    function GetName: string; virtual; abstract;
    function GetBackendId: ma_backend; virtual; abstract;

    { Opens the endpoint. On success the descriptor contains the native
      format and the real period size. }
    function InitDevice (aHost: TmaDeviceHost; var aDescriptor: ma_backend_descriptor): ma_result; virtual; abstract;
    procedure UninitDevice; virtual;

    function Start: ma_result; virtual; abstract;
    function Stop: ma_result; virtual; abstract;

    { Device enumeration. aCapture selects the direction. }
    function Enumerate (aCapture: Boolean; var aInfos: ma_device_info_array): ma_result; virtual;

    { Default endpoint for the given direction, if the backend can tell. }
    function GetDefaultDeviceId (aCapture: Boolean; out aId: ma_device_id): ma_result; virtual;
  end;

  TmaDeviceBackendClass = class of TmaDeviceBackend;

{ Logs a backend level diagnostic through the shared logger. }
procedure ma_backend_log (aLevel: ma_uint32; const aMessage: string);

implementation

uses
  GW.MiniAudio.Utils;

procedure TmaDeviceHost.BackendNotify (aNotification: ma_uint32);
begin
  { Optional; devices that expose notifications override this. }
end;

constructor TmaDeviceBackend.Create;
begin
  inherited Create;
end;

destructor TmaDeviceBackend.Destroy;
begin
  inherited Destroy;
end;

procedure TmaDeviceBackend.UninitDevice;
begin
  { Nothing by default. }
end;

function TmaDeviceBackend.Enumerate (aCapture: Boolean; var aInfos: ma_device_info_array): ma_result;
begin
  SetLength(aInfos, 0);
  Result := MA_NOT_IMPLEMENTED;
end;

function TmaDeviceBackend.GetDefaultDeviceId (aCapture: Boolean; out aId: ma_device_id): ma_result;
begin
  ma_device_id_clear(aId);
  Result := MA_NOT_IMPLEMENTED;
end;

procedure ma_backend_log (aLevel: ma_uint32; const aMessage: string);
begin
  ma_log.Write(aLevel, aMessage);
end;

end.
