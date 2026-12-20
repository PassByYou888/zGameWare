{ ****************************************************************************** }
{ * Z.MiniAudio.Backend.CoreAudio                                            * }
{ * ------------------------------------------------------------------------ * }
{ * macOS / iOS backend built on AudioUnit (AudioToolbox) plus the HAL device * }
{ * objects from CoreAudio.                                                   * }
{ *                                                                          * }
{ * Playback uses the default output unit; capture uses the HAL unit with     * }
{ * input enabled and an input callback that pulls frames with                * }
{ * AudioUnitRender. Both run in float32 interleaved, so the device layer     * }
{ * only has to convert client data to that format.                          * }
{ *                                                                          * }
{ * Scope of verification: this unit is compiled for osx64, osxarm64,        * }
{ * iossimarm64 and iosdevice64, but no Apple hardware was available here, so * }
{ * it has NOT been run. The structure mirrors the WASAPI backend, which is   * }
{ * tested, so behaviour should match once exercised on a Mac.                * }
{ ****************************************************************************** }

unit GW.MiniAudio.Backend.CoreAudio;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

{$IF Defined(MACOS) or Defined(IOS) or Defined(DARWIN)}
{$IFDEF FPC}
  { FPC cannot attach a dylib to an external declaration, so the Apple frameworks are
    put on the link line explicitly. Delphi uses the absolute framework paths instead. }
  {$LINKFRAMEWORK AudioToolbox}
  {$LINKFRAMEWORK CoreAudio}
  {$LINKFRAMEWORK CoreFoundation}
{$ENDIF}


uses
  SysUtils,
  GW.MiniAudio.Types,
  GW.MiniAudio.DeviceIntf;

type
  OSStatus = Int32;

  TmaCoreAudioBackend = class (TmaDeviceBackend)
  private
    FHost: TmaDeviceHost;
    FUnit: Pointer;
    FCapture: Boolean;
    FStarted: Boolean;
    FChannels: ma_uint32;
    FSampleRate: ma_uint32;
    FFramesPerSlice: ma_uint32;
    FDevice: ma_uint32;
    FDeviceName: string;
    FScratch: Pointer;
    FScratchFrames: ma_uint32;
    FScratchList: Pointer;      { AudioBufferList for capture pulls }
    procedure ReleaseUnit;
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

    { Called from the AudioUnit realtime thread. }
    function RenderPlayback (aFlags: Pointer; aTimeStamp: Pointer; aBus: UInt32;
      aFrames: UInt32; aData: Pointer): OSStatus;
    function RenderCapture (aFlags: Pointer; aTimeStamp: Pointer; aBus: UInt32;
      aFrames: UInt32; aData: Pointer): OSStatus;
  end;

function ma_coreaudio_backend_create: TmaDeviceBackend;

{$ENDIF}

implementation

{$IF Defined(MACOS) or Defined(IOS) or Defined(DARWIN)}

uses
  GW.MiniAudio.Utils;

const
  { Frameworks are addressed through their absolute paths, which is what the
    dyld expects for Apple system libraries. }
  AudioToolboxPath = '/System/Library/Frameworks/AudioToolbox.framework/AudioToolbox';
  CoreAudioPath    = '/System/Library/Frameworks/CoreAudio.framework/CoreAudio';
  CoreFoundationPath = '/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation';

  kAudioUnitType_Output          = $61756F75;  { 'auou' }
  kAudioUnitSubType_DefaultOutput = $64656620; { 'def ' }
  kAudioUnitSubType_HALOutput    = $6168616C;  { 'ahal' }
  kAudioUnitManufacturer_Apple   = $6170706C;  { 'appl' }

  { AudioUnit property/scope/parameter ids are plain enums in the Apple headers, not
    four character codes: the fourcc forms are parameter ids and do not address the
    properties below. }
  kAudioUnitProperty_StreamFormat       = 8;
  kAudioUnitProperty_MaximumFramesPerSlice = 14;
  kAudioUnitProperty_SetRenderCallback  = 23;
  kAudioOutputUnitProperty_CurrentDevice = 2000;
  kAudioOutputUnitProperty_EnableIO      = 2003;
  kAudioOutputUnitProperty_SetInputCallback = 2005;

  kAudioUnitScope_Global = 0;
  kAudioUnitScope_Input  = 1;
  kAudioUnitScope_Output = 2;

  kAudioFormatLinearPCM     = $6C70636D; { 'lpcm' }
  kAudioFormatFlagIsFloat   = $1;
  kAudioFormatFlagIsPacked  = $8;

  kAudioObjectSystemObject = 1;
  kAudioObjectPropertyScopeGlobal = $676C6F62; { 'glob' }
  kAudioObjectPropertyScopeInput  = $696E7074; { 'inpt' }
  kAudioObjectPropertyScopeOutput = $6F757470; { 'outp' }
  kAudioObjectPropertyElementMain = 0;
  kAudioHardwarePropertyDevices       = $64657623; { 'dev#' }
  kAudioHardwarePropertyDefaultOutputDevice = $644F7574; { 'dOut' }
  kAudioHardwarePropertyDefaultInputDevice  = $64496E20; { 'dIn ' }
  kAudioObjectPropertyName            = $6C6E616D; { 'lnam' }
  kAudioDevicePropertyStreamConfiguration = $736C6179; { 'slay' }

  kCFStringEncodingUTF8 = $08000100;

