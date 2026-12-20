{ ****************************************************************************** }
{ * Z.MiniAudio.NodeGraph                                                   * }
{ * ------------------------------------------------------------------------ * }
{ * Node graph and effects: the part of miniaudio's engine that the flat mix   * }
{ * list in Z.MiniAudio.Engine does not cover.                                * }
{ *                                                                          * }
{ * The port keeps miniaudio's model:                                         * }
{ *   - a graph owns the output channel count and is what the device callback  * }
{ *     reads (TmaNodeGraph.ReadPcmFrames);                                   * }
{ *   - every node has input buses and output buses; attaching an output bus   * }
{ *     to another node's input bus routes audio;                             * }
{ *   - the graph is pulled, so a node computes its block once per pull and    * }
{ *     every consumer shares the result (memoised by block id);               * }
{ *   - all processing is interleaved float32, like miniaudio's node graph.    * }
{ *                                                                          * }
{ * Deliberate differences from upstream, stated openly:                      * }
{ *   - the pull is driven by one thread (the device callback), which is how   * }
{ *     miniaudio is used in practice; the lock free bus bookkeeping of        * }
{ *     ma_node_attach_output_bus() is reduced to plain list bookkeeping.      * }
{ *   - ma_lpf/ma_hpf are cascades of Butterworth sections, which is what the C  * }
{ *     code builds internally (ma_lpf1/ma_lpf2 with the section Qs from         * }
{ *     ma_lpf_reinit__internal), so every order 1..8 works the same way. The   * }
{ *     first order section of an odd order cascade uses the bilinear form      * }
{ *     rather than miniaudio's one pole approximation, so the magnitude is the * }
{ *     textbook Butterworth one (the one pole form droops before the cutoff).  * }
{ *   - ma_reverb uses the Freeverb topology (8 combs + 4 allpasses per        * }
{ *     channel) and miniaudio's parameter meaning (room size, damping,        * }
{ *     width, wet, dry).                                                     * }
{ ****************************************************************************** }

unit GW.MiniAudio.NodeGraph;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Math,
  GW.MiniAudio.Types,
  GW.MiniAudio.Decoder,
  GW.MiniAudio.Spatializer;

const
  { Node flags, same bit values as ma_node_flags. }
  MA_NODE_FLAG_PASSTHROUGH           = $0001;
  MA_NODE_FLAG_CONTINUOUS_PROCESSING = $0002;
  MA_NODE_FLAG_ALLOW_NULL_INPUT      = $0004;

type
  TmaNodeGraph = class;
  TmaNode = class;
  TmaNodeInputBus = class;
  TmaNodeOutputBus = class;

  { One input of a node; it mixes every output bus attached to it. }
  TmaNodeInputBus = class
  private
    FOwner: TmaNode;
    FIndex: Integer;
    FVolume: Single;
    FOutputs: TList;
    FBuffer: TArray<Single>;
  public
    constructor Create (aOwner: TmaNode; aIndex: Integer);
    destructor Destroy; override;
    function MixInput (aFrames: Integer): PSingle;
    procedure Attach (aOutputBus: TmaNodeOutputBus);
    procedure Detach (aOutputBus: TmaNodeOutputBus);
    function OutputCount: Integer;
    function OutputBusAt (aIndex: Integer): TmaNodeOutputBus;
    property Volume: Single read FVolume write FVolume;
  end;

  { One output of a node; it feeds every input bus it is attached to. }
  TmaNodeOutputBus = class
  private
    FOwner: TmaNode;
    FIndex: Integer;
    FVolume: Single;
    FTargets: TList;
    FBuffer: TArray<Single>;
  public
    constructor Create (aOwner: TmaNode; aIndex: Integer);
    destructor Destroy; override;
    procedure Attach (aInputBus: TmaNodeInputBus);
    procedure Detach (aInputBus: TmaNodeInputBus);
    procedure DetachAll;
    function TargetCount: Integer;
    property Volume: Single read FVolume write FVolume;
  end;

  { Base node. Process() reads its input buses (MixedInput) and fills its output
    bus buffers; Pull() guarantees at most one Process per graph block. }
  TmaNode = class
  private
    FGraph: TmaNodeGraph;
    FInputBuses: array of TmaNodeInputBus;
    FOutputBuses: array of TmaNodeOutputBus;
    FLastBlockId: Int64;
    FLocalTime: ma_uint64;
    FName: string;
  protected
    function GetInputBus (aIndex: Integer): TmaNodeInputBus;
    function GetOutputBus (aIndex: Integer): TmaNodeOutputBus;
    { Sums every output bus attached to an input bus, with bus volumes. }
    function MixedInput (aBusIndex, aFrames: Integer): PSingle;
    { Node specific work; output goes to CodeOutputBus[0].Buffer. }
    procedure Process (aFrames: Integer; aTime: ma_uint64); virtual;
  public
    constructor Create (aGraph: TmaNodeGraph; aInputBusCount, aOutputBusCount: Integer);
    destructor Destroy; override;

    function Pull (aFrames: Integer): PSingle;

    function InputBusCount: Integer;
    function OutputBusCount: Integer;
    function OutputBuffer (aIndex: Integer): PSingle;

    property NodeGraph: TmaNodeGraph read FGraph;
    property CodeInputBus[Index: Integer]: TmaNodeInputBus read GetInputBus;
    property CodeOutputBus[Index: Integer]: TmaNodeOutputBus read GetOutputBus;
    property Name: string read FName write FName;
    property LocalTime: ma_uint64 read FLocalTime;
  end;

  { The graph. Owns the endpoint node every chain ends in and the block counter
    used for memoisation. }
  TmaNodeGraph = class
  private
    FChannels: ma_uint32;
    FSampleRate: ma_uint32;
    FBlockId: Int64;
    FProcessingSizeInFrames: Integer;
    FEndpoint: TmaNode;
    FGlobalTime: ma_uint64;
  public
    constructor Create (aChannels, aSampleRate: ma_uint32);
    destructor Destroy; override;

    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
      out aFramesRead: ma_uint64): ma_result;

    property Endpoint: TmaNode read FEndpoint;
    property Channels: ma_uint32 read FChannels write FChannels;
    property SampleRate: ma_uint32 read FSampleRate;
    property ProcessingSizeInFrames: Integer read FProcessingSizeInFrames write FProcessingSizeInFrames;
    property GlobalTime: ma_uint64 read FGlobalTime;
  end;

{ Routing. Returns MA_SUCCESS, MA_INVALID_ARGS or MA_BUS_NOT_FOUND style codes
  mapped onto the shared ma_result values. }
function ma_node_attach_output_bus (aNode: TmaNode; aOutputBusIndex: Integer;
  aOtherNode: TmaNode; aOtherNodeInputBusIndex: Integer): ma_result;
function ma_node_detach_output_bus (aNode: TmaNode; aOutputBusIndex: Integer): ma_result;
function ma_node_detach_all_output_buses (aNode: TmaNode): ma_result;

type
{ ---------------------------------------------------------------------- }
{ Data source node                                                        }
{ ---------------------------------------------------------------------- }

  TmaDataSourceNode = class (TmaNode)
  private
    FDecoder: TmaDecoder;
    FLoop: Boolean;
    FAtEnd: Boolean;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; aDecoder: TmaDecoder; aLoop: Boolean = False);
    property Decoder: TmaDecoder read FDecoder;
    property Loop: Boolean read FLoop write FLoop;
    property AtEnd: Boolean read FAtEnd;
  end;

{ A source node fed by the caller ("push" instead of "pull"). The engine uses it
  to run one sound's chunk through a chain of effects before mixing it: push the
  chunk in with SetPcm, pull it back out of the graph endpoint. }
  TmaPcmSourceNode = class (TmaNode)
  private
    FData: PSingle;
    FCount: Integer;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph);
    { Hands over aFrames interleaved frames; they are valid until the next pull. }
    procedure SetPcm (aData: PSingle; aFrames: Integer);
    property FrameCount: Integer read FCount;
  end;
{ One input, N identical outputs. }
  TmaSplitterNode = class (TmaNode)
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; aOutputBusCount: Integer);
  end;

{ N inputs combined into one interleaved output: input i feeds channel i, extra
  inputs are summed into every channel (the behaviour of a channel combiner fed
  by a matching source). }
  TmaChannelCombinerNode = class (TmaNode)
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; aInputCount: Integer);
  end;

