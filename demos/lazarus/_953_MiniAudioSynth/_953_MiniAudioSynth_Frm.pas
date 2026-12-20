unit _953_MiniAudioSynth_Frm;

{ ****************************************************************************
  Lesson 3 - synthesise it yourself.
  Ported from S:\MiniAudio_Demo\_953_MiniAudioSynth (Delphi 13, VCL) to
  Lazarus 4.8 / FPC 3.2.2, LCL.  The subject, the controls, the click path and
  the wording are unchanged; only the toolkit moved.

  What it is for
    Everything you hear is generated frame by frame in the audio callback: a
    waveform generator (sine / square / triangle / sawtooth / pulse) or a noise
    generator (white / pink / brown), plus an amplitude LFO on top.  No sample
    files, no engine, no decoder.

  Click path
    pick a Source -> drag Frequency / Amplitude / Pulse duty -> tick Tremolo ->
    click a note button (C4 D4 E4 G4 A4) -> Stop.

  What this shows about the library
    TmaWaveform   ma_waveform  - one oscillator, retunable while it runs
    TmaPulseWave  ma_pulsewave - square wave with a duty cycle
    TmaNoise      ma_noise     - white / pink / brown
    TmaDevice     the callback is a plain pull loop; scaling the buffer for a
                  tremolo is no different from writing the sine by hand

  Files, both next to the exe:
    <exe>_run.log     written when the window closes
    <exe>_screen.png  a picture of the window

  Port notes
    1  System.Diagnostics has no FPC counterpart, so timing uses Z.Core's
       GetTimeTick (monotonic milliseconds), the Z-family primitive the port
       rules ask for.
    2  Winapi.MessageBox became Application.MessageBox, exactly as in 951.
    3  The screenshot helper moved to the shared unit _950_Kit; the Delphi
       PrintWindow/BitBlt pair produced black or fully transparent PNGs under
       the LCL widgetset.
    4  TCriticalSection is written with the SyncObjs qualifier: LCLType declares
       a PtrUInt alias of the same name that would otherwise win
       (Q:\Porting_KB\15_miniaudio_port.md, trap 1).
    5  Page height grew from 760 to 844 client pixels.  LCL's TGroupBox spends
       36 px on frame plus title where VCL spends 24, so the four side groups
       each needed 4 to 22 px more to keep their last child inside the frame.
       The children are at the Delphi coordinates; only the boxes grew and the
       boxes below them moved down to keep the 8 px gaps.  The original 196 px
       Tone group was already 10 px short in VCL (duty track bottom 182 against
       a 172 px client), so the new 218 px also repairs that.
  **************************************************************************** }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types, SyncObjs,
  Controls, Forms, Graphics, StdCtrls, ExtCtrls, ComCtrls, Dialogs, LCLType,
  Z.Core,
  GW.MiniAudio.Types, GW.MiniAudio.Device, GW.MiniAudio.Utils, GW.MiniAudio.DataSource,
  GW.MiniAudio.Generation,
  _950_Kit;

const
  SAMPLE_RATE = 48000;
  CHANNELS    = 2;
  SCOPE_MAX   = 1024;

  { Source order of the combo box.  These numbers are also what TmaWaveform and
    TmaPulseWave accept as a waveform type (sine 0, square 1, triangle 2,
    sawtooth 3), which is why the first four cases can pass FSourceKind straight
    through; the noise types are offset by SRC_WHITE. }
  SRC_SINE     = 0;
  SRC_SQUARE   = 1;
  SRC_TRIANGLE = 2;
  SRC_SAWTOOTH = 3;
  SRC_PULSE    = 4;
  SRC_WHITE    = 5;
  SRC_PINK     = 6;
  SRC_BROWN    = 7;

  NOTE_COUNT = 5;

