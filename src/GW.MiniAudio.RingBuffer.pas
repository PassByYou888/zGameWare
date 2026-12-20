{ ****************************************************************************** }
{ * Z.MiniAudio.RingBuffer                                                  * }
{ * ------------------------------------------------------------------------ * }
{ * A single producer / single consumer PCM ring buffer, the Pascal port of     * }
{ * miniaudio's ma_pcm_rb. The buffer is used between the audio backend       * }
{ * thread and the device worker thread.                                      * }
{ *                                                                          * }
{ * Concurrency contract                                                     * }
{ *   - Exactly one thread may call Write() and exactly one thread may call   * }
{ *     Read() at a time; they may be different threads.                      * }
{ *   - Reads and writes of whole blocks are serialised with a lock. The lock }
{ *     is held for a memcpy only, which keeps jitter far below one period.   * }
{ *     (A lock-free implementation is possible but needs 64-bit atomics on    * }
{ *     every target; correctness first, see the roadmap in README.md.)       * }
{ ****************************************************************************** }

unit GW.MiniAudio.RingBuffer;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{$POINTERMATH ON}

interface

uses
  SysUtils, SyncObjs,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils;

type
  TmaPcmRingBuffer = class
  private
    FFormat: ma_format;
    FChannels: ma_uint32;
    FBytesPerFrame: ma_uint32;
    FCapacityFrames: ma_uint32;
    FBuffer: PByte;
    FReadPos: ma_uint32;   { in frames }
    FWritePos: ma_uint32;  { in frames }
    FLock: SyncObjs.TCriticalSection;
    FAllocationCallbacks: ma_allocation_callbacks;
    function GetAvailableRead: ma_uint32;
    function GetAvailableWrite: ma_uint32;
    { Caller must hold FLock. }
    function GetAvailableReadUnlocked: ma_uint32;
  public
    constructor Create (aFormat: ma_format; aChannels: ma_uint32; aCapacityFrames: ma_uint32;
      const aCallbacks: ma_allocation_callbacks);
    destructor Destroy; override;

    { Copies up to aFrameCount frames; aFramesWritten receives the real count. }
    function Write (const aSrc: Pointer; aFrameCount: ma_uint32; out aFramesWritten: ma_uint32): ma_result;
    function Read (aDst: Pointer; aFrameCount: ma_uint32; out aFramesRead: ma_uint32): ma_result;
    { Reads without consuming; used by backends that need to look ahead. }
    function Peek (aDst: Pointer; aFrameCount: ma_uint32; out aFramesRead: ma_uint32): ma_result;

    procedure Clear;
    { ma_pcm_rb_seek_write: advances the write cursor without touching memory,
      clamped to the free space. Used to pre-fill a ring before it is read. }
    procedure SeekWrite (aFrameCount: ma_uint32);
    function IsEmpty: Boolean;
    function IsFull: Boolean;
    { Returns MA_SUCCESS when the requested frame count could be read. }
    function AssertCanRead (aFrameCount: ma_uint32): Boolean;

    property Format: ma_format read FFormat;
    property Channels: ma_uint32 read FChannels;
    property CapacityInFrames: ma_uint32 read FCapacityFrames;
    property AvailableRead: ma_uint32 read GetAvailableRead;
    property AvailableWrite: ma_uint32 read GetAvailableWrite;
    property BytesPerFrame: ma_uint32 read FBytesPerFrame;
  end;

  { ma_duplex_rb: the capture side of a duplex device, sized for the worst case
    between the application and the internal capture rate. Upstream stores the
    ma_pcm_rb inline and simply forwards; here the buffer is owned, and the
    write cursor is advanced by two internal periods so a desynchronised
    capture stream has some slack before it runs dry. }
  TmaDuplexRingBuffer = class
  private
    FRB: TmaPcmRingBuffer;
  public
    constructor Create (aFormat: ma_format; aChannels, aSampleRate,
      aInternalSampleRate, aInternalPeriodSizeInFrames: ma_uint32;
      const aCallbacks: ma_allocation_callbacks);
    destructor Destroy; override;

    { The underlying buffer: Write() from the capture callback, Read() from the
      consumer, both with the usual single producer / single consumer rule. }
    property RB: TmaPcmRingBuffer read FRB;
    function GetCapacity: ma_uint32;
    property CapacityInFrames: ma_uint32 read GetCapacity;
  end;

implementation

constructor TmaPcmRingBuffer.Create (aFormat: ma_format; aChannels: ma_uint32;
  aCapacityFrames: ma_uint32; const aCallbacks: ma_allocation_callbacks);
begin
  inherited Create;
  FFormat := aFormat;
  FChannels := aChannels;
  FBytesPerFrame := ma_get_bytes_per_frame(aFormat, aChannels);
  FCapacityFrames := aCapacityFrames;
  if FCapacityFrames = 0 then
    FCapacityFrames := 1;
  FAllocationCallbacks := aCallbacks;
  FBuffer := ma_malloc(NativeUInt(FCapacityFrames) * FBytesPerFrame, FAllocationCallbacks);
  if FBuffer = nil then
    raise EOutOfMemory.Create('TmaPcmRingBuffer: allocation failed');
  FillChar(FBuffer^, NativeUInt(FCapacityFrames) * FBytesPerFrame, 0);
  FReadPos := 0;
  FWritePos := 0;
  FLock := SyncObjs.TCriticalSection.Create;
end;

destructor TmaPcmRingBuffer.Destroy;
begin
  ma_free(FBuffer, FAllocationCallbacks);
  FBuffer := nil;
  FLock.Free;
  inherited Destroy;
end;

function TmaPcmRingBuffer.GetAvailableRead: ma_uint32;
begin
  FLock.Enter;
  try
    Result := GetAvailableReadUnlocked;
  finally
    FLock.Leave;
  end;
end;

function TmaPcmRingBuffer.GetAvailableReadUnlocked: ma_uint32;
begin
  if FWritePos >= FReadPos then
    Result := FWritePos - FReadPos
  else
    Result := FCapacityFrames - (FReadPos - FWritePos);
end;

function TmaPcmRingBuffer.GetAvailableWrite: ma_uint32;
begin
  FLock.Enter;
  try
    { One slot is always kept free so read == write unambiguously means empty. }
    Result := (FCapacityFrames - 1) - GetAvailableReadUnlocked;
  finally
    FLock.Leave;
  end;
end;

function TmaPcmRingBuffer.Write (const aSrc: Pointer; aFrameCount: ma_uint32; out aFramesWritten: ma_uint32): ma_result;
var
  toWrite, firstPart, secondPart: ma_uint32;
  src: PByte;
begin
  aFramesWritten := 0;
  if (aSrc = nil) or (aFrameCount = 0) then
    Exit(MA_INVALID_ARGS);

  FLock.Enter;
  try
    toWrite := (FCapacityFrames - 1) - GetAvailableReadUnlocked;
    if aFrameCount < toWrite then
      toWrite := aFrameCount;
    if toWrite = 0 then
      Exit(MA_NO_SPACE);

    src := PByte(aSrc);
    firstPart := FCapacityFrames - FWritePos;
    if firstPart > toWrite then
      firstPart := toWrite;
    Move(src^, (FBuffer + NativeUInt(FWritePos) * FBytesPerFrame)^, NativeUInt(firstPart) * FBytesPerFrame);
    secondPart := toWrite - firstPart;
    if secondPart > 0 then
      Move((src + NativeUInt(firstPart) * FBytesPerFrame)^, FBuffer^, NativeUInt(secondPart) * FBytesPerFrame);

    FWritePos := (FWritePos + toWrite) mod FCapacityFrames;
    aFramesWritten := toWrite;
  finally
    FLock.Leave;
  end;
  Result := MA_SUCCESS;
end;

function TmaPcmRingBuffer.Read (aDst: Pointer; aFrameCount: ma_uint32; out aFramesRead: ma_uint32): ma_result;
var
  toRead, firstPart, secondPart: ma_uint32;
  dst: PByte;
begin
  aFramesRead := 0;
  if (aDst = nil) or (aFrameCount = 0) then
    Exit(MA_INVALID_ARGS);

  FLock.Enter;
  try
    toRead := GetAvailableReadUnlocked;
    if aFrameCount < toRead then
      toRead := aFrameCount;
    if toRead = 0 then
      Exit(MA_AT_END);

    dst := PByte(aDst);
    firstPart := FCapacityFrames - FReadPos;
    if firstPart > toRead then
      firstPart := toRead;
    Move((FBuffer + NativeUInt(FReadPos) * FBytesPerFrame)^, dst^, NativeUInt(firstPart) * FBytesPerFrame);
    secondPart := toRead - firstPart;
    if secondPart > 0 then
      Move(FBuffer^, (dst + NativeUInt(firstPart) * FBytesPerFrame)^, NativeUInt(secondPart) * FBytesPerFrame);

    FReadPos := (FReadPos + toRead) mod FCapacityFrames;
    aFramesRead := toRead;
  finally
    FLock.Leave;
  end;
  Result := MA_SUCCESS;
end;

function TmaPcmRingBuffer.Peek (aDst: Pointer; aFrameCount: ma_uint32; out aFramesRead: ma_uint32): ma_result;
var
  toRead, firstPart, secondPart: ma_uint32;
  dst: PByte;
begin
  aFramesRead := 0;
  if (aDst = nil) or (aFrameCount = 0) then
    Exit(MA_INVALID_ARGS);

  FLock.Enter;
  try
    toRead := GetAvailableReadUnlocked;
    if aFrameCount < toRead then
      toRead := aFrameCount;
    if toRead = 0 then
      Exit(MA_AT_END);

    dst := PByte(aDst);
    firstPart := FCapacityFrames - FReadPos;
    if firstPart > toRead then
      firstPart := toRead;
    Move((FBuffer + NativeUInt(FReadPos) * FBytesPerFrame)^, dst^, NativeUInt(firstPart) * FBytesPerFrame);
    secondPart := toRead - firstPart;
    if secondPart > 0 then
      Move(FBuffer^, (dst + NativeUInt(firstPart) * FBytesPerFrame)^, NativeUInt(secondPart) * FBytesPerFrame);

    aFramesRead := toRead;
  finally
    FLock.Leave;
  end;
  Result := MA_SUCCESS;
end;

procedure TmaPcmRingBuffer.Clear;
begin
  FLock.Enter;
  try
    FReadPos := 0;
    FWritePos := 0;
    FillChar(FBuffer^, NativeUInt(FCapacityFrames) * FBytesPerFrame, 0);
  finally
    FLock.Leave;
  end;
end;

function TmaPcmRingBuffer.IsEmpty: Boolean;
begin
  FLock.Enter;
  try
    Result := FReadPos = FWritePos;
  finally
    FLock.Leave;
  end;
end;

function TmaPcmRingBuffer.IsFull: Boolean;
begin
  FLock.Enter;
  try
    Result := GetAvailableReadUnlocked = FCapacityFrames - 1;
  finally
    FLock.Leave;
  end;
end;

function TmaPcmRingBuffer.AssertCanRead (aFrameCount: ma_uint32): Boolean;
begin
  FLock.Enter;
  try
    Result := GetAvailableReadUnlocked >= aFrameCount;
  finally
    FLock.Leave;
  end;
end;

procedure TmaPcmRingBuffer.SeekWrite (aFrameCount: ma_uint32);
var
  freeFrames, n: ma_uint32;
begin
  FLock.Enter;
  try
    { One slot is always kept free so a full ring is distinguishable from an
      empty one, exactly like ma_rb. }
    freeFrames := (FCapacityFrames - 1) - GetAvailableReadUnlocked;
    n := aFrameCount;
    if n > freeFrames then
      n := freeFrames;
    FWritePos := (FWritePos + n) mod FCapacityFrames;
  finally
    FLock.Leave;
  end;
end;

{ ---------------------------------------------------------------------- }
{ Duplex ring buffer                                                       }
{ ---------------------------------------------------------------------- }

constructor TmaDuplexRingBuffer.Create (aFormat: ma_format; aChannels,
  aSampleRate, aInternalSampleRate, aInternalPeriodSizeInFrames: ma_uint32;
  const aCallbacks: ma_allocation_callbacks);
var
  sizeInFrames, warmUpFrames: ma_uint32;
begin
  inherited Create;

  { Size for five internal periods at the application rate, then leave two
    internal periods of slack in front of the write cursor. }
  sizeInFrames := ma_uint32(ma_calculate_frame_count_after_resampling(
    aSampleRate, aInternalSampleRate, ma_uint64(aInternalPeriodSizeInFrames) * 5));
  if sizeInFrames = 0 then
    raise EArgumentException.Create('TmaDuplexRingBuffer: invalid arguments');

  FRB := TmaPcmRingBuffer.Create(aFormat, aChannels, sizeInFrames, aCallbacks);

  warmUpFrames := ma_uint32(ma_calculate_frame_count_after_resampling(
    aSampleRate, aInternalSampleRate, ma_uint64(aInternalPeriodSizeInFrames) * 2));
  FRB.SeekWrite(warmUpFrames);
end;

destructor TmaDuplexRingBuffer.Destroy;
begin
  FreeAndNil(FRB);
  inherited Destroy;
end;

function TmaDuplexRingBuffer.GetCapacity: ma_uint32;
begin
  Result := FRB.CapacityInFrames;
end;

end.
