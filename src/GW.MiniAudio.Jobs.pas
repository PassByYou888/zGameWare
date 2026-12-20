{ ****************************************************************************** }
{ * Z.MiniAudio.Jobs                                                        * }
{ * ------------------------------------------------------------------------ * }
{ * The threading building blocks miniaudio builds its asynchronous loaders   * }
{ * on, ported to the RTL:                                                    * }
{ *   - TmaSlotAllocator: ma_slot_allocator. Bitfield based slot allocation    * }
{ *     handed out as a 64 bit value, so a job can carry its slot.             * }
{ *   - TmaFence: ma_fence. A counter you acquire before starting a batch of   * }
{ *     asynchronous work and release when each item finishes; Wait() blocks   * }
{ *     until every item has released.                                        * }
{ *   - TmaAsyncNotificationPoll / TmaAsyncNotificationEvent: the two          * }
{ *     completion notification shapes of ma_async_notification.              * }
{ *   - TmaJobQueue / TmaJobThread: a capacity limited, thread safe FIFO of    * }
{ *     jobs plus the worker that pops and runs them (ma_job_queue and         * }
{ *     ma_device_job_thread). Jobs are Pascal objects here instead of the     * }
{ *     tagged union of ma_job, which keeps the queue type safe; the ordering  * }
{ *     and blocking behaviour is the same.                                   * }
{ ****************************************************************************** }

unit GW.MiniAudio.Jobs;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, SyncObjs,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils;

const
  { Returned by TmaSlotAllocator.Alloc when no slot is free. }
  MA_SLOT_ALLOCATOR_INVALID_SLOT = ma_uint64($FFFFFFFFFFFFFFFF);

type
  { ---------------------------------------------------------------------- }
  { Slot allocator                                                          }
  { ---------------------------------------------------------------------- }
  ma_slot_allocator_config = record
    Capacity: ma_uint32;
  end;

  TmaSlotAllocator = class
  private
    FCapacity: ma_uint32;
    FGroups: array of ma_uint32;   { one bitfield per 32 slots, 1 = in use }
    FLock: TCriticalSection;
    FCount: ma_uint32;
  public
    constructor Create (const aConfig: ma_slot_allocator_config);
    destructor Destroy; override;
    { aSlot receives the slot index, or MA_SLOT_ALLOCATOR_INVALID_SLOT. }
    function Alloc (out aSlot: ma_uint64): ma_result;
    function Release (aSlot: ma_uint64): ma_result;
    property Capacity: ma_uint32 read FCapacity;
    property Count: ma_uint32 read FCount;
  end;

  { ---------------------------------------------------------------------- }
  { Fence                                                                   }
  { ---------------------------------------------------------------------- }
  TmaFence = class
  private
    FLock: TCriticalSection;
    FEvent: TEvent;
    FCounter: ma_uint32;
  public
    constructor Create;
    destructor Destroy; override;
    function Acquire: ma_result;                        { counter + 1 }
    function Release: ma_result;                        { counter - 1, signals at 0 }
    function Wait (aTimeoutMs: ma_uint32 = $FFFFFFFF): ma_result;
    property Counter: ma_uint32 read FCounter;
  end;

  { ---------------------------------------------------------------------- }
  { Async notifications                                                     }
  { ---------------------------------------------------------------------- }
  TmaAsyncNotificationPoll = class
  private
    FSignalled: Boolean;
  public
    procedure Init;
    procedure Signal;
    function IsSignalled: Boolean;
  end;

  TmaAsyncNotificationEvent = class
  private
    FEvent: TEvent;
  public
    constructor Create;
    destructor Destroy; override;
    procedure Signal;
    function Wait (aTimeoutMs: ma_uint32 = $FFFFFFFF): ma_result;
    procedure Reset;
  end;

  { Counting semaphore for the job queue. The RTL class differs between the
    compilers we target, so the port carries its own (same semantics as
    ma_semaphore). }
  TmaSemaphore = class
  private
    FLock: TCriticalSection;
    FEvent: TEvent;
    FCount: Integer;
  public
    constructor Create (aInitialCount: Integer);
    destructor Destroy; override;
    procedure Release (aCount: Integer = 1);
    function WaitFor (aTimeoutMs: ma_uint32): TWaitResult;
  end;
  { ---------------------------------------------------------------------- }
  { Jobs                                                                    }
  { ---------------------------------------------------------------------- }
  TmaJob = class;

  { A job body. Returning anything but MA_SUCCESS is recorded by the queue. }
  TmaJobProc = function (aJob: TmaJob): ma_result of object;

  TmaJob = class
  public
    Code: ma_uint32;          { caller defined job type }
    Order: ma_uint32;         { execution order hint, kept for parity }
    Slot: ma_uint64;          { slot allocated by the queue while queued }
    UserData: Pointer;
    Proc: TmaJobProc;
    constructor Create (aCode: ma_uint32; aProc: TmaJobProc; aUserData: Pointer = nil);
    function Process: ma_result;
  end;

  TmaJobQueue = class
  private
    FCapacity: ma_uint32;
    FLock: TCriticalSection;
    FSema: TmaSemaphore;
    FJobs: array of TmaJob;   { ring of capacity entries, nil = empty }
    FHead: ma_uint32;
    FTail: ma_uint32;
    FCount: ma_uint32;
    FSlots: TmaSlotAllocator;
    FShutdown: Boolean;
  public
    constructor Create (aCapacity: ma_uint32);
    destructor Destroy; override;
    { Takes ownership of aJob; the queue frees it after processing. }
    function Post (aJob: TmaJob): ma_result;
    { Pops one job, blocking up to aTimeoutMs. Returns nil on timeout/shutdown. }
    function Next (aTimeoutMs: ma_uint32; out aJob: TmaJob): ma_result;
    { Signals every waiter to stop; Next() then returns MA_CANCELLED. }
    procedure Quit;
    property Capacity: ma_uint32 read FCapacity;
    property Count: ma_uint32 read FCount;
  end;

  { Pops jobs from a queue and runs them until the queue is asked to quit. }
  TmaJobThread = class (TThread)
  private
    FQueue: TmaJobQueue;
    FProcessed: ma_uint64;
    FLastResult: ma_result;
  protected
    procedure Execute; override;
  public
    constructor Create (aQueue: TmaJobQueue);
    property Processed: ma_uint64 read FProcessed;
    property LastResult: ma_result read FLastResult;
  end;