type
  T_953_MiniAudioSynth_Frm = class(TForm)
    HeaderPanel: TPanel;
    TitleLabel: TLabel;
    SubTitleLabel: TLabel;
    UsageLabel: TLabel;
    InfoLabel: TLabel;
    SidePanel: TPanel;
    SourceGroup: TGroupBox;
    SourceCombo: TComboBox;
    ToneGroup: TGroupBox;
    FreqLabel: TLabel;
    FreqTrack: TTrackBar;
    AmpLabel: TLabel;
    AmpTrack: TTrackBar;
    DutyLabel: TLabel;
    DutyTrack: TTrackBar;
    NotesGroup: TGroupBox;
    NoteC4: TButton;
    NoteD4: TButton;
    NoteE4: TButton;
    NoteG4: TButton;
    NoteA4: TButton;
    LfoGroup: TGroupBox;
    LfoCheck: TCheckBox;
    LfoRateLabel: TLabel;
    LfoRateTrack: TTrackBar;
    LfoDepthLabel: TLabel;
    LfoDepthTrack: TTrackBar;
    PlayButton: TButton;
    StopButton: TButton;
    StagePanel: TPanel;
    ScopeCaption: TLabel;
    ScopeBox: TPaintBox;
    InfoBar: TStatusBar;
    UITimer: TTimer;
    procedure FormCreate (Sender: TObject);
    procedure FormDestroy (Sender: TObject);
    procedure FormClose (Sender: TObject; var CloseAction: TCloseAction);
    procedure SourceComboChange (Sender: TObject);
    procedure FreqTrackChange (Sender: TObject);
    procedure AmpTrackChange (Sender: TObject);
    procedure DutyTrackChange (Sender: TObject);
    procedure LfoCheckClick (Sender: TObject);
    procedure LfoTrackChange (Sender: TObject);
    procedure NoteClick (Sender: TObject);
    procedure PlayButtonClick (Sender: TObject);
    procedure StopButtonClick (Sender: TObject);
    procedure UITimerTimer (Sender: TObject);
    procedure ScopeBoxPaint (Sender: TObject);
  private
    FCtx: TmaContext;
    FDev: TmaDevice;
    { The three generators are kept alive and retuned instead of being rebuilt
      on every change: retuning while the device runs is the point of the
      lesson, and a rebuilt object would click. }
    FWave: TmaWaveform;
    FPulse: TmaPulseWave;
    FNoise: TmaNoise;
    FSource: TmaDataSource;      { whichever of the three is playing }
    FSourceKind: Integer;
    FLock: SyncObjs.TCriticalSection;
    FScope: array [0 .. SCOPE_MAX - 1] of Single;
    FScopeCount: Integer;
    FPeak: Single;
    FCallbacks: Integer;
    FLfoPhase: Double;
    FLfoStep: Double;
    FLfoDepth: Double;
    FLog: TStringList;
    FLogPath: string;
    FShotPath: string;
    procedure AudioCallback (aUserData: Pointer; aOutput, aInput: Pointer;
      aFrameCount: ma_uint32);
    procedure ApplySource;
    procedure ApplyLfo;
    procedure SetFrequency (aHz: Double);
    function OpenDevice: Boolean;
    procedure CloseDevice;
    procedure Log (const aText: string);
    procedure SaveSession (aShot: Boolean);
  public
    { Automation entry point: run all eight sources for 200 ms each, check that
      each one really produced samples, write the log and the picture, then
      leave.  Used by the build check, no mouse involved. }
    function RunSmoke: Integer;
  end;

{ Not spelled _953_MiniAudioSynth_Frm: FPC puts the unit name into the unit's
  own scope, so a global variable with that name is a duplicate identifier. }
var
  MiniAudioSynthForm: T_953_MiniAudioSynth_Frm;

implementation

{$R *.lfm}

const
  COL_ACCENT = $00BE6E00;   { RGB(0, 110, 190) }
  COL_TEXT   = $00202020;
  COL_MUTED  = $00808080;
  COL_GRID   = $00E6E6E6;

  SOURCE_NAMES: array [0 .. 7] of string = ('sine', 'square', 'triangle',
    'sawtooth', 'pulse', 'white noise', 'pink noise', 'brown noise');

  NOTE_HZ: array [0 .. NOTE_COUNT - 1] of Double =
    (261.63, 293.66, 329.63, 392.00, 440.00);

