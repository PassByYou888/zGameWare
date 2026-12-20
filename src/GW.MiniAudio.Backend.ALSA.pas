{ ****************************************************************************** }
{ * Z.MiniAudio.Backend.ALSA                                                * }
{ * ------------------------------------------------------------------------ * }
{ * Linux ALSA backend (libasound.so.2).                                     * }
{ *                                                                          * }
{ * The endpoint is opened in blocking mode and driven by a backend thread   * }
{ * that writes or reads whole periods. snd_pcm_recover() handles the usual  * }
{ * EPIPE (underrun) and ESTRPIPE conditions transparently, matching what    * }
{ * miniaudio does in its ALSA backend.                                      * }
{ *                                                                          * }
{ * Only the small subset of the ALSA API that the device layer needs is      * }
{ * bound here; symbols are resolved at load time from asound.so.2.          * }
{ ****************************************************************************** }

unit GW.MiniAudio.Backend.ALSA;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

{$IFDEF LINUX}

uses
  SysUtils, Classes,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.DeviceIntf;

type
  TmaALSAPump = class;

  TmaALSABackend = class (TmaDeviceBackend)
  private
    FHost: TmaDeviceHost;
    FIsPlayback: Boolean;
    FPcm: Pointer;
    FPeriodFrames: ma_uint32;
    FPeriods: ma_uint32;
    FBpf: ma_uint32;
    FScratch: Pointer;
    FPump: TmaALSAPump;
    FStarted: Boolean;
    FNativeFormat: ma_format;
    FNativeChannels: ma_uint32;
    FNativeRate: ma_uint32;
    FPcmName: string;
    procedure CloseEndpoint;
    function OpenEndpoint (var aDescriptor: ma_backend_descriptor): ma_result;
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

    { Called by the pump thread. Writes or reads one period, returns False on
      an unrecoverable error. }
    function PumpOnce: Boolean;
  end;

  TmaALSAPump = class (TThread)
  private
    FBackend: TmaALSABackend;
  protected
    procedure Execute; override;
  public
    constructor Create (aBackend: TmaALSABackend);
  end;

function ma_alsa_backend_create: TmaDeviceBackend;

{$ENDIF}

implementation

{$IFDEF LINUX}

uses
  GW.MiniAudio.Convert;

const
  SND_PCM_STREAM_PLAYBACK = 0;
  SND_PCM_STREAM_CAPTURE  = 1;
  SND_PCM_ACCESS_RW_INTERLEAVED = 3;
  SND_PCM_FORMAT_U8     = 1;
  SND_PCM_FORMAT_S16_LE = 2;
  SND_PCM_FORMAT_S24_3LE = 32;
  SND_PCM_FORMAT_S32_LE = 10;
  SND_PCM_FORMAT_FLOAT_LE = 14;
  SND_PCM_NONBLOCK = 1;

function snd_pcm_open (var aPcm: Pointer; const aName: PAnsiChar; aStream, aMode: Integer): Integer; cdecl;
  external 'asound.so.2' name 'snd_pcm_open';
function snd_pcm_close (aPcm: Pointer): Integer; cdecl;
  external 'asound.so.2' name 'snd_pcm_close';
function snd_pcm_set_params (aPcm: Pointer; aFormat, aAccess, aChannels: Integer;
  aRate: Cardinal; aSoftResample, aLatency: Cardinal): Integer; cdecl;
  external 'asound.so.2' name 'snd_pcm_set_params';
function snd_pcm_writei (aPcm: Pointer; aBuf: Pointer; aFrames: NativeUInt): NativeInt; cdecl;
  external 'asound.so.2' name 'snd_pcm_writei';
function snd_pcm_readi (aPcm: Pointer; aBuf: Pointer; aFrames: NativeUInt): NativeInt; cdecl;
  external 'asound.so.2' name 'snd_pcm_readi';
