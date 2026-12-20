unit _952_MiniAudioPlayer_Frm;

{ ****************************************************************************
  Lesson 2 - play a real file.
  Ported from S:\MiniAudio_Demo\_952_MiniAudioPlayer (Delphi 13, VCL) to
  Lazarus 4.8 / FPC 3.2.2, LCL.  The subject, the controls, the click path and
  the wording are unchanged; only the toolkit moved.

  What it is for
    Play a WAV / FLAC / MP3 through a decoder you drive yourself, seek
    anywhere while it plays, loop it, change the volume, drop a file on the
    window.

  Click path
    Play -> drag the round dot on the strip -> tick Loop -> drop an MP3 on the
    window (or press Open file...).

  What this shows about the library
    TmaDecoder  turns compressed or PCM bytes into f32 frames, and can seek
    TmaDevice   calls back at the hardware rate; the callback pulls frames
    That is what ma_engine does internally, only here you can see it.

  Files, all of them next to the exe:
    <exe>_demo_arpeggio.wav   startup file (auto loaded)
    <exe>_demo_chirp.mp3      try Open file... on this one
    <exe>_demo_tone.flac      and on this one
    <exe>_run.log             written when the window closes
    <exe>_screen.png          a picture of the window
  Nothing outside that folder is ever read or written.

  Port notes
    1  Winapi drag and drop (DragAcceptFiles plus a WM_DROPFILES message
       method) has no LCL counterpart: the widgetset owns the window
       procedure, so a message method would never be called.  LCL's own route
       is the published TForm.AllowDropFiles plus OnDropFiles, which arrives
       with the file list already parsed - see FormDropFiles.
    2  System.Diagnostics.TStopwatch became Z.Core.GetTimeTick (monotonic
       milliseconds), the primitive the port rules ask for.
    3  The screenshot helper moved to the shared unit _950_Kit; the Delphi
       PrintWindow/BitBlt pair produced black or fully transparent PNGs.
    4  System.Math.Max became Math.Max, and TCriticalSection is written with
       the SyncObjs qualifier because LCLType declares a PtrUInt alias of the
       same name (see Q:\Porting_KB\15_miniaudio_port.md, trap 1).
    5  Page height grew from 730 to 760 client pixels.  LCL's TGroupBox spends
       36 px on frame and title (VCL spends 24), so the three side groups each
       need 12 to 22 px more to keep their last child inside the frame.  Group
       boxes, children, captions and anchors are otherwise at the Delphi
       coordinates; only the boxes grew, nothing was re-arranged.
  **************************************************************************** }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types, SyncObjs,
  Controls, Forms, Graphics, StdCtrls, ExtCtrls, ComCtrls, Dialogs, LCLType,
  Z.Core,
  GW.MiniAudio.Types, GW.MiniAudio.Device, GW.MiniAudio.Utils, GW.MiniAudio.Decoder,
  _950_Kit;

const
  SCOPE_MAX = 1024;
  SEEK_BAND = 34;           { height of the painted seek strip at the bottom }