{ ------------------------------------------------------------------- life -- }

procedure T_953_MiniAudioSynth_Frm.FormCreate (Sender: TObject);
begin
  FLock := SyncObjs.TCriticalSection.Create;
  FLog := TStringList.Create;
  FLogPath := ExeSideFile ('_run.log');
  FShotPath := ExeSideFile ('_screen.png');

  FSourceKind := SourceCombo.ItemIndex;
  if FSourceKind < 0 then
    FSourceKind := 0;
  ApplySource;
  ApplyLfo;

  InfoBar.SimpleText := 'ready - press Play';
  Log ('form created, source = ' + SOURCE_NAMES[FSourceKind]);
end;

procedure T_953_MiniAudioSynth_Frm.FormDestroy (Sender: TObject);
begin
  CloseDevice;
  if FCtx <> nil then
    ma_context_uninit (FCtx);
  FWave.Free;
  FPulse.Free;
  FNoise.Free;
  FLock.Free;
  FLog.Free;
end;

procedure T_953_MiniAudioSynth_Frm.FormClose (Sender: TObject; var CloseAction: TCloseAction);
begin
  Log ('window closing, callbacks = ' + IntToStr (FCallbacks));
  SaveSession (True);
end;

procedure T_953_MiniAudioSynth_Frm.Log (const aText: string);
begin
  if FLog = nil then
    Exit;
  FLog.Add (FormatDateTime ('yyyy-mm-dd hh:nn:ss', Now) + '  ' + aText);
end;

procedure T_953_MiniAudioSynth_Frm.SaveSession (aShot: Boolean);
var
  shotOk: Boolean;
begin
  if aShot then
  begin
    { A capture that failed has to say so: a demo whose picture is silently
      blank has no evidence (Q:\Porting_KB\05_evidence_protocol.md). }
    shotOk := False;
    try
      shotOk := GrabWindowPng (Self, FShotPath);
    except
      { a read-only folder must never stop the demo }
    end;
    if not shotOk then
      Log ('screenshot failed: the window could not be captured');
  end;
  if FLog <> nil then
    try
      FLog.SaveToFile (FLogPath);
    except
    end;
end;

{ ---------------------------------------------------------------- sources -- }

procedure T_953_MiniAudioSynth_Frm.ApplySource;
var
  amp: Double;
begin
  { The combo box publishes OnChange, and the LCL may raise it while the .lfm
    still streams - before FormCreate has made the lock and before every child
    exists.  FLock is the marker that the form is fully built; until then the
    handler has nothing to do, and FormCreate applies the source anyway. }
  if FLock = nil then
    Exit;

  amp := AmpTrack.Position / 100;
  FSource := nil;

  case FSourceKind of
    SRC_SINE, SRC_SQUARE, SRC_TRIANGLE, SRC_SAWTOOTH:
      begin
        if FWave = nil then
          FWave := TmaWaveform.Create (ma_waveform_config_init (ma_format_f32,
            CHANNELS, SAMPLE_RATE, FSourceKind, amp, FreqTrack.Position));
        FWave.SetType (FSourceKind);
        FWave.SetFrequency (FreqTrack.Position);
        FWave.SetAmplitude (amp);
        FSource := FWave;
      end;
    SRC_PULSE:
      begin
        if FPulse = nil then
          FPulse := TmaPulseWave.Create (ma_pulsewave_config_init (ma_format_f32,
            CHANNELS, SAMPLE_RATE, DutyTrack.Position / 100, amp, FreqTrack.Position));
        FPulse.SetDutyCycle (DutyTrack.Position / 100);
        FPulse.SetFrequency (FreqTrack.Position);
        FPulse.SetAmplitude (amp);
        FSource := FPulse;
      end;
    SRC_WHITE, SRC_PINK, SRC_BROWN:
      begin
        { ma_noise_type runs white 0, pink 1, brownian 2, so the combo index is
          offset by SRC_WHITE - the one place in this unit where screen order
          and library order differ. }
        if FNoise = nil then
          FNoise := TmaNoise.Create (ma_noise_config_init (ma_format_f32, CHANNELS,
            FSourceKind - SRC_WHITE, 4242, amp));
        FNoise.SetType (FSourceKind - SRC_WHITE);
        FNoise.SetAmplitude (amp);
        FSource := FNoise;
      end;
  end;

  { Only the controls that do something for this source stay enabled. }
  DutyTrack.Enabled := FSourceKind = SRC_PULSE;
  DutyLabel.Enabled := DutyTrack.Enabled;
  FreqTrack.Enabled := FSourceKind < SRC_WHITE;
  FreqLabel.Enabled := FreqTrack.Enabled;

  FLock.Enter;
  try
    FScopeCount := 0;
  finally
    FLock.Leave;
  end;
  ScopeBox.Invalidate;