function snd_pcm_recover (aPcm: Pointer; aErr: Integer; aSilent: Integer): Integer; cdecl;
  external 'asound.so.2' name 'snd_pcm_recover';
function snd_pcm_drain (aPcm: Pointer): Integer; cdecl;
  external 'asound.so.2' name 'snd_pcm_drain';
function snd_pcm_drop (aPcm: Pointer): Integer; cdecl;
  external 'asound.so.2' name 'snd_pcm_drop';
function snd_pcm_prepare (aPcm: Pointer): Integer; cdecl;
  external 'asound.so.2' name 'snd_pcm_prepare';
function snd_strerror (aErr: Integer): PAnsiChar; cdecl;
  external 'asound.so.2' name 'snd_strerror';

{ --- device name hints ---------------------------------------------------- }
type
  PPsnd_device_name_hint = ^Pointer;
function snd_device_name_hint (aCard: Integer; const aIface: PAnsiChar; var aHints: Pointer): Integer; cdecl;
  external 'asound.so.2' name 'snd_device_name_hint';
function snd_device_name_free_hint (aHints: Pointer): Integer; cdecl;
  external 'asound.so.2' name 'snd_device_name_free_hint';
function snd_device_name_get_hint (const aHint: Pointer; const aId: PAnsiChar): PAnsiChar; cdecl;
  external 'asound.so.2' name 'snd_device_name_get_hint';

function ma_alsa_format (aFormat: ma_format): Integer;
begin
  case aFormat of
    ma_format_u8:  Result := SND_PCM_FORMAT_U8;
    ma_format_s16: Result := SND_PCM_FORMAT_S16_LE;
    ma_format_s24: Result := SND_PCM_FORMAT_S24_3LE;
    ma_format_s32: Result := SND_PCM_FORMAT_S32_LE;
    ma_format_f32: Result := SND_PCM_FORMAT_FLOAT_LE;
  else
    Result := -1;
  end;
end;

constructor TmaALSABackend.Create;
begin
  inherited Create;
  FPcm := nil;
  FScratch := nil;
  FNativeFormat := ma_format_s16;
end;

destructor TmaALSABackend.Destroy;
begin
  UninitDevice;
  inherited Destroy;
end;

function TmaALSABackend.GetName: string;
begin
  Result := 'ALSA';
end;

function TmaALSABackend.GetBackendId: ma_backend;
begin
  Result := ma_backend_alsa;
end;

function TmaALSABackend.InitDevice (aHost: TmaDeviceHost; var aDescriptor: ma_backend_descriptor): ma_result;
begin
  FHost := aHost;
  FIsPlayback := (aDescriptor.DeviceType and ma_device_type_playback) <> 0;
  Result := OpenEndpoint(aDescriptor);
  if Result <> MA_SUCCESS then
    CloseEndpoint;
end;

function TmaALSABackend.OpenEndpoint (var aDescriptor: ma_backend_descriptor): ma_result;
var
  err: Integer;
  fmt: ma_format;
  streams: Integer;
  latencyUs: Cardinal;
