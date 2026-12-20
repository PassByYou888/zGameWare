{ ****************************************************************************** }
{ * Z.MiniAudio.Engine                                                     * }
{ * ------------------------------------------------------------------------ * }
{ * Small mixer built on top of TmaDevice: the practical core of ma_engine.   * }
{ *                                                                          * }
{ *  - the engine owns a playback device and mixes in float32                * }
{ *  - sounds are decoded on demand through TmaDecoder (any supported        * }
{ *    container), so a sound is just a file plus playback state             * }
{ *  - per sound: volume, looping, fade in/out, stop, position, pitch (via   * }
{ *    the linear resampler in Z.MiniAudio.Resampler)                        * }
{ *  - engine wide: master volume, frame counter, peak level                 * }
{ *                                                                          * }
{ * The full ma_engine node graph (arbitrary routing, effects, resource       * }
{ * manager, spatialisation) is not ported yet; this unit covers the          * }
{ * "play these files simultaneously" use case with a flat graph.             * }
{ ****************************************************************************** }

unit GW.MiniAudio.Engine;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, SyncObjs,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.DataSource,
  GW.MiniAudio.Decoder,
  GW.MiniAudio.Resampler,
  GW.MiniAudio.ChannelConverter,
  GW.MiniAudio.NodeGraph,
  GW.MiniAudio.Spatializer,
  GW.MiniAudio.ResourceManager,
  GW.MiniAudio.Device;