end;

procedure T_953_MiniAudioSynth_Frm.ApplyLfo;
begin
  LfoRateLabel.Caption := Format ('Rate  %.1f Hz', [LfoRateTrack.Position / 10]);
  LfoDepthLabel.Caption := Format ('Depth  %d %%', [LfoDepthTrack.Position]);
  FLfoStep := 2 * Pi * (LfoRateTrack.Position / 10) / SAMPLE_RATE;
  if LfoCheck.Checked then
    FLfoDepth := LfoDepthTrack.Position / 100
  else
    FLfoDepth := 0;
end;

procedure T_953_MiniAudioSynth_Frm.SetFrequency (aHz: Double);
var
  p: Integer;
begin
  { The note buttons go through the track bar, so the slider the user sees and
    the frequency the generator uses can never disagree. }
  p := Round (Max (Double (FreqTrack.Min), Min (Double (FreqTrack.Max), aHz)));
  FreqTrack.Position := p;
  if FWave <> nil then
    FWave.SetFrequency (p);
  if FPulse <> nil then
    FPulse.SetFrequency (p);
  FreqLabel.Caption := Format ('Frequency  %d Hz', [p]);
end;

{ ----------------------------------------------------------------- device -- }

function T_953_MiniAudioSynth_Frm.OpenDevice: Boolean;
var
  ccfg: ma_context_config;
  dcfg: ma_device_config;
  res: ma_result;
begin
  Result := False;
  if FSource = nil then
    ApplySource;
  if FSource = nil then
    Exit;

  if FCtx = nil then
  begin
    ccfg := ma_context_config_init;
    res := ma_context_init (ccfg, FCtx);
    if FCtx = nil then
    begin
      InfoLabel.Caption := string (ma_result_description (res));
      Log ('ma_context_init failed: ' + string (ma_result_description (res)));
      Exit;
    end;
  end;

  dcfg := ma_device_config_init (ma_device_type_playback);
  dcfg.SampleRate := SAMPLE_RATE;
  dcfg.PeriodSizeInMilliseconds := 10;
  dcfg.Playback.Format := ma_format_f32;
  dcfg.Playback.Channels := CHANNELS;
  { '@' is required in objfpc mode, otherwise FPC reads the bare method name as
    a call with no arguments. }
  dcfg.DataCallback := @AudioCallback;

  FDev := nil;
  res := ma_device_init (FCtx, dcfg, FDev);
  if FDev = nil then
  begin
    InfoLabel.Caption := string (ma_result_description (res));
    Log ('ma_device_init failed: ' + string (ma_result_description (res)));
    Exit;
  end;

  res := ma_device_start (FDev);
  if res <> MA_SUCCESS then
  begin
    InfoLabel.Caption := string (ma_result_description (res));
    Log ('ma_device_start failed: ' + string (ma_result_description (res)));
    ma_device_uninit (FDev);
    Exit;
  end;

  FLock.Enter;
  try
    FCallbacks := 0;
    FPeak := 0;
    FScopeCount := 0;
  finally
    FLock.Leave;
  end;
  InfoLabel.Caption := Format ('%s  |  %s  |  %d Hz', [FCtx.BackendName, FDev.Name,
    FDev.SampleRate]);
  Log (Format ('device open: backend=%s rate=%d channels=%d source=%s',
    [FCtx.BackendName, FDev.SampleRate, FDev.PlaybackChannels,
     SOURCE_NAMES[FSourceKind]]));
  Result := True;
