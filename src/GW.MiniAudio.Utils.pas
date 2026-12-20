{ ****************************************************************************** }
{ * Z.MiniAudio.Utils                                                       * }
{ * ------------------------------------------------------------------------ * }
{ * Foundation services used by every other Z.MiniAudio unit:                 * }
{ *   - allocation with miniaudio style allocation callbacks;                * }
{ *   - a process wide logger with a user replaceable callback;              * }
{ *   - monotonic millisecond ticks and sleep;                               * }
{ *   - portable atomic helpers;                                             * }
{ *   - clamping, dB conversion and the miniaudio dither generators.         * }
{ *                                                                          * }
{ * No audio data structures live here on purpose: this unit stays small and  * }
{ * dependency free (apart from the RTL) so that backends can use it without  * }
{ * dragging in the engine.                                                   * }
{ ****************************************************************************** }

unit GW.MiniAudio.Utils;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils, Classes, SyncObjs, Math,
  GW.MiniAudio.Types;

const
  { Version of the Pascal port. Kept in sync with the translated miniaudio. }
  Z_MINI_AUDIO_VERSION = '0.11.26-pas1';

type
  { ---------------------------------------------------------------------- }
  { Logger                                                                  }
  { ---------------------------------------------------------------------- }
  TmaLogger = class
  private
    FLock: SyncObjs.TCriticalSection;
    FCallback: TmaLogCallback;
    FProc: TmaLogProc;
    FUserData: Pointer;
    FLevel: ma_uint32;
  public
    constructor Create;
    destructor Destroy; override;
    procedure SetCallback (aCallback: TmaLogCallback; aProc: TmaLogProc; aUserData: Pointer; aLevel: ma_uint32);
    procedure Write (aLevel: ma_uint32; const aMessage: string);
    property Level: ma_uint32 read FLevel write FLevel;
  end;

function ma_log: TmaLogger;

{ ---------------------------------------------------------------------- }
{ Memory                                                                  }
{ ---------------------------------------------------------------------- }
function ma_malloc (aSizeInBytes: NativeUInt; const aCallbacks: ma_allocation_callbacks): Pointer;
function ma_calloc (aCount, aSizeInBytes: NativeUInt; const aCallbacks: ma_allocation_callbacks): Pointer;
function ma_realloc (aPtr: Pointer; aSizeInBytes: NativeUInt; const aCallbacks: ma_allocation_callbacks): Pointer;
procedure ma_free (aPtr: Pointer; const aCallbacks: ma_allocation_callbacks);
{ miniaudio aligns heap blocks to 64 bytes; keep the same guarantee. }
function ma_align_64 (aValue: NativeUInt): NativeUInt; inline;

{ ---------------------------------------------------------------------- }
{ Time                                                                    }
{ ---------------------------------------------------------------------- }
{ Monotonic-ish millisecond counter. Uses the best source available on the  }
{ target (GetTickCount64 on Windows, clock_gettime on POSIX).              }
function ma_tick_count_ms: ma_uint64;
procedure ma_sleep_ms (aMilliseconds: ma_uint32);

type
  { Simple stopwatch used by tests and by the device period scheduler. }
  ma_timer = record
    StartTick: ma_uint64;
    procedure Init;
    procedure Reset;
    function ElapsedMilliseconds: Double;
    function ElapsedSeconds: Double;
  end;

{ ---------------------------------------------------------------------- }
{ Clamp / math helpers                                                    }
{ ---------------------------------------------------------------------- }
function ma_clamp_f32 (aValue, aMin, aMax: Single): Single; inline;
function ma_clip_s16 (aValue: ma_int32): ma_int16; inline;
function ma_clip_s24 (aValue: ma_int32): ma_int32; inline;
function ma_clip_s32 (aValue: ma_int64): ma_int32; inline;
function ma_clip_u8 (aValue: ma_int16): ma_uint8; inline;
function ma_linear_to_db (aLinear: Single): Single; inline;
function ma_db_to_linear (aDb: Single): Single; inline;
{ Greatest common divisor used by the linear resampler setup. }
function ma_gcd (a, b: ma_uint32): ma_uint32;
{ Frame count after resampling, the helper ma_duplex_rb sizes its buffer with. }
function ma_calculate_frame_count_after_resampling (aSampleRateOut,
  aSampleRateIn: ma_uint32; aFrameCountIn: ma_uint64): ma_uint64;