function ma_slot_allocator_config_init (aCapacity: ma_uint32): ma_slot_allocator_config;

implementation

function ma_slot_allocator_config_init (aCapacity: ma_uint32): ma_slot_allocator_config;
begin
  Result.Capacity := aCapacity;
end;

{ ---------------------------------------------------------------------- }
{ Slot allocator                                                          }
{ ---------------------------------------------------------------------- }

constructor TmaSlotAllocator.Create (const aConfig: ma_slot_allocator_config);
var
  groupCount: ma_uint32;
begin
  inherited Create;
  if aConfig.Capacity = 0 then
    raise EArgumentException.Create('TmaSlotAllocator: capacity must be > 0');
  FCapacity := aConfig.Capacity;
  groupCount := (aConfig.Capacity + 31) div 32;
  SetLength(FGroups, groupCount);
  FLock := TCriticalSection.Create;
end;

destructor TmaSlotAllocator.Destroy;
begin
  FLock.Free;
  inherited;
end;

function TmaSlotAllocator.Alloc (out aSlot: ma_uint64): ma_result;
var
  g, bit: ma_uint32;
  mask: ma_uint32;
  index: ma_uint32;
begin
  aSlot := MA_SLOT_ALLOCATOR_INVALID_SLOT;
  FLock.Enter;
  try
    for g := 0 to Length(FGroups) - 1 do
    begin
      if FGroups[g] <> ma_uint32($FFFFFFFF) then
      begin
        for bit := 0 to 31 do
        begin
          index := g * 32 + bit;
          if index >= FCapacity then
            Break;
          mask := ma_uint32(1) shl bit;
          if (FGroups[g] and mask) = 0 then
          begin
            FGroups[g] := FGroups[g] or mask;
            Inc(FCount);
            aSlot := index;
            Exit(MA_SUCCESS);
          end;
        end;
      end;
    end;
  finally
    FLock.Leave;
  end;
  Result := MA_OUT_OF_MEMORY;
end;

function TmaSlotAllocator.Release (aSlot: ma_uint64): ma_result;
var
  g, bit: ma_uint32;
  mask: ma_uint32;
begin
  if aSlot >= FCapacity then
    Exit(MA_INVALID_ARGS);
  g := ma_uint32(aSlot) div 32;
  bit := ma_uint32(aSlot) mod 32;
  mask := ma_uint32(1) shl bit;
  FLock.Enter;
  try
    if (FGroups[g] and mask) = 0 then
      Exit(MA_INVALID_ARGS);
    FGroups[g] := FGroups[g] and not mask;
    if FCount > 0 then
      Dec(FCount);
    Result := MA_SUCCESS;
  finally
    FLock.Leave;
  end;
end;

{ ---------------------------------------------------------------------- }
{ Fence                                                                   }
{ ---------------------------------------------------------------------- }

constructor TmaFence.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FEvent := TEvent.Create(nil, True, False, '');
  FCounter := 0;