{ ---------------------------------------------------------------------- }
{ Filters                                                                 }
{ ---------------------------------------------------------------------- }

type
  { Second order section with miniaudio's ma_biquad layout (a0 normalised). }
  ma_biquad_config = record
    Format: ma_format;
    Channels: ma_uint32;
    b0, b1, b2, a1, a2: Single;
  end;

function ma_biquad_config_init (aFormat: ma_format; aChannels: ma_uint32;
  aB0, aB1, aB2, aA1, aA2: Single): ma_biquad_config;

{ Butterworth low/high pass as cascaded biquads; order 1..8 supported. }
function ma_lpf_get_coefficients (aSampleRate, aCutoffFrequency: Double;
  aOrder: ma_uint32; out aSections: TArray<ma_biquad_config>): ma_result;
function ma_hpf_get_coefficients (aSampleRate, aCutoffFrequency: Double;
  aOrder: ma_uint32; out aSections: TArray<ma_biquad_config>): ma_result;

type
  TmaBiquadNode = class (TmaNode)
  private
    FSections: TArray<ma_biquad_config>;
    FChannels: ma_uint32;
    FState: TArray<Single>;   { per section, per channel: x1, x2, y1, y2 }
    function SectionStatePtr (aSection, aChannel: Integer): PSingle;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aSections: array of ma_biquad_config;
      aChannels: ma_uint32);
    procedure Reset;
    function SectionCount: Integer;
  end;

{ ---------------------------------------------------------------------- }
{ Butterworth cascades (ma_lpf / ma_hpf)                                   }
{ ---------------------------------------------------------------------- }

{ Upstream keeps the one and two pole sections in Z.MiniAudio.Filters; the
  multi section cascades are built here from the coefficient helpers above so
  the same numbers drive the offline classes and the nodes. f32 only. }

type
  ma_lpf_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    CutoffFrequency: Double;
    Order: ma_uint32;
  end;

  ma_hpf_config = ma_lpf_config;

function ma_lpf_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency: Double; aOrder: ma_uint32): ma_lpf_config;
function ma_hpf_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency: Double; aOrder: ma_uint32): ma_hpf_config;

{ Runs a cascade of biquad sections over interleaved f32 frames. aState holds
  SectionCount * aChannels * 4 singles (x1, x2, y1, y2 per section/channel). }
procedure BiquadCascadeRun (const aSections: TArray<ma_biquad_config>; aState: PSingle;
  aChannels, aFrames: Integer; aDst, aSrc: PSingle);

type
  TmaBiquadCascade = class
  private
    FSections: TArray<ma_biquad_config>;
    FState: TArray<Single>;
    FChannels: Integer;
  protected
    procedure SetSections (const aSections: TArray<ma_biquad_config>; aChannels: Integer);
  public
    procedure Reset;
    procedure Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
    function SectionCount: Integer;
    property Channels: Integer read FChannels;
  end;

  TmaLpf = class (TmaBiquadCascade)
  private
    FConfig: ma_lpf_config;
  public
    constructor Create (const aConfig: ma_lpf_config);
    function Reinit (const aConfig: ma_lpf_config): ma_result;
    property Config: ma_lpf_config read FConfig;
  end;

  TmaHpf = class (TmaBiquadCascade)
  private
    FConfig: ma_hpf_config;
  public
    constructor Create (const aConfig: ma_hpf_config);
    function Reinit (const aConfig: ma_hpf_config): ma_result;
    property Config: ma_hpf_config read FConfig;
  end;

  TmaLpfNode = class (TmaNode)
  private
    FLpf: TmaLpf;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_lpf_config);
    destructor Destroy; override;
    property Filter: TmaLpf read FLpf;
  end;

  TmaHpfNode = class (TmaNode)
  private
    FHpf: TmaHpf;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_hpf_config);
    destructor Destroy; override;
    property Filter: TmaHpf read FHpf;
  end;

{ Delay                                                                   }
{ ---------------------------------------------------------------------- }

type
  ma_delay_config = record
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    DelayInFrames: ma_uint32;
    Decay: Single;
    Wet: Single;
    Dry: Single;
    DelayStart: ma_bool32;
  end;

function ma_delay_config_init (aChannels, aSampleRate, aDelayInFrames: ma_uint32;
  aDecay: Single): ma_delay_config;

type
  TmaDelayNode = class (TmaNode)
  private
    FConfig: ma_delay_config;
    FBuffer: TArray<Single>;
    FCursor: ma_uint32;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_delay_config);
    property Config: ma_delay_config read FConfig;
  end;

{ ---------------------------------------------------------------------- }
{ Spatializer                                                             }
{ ---------------------------------------------------------------------- }

type
  { Distance/cone attenuation, per channel panning and doppler around one
    listener; channelsIn must match the graph's channel count. }
  TmaSpatializerNode = class (TmaNode)
  private
    FSpatializer: TmaSpatializer;
    FListener: TmaSpatializerListener;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_spatializer_config;
      const aListenerConfig: ma_spatializer_listener_config);
    destructor Destroy; override;
    property Spatializer: TmaSpatializer read FSpatializer;
    property Listener: TmaSpatializerListener read FListener;
  end;

