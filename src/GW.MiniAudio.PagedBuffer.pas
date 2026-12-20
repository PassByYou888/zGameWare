{ ****************************************************************************** }
{ * Z.MiniAudio.PagedBuffer                                                 * }
{ * ------------------------------------------------------------------------ * }
{ * ma_paged_audio_buffer: the append only, page chained buffer upstream     * }
{ * uses for streaming decoders (Vorbis, Opus) whose frames are produced in  * }
{ * arbitrarily sized chunks.                                                * }
{ *                                                                          * }
{ *   - TmaPagedAudioBufferData holds the pages. A dummy zero sized head     * }
{ *     page anchors the list, the tail page is the one append published     * }
{ *     last, which is what makes the lock free append possible in C.        * }
{ *   - TmaPagedAudioBuffer is a TmaDataSource that reads the chain and      * }
{ *     supports absolute seeking; the length is computed by walking the     * }
{ *     list, exactly like upstream.                                         * }
{ *                                                                          * }
{ * Pascal has no portable compare-and-swap on object pointers here, so the  * }
{ * append is serialised with a lock. The observable contract is unchanged:  * }
{ * one thread appends, one thread reads and seeks.                          * }
{ ****************************************************************************** }

unit GW.MiniAudio.PagedBuffer;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{$POINTERMATH ON}

interface

uses
  SysUtils, SyncObjs,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.DataSource;

type
  TmaPagedAudioBufferData = class;

  { One page: SizeInFrames frames of audio, the payload trailing the record. }
  TmaPagedAudioBufferPage = class
  public
    Next: TmaPagedAudioBufferPage;
    SizeInFrames: ma_uint64;
    Data: PByte;
  end;

  TmaPagedAudioBufferData = class
  private
    FFormat: ma_format;
    FChannels: ma_uint32;
    FBytesPerFrame: ma_uint32;
    FHead: TmaPagedAudioBufferPage;   { Dummy, always zero sized. }
    FTail: TmaPagedAudioBufferPage;
    FLock: SyncObjs.TCriticalSection;
    FAllocationCallbacks: ma_allocation_callbacks;
  public
    constructor Create (aFormat: ma_format; aChannels: ma_uint32;
      const aCallbacks: ma_allocation_callbacks);
    destructor Destroy; override;

    function GetHead: TmaPagedAudioBufferPage;
    function GetTail: TmaPagedAudioBufferPage;
    function GetLengthInPcmFrames: ma_uint64;

    { Allocates a page with aPageSizeInFrames frames, optionally filled from
      aInitialData, and does not attach it yet. }
    function AllocatePage (aPageSizeInFrames: ma_uint64; aInitialData: Pointer;
      out aPage: TmaPagedAudioBufferPage): ma_result;
    function FreePage (aPage: TmaPagedAudioBufferPage): ma_result;
    { Publishes a filled page; it becomes visible to readers afterwards. }
    function AppendPage (aPage: TmaPagedAudioBufferPage): ma_result;
    function AllocateAndAppendPage (aPageSizeInFrames: ma_uint32; aInitialData: Pointer): ma_result;

    property Format: ma_format read FFormat;
    property Channels: ma_uint32 read FChannels;
    property BytesPerFrame: ma_uint32 read FBytesPerFrame;
  end;

  ma_paged_audio_buffer_config = record
    Data: TmaPagedAudioBufferData;
  end;

  { Sequential reader with absolute seeking, exposed as a data source so it can
    be plugged into a decoder chain. }
  TmaPagedAudioBuffer = class (TmaDataSource)
  private
    FData: TmaPagedAudioBufferData;
    FCurrent: TmaPagedAudioBufferPage;
    FRelativeCursor: ma_uint64;
    FAbsoluteCursor: ma_uint64;
  public
    constructor Create (aData: TmaPagedAudioBufferData);
    destructor Destroy; override;

    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
      out aFramesRead: ma_uint64): ma_result; override;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; override;
    function GetFormat (out aFormat: ma_format; out aChannels: ma_uint32;
      out aSampleRate: ma_uint32): ma_result; override;
    function GetLengthInPcmFrames: ma_uint64; override;
    function GetCursorInPcmFrames: ma_uint64; override;

    property Data: TmaPagedAudioBufferData read FData;
    property CursorInFrames: ma_uint64 read FAbsoluteCursor;
  end;

function ma_paged_audio_buffer_config_init (aData: TmaPagedAudioBufferData): ma_paged_audio_buffer_config;

implementation