end;

destructor TmaFence.Destroy;
begin
  FEvent.Free;
  FLock.Free;
  inherited;
end;

function TmaFence.Acquire: ma_result;
begin
  FLock.Enter;
  try
    if FCounter = High(ma_uint32) then
      Exit(MA_INVALID_OPERATION);
    Inc(FCounter);
    FEvent.ResetEvent;
    Result := MA_SUCCESS;
  finally
    FLock.Leave;
  end;
end;

function TmaFence.Release: ma_result;
begin
  FLock.Enter;
  try
    if FCounter = 0 then
      Exit(MA_INVALID_OPERATION);
    Dec(FCounter);
    if FCounter = 0 then
      FEvent.SetEvent;
    Result := MA_SUCCESS;
  finally
    FLock.Leave;
  end;
end;

function TmaFence.Wait (aTimeoutMs: ma_uint32): ma_result;
begin
  FLock.Enter;
  try
    if FCounter = 0 then
      Exit(MA_SUCCESS);
  finally
    FLock.Leave;
  end;
  if aTimeoutMs = High(ma_uint32) then
  begin
    FEvent.WaitFor(INFINITE);
    Result := MA_SUCCESS;
  end
  else if FEvent.WaitFor(aTimeoutMs) = wrSignaled then
    Result := MA_SUCCESS
  else
    Result := MA_TIMEOUT;
end;

{ ---------------------------------------------------------------------- }
{ Async notifications                                                     }
{ ---------------------------------------------------------------------- }

procedure TmaAsyncNotificationPoll.Init;
begin
  FSignalled := False;
end;

procedure TmaAsyncNotificationPoll.Signal;
begin
  FSignalled := True;
end;

function TmaAsyncNotificationPoll.IsSignalled: Boolean;
begin
  Result := FSignalled;
end;

constructor TmaAsyncNotificationEvent.Create;
begin
  inherited Create;
  FEvent := TEvent.Create(nil, True, False, '');
end;

destructor TmaAsyncNotificationEvent.Destroy;
begin
  FEvent.Free;
  inherited;
end;

procedure TmaAsyncNotificationEvent.Signal;
begin
  FEvent.SetEvent;
end;

function TmaAsyncNotificationEvent.Wait (aTimeoutMs: ma_uint32): ma_result;
begin
  if aTimeoutMs = High(ma_uint32) then
  begin
    FEvent.WaitFor(INFINITE);
    Result := MA_SUCCESS;
  end
  else if FEvent.WaitFor(aTimeoutMs) = wrSignaled then
    Result := MA_SUCCESS
  else
    Result := MA_TIMEOUT;
end;

procedure TmaAsyncNotificationEvent.Reset;
begin
  FEvent.ResetEvent;
end;

{ ---------------------------------------------------------------------- }
{ Jobs                                                                    }
{ ---------------------------------------------------------------------- }

{ ---------------------------------------------------------------------- }
{ Semaphore                                                               }
{ ---------------------------------------------------------------------- }

constructor TmaSemaphore.Create (aInitialCount: Integer);
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FEvent := TEvent.Create(nil, True, aInitialCount > 0, '');
  FCount := aInitialCount;
end;

destructor TmaSemaphore.Destroy;
begin
  FEvent.Free;
  FLock.Free;
  inherited;
end;

procedure TmaSemaphore.Release (aCount: Integer);
begin
  if aCount <= 0 then
    Exit;
  FLock.Enter;
  try
    Inc(FCount, aCount);
    FEvent.SetEvent;
  finally
    FLock.Leave;
  end;
end;

function TmaSemaphore.WaitFor (aTimeoutMs: ma_uint32): TWaitResult;
var
  deadline: ma_uint64;
  remaining: ma_uint32;
  waitRes: TWaitResult;
begin
  if aTimeoutMs = High(ma_uint32) then
    deadline := High(ma_uint64)
  else
    deadline := ma_tick_count_ms + aTimeoutMs;

  repeat
    FLock.Enter;
    try
      if FCount > 0 then
      begin
        Dec(FCount);
        if FCount = 0 then
          FEvent.ResetEvent;
        Exit(wrSignaled);
      end;
      FEvent.ResetEvent;
    finally
      FLock.Leave;
    end;

    if deadline = High(ma_uint64) then
      remaining := High(ma_uint32)
    else
    begin
      if ma_tick_count_ms >= deadline then
        Exit(wrTimeout);
      remaining := ma_uint32(deadline - ma_tick_count_ms);
    end;

    if remaining = High(ma_uint32) then
      waitRes := FEvent.WaitFor(INFINITE)
    else
      waitRes := FEvent.WaitFor(remaining);
    if waitRes = wrTimeout then
      Exit(wrTimeout);
  until False;