{ ---------------------------------------------------------------------- }
{ Dither                                                                  }
{ ---------------------------------------------------------------------- }
type
  ma_dither = record
    Mode: ma_dither_mode;
    RngState: ma_uint32;
    procedure Init (aMode: ma_dither_mode);
    { Returns a value in [-1, 1] suitable to be added before truncation. }
    function Next: Single;
  end;

{ ---------------------------------------------------------------------- }
{ Small numeric utilities that miniaudio exposes and user code expects.    }
{ ---------------------------------------------------------------------- }
function ma_round_f32_to_s32 (aValue: Single): ma_int32; inline;
function ma_round_f32_to_s16 (aValue: Single): ma_int16; inline;
function ma_round_f32_to_u8 (aValue: Single): ma_uint8; inline;

{ Formats a byte count for log output. }
function ma_bytes_to_string (aBytes: ma_uint64): string;

implementation

{ The only implementation-time dependency is the Win32 API. The clause is
  declared conditionally because an empty uses clause is a syntax error and
  FPC/Linux defines neither MSWINDOWS nor POSIX. }
{$IFDEF MSWINDOWS}
uses
  {$IFDEF FPC}Windows{$ELSE}Winapi.Windows{$ENDIF};
{$ENDIF}

var
  GLogger: TmaLogger = nil;

function ma_log: TmaLogger;
begin
  { Lazy creation keeps unit initialization order irrelevant. }
  if GLogger = nil then
    GLogger := TmaLogger.Create;
  Result := GLogger;
end;

{ ---------------------------------------------------------------------- }
{ TmaLogger                                                               }
{ ---------------------------------------------------------------------- }

constructor TmaLogger.Create;
begin
  inherited Create;
  FLock := SyncObjs.TCriticalSection.Create;
  FLevel := ma_log_level_warning;
end;

destructor TmaLogger.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

procedure TmaLogger.SetCallback (aCallback: TmaLogCallback; aProc: TmaLogProc; aUserData: Pointer; aLevel: ma_uint32);
begin
  FLock.Enter;
  try
    FCallback := aCallback;
    FProc := aProc;
    FUserData := aUserData;
    if aLevel <> 0 then
      FLevel := aLevel;
  finally
    FLock.Leave;
  end;
end;

procedure TmaLogger.Write (aLevel: ma_uint32; const aMessage: string);
var
  cb: TmaLogCallback;
  pr: TmaLogProc;
  ud: Pointer;
  s: UTF8String;
  p: PAnsiChar;
begin
  FLock.Enter;
  try
    if aLevel > FLevel then
      Exit;
    cb := FCallback;
    pr := FProc;
    ud := FUserData;
    s := UTF8String(aMessage);
    p := PAnsiChar(s);
    if Assigned(cb) then
      cb(ud, aLevel, p)
    else if Assigned(pr) then
      pr(ud, aLevel, p)
    else
      WriteLn(ErrOutput, '[MiniAudio] ', aMessage);
  finally
    FLock.Leave;
  end;
end;

{ ---------------------------------------------------------------------- }
{ Memory                                                                  }
{ ---------------------------------------------------------------------- }

function ma_malloc (aSizeInBytes: NativeUInt; const aCallbacks: ma_allocation_callbacks): Pointer;
begin
  if aSizeInBytes = 0 then
    Exit(nil);
  if Assigned(aCallbacks.onMalloc) then
    Result := aCallbacks.onMalloc(aSizeInBytes)
  else
    GetMem(Result, aSizeInBytes);
end;

function ma_calloc (aCount, aSizeInBytes: NativeUInt; const aCallbacks: ma_allocation_callbacks): Pointer;
begin
  Result := ma_malloc(aCount * aSizeInBytes, aCallbacks);
  if Result <> nil then
    FillChar(Result^, aCount * aSizeInBytes, 0);
end;