{ ---------------------------------------------------------------------- }
{ Reverb (Freeverb topology)                                              }
{ ---------------------------------------------------------------------- }

type
  ma_reverb_config = record
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    RoomSize: Single;
    Damping: Single;
    Width: Single;
    Wet: Single;
    Dry: Single;
  end;

function ma_reverb_config_init (aChannels, aSampleRate: ma_uint32;
  aRoomSize, aDamping, aWidth, aWet, aDry: Single): ma_reverb_config;

type
  TmaReverbNode = class (TmaNode)
  private
    FConfig: ma_reverb_config;
    FCombBuf: array of TArray<Single>;   { channel*8 + comb }
    FCombPos: array of Integer;
    FCombStore: array of Single;
    FAllpassBuf: array of TArray<Single>; { channel*4 + allpass }
    FAllpassPos: array of Integer;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_reverb_config);
    property Config: ma_reverb_config read FConfig;
  end;

implementation

const
  { Freeverb tunings in samples at 44.1 kHz, scaled for other rates. }
  CCombTuning: array [0 .. 7] of Integer = (1116, 1188, 1277, 1356, 1422, 1491, 1557, 1617);
  CAllpassTuning: array [0 .. 3] of Integer = (556, 441, 341, 225);
  CStereoSpread = 23;

{ ---------------------------------------------------------------------- }
{ Buses                                                                   }
{ ---------------------------------------------------------------------- }

constructor TmaNodeInputBus.Create (aOwner: TmaNode; aIndex: Integer);
begin
  inherited Create;
  FOwner := aOwner;
  FIndex := aIndex;
  FVolume := 1;
  FOutputs := TList.Create;
end;

destructor TmaNodeInputBus.Destroy;
begin
  FOutputs.Free;
  inherited;
end;

procedure TmaNodeInputBus.Attach (aOutputBus: TmaNodeOutputBus);
begin
  if FOutputs.IndexOf(aOutputBus) < 0 then
  begin
    FOutputs.Add(aOutputBus);
    { Keep the other side of the link in sync so TargetCount is meaningful. }
    if aOutputBus.FTargets.IndexOf(Self) < 0 then
      aOutputBus.FTargets.Add(Self);
  end;
end;

procedure TmaNodeInputBus.Detach (aOutputBus: TmaNodeOutputBus);
var
  idx: Integer;
begin
  idx := FOutputs.IndexOf(aOutputBus);
  if idx >= 0 then
    FOutputs.Delete(idx);
  aOutputBus.FTargets.Remove(Self);
end;

function TmaNodeInputBus.OutputCount: Integer;
begin
  Result := FOutputs.Count;
end;

function TmaNodeInputBus.OutputBusAt (aIndex: Integer): TmaNodeOutputBus;
begin
  Result := TmaNodeOutputBus(FOutputs[aIndex]);
end;

function TmaNodeInputBus.MixInput (aFrames: Integer): PSingle;
var
  i, k, n: Integer;
  bus: TmaNodeOutputBus;
  src, dst: PSingle;
  g: Single;
begin
  n := aFrames * Integer(FOwner.NodeGraph.Channels);
  if Length(FBuffer) < n then
    SetLength(FBuffer, n);
  dst := @FBuffer[0];
  for i := 0 to n - 1 do
    dst[i] := 0;
  for i := 0 to FOutputs.Count - 1 do
  begin
    bus := TmaNodeOutputBus(FOutputs[i]);
    src := bus.FOwner.Pull(aFrames);
    g := bus.Volume * FVolume;
    if g = 1 then
      for k := 0 to n - 1 do
        dst[k] := dst[k] + src[k]
    else
      for k := 0 to n - 1 do
        dst[k] := dst[k] + src[k] * g;
  end;
  Result := dst;
end;

constructor TmaNodeOutputBus.Create (aOwner: TmaNode; aIndex: Integer);
begin
  inherited Create;
  FOwner := aOwner;
  FIndex := aIndex;
  FVolume := 1;
  FTargets := TList.Create;
end;

destructor TmaNodeOutputBus.Destroy;
begin
  FTargets.Free;
  inherited;
end;

procedure TmaNodeOutputBus.Attach (aInputBus: TmaNodeInputBus);
begin
  { The input bus owns the mixture; it records the link on both sides. }
  aInputBus.Attach(Self);
end;

procedure TmaNodeOutputBus.Detach (aInputBus: TmaNodeInputBus);
begin
  aInputBus.Detach(Self);
end;

procedure TmaNodeOutputBus.DetachAll;
begin
  while FTargets.Count > 0 do
    TmaNodeInputBus(FTargets[0]).Detach(Self);
end;

function TmaNodeOutputBus.TargetCount: Integer;
begin
  Result := FTargets.Count;
end;

{ ---------------------------------------------------------------------- }
{ Node                                                                    }
{ ---------------------------------------------------------------------- }

constructor TmaNode.Create (aGraph: TmaNodeGraph; aInputBusCount, aOutputBusCount: Integer);
var
  i: Integer;
begin
  inherited Create;
  FGraph := aGraph;
  FLastBlockId := -1;
  SetLength(FInputBuses, aInputBusCount);
  for i := 0 to aInputBusCount - 1 do
    FInputBuses[i] := TmaNodeInputBus.Create(Self, i);
  SetLength(FOutputBuses, aOutputBusCount);
  for i := 0 to aOutputBusCount - 1 do
    FOutputBuses[i] := TmaNodeOutputBus.Create(Self, i);
end;

destructor TmaNode.Destroy;
var
  i: Integer;
begin
  for i := 0 to High(FOutputBuses) do
  begin
    FOutputBuses[i].DetachAll;
    FOutputBuses[i].Free;
  end;
  for i := 0 to High(FInputBuses) do
  begin
    while FInputBuses[i].OutputCount > 0 do
      FInputBuses[i].OutputBusAt(0).Detach(FInputBuses[i]);
    FInputBuses[i].Free;
  end;
  inherited;
end;

function TmaNode.GetInputBus (aIndex: Integer): TmaNodeInputBus;
begin
  Result := FInputBuses[aIndex];
end;

function TmaNode.GetOutputBus (aIndex: Integer): TmaNodeOutputBus;
begin
  Result := FOutputBuses[aIndex];
end;

function TmaNode.InputBusCount: Integer;
begin
  Result := Length(FInputBuses);
end;

function TmaNode.OutputBusCount: Integer;
begin
  Result := Length(FOutputBuses);
end;

function TmaNode.OutputBuffer (aIndex: Integer): PSingle;
begin
  if Length(FOutputBuses[aIndex].FBuffer) = 0 then
    Result := nil
  else
    Result := @FOutputBuses[aIndex].FBuffer[0];
end;

function TmaNode.MixedInput (aBusIndex, aFrames: Integer): PSingle;
begin
  Result := FInputBuses[aBusIndex].MixInput(aFrames);