type
  TmaEngine = class;
  TmaSoundGroup = class;
  TmaSound = class;

  ma_engine_config = record
    SampleRate: ma_uint32;      { 0 = device default }
    Channels: ma_uint32;        { 0 = device default }
    Volume: Single;             { master volume, 1.0 = unity }
    Backend: ma_backend;        { ma_backend_count = automatic }
    DeviceConfig: ma_device_config;
  end;

  { One playing (or paused) instance of a file. }
  TmaSound = class
  private
    FEngine: TmaEngine;
    FGroup: TmaSoundGroup;
    FSource: TmaDataSource;
    FVolume: Single;
    FTargetVolume: Single;
    FFadeStep: Single;
    FLooping: Boolean;
    FPlaying: Boolean;
    FOneShot: Boolean;
    FBuffer: PSingle;           { interleaved f32 chunk }
    FBufferFrames: ma_uint32;
    FBufferPos: ma_uint32;      { frames already consumed }
    FPosition: ma_uint64;
    FFileName: string;
    { Pitch support: when FPitch <> 1 the decoded chunk is run through a linear
      resampler (sampleRateIn = pitch * sampleRate, sampleRateOut =
      sampleRate), so the sound plays faster/higher without changing the
      device rate. FPitchBuf holds the converted frames. }
    FPitch: Single;
    FResampler: TmaLinearResampler;
    FPitchBuf: PSingle;
    FPitchCap: ma_uint32;
    FPitchCount: ma_uint32;
    FPitchPos: ma_uint32;
    { Doppler: the spatializer publishes a pitch ratio every block; it is
      folded into the same resampler as FPitch, so a moving source really does
      change pitch instead of only changing level. FAppliedRatio is what the
      resampler is currently set to. }
    FAppliedRatio: Single;
    { Channel mapping: a source may have more or fewer channels than the
      engine. The chunk is then read in the source layout and converted with
      the ma_channel_converter port before it reaches the mix bus. }
    FSourceChannels: ma_uint32;
    FConv: TmaChannelConverter;
    FConvBuf: PSingle;
    FMapIn: ma_map_array;
    FHasMapIn: Boolean;
    FMixMode: ma_channel_mix_mode;
    { Optional per sound effect chain: the chunk is pushed through a node graph
      before it reaches the mix bus. }
    FEffects: TmaNodeGraph;
    FSrcNode: TmaPcmSourceNode;
    FChainBuf: PSingle;
    FChainCap: ma_uint32;
    FSpat: TmaSpatializerNode;
    { Tail bookkeeping: how long the chain has been quiet. }
    FSilentFrames: ma_uint64;
    FTailFrames: ma_uint64;
    { When True (the default), the mixer frees the sound as soon as it stops.
      When False the caller keeps the object alive and must hand it back with
      TmaEngine.ReleaseSound; this is what lets a wrapper keep a control handle
      without racing the mixer thread. }
    FAutoRelease: Boolean;
    procedure RebuildConverter;
    function GetConversionPath: ma_channel_conversion_path;
    procedure RefillBuffer;
    procedure EnsurePitchBuffer;
    { Fills FPitchBuf from the decoder, returns False at the end of the sound. }
    function FillPitchBuffer: Boolean;
    function MixResampled (aDst: PSingle; aFrames: ma_uint32): ma_uint32;
    { Points the resampler at aPitch (doppler already folded in) and makes sure
      the scratch buffer is there. }
    procedure ApplyPitchRatio (aRatio: Single);
    { Mixes up to aFrames into aDst (interleaved f32, engine layout), returns
      the number of frames actually written (0 when the sound finished). }
    function Mix (aDst: PSingle; aFrames: ma_uint32): ma_uint32;
    procedure AdvanceVolume;
  public
    { Takes ownership of aSource. }
    constructor Create (aEngine: TmaEngine; aSource: TmaDataSource; const aFileName: string); overload;
    { Convenience: wraps the decoder in a source and takes ownership of it. }
    constructor Create (aEngine: TmaEngine; aDecoder: TmaDecoder; const aFileName: string); overload;
    destructor Destroy; override;

    procedure Stop;
    procedure SetVolume (aVolume: Single);
    { Linear fade from the current gain to aVolume over aMilliseconds. }
    procedure FadeTo (aVolume: Single; aMilliseconds: ma_uint32);
    { Playback speed, 1.0 = the file as recorded. 2.0 plays twice as fast (one
      octave up), 0.5 twice as slow. Values <= 0 are ignored, like upstream. }
    procedure SetPitch (aPitch: Single);
    { Renders up to aFrames of this sound straight into aDst (interleaved f32,
      engine layout) without going through the mix bus: the same code the
      engine runs, exposed for offline rendering and for tests. The sound
      advances, exactly as if the engine had pulled these frames. }
    function RenderPcmFrames (aDst: PSingle; aFrames: ma_uint32): ma_uint32;
    { How the source layout is folded into the engine layout, and which speaker
      positions the source is assumed to have. Both only matter when the source
      channel count differs from the engine's; both rebuild the converter, so
      set them before the sound starts. }
    { Creates the per sound effect chain and returns its graph. The sound's PCM
      is pushed into SourceNode, so effects are added by wiring SourceNode (or the
      last node of the chain) into the graph endpoint; the result replaces the
      chunk before mixing. Created lazily, freed with the sound. }
    function CreateEffects: TmaNodeGraph;
    { Adds a spatializer to the effect chain: SourceNode -> spatializer -> endpoint,
      so the sound is panned and attenuated by its position against the listener.
      Created lazily; returns nil only if the graph cannot be built. }
    function CreateSpatializer: TmaSpatializerNode;
    { Shortcut for Spatializer.Position (ma_sound_set_position). }
    procedure SetPosition (aX, aY, aZ: Single);
    procedure SetMixMode (aMode: ma_channel_mix_mode);
    procedure SetChannelMapIn (const aMap: ma_map_array);

    property Volume: Single read FVolume;
    property SourceChannels: ma_uint32 read FSourceChannels;
    property Effects: TmaNodeGraph read FEffects;
    property SourceNode: TmaPcmSourceNode read FSrcNode;
    property Spatializer: TmaSpatializerNode read FSpat;
    property ConversionPath: ma_channel_conversion_path read GetConversionPath;
    property Pitch: Single read FPitch write SetPitch;
    property Looping: Boolean read FLooping write FLooping;
    property IsPlaying: Boolean read FPlaying;
    { False keeps the object valid after playback ends; release it with
      TmaEngine.ReleaseSound. A sound is never freed by the mixer while this is
      False. }
    property AutoRelease: Boolean read FAutoRelease write FAutoRelease;
    property PositionInPcmFrames: ma_uint64 read FPosition;
    property FileName: string read FFileName;
    { The bus this sound feeds; nil means the engine master. Set when the sound is
      created and not changed afterwards. }
    property Group: TmaSoundGroup read FGroup;
  end;

  { A bus that several sounds feed into. Groups can be nested: a child group is
    mixed into its parent before the parent gain is applied, so the effective
    gain of a sound is the product of the gains along the chain. Every group
    keeps its own peak meter and its own linear fade, like ma_sound_group. }
  TmaSoundGroup = class
  private
    FEngine: TmaEngine;
    FName: string;
    FVolume: Single;
    FTargetVolume: Single;
    FFadeStep: Single;
    FPeak: Single;
    FSounds: TList;           { TmaSound with Group = Self }
    FGroups: TList;           { child TmaSoundGroup }
    FScratch: PSingle;
    FScratchFrames: ma_uint32;
    procedure AdvanceVolume;
    procedure EnsureScratch (aFrames: ma_uint32);
    { Mixes the group (and its children) into aDst, applying this group gain.
      Called by the engine while the engine lock is held. }
    function MixInto (aDst: PSingle; aFrames: ma_uint32): ma_uint32;
  public
    constructor Create (aEngine: TmaEngine; const aName: string = '';
      aVolume: Single = 1.0);
    destructor Destroy; override;
    procedure SetVolume (aVolume: Single);
    { Linear fade from the current gain to aVolume over aMilliseconds. }
    procedure FadeTo (aVolume: Single; aMilliseconds: ma_uint32);
    function TakePeak: Single;
    function SoundCount: Integer;
    property Volume: Single read FVolume;
    property Name: string read FName;
  end;

  TmaEngine = class
  private
    FContext: TmaContext;
    FDevice: TmaDevice;
    FConfig: ma_engine_config;
    FSampleRate: ma_uint32;
    FChannels: ma_uint32;
    FVolume: Single;
    FSounds: TList;
    FGroups: TList;
    FResMgr: TmaResourceManager;
    FLock: TCriticalSection;
    FFramesRendered: ma_uint64;
    FPeak: Single;
    FStarted: Boolean;
    { The engine wide listener. Upstream keeps one ma_spatializer_listener per
      engine and every spatializer reads it; here a node owns (and frees) its own
      listener object, so this one is the master copy: new spatializers are
      seeded from it and SyncListener pushes it into the ones already playing. }
    FListener: TmaSpatializerListener;
    function GetListener: TmaSpatializerListener;
    procedure DeviceData (aUserData: Pointer; aOutput, aInput: Pointer; aFrames: ma_uint32);
    function MixBlock (aDst: PSingle; aFrames: ma_uint32): ma_uint32;
  public
    constructor Create;
    destructor Destroy; override;

    function Init (const aConfig: ma_engine_config): ma_result;
    procedure Uninit;
    function Start: ma_result;
    function Stop: ma_result;

    { Loads a file and starts playing it. The engine owns the returned sound
      and frees it when playback ends (or immediately on Uninit). }
    { aNativeChannels = False decodes straight to the engine layout (the
      cheapest path). True keeps the file's own channel count and lets the
      sound fold it down with the channel converter, which is what makes the
      surround handling visible (and audible) for a 5.1 file. }
    function PlaySoundFile (const aFileName: string; aVolume: Single = 1.0;
      aLooping: Boolean = False; aGroup: TmaSoundGroup = nil;
      aNativeChannels: Boolean = False; aAutoRelease: Boolean = True): TmaSound;
    { Plays a file through the resource manager: the first call decodes and
      caches it, later calls reuse the cached PCM, which is what upstream does
      with its engine level ma_resource_manager. }
{ Plays a file whose bytes are cached instead of its decoded frames (upstream
      never_decode): the cache keeps the compressed file and every sound decodes its
      own stream from it, so many instances of one file share one cached copy. }
    function PlaySoundEncoded (const aFileName: string; aVolume: Single = 1.0;
      aLooping: Boolean = False; aGroup: TmaSoundGroup = nil;
      aAutoRelease: Boolean = True): TmaSound;
    function PlaySoundCached (const aFileName: string; aVolume: Single = 1.0;
      aLooping: Boolean = False; aGroup: TmaSoundGroup = nil;
      aAutoRelease: Boolean = True): TmaSound;
    { Decodes a file into the cache without playing it (synchronous). }
    function PreloadSound (const aFileName: string): ma_result;
    { Plays any data source (a generator, a resource source, an audio buffer).
      The engine takes ownership of aSource, also when it refuses to play it. }
    function PlaySoundSource (aSource: TmaDataSource; aVolume: Single = 1.0;
      aLooping: Boolean = False; aGroup: TmaSoundGroup = nil;
      aAutoRelease: Boolean = True): TmaSound;

    { Safe control of a sound created with AutoRelease = False. StopSound only
      asks the mixer to stop, under the engine lock. ReleaseSound stops the
      sound, removes it from its bus or from the master list, and frees it
      atomically with respect to the mixer thread. IsSoundPlaying reads the
      playback flag under the same lock. Never pass a finished sound that was
      created with AutoRelease = True to these methods: the mixer may already
      have freed it. }
    procedure StopSound (aSound: TmaSound);
    procedure ReleaseSound (aSound: TmaSound);
    function IsSoundPlaying (aSound: TmaSound): Boolean;

    { Created by Init with the engine format, channels and rate. }
    property ResourceManager: TmaResourceManager read FResMgr;

    { Creates a bus. With aParent the bus is nested inside it, so its gain multiplies
      the parent gain. The engine owns every group and frees it on Uninit. }
    function CreateSoundGroup (const aName: string = '';
      aVolume: Single = 1.0; aParent: TmaSoundGroup = nil): TmaSoundGroup;
    procedure SetMasterVolume (aVolume: Single);
    { The one listener every spatialized sound in this engine hears. Its state is
      the reference: a spatializer created later starts from it, so the order of
      "set the listener" and "play the sound" no longer changes the result.
      Writing the fields of this object directly is fine - call SyncListener
      afterwards to push them into the sounds that are already playing. }
    property Listener: TmaSpatializerListener read GetListener;
    { Copies Listener into every live spatializer (ma_engine_listener update).
      Sounds without a spatializer ignore it. }
    procedure SyncListener;
    { Moves the listener heard by every spatialized sound (ma_engine_listener).
      Sounds without a spatializer ignore it. }
    procedure SetListenerPosition (aX, aY, aZ: Single);
    procedure SetListenerDirection (aX, aY, aZ: Single);

    property SampleRate: ma_uint32 read FSampleRate;
    property Channels: ma_uint32 read FChannels;
    property MasterVolume: Single read FVolume;
    property FramesRendered: ma_uint64 read FFramesRendered;
    { Highest absolute sample value produced since the last read. }
    function TakePeak: Single;
    function SoundCount: Integer;
  end;

