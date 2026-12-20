{ ****************************************************************************** }
{ * Z.MiniAudio.Backend.WinMM                                               * }
{ * ------------------------------------------------------------------------ * }
{ * Windows Multimedia (waveOut / waveIn) backend.                          * }
{ *                                                                          * }
{ * This is the most portable Windows backend: it works on every Windows     * }
{ * version since 95 and does not need COM, WASAPI or an audio session. Its  * }
{ * latency is higher than WASAPI and it cannot do exclusive mode, so the   * }
{ * device layer only falls back to it when WASAPI is unavailable.           * }
{ *                                                                          * }
{ * Design notes                                                             * }
{ *   - The Win32 ABI records are declared here instead of using MMSystem so * }
{ *     that the layout is explicit and identical on Win32 and Win64.        * }
{ *   - The endpoint is opened with CALLBACK_EVENT; the backend runs its own * }
{ *     pump thread which waits on that event and recycles WAVEHDR blocks.   * }
{ *     No application code ever runs on the driver's callback thread.       * }
{ *   - Silence for a missing tail is produced by the host (BackendRead      * }
{ *     already zero fills), the backend only zeroes a short read.           * }
{ ****************************************************************************** }

unit GW.MiniAudio.Backend.WinMM;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

{$IFDEF MSWINDOWS}

uses
  SysUtils, Classes, {$IFDEF FPC}Windows{$ELSE}Winapi.Windows{$ENDIF},
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.DeviceIntf;

type
  { ---------------------------------------------------------------------- }
  { Minimal Win32 multimedia ABI. MMSystem is not used so the record layout }
  { is explicit and stays correct for both 32 and 64 bit builds.           }
  { ---------------------------------------------------------------------- }
  MMRESULT = UINT;
  HWAVEOUT = THandle;
  HWAVEIN  = THandle;
  PHWAVEOUT = ^HWAVEOUT;
  PHWAVEIN  = ^HWAVEIN;

  PmaWfxEx = ^TmaWfxEx;
  TmaWfxEx = packed record
    wFormatTag: Word;
    nChannels: Word;
    nSamplesPerSec: DWORD;
    nAvgBytesPerSec: DWORD;
    nBlockAlign: Word;
    wBitsPerSample: Word;
    cbSize: Word;
  end;

  PmaWaveHdr = ^TmaWaveHdr;
  TmaWaveHdr = record
    lpData: PAnsiChar;
    dwBufferLength: DWORD;
    dwBytesRecorded: DWORD;
    dwUser: DWORD_PTR;
    dwFlags: DWORD;
    dwLoops: DWORD;
    lpNext: PmaWaveHdr;
    reserved: DWORD_PTR;
  end;

  PmaOutCapsW = ^TmaOutCapsW;
  TmaOutCapsW = record
    wMid: Word;
    wPid: Word;
    vDriverVersion: UINT;
    szPname: array [0 .. 63] of WideChar;
    dwFormats: DWORD;
    wChannels: Word;
    wReserved1: Word;
    dwSupport: DWORD;
  end;

  PmaInCapsW = ^TmaInCapsW;
  TmaInCapsW = record
    wMid: Word;
    wPid: Word;
    vDriverVersion: UINT;
    szPname: array [0 .. 63] of WideChar;
    dwFormats: DWORD;
    wChannels: Word;
    wReserved1: Word;
  end;

  TmaWinMMPump = class;

  { ---------------------------------------------------------------------- }
  { Windows Multimedia endpoint. Handles one direction at a time, matching  }
  { ma_device_type_playback or ma_device_type_capture.                     }
  { ---------------------------------------------------------------------- }
  TmaWinMMBackend = class (TmaDeviceBackend)
  private
    FHost: TmaDeviceHost;
    FIsPlayback: Boolean;
    FHandle: THandle;            { HWAVEOUT / HWAVEIN }
    FEvent: THandle;
    FHdrs: array of TmaWaveHdr;
    FBufPtrs: array of PByte;
    FPeriodFrames: ma_uint32;
    FPeriods: ma_uint32;
    FBpf: ma_uint32;
    FPump: TmaWinMMPump;
    FStarted: Boolean;
    FNativeFormat: ma_format;
    FNativeChannels: ma_uint32;
    FNativeRate: ma_uint32;
    procedure CloseEndpoint;
    function OpenEndpoint (var aDescriptor: ma_backend_descriptor): ma_result;
    function FillOneBuffer (aIndex: Integer): ma_result;
    function RecycleBuffers: Integer;
    procedure PrimePlayback;
    procedure PrimeCapture;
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
  end;

  { Pump thread: waits for the driver event and recycles completed blocks. }
  TmaWinMMPump = class (TThread)
  private
    FBackend: TmaWinMMBackend;
  protected
    procedure Execute; override;
  public
    constructor Create (aBackend: TmaWinMMBackend);
  end;

function ma_winmm_backend_create: TmaDeviceBackend;

{$ENDIF}

implementation

{$IFDEF MSWINDOWS}

const
  WAVE_MAPPER           = UINT($FFFFFFFF);
  WAVE_FORMAT_PCM       = 1;
  WAVE_FORMAT_IEEE_FLOAT = 3;
  CALLBACK_NULL         = $00000000;
  CALLBACK_EVENT        = $00050000;
  WHDR_DONE             = $00000001;
  WHDR_PREPARED         = $00000002;
  WHDR_INQUEUE          = $00000010;
  MMSYSERR_NOERROR      = 0;

function waveOutOpen (phwo: PHWAVEOUT; uDeviceID: UINT; lpFormat: PmaWfxEx;
  dwCallback, dwInstance: DWORD_PTR; dwFlags: UINT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveOutOpen';
function waveOutClose (hwo: HWAVEOUT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveOutClose';
function waveOutPrepareHeader (hwo: HWAVEOUT; pwh: PmaWaveHdr; cbwh: UINT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveOutPrepareHeader';
function waveOutUnprepareHeader (hwo: HWAVEOUT; pwh: PmaWaveHdr; cbwh: UINT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveOutUnprepareHeader';
function waveOutWrite (hwo: HWAVEOUT; pwh: PmaWaveHdr; cbwh: UINT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveOutWrite';
function waveOutReset (hwo: HWAVEOUT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveOutReset';
function waveOutGetNumDevs: UINT; stdcall;
  external 'winmm.dll' name 'waveOutGetNumDevs';
function waveOutGetDevCapsW (uDeviceID: UINT_PTR; lpCaps: PmaOutCapsW; cbCaps: UINT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveOutGetDevCapsW';

function waveInOpen (phwi: PHWAVEIN; uDeviceID: UINT; lpFormat: PmaWfxEx;
  dwCallback, dwInstance: DWORD_PTR; dwFlags: UINT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveInOpen';
function waveInClose (hwi: HWAVEIN): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveInClose';
function waveInPrepareHeader (hwi: HWAVEIN; pwh: PmaWaveHdr; cbwh: UINT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveInPrepareHeader';
function waveInUnprepareHeader (hwi: HWAVEIN; pwh: PmaWaveHdr; cbwh: UINT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveInUnprepareHeader';
function waveInAddBuffer (hwi: HWAVEIN; pwh: PmaWaveHdr; cbwh: UINT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveInAddBuffer';
function waveInStart (hwi: HWAVEIN): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveInStart';
function waveInReset (hwi: HWAVEIN): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveInReset';
function waveInGetNumDevs: UINT; stdcall;
  external 'winmm.dll' name 'waveInGetNumDevs';
function waveInGetDevCapsW (uDeviceID: UINT_PTR; lpCaps: PmaInCapsW; cbCaps: UINT): MMRESULT; stdcall;
  external 'winmm.dll' name 'waveInGetDevCapsW';

{ Copies a Delphi string into a fixed UTF-8 name buffer. }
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

{ Builds a WAVEFORMATEX from a miniaudio format. Returns False when the
  format cannot be expressed by WinMM. }
function ma_winmm_format (aFormat: ma_format; aChannels, aRate: ma_uint32;
  out aWfx: TmaWfxEx): Boolean;
begin
  FillChar(aWfx, SizeOf(aWfx), 0);
  aWfx.nChannels := Word(aChannels);
  aWfx.nSamplesPerSec := aRate;
  case aFormat of
    ma_format_f32:
      begin
        aWfx.wFormatTag := WAVE_FORMAT_IEEE_FLOAT;
        aWfx.wBitsPerSample := 32;
      end;
    ma_format_s16:
      begin
        aWfx.wFormatTag := WAVE_FORMAT_PCM;
        aWfx.wBitsPerSample := 16;
      end;
    ma_format_u8:
      begin
        aWfx.wFormatTag := WAVE_FORMAT_PCM;
        aWfx.wBitsPerSample := 8;
      end;
    ma_format_s24:
      begin
        { WinMM has no packed 24 bit format; use 32 bit containers. }
        aWfx.wFormatTag := WAVE_FORMAT_PCM;
        aWfx.wBitsPerSample := 32;
      end;
    ma_format_s32:
      begin
        aWfx.wFormatTag := WAVE_FORMAT_PCM;
        aWfx.wBitsPerSample := 32;
      end;
  else
    Exit(False);
  end;
  aWfx.nBlockAlign := Word(aChannels * (aWfx.wBitsPerSample div 8));
  aWfx.nAvgBytesPerSec := aRate * aWfx.nBlockAlign;
  aWfx.cbSize := 0;
  Result := True;
end;

{ ---------------------------------------------------------------------------
  TmaWinMMPump
  --------------------------------------------------------------------------- }

constructor TmaWinMMPump.Create (aBackend: TmaWinMMBackend);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FBackend := aBackend;
end;

procedure TmaWinMMPump.Execute;
var
  i: Integer;
begin
  while not Terminated do
  begin
    { The driver signals the event whenever a block completes. A short
      timeout keeps shutdown responsive on drivers that never signal. }
    WaitForSingleObject(FBackend.FEvent, 20);
    if Terminated then
      Break;
    if FBackend.FHost.BackendShouldStop then
      Break;
    i := FBackend.RecycleBuffers;
    if i < 0 then
      Break;
  end;
end;

{ ---------------------------------------------------------------------------
  TmaWinMMBackend
  --------------------------------------------------------------------------- }

constructor TmaWinMMBackend.Create;
begin
  inherited Create;
  FHandle := 0;
  FEvent := 0;
  FStarted := False;
  FNativeFormat := ma_format_s16;
end;

destructor TmaWinMMBackend.Destroy;
begin
  UninitDevice;
  inherited Destroy;
end;

function TmaWinMMBackend.GetName: string;
begin
  Result := 'WinMM';
end;

function TmaWinMMBackend.GetBackendId: ma_backend;
begin
  Result := ma_backend_winmm;
end;

function TmaWinMMBackend.InitDevice (aHost: TmaDeviceHost; var aDescriptor: ma_backend_descriptor): ma_result;
begin
  FHost := aHost;
  FIsPlayback := (aDescriptor.DeviceType and ma_device_type_playback) <> 0;
  Result := OpenEndpoint(aDescriptor);
  if Result <> MA_SUCCESS then
    CloseEndpoint;
end;

function TmaWinMMBackend.OpenEndpoint (var aDescriptor: ma_backend_descriptor): ma_result;
var
  wfx: TmaWfxEx;
  i: Integer;
  mmres: MMRESULT;
  devId: UINT;
  fmt: ma_format;
begin
  { WinMM is happy with s16 and f32. Prefer the client format when it is one
    of those, otherwise negotiate s16 and let the converter do the work. }
  fmt := aDescriptor.Format;
  if (fmt <> ma_format_f32) and (fmt <> ma_format_s16) and
     (fmt <> ma_format_u8) and (fmt <> ma_format_s32) then
    fmt := ma_format_s16;
  if not ma_winmm_format(fmt, aDescriptor.Channels, aDescriptor.SampleRate, wfx) then
  begin
    fmt := ma_format_s16;
    if not ma_winmm_format(fmt, aDescriptor.Channels, aDescriptor.SampleRate, wfx) then
      Exit(MA_FORMAT_NOT_SUPPORTED);
  end;

  if aDescriptor.PeriodSizeInFrames < 64 then
    aDescriptor.PeriodSizeInFrames := 64;
  if aDescriptor.Periods < 2 then
    aDescriptor.Periods := 2;
  if aDescriptor.Periods > 8 then
    aDescriptor.Periods := 8;

  FPeriodFrames := aDescriptor.PeriodSizeInFrames;
  FPeriods := aDescriptor.Periods;
  FNativeFormat := fmt;
  FNativeChannels := aDescriptor.Channels;
  FNativeRate := aDescriptor.SampleRate;
  FBpf := ma_get_bytes_per_frame(FNativeFormat, FNativeChannels);

  devId := WAVE_MAPPER;
  if aDescriptor.DeviceId.Backend = ma_backend_winmm then
    devId := aDescriptor.DeviceId.u32;

  FEvent := CreateEvent(nil, False, False, nil);
  if FEvent = 0 then
    Exit(MA_ERROR);

  if FIsPlayback then
    mmres := waveOutOpen(PHWAVEOUT(@FHandle), devId, @wfx, DWORD_PTR(FEvent), 0, CALLBACK_EVENT)
  else
    mmres := waveInOpen(PHWAVEIN(@FHandle), devId, @wfx, DWORD_PTR(FEvent), 0, CALLBACK_EVENT);
  if mmres <> MMSYSERR_NOERROR then
  begin
    ma_backend_log(ma_log_level_error, Format('WinMM open failed with mmresult %d', [mmres]));
    Exit(MA_FAILED_TO_OPEN_BACKEND_DEVICE);
  end;

  SetLength(FHdrs, FPeriods);
  SetLength(FBufPtrs, FPeriods);
  FillChar(FHdrs[0], SizeOf(TmaWaveHdr) * FPeriods, 0);
  for i := 0 to Integer(FPeriods) - 1 do
  begin
    FBufPtrs[i] := PByte(ma_malloc(NativeUInt(FPeriodFrames) * FBpf, ma_allocation_callbacks_init));
    if FBufPtrs[i] = nil then
      Exit(MA_OUT_OF_MEMORY);
    FillChar(FBufPtrs[i]^, NativeUInt(FPeriodFrames) * FBpf, 0);
    FHdrs[i].lpData := PAnsiChar(FBufPtrs[i]);
    FHdrs[i].dwBufferLength := FPeriodFrames * FBpf;
    if FIsPlayback then
      mmres := waveOutPrepareHeader(FHandle, @FHdrs[i], SizeOf(TmaWaveHdr))
    else
      mmres := waveInPrepareHeader(FHandle, @FHdrs[i], SizeOf(TmaWaveHdr));
    if mmres <> MMSYSERR_NOERROR then
      Exit(MA_FAILED_TO_OPEN_BACKEND_DEVICE);
  end;

  { Report the negotiated native format back to the device. }
  aDescriptor.Format := FNativeFormat;
  aDescriptor.Channels := FNativeChannels;
  aDescriptor.SampleRate := FNativeRate;
  aDescriptor.PeriodSizeInFrames := FPeriodFrames;
  aDescriptor.Periods := FPeriods;
  aDescriptor.ActualDeviceId.Backend := ma_backend_winmm;
  aDescriptor.ActualDeviceId.u32 := devId;
  Result := MA_SUCCESS;
end;

procedure TmaWinMMBackend.CloseEndpoint;
var
  i: Integer;
begin
  if FHandle <> 0 then
  begin
    if FIsPlayback then
    begin
      waveOutReset(FHandle);
      for i := 0 to High(FHdrs) do
        waveOutUnprepareHeader(FHandle, @FHdrs[i], SizeOf(TmaWaveHdr));
      waveOutClose(FHandle);
    end
    else
    begin
      waveInReset(FHandle);
      for i := 0 to High(FHdrs) do
        waveInUnprepareHeader(FHandle, @FHdrs[i], SizeOf(TmaWaveHdr));
      waveInClose(FHandle);
    end;
    FHandle := 0;
  end;
  for i := 0 to High(FBufPtrs) do
    if FBufPtrs[i] <> nil then
    begin
      ma_free(FBufPtrs[i], ma_allocation_callbacks_init);
      FBufPtrs[i] := nil;
    end;
  SetLength(FHdrs, 0);
  SetLength(FBufPtrs, 0);
  if FEvent <> 0 then
  begin
    CloseHandle(FEvent);
    FEvent := 0;
  end;
end;

procedure TmaWinMMBackend.UninitDevice;
begin
  Stop;
  CloseEndpoint;
end;

function TmaWinMMBackend.FillOneBuffer (aIndex: Integer): ma_result;
var
  got: ma_uint32;
  want: ma_uint32;
  p: PByte;
begin
  want := FPeriodFrames;
  got := 0;
  if FHost <> nil then
    FHost.BackendReadFrames(FBufPtrs[aIndex], want, got);
  if got > want then
    got := want;
  if got < want then
  begin
    p := FBufPtrs[aIndex];
    FillChar(p[NativeUInt(got) * FBpf], NativeUInt(want - got) * FBpf, 0);
  end;
  FHdrs[aIndex].dwBufferLength := want * FBpf;
  Result := MA_SUCCESS;
end;

function TmaWinMMBackend.RecycleBuffers: Integer;
var
  i: Integer;
  mmres: MMRESULT;
  written: ma_uint32;
begin
  Result := 0;
  if FHandle = 0 then
    Exit(-1);
  for i := 0 to Integer(FPeriods) - 1 do
  begin
    if (FHdrs[i].dwFlags and WHDR_DONE) <> 0 then
    begin
      FHdrs[i].dwFlags := FHdrs[i].dwFlags and not WHDR_DONE;
      if FIsPlayback then
      begin
        FillOneBuffer(i);
        mmres := waveOutWrite(FHandle, @FHdrs[i], SizeOf(TmaWaveHdr));
      end
      else
      begin
        { Hand the captured block to the device, then queue it again. }
        if FHost <> nil then
        begin
          written := 0;
          FHost.BackendWriteFrames(FBufPtrs[i], FHdrs[i].dwBytesRecorded div FBpf, written);
        end;
        mmres := waveInAddBuffer(FHandle, @FHdrs[i], SizeOf(TmaWaveHdr));
      end;
      if mmres <> MMSYSERR_NOERROR then
        Exit(-1);
      Inc(Result);
    end;
  end;
end;

procedure TmaWinMMBackend.PrimePlayback;
var
  i: Integer;
begin
  for i := 0 to Integer(FPeriods) - 1 do
  begin
    FillOneBuffer(i);
    waveOutWrite(FHandle, @FHdrs[i], SizeOf(TmaWaveHdr));
  end;
end;

procedure TmaWinMMBackend.PrimeCapture;
var
  i: Integer;
begin
  for i := 0 to Integer(FPeriods) - 1 do
    waveInAddBuffer(FHandle, @FHdrs[i], SizeOf(TmaWaveHdr));
  waveInStart(FHandle);
end;

function TmaWinMMBackend.Start: ma_result;
begin
  if FHandle = 0 then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FStarted then
    Exit(MA_SUCCESS);
  if FIsPlayback then
    PrimePlayback
  else
    PrimeCapture;
  FPump := TmaWinMMPump.Create(Self);
  FPump.Start;
  FStarted := True;
  Result := MA_SUCCESS;
end;

function TmaWinMMBackend.Stop: ma_result;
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
  if FHandle <> 0 then
  begin
    if FIsPlayback then
      waveOutReset(FHandle)
    else
      waveInReset(FHandle);
  end;
end;

function TmaWinMMBackend.Enumerate (aCapture: Boolean; var aInfos: ma_device_info_array): ma_result;
var
  n, i: Integer;
  caps: TmaOutCapsW;
  icaps: TmaInCapsW;
  name: string;
begin
  SetLength(aInfos, 0);
  if aCapture then
  begin
    n := waveInGetNumDevs;
    SetLength(aInfos, n);
    for i := 0 to n - 1 do
    begin
      FillChar(icaps, SizeOf(icaps), 0);
      if waveInGetDevCapsW(i, @icaps, SizeOf(icaps)) = MMSYSERR_NOERROR then
        name := string(icaps.szPname)
      else
        name := Format('Capture %d', [i]);
      ma_device_id_clear(aInfos[i].Id);
      aInfos[i].Id.Backend := ma_backend_winmm;
      aInfos[i].Id.u32 := i;
      ma_set_info_name(aInfos[i].Name, name);
      aInfos[i].IsDefault := i = 0;
      aInfos[i].NativeFormat := ma_format_s16;
      aInfos[i].NativeChannels := 2;
      aInfos[i].NativeSampleRate := 44100;
    end;
  end
  else
  begin
    n := waveOutGetNumDevs;
    SetLength(aInfos, n);
    for i := 0 to n - 1 do
    begin
      FillChar(caps, SizeOf(caps), 0);
      if waveOutGetDevCapsW(i, @caps, SizeOf(caps)) = MMSYSERR_NOERROR then
        name := string(caps.szPname)
      else
        name := Format('Playback %d', [i]);
      ma_device_id_clear(aInfos[i].Id);
      aInfos[i].Id.Backend := ma_backend_winmm;
      aInfos[i].Id.u32 := i;
      ma_set_info_name(aInfos[i].Name, name);
      aInfos[i].IsDefault := i = 0;
      aInfos[i].NativeFormat := ma_format_s16;
      aInfos[i].NativeChannels := 2;
      aInfos[i].NativeSampleRate := 44100;
    end;
  end;
  Result := MA_SUCCESS;
end;

function TmaWinMMBackend.GetDefaultDeviceId (aCapture: Boolean; out aId: ma_device_id): ma_result;
begin
  ma_device_id_clear(aId);
  aId.Backend := ma_backend_winmm;
  aId.u32 := 0;
  Result := MA_SUCCESS;
end;

function ma_winmm_backend_create: TmaDeviceBackend;
begin
  Result := TmaWinMMBackend.Create;
end;

{$ENDIF}

end.