begin
  FPcmName := 'default';
  if aDescriptor.DeviceId.Backend = ma_backend_alsa then
    FPcmName := ma_utf8_to_string(@aDescriptor.DeviceId.Blob[0]);
  if FPcmName = '' then
    FPcmName := 'default';

  fmt := aDescriptor.Format;
  if ma_alsa_format(fmt) < 0 then
    fmt := ma_format_s16;
  if aDescriptor.PeriodSizeInFrames < 32 then
    aDescriptor.PeriodSizeInFrames := 32;
  if aDescriptor.Periods < 2 then
    aDescriptor.Periods := 2;
  if aDescriptor.Periods > 8 then
    aDescriptor.Periods := 8;

  if FIsPlayback then
    streams := SND_PCM_STREAM_PLAYBACK
  else
    streams := SND_PCM_STREAM_CAPTURE;

  err := snd_pcm_open(FPcm, PAnsiChar(AnsiString(FPcmName)), streams, 0);
  if err < 0 then
  begin
    ma_backend_log(ma_log_level_error, Format('ALSA open "%s" failed: %s', [FPcmName, string(snd_strerror(err))]));
    Exit(MA_FAILED_TO_OPEN_BACKEND_DEVICE);
  end;

  { Request the whole period as latency so ALSA configures a matching buffer. }
  latencyUs := Cardinal((UInt64(aDescriptor.PeriodSizeInFrames) * aDescriptor.Periods * 1000000) div aDescriptor.SampleRate);
  err := snd_pcm_set_params(FPcm, ma_alsa_format(fmt), SND_PCM_ACCESS_RW_INTERLEAVED,
    aDescriptor.Channels, aDescriptor.SampleRate, 1, latencyUs);
  if err < 0 then
  begin
    ma_backend_log(ma_log_level_error, Format('ALSA set_params failed: %s', [string(snd_strerror(err))]));
    Exit(MA_FORMAT_NOT_SUPPORTED);
  end;

  FPeriodFrames := aDescriptor.PeriodSizeInFrames;
  FPeriods := aDescriptor.Periods;
  FNativeFormat := fmt;
  FNativeChannels := aDescriptor.Channels;
  FNativeRate := aDescriptor.SampleRate;
  FBpf := ma_get_bytes_per_frame(FNativeFormat, FNativeChannels);
  FScratch := ma_malloc(NativeUInt(FPeriodFrames) * FBpf, ma_allocation_callbacks_init);
  if FScratch = nil then
    Exit(MA_OUT_OF_MEMORY);
  FillChar(FScratch^, NativeUInt(FPeriodFrames) * FBpf, 0);

  aDescriptor.Format := FNativeFormat;
  aDescriptor.Channels := FNativeChannels;
  aDescriptor.SampleRate := FNativeRate;
  aDescriptor.PeriodSizeInFrames := FPeriodFrames;
  aDescriptor.Periods := FPeriods;
  aDescriptor.ActualDeviceId.Backend := ma_backend_alsa;
  ma_string_to_utf8(FPcmName, PAnsiChar(@aDescriptor.ActualDeviceId.Blob[0]), SizeOf(aDescriptor.ActualDeviceId.Blob));
  Result := MA_SUCCESS;
end;

procedure TmaALSABackend.CloseEndpoint;
begin
  if FPcm <> nil then
  begin
    snd_pcm_drop(FPcm);
    snd_pcm_close(FPcm);
    FPcm := nil;
  end;
  if FScratch <> nil then
  begin
    ma_free(FScratch, ma_allocation_callbacks_init);
    FScratch := nil;
  end;
end;

procedure TmaALSABackend.UninitDevice;
begin
  Stop;
  CloseEndpoint;
end;

function TmaALSABackend.Start: ma_result;
begin
  if FPcm = nil then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FStarted then
    Exit(MA_SUCCESS);
  snd_pcm_prepare(FPcm);
  FPump := TmaALSAPump.Create(Self);
  FPump.Start;
  FStarted := True;
  Result := MA_SUCCESS;
end;

function TmaALSABackend.Stop: ma_result;
begin
  if not FStarted then
    Exit(MA_SUCCESS);
  FStarted := False;
  if FPump <> nil then
  begin
    FPump.Terminate;
    FPump.WaitFor;
    FreeAndNil(FPump);
  end;
  if FPcm <> nil then
    snd_pcm_drop(FPcm);
  Result := MA_SUCCESS;
end;

function TmaALSABackend.PumpOnce: Boolean;
var
  got: ma_uint32;
  n: NativeInt;
  zero: PByte;