end;

function TmaNode.Pull (aFrames: Integer): PSingle;
var
  i, n: Integer;
begin
  if FLastBlockId = FGraph.FBlockId then
    Exit(@FOutputBuses[0].FBuffer[0]);

  FLastBlockId := FGraph.FBlockId;
  n := aFrames * Integer(FGraph.Channels);
  for i := 0 to High(FOutputBuses) do
  begin
    if Length(FOutputBuses[i].FBuffer) < n then
      SetLength(FOutputBuses[i].FBuffer, n);
    FillChar(FOutputBuses[i].FBuffer[0], n * SizeOf(Single), 0);
  end;

  Process(aFrames, FGraph.FGlobalTime);
  Inc(FLocalTime, ma_uint64(aFrames));
  Result := @FOutputBuses[0].FBuffer[0];
end;

procedure TmaNode.Process (aFrames: Integer; aTime: ma_uint64);
begin
  { Base nodes are passthrough: nothing to do, the buffer stays silent. }
end;

{ ---------------------------------------------------------------------- }
{ Graph                                                                   }
{ ---------------------------------------------------------------------- }

function ma_node_attach_output_bus (aNode: TmaNode; aOutputBusIndex: Integer;
  aOtherNode: TmaNode; aOtherNodeInputBusIndex: Integer): ma_result;
begin
  if (aNode = nil) or (aOtherNode = nil) then
    Exit(MA_INVALID_ARGS);
  if (aOutputBusIndex < 0) or (aOutputBusIndex >= aNode.OutputBusCount) then
    Exit(MA_INVALID_ARGS);
  if (aOtherNodeInputBusIndex < 0) or (aOtherNodeInputBusIndex >= aOtherNode.InputBusCount) then
    Exit(MA_INVALID_ARGS);
  aNode.CodeOutputBus[aOutputBusIndex].Attach(aOtherNode.CodeInputBus[aOtherNodeInputBusIndex]);
  Result := MA_SUCCESS;
end;

function ma_node_detach_output_bus (aNode: TmaNode; aOutputBusIndex: Integer): ma_result;
begin
  if aNode = nil then
    Exit(MA_INVALID_ARGS);
  if (aOutputBusIndex < 0) or (aOutputBusIndex >= aNode.OutputBusCount) then
    Exit(MA_INVALID_ARGS);
  aNode.CodeOutputBus[aOutputBusIndex].DetachAll;
  Result := MA_SUCCESS;
end;

function ma_node_detach_all_output_buses (aNode: TmaNode): ma_result;
var
  i: Integer;
begin
  if aNode = nil then
    Exit(MA_INVALID_ARGS);
  for i := 0 to aNode.OutputBusCount - 1 do
    aNode.CodeOutputBus[i].DetachAll;
  Result := MA_SUCCESS;
end;

type
  { The endpoint is a passthrough with one input bus; the graph reads it. }
  TmaEndpointNode = class (TmaNode)
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  end;

procedure TmaEndpointNode.Process (aFrames: Integer; aTime: ma_uint64);
var
  src, dst: PSingle;
  i, n: Integer;
begin
  src := MixedInput(0, aFrames);
  dst := @CodeOutputBus[0].FBuffer[0];
  n := aFrames * Integer(NodeGraph.Channels);
  for i := 0 to n - 1 do
    dst[i] := src[i];
end;

constructor TmaNodeGraph.Create (aChannels, aSampleRate: ma_uint32);
begin
  inherited Create;
  FChannels := aChannels;
  FSampleRate := aSampleRate;
  FProcessingSizeInFrames := 0;
  FBlockId := 0;
  FGlobalTime := 0;
  FEndpoint := TmaEndpointNode.Create(Self, 1, 1);
  FEndpoint.Name := 'endpoint';
end;

destructor TmaNodeGraph.Destroy;
begin
  FEndpoint.Free;
  inherited;
end;

function TmaNodeGraph.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
var
  remaining, chunk: ma_uint64;
  block: Integer;
  p: PByte;
  src: PSingle;
  i: Integer;
begin
  aFramesRead := 0;
  if (aDst = nil) or (FChannels = 0) then
    Exit(MA_INVALID_ARGS);
  if aFrameCount = 0 then
    Exit(MA_SUCCESS);

  block := FProcessingSizeInFrames;
  if block <= 0 then
    block := 4096;

  remaining := aFrameCount;
  p := PByte(aDst);
  while remaining > 0 do
  begin
    if remaining < ma_uint64(block) then
      chunk := remaining
    else
      chunk := ma_uint64(block);

    Inc(FBlockId);
    FEndpoint.Pull(Integer(chunk));
    src := @FEndpoint.CodeOutputBus[0].FBuffer[0];
    for i := 0 to Integer(chunk) * Integer(FChannels) - 1 do
      PSingle(p)[i] := src[i];
    Inc(p, NativeUInt(chunk) * FChannels * SizeOf(Single));
    Inc(FGlobalTime, chunk);
    Inc(aFramesRead, chunk);
    Dec(remaining, chunk);
  end;
  Result := MA_SUCCESS;
end;

{ ---------------------------------------------------------------------- }
{ Data source node                                                        }
{ ---------------------------------------------------------------------- }

constructor TmaDataSourceNode.Create (aGraph: TmaNodeGraph; aDecoder: TmaDecoder; aLoop: Boolean);
begin
  inherited Create(aGraph, 0, 1);
  FDecoder := aDecoder;
  FLoop := aLoop;
  Name := 'data source';
end;

procedure TmaDataSourceNode.Process (aFrames: Integer; aTime: ma_uint64);
var
  dst: PSingle;
  framesRead: ma_uint64;
  got, channels: Integer;
begin
  dst := @CodeOutputBus[0].FBuffer[0];
  channels := Integer(NodeGraph.Channels);
  if (FDecoder = nil) or (FAtEnd and not FLoop) then
    Exit;

  FDecoder.ReadPcmFrames(dst, ma_uint64(aFrames), framesRead);
  got := Integer(framesRead);

  if FLoop and (got < aFrames) then
  begin
    { Restart and fill the rest of the block so a loop stays continuous. }
    if FDecoder.SeekToPcmFrame(0) = MA_SUCCESS then
    begin
      FAtEnd := False;
      if got = 0 then
        FDecoder.ReadPcmFrames(dst, ma_uint64(aFrames), framesRead)
      else
        FDecoder.ReadPcmFrames(dst + NativeUInt(got) * NativeUInt(channels),
          ma_uint64(aFrames - got), framesRead);
      if framesRead > 0 then
        Inc(got, Integer(framesRead));
    end;
  end;

  if got < aFrames then
    FAtEnd := True;
  { Whatever the decoder did not fill keeps the silence the graph wrote. }
end;

{ ---------------------------------------------------------------------- }
{ Splitter                                                                }
{ ---------------------------------------------------------------------- }