type
  T_952_MiniAudioPlayer_Form = class(TForm)
    HeaderPanel: TPanel;
    TitleLabel: TLabel;
    SubTitleLabel: TLabel;
    UsageLabel: TLabel;
    InfoLabel: TLabel;
    SidePanel: TPanel;
    FileGroup: TGroupBox;
    OpenButton: TButton;
    NameLabel: TLabel;
    FormatLabel: TLabel;
    TransportGroup: TGroupBox;
    PlayButton: TButton;
    StopButton: TButton;
    LoopCheck: TCheckBox;
    VolumeGroup: TGroupBox;
    VolLabel: TLabel;
    VolTrack: TTrackBar;
    HintLabel: TLabel;
    StagePanel: TPanel;
    TimeLabel: TLabel;
    ScopeBox: TPaintBox;
    InfoBar: TStatusBar;
    UITimer: TTimer;
    procedure FormCreate (Sender: TObject);
    procedure FormDestroy (Sender: TObject);
    procedure FormClose (Sender: TObject; var CloseAction: TCloseAction);
    procedure OpenButtonClick (Sender: TObject);
    procedure PlayButtonClick (Sender: TObject);
    procedure StopButtonClick (Sender: TObject);
    procedure LoopCheckClick (Sender: TObject);
    procedure VolTrackChange (Sender: TObject);
    procedure UITimerTimer (Sender: TObject);
    procedure ScopeBoxPaint (Sender: TObject);
    procedure ScopeBoxMouseDown (Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure ScopeBoxMouseMove (Sender: TObject; Shift: TShiftState; X, Y: Integer);
    procedure ScopeBoxMouseUp (Sender: TObject; Button: TMouseButton;
      Shift: TShiftState; X, Y: Integer);
    procedure FormDropFiles (Sender: TObject; const aFileNames: array of string);
  private
    FCtx: TmaContext;
    FDev: TmaDevice;
    FDec: TmaDecoder;
    FPath: string;
    FTotal: ma_uint64;
    FPos: Int64;
    FVolume: Single;
    FPaused: Boolean;
    FLoop: Boolean;
    FEnded: Boolean;
    FSeeking: Boolean;
    FSeekPos: Integer;          { 0 .. 1000, the position drawn on the strip }
    FCallbacks: Integer;
    FShortReads: Integer;
    FLock: SyncObjs.TCriticalSection;
    FScope: array [0 .. SCOPE_MAX - 1] of Single;
    FScopeCount: Integer;
    FLog: TStringList;
    FLogPath: string;
    FShotPath: string;
    procedure AudioCallback (aUserData: Pointer; aOutput, aInput: Pointer;
      aFrameCount: ma_uint32);
    procedure OpenFile (const aPath: string);
    function StartPlayback: Boolean;
    procedure StopPlayback;
    procedure SeekToRatio (aRatio: Single);
    procedure UpdateTime;
    procedure Log (const aText: string);
    procedure SaveSession (aShot: Boolean);
    { Opens every bundled sample in turn and checks the decoder accepted it.
      Same code path as the Open button and the drop handler. }
    function ProbeFormats: Boolean;
    { Walks the documented click path through the very handlers the mouse
      calls: Play, Pause, Resume, Loop, a drag on the seek strip, Stop. }
    function ClickPathTest: Boolean;
  public
    { Automation entry point: load, play for a moment, seek, write the log and
      the picture, then leave.  Used by the build check, no mouse involved. }
    function RunSmoke: Integer;
  end;

{ Not spelled _952_MiniAudioPlayer_Form: FPC puts the unit name into the unit's
  own scope, so a global variable named like the unit is a duplicate identifier.
  Delphi allows it, FPC does not (Q:\Porting_KB\15_miniaudio_port.md). }
var
  MiniAudioPlayerForm: T_952_MiniAudioPlayer_Form;

implementation

{$R *.lfm}

const
  COL_ACCENT = $00BE6E00;
  COL_TEXT   = $00202020;
  COL_MUTED  = $00808080;
  COL_GRID   = $00E6E6E6;
  COL_RAIL   = $00EDEDED;

{ The miniaudio helpers hand back PAnsiChar descriptions.  Building a string
  from a PAnsiChar must go through AnsiString first: in objfpc mode 'string'
  is AnsiString anyway, but the explicit step keeps the cast legal on a
  compiler configured for 16 bit string, and survives a nil result. }
function Txt (aText: PAnsiChar): string;
begin
  if aText = nil then
    Result := ''
  else
    Result := string (AnsiString (aText));
end;

{ Two digit seconds field.  Delphi's Format('%.2d') pads with a zero, which is
  a precision flag on an integer; spelling it out keeps the output identical
  without depending on how a given RTL reads that flag. }
function Two (aValue: Integer): string;
begin
  Result := IntToStr (aValue);
  if Length (Result) < 2 then
    Result := '0' + Result;
end;

function Fmt (aFrames: Int64; aRate: Cardinal): string;
var
  ms: Int64;
begin
  if (aRate = 0) or (aFrames < 0) then
    Exit ('0:00');
  ms := aFrames * 1000 div Int64 (aRate);
  Result := IntToStr (ms div 60000) + ':' + Two ((ms div 1000) mod 60);
end;

{ ------------------------------------------------------------------- life -- }

procedure T_952_MiniAudioPlayer_Form.FormCreate (Sender: TObject);
begin
  FLock := SyncObjs.TCriticalSection.Create;
  FLog := TStringList.Create;
  FLogPath := ExeSideFile ('_run.log');
  FShotPath := ExeSideFile ('_screen.png');
  FVolume := VolTrack.Position / 100;

  InfoBar.SimpleText := 'open a file to begin';
  Log ('form created, volume = ' + IntToStr (VolTrack.Position) + ' %');

  { AllowDropFiles is set in the .lfm, next to OnDropFiles; logging it proves
    the property reached the widgetset, because the drop handler itself cannot
    be triggered without a mouse. }
  Log ('drop target enabled = ' + BoolToStr (AllowDropFiles, True));

  { First run experience: the bundled sample is right there, so Play works
    before the user has touched anything. }
  if FileExists (ExeSideFile ('_demo_arpeggio.wav')) then
    OpenFile (ExeSideFile ('_demo_arpeggio.wav'));
end;

procedure T_952_MiniAudioPlayer_Form.FormDestroy (Sender: TObject);
begin
  StopPlayback;
  if FCtx <> nil then
    ma_context_uninit (FCtx);
  FDec.Free;
  FLock.Free;
  FLog.Free;
end;

procedure T_952_MiniAudioPlayer_Form.FormClose (Sender: TObject;
  var CloseAction: TCloseAction);
begin
  { The parameter is spelled CloseAction, not Action: Forms.TControl already
    has an Action property, and a shadowing local makes the body ambiguous. }
  Log ('window closing, position = ' + IntToStr (FPos) + ', callbacks = ' + IntToStr (FCallbacks));
  SaveSession (True);
end;

procedure T_952_MiniAudioPlayer_Form.Log (const aText: string);
begin
  if FLog = nil then
    Exit;
  FLog.Add (FormatDateTime ('yyyy-mm-dd hh:nn:ss', Now) + '  ' + aText);
end;

procedure T_952_MiniAudioPlayer_Form.SaveSession (aShot: Boolean);
begin
  if aShot then
    try
      { _950_Kit: paints through the LCL canvas and refuses a flat result, so a
        failed capture cannot masquerade as evidence. }
      if not GrabWindowPng (Self, FShotPath) then
        Log ('screenshot failed: ' + FShotPath);
    except
      on E: Exception do
        Log ('screenshot raised: ' + E.ClassName + ': ' + E.Message);
    end;
  if FLog <> nil then
    try
      FLog.SaveToFile (FLogPath);
    except
      { a full or locked disk must not turn a close into a crash }
    end;
end;

{ The lesson claims that WAV, FLAC and MP3 all go through the same decoder, so
  the smoke run proves it instead of asserting it. }
function T_952_MiniAudioPlayer_Form.ProbeFormats: Boolean;
const
  SAMPLES: array [0 .. 2] of string =
    ('_demo_arpeggio.wav', '_demo_chirp.mp3', '_demo_tone.flac');
var
  i: Integer;
begin
  Result := True;
  for i := Low (SAMPLES) to High (SAMPLES) do
  begin
    OpenFile (ExeSideFile (SAMPLES[i]));
    if (FDec = nil) or (FTotal = 0) then
    begin
      Log ('format probe FAILED: ' + SAMPLES[i]);
      Result := False;
    end
    else
      Log (Format ('format probe ok: %s rate=%d ch=%d frames=%d len=%s',
        [SAMPLES[i], FDec.SampleRate, FDec.Channels, Int64 (FTotal),
         Fmt (Int64 (FTotal), FDec.SampleRate)]));
  end;
end;

{ Every control a visitor is invited to press, pressed in the documented order,
  with the state each press is supposed to leave behind written to the log. }
function T_952_MiniAudioPlayer_Form.ClickPathTest: Boolean;
var
  x, quarter: Int64;
  seekOk: Boolean;
begin
  Result := False;

  { 1  Open (the startup sample is already the same file; this proves the
       routine the button and the drop handler share.) }
  OpenFile (ExeSideFile ('_demo_arpeggio.wav'));
  if FDec = nil then
  begin
    Log ('clicks: open failed');
    Exit;
  end;

  { 2  Play }
  PlayButtonClick (nil);
  if FDev = nil then
  begin
    Log ('clicks: play did not open the device');
    Exit;
  end;
  Log ('clicks: play -> device open, caption = ' + PlayButton.Caption);

  { 3  Pause, then 4  Resume: the same button, two states. }
  Sleep (200);
  Application.ProcessMessages;
  PlayButtonClick (nil);
  Log ('clicks: pause -> paused=' + BoolToStr (FPaused, True) +
    ', caption=' + PlayButton.Caption);
  PlayButtonClick (nil);
  Log ('clicks: resume -> paused=' + BoolToStr (FPaused, True) +
    ', caption=' + PlayButton.Caption);

  { 5  Loop tick.  Assigning Checked is enough: unlike VCL, the LCL check box
       fires OnClick from the setter, so calling the handler again would only
       log the same state twice. }
  LoopCheck.Checked := True;
  Log ('clicks: loop -> ' + BoolToStr (FLoop, True));

  { 6  Volume slider }
  VolTrack.Position := 40;
  VolTrackChange (nil);
  Log (Format ('clicks: volume -> %.2f, label=%s', [FVolume, VolLabel.Caption]));

  { 7  A drag on the seek strip, a quarter of the way in.  The strip starts
       16 px from each side, so the middle of its left half is at 25 %. }
  x := 16 + (ScopeBox.ClientWidth - 32) div 4;
  ScopeBoxMouseDown (ScopeBox, mbLeft, [], x, ScopeBox.ClientHeight - 18);
  ScopeBoxMouseUp (ScopeBox, mbLeft, [], x, ScopeBox.ClientHeight - 18);
  quarter := Int64 (FTotal) div 4;
  seekOk := Abs (FPos - quarter) < 4000;
  Log (Format ('clicks: drag to %d px -> position=%d expected=%d ok=%s',
    [x, FPos, quarter, BoolToStr (seekOk, True)]));

  { 8  Stop: device closed, playhead back to the start. }
  StopButtonClick (nil);
  Log ('clicks: stop -> device open=' + BoolToStr (FDev <> nil, True) +
    ', position=' + IntToStr (FPos) + ', caption=' + PlayButton.Caption);

  { Leave the window as the design intends: sample loaded, volume at 80 %,
    playhead at the start.  The setter below fires OnClick on the LCL, which is
    what clears FLoop; the Log line in that handler records the state change. }
  VolTrack.Position := 80;
  VolTrackChange (nil);
  LoopCheck.Checked := False;
  UpdateTime;

  Result := seekOk and (FDev = nil) and (FPos = 0) and
    (Abs (FVolume - 0.8) < 0.001);
end;

{ ------------------------------------------------------------------ files -- }

procedure T_952_MiniAudioPlayer_Form.OpenFile (const aPath: string);
var
  cfg: ma_decoder_config;
  res: ma_result;
  dec: TmaDecoder;
begin
  StopPlayback;
  FDec.Free;
  FDec := nil;
  FTotal := 0;
  FPos := 0;
  FEnded := False;
  FSeekPos := 0;

  if not FileExists (aPath) then
  begin
    NameLabel.Caption := 'no such file';
    FormatLabel.Caption := ExtractFileName (aPath);
    Log ('missing file: ' + ExtractFileName (aPath));
    Exit;
  end;

  { Format, channels and rate left at 0: the decoder keeps the file's own
    layout and converts only what the device later asks for. }
  cfg := ma_decoder_config_init (ma_format_f32, 0, 0);
  dec := nil;
  res := TmaDecoder.InitFile (aPath, cfg, dec);
  if dec = nil then
  begin
    NameLabel.Caption := 'cannot open ' + ExtractFileName (aPath);
    FormatLabel.Caption := Txt (ma_result_description (res));
    Log ('decoder failed: ' + Txt (ma_result_description (res)) + ' on ' +
      ExtractFileName (aPath));
    Exit;
  end;

  FDec := dec;
  FPath := aPath;
  FTotal := dec.GetLengthInPcmFrames;

  NameLabel.Caption := ExtractFileName (aPath);
  FormatLabel.Caption := Format ('%s  |  %d Hz  %d ch  %s  |  %s',
    [ExtractFileExt (aPath), dec.SampleRate, dec.Channels,
     Txt (ma_get_format_name (dec.Format)), Fmt (Int64 (FTotal), dec.SampleRate)]);
  Caption := 'Lesson 2 - ' + ExtractFileName (aPath);
  InfoLabel.Caption := Format ('%d Hz  %d ch  %d frames',
    [dec.SampleRate, dec.Channels, FTotal]);
  InfoBar.SimpleText := Format ('loaded %s (%s)', [ExtractFileName (aPath),
    Txt (ma_get_format_name (dec.Format))]);
  Log (Format ('loaded %s: rate=%d channels=%d frames=%d format=%s',
    [ExtractFileName (aPath), dec.SampleRate, dec.Channels, FTotal,
     Txt (ma_get_format_name (dec.Format))]));
  UpdateTime;
end;

function T_952_MiniAudioPlayer_Form.StartPlayback: Boolean;
var
  ccfg: ma_context_config;
  dcfg: ma_device_config;
  res: ma_result;
begin
  Result := False;
  if FDec = nil then
    Exit;

  if FCtx = nil then
  begin
    ccfg := ma_context_config_init;
    res := ma_context_init (ccfg, FCtx);
    if FCtx = nil then
    begin
      InfoBar.SimpleText := 'context failed: ' + Txt (ma_result_description (res));
      Log ('ma_context_init failed: ' + Txt (ma_result_description (res)));
      Exit;
    end;
  end;

  { The device adopts the file rate, so the decoder never has to resample. }
  dcfg := ma_device_config_init (ma_device_type_playback);
  dcfg.SampleRate := FDec.SampleRate;
  dcfg.PeriodSizeInMilliseconds := 10;
  dcfg.Playback.Format := ma_format_f32;
  dcfg.Playback.Channels := FDec.Channels;
  { objfpc mode needs the '@': without it FPC reads the method as a call with
    no arguments and refuses to take its address (trap 2 of the port notes). }
  dcfg.DataCallback := @AudioCallback;

  FDev := nil;
  res := ma_device_init (FCtx, dcfg, FDev);
  if FDev = nil then
  begin
    InfoBar.SimpleText := 'device failed: ' + Txt (ma_result_description (res));
    Log ('ma_device_init failed: ' + Txt (ma_result_description (res)));
    Exit;
  end;

  res := ma_device_start (FDev);
  if res <> MA_SUCCESS then
  begin
    InfoBar.SimpleText := 'start failed: ' + Txt (ma_result_description (res));
    Log ('ma_device_start failed: ' + Txt (ma_result_description (res)));
    ma_device_uninit (FDev);
    Exit;
  end;

  FPaused := False;
  FEnded := False;
  FCallbacks := 0;
  FShortReads := 0;
  FLock.Enter;
  try
    FScopeCount := 0;
  finally
    FLock.Leave;
  end;
  PlayButton.Caption := 'Pause';
  Log (Format ('device open: rate=%d channels=%d period=%d frames',
    [FDev.SampleRate, FDev.PlaybackChannels, FDev.PeriodSizeInFrames]));
  Result := True;
end;

procedure T_952_MiniAudioPlayer_Form.StopPlayback;
var
  rate: Cardinal;
begin
  rate := 0;
  if FDec <> nil then
    rate := FDec.SampleRate;
  if FDev <> nil then
  begin
    FDev.Stop;
    ma_device_uninit (FDev);
    FDev := nil;
    Log ('device closed at ' + Fmt (FPos, rate));
  end;
  FPaused := False;
  PlayButton.Caption := 'Play';
  FLock.Enter;
  try
    FScopeCount := 0;
  finally
    FLock.Leave;
  end;
end;

{ ---------------------------------------------------------------- callback -- }

{ Runs on the device thread.  Everything it touches is either local or guarded
  by FLock; the UI only reads copies under the same lock. }
procedure T_952_MiniAudioPlayer_Form.AudioCallback (aUserData: Pointer;
  aOutput, aInput: Pointer; aFrameCount: ma_uint32);
var
  read: ma_uint64;
  bpf: Integer;
  p: PSingle;
  i, n, ch: Integer;
  src: PSingle;
begin
  if aOutput = nil then
    Exit;

  if FDec = nil then
    Exit;

  ch := Integer (FDec.Channels);
  bpf := Integer (aFrameCount) * ch;
  FillChar (aOutput^, SizeInt (bpf) * SizeOf (Single), 0);

  if FPaused or FEnded then
    Exit;

  read := 0;
  FDec.ReadPcmFrames (aOutput, aFrameCount, read);

  if read < aFrameCount then
  begin
    Inc (FShortReads);
    if FLoop then
    begin
      FDec.SeekToPcmFrame (0);
      FPos := Int64 (read);
    end
    else
    begin
      FEnded := True;
      FPos := FPos + Int64 (read);
    end;
  end
  else
    FPos := FPos + Int64 (read);

  { Volume, applied to the frames that were actually decoded. }
  p := PSingle (aOutput);
  for i := 0 to Integer (read) * ch - 1 do
  begin
    p^ := p^ * FVolume;
    Inc (p);
  end;

  Inc (FCallbacks);

  { Scope: the first channel of what really left the callback. }
  n := Integer (aFrameCount);
  if n > SCOPE_MAX then
    n := SCOPE_MAX;
  src := PSingle (aOutput);
  FLock.Enter;
  try
    for i := 0 to n - 1 do
    begin
      FScope[i] := src^;
      Inc (src, ch);
    end;
    FScopeCount := n;
  finally
    FLock.Leave;
  end;
end;

{ ------------------------------------------------------------------ events -- }

procedure T_952_MiniAudioPlayer_Form.OpenButtonClick (Sender: TObject);
var
  dlg: TOpenDialog;
begin
  dlg := TOpenDialog.Create (nil);
  try
    dlg.Filter := 'Audio files|*.wav;*.flac;*.mp3|All files|*.*';
    dlg.InitialDir := ExeFolder;          { the samples travel with the exe }
    if dlg.Execute then
      OpenFile (dlg.FileName);
  finally
    dlg.Free;
  end;
end;

procedure T_952_MiniAudioPlayer_Form.PlayButtonClick (Sender: TObject);
begin
  if FDec = nil then
  begin
    OpenButtonClick (nil);
    Exit;
  end;

  if FDev = nil then
  begin
    if FPos >= Int64 (FTotal) then
    begin
      FDec.SeekToPcmFrame (0);
      FPos := 0;
    end;
    if StartPlayback then
      InfoBar.SimpleText := 'playing';
    Exit;
  end;

  FPaused := not FPaused;
  if FPaused then
  begin
    PlayButton.Caption := 'Play';
    InfoBar.SimpleText := 'paused';
  end
  else
  begin
    PlayButton.Caption := 'Pause';
    InfoBar.SimpleText := 'playing';
  end;
end;

procedure T_952_MiniAudioPlayer_Form.StopButtonClick (Sender: TObject);
begin
  StopPlayback;
  if FDec <> nil then
  begin
    FDec.SeekToPcmFrame (0);
    FPos := 0;
  end;
  FEnded := False;
  UpdateTime;
  ScopeBox.Invalidate;
  InfoBar.SimpleText := 'stopped';
end;

procedure T_952_MiniAudioPlayer_Form.LoopCheckClick (Sender: TObject);
begin
  FLoop := LoopCheck.Checked;
  Log ('loop = ' + BoolToStr (FLoop, True));
end;

procedure T_952_MiniAudioPlayer_Form.VolTrackChange (Sender: TObject);
begin
  FVolume := VolTrack.Position / 100;
  VolLabel.Caption := Format ('%d %%', [VolTrack.Position]);
end;

procedure T_952_MiniAudioPlayer_Form.UITimerTimer (Sender: TObject);
begin
  if FDev = nil then
    Exit;
  if FEnded then
  begin
    StopPlayback;
    FEnded := False;
    InfoBar.SimpleText := 'end of file';
    ScopeBox.Invalidate;
    Exit;
  end;
  UpdateTime;
  ScopeBox.Invalidate;
  InfoBar.SimpleText := Format ('%s   %s   callbacks %d   short reads %d   volume %d %%',
    [ExtractFileName (FPath), Fmt (FPos, FDec.SampleRate), FCallbacks, FShortReads,
     VolTrack.Position]);
end;

{ The strip occupies the bottom SEEK_BAND pixels of the scope.  Clicking or
  dragging anywhere near it scrubs: x -> 0..1000 -> frame index. }
procedure T_952_MiniAudioPlayer_Form.SeekToRatio (aRatio: Single);
var
  target: ma_uint64;
begin
  if (FDec = nil) or (FTotal = 0) then
    Exit;
  if aRatio < 0 then
    aRatio := 0;
  if aRatio > 1 then
    aRatio := 1;
  FSeekPos := Round (aRatio * 1000);
  target := ma_uint64 (FTotal) * ma_uint64 (FSeekPos) div 1000;
  if FDec.SeekToPcmFrame (target) = MA_SUCCESS then
  begin
    FPos := Int64 (target);
    FEnded := False;
    UpdateTime;
    ScopeBox.Invalidate;
  end;
end;

procedure T_952_MiniAudioPlayer_Form.ScopeBoxMouseDown (Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if Button <> mbLeft then
    Exit;
  FSeeking := True;
  SeekToRatio ((X - 16) / Max (1, ScopeBox.ClientWidth - 32));
end;

procedure T_952_MiniAudioPlayer_Form.ScopeBoxMouseMove (Sender: TObject;
  Shift: TShiftState; X, Y: Integer);
begin
  if FSeeking then
    SeekToRatio ((X - 16) / Max (1, ScopeBox.ClientWidth - 32));
end;

procedure T_952_MiniAudioPlayer_Form.ScopeBoxMouseUp (Sender: TObject;
  Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  if FSeeking then
  begin
    FSeeking := False;
    SeekToRatio ((X - 16) / Max (1, ScopeBox.ClientWidth - 32));
    Log ('seek to ' + Fmt (FPos, FDec.SampleRate));
  end;
end;

procedure T_952_MiniAudioPlayer_Form.UpdateTime;
var
  pos: Int64;
begin
  if FDec = nil then
  begin
    TimeLabel.Caption := '0:00 / 0:00   -   drag the strip to seek';
    Exit;
  end;
  pos := FPos;
  if pos > Int64 (FTotal) then
    pos := Int64 (FTotal);
  if pos < 0 then
    pos := 0;
  TimeLabel.Caption := Fmt (pos, FDec.SampleRate) + ' / ' +
    Fmt (Int64 (FTotal), FDec.SampleRate);
  if FTotal > 0 then
    FSeekPos := Integer (pos * 1000 div Int64 (FTotal));
end;

{ LCL replacement for the Delphi WM_DROPFILES handler: the file list arrives
  already parsed, and only when AllowDropFiles is on (set in the .lfm). }
procedure T_952_MiniAudioPlayer_Form.FormDropFiles (Sender: TObject;
  const aFileNames: array of string);
begin
  if Length (aFileNames) = 0 then
    Exit;
  Log ('dropped ' + ExtractFileName (aFileNames[0]));
  OpenFile (aFileNames[0]);
end;

{ ------------------------------------------------------------------- paint -- }

procedure T_952_MiniAudioPlayer_Form.ScopeBoxPaint (Sender: TObject);
var
  c: TCanvas;
  r, w: TRect;
  mid, i, n, x, y, step, count: Integer;
  v: Single;
  frac: Single;
  sw, sx: Integer;
  buf: array [0 .. SCOPE_MAX - 1] of Single;
  pts: array of TPoint;
begin
  c := ScopeBox.Canvas;
  r := ScopeBox.ClientRect;
  c.Brush.Color := clWhite;
  c.FillRect (r);

  { Waveform area: everything above the seek strip. }
  w := r;
  Dec (w.Bottom, SEEK_BAND);

  c.Pen.Color := COL_GRID;
  c.Pen.Width := 1;
  c.MoveTo (w.Left, w.Top + w.Height div 2);
  c.LineTo (w.Right, w.Top + w.Height div 2);
  for i := 1 to 9 do
  begin
    x := w.Left + (w.Width * i) div 10;
    c.MoveTo (x, w.Top);
    c.LineTo (x, w.Bottom);
  end;

  { The seek strip is drawn, not dragged around by the theme: a flat rail, a
    filled part and a round thumb, so it looks grabbable before a file loads. }
  sw := r.Width - 32;
  c.Brush.Style := bsSolid;
  c.Brush.Color := COL_RAIL;
  c.Pen.Color := COL_RAIL;
  c.RoundRect (16, r.Bottom - 22, 16 + sw, r.Bottom - 14, 8, 8);

  frac := FSeekPos / 1000;
  if frac > 1 then
    frac := 1;
  if frac < 0 then
    frac := 0;
  sx := 16 + Round (sw * frac);
  if sx > 16 then
  begin
    c.Brush.Color := COL_ACCENT;
    c.Pen.Color := COL_ACCENT;
    c.RoundRect (16, r.Bottom - 22, sx, r.Bottom - 14, 8, 8);
  end;
  c.Brush.Color := COL_ACCENT;
  c.Pen.Color := clWhite;
  c.Ellipse (sx - 8, r.Bottom - 26, sx + 8, r.Bottom - 10);

  FLock.Enter;
  try
    count := FScopeCount;
    if count > SCOPE_MAX then
      count := SCOPE_MAX;
    if count > 0 then
      Move (FScope[0], buf[0], count * SizeOf (Single));
  finally
    FLock.Leave;
  end;

  if (count < 2) or (FDev = nil) then
  begin
    c.Brush.Style := bsClear;
    c.Font.Color := COL_MUTED;
    if FDec = nil then
      c.TextOut (w.Left + 16, w.Top + 12, 'open a file, then press Play')
    else
      c.TextOut (w.Left + 16, w.Top + 12, 'press Play to see the waveform');
    Exit;
  end;

  mid := w.Top + w.Height div 2;
  step := Max (1, count div Max (1, w.Width));
  SetLength (pts, 0);
  n := 0;
  while n < count do
  begin
    v := buf[n];
    if v > 1 then
      v := 1;
    if v < -1 then
      v := -1;
    x := w.Left + (w.Width * n) div count;
    y := mid - Round (v * (w.Height div 2 - 12));
    SetLength (pts, Length (pts) + 1);
    pts[High (pts)] := Point (x, y);
    Inc (n, step);
  end;

  if Length (pts) > 1 then
  begin
    c.Pen.Color := COL_ACCENT;
    c.Pen.Width := 2;
    c.Polyline (pts);
  end;
end;

{ ------------------------------------------------------------------- smoke -- }

function T_952_MiniAudioPlayer_Form.RunSmoke: Integer;
var
  t0: TTimeTick;
  startPos: Int64;
  half: Int64;
  seekOk: Boolean;
  formatsOk: Boolean;
  clicksOk: Boolean;
begin
  if SameText (ParamStr (2), 'big') then
  begin
    Width := 1200;
    Height := 860;
    Application.ProcessMessages;
    Log ('smoke: resized to ' + IntToStr (Width) + 'x' + IntToStr (Height));
  end;

  if FDec = nil then
    OpenFile (ExeSideFile ('_demo_arpeggio.wav'));

  if FDec = nil then
  begin
    Log ('smoke: no decoder, nothing to play');
    SaveSession (True);
    Exit (1);
  end;

  FDec.SeekToPcmFrame (0);
  FPos := 0;
  if not StartPlayback then
  begin
    Log ('smoke: device did not start');
    SaveSession (True);
    Exit (1);
  end;

  t0 := GetTimeTick;
  while GetTimeTick - t0 < 1500 do
  begin
    Application.ProcessMessages;
    Sleep (20);
  end;

  startPos := FPos;
  Log (Format ('smoke: position=%d total=%d callbacks=%d shortreads=%d time=%s',
    [startPos, Int64 (FTotal), FCallbacks, FShortReads, TimeLabel.Caption]));

  { Exercise exactly the path the mouse takes: ratio -> seek -> playhead. }
  SeekToRatio (0.5);
  half := Int64 (FTotal) div 2;
  seekOk := Abs (FPos - half) < 4000;
  Log (Format ('smoke: seek to 0.5 -> position=%d expected=%d ok=%s time=%s',
    [FPos, half, BoolToStr (seekOk, True), TimeLabel.Caption]));
  Sleep (60);
  Application.ProcessMessages;

  { Picture of the playing state, and the log up to this point. }
  SaveSession (True);
  StopPlayback;

  formatsOk := ProbeFormats;

  { Walk the click path through the real handlers, then flush the log again:
    SaveSession wrote it before the probes and the clicks had run. }
  clicksOk := ClickPathTest;
  SaveSession (False);

  if (startPos > 0) and (FCallbacks > 0) and seekOk and formatsOk and clicksOk then
    Result := 0
  else
    Result := 1;
end;

end.