begin
  Result := True;
  if FHost = nil then
    Exit(False);
  if FHost.BackendShouldStop then
  begin
    Result := False;
    Exit;
  end;

  if FIsPlayback then
  begin
    got := 0;
    FHost.BackendReadFrames(FScratch, FPeriodFrames, got);
    if got < FPeriodFrames then
    begin
      zero := PByte(FScratch);
      FillChar(zero[NativeUInt(got) * FBpf], NativeUInt(FPeriodFrames - got) * FBpf, 0);
    end;
    n := snd_pcm_writei(FPcm, FScratch, FPeriodFrames);
    if n < 0 then
    begin
      if snd_pcm_recover(FPcm, Integer(n), 1) < 0 then
        Exit(False);
      { Retry once after a successful recovery. }
      n := snd_pcm_writei(FPcm, FScratch, FPeriodFrames);
      if n < 0 then
        Exit(False);
    end;
  end
  else
  begin
    n := snd_pcm_readi(FPcm, FScratch, FPeriodFrames);
    if n < 0 then
    begin
      if snd_pcm_recover(FPcm, Integer(n), 1) < 0 then
        Exit(False);
      Exit(True);
    end;
    if n > 0 then
      FHost.BackendWriteFrames(FScratch, ma_uint32(n), got);
  end;
end;

constructor TmaALSAPump.Create (aBackend: TmaALSABackend);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FBackend := aBackend;
end;

procedure TmaALSAPump.Execute;
begin
  while (not Terminated) and FBackend.PumpOnce do
    ;
end;

function TmaALSABackend.Enumerate (aCapture: Boolean; var aInfos: ma_device_info_array): ma_result;
var
  hints: Pointer;
  hint: Pointer;
  p: PPsnd_device_name_hint;
  namePtr, descPtr: PAnsiChar;
  i: Integer;
  nm: string;
begin
  SetLength(aInfos, 0);
  hints := nil;
  if snd_device_name_hint(-1, 'pcm', hints) < 0 then
    Exit(MA_ERROR);
  try
    p := PPsnd_device_name_hint(hints);
    i := 0;
    while p^ <> nil do
    begin
      hint := p^;
      namePtr := snd_device_name_get_hint(hint, 'NAME');
      descPtr := snd_device_name_get_hint(hint, 'DESC');
      nm := '';
      if namePtr <> nil then
        nm := string(AnsiString(namePtr));
      { The "null" plugin is a sink that discards audio; keep it out of the
        list so callers do not mistake it for real hardware. }
      if (nm <> '') and (nm <> 'null') then
      begin
        SetLength(aInfos, i + 1);
        ma_device_id_clear(aInfos[i].Id);
        aInfos[i].Id.Backend := ma_backend_alsa;
        ma_string_to_utf8(nm, PAnsiChar(@aInfos[i].Id.Blob[0]), SizeOf(aInfos[i].Id.Blob));
        if descPtr <> nil then
          ma_string_to_utf8(string(AnsiString(descPtr)), @aInfos[i].Name[0], SizeOf(aInfos[i].Name))
        else
          ma_string_to_utf8(nm, @aInfos[i].Name[0], SizeOf(aInfos[i].Name));
        aInfos[i].IsDefault := nm = 'default';
        aInfos[i].NativeFormat := ma_format_s16;
        aInfos[i].NativeChannels := 2;
        aInfos[i].NativeSampleRate := 48000;
        Inc(i);
      end;
      Inc(p);
    end;
  finally
    snd_device_name_free_hint(hints);
  end;
  Result := MA_SUCCESS;
end;

function TmaALSABackend.GetDefaultDeviceId (aCapture: Boolean; out aId: ma_device_id): ma_result;
begin
  ma_device_id_clear(aId);
  aId.Backend := ma_backend_alsa;
  ma_string_to_utf8('default', PAnsiChar(@aId.Blob[0]), SizeOf(aId.Blob));
  Result := MA_SUCCESS;
end;

function ma_alsa_backend_create: TmaDeviceBackend;
begin
  Result := TmaALSABackend.Create;
end;

{$ENDIF}

end.
