{ ****************************************************************************** }
{ * Z.MiniAudio.DataSource                                                  * }
{ * ------------------------------------------------------------------------ * }
{ * Pull-model audio data sources. A data source produces interleaved PCM     * }
{ * frames on demand; decoders, generators and the future mixing engine all   * }
{ * implement this interface.                                                 * }
{ *                                                                          * }
{ * TmaAudioBuffer is the in-memory implementation (miniaudio's ma_audio_     * }
{ * buffer) and doubles as the simplest building block for tests.             * }
{ ****************************************************************************** }

unit GW.MiniAudio.DataSource;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils;

type
  TmaDataSource = class
  public
    { Reads aFrameCount frames into aDst. aFramesRead may be smaller at the
      end of the stream. Returns MA_AT_END when nothing more is available. }
    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result; virtual; abstract;

    { Random access. Sources that cannot seek return MA_NOT_IMPLEMENTED. }
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; virtual;

    function GetFormat (out aFormat: ma_format; out aChannels: ma_uint32; out aSampleRate: ma_uint32): ma_result; virtual; abstract;
    function GetLengthInPcmFrames: ma_uint64; virtual;
    function GetCursorInPcmFrames: ma_uint64; virtual; abstract;

    { True when a read would immediately return MA_AT_END. }
    function IsAtEnd: Boolean; virtual;
    function IsLooping: Boolean; virtual;
    procedure SetLooping (aValue: Boolean); virtual;
  end;

  { ---------------------------------------------------------------------- }
  { In-memory buffer                                                        }
  { ---------------------------------------------------------------------- }
  TmaAudioBuffer = class (TmaDataSource)
  private
    FFormat: ma_format;
    FChannels: ma_uint32;
    FSampleRate: ma_uint32;
    FData: Pointer;
    FFrameCount: ma_uint64;
    FCursor: ma_uint64;
    FLooping: Boolean;
    FAllocationCallbacks: ma_allocation_callbacks;
    FOwnsData: Boolean;
  public
    { aData is copied unless aTakeOwnership is true, in which case the buffer
      is released with ma_free() on destruction. }
    constructor Create (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
      aData: Pointer; aFrameCount: ma_uint64; aLooping: Boolean;
      const aCallbacks: ma_allocation_callbacks; aTakeOwnership: Boolean = False);
    destructor Destroy; override;

    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result; override;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; override;
    function GetFormat (out aFormat: ma_format; out aChannels: ma_uint32; out aSampleRate: ma_uint32): ma_result; override;
    function GetLengthInPcmFrames: ma_uint64; override;
    function GetCursorInPcmFrames: ma_uint64; override;
    function IsAtEnd: Boolean; override;
    function IsLooping: Boolean; override;
    procedure SetLooping (aValue: Boolean); override;

    property Data: Pointer read FData;
    property FrameCount: ma_uint64 read FFrameCount;
  end;

implementation

{ ---------------------------------------------------------------------- }
{ TmaDataSource defaults                                                  }
{ ---------------------------------------------------------------------- }

function TmaDataSource.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  Result := MA_NOT_IMPLEMENTED;
end;

function TmaDataSource.GetLengthInPcmFrames: ma_uint64;
begin
  Result := 0;   { Unknown length. }
end;

function TmaDataSource.IsAtEnd: Boolean;
begin
  Result := False;
end;

function TmaDataSource.IsLooping: Boolean;
begin
  Result := False;
end;

procedure TmaDataSource.SetLooping (aValue: Boolean);
begin
  { Ignored by default. }
end;

{ ---------------------------------------------------------------------- }
{ TmaAudioBuffer                                                          }
{ ---------------------------------------------------------------------- }

constructor TmaAudioBuffer.Create (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aData: Pointer; aFrameCount: ma_uint64; aLooping: Boolean;
  const aCallbacks: ma_allocation_callbacks; aTakeOwnership: Boolean);
var
  sizeInBytes: NativeUInt;
begin
  inherited Create;
  FFormat := aFormat;
  FChannels := aChannels;
  FSampleRate := aSampleRate;
  FFrameCount := aFrameCount;
  FCursor := 0;
  FLooping := aLooping;
  FAllocationCallbacks := aCallbacks;
  FOwnsData := aTakeOwnership;

  sizeInBytes := NativeUInt(aFrameCount) * ma_get_bytes_per_frame(aFormat, aChannels);
  if aTakeOwnership then
    FData := aData
  else
  begin
    FData := ma_malloc(sizeInBytes, aCallbacks);
    if (FData = nil) and (sizeInBytes > 0) then
      raise EOutOfMemory.Create('TmaAudioBuffer: allocation failed');
    if sizeInBytes > 0 then
      Move(aData^, FData^, sizeInBytes);
  end;
end;

destructor TmaAudioBuffer.Destroy;
begin
  { FData is either an owned pointer or a copy made by this class; both are
    released through the same allocator. }
  if FData <> nil then
  begin
    ma_free(FData, FAllocationCallbacks);
    FData := nil;
  end;
  inherited Destroy;
end;

function TmaAudioBuffer.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result;
var
  bpf: ma_uint32;
  remaining, toCopy: ma_uint64;
begin
  aFramesRead := 0;
  if (aDst = nil) or (aFrameCount = 0) then
    Exit(MA_INVALID_ARGS);
  if (FData = nil) or (FFrameCount = 0) then
    Exit(MA_AT_END);

  bpf := ma_get_bytes_per_frame(FFormat, FChannels);
  remaining := FFrameCount - FCursor;
  if remaining = 0 then
  begin
    if not FLooping then
      Exit(MA_AT_END);
    FCursor := 0;
    remaining := FFrameCount;
  end;

  toCopy := aFrameCount;
  if toCopy > remaining then
    toCopy := remaining;
  Move((PByte(FData) + NativeUInt(FCursor) * bpf)^, aDst^, NativeUInt(toCopy) * bpf);
  FCursor := FCursor + toCopy;
  if (FCursor >= FFrameCount) and FLooping then
    FCursor := FCursor mod FFrameCount;
  aFramesRead := toCopy;
  if (FCursor >= FFrameCount) and (not FLooping) then
    Result := MA_SUCCESS
  else
    Result := MA_SUCCESS;
end;

function TmaAudioBuffer.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  if aFrameIndex > FFrameCount then
    Exit(MA_INVALID_ARGS);
  FCursor := aFrameIndex;
  Result := MA_SUCCESS;
end;

function TmaAudioBuffer.GetFormat (out aFormat: ma_format; out aChannels: ma_uint32; out aSampleRate: ma_uint32): ma_result;
begin
  aFormat := FFormat;
  aChannels := FChannels;
  aSampleRate := FSampleRate;
  Result := MA_SUCCESS;
end;

function TmaAudioBuffer.GetLengthInPcmFrames: ma_uint64;
begin
  Result := FFrameCount;
end;

function TmaAudioBuffer.GetCursorInPcmFrames: ma_uint64;
begin
  Result := FCursor;
end;

function TmaAudioBuffer.IsAtEnd: Boolean;
begin
  Result := (not FLooping) and (FCursor >= FFrameCount);
end;

function TmaAudioBuffer.IsLooping: Boolean;
begin
  Result := FLooping;
end;

procedure TmaAudioBuffer.SetLooping (aValue: Boolean);
begin
  FLooping := aValue;
end;

end.