end;

procedure T_953_MiniAudioSynth_Frm.CloseDevice;
begin
  if FDev <> nil then
  begin
    FDev.Stop;
    ma_device_uninit (FDev);
    FDev := nil;
    Log ('device closed');
  end;
end;

{ ---------------------------------------------------------------- callback -- }

procedure T_953_MiniAudioSynth_Frm.AudioCallback (aUserData: Pointer;
  aOutput, aInput: Pointer; aFrameCount: ma_uint32);

  { The tremolo, applied in place: g swings between 1 and 1 - depth, so a depth
    of 0 is a plain, untouched buffer. }
  procedure ApplyLfoInPlace;
  var
    i, ch, frames: Integer;
    p: PSingle;
    g: Single;
  begin
    frames := Integer (aFrameCount);
    p := PSingle (aOutput);
    for i := 0 to frames - 1 do
    begin
      g := Single (1 - FLfoDepth * (0.5 + 0.5 * Sin (FLfoPhase)));
      FLfoPhase := FLfoPhase + FLfoStep;
      if FLfoPhase > 2 * Pi then
        FLfoPhase := FLfoPhase - 2 * Pi;
      for ch := 0 to CHANNELS - 1 do
      begin
        p^ := p^ * g;
        Inc (p);
      end;
    end;
  end;

var
  framesRead: ma_uint64;
  p: PSingle;
  i, n, frames: Integer;
  v, peak: Single;
begin
  if aOutput = nil then
    Exit;
  if FSource = nil then
  begin
    FillChar (aOutput^, NativeUInt (aFrameCount) * CHANNELS * SizeOf (Single), 0);
    Exit;
  end;

  framesRead := 0;
  FSource.ReadPcmFrames (aOutput, aFrameCount, framesRead);

  frames := Integer (aFrameCount);
  if FLfoDepth > 0 then
    ApplyLfoInPlace;

  { Peak of what really left the callback, and a copy of the first channel for
    the scope - both taken after the LFO, so the window shows the truth. }
  p := PSingle (aOutput);
  peak := 0;
  for i := 0 to frames * CHANNELS - 1 do
  begin
    v := Abs (p^);
    if v > peak then
      peak := v;
    Inc (p);
  end;

  n := frames;
  if n > SCOPE_MAX then
    n := SCOPE_MAX;
  p := PSingle (aOutput);

  FLock.Enter;
  try
    for i := 0 to n - 1 do
    begin
      FScope[i] := p^;
      Inc (p, CHANNELS);
    end;
    FScopeCount := n;
    if peak > FPeak then
      FPeak := peak;
    Inc (FCallbacks);
  finally
    FLock.Leave;
  end;
end;

{ ------------------------------------------------------------------ events -- }

procedure T_953_MiniAudioSynth_Frm.SourceComboChange (Sender: TObject);
begin
  FSourceKind := SourceCombo.ItemIndex;
  if FSourceKind < 0 then
    FSourceKind := 0;
  ApplySource;
  Log ('source = ' + SOURCE_NAMES[FSourceKind]);
end;

procedure T_953_MiniAudioSynth_Frm.FreqTrackChange (Sender: TObject);
begin
  FreqLabel.Caption := Format ('Frequency  %d Hz', [FreqTrack.Position]);
  if FWave <> nil then
    FWave.SetFrequency (FreqTrack.Position);
  if FPulse <> nil then
    FPulse.SetFrequency (FreqTrack.Position);
end;

procedure T_953_MiniAudioSynth_Frm.AmpTrackChange (Sender: TObject);
begin
  AmpLabel.Caption := Format ('Amplitude  %d %%', [AmpTrack.Position]);
  if FWave <> nil then
    FWave.SetAmplitude (AmpTrack.Position / 100);
  if FPulse <> nil then
    FPulse.SetAmplitude (AmpTrack.Position / 100);
  if FNoise <> nil then
    FNoise.SetAmplitude (AmpTrack.Position / 100);