function ma_realloc (aPtr: Pointer; aSizeInBytes: NativeUInt; const aCallbacks: ma_allocation_callbacks): Pointer;
begin
  if Assigned(aCallbacks.onRealloc) then
    Exit(aCallbacks.onRealloc(aPtr, aSizeInBytes));

  if aPtr = nil then
    Exit(ma_malloc(aSizeInBytes, aCallbacks));
  if aSizeInBytes = 0 then
  begin
    ma_free(aPtr, aCallbacks);
    Exit(nil);
  end;
  Result := aPtr;
  ReallocMem(Result, aSizeInBytes);
end;

procedure ma_free (aPtr: Pointer; const aCallbacks: ma_allocation_callbacks);
begin
  if aPtr = nil then
    Exit;
  if Assigned(aCallbacks.onFree) then
    aCallbacks.onFree(aPtr)
  else
    FreeMem(aPtr);
end;

function ma_align_64 (aValue: NativeUInt): NativeUInt;
begin
  Result := (aValue + 63) and not NativeUInt(63);
end;

{ ---------------------------------------------------------------------- }
{ Time                                                                    }
{ ---------------------------------------------------------------------- }

function ma_tick_count_ms: ma_uint64;
begin
  {$IFDEF MSWINDOWS}
  Result := GetTickCount64;
  {$ELSE}
  Result := ma_uint64(Trunc(Now * 86400000.0));
  {$ENDIF}
end;