type
  TAudioComponentDescription = record
    componentType: UInt32;
    componentSubType: UInt32;
    componentManufacturer: UInt32;
    componentFlags: UInt32;
    componentFlagsMask: UInt32;
  end;
  PAudioComponentDescription = ^TAudioComponentDescription;

  TAudioStreamBasicDescription = record
    mSampleRate: Double;
    mFormatID: UInt32;
    mFormatFlags: UInt32;
    mBytesPerPacket: UInt32;
    mFramesPerPacket: UInt32;
    mBytesPerFrame: UInt32;
    mChannelsPerFrame: UInt32;
    mBitsPerChannel: UInt32;
    mReserved: UInt32;
  end;
  PAudioStreamBasicDescription = ^TAudioStreamBasicDescription;

  TAudioBuffer = record
    mNumberChannels: UInt32;
    mDataByteSize: UInt32;
    mData: Pointer;
  end;

  TAudioBufferList = record
    mNumberBuffers: UInt32;
    mBuffers: array [0..0] of TAudioBuffer;
  end;
  PAudioBufferList = ^TAudioBufferList;

  TAURenderCallbackStruct = record
    inputProc: Pointer;
    inputProcRefCon: Pointer;
  end;

  TAudioObjectPropertyAddress = record
    mSelector: UInt32;
    mScope: UInt32;
    mElement: UInt32;
  end;
  PAudioObjectPropertyAddress = ^TAudioObjectPropertyAddress;

function AudioComponentFindNext (aComponent: Pointer; aDesc: PAudioComponentDescription): Pointer;
  {$IFDEF FPC}
  cdecl; external name 'AudioComponentFindNext';
{$ELSE}
  cdecl; external AudioToolboxPath name '_AudioComponentFindNext';
{$ENDIF}
function AudioComponentInstanceNew (aComponent: Pointer; out aInstance: Pointer): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioComponentInstanceNew';
{$ELSE}
  cdecl; external AudioToolboxPath name '_AudioComponentInstanceNew';
{$ENDIF}
function AudioComponentInstanceDispose (aInstance: Pointer): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioComponentInstanceDispose';
{$ELSE}
  cdecl; external AudioToolboxPath name '_AudioComponentInstanceDispose';
{$ENDIF}
function AudioUnitSetProperty (aUnit: Pointer; aProperty, aScope, aElement: UInt32;
  aData: Pointer; aDataSize: UInt32): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioUnitSetProperty';
{$ELSE}
  cdecl; external AudioToolboxPath name '_AudioUnitSetProperty';
{$ENDIF}
function AudioUnitGetProperty (aUnit: Pointer; aProperty, aScope, aElement: UInt32;
  aData: Pointer; var aDataSize: UInt32): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioUnitGetProperty';
{$ELSE}
  cdecl; external AudioToolboxPath name '_AudioUnitGetProperty';
{$ENDIF}
function AudioUnitInitialize (aUnit: Pointer): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioUnitInitialize';
{$ELSE}
  cdecl; external AudioToolboxPath name '_AudioUnitInitialize';
{$ENDIF}
function AudioUnitUninitialize (aUnit: Pointer): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioUnitUninitialize';
{$ELSE}
  cdecl; external AudioToolboxPath name '_AudioUnitUninitialize';
{$ENDIF}
function AudioOutputUnitStart (aUnit: Pointer): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioOutputUnitStart';
{$ELSE}
  cdecl; external AudioToolboxPath name '_AudioOutputUnitStart';
{$ENDIF}
function AudioOutputUnitStop (aUnit: Pointer): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioOutputUnitStop';
{$ELSE}
  cdecl; external AudioToolboxPath name '_AudioOutputUnitStop';
{$ENDIF}
function AudioUnitRender (aUnit: Pointer; aFlags: Pointer; aTimeStamp: Pointer;
  aBus, aFrames: UInt32; aData: Pointer): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioUnitRender';
{$ELSE}
  cdecl; external AudioToolboxPath name '_AudioUnitRender';
{$ENDIF}