end;

procedure T_953_MiniAudioSynth_Frm.DutyTrackChange (Sender: TObject);
begin
  DutyLabel.Caption := Format ('Pulse duty  %d %%', [DutyTrack.Position]);
  if FPulse <> nil then
    FPulse.SetDutyCycle (DutyTrack.Position / 100);
end;

procedure T_953_MiniAudioSynth_Frm.LfoCheckClick (Sender: TObject);
begin
  ApplyLfo;
  Log ('tremolo = ' + BoolToStr (LfoCheck.Checked, True));
end;

procedure T_953_MiniAudioSynth_Frm.LfoTrackChange (Sender: TObject);
begin
  ApplyLfo;
end;

procedure T_953_MiniAudioSynth_Frm.NoteClick (Sender: TObject);
var
  idx: PtrInt;
begin
  idx := TButton (Sender).Tag;
  if (idx < 0) or (idx > NOTE_COUNT - 1) then
    Exit;
  SetFrequency (NOTE_HZ[idx]);
  Log (Format ('note %s -> %.2f Hz', [TButton (Sender).Caption, NOTE_HZ[idx]]));
end;

procedure T_953_MiniAudioSynth_Frm.PlayButtonClick (Sender: TObject);
begin
  if FDev <> nil then
    Exit;
  if not OpenDevice then
  begin
    Application.MessageBox ('The playback device could not be opened. The header shows why.',
      'miniaudio', MB_ICONWARNING);
    Exit;
  end;
  PlayButton.Enabled := False;
  StopButton.Enabled := True;
  Log ('play pressed');
end;

procedure T_953_MiniAudioSynth_Frm.StopButtonClick (Sender: TObject);
begin
  CloseDevice;
  PlayButton.Enabled := True;
  StopButton.Enabled := False;
  FLock.Enter;
  try
    FScopeCount := 0;
  finally
    FLock.Leave;
  end;
  ScopeBox.Invalidate;
  InfoBar.SimpleText := 'stopped';
  Log ('stop pressed');
end;

procedure T_953_MiniAudioSynth_Frm.UITimerTimer (Sender: TObject);
var
  cb: Integer;
  peak: Single;
begin
  if FDev = nil then
    Exit;
  FLock.Enter;
  try
    cb := FCallbacks;
    peak := FPeak;
  finally
    FLock.Leave;
  end;
  ScopeBox.Invalidate;
  InfoBar.SimpleText := Format (
    'source %s   callbacks %d   peak %.2f   lfo %.1f Hz @ %d %%',
    [SOURCE_NAMES[FSourceKind], cb, peak, LfoRateTrack.Position / 10,
     LfoDepthTrack.Position]);
end;

{ ------------------------------------------------------------------- paint -- }

procedure T_953_MiniAudioSynth_Frm.ScopeBoxPaint (Sender: TObject);
var
  c: TCanvas;
  r: TRect;
  mid, i, n, x, y, step, count, total: Integer;
  v: Single;
  buf: array [0 .. SCOPE_MAX - 1] of Single;
  pts: array of TPoint;
