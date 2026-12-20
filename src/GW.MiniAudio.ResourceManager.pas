unit GW.MiniAudio.ResourceManager;
{ Upstream: miniaudio 0.11.26 -- the resource manager, reduced to what a Pascal
  application can actually use here.

  What it does
  ------------
  The manager owns a cache of decoded PCM keyed by file name. Decoding a file
  once and playing it many times is the whole point: CreateSource hands out a
  light weight source over the cached frames (no copy, one reference per
  playing sound), and the cache entry disappears once nobody holds it.

  * ma_resource_manager_config: decoded format/channels/rate plus a cache limit.
  * Load         -- decode now (synchronous).
  * LoadAsync    -- queue the file for the background loader thread.
  * WaitFor      -- block until a queued file is decoded (or the timeout hits).
  * CreateSource -- reference counted TmaDataSource over the cached PCM.
  * Unload / UnloadAll / EvictUnused -- drop entries nobody references.
  * HitCount / MissCount / EntryCount / TotalPcmFrames / TotalBytes -- stats.

  Deliberate differences from upstream
  ------------------------------------
  1. Decoded PCM only. Upstream can also keep the *encoded* bytes around
     (never_decode / never_load flags) and stream them; here every cached entry
     is decoded PCM in the manager's format, which is what the engine wants.
  2. One background loader thread, not a configurable job pool with priorities
     and a lock free job queue. WaitFor polls the entry state (2 ms) instead of
     waiting on a notification.
  3. No ma_resource_manager_data_source async state machine (queued ->
     initializing -> async loading -> ready). A source is either ready or the
     creation fails; LoadAsync + WaitFor give the same control.
  4. ma_resource_manager_pipeline_notifications and the job vtable are not
     ported. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, SyncObjs,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.DataSource,
  GW.MiniAudio.Decoder;

type
  ma_resource_manager_config = record
    DecodedFormat: ma_format;     { ma_format_f32 only }
    DecodedChannels: ma_uint32;   { 0 = keep the file's own channel count }
    DecodedSampleRate: ma_uint32; { 0 = keep the file's own rate }
    MaxCachedEntries: Integer;    { 0 = unbounded }
  end;

function ma_resource_manager_config_init: ma_resource_manager_config;

type
  TmaResourceManager = class;

  { Fired on the loader thread once an asynchronous load finishes. A plain
    method type keeps the unit usable from both Delphi and FPC. }
  TmaLoadCompleteProc = procedure (const aFileName: string; aResult: ma_result) of object;

  { One cached file. Only this unit touches its fields. }
  TmaResourceEntry = class
  public
    Key: string;                  { lower case full path }
    Data: PSingle;                { decoded interleaved f32, nil when EncodedOnly }
    Frames: ma_uint64;
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    PcmBytes: NativeUInt;
    Encoded: PByte;               { raw file bytes, when only those are cached }
    EncodedBytes: NativeUInt;
    EncodedOnly: Boolean;
    RefCount: Integer;
    State: Integer;               { 0 = loading, 1 = ready, 2 = failed }
    LastUse: ma_uint64;
    destructor Destroy; override;
  end;

  { Reference counted read-only source over one cache entry. Reads never copy,
    they point straight into the manager's buffer. }
  TmaResourceSource = class (TmaDataSource)
  private
    FManager: TmaResourceManager;
    FEntry: TmaResourceEntry;
    FCursor: ma_uint64;
    FLooping: Boolean;
  public
    constructor Create (aManager: TmaResourceManager; aEntry: TmaResourceEntry;
      aLooping: Boolean);
    destructor Destroy; override;
    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result; override;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; override;
    function GetFormat (out aFormat: ma_format; out aChannels: ma_uint32; out aSampleRate: ma_uint32): ma_result; override;
    function GetLengthInPcmFrames: ma_uint64; override;
    function GetCursorInPcmFrames: ma_uint64; override;
    function IsAtEnd: Boolean; override;
    function IsLooping: Boolean; override;
    procedure SetLooping (aValue: Boolean); override;
    property Entry: TmaResourceEntry read FEntry;
  end;

  { A decoder source over the cached encoded bytes. The entry stays referenced for
    the lifetime of the decoder, so eviction cannot pull the bytes out from under it. }
  TmaResourceDecoderSource = class (TmaDataSource)
  private
    FManager: TmaResourceManager;
    FEntry: TmaResourceEntry;
    FDecoder: TmaDecoder;
    FLooping: Boolean;
  public
    constructor Create (aManager: TmaResourceManager; aEntry: TmaResourceEntry;
      aDecoder: TmaDecoder; aLooping: Boolean);
    destructor Destroy; override;
    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result; override;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; override;
    function GetFormat (out aFormat: ma_format; out aChannels: ma_uint32; out aSampleRate: ma_uint32): ma_result; override;
    function GetLengthInPcmFrames: ma_uint64; override;
    function GetCursorInPcmFrames: ma_uint64; override;
    function IsAtEnd: Boolean; override;
    function IsLooping: Boolean; override;
    procedure SetLooping (aValue: Boolean); override;
    property Decoder: TmaDecoder read FDecoder;
  end;
  TmaResourceManager = class
  private
    FConfig: ma_resource_manager_config;
    FEntries: TList;              { TmaResourceEntry }
    FRequests: TStringList;       { pending asynchronous loads }
    FRequestPriorities: array of NativeInt;  { parallel to FRequests, higher runs first }
    FOnLoadComplete: TmaLoadCompleteProc;
    FLock: TCriticalSection;
    FSignal: TEvent;
    FWorker: TThread;
    FHitCount: ma_uint64;
    FMissCount: ma_uint64;
    FTick: ma_uint64;
    FTotalPcmFrames: ma_uint64;
    FTotalBytes: NativeUInt;
    function FindEntry (const aKey: string): TmaResourceEntry;
    function GetOrCreateEntry (const aKey: string): TmaResourceEntry;
    procedure RemoveEntry (aEntry: TmaResourceEntry);
    function DecodeEntry (aEntry: TmaResourceEntry): ma_result;
    { Counts the miss, decodes, publishes the totals and enforces the limit. }
    function PublishEntry (aEntry: TmaResourceEntry): ma_result;
    { Loader thread entry point: decodes an entry LoadAsync already created. }
    function LoadWorker (const aKey: string): ma_result;
    procedure EnforceCacheLimit;
    function TakeRequest (out aPath: string): Boolean;
    { Used by the loader thread: pops one request and decodes it. }
    function TakeRequestAndLoad: Boolean;
    procedure WaitForSignal (aMilliseconds: Integer);
    procedure RecountTotals;
    procedure EnsureWorker;
    function GetEntryCount: Integer;
  public
    constructor Create (const aConfig: ma_resource_manager_config);
    destructor Destroy; override;

    { Decodes synchronously when the file is not cached yet. }
    function Load (const aFileName: string): ma_result;
    { Queues the file for the background loader; returns immediately. }
    function LoadAsync (const aFileName: string; aPriority: Integer = 0): ma_result;
    { Blocks until the file is ready. False on timeout, failure or unknown file. }
    function WaitFor (const aFileName: string; aTimeoutMs: Integer): Boolean;
    function IsLoaded (const aFileName: string): Boolean;
    function IsPending (const aFileName: string): Boolean;

    { Hands out a reference counted source over the cached frames. The caller
      owns the source and frees it when done; the entry survives until the last
      source is gone and the entry is unloaded or evicted. }
    function CreateSource (const aFileName: string; aLooping: Boolean;
      out aSource: TmaDataSource): ma_result;

    { Caches the raw file bytes only (upstream never_decode): nothing is decoded
      here, and CreateDecoderSource decodes a private stream on demand. }
    function LoadEncoded (const aFileName: string): ma_result;
    function IsEncodedOnly (const aFileName: string): Boolean;
    function GetEncodedBytes (const aFileName: string): NativeUInt;
    { A data source over the cached bytes; when the entry holds decoded PCM it
      hands out a plain CreateSource instead. }
    function CreateDecoderSource (const aFileName: string; aLooping: Boolean;
      out aSource: TmaDataSource): ma_result;
    { Called on the loader thread right after a LoadAsync job finishes. }
    property OnLoadComplete: TmaLoadCompleteProc read FOnLoadComplete write FOnLoadComplete;

    { Drops the entry when nothing references it. Returns False when the entry
      is in use, unknown or still loading. }
    function Unload (const aFileName: string): Boolean;
    procedure UnloadAll;
    function EvictUnused: Integer;

    { Called by TmaResourceSource when a reference goes away. }
    procedure ReleaseEntry (aEntry: TmaResourceEntry);

    property Config: ma_resource_manager_config read FConfig;
    property HitCount: ma_uint64 read FHitCount;     { already cached }
    property MissCount: ma_uint64 read FMissCount;   { had to decode }
    property EntryCount: Integer read GetEntryCount;
    property TotalPcmFrames: ma_uint64 read FTotalPcmFrames;
    property TotalBytes: NativeUInt read FTotalBytes;
  end;

implementation

const
  CStateLoading = 0;
  CStateReady   = 1;
  CStateFailed  = 2;

function ma_resource_manager_config_init: ma_resource_manager_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.DecodedFormat := ma_format_f32;
  Result.DecodedChannels := 0;
  Result.DecodedSampleRate := 0;
  Result.MaxCachedEntries := 0;
end;

{ ---------------------------------------------------------------------- }
{ Entry and source                                                        }
{ ---------------------------------------------------------------------- }

destructor TmaResourceEntry.Destroy;
begin
  if Data <> nil then
    ma_free(Data, ma_allocation_callbacks_init);
  if Encoded <> nil then
    ma_free(Encoded, ma_allocation_callbacks_init);
  inherited;
end;

constructor TmaResourceSource.Create (aManager: TmaResourceManager;
  aEntry: TmaResourceEntry; aLooping: Boolean);
begin
  inherited Create;
  FManager := aManager;
  FEntry := aEntry;
  FCursor := 0;
  FLooping := aLooping;
end;

destructor TmaResourceSource.Destroy;
begin
  if FEntry <> nil then
  begin
    FManager.ReleaseEntry(FEntry);
    FEntry := nil;
  end;
  inherited;
end;

function TmaResourceSource.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
var
  bpf: ma_uint32;
  remaining, toCopy: ma_uint64;
begin
  aFramesRead := 0;
  if (aDst = nil) or (aFrameCount = 0) then
    Exit(MA_INVALID_ARGS);
  if (FEntry = nil) or (FEntry.Frames = 0) then
    Exit(MA_AT_END);

  bpf := ma_get_bytes_per_frame(FEntry.Format, FEntry.Channels);
  remaining := FEntry.Frames - FCursor;
  if remaining = 0 then
  begin
    if not FLooping then
      Exit(MA_AT_END);
    FCursor := 0;
    remaining := FEntry.Frames;
  end;

  toCopy := aFrameCount;
  if toCopy > remaining then
    toCopy := remaining;
  Move((PByte(FEntry.Data) + NativeUInt(FCursor) * bpf)^, aDst^,
    NativeUInt(toCopy) * bpf);
  FCursor := FCursor + toCopy;
  if (FCursor >= FEntry.Frames) and FLooping then
    FCursor := FCursor mod FEntry.Frames;
  aFramesRead := toCopy;
  Result := MA_SUCCESS;
end;

function TmaResourceSource.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  if (FEntry = nil) or (aFrameIndex > FEntry.Frames) then
    Exit(MA_INVALID_ARGS);
  FCursor := aFrameIndex;
  Result := MA_SUCCESS;
end;

function TmaResourceSource.GetFormat (out aFormat: ma_format;
  out aChannels: ma_uint32; out aSampleRate: ma_uint32): ma_result;
begin
  if FEntry = nil then
    Exit(MA_INVALID_ARGS);
  aFormat := FEntry.Format;
  aChannels := FEntry.Channels;
  aSampleRate := FEntry.SampleRate;
  Result := MA_SUCCESS;
end;

function TmaResourceSource.GetLengthInPcmFrames: ma_uint64;
begin
  if FEntry = nil then
    Result := 0
  else
    Result := FEntry.Frames;
end;

function TmaResourceSource.GetCursorInPcmFrames: ma_uint64;
begin
  Result := FCursor;
end;

function TmaResourceSource.IsAtEnd: Boolean;
begin
  Result := (FEntry <> nil) and (not FLooping) and (FCursor >= FEntry.Frames);
end;

function TmaResourceSource.IsLooping: Boolean;
begin
  Result := FLooping;
end;

procedure TmaResourceSource.SetLooping (aValue: Boolean);
begin
  FLooping := aValue;
end;

{ ---------------------------------------------------------------------- }
{ Background loader                                                       }
{ ---------------------------------------------------------------------- }

type
  TmaResourceLoaderThread = class (TThread)
  private
    FManager: TmaResourceManager;
  protected
    procedure Execute; override;
  public
    constructor Create (aManager: TmaResourceManager);
  end;

constructor TmaResourceLoaderThread.Create (aManager: TmaResourceManager);
begin
  inherited Create(True);
  FreeOnTerminate := False;
  FManager := aManager;
end;

procedure TmaResourceLoaderThread.Execute;
begin
  while not Terminated do
  begin
    if not FManager.TakeRequestAndLoad then
      FManager.WaitForSignal(20);
  end;
end;

{ ---------------------------------------------------------------------- }
{ TmaResourceManager                                                      }
{ ---------------------------------------------------------------------- }

constructor TmaResourceManager.Create (const aConfig: ma_resource_manager_config);
begin
  inherited Create;
  FConfig := aConfig;
  if FConfig.DecodedFormat <> ma_format_f32 then
    raise Exception.Create('TmaResourceManager: only ma_format_f32 is supported');
  FEntries := TList.Create;
  FRequests := TStringList.Create;
  FOnLoadComplete := nil;
  FRequests.CaseSensitive := False;
  FRequests.Duplicates := dupIgnore;
  FLock := TCriticalSection.Create;
  FSignal := TEvent.Create(nil, False, False, '');
  FTick := 0;
  { The loader is only created when the first asynchronous request arrives, so
    a purely synchronous user never pays for a thread. }
  FWorker := nil;
end;

destructor TmaResourceManager.Destroy;
var
  i: Integer;
  worker: TThread;
begin
  worker := FWorker;
  if worker <> nil then
  begin
    worker.Terminate;
    FSignal.SetEvent;
    worker.WaitFor;
    worker.Free;
    FWorker := nil;
  end;
  FSignal.Free;
  for i := 0 to FEntries.Count - 1 do
    TmaResourceEntry(FEntries[i]).Free;
  FEntries.Free;
  FRequests.Free;
  FLock.Free;
  inherited;
end;

function TmaResourceManager.GetEntryCount: Integer;
begin
  FLock.Enter;
  try
    Result := FEntries.Count;
  finally
    FLock.Leave;
  end;
end;

procedure TmaResourceManager.EnsureWorker;
begin
  if FWorker <> nil then
    Exit;
  FWorker := TmaResourceLoaderThread.Create(Self);
  FWorker.Start;
end;

function TmaResourceManager.FindEntry (const aKey: string): TmaResourceEntry;
var
  i: Integer;
  e: TmaResourceEntry;
begin
  for i := 0 to FEntries.Count - 1 do
  begin
    e := TmaResourceEntry(FEntries[i]);
    if SameText(e.Key, aKey) then
      Exit(e);
  end;
  Result := nil;
end;

function TmaResourceManager.GetOrCreateEntry (const aKey: string): TmaResourceEntry;
begin
  Result := FindEntry(aKey);
  if Result = nil then
  begin
    Result := TmaResourceEntry.Create;
    Result.Key := LowerCase(aKey);
    Result.State := CStateLoading;
    Result.RefCount := 0;
    FEntries.Add(Result);
  end;
end;

procedure TmaResourceManager.RemoveEntry (aEntry: TmaResourceEntry);
begin
  FEntries.Remove(aEntry);
  if aEntry.State = CStateReady then
  begin
    if FTotalPcmFrames >= aEntry.Frames then
      Dec(FTotalPcmFrames, aEntry.Frames)
    else
      FTotalPcmFrames := 0;
    if FTotalBytes >= aEntry.PcmBytes then
      Dec(FTotalBytes, aEntry.PcmBytes)
    else
      FTotalBytes := 0;
  end;
  aEntry.Free;
end;

{ ---------------------------------------------------------------------- }
{ Decoder source over cached bytes                                        }
{ ---------------------------------------------------------------------- }

constructor TmaResourceDecoderSource.Create (aManager: TmaResourceManager;
  aEntry: TmaResourceEntry; aDecoder: TmaDecoder; aLooping: Boolean);
begin
  inherited Create;
  FManager := aManager;
  FEntry := aEntry;
  FDecoder := aDecoder;
  FLooping := aLooping;
end;

destructor TmaResourceDecoderSource.Destroy;
begin
  FDecoder.Free;
  if FEntry <> nil then
  begin
    FManager.ReleaseEntry(FEntry);
    FEntry := nil;
  end;
  inherited;
end;

function TmaResourceDecoderSource.ReadPcmFrames (aDst: Pointer;
  aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result;
var
  got: ma_uint64;
begin
  aFramesRead := 0;
  Result := FDecoder.ReadPcmFrames(aDst, aFrameCount, got);
  if (got = 0) and FLooping and (Result = MA_AT_END) then
  begin
    if FDecoder.SeekToPcmFrame(0) = MA_SUCCESS then
      Result := FDecoder.ReadPcmFrames(aDst, aFrameCount, got);
  end;
  aFramesRead := got;
end;

function TmaResourceDecoderSource.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  Result := FDecoder.SeekToPcmFrame(aFrameIndex);
end;

function TmaResourceDecoderSource.GetFormat (out aFormat: ma_format;
  out aChannels: ma_uint32; out aSampleRate: ma_uint32): ma_result;
begin
  aFormat := FDecoder.Format;
  aChannels := FDecoder.Channels;
  aSampleRate := FDecoder.SampleRate;
  Result := MA_SUCCESS;
end;

function TmaResourceDecoderSource.GetLengthInPcmFrames: ma_uint64;
begin
  Result := FDecoder.GetLengthInPcmFrames;
end;

function TmaResourceDecoderSource.GetCursorInPcmFrames: ma_uint64;
begin
  Result := FDecoder.GetCursorInPcmFrames;
end;

function TmaResourceDecoderSource.IsAtEnd: Boolean;
begin
  Result := FDecoder.IsAtEnd;
end;

function TmaResourceDecoderSource.IsLooping: Boolean;
begin
  Result := FLooping;
end;

procedure TmaResourceDecoderSource.SetLooping (aValue: Boolean);
begin
  FLooping := aValue;
end;

function TmaResourceManager.LoadEncoded (const aFileName: string): ma_result;
var
  fs: TFileStream;
  data: PByte;
  size: NativeUInt;
  key: string;
  e: TmaResourceEntry;
begin
  if not FileExists(aFileName) then
    Exit(MA_DOES_NOT_EXIST);
  key := LowerCase(ExpandFileName(aFileName));

  fs := TFileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
  try
    size := NativeUInt(fs.Size);
    if size = 0 then
      Exit(MA_INVALID_FILE);
    data := ma_malloc(size, ma_allocation_callbacks_init);
    if data = nil then
      Exit(MA_OUT_OF_MEMORY);
    fs.ReadBuffer(data^, size);
  finally
    fs.Free;
  end;

  FLock.Enter;
  try
    e := FindEntry(key);
    if (e <> nil) and (e.State = CStateReady) then
    begin
      { Already cached (decoded or encoded): keep what is there. }
      ma_free(data, ma_allocation_callbacks_init);
      Exit(MA_SUCCESS);
    end;
    if e = nil then
      e := GetOrCreateEntry(key);
    e.Encoded := data;
    e.EncodedBytes := size;
    e.EncodedOnly := True;
    e.Data := nil;
    e.Frames := 0;
    e.PcmBytes := 0;
    e.Format := ma_format_f32;
    e.Channels := 0;
    e.SampleRate := 0;
    e.State := CStateReady;
    e.LastUse := FTick;
    data := nil;   { ownership moved to the entry }
    Inc(FMissCount);
    RecountTotals;
    Result := MA_SUCCESS;
  finally
    FLock.Leave;
    if data <> nil then
      ma_free(data, ma_allocation_callbacks_init);
  end;
end;

function TmaResourceManager.IsEncodedOnly (const aFileName: string): Boolean;
var
  key: string;
  e: TmaResourceEntry;
begin
  key := LowerCase(ExpandFileName(aFileName));
  FLock.Enter;
  try
    e := FindEntry(key);
    Result := (e <> nil) and (e.State = CStateReady) and e.EncodedOnly;
  finally
    FLock.Leave;
  end;
end;

function TmaResourceManager.GetEncodedBytes (const aFileName: string): NativeUInt;
var
  key: string;
  e: TmaResourceEntry;
begin
  key := LowerCase(ExpandFileName(aFileName));
  FLock.Enter;
  try
    e := FindEntry(key);
    if (e <> nil) and (e.State = CStateReady) and e.EncodedOnly then
      Result := e.EncodedBytes
    else
      Result := 0;
  finally
    FLock.Leave;
  end;
end;

function TmaResourceManager.CreateDecoderSource (const aFileName: string;
  aLooping: Boolean; out aSource: TmaDataSource): ma_result;
var
  key: string;
  e: TmaResourceEntry;
  cfg: ma_decoder_config;
  dec: TmaDecoder;
  res: ma_result;
begin
  aSource := nil;
  key := LowerCase(ExpandFileName(aFileName));

  FLock.Enter;
  try
    e := FindEntry(key);
    if e = nil then
      Exit(MA_DOES_NOT_EXIST);
    if (e.State = CStateReady) and (not e.EncodedOnly) then
    begin
      { Decoded PCM is already there: a plain cache source is cheaper. }
      FLock.Leave;
      try
        Exit(CreateSource(aFileName, aLooping, aSource));
      finally
        FLock.Enter;
      end;
    end;
    if (e.State <> CStateReady) or (e.Encoded = nil) then
      Exit(MA_BUSY);

    cfg := ma_decoder_config_init(FConfig.DecodedFormat, FConfig.DecodedChannels,
      FConfig.DecodedSampleRate);
    res := TmaDecoder.InitMemory(e.Encoded, e.EncodedBytes, cfg, dec);
    if res <> MA_SUCCESS then
      Exit(res);
    Inc(e.RefCount);
    e.LastUse := FTick;
    aSource := TmaResourceDecoderSource.Create(Self, e, dec, aLooping);
    Result := MA_SUCCESS;
  finally
    FLock.Leave;
  end;
end;
function TmaResourceManager.DecodeEntry (aEntry: TmaResourceEntry): ma_result;
var
  cfg: ma_decoder_config;
  dec: TmaDecoder;
  res: ma_result;
  total, got, capacity: ma_uint64;
  buf, grown: Pointer;
  want: ma_uint64;
  channels: ma_uint32;
begin
  buf := nil;
  capacity := 0;
  total := 0;
  dec := nil;
  try
    cfg := ma_decoder_config_init(FConfig.DecodedFormat, FConfig.DecodedChannels,
      FConfig.DecodedSampleRate);
    res := TmaDecoder.InitFile(aEntry.Key, cfg, dec);
    if res <> MA_SUCCESS then
      Exit(res);

    channels := dec.Channels;
    if channels = 0 then
      Exit(MA_ERROR);

    repeat
      if total = capacity then
      begin
        if capacity = 0 then
          capacity := 65536
        else
          capacity := capacity * 2;
        grown := ma_realloc(buf, NativeUInt(capacity) * channels * SizeOf(Single),
          ma_allocation_callbacks_init);
        if grown = nil then
          Exit(MA_OUT_OF_MEMORY);
        buf := grown;
      end;
      want := capacity - total;
      res := dec.ReadPcmFrames(PByte(buf) + NativeUInt(total) * channels * SizeOf(Single),
        want, got);
      if res <> MA_SUCCESS then
        Break;
      Inc(total, got);
    until got = 0;

    if total = 0 then
      Exit(MA_AT_END);

    aEntry.Data := buf;
    aEntry.Frames := total;
    aEntry.Format := ma_format_f32;
    aEntry.Channels := channels;
    aEntry.SampleRate := dec.SampleRate;
    aEntry.PcmBytes := NativeUInt(total) * channels * SizeOf(Single);
    aEntry.State := CStateReady;
    buf := nil;   { ownership moved to the entry }
    Result := MA_SUCCESS;
  finally
    dec.Free;
    if buf <> nil then
      ma_free(buf, ma_allocation_callbacks_init);
  end;
end;

procedure TmaResourceManager.RecountTotals;
var
  i: Integer;
  e: TmaResourceEntry;
begin
  FTotalPcmFrames := 0;
  FTotalBytes := 0;
  for i := 0 to FEntries.Count - 1 do
  begin
    e := TmaResourceEntry(FEntries[i]);
    if e.State = CStateReady then
    begin
      Inc(FTotalPcmFrames, e.Frames);
      if e.EncodedOnly then
        Inc(FTotalBytes, e.EncodedBytes)
      else
        Inc(FTotalBytes, e.PcmBytes);
    end;
  end;
end;

procedure TmaResourceManager.EnforceCacheLimit;
var
  i: Integer;
  e, best: TmaResourceEntry;
begin
  if FConfig.MaxCachedEntries <= 0 then
    Exit;
  while FEntries.Count > FConfig.MaxCachedEntries do
  begin
    best := nil;
    for i := 0 to FEntries.Count - 1 do
    begin
      e := TmaResourceEntry(FEntries[i]);
      if (e.RefCount = 0) and (e.State = CStateReady) then
        if (best = nil) or (e.LastUse < best.LastUse) then
          best := e;
    end;
    if best = nil then
      Exit;   { everything is in use, keep the cache over its limit }
    RemoveEntry(best);
  end;
end;

function TmaResourceManager.Load (const aFileName: string): ma_result;
var
  key: string;
  e: TmaResourceEntry;
  state, owner: Integer;
begin
  if not FileExists(aFileName) then
    Exit(MA_DOES_NOT_EXIST);
  key := LowerCase(ExpandFileName(aFileName));

  FLock.Enter;
  try
    e := FindEntry(key);
    owner := 0;
    if e = nil then
    begin
      e := GetOrCreateEntry(key);
      owner := 1;
    end;
    state := e.State;
    if state = CStateReady then
      Inc(FHitCount);
  finally
    FLock.Leave;
  end;

  if state = CStateReady then
    Exit(MA_SUCCESS);

  if owner = 0 then
  begin
    { Another thread (or a previous call) is decoding it; wait for that. }
    if WaitFor(aFileName, 30000) then
      Exit(MA_SUCCESS);
    Exit(MA_ERROR);
  end;

  Result := PublishEntry(e);
end;

function TmaResourceManager.PublishEntry (aEntry: TmaResourceEntry): ma_result;
var
  res: ma_result;
begin
  FLock.Enter;
  try
    Inc(FMissCount);
  finally
    FLock.Leave;
  end;

  res := DecodeEntry(aEntry);
  if res <> MA_SUCCESS then
  begin
    FLock.Enter;
    try
      aEntry.State := CStateFailed;
    finally
      FLock.Leave;
    end;
    Exit(res);
  end;

  FLock.Enter;
  try
    aEntry.State := CStateReady;
    Inc(FTotalPcmFrames, aEntry.Frames);
    Inc(FTotalBytes, aEntry.PcmBytes);
    Inc(FTick);
    aEntry.LastUse := FTick;
    EnforceCacheLimit;
  finally
    FLock.Leave;
  end;
  Result := MA_SUCCESS;
end;

function TmaResourceManager.LoadWorker (const aKey: string): ma_result;
var
  e: TmaResourceEntry;
begin
  FLock.Enter;
  try
    e := FindEntry(aKey);
    if e = nil then
      e := GetOrCreateEntry(aKey);
    Result := e.State;
  finally
    FLock.Leave;
  end;
  if Result = CStateReady then
    Exit(MA_SUCCESS);
  Result := PublishEntry(e);
  if Assigned(FOnLoadComplete) then
    FOnLoadComplete(aKey, Result);
end;

function TmaResourceManager.LoadAsync (const aFileName: string; aPriority: Integer): ma_result;
var
  key: string;
  e: TmaResourceEntry;
  at: Integer;
begin
  if not FileExists(aFileName) then
    Exit(MA_DOES_NOT_EXIST);
  key := LowerCase(ExpandFileName(aFileName));

  FLock.Enter;
  try
    e := FindEntry(key);
    if e = nil then
      e := GetOrCreateEntry(key);
    if e.State = CStateReady then
      Exit(MA_SUCCESS);
    EnsureWorker;
    { Higher priorities run first; equal ones keep their arrival order. }
    at := 0;
    while (at < Length(FRequestPriorities)) and
          (FRequestPriorities[at] >= aPriority) do
      Inc(at);
    FRequests.Insert(at, key);
    Insert(aPriority, FRequestPriorities, at);
  finally
    FLock.Leave;
  end;
  FSignal.SetEvent;
  Result := MA_SUCCESS;
end;

function TmaResourceManager.TakeRequest (out aPath: string): Boolean;
begin
  aPath := '';
  FLock.Enter;
  try
    if FRequests.Count = 0 then
      Exit(False);
    aPath := FRequests[0];
    FRequests.Delete(0);
    if Length(FRequestPriorities) > 0 then
      Delete(FRequestPriorities, 0, 1);
  finally
    FLock.Leave;
  end;
  Result := aPath <> '';
end;

function TmaResourceManager.TakeRequestAndLoad: Boolean;
var
  path: string;
begin
  Result := TakeRequest(path);
  if Result then
    LoadWorker(path);
end;

procedure TmaResourceManager.WaitForSignal (aMilliseconds: Integer);
begin
  FSignal.WaitFor(aMilliseconds);
end;

function TmaResourceManager.WaitFor (const aFileName: string;
  aTimeoutMs: Integer): Boolean;
var
  key: string;
  e: TmaResourceEntry;
  waited, state: Integer;
begin
  key := LowerCase(ExpandFileName(aFileName));
  waited := 0;
  repeat
    state := -1;
    FLock.Enter;
    try
      e := FindEntry(key);
      if e <> nil then
        state := e.State;
    finally
      FLock.Leave;
    end;
    if state = CStateReady then
      Exit(True);
    if state < 0 then
      Exit(False);          { never queued }
    if state = CStateFailed then
      Exit(False);
    if waited >= aTimeoutMs then
      Exit(False);
    ma_sleep_ms(2);
    Inc(waited, 2);
  until False;
end;

function TmaResourceManager.IsLoaded (const aFileName: string): Boolean;
var
  key: string;
  e: TmaResourceEntry;
begin
  key := LowerCase(ExpandFileName(aFileName));
  FLock.Enter;
  try
    e := FindEntry(key);
    Result := (e <> nil) and (e.State = CStateReady);
  finally
    FLock.Leave;
  end;
end;

function TmaResourceManager.IsPending (const aFileName: string): Boolean;
var
  key: string;
  e: TmaResourceEntry;
begin
  key := LowerCase(ExpandFileName(aFileName));
  FLock.Enter;
  try
    e := FindEntry(key);
    Result := (e <> nil) and (e.State = CStateLoading);
  finally
    FLock.Leave;
  end;
end;

function TmaResourceManager.CreateSource (const aFileName: string;
  aLooping: Boolean; out aSource: TmaDataSource): ma_result;
var
  key: string;
  e: TmaResourceEntry;
  res: ma_result;
begin
  aSource := nil;
  res := Load(aFileName);
  if res <> MA_SUCCESS then
    Exit(res);

  key := LowerCase(ExpandFileName(aFileName));
  FLock.Enter;
  try
    e := FindEntry(key);
    if (e = nil) or (e.State <> CStateReady) then
      Exit(MA_ERROR);
    Inc(e.RefCount);
    Inc(FTick);
    e.LastUse := FTick;
    aSource := TmaResourceSource.Create(Self, e, aLooping);
  finally
    FLock.Leave;
  end;
  Result := MA_SUCCESS;
end;

procedure TmaResourceManager.ReleaseEntry (aEntry: TmaResourceEntry);
begin
  FLock.Enter;
  try
    if aEntry.RefCount > 0 then
      Dec(aEntry.RefCount);
  finally
    FLock.Leave;
  end;
end;

function TmaResourceManager.Unload (const aFileName: string): Boolean;
var
  key: string;
  e: TmaResourceEntry;
begin
  key := LowerCase(ExpandFileName(aFileName));
  FLock.Enter;
  try
    e := FindEntry(key);
    if (e = nil) or (e.RefCount > 0) or (e.State = CStateLoading) then
      Exit(False);
    RemoveEntry(e);
  finally
    FLock.Leave;
  end;
  Result := True;
end;

procedure TmaResourceManager.UnloadAll;
var
  i: Integer;
begin
  FLock.Enter;
  try
    for i := FEntries.Count - 1 downto 0 do
      if TmaResourceEntry(FEntries[i]).RefCount = 0 then
        FEntries.Delete(i);
    RecountTotals;
  finally
    FLock.Leave;
  end;
end;

function TmaResourceManager.EvictUnused: Integer;
var
  i: Integer;
  e: TmaResourceEntry;
begin
  Result := 0;
  FLock.Enter;
  try
    for i := FEntries.Count - 1 downto 0 do
    begin
      e := TmaResourceEntry(FEntries[i]);
      if (e.RefCount = 0) and (e.State <> CStateLoading) then
      begin
        FEntries.Delete(i);
        e.Free;
        Inc(Result);
      end;
    end;
    RecountTotals;
  finally
    FLock.Leave;
  end;
end;

end.