constructor TmaPcmSourceNode.Create (aGraph: TmaNodeGraph);
begin
  inherited Create(aGraph, 0, 1);
  FData := nil;
  FCount := 0;
end;
procedure TmaPcmSourceNode.SetPcm (aData: PSingle; aFrames: Integer);
begin
  FData := aData;
  FCount := aFrames;
end;
procedure TmaPcmSourceNode.Process (aFrames: Integer; aTime: ma_uint64);
var
  dst: PSingle;
  channels, copyFrames: Integer;
begin
  dst := @CodeOutputBus[0].FBuffer[0];
  channels := Integer(NodeGraph.Channels);
  copyFrames := FCount;
  if copyFrames > aFrames then
    copyFrames := aFrames;
  if copyFrames < 0 then
    copyFrames := 0;
  if (FData <> nil) and (copyFrames > 0) then
    Move(FData^, dst^, NativeUInt(copyFrames) * channels * SizeOf(Single));
  if copyFrames < aFrames then
    FillChar(dst[copyFrames * channels],
      NativeUInt(aFrames - copyFrames) * channels * SizeOf(Single), 0);
end;
constructor TmaSplitterNode.Create (aGraph: TmaNodeGraph; aOutputBusCount: Integer);
begin
  inherited Create(aGraph, 1, aOutputBusCount);
  Name := 'splitter';
end;

procedure TmaSplitterNode.Process (aFrames: Integer; aTime: ma_uint64);
var
  src, dst: PSingle;
  i, b, n: Integer;
begin
  src := MixedInput(0, aFrames);
  n := aFrames * Integer(NodeGraph.Channels);
  for b := 0 to OutputBusCount - 1 do
  begin
    dst := @CodeOutputBus[b].FBuffer[0];
    for i := 0 to n - 1 do
      dst[i] := src[i];
  end;
end;

{ ---------------------------------------------------------------------- }
{ Channel combiner                                                        }
{ ---------------------------------------------------------------------- }

constructor TmaChannelCombinerNode.Create (aGraph: TmaNodeGraph; aInputCount: Integer);
begin
  inherited Create(aGraph, aInputCount, 1);
  Name := 'channel combiner';
end;

procedure TmaChannelCombinerNode.Process (aFrames: Integer; aTime: ma_uint64);
var
  dst, src: PSingle;
  i, c, ch, channels: Integer;
begin
  dst := @CodeOutputBus[0].FBuffer[0];
  channels := Integer(NodeGraph.Channels);
  for ch := 0 to aFrames * channels - 1 do
    dst[ch] := 0;
  for c := 0 to InputBusCount - 1 do
  begin
    src := MixedInput(c, aFrames);
    if c < channels then
    begin
      for i := 0 to aFrames - 1 do
        dst[i * channels + c] := dst[i * channels + c] + src[i * channels];
    end
    else
    begin
      for i := 0 to aFrames - 1 do
        for ch := 0 to channels - 1 do
          dst[i * channels + ch] := dst[i * channels + ch] + src[i * channels + ch];
    end;
  end;
end;

{ ---------------------------------------------------------------------- }
{ Biquad cascade                                                          }
{ ---------------------------------------------------------------------- }

function ma_biquad_config_init (aFormat: ma_format; aChannels: ma_uint32;
  aB0, aB1, aB2, aA1, aA2: Single): ma_biquad_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.b0 := aB0;
  Result.b1 := aB1;
  Result.b2 := aB2;
  Result.a1 := aA1;
  Result.a2 := aA2;
end;

{ Butterworth cascade layout, following ma_lpf_calculate_sub_lpf_counts:
  order mod 2 first order sections come first, then order div 2 second order
  sections. The Q of a second order section is
    even order: 1 / (2 cos((2i+1) pi / (2N)))
    odd order:  1 / (2 cos((i+1)   pi /  N))
  which is ma_lpf_reinit__internal's formula for the same reason: a flat
  Butterworth magnitude only comes out when the section Qs are chosen this way. }
function SectionQ (aOrder, aSection: Integer; aOddOrder: Boolean): Double;
begin
  if aOddOrder then
    Result := 1 / (2 * Cos((aSection + 1) * Pi / aOrder))
  else
    Result := 1 / (2 * Cos((2 * aSection + 1) * Pi / (2 * aOrder)));
end;

function MakeLowPass (aSampleRate, aCutoff, aQ: Double): ma_biquad_config;
var
  w0, cw, sw, alpha, a0: Double;
  { FPC 3.2.2 miscompiles Single(DoubleExpr) casts (see Z.MiniAudio.Mp3), so the
    coefficients are rounded through Single locals. }
  b0, b1, b2, na1, na2: Single;
begin
  w0 := 2 * Pi * aCutoff / aSampleRate;
  cw := Cos(w0);
  sw := Sin(w0);
  alpha := sw / (2 * aQ);
  a0 := 1 + alpha;
  b0 := (1 - cw) / 2 / a0;
  b1 := (1 - cw) / a0;
  b2 := b0;
  na1 := -2 * cw / a0;
  na2 := (1 - alpha) / a0;
  Result := ma_biquad_config_init(ma_format_f32, 0, b0, b1, b2, na1, na2);
end;

function MakeHighPass (aSampleRate, aCutoff, aQ: Double): ma_biquad_config;
var
  w0, cw, sw, alpha, a0: Double;
  b0, b1, b2, na1, na2: Single;
begin
  w0 := 2 * Pi * aCutoff / aSampleRate;
  cw := Cos(w0);
  sw := Sin(w0);
  alpha := sw / (2 * aQ);
  a0 := 1 + alpha;
  b0 := (1 + cw) / 2 / a0;
  b1 := -(1 + cw) / a0;
  b2 := b0;
  na1 := -2 * cw / a0;
  na2 := (1 - alpha) / a0;
  Result := ma_biquad_config_init(ma_format_f32, 0, b0, b1, b2, na1, na2);
end;

function MakeLowPass1 (aSampleRate, aCutoff: Double): ma_biquad_config;
var
  k, norm: Double;
  b0, b1, na1: Single;
begin
  { First order Butterworth section in biquad form (bilinear transform, b2 = a2
    = 0). miniaudio builds a one pole approximation here; the bilinear form is
    used so odd orders have the textbook Butterworth magnitude. }
  k := Tan(Pi * aCutoff / aSampleRate);
  norm := 1 / (1 + k);
  b0 := k * norm;
  b1 := b0;
  na1 := (k - 1) * norm;
  Result := ma_biquad_config_init(ma_format_f32, 0, b0, b1, 0, na1, 0);
end;

function MakeHighPass1 (aSampleRate, aCutoff: Double): ma_biquad_config;
var
  k, norm: Double;
  b0, b1, na1: Single;