function ma_engine_config_init: ma_engine_config;

implementation

function ma_engine_config_init: ma_engine_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.SampleRate := 0;
  Result.Channels := 0;
  Result.Volume := 1.0;
  Result.Backend := ma_backend_count;
  Result.DeviceConfig := ma_device_config_init(ma_device_type_playback);
end;

{ ---------------------------------------------------------------------- }
{ Decoder source                                                          }
{ ---------------------------------------------------------------------- }

{ Turns a TmaDecoder into the TmaDataSource the engine feeds the mixer with,
  so a sound can play either from a file (this class) or from the resource
  manager's cached PCM (TmaResourceSource) without the mixer noticing. }
type
  TmaDecoderSource = class (TmaDataSource)
  private
    FDecoder: TmaDecoder;
  public
    constructor Create (aDecoder: TmaDecoder);
    destructor Destroy; override;
    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result; override;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; override;
    function GetFormat (out aFormat: ma_format; out aChannels: ma_uint32; out aSampleRate: ma_uint32): ma_result; override;
    function GetLengthInPcmFrames: ma_uint64; override;
    function GetCursorInPcmFrames: ma_uint64; override;
    function IsAtEnd: Boolean; override;
  end;

constructor TmaDecoderSource.Create (aDecoder: TmaDecoder);
begin
  inherited Create;
  FDecoder := aDecoder;
end;

destructor TmaDecoderSource.Destroy;
begin
  FDecoder.Free;
  inherited;
end;

function TmaDecoderSource.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
begin
  Result := FDecoder.ReadPcmFrames(aDst, aFrameCount, aFramesRead);
end;

function TmaDecoderSource.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  Result := FDecoder.SeekToPcmFrame(aFrameIndex);
end;

function TmaDecoderSource.GetFormat (out aFormat: ma_format;
  out aChannels: ma_uint32; out aSampleRate: ma_uint32): ma_result;
begin
  aFormat := FDecoder.Format;
  aChannels := FDecoder.Channels;
  aSampleRate := FDecoder.SampleRate;
  Result := MA_SUCCESS;
end;

function TmaDecoderSource.GetLengthInPcmFrames: ma_uint64;
begin
  Result := FDecoder.GetLengthInPcmFrames;
end;

function TmaDecoderSource.GetCursorInPcmFrames: ma_uint64;
begin
  Result := FDecoder.GetCursorInPcmFrames;
end;

function TmaDecoderSource.IsAtEnd: Boolean;
begin
  Result := FDecoder.IsAtEnd;
end;

{ ---------------------------------------------------------------------- }
{ TmaSound                                                               }
{ ---------------------------------------------------------------------- }

constructor TmaSound.Create (aEngine: TmaEngine; aSource: TmaDataSource;
  const aFileName: string);
var
  fmt: ma_format;
  srcCh, rate: ma_uint32;
begin
  inherited Create;
  FEngine := aEngine;
  FGroup := nil;
  FSource := aSource;
  FFileName := aFileName;
  FVolume := 1.0;
  FTargetVolume := 1.0;
  FFadeStep := 0;
  FLooping := False;
  FPlaying := True;
  FAutoRelease := True;
  FBufferFrames := 4096;
  FBuffer := ma_malloc(NativeUInt(FBufferFrames) * aEngine.Channels * SizeOf(Single),
    ma_allocation_callbacks_init);
  if FBuffer = nil then
    raise EOutOfMemory.Create('TmaSound: out of memory');
  FBufferPos := FBufferFrames;  { force a refill on first mix }
  FPitch := 1.0;
  FAppliedRatio := 1.0;
  FResampler := nil;
  FPitchBuf := nil;
  FPitchCap := 0;
  FPitchCount := 0;
  FPitchPos := 0;

  FConv := nil;
  FConvBuf := nil;
  FEffects := nil;
  FSrcNode := nil;
  FChainBuf := nil;
  FChainCap := 0;
  FSpat := nil;
  FSilentFrames := 0;
  FTailFrames := 0;
  FHasMapIn := False;
  { Same default as ma_data_converter_config_init, so decoding straight to the
    engine layout and decoding natively then folding down agree exactly. }
  FMixMode := ma_channel_mix_mode_simple;
  { The source may already speak the engine layout (the file players decode
    straight to it), in which case no conversion is needed at all. }
  FSourceChannels := aEngine.Channels;
  aSource.GetFormat(fmt, srcCh, rate);
  if (srcCh > 0) and (srcCh <> aEngine.Channels) then
  begin
    FSourceChannels := srcCh;
    FConvBuf := ma_malloc(NativeUInt(FBufferFrames) * srcCh * SizeOf(Single),
      ma_allocation_callbacks_init);
    if FConvBuf = nil then
      raise EOutOfMemory.Create('TmaSound: out of memory');
    RebuildConverter;
  end;
end;

constructor TmaSound.Create (aEngine: TmaEngine; aDecoder: TmaDecoder;
  const aFileName: string);
begin
  Create(aEngine, TmaDecoderSource.Create(aDecoder), aFileName);
end;

destructor TmaSound.Destroy;
begin
  { The node graph owns only its endpoint. FSrcNode and FSpat are created by this
    sound, so this sound frees them; the spatializer goes first because it sits
    between the source and the endpoint. Without these two lines every sound that
    ever had a spatializer leaked two node objects plus their buses. }
  FreeAndNil(FSpat);
  FreeAndNil(FSrcNode);
  FEffects.Free;    { owns the endpoint node }
  if FChainBuf <> nil then
    ma_free(FChainBuf, ma_allocation_callbacks_init);
  FConv.Free;
  if FConvBuf <> nil then
    ma_free(FConvBuf, ma_allocation_callbacks_init);
  FSource.Free;
  FResampler.Free;
  if FBuffer <> nil then
    ma_free(FBuffer, ma_allocation_callbacks_init);
  if FPitchBuf <> nil then
    ma_free(FPitchBuf, ma_allocation_callbacks_init);
  inherited Destroy;
end;

function TmaSound.RenderPcmFrames (aDst: PSingle; aFrames: ma_uint32): ma_uint32;
begin
  Result := Mix(aDst, aFrames);
end;

function TmaSound.CreateEffects: TmaNodeGraph;
begin
  if FEffects <> nil then
    Exit(FEffects);

  FEffects := TmaNodeGraph.Create(FEngine.Channels, FEngine.SampleRate);
  FSrcNode := TmaPcmSourceNode.Create(FEffects);
  { Straight wire by default: the graph then reproduces the chunk exactly, and
    the caller re-routes SourceNode to insert effects. }
  ma_node_attach_output_bus(FSrcNode, 0, FEffects.Endpoint, 0);

  FChainCap := FBufferFrames;
  FChainBuf := ma_malloc(NativeUInt(FChainCap) * FEngine.Channels * SizeOf(Single),
    ma_allocation_callbacks_init);
  if FChainBuf = nil then
    raise EOutOfMemory.Create('TmaSound: out of memory');
  Result := FEffects;
end;
function TmaSound.CreateSpatializer: TmaSpatializerNode;
var
  cfgS: ma_spatializer_config;
  cfgL: ma_spatializer_listener_config;
begin
  if FSpat <> nil then
    Exit(FSpat);
  { The chain is at the engine format already, so channels in = channels out,
    which is what the spatializer needs (the graph has a fixed channel count). }
  CreateEffects;
  cfgS := ma_spatializer_config_init(FEngine.Channels, FEngine.Channels);
  cfgL := ma_spatializer_listener_config_init(FEngine.Channels);
  FSpat := TmaSpatializerNode.Create(FEffects, cfgS, cfgL);
  { The node owns this listener, so it cannot be shared; seed it from the engine
    wide one instead. Without this, a sound spatialized after the listener moved
    would hear the room from the origin - the classic "set the listener before
    or after you play" trap. }
  FSpat.Listener.Assign(FEngine.Listener);
  ma_node_detach_all_output_buses(FSrcNode);
  ma_node_attach_output_bus(FSpat, 0, FEffects.Endpoint, 0);
  ma_node_attach_output_bus(FSrcNode, 0, FSpat, 0);
  Result := FSpat;
end;

procedure TmaSound.SetPosition (aX, aY, aZ: Single);
begin
  if CreateSpatializer <> nil then
    FSpat.Spatializer.Position := ma_vec3f_init_3f(aX, aY, aZ);
end;
procedure TmaSound.SetMixMode (aMode: ma_channel_mix_mode);
begin
  if aMode = FMixMode then
    Exit;
  FMixMode := aMode;
  RebuildConverter;
end;

procedure TmaSound.SetChannelMapIn (const aMap: ma_map_array);
var
  i: Integer;
begin
  FMapIn := aMap;
  FHasMapIn := False;
  for i := 0 to Integer(FSourceChannels) - 1 do
    if FMapIn[i] <> ma_channel_none then
      FHasMapIn := True;
  RebuildConverter;
end;

{ (Re)builds the layout converter. It is nil when the source already speaks the
  engine layout, which keeps the common case free of any conversion. }
procedure TmaSound.RebuildConverter;
var
  cfg: ma_channel_converter_config;
begin
  FreeAndNil(FConv);
  if (FSourceChannels = 0) or (FSourceChannels = FEngine.Channels) then
    Exit;
  { The chunk already sitting in FBuffer was mixed with the old settings, so
    drop it and refill on the next mix: remapping takes effect immediately. }
  FBufferPos := FBufferFrames;
  cfg := ma_channel_converter_config_init(ma_format_f32, FSourceChannels,
    nil, FEngine.Channels, nil, FMixMode);
  if FHasMapIn then
    cfg.ChannelMapIn := @FMapIn[0];
  FConv := TmaChannelConverter.Create(cfg);
end;

function TmaSound.GetConversionPath: ma_channel_conversion_path;
begin
  if FConv = nil then
    Result := ma_channel_conversion_path_passthrough
  else
    Result := FConv.ConversionPath;
end;

procedure TmaSound.Stop;
begin
  FPlaying := False;
end;

procedure TmaSound.SetVolume (aVolume: Single);
begin
  FVolume := aVolume;
  FTargetVolume := aVolume;
  FFadeStep := 0;
end;

procedure TmaSound.FadeTo (aVolume: Single; aMilliseconds: ma_uint32);
var
  frames: Single;
begin
  FTargetVolume := aVolume;
  frames := aMilliseconds * FEngine.SampleRate / 1000;
  if frames < 1 then
  begin
    FVolume := aVolume;
    FFadeStep := 0;
  end
  else
    FFadeStep := (aVolume - FVolume) / frames;
end;

procedure TmaSound.AdvanceVolume;
begin
  if FFadeStep = 0 then
    Exit;
  FVolume := FVolume + FFadeStep;
  if ((FFadeStep > 0) and (FVolume >= FTargetVolume)) or
     ((FFadeStep < 0) and (FVolume <= FTargetVolume)) then
  begin
    FVolume := FTargetVolume;
    FFadeStep := 0;
  end;
end;

procedure TmaSound.RefillBuffer;
var
  read: ma_uint64;
  res: ma_result;
  target: PSingle;
  chained: ma_uint64;
  sourceEnded, silent: Boolean;
  i: Integer;
begin
  FBufferPos := 0;
  read := 0;
  { With a channel mismatch the chunk is read in the source layout and then
    folded into the engine layout; otherwise it lands straight in the mix
    buffer, which is the zero copy path the file players use. }
  if FConv <> nil then
    target := FConvBuf
  else
    target := FBuffer;
  res := FSource.ReadPcmFrames(target, FBufferFrames, read);
  if (read = 0) and FLooping then
  begin
    { Rewind and try once more; a looping sound never ends by itself. }
    if FSource.SeekToPcmFrame(0) = MA_SUCCESS then
      res := FSource.ReadPcmFrames(target, FBufferFrames, read);
  end;

  sourceEnded := read = 0;
  if sourceEnded then
  begin
    { Without a chain the sound simply ends. With one, the effects still hold
      energy (an echo tap, a reverb tail), so keep pushing silence until the
      chain itself goes quiet: stopping on the decoder end would cut the tail. }
    if FEffects = nil then
    begin
      FPlaying := False;
      FBufferFrames := 0;
      Exit;
    end;
    FillChar(FBuffer^, NativeUInt(FBufferFrames) * FEngine.Channels * SizeOf(Single), 0);
    read := FBufferFrames;
  end
  else if FConv <> nil then
    FConv.ProcessPcmFrames(FBuffer, FConvBuf, read);

  if FEffects <> nil then
  begin
    { Push the chunk through the chain and keep what comes out of the endpoint.
      The graph runs at the engine's channel count and rate, so only the frame
      count has to travel. }
    FSrcNode.SetPcm(FBuffer, Integer(read));
    FEffects.ReadPcmFrames(FChainBuf, read, chained);
    if chained = 0 then
    begin
      FPlaying := False;
      FBufferFrames := 0;
      Exit;
    end;
    Move(FChainBuf^, FBuffer^, NativeUInt(chained) * FEngine.Channels * SizeOf(Single));
    read := chained;

    if sourceEnded then
    begin
      { A delay longer than one chunk is legitimately silent for a while, so the
        tail only ends after a full second of silence (or ten seconds in total,
        which bounds a chain that never decays). }
      silent := True;
      for i := 0 to Integer(read) * Integer(FEngine.Channels) - 1 do
        if Abs(FBuffer[i]) > 1e-6 then
        begin
          silent := False;
          Break;
        end;
      if silent then
        Inc(FSilentFrames, read)
      else
        FSilentFrames := 0;
      Inc(FTailFrames, read);
      if (FSilentFrames >= FEngine.SampleRate) or
         (FTailFrames >= ma_uint64(FEngine.SampleRate) * 10) then
      begin
        FPlaying := False;
        FBufferFrames := 0;
        Exit;
      end;
    end
    else
    begin
      FSilentFrames := 0;
      FTailFrames := 0;
    end;
  end;
  FBufferFrames := ma_uint32(read);
end;

function TmaSound.Mix (aDst: PSingle; aFrames: ma_uint32): ma_uint32;
var
  produced, i, ch, take: ma_uint32;
  src, dst: PSingle;
  gain, ratio, doppler: Single;
begin
  { The spatializer publishes a doppler ratio while it processes the previous
    block; folding it into the resampler here is what makes a moving source
    change pitch. A spatializer that is bypassed reports exactly 1.0. }
  if FSpat <> nil then
    doppler := FSpat.Spatializer.DopplerPitch
  else
    doppler := 1.0;
  ratio := FPitch * doppler;
  if ratio <> 1.0 then
    ApplyPitchRatio(ratio)
  else
    FAppliedRatio := 1.0;
  if ratio <> 1.0 then
    Exit(MixResampled(aDst, aFrames));
  produced := 0;
  while (produced < aFrames) and FPlaying do
  begin
    if FBufferPos >= FBufferFrames then
      RefillBuffer;
    if not FPlaying then
      Break;
    take := FBufferFrames - FBufferPos;
    if take > aFrames - produced then
      take := aFrames - produced;

    src := FBuffer + NativeUInt(FBufferPos) * FEngine.Channels;
    dst := aDst + NativeUInt(produced) * FEngine.Channels;
    for i := 0 to take - 1 do
    begin
      gain := FVolume;
      for ch := 0 to FEngine.Channels - 1 do
        dst[NativeUInt(i) * FEngine.Channels + ch] :=
          dst[NativeUInt(i) * FEngine.Channels + ch] + src[NativeUInt(i) * FEngine.Channels + ch] * gain;
      AdvanceVolume;
    end;

    Inc(FBufferPos, take);
    Inc(produced, take);
    Inc(FPosition, take);
  end;
  Result := produced;
end;

procedure TmaSound.EnsurePitchBuffer;
begin
  if (FPitchBuf <> nil) and (FPitchCap >= FBufferFrames) then
    Exit;
  if FPitchBuf <> nil then
    ma_free(FPitchBuf, ma_allocation_callbacks_init);
  { Room for four times the source chunk, which covers pitch down to 0.25 in a
    single pass; slower settings simply take a few more iterations. }
  FPitchCap := FBufferFrames * 4;
  FPitchBuf := ma_malloc(NativeUInt(FPitchCap) * FEngine.Channels * SizeOf(Single),
    ma_allocation_callbacks_init);
  if FPitchBuf = nil then
    raise EOutOfMemory.Create('TmaSound: out of memory');
end;

procedure TmaSound.ApplyPitchRatio (aRatio: Single);
begin
  if aRatio = FAppliedRatio then
    Exit;
  EnsurePitchBuffer;
  if FResampler = nil then
    FResampler := TmaLinearResampler.Create(ma_linear_resampler_config_init(
      ma_format_f32, FEngine.Channels, FEngine.SampleRate, FEngine.SampleRate));
  { sampleRateIn / sampleRateOut = ratio, so a ratio of 2 consumes input twice
    as fast as it produces output. }
  FResampler.SetRateRatio(aRatio);
  FAppliedRatio := aRatio;
end;

procedure TmaSound.SetPitch (aPitch: Single);
begin
  if aPitch <= 0 then
    Exit;   { upstream ignores a non positive pitch }
  if aPitch = FPitch then
    Exit;
  FPitch := aPitch;
  if aPitch = 1.0 then
    Exit;   { back to the plain path, the resampler is left untouched }
  ApplyPitchRatio(aPitch);
end;

function TmaSound.FillPitchBuffer: Boolean;
var
  inCount, outCount: ma_uint64;
  src: PSingle;
begin
  FPitchPos := 0;
  FPitchCount := 0;
  while (FPitchCount = 0) and FPlaying do
  begin
    if FBufferPos >= FBufferFrames then
    begin
      RefillBuffer;
      if not FPlaying then
        Break;
    end;
    inCount := FBufferFrames - FBufferPos;
    outCount := FPitchCap;
    src := FBuffer + NativeUInt(FBufferPos) * FEngine.Channels;
    if FResampler.Process(src, inCount, FPitchBuf, outCount) <> MA_SUCCESS then
      Break;
    Inc(FBufferPos, ma_uint32(inCount));
    FPitchCount := ma_uint32(outCount);
    if (inCount = 0) and (FPitchCount = 0) then
      Break;
  end;
  Result := FPitchCount > 0;
end;

function TmaSound.MixResampled (aDst: PSingle; aFrames: ma_uint32): ma_uint32;
var
  produced, i, ch, take: ma_uint32;
  src, dst: PSingle;
  gain: Single;
begin
  produced := 0;
  while (produced < aFrames) and FPlaying do
  begin
    if FPitchPos >= FPitchCount then
    begin
      if not FillPitchBuffer then
        Break;
    end;
    take := FPitchCount - FPitchPos;
    if take > aFrames - produced then
      take := aFrames - produced;

    src := FPitchBuf + NativeUInt(FPitchPos) * FEngine.Channels;
    dst := aDst + NativeUInt(produced) * FEngine.Channels;
    for i := 0 to take - 1 do
    begin
      gain := FVolume;
      for ch := 0 to FEngine.Channels - 1 do
        dst[NativeUInt(i) * FEngine.Channels + ch] :=
          dst[NativeUInt(i) * FEngine.Channels + ch] + src[NativeUInt(i) * FEngine.Channels + ch] * gain;
      AdvanceVolume;
    end;

    Inc(FPitchPos, take);
    Inc(produced, take);
    Inc(FPosition, take);
  end;
  Result := produced;
end;
{ ---------------------------------------------------------------------- }
{ ---------------------------------------------------------------------- }
{ TmaSoundGroup                                                          }
{ ---------------------------------------------------------------------- }

constructor TmaSoundGroup.Create (aEngine: TmaEngine; const aName: string;
  aVolume: Single);
begin
  inherited Create;
  FEngine := aEngine;
  FName := aName;
  FVolume := aVolume;
  FTargetVolume := aVolume;
  FFadeStep := 0;
  FPeak := 0;
  FSounds := TList.Create;
  FGroups := TList.Create;
end;

destructor TmaSoundGroup.Destroy;
var
  i: Integer;
begin
  for i := 0 to FSounds.Count - 1 do
    TmaSound(FSounds[i]).Free;
  FSounds.Free;
  for i := 0 to FGroups.Count - 1 do
    TmaSoundGroup(FGroups[i]).Free;
  FGroups.Free;
  if FScratch <> nil then
    ma_free(FScratch, ma_allocation_callbacks_init);
  inherited;
end;

procedure TmaSoundGroup.EnsureScratch (aFrames: ma_uint32);
begin
  if (FScratch <> nil) and (FScratchFrames >= aFrames) then
    Exit;
  if FScratch <> nil then
    ma_free(FScratch, ma_allocation_callbacks_init);
  FScratchFrames := aFrames;
  FScratch := ma_malloc(NativeUInt(FScratchFrames) * FEngine.Channels * SizeOf(Single),
    ma_allocation_callbacks_init);
  if FScratch = nil then
    raise EOutOfMemory.Create('TmaSoundGroup: out of memory');
end;

procedure TmaSoundGroup.AdvanceVolume;
begin
  if FFadeStep = 0 then
    Exit;
  FVolume := FVolume + FFadeStep;
  if ((FFadeStep > 0) and (FVolume >= FTargetVolume)) or
     ((FFadeStep < 0) and (FVolume <= FTargetVolume)) then
  begin
    FVolume := FTargetVolume;
    FFadeStep := 0;
  end;
end;

procedure TmaSoundGroup.SetVolume (aVolume: Single);
begin
  FVolume := aVolume;
  FTargetVolume := aVolume;
  FFadeStep := 0;
end;

procedure TmaSoundGroup.FadeTo (aVolume: Single; aMilliseconds: ma_uint32);
var
  frames: Single;
begin
  FTargetVolume := aVolume;
  frames := aMilliseconds * FEngine.SampleRate / 1000;
  if frames < 1 then
  begin
    FVolume := aVolume;
    FFadeStep := 0;
  end
  else
    FFadeStep := (aVolume - FVolume) / frames;
end;

function TmaSoundGroup.TakePeak: Single;
begin
  Result := FPeak;
  FPeak := 0;
end;

function TmaSoundGroup.SoundCount: Integer;
var
  i: Integer;
begin
  Result := FSounds.Count;
  for i := 0 to FGroups.Count - 1 do
    Inc(Result, TmaSoundGroup(FGroups[i]).SoundCount);
end;

function TmaSoundGroup.MixInto (aDst: PSingle; aFrames: ma_uint32): ma_uint32;
var
  i, f, c: Integer;
  s: TmaSound;
  g: TmaSoundGroup;
  produced, maxProduced, channels: ma_uint32;
  v, a: Single;
begin
  Result := 0;
  if aFrames = 0 then
    Exit;
  channels := FEngine.Channels;
  EnsureScratch(aFrames);
  FillChar(FScratch^, NativeUInt(aFrames) * channels * SizeOf(Single), 0);
  maxProduced := 0;

  { Own sounds first, releasing the ones that finished. }
  i := 0;
  while i < FSounds.Count do
  begin
    s := TmaSound(FSounds[i]);
    produced := s.Mix(FScratch, aFrames);
    if produced > maxProduced then
      maxProduced := produced;
    if (not s.IsPlaying) and s.AutoRelease then
    begin
      FSounds.Delete(i);
      s.Free;
      Continue;
    end;
    Inc(i);
  end;

  { Child groups mix into the same scratch buffer, so the tree sums up. }
  for i := 0 to FGroups.Count - 1 do
  begin
    g := TmaSoundGroup(FGroups[i]);
    produced := g.MixInto(FScratch, aFrames);
    if produced > maxProduced then
      maxProduced := produced;
  end;

  { Apply this group gain (with its fade) and add into the destination. }
  for f := 0 to Integer(aFrames) - 1 do
  begin
    for c := 0 to Integer(channels) - 1 do
    begin
      v := FScratch[NativeUInt(f) * channels + c] * FVolume;
      aDst[NativeUInt(f) * channels + c] := aDst[NativeUInt(f) * channels + c] + v;
      a := Abs(v);
      if a > FPeak then
        FPeak := a;
    end;
    AdvanceVolume;
  end;

  Result := maxProduced;
end;

{ TmaEngine                                                              }
{ ---------------------------------------------------------------------- }

constructor TmaEngine.Create;
begin
  inherited Create;
  FSounds := TList.Create;
  FGroups := TList.Create;
  FLock := TCriticalSection.Create;
  FVolume := 1.0;
end;

destructor TmaEngine.Destroy;
begin
  Uninit;
  FreeAndNil(FListener);
  FLock.Free;
  FSounds.Free;
  FGroups.Free;
  inherited Destroy;
end;

function TmaEngine.Init (const aConfig: ma_engine_config): ma_result;
var
  cfg: ma_engine_config;
  ccfg: ma_context_config;
  dcfg: ma_device_config;
  rcfg: ma_resource_manager_config;
  i: Integer;
begin
  cfg := aConfig;
  FConfig := cfg;
  FVolume := cfg.Volume;

  if FContext = nil then
  begin
    ccfg := ma_context_config_init;
    if (cfg.Backend >= 0) and (cfg.Backend < ma_backend_count) then
      ccfg.Backend := cfg.Backend;
    Result := ma_context_init(ccfg, FContext);
    if Result <> MA_SUCCESS then
      Exit;
  end;

  dcfg := cfg.DeviceConfig;
  dcfg.DeviceType := ma_device_type_playback;
  dcfg.Playback.Format := ma_format_f32;
  if cfg.Channels > 0 then
    dcfg.Playback.Channels := cfg.Channels;
  if cfg.SampleRate > 0 then
    dcfg.SampleRate := cfg.SampleRate;
  dcfg.DataCallback := DeviceData;
  dcfg.UserData := Self;

  FChannels := dcfg.Playback.Channels;
  if FChannels = 0 then
    FChannels := 2;

  Result := ma_device_init(FContext, dcfg, FDevice);
  if Result <> MA_SUCCESS then
    Exit;
  FSampleRate := FDevice.SampleRate;
  FChannels := FDevice.PlaybackChannels;
  if FResMgr = nil then
  begin
    { The cache stores exactly what the mixer consumes, so a cached sound can
      be handed to TmaSound without any further conversion. }
    rcfg := ma_resource_manager_config_init;
    rcfg.DecodedFormat := ma_format_f32;
    rcfg.DecodedChannels := FChannels;
    rcfg.DecodedSampleRate := FSampleRate;
    FResMgr := TmaResourceManager.Create(rcfg);
  end;
  for i := 0 to FSounds.Count - 1 do
    TmaSound(FSounds[i]).Free;
  FSounds.Clear;
  for i := 0 to FGroups.Count - 1 do
    TmaSoundGroup(FGroups[i]).Free;
  FGroups.Clear;
  FFramesRendered := 0;
  FPeak := 0;
  Result := MA_SUCCESS;
end;

procedure TmaEngine.Uninit;
var
  i: Integer;
begin
  if FDevice <> nil then
  begin
    FDevice.Stop;
    ma_device_uninit(FDevice);
    FDevice := nil;
  end;
  FLock.Enter;
  try
    for i := 0 to FSounds.Count - 1 do
      TmaSound(FSounds[i]).Free;
    FSounds.Clear;
    for i := 0 to FGroups.Count - 1 do
      TmaSoundGroup(FGroups[i]).Free;
    FGroups.Clear;
  finally
    FLock.Leave;
  end;
  FreeAndNil(FResMgr);
  if FContext <> nil then
  begin
    ma_context_uninit(FContext);
    FContext := nil;
  end;
  FStarted := False;
end;

function TmaEngine.Start: ma_result;
begin
  if FDevice = nil then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  Result := FDevice.Start;
  FStarted := Result = MA_SUCCESS;
end;

function TmaEngine.Stop: ma_result;
begin
  if FDevice = nil then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  FStarted := False;
  Result := FDevice.Stop;
end;

procedure TmaEngine.SetListenerPosition (aX, aY, aZ: Single);
begin
  GetListener.Position := ma_vec3f_init_3f(aX, aY, aZ);
  SyncListener;
end;

procedure TmaEngine.SetListenerDirection (aX, aY, aZ: Single);
begin
  GetListener.Direction := ma_vec3f_init_3f(aX, aY, aZ);
  SyncListener;
end;

function TmaEngine.GetListener: TmaSpatializerListener;
var
  cfgL: ma_spatializer_listener_config;
begin
  if FListener = nil then
  begin
    cfgL := ma_spatializer_listener_config_init(FChannels);
    if cfgL.ChannelsOut = 0 then
      cfgL.ChannelsOut := 2;
    FListener := TmaSpatializerListener.Create(cfgL);
  end;
  Result := FListener;
end;

procedure TmaEngine.SyncListener;
var
  i: Integer;
  s: TmaSound;
  lst: TmaSpatializerListener;
begin
  lst := GetListener;
  FLock.Enter;
  try
    for i := 0 to FSounds.Count - 1 do
    begin
      s := TmaSound(FSounds[i]);
      if s.FSpat <> nil then
        s.FSpat.Listener.Assign(lst);
    end;
  finally
    FLock.Leave;
  end;
end;
procedure TmaEngine.SetMasterVolume (aVolume: Single);
begin
  FVolume := aVolume;
end;

function TmaEngine.TakePeak: Single;
begin
  Result := FPeak;
  FPeak := 0;
end;

{ Every live sound, including the ones that live inside groups. }
function TmaEngine.SoundCount: Integer;
var
  i: Integer;
begin
  Result := FSounds.Count;
  for i := 0 to FGroups.Count - 1 do
    Inc(Result, TmaSoundGroup(FGroups[i]).SoundCount);
end;

{ Mixes every live sound into aDst. Returns the number of frames that carry
  audio; the caller silences the remainder. }
function TmaEngine.MixBlock (aDst: PSingle; aFrames: ma_uint32): ma_uint32;
var
  i: Integer;
  s: TmaSound;
  produced, maxProduced: ma_uint32;
  v, a: Single;
  n: NativeUInt;
begin
  FillChar(aDst^, NativeUInt(aFrames) * FChannels * SizeOf(Single), 0);
  maxProduced := 0;
  FLock.Enter;
  try
    i := 0;
    while i < FSounds.Count do
    begin
      s := TmaSound(FSounds[i]);
      produced := s.Mix(aDst, aFrames);
      if produced > maxProduced then
        maxProduced := produced;
      if (not s.IsPlaying) and s.AutoRelease then
      begin
        FSounds.Delete(i);
        s.Free;
        Continue;
      end;
      Inc(i);
    end;

    { Then the group tree: each root group mixes itself and its children into the
      same buffer with its own gain applied. }
    for i := 0 to FGroups.Count - 1 do
    begin
      produced := TmaSoundGroup(FGroups[i]).MixInto(aDst, aFrames);
      if produced > maxProduced then
        maxProduced := produced;
    end;
  finally
    FLock.Leave;
  end;

  { Master volume, clipping and peak tracking. }
  n := NativeUInt(aFrames) * FChannels;
  i := 0;
  while NativeUInt(i) < n do
  begin
    v := aDst[i] * FVolume;
    if v > 1.0 then
      v := 1.0
    else if v < -1.0 then
      v := -1.0;
    aDst[i] := v;
    a := Abs(v);
    if a > FPeak then
      FPeak := a;
    Inc(i);
  end;
  Inc(FFramesRendered, aFrames);
  Result := maxProduced;
end;

procedure TmaEngine.DeviceData (aUserData: Pointer; aOutput, aInput: Pointer; aFrames: ma_uint32);
var
  mixed: ma_uint32;
  p: PSingle;
begin
  if aOutput = nil then
    Exit;
  mixed := MixBlock(PSingle(aOutput), aFrames);
  if mixed < aFrames then
  begin
    p := PSingle(aOutput) + NativeUInt(mixed) * FChannels;
    FillChar(p^, NativeUInt(aFrames - mixed) * FChannels * SizeOf(Single), 0);
  end;
end;

function TmaEngine.CreateSoundGroup (const aName: string; aVolume: Single;
  aParent: TmaSoundGroup): TmaSoundGroup;
begin
  Result := TmaSoundGroup.Create(Self, aName, aVolume);
  FLock.Enter;
  try
    if aParent <> nil then
      aParent.FGroups.Add(Result)
    else
      FGroups.Add(Result);
  finally
    FLock.Leave;
  end;
end;

function TmaEngine.PlaySoundFile (const aFileName: string; aVolume: Single;
  aLooping: Boolean; aGroup: TmaSoundGroup; aNativeChannels: Boolean;
  aAutoRelease: Boolean): TmaSound;
var
  cfg: ma_decoder_config;
  dec: TmaDecoder;
  s: TmaSound;
  decodeChannels: ma_uint32;
begin
  Result := nil;
  if FDevice = nil then
    Exit;
  if aNativeChannels then
    decodeChannels := 0      { keep the file layout, TmaSound converts }
  else
    decodeChannels := FChannels;
  cfg := ma_decoder_config_init(ma_format_f32, decodeChannels, FSampleRate);
  if TmaDecoder.InitFile(aFileName, cfg, dec) <> MA_SUCCESS then
  begin
    ma_log.Write(ma_log_level_error, 'Engine: cannot open ' + aFileName);
    Exit;
  end;
  s := TmaSound.Create(Self, dec, aFileName);
  s.SetVolume(aVolume);
  s.Looping := aLooping;
  s.AutoRelease := aAutoRelease;
  s.FGroup := aGroup;
  FLock.Enter;
  try
    if aGroup <> nil then
      aGroup.FSounds.Add(s)
    else
      FSounds.Add(s);
  finally
    FLock.Leave;
  end;
  Result := s;
end;


{ ---------------------------------------------------------------------- }
{ Cached playback                                                        }
{ ---------------------------------------------------------------------- }

function TmaEngine.PlaySoundEncoded (const aFileName: string; aVolume: Single;
  aLooping: Boolean; aGroup: TmaSoundGroup; aAutoRelease: Boolean): TmaSound;
var
  src: TmaDataSource;
  s: TmaSound;
  res: ma_result;
begin
  Result := nil;
  if (FDevice = nil) or (FResMgr = nil) then
    Exit;
  res := FResMgr.LoadEncoded(aFileName);
  if res <> MA_SUCCESS then
  begin
    ma_log.Write(ma_log_level_error, 'Engine: cannot cache ' + aFileName);
    Exit;
  end;
  src := nil;
  if FResMgr.CreateDecoderSource(aFileName, aLooping, src) <> MA_SUCCESS then
  begin
    ma_log.Write(ma_log_level_error, 'Engine: cannot open ' + aFileName);
    Exit;
  end;
  s := TmaSound.Create(Self, src, aFileName);
  s.SetVolume(aVolume);
  s.Looping := aLooping;
  s.AutoRelease := aAutoRelease;
  s.FGroup := aGroup;
  FLock.Enter;
  try
    if aGroup <> nil then
      aGroup.FSounds.Add(s)
    else
      FSounds.Add(s);
  finally
    FLock.Leave;
  end;
  Result := s;
end;
function TmaEngine.PlaySoundCached (const aFileName: string; aVolume: Single;
  aLooping: Boolean; aGroup: TmaSoundGroup; aAutoRelease: Boolean): TmaSound;
var
  src: TmaDataSource;
  s: TmaSound;
begin
  Result := nil;
  if (FDevice = nil) or (FResMgr = nil) then
    Exit;
  src := nil;
  if FResMgr.CreateSource(aFileName, aLooping, src) <> MA_SUCCESS then
  begin
    ma_log.Write(ma_log_level_error, 'Engine: cannot load ' + aFileName);
    Exit;
  end;
  s := TmaSound.Create(Self, src, aFileName);   { the sound owns the source }
  s.SetVolume(aVolume);
  s.Looping := aLooping;
  s.AutoRelease := aAutoRelease;
  s.FGroup := aGroup;
  FLock.Enter;
  try
    if aGroup <> nil then
      aGroup.FSounds.Add(s)
    else
      FSounds.Add(s);
  finally
    FLock.Leave;
  end;
  Result := s;
end;

function TmaEngine.PreloadSound (const aFileName: string): ma_result;
begin
  if FResMgr = nil then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  Result := FResMgr.Load(aFileName);
end;

function TmaEngine.PlaySoundSource (aSource: TmaDataSource; aVolume: Single;
  aLooping: Boolean; aGroup: TmaSoundGroup; aAutoRelease: Boolean): TmaSound;
var
  s: TmaSound;
begin
  Result := nil;
  if aSource = nil then
    Exit;
  if FDevice = nil then
  begin
    aSource.Free;             { the contract is "the engine owns it" }
    Exit;
  end;
  s := TmaSound.Create(Self, aSource, '');
  s.SetVolume(aVolume);
  s.Looping := aLooping;
  s.AutoRelease := aAutoRelease;
  s.FGroup := aGroup;
  FLock.Enter;
  try
    if aGroup <> nil then
      aGroup.FSounds.Add(s)
    else
      FSounds.Add(s);
  finally
    FLock.Leave;
  end;
  Result := s;
end;

procedure TmaEngine.StopSound (aSound: TmaSound);
begin
  if aSound = nil then
    Exit;
  FLock.Enter;
  try
    aSound.Stop;
  finally
    FLock.Leave;
  end;
end;

function TmaEngine.IsSoundPlaying (aSound: TmaSound): Boolean;
begin
  if aSound = nil then
    Exit(False);
  FLock.Enter;
  try
    Result := aSound.IsPlaying;
  finally
    FLock.Leave;
  end;
end;

procedure TmaEngine.ReleaseSound (aSound: TmaSound);
var
  i: Integer;
  lst: TList;
begin
  if aSound = nil then
    Exit;
  FLock.Enter;
  try
    aSound.Stop;
    { The sound is either on the master list or on its bus's list. Removing it
      under the lock guarantees the mixer cannot touch it after it is freed. }
    if aSound.FGroup <> nil then
      lst := aSound.FGroup.FSounds
    else
      lst := FSounds;
    i := lst.IndexOf(aSound);
    if i >= 0 then
      lst.Delete(i);
    aSound.Free;
  finally
    FLock.Leave;
  end;
end;

end.