begin
  { A paint can arrive before FormCreate has made the lock (the window is
    already visible while the form is still being set up). }
  if FLock = nil then
    Exit;

  c := ScopeBox.Canvas;
  r := ScopeBox.ClientRect;
  c.Brush.Color := clWhite;
  c.FillRect (r);

  c.Pen.Color := COL_GRID;
  c.Pen.Width := 1;
  c.MoveTo (r.Left, r.Top + r.Height div 2);
  c.LineTo (r.Right, r.Top + r.Height div 2);
  for i := 1 to 9 do
  begin
    x := r.Left + (r.Width * i) div 10;
    c.MoveTo (x, r.Top);
    c.LineTo (x, r.Bottom);
  end;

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

  if count < 2 then
  begin
    c.Brush.Style := bsClear;
    c.Font.Color := COL_MUTED;
    c.TextOut (r.Left + 16, r.Top + 12, 'press Play to see the generator output');
    Exit;
  end;

  mid := r.Top + r.Height div 2;
  step := Max (1, count div Max (1, r.Width));

  { The point count is known before the loop, so the array is sized once
    instead of being grown per sample. }
  total := (count + step - 1) div step;
  SetLength (pts, total);
  i := 0;
  n := 0;
  while n < count do
  begin
    v := buf[n];
    if v > 1 then
      v := 1;
    if v < -1 then
      v := -1;
    x := r.Left + (r.Width * n) div count;
    y := mid - Round (v * (r.Height div 2 - 12));
    pts[i] := Point (x, y);
    Inc (i);
    Inc (n, step);
  end;
  SetLength (pts, i);

  if Length (pts) > 1 then
  begin
    c.Pen.Color := COL_ACCENT;
    c.Pen.Width := 2;
    c.Polyline (pts);
  end;
end;

{ ------------------------------------------------------------------- smoke -- }

function T_953_MiniAudioSynth_Frm.RunSmoke: Integer;
var
  i, k, cb: Integer;
  t0: TTimeTick;
  peak, directPeak: Single;
  rd: ma_uint64;
  buf: PSingle;
  q: PSingle;
  sl: TStringList;
begin
  { -smoke big: grow the window first, so the picture shows the anchors doing
    their job (the side column keeps its width, the scope takes the rest). }
  if SameText (ParamStr (2), 'big') then
  begin
    Width := 1200;
    Height := 940;
    Application.ProcessMessages;
    Log ('smoke: resized to ' + IntToStr (Width) + 'x' + IntToStr (Height));
  end;

  sl := TStringList.Create;
  Result := 0;
  try
    for i := 0 to 7 do
    begin
      SourceCombo.ItemIndex := i;
      FSourceKind := i;
      ApplySource;
      FLfoDepth := 0;

      { Read straight from the generator, no device involved: proves the object
        itself produces samples even if the device never gets a chance. }
      directPeak := 0;
      if FSource <> nil then
      begin
        GetMem (buf, 2000 * CHANNELS * SizeOf (Single));
        try
          FillChar (buf^, 2000 * CHANNELS * SizeOf (Single), 0);
          rd := 0;
          FSource.ReadPcmFrames (buf, 2000, rd);
          q := buf;
          for k := 0 to 2000 * CHANNELS - 1 do
          begin
            if Abs (q^) > directPeak then
              directPeak := Abs (q^);
            Inc (q);
          end;
        finally
          FreeMem (buf);
        end;
      end;

      if not OpenDevice then
      begin
        sl.Add (Format ('%d %-12s direct=%.3f device=FAILED',
          [i, SOURCE_NAMES[i], directPeak]));
        Result := 1;
        Continue;
      end;

      t0 := GetTimeTick;
      while GetTimeTick - t0 < 200 do
      begin
        Application.ProcessMessages;
        Sleep (10);
      end;

      FLock.Enter;
      try
        peak := FPeak;
        cb := FCallbacks;
      finally
        FLock.Leave;
      end;
      sl.Add (Format ('%d %-12s direct=%.3f callbacks=%d peak=%.3f',
        [i, SOURCE_NAMES[i], directPeak, cb, peak]));
      if (peak < 0.02) or (cb = 0) then
      begin
        sl.Add ('FAIL source ' + SOURCE_NAMES[i] + ' stayed silent');
        Result := 1;
      end;

      { The first source leaves the window in a readable state for the picture. }
      if i = 0 then
        SaveSession (True);

      CloseDevice;
      Log (Format ('smoke: %s peak=%.3f callbacks=%d', [SOURCE_NAMES[i], peak, cb]));
    end;

    { One log file per run: the report goes into the same session log the rest
      of the demo writes, not into a second file. }
    Log ('smoke report:');
    for i := 0 to sl.Count - 1 do
      Log ('  ' + sl[i]);
    SaveSession (False);
  finally
    sl.Free;
  end;
end;

end.