begin
  k := Tan(Pi * aCutoff / aSampleRate);
  norm := 1 / (1 + k);
  b0 := norm;
  b1 := -norm;
  na1 := (k - 1) * norm;
  Result := ma_biquad_config_init(ma_format_f32, 0, b0, b1, 0, na1, 0);
end;

function ma_lpf_get_coefficients (aSampleRate, aCutoffFrequency: Double;
  aOrder: ma_uint32; out aSections: TArray<ma_biquad_config>): ma_result;
var
  i, idx, firstOrder, secondOrder: Integer;
  odd: Boolean;
begin
  aSections := nil;
  if (aSampleRate <= 0) or (aCutoffFrequency <= 0) or
     (aCutoffFrequency >= aSampleRate / 2) or (aOrder > 8) then
    Exit(MA_INVALID_ARGS);
  if aOrder = 0 then
    Exit(MA_SUCCESS);
  firstOrder := aOrder mod 2;
  secondOrder := aOrder div 2;
  odd := firstOrder = 1;
  SetLength(aSections, firstOrder + secondOrder);
  idx := 0;
  if odd then
  begin
    aSections[0] := MakeLowPass1(aSampleRate, aCutoffFrequency);
    idx := 1;
  end;
  for i := 0 to secondOrder - 1 do
  begin
    aSections[idx] := MakeLowPass(aSampleRate, aCutoffFrequency, SectionQ(aOrder, i, odd));
    Inc(idx);
  end;
  Result := MA_SUCCESS;
end;

function ma_hpf_get_coefficients (aSampleRate, aCutoffFrequency: Double;
  aOrder: ma_uint32; out aSections: TArray<ma_biquad_config>): ma_result;
var
  i, idx, firstOrder, secondOrder: Integer;
  odd: Boolean;
begin
  aSections := nil;
  if (aSampleRate <= 0) or (aCutoffFrequency <= 0) or
     (aCutoffFrequency >= aSampleRate / 2) or (aOrder > 8) then
    Exit(MA_INVALID_ARGS);
  if aOrder = 0 then
    Exit(MA_SUCCESS);
  firstOrder := aOrder mod 2;
  secondOrder := aOrder div 2;
  odd := firstOrder = 1;
  SetLength(aSections, firstOrder + secondOrder);
  idx := 0;
  if odd then
  begin
    aSections[0] := MakeHighPass1(aSampleRate, aCutoffFrequency);
    idx := 1;
  end;
  for i := 0 to secondOrder - 1 do
  begin
    aSections[idx] := MakeHighPass(aSampleRate, aCutoffFrequency, SectionQ(aOrder, i, odd));
    Inc(idx);
  end;
  Result := MA_SUCCESS;
end;

constructor TmaBiquadNode.Create (aGraph: TmaNodeGraph; const aSections: array of ma_biquad_config;
  aChannels: ma_uint32);
var
  i: Integer;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'biquad';
  FChannels := aChannels;
  if FChannels = 0 then
    FChannels := aGraph.Channels;
  SetLength(FSections, Length(aSections));
  for i := 0 to High(aSections) do
    FSections[i] := aSections[i];
  if Length(FSections) > 0 then
    SetLength(FState, Length(FSections) * Integer(FChannels) * 4);
  Reset;
end;

function TmaBiquadNode.SectionCount: Integer;
begin
  Result := Length(FSections);
end;

function TmaBiquadNode.SectionStatePtr (aSection, aChannel: Integer): PSingle;
begin
  Result := @FState[(aSection * Integer(FChannels) + aChannel) * 4];
end;

procedure TmaBiquadNode.Reset;
begin
  if Length(FState) > 0 then
    FillChar(FState[0], Length(FState) * SizeOf(Single), 0);
end;

procedure TmaBiquadNode.Process (aFrames: Integer; aTime: ma_uint64);
var
  src, dst: PSingle;
  s, ch, i, channels, procChannels: Integer;
  x, y: Single;
  st: PSingle;
  c: ma_biquad_config;
begin
  src := MixedInput(0, aFrames);
  dst := @CodeOutputBus[0].FBuffer[0];
  channels := Integer(NodeGraph.Channels);
  procChannels := Integer(FChannels);
  if procChannels > channels then
    procChannels := channels;

  if Length(FSections) = 0 then
  begin
    for i := 0 to aFrames * channels - 1 do
      dst[i] := src[i];
    Exit;
  end;

  for ch := 0 to procChannels - 1 do
  begin
    for i := 0 to aFrames - 1 do
    begin
      x := src[i * channels + ch];
      for s := 0 to High(FSections) do
      begin
        c := FSections[s];
        st := SectionStatePtr(s, ch);
        y := c.b0 * x + c.b1 * st[0] + c.b2 * st[1] - c.a1 * st[2] - c.a2 * st[3];
        st[1] := st[0];
        st[0] := x;
        st[3] := st[2];
        st[2] := y;
        x := y;
      end;
      dst[i * channels + ch] := x;
    end;
  end;

  { Channels the filter does not own pass through untouched. }
  for ch := procChannels to channels - 1 do
    for i := 0 to aFrames - 1 do
      dst[i * channels + ch] := src[i * channels + ch];
end;
{ ---------------------------------------------------------------------- }
{ Butterworth cascades (ma_lpf / ma_hpf)                                   }
{ ---------------------------------------------------------------------- }

function ma_lpf_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency: Double; aOrder: ma_uint32): ma_lpf_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.CutoffFrequency := aCutoffFrequency;
  Result.Order := aOrder;
end;

function ma_hpf_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency: Double; aOrder: ma_uint32): ma_hpf_config;
begin
  Result := ma_lpf_config_init(aFormat, aChannels, aSampleRate, aCutoffFrequency, aOrder);
end;

procedure BiquadCascadeRun (const aSections: TArray<ma_biquad_config>; aState: PSingle;
  aChannels, aFrames: Integer; aDst, aSrc: PSingle);
var
  s, ch, i: Integer;
  x, y: Single;
  st: PSingle;
  c: ma_biquad_config;
begin
  for ch := 0 to aChannels - 1 do
  begin
    for i := 0 to aFrames - 1 do
    begin
      x := aSrc[i * aChannels + ch];
      for s := 0 to High(aSections) do
      begin
        c := aSections[s];
        st := aState + (s * aChannels + ch) * 4;
        y := c.b0 * x + c.b1 * st[0] + c.b2 * st[1] - c.a1 * st[2] - c.a2 * st[3];
        st[1] := st[0];
        st[0] := x;
        st[3] := st[2];
        st[2] := y;
        x := y;
      end;
      aDst[i * aChannels + ch] := x;
    end;
  end;
end;

procedure TmaBiquadCascade.SetSections (const aSections: TArray<ma_biquad_config>;
  aChannels: Integer);
var
  i: Integer;