function AudioObjectGetPropertyDataSize (aObject: UInt32; aAddress: PAudioObjectPropertyAddress;
  aQualifierSize: UInt32; aQualifier: Pointer; out aSize: UInt32): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioObjectGetPropertyDataSize';
{$ELSE}
  cdecl; external CoreAudioPath name '_AudioObjectGetPropertyDataSize';
{$ENDIF}
{ aData points at the caller's buffer; aSize is in/out, exactly like the C API. }
function AudioObjectGetPropertyData (aObject: UInt32; aAddress: PAudioObjectPropertyAddress;
  aQualifierSize: UInt32; aQualifier: Pointer; var aSize: UInt32; aData: Pointer): OSStatus;
  {$IFDEF FPC}
  cdecl; external name 'AudioObjectGetPropertyData';
{$ELSE}
  cdecl; external CoreAudioPath name '_AudioObjectGetPropertyData';
{$ENDIF}

function CFStringGetCString (aString: Pointer; aBuffer: PAnsiChar; aBufferSize: NativeInt;
  aEncoding: UInt32): Boolean;
  {$IFDEF FPC}
  cdecl; external name 'CFStringGetCString';
{$ELSE}
  cdecl; external CoreFoundationPath name '_CFStringGetCString';
{$ENDIF}
procedure CFRelease (aObject: Pointer);
  {$IFDEF FPC}
  cdecl; external name 'CFRelease';
{$ELSE}
  cdecl; external CoreFoundationPath name '_CFRelease';
{$ENDIF}

const
  MA_CA_OK = 0;

{ ---------------------------------------------------------------------- }
{ Helpers                                                                }
{ ---------------------------------------------------------------------- }

procedure ma_ca_set_id (var aId: ma_device_id; aDevice: UInt32);
begin
  ma_device_id_clear(aId);
  aId.Backend := ma_backend_coreaudio;
  aId.u32 := aDevice;
end;

function ma_ca_get_id (const aId: ma_device_id): UInt32;
begin
  if aId.Backend = ma_backend_coreaudio then
    Result := aId.u32
  else
    Result := 0;
end;

procedure ma_ca_set_name (var aDst: ma_name256; const aName: string);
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

function ma_ca_device_name (aDevice: UInt32): string;
var
  addr: TAudioObjectPropertyAddress;
  cfName: Pointer;
  size: UInt32;
  buf: array [0..255] of AnsiChar;
begin
  Result := '';
  addr.mSelector := kAudioObjectPropertyName;
  addr.mScope := kAudioObjectPropertyScopeGlobal;
  addr.mElement := kAudioObjectPropertyElementMain;
  cfName := nil;
  size := SizeOf(cfName);
  if AudioObjectGetPropertyData(aDevice, @addr, 0, nil, size, @cfName) = MA_CA_OK then
  begin
    if cfName <> nil then
    begin
      if CFStringGetCString(cfName, @buf[0], SizeOf(buf), kCFStringEncodingUTF8) then
        Result := string(AnsiString(PAnsiChar(@buf[0])));
      CFRelease(cfName);
    end;
  end;
end;

{ Counts the channels a device exposes in the given direction. }
function ma_ca_device_channels (aDevice: UInt32; aCapture: Boolean): Integer;
var
  addr: TAudioObjectPropertyAddress;
  size: UInt32;
  data: Pointer;
  list: PAudioBufferList;
  i: Integer;
begin
  Result := 0;
  addr.mSelector := kAudioDevicePropertyStreamConfiguration;
  if aCapture then
    addr.mScope := kAudioObjectPropertyScopeInput
  else
    addr.mScope := kAudioObjectPropertyScopeOutput;
  addr.mElement := kAudioObjectPropertyElementMain;
  data := nil;
  size := 0;
  if AudioObjectGetPropertyDataSize(aDevice, @addr, 0, nil, size) <> MA_CA_OK then
    Exit;
  if size = 0 then
    Exit;
  GetMem(data, size);
  try
    if AudioObjectGetPropertyData(aDevice, @addr, 0, nil, size, data) = MA_CA_OK then    begin
      list := PAudioBufferList(data);
      for i := 0 to Integer(list^.mNumberBuffers) - 1 do
        Inc(Result, Integer(list^.mBuffers[i].mNumberChannels));
    end;
  finally
    FreeMem(data);
  end;
end;

function ma_ca_default_device (aCapture: Boolean): UInt32;
var
  addr: TAudioObjectPropertyAddress;
  device: UInt32;
  size: UInt32;
begin
  Result := 0;
  device := 0;
  size := SizeOf(device);
  addr.mSelector := kAudioHardwarePropertyDefaultOutputDevice;
  if aCapture then
    addr.mSelector := kAudioHardwarePropertyDefaultInputDevice;
  addr.mScope := kAudioObjectPropertyScopeGlobal;
  addr.mElement := kAudioObjectPropertyElementMain;
  if AudioObjectGetPropertyData(kAudioObjectSystemObject, @addr, 0, nil, size, @device) = MA_CA_OK then
    Result := device;
end;

function ma_ca_render_playback (aRefCon: Pointer; aFlags: Pointer; aTimeStamp: Pointer;
  aBus, aFrames: UInt32; aData: Pointer): OSStatus; cdecl;
begin
  Result := TmaCoreAudioBackend(aRefCon).RenderPlayback(aFlags, aTimeStamp, aBus, aFrames, aData);
end;

function ma_ca_render_capture (aRefCon: Pointer; aFlags: Pointer; aTimeStamp: Pointer;
  aBus, aFrames: UInt32; aData: Pointer): OSStatus; cdecl;
begin
  Result := TmaCoreAudioBackend(aRefCon).RenderCapture(aFlags, aTimeStamp, aBus, aFrames, aData);
end;

{ ---------------------------------------------------------------------- }
{ Backend                                                                }
{ ---------------------------------------------------------------------- }

constructor TmaCoreAudioBackend.Create;
begin
  inherited Create;
  FDevice := 0;
end;

destructor TmaCoreAudioBackend.Destroy;
begin
  ReleaseUnit;
  inherited Destroy;
end;

procedure TmaCoreAudioBackend.ReleaseUnit;
begin
  if FScratch <> nil then
  begin
    ma_free(FScratch, ma_allocation_callbacks_init);
    FScratch := nil;
  end;
  if FScratchList <> nil then
  begin
    ma_free(FScratchList, ma_allocation_callbacks_init);
    FScratchList := nil;
  end;
  if FUnit <> nil then
  begin
    AudioOutputUnitStop(FUnit);
    AudioUnitUninitialize(FUnit);
    AudioComponentInstanceDispose(FUnit);
    FUnit := nil;
  end;
  FStarted := False;
end;

function TmaCoreAudioBackend.GetName: string;
begin
  Result := 'CoreAudio';
end;

function TmaCoreAudioBackend.GetBackendId: ma_backend;
begin
  Result := ma_backend_coreaudio;
end;

function TmaCoreAudioBackend.InitDevice (aHost: TmaDeviceHost; var aDescriptor: ma_backend_descriptor): ma_result;
var
  desc: TAudioComponentDescription;
  component: Pointer;
  asbd: TAudioStreamBasicDescription;
  cb: TAURenderCallbackStruct;
  device: UInt32;
  size: UInt32;
  enable: UInt32;
  frames: UInt32;
begin
  FHost := aHost;
  FCapture := (aDescriptor.DeviceType and ma_device_type_capture) <> 0;
  Result := MA_FAILED_TO_OPEN_BACKEND_DEVICE;

  ReleaseUnit;

  FillChar(desc, SizeOf(desc), 0);
  desc.componentType := kAudioUnitType_Output;
  if FCapture then
    desc.componentSubType := kAudioUnitSubType_HALOutput
  else
    desc.componentSubType := kAudioUnitSubType_DefaultOutput;
  desc.componentManufacturer := kAudioUnitManufacturer_Apple;

  component := AudioComponentFindNext(nil, @desc);
  if component = nil then
    Exit(MA_NO_BACKEND);
  if AudioComponentInstanceNew(component, FUnit) <> MA_CA_OK then
  begin
    FUnit := nil;
    Exit;
  end;

  { Resolve the endpoint: explicit id, otherwise the system default. }
  device := ma_ca_get_id(aDescriptor.DeviceId);
  if device = 0 then
    device := ma_ca_default_device(FCapture);
  if device = 0 then
    Exit(MA_NO_DEVICE);
  FDevice := device;
  FDeviceName := ma_ca_device_name(device);

  if FCapture then
  begin
    { HAL unit: input on bus 1, output off on bus 0. }
    enable := 1;
    AudioUnitSetProperty(FUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Input, 1, @enable, SizeOf(enable));
    enable := 0;
    AudioUnitSetProperty(FUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, 0, @enable, SizeOf(enable));
    AudioUnitSetProperty(FUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, @device, SizeOf(device));

    { Client side of the input bus is forced to float32 interleaved. }
    FillChar(asbd, SizeOf(asbd), 0);
    asbd.mSampleRate := aDescriptor.SampleRate;
    asbd.mFormatID := kAudioFormatLinearPCM;
    asbd.mFormatFlags := kAudioFormatFlagIsFloat or kAudioFormatFlagIsPacked;
    asbd.mChannelsPerFrame := aDescriptor.Channels;
    asbd.mBitsPerChannel := 32;
    asbd.mFramesPerPacket := 1;
    asbd.mBytesPerFrame := asbd.mChannelsPerFrame * 4;
    asbd.mBytesPerPacket := asbd.mBytesPerFrame;
    if AudioUnitSetProperty(FUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 1, @asbd, SizeOf(asbd)) <> MA_CA_OK then
    begin
      ma_backend_log(ma_log_level_error, 'CoreAudio: capture stream format rejected');
      Exit(MA_FORMAT_NOT_SUPPORTED);
    end;

    FillChar(cb, SizeOf(cb), 0);
    cb.inputProc := @ma_ca_render_capture;
    cb.inputProcRefCon := Self;
    if AudioUnitSetProperty(FUnit, kAudioOutputUnitProperty_SetInputCallback, kAudioUnitScope_Global, 1, @cb, SizeOf(cb)) <> MA_CA_OK then
      Exit(MA_FAILED_TO_OPEN_BACKEND_DEVICE);
  end
  else
  begin
    if aDescriptor.DeviceId.Backend = ma_backend_coreaudio then
      AudioUnitSetProperty(FUnit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0, @device, SizeOf(device));

    FillChar(asbd, SizeOf(asbd), 0);
    asbd.mSampleRate := aDescriptor.SampleRate;
    asbd.mFormatID := kAudioFormatLinearPCM;
    asbd.mFormatFlags := kAudioFormatFlagIsFloat or kAudioFormatFlagIsPacked;
    asbd.mChannelsPerFrame := aDescriptor.Channels;
    asbd.mBitsPerChannel := 32;
    asbd.mFramesPerPacket := 1;
    asbd.mBytesPerFrame := asbd.mChannelsPerFrame * 4;
    asbd.mBytesPerPacket := asbd.mBytesPerFrame;
    if AudioUnitSetProperty(FUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, @asbd, SizeOf(asbd)) <> MA_CA_OK then
    begin
      { The hardware rate is fixed on most Macs and all iOS devices; adopt it. }
      size := SizeOf(asbd);
      if AudioUnitGetProperty(FUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, @asbd, size) <> MA_CA_OK then
        Exit(MA_FORMAT_NOT_SUPPORTED);
      aDescriptor.SampleRate := ma_uint32(Round(asbd.mSampleRate));
      asbd.mSampleRate := aDescriptor.SampleRate;
      asbd.mFormatID := kAudioFormatLinearPCM;
      asbd.mFormatFlags := kAudioFormatFlagIsFloat or kAudioFormatFlagIsPacked;
      asbd.mChannelsPerFrame := aDescriptor.Channels;
      asbd.mBitsPerChannel := 32;
      asbd.mFramesPerPacket := 1;
      asbd.mBytesPerFrame := asbd.mChannelsPerFrame * 4;
      asbd.mBytesPerPacket := asbd.mBytesPerFrame;
      if AudioUnitSetProperty(FUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, @asbd, SizeOf(asbd)) <> MA_CA_OK then
        Exit(MA_FORMAT_NOT_SUPPORTED);
    end;

    FillChar(cb, SizeOf(cb), 0);
    cb.inputProc := @ma_ca_render_playback;
    cb.inputProcRefCon := Self;
    if AudioUnitSetProperty(FUnit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, @cb, SizeOf(cb)) <> MA_CA_OK then
      Exit(MA_FAILED_TO_OPEN_BACKEND_DEVICE);
  end;

  size := SizeOf(frames);
  frames := 512;
  if AudioUnitGetProperty(FUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, @frames, size) <> MA_CA_OK then
    frames := 512;

  if AudioUnitInitialize(FUnit) <> MA_CA_OK then
    Exit(MA_FAILED_TO_OPEN_BACKEND_DEVICE);

  FChannels := aDescriptor.Channels;
  FSampleRate := aDescriptor.SampleRate;
  FFramesPerSlice := frames;
  if FFramesPerSlice = 0 then
    FFramesPerSlice := 512;

  FScratchFrames := FFramesPerSlice;
  FScratch := ma_malloc(NativeUInt(FScratchFrames) * FChannels * 4, ma_allocation_callbacks_init);
  if FScratch = nil then
    Exit(MA_OUT_OF_MEMORY);
  if FCapture then
  begin
    FScratchList := ma_malloc(SizeOf(TAudioBufferList) + SizeOf(TAudioBuffer) * 8, ma_allocation_callbacks_init);
    if FScratchList = nil then
      Exit(MA_OUT_OF_MEMORY);
  end;

  aDescriptor.Format := ma_format_f32;
  aDescriptor.Channels := FChannels;
  aDescriptor.SampleRate := FSampleRate;
  aDescriptor.PeriodSizeInFrames := FFramesPerSlice;
  ma_ca_set_id(aDescriptor.ActualDeviceId, FDevice);

  ma_backend_log(ma_log_level_info, Format('CoreAudio: opened "%s" %d Hz %d ch, slice %d',
    [FDeviceName, FSampleRate, FChannels, FFramesPerSlice]));
  Result := MA_SUCCESS;
end;

procedure TmaCoreAudioBackend.UninitDevice;
begin
  Stop;
  ReleaseUnit;
end;

function TmaCoreAudioBackend.Start: ma_result;
begin
  if FUnit = nil then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FStarted then
    Exit(MA_SUCCESS);
  if AudioOutputUnitStart(FUnit) <> MA_CA_OK then
    Exit(MA_FAILED_TO_START_BACKEND_DEVICE);
  FStarted := True;
  Result := MA_SUCCESS;
end;

function TmaCoreAudioBackend.Stop: ma_result;
begin
  if FUnit <> nil then
    AudioOutputUnitStop(FUnit);
  FStarted := False;
  Result := MA_SUCCESS;
end;

function TmaCoreAudioBackend.RenderPlayback (aFlags: Pointer; aTimeStamp: Pointer;
  aBus, aFrames: UInt32; aData: Pointer): OSStatus;
var
  list: PAudioBufferList;
  p: PByte;
  got: ma_uint32;
begin
  Result := 0;
  if aData = nil then
    Exit;
  list := PAudioBufferList(aData);
  if list^.mNumberBuffers = 0 then
    Exit;
  { The stream format is interleaved, so there is a single buffer. }
  p := PByte(list^.mBuffers[0].mData);
  if p = nil then
    Exit;
  got := 0;
  if FHost <> nil then
    FHost.BackendReadFrames(p, aFrames, got);
  if got < aFrames then
  begin
    if FHost <> nil then
      FHost.BackendSilence(p + NativeUInt(got) * FChannels * 4, aFrames - got)
    else
      FillChar((p + NativeUInt(got) * FChannels * 4)^, NativeUInt(aFrames - got) * FChannels * 4, 0);
  end;
end;

function TmaCoreAudioBackend.RenderCapture (aFlags: Pointer; aTimeStamp: Pointer;
  aBus, aFrames: UInt32; aData: Pointer): OSStatus;
var
  list: PAudioBufferList;
  got: ma_uint32;
begin
  Result := 0;
  if (FUnit = nil) or (FScratch = nil) or (FScratchList = nil) then
    Exit;
  list := PAudioBufferList(FScratchList);
  list^.mNumberBuffers := 1;
  list^.mBuffers[0].mNumberChannels := FChannels;
  list^.mBuffers[0].mDataByteSize := aFrames * FChannels * 4;
  list^.mBuffers[0].mData := FScratch;
  if AudioUnitRender(FUnit, aFlags, aTimeStamp, 1, aFrames, list) <> MA_CA_OK then
    Exit;
  if FHost <> nil then
    FHost.BackendWriteFrames(FScratch, aFrames, got);
end;

function TmaCoreAudioBackend.Enumerate (aCapture: Boolean; var aInfos: ma_device_info_array): ma_result;
var
  addr: TAudioObjectPropertyAddress;
  size: UInt32;
  data: Pointer;
  list: PUInt32;
  count, i, channels, idx: Integer;
  device, defDevice: UInt32;
begin
  SetLength(aInfos, 0);
  addr.mSelector := kAudioHardwarePropertyDevices;
  addr.mScope := kAudioObjectPropertyScopeGlobal;
  addr.mElement := kAudioObjectPropertyElementMain;
  size := 0;
  if AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, @addr, 0, nil, size) <> MA_CA_OK then
    Exit(MA_ERROR);
  if size = 0 then
    Exit(MA_SUCCESS);
  data := nil;
  GetMem(data, size);
  try
    if AudioObjectGetPropertyData(kAudioObjectSystemObject, @addr, 0, nil, size, data) <> MA_CA_OK then
      Exit(MA_ERROR);
    count := size div SizeOf(UInt32);
    list := PUInt32(data);
    defDevice := ma_ca_default_device(aCapture);
    idx := 0;
    SetLength(aInfos, count);
    for i := 0 to count - 1 do
    begin
      device := list[i];
      channels := ma_ca_device_channels(device, aCapture);
      if channels <= 0 then
        Continue;
      FillChar(aInfos[idx], SizeOf(aInfos[idx]), 0);
      ma_ca_set_id(aInfos[idx].Id, device);
      aInfos[idx].IsDefault := (device = defDevice);
      ma_ca_set_name(aInfos[idx].Name, ma_ca_device_name(device));
      aInfos[idx].NativeFormat := ma_format_f32;
      aInfos[idx].NativeChannels := ma_uint32(channels);
      aInfos[idx].NativeSampleRate := FSampleRate;
      if aInfos[idx].NativeSampleRate = 0 then
        aInfos[idx].NativeSampleRate := 44100;
      Inc(idx);
    end;
    SetLength(aInfos, idx);
  finally
    FreeMem(data);
  end;
  Result := MA_SUCCESS;
end;

function TmaCoreAudioBackend.GetDefaultDeviceId (aCapture: Boolean; out aId: ma_device_id): ma_result;
var
  device: UInt32;
begin
  device := ma_ca_default_device(aCapture);
  if device = 0 then
  begin
    ma_device_id_clear(aId);
    Exit(MA_NO_DEVICE);
  end;
  ma_ca_set_id(aId, device);
  Result := MA_SUCCESS;
end;

function ma_coreaudio_backend_create: TmaDeviceBackend;
begin
  Result := TmaCoreAudioBackend.Create;
end;

{$ENDIF}

end.