{ ---------------------------------------------------------------------- }
{ TmaPagedAudioBufferData                                                 }
{ ---------------------------------------------------------------------- }

constructor TmaPagedAudioBufferData.Create (aFormat: ma_format; aChannels: ma_uint32;
  const aCallbacks: ma_allocation_callbacks);
begin
  inherited Create;
  FFormat := aFormat;
  FChannels := aChannels;
  FBytesPerFrame := ma_get_bytes_per_frame(aFormat, aChannels);
  FAllocationCallbacks := aCallbacks;
  FHead := TmaPagedAudioBufferPage.Create;
  FHead.Next := nil;
  FHead.SizeInFrames := 0;
  FHead.Data := nil;
  FTail := FHead;
  FLock := SyncObjs.TCriticalSection.Create;
end;

destructor TmaPagedAudioBufferData.Destroy;
var
  page, next: TmaPagedAudioBufferPage;
begin
  { Every page still attached to the list is released here. }
  page := FHead.Next;
  while page <> nil do
  begin
    next := page.Next;
    page.Free;
    page := next;
  end;
  FHead.Free;
  FLock.Free;
  inherited Destroy;
end;

function TmaPagedAudioBufferData.GetHead: TmaPagedAudioBufferPage;
begin
  Result := FHead;
end;

function TmaPagedAudioBufferData.GetTail: TmaPagedAudioBufferPage;
begin
  Result := FTail;
end;

function TmaPagedAudioBufferData.GetLengthInPcmFrames: ma_uint64;
var
  page: TmaPagedAudioBufferPage;
  total: ma_uint64;
begin
  total := 0;
  page := FHead.Next;
  while page <> nil do
  begin
    total := total + page.SizeInFrames;
    page := page.Next;
  end;
  Result := total;
end;

function TmaPagedAudioBufferData.AllocatePage (aPageSizeInFrames: ma_uint64;
  aInitialData: Pointer; out aPage: TmaPagedAudioBufferPage): ma_result;
var
  allocationSize: ma_uint64;
begin
  aPage := nil;

  allocationSize := aPageSizeInFrames * FBytesPerFrame;
  if allocationSize > ma_uint64(High(NativeInt)) then
    Exit(MA_OUT_OF_MEMORY);   { Too big. }

  aPage := TmaPagedAudioBufferPage.Create;
  aPage.Next := nil;
  aPage.SizeInFrames := aPageSizeInFrames;
  if allocationSize = 0 then
    aPage.Data := nil
  else
  begin
    aPage.Data := ma_malloc(NativeUInt(allocationSize), FAllocationCallbacks);
    if aPage.Data = nil then
    begin
      FreeAndNil(aPage);
      Exit(MA_OUT_OF_MEMORY);
    end;
    if aInitialData <> nil then
      Move(PByte(aInitialData)^, aPage.Data^, NativeUInt(allocationSize))
    else
      FillChar(aPage.Data^, NativeUInt(allocationSize), 0);
  end;

  Result := MA_SUCCESS;
end;

function TmaPagedAudioBufferData.FreePage (aPage: TmaPagedAudioBufferPage): ma_result;
begin
  if aPage = nil then
    Exit(MA_INVALID_ARGS);
  { The page must not be attached to the list. }
  if aPage.Data <> nil then
    ma_free(aPage.Data, FAllocationCallbacks);
  aPage.Free;
  Result := MA_SUCCESS;
end;

function TmaPagedAudioBufferData.AppendPage (aPage: TmaPagedAudioBufferPage): ma_result;
begin
  if aPage = nil then
    Exit(MA_INVALID_ARGS);

  FLock.Enter;
  try
    { Publish the tail first, then link, so a reader that follows Next from the
      old tail never sees a half attached page. }
    FTail.Next := aPage;
    FTail := aPage;
  finally
    FLock.Leave;
  end;

  Result := MA_SUCCESS;
end;

function TmaPagedAudioBufferData.AllocateAndAppendPage (aPageSizeInFrames: ma_uint32;
  aInitialData: Pointer): ma_result;
var
  page: TmaPagedAudioBufferPage;
  res: ma_result;
begin
  res := AllocatePage(aPageSizeInFrames, aInitialData, page);
  if res <> MA_SUCCESS then
    Exit(res);
  Result := AppendPage(page);
end;

{ ---------------------------------------------------------------------- }
{ TmaPagedAudioBuffer                                                     }
{ ---------------------------------------------------------------------- }

function ma_paged_audio_buffer_config_init (aData: TmaPagedAudioBufferData): ma_paged_audio_buffer_config;
begin
  Result.Data := aData;