end;
constructor TmaJob.Create (aCode: ma_uint32; aProc: TmaJobProc; aUserData: Pointer);
begin
  inherited Create;
  Code := aCode;
  Proc := aProc;
  UserData := aUserData;
  Slot := MA_SLOT_ALLOCATOR_INVALID_SLOT;
end;

function TmaJob.Process: ma_result;
begin
  if not Assigned(Proc) then
    Exit(MA_INVALID_ARGS);
  Result := Proc(Self);
end;

constructor TmaJobQueue.Create (aCapacity: ma_uint32);
begin
  inherited Create;
  if aCapacity = 0 then
    raise EArgumentException.Create('TmaJobQueue: capacity must be > 0');
  FCapacity := aCapacity;
  SetLength(FJobs, aCapacity);
  FLock := TCriticalSection.Create;
  FSema := TmaSemaphore.Create(0);
  FSlots := TmaSlotAllocator.Create(ma_slot_allocator_config_init(aCapacity));
end;

destructor TmaJobQueue.Destroy;
var
  i: ma_uint32;
  job: TmaJob;
begin
  Quit;
  for i := 0 to FCapacity - 1 do
  begin
    job := FJobs[i];
    if job <> nil then
    begin
      FJobs[i] := nil;
      job.Free;
    end;
  end;
  FSlots.Free;
  FSema.Free;
  FLock.Free;
  inherited;
end;

function TmaJobQueue.Post (aJob: TmaJob): ma_result;
var
  slot: ma_uint64;
begin
  if aJob = nil then
    Exit(MA_INVALID_ARGS);

  FLock.Enter;
  try
    if FShutdown then
      Result := MA_CANCELLED
    else if FCount >= FCapacity then
      Result := MA_OUT_OF_MEMORY
    else if FSlots.Alloc(slot) <> MA_SUCCESS then
      Result := MA_OUT_OF_MEMORY
    else
    begin
      aJob.Slot := slot;
      FJobs[FTail] := aJob;
      FTail := (FTail + 1) mod FCapacity;
      Inc(FCount);
      Result := MA_SUCCESS;
    end;
  finally
    FLock.Leave;
  end;

  if Result = MA_SUCCESS then
    FSema.Release(1)
  else
    aJob.Free;   { the queue owns posted jobs, including rejected ones }
end;
function TmaJobQueue.Next (aTimeoutMs: ma_uint32; out aJob: TmaJob): ma_result;
var
  waitRes: TWaitResult;
begin
  aJob := nil;
  if aTimeoutMs = High(ma_uint32) then
    waitRes := FSema.WaitFor(INFINITE)
  else
    waitRes := FSema.WaitFor(aTimeoutMs);
  if waitRes <> wrSignaled then
    Exit(MA_TIMEOUT);

  FLock.Enter;
  try
    if FShutdown and (FCount = 0) then
      Exit(MA_CANCELLED);
    if FCount = 0 then
      Exit(MA_NO_DATA_AVAILABLE);
    aJob := FJobs[FHead];
    FJobs[FHead] := nil;
    FHead := (FHead + 1) mod FCapacity;
    Dec(FCount);
  finally
    FLock.Leave;
  end;
  if aJob.Slot <> MA_SLOT_ALLOCATOR_INVALID_SLOT then
  begin
    FSlots.Release(aJob.Slot);
    aJob.Slot := MA_SLOT_ALLOCATOR_INVALID_SLOT;
  end;
  Result := MA_SUCCESS;
end;

procedure TmaJobQueue.Quit;
var
  i: ma_uint32;
begin
  FLock.Enter;
  try
    FShutdown := True;
  finally
    FLock.Leave;
  end;
  FSema.Release(FCapacity);
end;

constructor TmaJobThread.Create (aQueue: TmaJobQueue);
begin
  { Fields are assigned before the inherited constructor starts the thread:
    Delphi 13 refuses Start on a thread that was created suspended. }
  FQueue := aQueue;
  FProcessed := 0;
  FLastResult := MA_SUCCESS;
  inherited Create(False);
  FreeOnTerminate := False;
end;

procedure TmaJobThread.Execute;
var
  job: TmaJob;
  res: ma_result;
begin
  while not Terminated do
  begin
    res := FQueue.Next($FFFFFFFF, job);
    if (res <> MA_SUCCESS) or (job = nil) then
    begin
      if res = MA_CANCELLED then
        Break;
      Continue;
    end;
    try
      FLastResult := job.Process;
      Inc(FProcessed);
    finally
      job.Free;
    end;
  end;
end;

end.