begin
  FChannels := aChannels;
  SetLength(FSections, Length(aSections));
  for i := 0 to High(aSections) do
    FSections[i] := aSections[i];
  if (Length(FSections) > 0) and (FChannels > 0) then
    SetLength(FState, Length(FSections) * FChannels * 4)
  else
    FState := nil;
  Reset;
end;

procedure TmaBiquadCascade.Reset;
begin
  if Length(FState) > 0 then
    FillChar(FState[0], Length(FState) * SizeOf(Single), 0);
end;

function TmaBiquadCascade.SectionCount: Integer;
begin
  Result := Length(FSections);
end;

procedure TmaBiquadCascade.Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
var
  n: Integer;
begin
  n := Integer(aFrameCount);
  if (n <= 0) or (FChannels <= 0) then
    Exit;
  if Length(FSections) = 0 then
  begin
    { Order 0 is a wire, exactly like the upstream cascade. }
    if aFramesOut <> aFramesIn then
      Move(aFramesIn^, aFramesOut^, NativeUInt(n) * NativeUInt(FChannels) * SizeOf(Single));
    Exit;
  end;
  BiquadCascadeRun(FSections, PSingle(@FState[0]), FChannels, n, aFramesOut, aFramesIn);
end;

constructor TmaLpf.Create (const aConfig: ma_lpf_config);
begin
  inherited Create;
  Reinit(aConfig);
end;

function TmaLpf.Reinit (const aConfig: ma_lpf_config): ma_result;
var
  sections: TArray<ma_biquad_config>;
  channels: Integer;
begin
  FConfig := aConfig;
  if aConfig.Format <> ma_format_f32 then
    Exit(MA_INVALID_ARGS);
  channels := Integer(aConfig.Channels);
  if channels <= 0 then
    Exit(MA_INVALID_ARGS);
  Result := ma_lpf_get_coefficients(aConfig.SampleRate, aConfig.CutoffFrequency,
    aConfig.Order, sections);
  if Result <> MA_SUCCESS then
    Exit;
  SetSections(sections, channels);
end;

constructor TmaHpf.Create (const aConfig: ma_hpf_config);
begin
  inherited Create;
  Reinit(aConfig);
end;

function TmaHpf.Reinit (const aConfig: ma_hpf_config): ma_result;
var
  sections: TArray<ma_biquad_config>;
  channels: Integer;
begin
  FConfig := aConfig;
  if aConfig.Format <> ma_format_f32 then
    Exit(MA_INVALID_ARGS);
  channels := Integer(aConfig.Channels);
  if channels <= 0 then
    Exit(MA_INVALID_ARGS);
  Result := ma_hpf_get_coefficients(aConfig.SampleRate, aConfig.CutoffFrequency,
    aConfig.Order, sections);
  if Result <> MA_SUCCESS then
    Exit;
  SetSections(sections, channels);
end;

constructor TmaLpfNode.Create (aGraph: TmaNodeGraph; const aConfig: ma_lpf_config);
var
  cfg: ma_lpf_config;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'lpf';
  cfg := aConfig;
  cfg.Format := ma_format_f32;
  if cfg.Channels = 0 then
    cfg.Channels := aGraph.Channels;
  FLpf := TmaLpf.Create(cfg);
end;

destructor TmaLpfNode.Destroy;
begin
  FLpf.Free;
  inherited;
end;

procedure TmaLpfNode.Process (aFrames: Integer; aTime: ma_uint64);
begin
  FLpf.Process(@CodeOutputBus[0].FBuffer[0], MixedInput(0, aFrames), aFrames);
end;

constructor TmaHpfNode.Create (aGraph: TmaNodeGraph; const aConfig: ma_hpf_config);
var
  cfg: ma_hpf_config;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'hpf';
  cfg := aConfig;
  cfg.Format := ma_format_f32;
  if cfg.Channels = 0 then
    cfg.Channels := aGraph.Channels;
  FHpf := TmaHpf.Create(cfg);
end;

destructor TmaHpfNode.Destroy;
begin
  FHpf.Free;
  inherited;
end;

procedure TmaHpfNode.Process (aFrames: Integer; aTime: ma_uint64);
begin
  FHpf.Process(@CodeOutputBus[0].FBuffer[0], MixedInput(0, aFrames), aFrames);
end;


{ Delay                                                                   }
{ ---------------------------------------------------------------------- }

function ma_delay_config_init (aChannels, aSampleRate, aDelayInFrames: ma_uint32;
  aDecay: Single): ma_delay_config;
begin
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.DelayInFrames := aDelayInFrames;
  Result.Decay := aDecay;
  Result.Wet := 1;
  Result.Dry := 1;
  { Like ma_delay_config_init: a zero decay means "echo", so the dry signal is
    not delayed; otherwise the start is delayed. }
  Result.DelayStart := (aDecay = 0);
end;

constructor TmaDelayNode.Create (aGraph: TmaNodeGraph; const aConfig: ma_delay_config);
begin
  inherited Create(aGraph, 1, 1);
  Name := 'delay';
  FConfig := aConfig;
  if FConfig.Channels = 0 then
    FConfig.Channels := aGraph.Channels;
  if FConfig.DelayInFrames = 0 then
    FConfig.DelayInFrames := 1;
  SetLength(FBuffer, FConfig.DelayInFrames * FConfig.Channels);
  FillChar(FBuffer[0], Length(FBuffer) * SizeOf(Single), 0);
  FCursor := 0;
end;

procedure TmaDelayNode.Process (aFrames: Integer; aTime: ma_uint64);
var
  src, dst: PSingle;
  i, ch, channels, procChannels, frameStep, bufIndex: Integer;
  delayChannels, delayFrames: Integer;