end;

constructor TmaPagedAudioBuffer.Create (aData: TmaPagedAudioBufferData);
begin
  inherited Create;
  if aData = nil then
    raise EArgumentException.Create('TmaPagedAudioBuffer: data is required');
  FData := aData;
  FCurrent := aData.GetHead;
  FRelativeCursor := 0;
  FAbsoluteCursor := 0;
end;

destructor TmaPagedAudioBuffer.Destroy;
begin
  { The pages belong to the data object, which is released separately. }
  inherited Destroy;
end;

function TmaPagedAudioBuffer.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
var
  res: ma_result;
  totalRead: ma_uint64;
  remainingInPage, remainingToRead, thisIteration: ma_uint64;
  nextPage: TmaPagedAudioBufferPage;
begin
  res := MA_SUCCESS;
  totalRead := 0;

  if aDst = nil then
  begin
    aFramesRead := 0;
    Exit(MA_INVALID_ARGS);
  end;

  while totalRead < aFrameCount do
  begin
    { FCurrent always points at a page; the head page is the empty sentinel. }
    remainingInPage := FCurrent.SizeInFrames - FRelativeCursor;
    remainingToRead := aFrameCount - totalRead;

    if remainingInPage < remainingToRead then
      thisIteration := remainingInPage
    else
      thisIteration := remainingToRead;

    if thisIteration > 0 then
    begin
      Move(PByte(FCurrent.Data)[FRelativeCursor * FData.BytesPerFrame],
        PByte(aDst)[totalRead * FData.BytesPerFrame],
        NativeUInt(thisIteration) * FData.BytesPerFrame);
      totalRead := totalRead + thisIteration;
      FAbsoluteCursor := FAbsoluteCursor + thisIteration;
      FRelativeCursor := FRelativeCursor + thisIteration;
    end;

    if FRelativeCursor = FCurrent.SizeInFrames then
    begin
      nextPage := FCurrent.Next;
      if nextPage = nil then
      begin
        { Nothing left to read: report the end but keep what was copied. }
        res := MA_AT_END;
        Break;
      end;
      FCurrent := nextPage;
      FRelativeCursor := 0;
    end
    else
      Break;   { The page still has audio; the request is satisfied. }
  end;

  aFramesRead := totalRead;
  Result := res;
end;

function TmaPagedAudioBuffer.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
var
  page: TmaPagedAudioBufferPage;
  runningCursor, pageBeg, pageEnd: ma_uint64;
begin
  if aFrameIndex = FAbsoluteCursor then
    Exit(MA_SUCCESS);

  if aFrameIndex < FAbsoluteCursor then
  begin
    { Seeking backwards restarts from the head and walks forward below. }
    FCurrent := FData.GetHead;
    FAbsoluteCursor := 0;
    FRelativeCursor := 0;
  end;

  if aFrameIndex > FAbsoluteCursor then
  begin
    runningCursor := 0;
    page := FData.GetHead.Next;
    while page <> nil do
    begin
      pageBeg := runningCursor;
      pageEnd := pageBeg + page.SizeInFrames;
      if aFrameIndex >= pageBeg then
      begin
        { Seeking to the very end of the last page is allowed. }
        if (aFrameIndex < pageEnd) or
           ((aFrameIndex = pageEnd) and (page = FData.GetTail)) then
        begin
          FCurrent := page;
          FAbsoluteCursor := aFrameIndex;
          FRelativeCursor := aFrameIndex - pageBeg;
          Exit(MA_SUCCESS);
        end;
      end;
      runningCursor := pageEnd;
      page := page.Next;
    end;

    { Too far: leave the cursor untouched, like upstream. }
    Exit(MA_BAD_SEEK);
  end;

  Result := MA_SUCCESS;
end;

function TmaPagedAudioBuffer.GetFormat (out aFormat: ma_format;
  out aChannels: ma_uint32; out aSampleRate: ma_uint32): ma_result;
begin
  aFormat := FData.Format;
  aChannels := FData.Channels;
  { A paged buffer carries no sample rate notion, exactly like upstream. }
  aSampleRate := 0;
  Result := MA_SUCCESS;
end;

function TmaPagedAudioBuffer.GetLengthInPcmFrames: ma_uint64;
begin
  Result := FData.GetLengthInPcmFrames;
end;

function TmaPagedAudioBuffer.GetCursorInPcmFrames: ma_uint64;
begin
  Result := FAbsoluteCursor;
end;

end.
