{ ****************************************************************************** }
{ * Z.MiniAudio.Backend.Null                                                * }
{ * ------------------------------------------------------------------------ * }
{ * Null audio backend. It consumes playback data and produces silence for    * }
{ * capture at real-time pace, exactly like miniaudio's null backend.        * }
{ *                                                                          * }
{ * This backend is the reference implementation of the backend contract and   * }
{ * is used by automated tests on machines without a sound card.             * }
{ ****************************************************************************** }

unit GW.MiniAudio.Backend.Null;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Classes, SysUtils, SyncObjs, Math,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.DeviceIntf;

type
  TmaNullBackend = class;

  TmaNullThread = class(TThread)
  private
    FBackend: TmaNullBackend;
  protected
    procedure Execute; override;
  public
    constructor Create (aBackend: TmaNullBackend);
  end;

  TmaNullBackend = class (TmaDeviceBackend)
  private
    FHost: TmaDeviceHost;
    FDescriptor: ma_backend_descriptor;
    FThread: TmaNullThread;
    FStopFlag: Boolean;
    FSilence: Pointer;
    FSilenceFrames: ma_uint32;
    FScratch: Pointer;
    FScratchFrames: ma_uint32;
    FPeriodMs: ma_uint32;
    procedure FreeBuffers;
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

    property Descriptor: ma_backend_descriptor read FDescriptor;
    property Host: TmaDeviceHost read FHost;
    property StopFlag: Boolean read FStopFlag;
  end;

function ma_backend_null_create: TmaDeviceBackend;

implementation

function ma_backend_null_create: TmaDeviceBackend;
begin
  Result := TmaNullBackend.Create;
end;

{ ---------------------------------------------------------------------- }
{ TmaNullThread                                                           }
{ ---------------------------------------------------------------------- }

constructor TmaNullThread.Create (aBackend: TmaNullBackend);
begin
  FBackend := aBackend;
  inherited Create(False);
  FreeOnTerminate := False;
end;

procedure TmaNullThread.Execute;
var
  t0: ma_uint64;
  elapsedMs: ma_uint64;
  read: ma_uint32;
  written: ma_uint32;
begin
  while (not Terminated) and (not FBackend.StopFlag) do
  begin
    t0 := ma_tick_count_ms;

    if (FBackend.Descriptor.DeviceType and ma_device_type_playback) <> 0 then
    begin
      if FBackend.Host <> nil then
        FBackend.Host.BackendReadFrames(FBackend.FScratch, FBackend.FScratchFrames, read);
    end;

    if (FBackend.Descriptor.DeviceType and ma_device_type_capture) <> 0 then
    begin
      if FBackend.Host <> nil then
        FBackend.Host.BackendWriteFrames(FBackend.FSilence, FBackend.FSilenceFrames, written);
    end;

    elapsedMs := ma_tick_count_ms - t0;
    if elapsedMs < FBackend.FPeriodMs then
      ma_sleep_ms(ma_uint32(FBackend.FPeriodMs - elapsedMs));
  end;
end;

{ ---------------------------------------------------------------------- }
{ TmaNullBackend                                                          }
{ ---------------------------------------------------------------------- }

constructor TmaNullBackend.Create;
begin
  inherited Create;
  FHost := nil;
  FThread := nil;
  FStopFlag := False;
  FSilence := nil;
  FScratch := nil;
  FPeriodMs := 10;
end;

destructor TmaNullBackend.Destroy;
begin
  UninitDevice;
  inherited Destroy;
end;

function TmaNullBackend.GetName: string;
begin
  Result := 'Null';
end;

function TmaNullBackend.GetBackendId: ma_backend;
begin
  Result := ma_backend_null;
end;

function TmaNullBackend.InitDevice (aHost: TmaDeviceHost; var aDescriptor: ma_backend_descriptor): ma_result;
var
  bpf: ma_uint32;
  cb: ma_allocation_callbacks;
begin
  FHost := aHost;
  FDescriptor := aDescriptor;

  if FDescriptor.PeriodSizeInFrames = 0 then
  begin
    if FDescriptor.SampleRate = 0 then
      FDescriptor.SampleRate := 48000;
    FDescriptor.PeriodSizeInFrames := FDescriptor.SampleRate div 100;
  end;

  { Null accepts every format. }
  if FDescriptor.Format = ma_format_unknown then
    FDescriptor.Format := ma_format_f32;
  if FDescriptor.Channels = 0 then
    FDescriptor.Channels := 2;
  if FDescriptor.SampleRate = 0 then
    FDescriptor.SampleRate := 48000;
  FDescriptor.ActualDeviceId := FDescriptor.DeviceId;

  aDescriptor := FDescriptor;
  FPeriodMs := ma_uint32((ma_uint64(FDescriptor.PeriodSizeInFrames) * 1000) div FDescriptor.SampleRate);
  if FPeriodMs = 0 then
    FPeriodMs := 1;

  FillChar(cb, SizeOf(cb), 0);
  bpf := ma_get_bytes_per_frame(FDescriptor.Format, FDescriptor.Channels);
  FScratchFrames := FDescriptor.PeriodSizeInFrames;
  FSilenceFrames := FDescriptor.PeriodSizeInFrames;
  FScratch := ma_calloc(FScratchFrames, bpf, cb);
  FSilence := ma_calloc(FSilenceFrames, bpf, cb);
  if (FScratch = nil) or (FSilence = nil) then
  begin
    FreeBuffers;
    Exit(MA_OUT_OF_MEMORY);
  end;
  Result := MA_SUCCESS;
end;

procedure TmaNullBackend.FreeBuffers;
var
  cb: ma_allocation_callbacks;
begin
  FillChar(cb, SizeOf(cb), 0);
  if FScratch <> nil then
  begin
    ma_free(FScratch, cb);
    FScratch := nil;
  end;
  if FSilence <> nil then
  begin
    ma_free(FSilence, cb);
    FSilence := nil;
  end;
end;

procedure TmaNullBackend.UninitDevice;
begin
  if FThread <> nil then
  begin
    FStopFlag := True;
    FThread.Terminate;
    FThread.WaitFor;
    FreeAndNil(FThread);
  end;
  FreeBuffers;
  FHost := nil;
end;

function TmaNullBackend.Start: ma_result;
begin
  if FHost = nil then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FThread <> nil then
    Exit(MA_SUCCESS);
  FStopFlag := False;
  FThread := TmaNullThread.Create(Self);
  Result := MA_SUCCESS;
end;

function TmaNullBackend.Stop: ma_result;
begin
  if FThread = nil then
    Exit(MA_SUCCESS);
  FStopFlag := True;
  FThread.Terminate;
  FThread.WaitFor;
  FreeAndNil(FThread);
  FStopFlag := False;
  Result := MA_SUCCESS;
end;

function TmaNullBackend.Enumerate (aCapture: Boolean; var aInfos: ma_device_info_array): ma_result;
begin
  SetLength(aInfos, 1);
  FillChar(aInfos[0], SizeOf(aInfos[0]), 0);
  aInfos[0].Id.Backend := ma_backend_null;
  aInfos[0].Id.i32 := IfThen(aCapture, 1, 0);
  if aCapture then
    ma_string_to_utf8('Null Capture', @aInfos[0].Name[0], SizeOf(aInfos[0].Name))
  else
    ma_string_to_utf8('Null Playback', @aInfos[0].Name[0], SizeOf(aInfos[0].Name));
  aInfos[0].IsDefault := True;
  aInfos[0].NativeFormat := ma_format_f32;
  aInfos[0].NativeChannels := 2;
  aInfos[0].NativeSampleRate := 48000;
  Result := MA_SUCCESS;
end;

function TmaNullBackend.GetDefaultDeviceId (aCapture: Boolean; out aId: ma_device_id): ma_result;
begin
  ma_device_id_clear(aId);
  aId.Backend := ma_backend_null;
  aId.i32 := IfThen(aCapture, 1, 0);
  Result := MA_SUCCESS;
end;

end.