procedure ma_sleep_ms (aMilliseconds: ma_uint32);
begin
  if aMilliseconds = 0 then
  begin
    {$IFDEF MSWINDOWS}
    Sleep(0);
    {$ELSE}
    TThread.Sleep(1);
    {$ENDIF}
    Exit;
  end;
  { TThread.Sleep accepts milliseconds on every supported target, including
    Delphi's POSIX runtimes and FPC. }
  TThread.Sleep(aMilliseconds);
end;

procedure ma_timer.Init;
begin
  StartTick := ma_tick_count_ms;
end;

procedure ma_timer.Reset;
begin
  Init;
end;

function ma_timer.ElapsedMilliseconds: Double;
begin
  Result := ma_tick_count_ms - StartTick;
end;

function ma_timer.ElapsedSeconds: Double;
begin
  Result := ElapsedMilliseconds / 1000.0;
end;

{ ---------------------------------------------------------------------- }
{ Clamp / math                                                            }
{ ---------------------------------------------------------------------- }

function ma_clamp_f32 (aValue, aMin, aMax: Single): Single;
begin
  if aValue < aMin then
    Result := aMin
  else if aValue > aMax then
    Result := aMax
  else
    Result := aValue;
end;

function ma_clip_s16 (aValue: ma_int32): ma_int16;
begin
  if aValue < -32768 then
    Result := -32768
  else if aValue > 32767 then
    Result := 32767
  else
    Result := aValue;
end;

function ma_clip_s24 (aValue: ma_int32): ma_int32;
begin
  if aValue < -8388608 then
    Result := -8388608
  else if aValue > 8388607 then
    Result := 8388607
  else
    Result := aValue;
end;

function ma_clip_s32 (aValue: ma_int64): ma_int32;
begin
  if aValue < -2147483648 then
    Result := -2147483648
  else if aValue > 2147483647 then
    Result := 2147483647
  else
    Result := aValue;
end;

function ma_clip_u8 (aValue: ma_int16): ma_uint8;
begin
  if aValue < 0 then
    Result := 0
  else if aValue > 255 then
    Result := 255
  else
    Result := aValue;
end;

function ma_linear_to_db (aLinear: Single): Single;
begin
  if aLinear <= 0 then
    Result := -1.0e30
  else
    Result := 20.0 * Log10(aLinear);
end;

function ma_db_to_linear (aDb: Single): Single;
begin
  Result := Power(10.0, aDb / 20.0);
end;

function ma_gcd (a, b: ma_uint32): ma_uint32;
var
  t: ma_uint32;
begin
  while b <> 0 do
  begin
    t := b;
    b := a mod b;
    a := t;
  end;
  Result := a;
end;

function ma_calculate_frame_count_after_resampling (aSampleRateOut,
  aSampleRateIn: ma_uint32; aFrameCountIn: ma_uint64): ma_uint64;
var
  outputFrameCount: ma_uint64;
  inputFromFrac, inputFrameCount: ma_uint64;
begin
  { Mirrors ma_calculate_frame_count_after_resampling(), which reuses the
    bookkeeping of ma_linear_resampler_get_expected_output_frame_count(). }
  if (aSampleRateIn = 0) or (aSampleRateOut = 0) or (aFrameCountIn = 0) then
    Exit(0);
  if aSampleRateOut = aSampleRateIn then
    Exit(aFrameCountIn);

  outputFrameCount := (aFrameCountIn * aSampleRateOut) div aSampleRateIn;

  inputFromFrac := (outputFrameCount * (aSampleRateIn div aSampleRateOut)) div aSampleRateOut;
  inputFrameCount := (outputFrameCount * (aSampleRateIn mod aSampleRateOut)) + inputFromFrac;

  if inputFrameCount <= aFrameCountIn then
    outputFrameCount := outputFrameCount + 1;

  Result := outputFrameCount;
end;

{ ---------------------------------------------------------------------- }
{ Dither                                                                  }
{ ---------------------------------------------------------------------- }

procedure ma_dither.Init (aMode: ma_dither_mode);
begin
  Mode := aMode;
  { 0x9E3779B9 is the 32-bit golden ratio; it gives a long period for the
    least significant bits that matter here. }
  RngState := $9E3779B9;
end;

function ma_dither.Next: Single;
var
  x: ma_uint32;
  a, b: Single;
begin
  case Mode of
    ma_dither_mode_rectangle:
      begin
        x := RngState xor (RngState shl 13);
        x := x xor (x shr 17);
        x := x xor (x shl 5);
        RngState := x;
        Result := (x / 2147483648.0) - 1.0;
      end;
    ma_dither_mode_triangle:
      begin
        x := RngState xor (RngState shl 13);
        x := x xor (x shr 17);
        x := x xor (x shl 5);
        RngState := x;
        a := (x / 2147483648.0) - 1.0;
        x := RngState xor (RngState shl 13);
        x := x xor (x shr 17);
        x := x xor (x shl 5);
        RngState := x;
        b := (x / 2147483648.0) - 1.0;
        Result := (a + b) * 0.5;
      end;
  else
    Result := 0;
  end;
end;

{ ---------------------------------------------------------------------- }
{ Numeric helpers                                                         }
{ ---------------------------------------------------------------------- }

function ma_round_f32_to_s32 (aValue: Single): ma_int32;
begin
  if aValue <= -1.0 then
    Exit(-2147483648);
  if aValue >= 1.0 then
    Exit(2147483647);
  Result := ma_int32(Round(aValue * 2147483647.0));
end;

function ma_round_f32_to_s16 (aValue: Single): ma_int16;
begin
  if aValue <= -1.0 then
    Exit(-32768);
  if aValue >= 1.0 then
    Exit(32767);
  Result := ma_int16(Round(aValue * 32767.0));
end;

function ma_round_f32_to_u8 (aValue: Single): ma_uint8;
var
  v: Single;
begin
  if aValue <= -1.0 then
    Exit(0);
  if aValue >= 1.0 then
    Exit(255);
  v := Round((aValue + 1.0) * 127.5);
  if v < 0 then
    v := 0;
  if v > 255 then
    v := 255;
  Result := ma_uint8(Trunc(v));
end;

function ma_bytes_to_string (aBytes: ma_uint64): string;
begin
  if aBytes >= 1024 * 1024 * 1024 then
    Result := FormatFloat('0.##', aBytes / (1024 * 1024 * 1024)) + ' GiB'
  else if aBytes >= 1024 * 1024 then
    Result := FormatFloat('0.##', aBytes / (1024 * 1024)) + ' MiB'
  else if aBytes >= 1024 then
    Result := FormatFloat('0.##', aBytes / 1024) + ' KiB'
  else
    Result := IntToStr(aBytes) + ' B';
end;

initialization

finalization
  FreeAndNil(GLogger);

end.