begin
  src := MixedInput(0, aFrames);
  dst := @CodeOutputBus[0].FBuffer[0];
  channels := Integer(NodeGraph.Channels);
  delayChannels := Integer(FConfig.Channels);
  delayFrames := Integer(FConfig.DelayInFrames);
  procChannels := delayChannels;
  if procChannels > channels then
    procChannels := channels;
  frameStep := delayChannels;

  for i := 0 to aFrames - 1 do
  begin
    for ch := 0 to procChannels - 1 do
    begin
      bufIndex := Integer(FCursor) * frameStep + ch;
      if FConfig.DelayStart then
      begin
        { Delayed start: read first, then feed back (ma_delay_process_pcm_frames). }
        dst[i * channels + ch] := FBuffer[bufIndex] * FConfig.Wet;
        FBuffer[bufIndex] := FBuffer[bufIndex] * FConfig.Decay + src[i * channels + ch] * FConfig.Dry;
      end
      else
      begin
        { Immediate start. }
        FBuffer[bufIndex] := FBuffer[bufIndex] * FConfig.Decay + src[i * channels + ch] * FConfig.Dry;
        dst[i * channels + ch] := FBuffer[bufIndex] * FConfig.Wet;
      end;
    end;
    { Channels beyond the delay's own channel count pass through dry. }
    for ch := procChannels to channels - 1 do
      dst[i * channels + ch] := src[i * channels + ch];
    Inc(FCursor);
    if FCursor >= ma_uint32(delayFrames) then
      FCursor := 0;
  end;
end;

{ ---------------------------------------------------------------------- }
{ Spatializer                                                             }
{ ---------------------------------------------------------------------- }

constructor TmaSpatializerNode.Create (aGraph: TmaNodeGraph;
  const aConfig: ma_spatializer_config; const aListenerConfig: ma_spatializer_listener_config);
var
  cfg: ma_spatializer_config;
  lcfg: ma_spatializer_listener_config;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'spatializer';
  cfg := aConfig;
  if cfg.ChannelsIn = 0 then
    cfg.ChannelsIn := aGraph.Channels;
  if cfg.ChannelsOut = 0 then
    cfg.ChannelsOut := aGraph.Channels;
  lcfg := aListenerConfig;
  if lcfg.ChannelsOut = 0 then
    lcfg.ChannelsOut := cfg.ChannelsOut;
  FSpatializer := TmaSpatializer.Create(cfg);
  FListener := TmaSpatializerListener.Create(lcfg);
end;

destructor TmaSpatializerNode.Destroy;
begin
  FListener.Free;
  FSpatializer.Free;
  inherited;
end;

procedure TmaSpatializerNode.Process (aFrames: Integer; aTime: ma_uint64);
var
  src, dst: PSingle;
begin
  src := MixedInput(0, aFrames);
  dst := @CodeOutputBus[0].FBuffer[0];
  FSpatializer.Process(FListener, dst, src, aFrames);
end;

{ ---------------------------------------------------------------------- }
{ Reverb                                                                  }
{ ---------------------------------------------------------------------- }

function ma_reverb_config_init (aChannels, aSampleRate: ma_uint32;
  aRoomSize, aDamping, aWidth, aWet, aDry: Single): ma_reverb_config;
begin
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.RoomSize := aRoomSize;
  Result.Damping := aDamping;
  Result.Width := aWidth;
  Result.Wet := aWet;
  Result.Dry := aDry;
end;

constructor TmaReverbNode.Create (aGraph: TmaNodeGraph; const aConfig: ma_reverb_config);
var
  ch, i, len, channels: Integer;
  scale: Double;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'reverb';
  FConfig := aConfig;
  if FConfig.Channels = 0 then
    FConfig.Channels := aGraph.Channels;
  if FConfig.SampleRate = 0 then
    FConfig.SampleRate := aGraph.SampleRate;
  channels := Integer(FConfig.Channels);
  if channels < 1 then
    channels := 1;
  scale := FConfig.SampleRate / 44100;

  SetLength(FCombBuf, channels * 8);
  SetLength(FCombPos, channels * 8);
  SetLength(FCombStore, channels * 8);
  SetLength(FAllpassBuf, channels * 4);
  SetLength(FAllpassPos, channels * 4);

  for ch := 0 to channels - 1 do
  begin
    for i := 0 to 7 do
    begin
      len := Round(CCombTuning[i] * scale) + ch * CStereoSpread;
      if len < 1 then
        len := 1;
      SetLength(FCombBuf[ch * 8 + i], len);
      FillChar(FCombBuf[ch * 8 + i][0], len * SizeOf(Single), 0);
      FCombPos[ch * 8 + i] := 0;
      FCombStore[ch * 8 + i] := 0;
    end;
    for i := 0 to 3 do
    begin
      len := Round(CAllpassTuning[i] * scale) + ch * CStereoSpread;
      if len < 1 then
        len := 1;
      SetLength(FAllpassBuf[ch * 4 + i], len);
      FillChar(FAllpassBuf[ch * 4 + i][0], len * SizeOf(Single), 0);
      FAllpassPos[ch * 4 + i] := 0;
    end;
  end;
end;

procedure TmaReverbNode.Process (aFrames: Integer; aTime: ma_uint64);
var
  src, dst, buf: PSingle;
  i, ch, c, a, idx, channels, procChannels, other: Integer;
  x, y, acc, bufout, feedback, damp, wet1, wet2: Single;
  rev: array [0 .. 7] of Single;
begin
  src := MixedInput(0, aFrames);
  dst := @CodeOutputBus[0].FBuffer[0];
  channels := Integer(NodeGraph.Channels);
  procChannels := Integer(FConfig.Channels);
  if procChannels > channels then
    procChannels := channels;

  damp := FConfig.Damping;
  if damp < 0 then
    damp := 0;
  if damp > 1 then
    damp := 1;
  feedback := FConfig.RoomSize * 0.28 + 0.7;
  wet1 := FConfig.Wet * (FConfig.Width / 2 + 0.5);
  wet2 := FConfig.Wet * ((1 - FConfig.Width) / 2);

  for i := 0 to aFrames - 1 do
  begin
    for ch := 0 to 7 do
      rev[ch] := 0;
    for ch := 0 to procChannels - 1 do
    begin
      x := src[i * channels + ch];

      acc := 0;
      for c := 0 to 7 do
      begin
        idx := ch * 8 + c;
        buf := @FCombBuf[idx][0];
        y := buf[FCombPos[idx]];
        FCombStore[idx] := y * (1 - damp) + FCombStore[idx] * damp;
        buf[FCombPos[idx]] := x + FCombStore[idx] * feedback;
        Inc(FCombPos[idx]);
        if FCombPos[idx] >= Length(FCombBuf[idx]) then
          FCombPos[idx] := 0;
        acc := acc + y;
      end;
      acc := acc * 0.015;

      for a := 0 to 3 do
      begin
        idx := ch * 4 + a;
        buf := @FAllpassBuf[idx][0];
        bufout := buf[FAllpassPos[idx]];
        buf[FAllpassPos[idx]] := acc + bufout * 0.5;
        Inc(FAllpassPos[idx]);
        if FAllpassPos[idx] >= Length(FAllpassBuf[idx]) then
          FAllpassPos[idx] := 0;
        acc := bufout - acc;
      end;
      rev[ch] := acc;
    end;

    for ch := 0 to channels - 1 do
    begin
      if procChannels = 0 then
      begin
        dst[i * channels + ch] := src[i * channels + ch] * FConfig.Dry;
        Continue;
      end;
      if ch < procChannels then
      begin
        other := ch;
        if procChannels > 1 then
          other := (ch + 1) mod procChannels;
        dst[i * channels + ch] := src[i * channels + ch] * FConfig.Dry +
          wet1 * rev[ch] + wet2 * rev[other];
      end
      else
        dst[i * channels + ch] := src[i * channels + ch] * FConfig.Dry;
    end;
  end;
end;

end.
