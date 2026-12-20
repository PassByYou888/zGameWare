unit _953_MiniAudioSynth_Frm;

{ **************************************************************************** }
{ * Lesson 3 - synthesise it yourself.                                       * }
{ *                                                                          * }
{ * What it is for                                                           * }
{ *   Everything you hear is generated frame by frame in the audio callback:  * }
{ *   a waveform generator (sine / square / triangle / sawtooth / pulse) or a * }
{ *   noise generator (white / pink / brown), plus an amplitude LFO on top.   * }
{ *   No sample files, no engine, no decoder.                                 * }
{ *                                                                          * }
{ * Click path                                                               * }
{ *   pick a Source -> drag Frequency / Amplitude / Pulse duty -> tick        * }
{ *   Tremolo -> click a note button (C4 D4 E4 G4 A4) -> Stop.                * }
{ *                                                                          * }
{ * What this shows about the library                                        * }
{ *   TmaWaveform   ma_waveform  - one oscillator, retunable while it runs    * }
{ *   TmaPulseWave  ma_pulsewave - square wave with a duty cycle              * }
{ *   TmaNoise      ma_noise     - white / pink / brown                       * }
{ *   TmaDevice     the callback is a plain pull loop; scaling the buffer for * }
{ *                 a tremolo is no different from writing the sine by hand   * }
{ *                                                                          * }
{ * Files, both next to the exe:                                              * }
{ *   _953_MiniAudioSynth_run.log     written when the window closes          * }
{ *   _953_MiniAudioSynth_screen.png  a picture of the window                 * }
{ **************************************************************************** }

interface

uses
  System.SysUtils, System.Classes, System.Math, System.Types, System.Diagnostics,
  System.SyncObjs,
  Winapi.Windows, Winapi.Messages,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Graphics,
  Vcl.Imaging.pngimage,
  GW.MiniAudio.Types, GW.MiniAudio.Device, GW.MiniAudio.Utils, GW.MiniAudio.DataSource,
  GW.MiniAudio.Generation;

const
  SAMPLE_RATE = 48000;
  CHANNELS    = 2;
  SCOPE_MAX   = 1024;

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
  T_953_MiniAudioSynth_Form = class(TForm)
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
    procedure FormClose (Sender: TObject; var Action: TCloseAction);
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
    FWave: TmaWaveform;
    FPulse: TmaPulseWave;
    FNoise: TmaNoise;
    FSource: TmaDataSource;
    FSourceKind: Integer;
    FLock: TCriticalSection;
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
    function RunSmoke: Integer;
  end;

var
  _953_MiniAudioSynth_Form: T_953_MiniAudioSynth_Form;

implementation

{$R *.dfm}

const
  COL_ACCENT = $00BE6E00;
  COL_TEXT   = $00202020;
  COL_MUTED  = $00808080;
  COL_GRID   = $00E6E6E6;

  SOURCE_NAMES: array [0 .. 7] of string = ('sine', 'square', 'triangle', 'sawtooth',
    'pulse', 'white noise', 'pink noise', 'brown noise');

  NOTE_HZ: array [0 .. NOTE_COUNT - 1] of Double = (261.63, 293.66, 329.63, 392.00, 440.00);

function PrintWindow (hWnd: HWND; hdcBlt: HDC; nFlags: UINT): BOOL; stdcall;
  external 'user32.dll' name 'PrintWindow';

function ExeFolder: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
end;

function GrabWindowPng (aForm: TForm; const aFileName: string): Boolean;
const
  PW_RENDERFULLCONTENT = 2;
var
  bmp: TBitmap;
  png: TPngImage;
  dc: HDC;
  ok: Boolean;
begin
  Result := False;
  bmp := TBitmap.Create;
  png := TPngImage.Create;
  try
    bmp.PixelFormat := pf32bit;
    bmp.Width := aForm.Width;
    bmp.Height := aForm.Height;
    ok := PrintWindow(aForm.Handle, bmp.Canvas.Handle, PW_RENDERFULLCONTENT);
    if not ok then
    begin
      dc := GetWindowDC(aForm.Handle);
      try
        ok := BitBlt(bmp.Canvas.Handle, 0, 0, bmp.Width, bmp.Height, dc, 0, 0, SRCCOPY);
      finally
        ReleaseDC(aForm.Handle, dc);
      end;
    end;
    if not ok then
      Exit;
    png.Assign(bmp);
    png.SaveToFile(aFileName);
    Result := True;
  finally
    png.Free;
    bmp.Free;
  end;
end;

{ ------------------------------------------------------------------- life -- }

procedure T_953_MiniAudioSynth_Form.FormCreate (Sender: TObject);
begin
  FLock := TCriticalSection.Create;
  FLog := TStringList.Create;
  FLogPath := ExeFolder + '_953_MiniAudioSynth_run.log';
  FShotPath := ExeFolder + '_953_MiniAudioSynth_screen.png';

  FSourceKind := SourceCombo.ItemIndex;
  ApplySource;
  ApplyLfo;

  InfoBar.SimpleText := 'ready - press Play';
  Log('form created, source = ' + SOURCE_NAMES[FSourceKind]);
end;

procedure T_953_MiniAudioSynth_Form.FormDestroy (Sender: TObject);
begin
  CloseDevice;
  if FCtx <> nil then
    ma_context_uninit(FCtx);
  FWave.Free;
  FPulse.Free;
  FNoise.Free;
  FLock.Free;
  FLog.Free;
end;

procedure T_953_MiniAudioSynth_Form.FormClose (Sender: TObject; var Action: TCloseAction);
begin
  Log('window closing, callbacks = ' + IntToStr(FCallbacks));
  SaveSession(True);
end;

procedure T_953_MiniAudioSynth_Form.Log (const aText: string);
begin
  if FLog = nil then
    Exit;
  FLog.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + '  ' + aText);
end;

procedure T_953_MiniAudioSynth_Form.SaveSession (aShot: Boolean);
begin
  if aShot then
    try
      GrabWindowPng(Self, FShotPath);
    except
    end;
  if FLog <> nil then
    try
      FLog.SaveToFile(FLogPath);
    except
    end;
end;

{ ---------------------------------------------------------------- sources -- }

procedure T_953_MiniAudioSynth_Form.ApplySource;
var
  amp: Double;
begin
  amp := AmpTrack.Position / 100;
  FSource := nil;

  case FSourceKind of
    SRC_SINE, SRC_SQUARE, SRC_TRIANGLE, SRC_SAWTOOTH:
      begin
        if FWave = nil then
          FWave := TmaWaveform.Create(ma_waveform_config_init(ma_format_f32, CHANNELS,
            SAMPLE_RATE, FSourceKind, amp, FreqTrack.Position));
        FWave.SetType(FSourceKind);
        FWave.SetFrequency(FreqTrack.Position);
        FWave.SetAmplitude(amp);
        FSource := FWave;
      end;
    SRC_PULSE:
      begin
        if FPulse = nil then
          FPulse := TmaPulseWave.Create(ma_pulsewave_config_init(ma_format_f32, CHANNELS,
            SAMPLE_RATE, DutyTrack.Position / 100, amp, FreqTrack.Position));
        FPulse.SetDutyCycle(DutyTrack.Position / 100);
        FPulse.SetFrequency(FreqTrack.Position);
        FPulse.SetAmplitude(amp);
        FSource := FPulse;
      end;
    SRC_WHITE, SRC_PINK, SRC_BROWN:
      begin
        if FNoise = nil then
          FNoise := TmaNoise.Create(ma_noise_config_init(ma_format_f32, CHANNELS,
            FSourceKind - SRC_WHITE, 4242, amp));
        FNoise.SetType(FSourceKind - SRC_WHITE);
        FNoise.SetAmplitude(amp);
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

procedure T_953_MiniAudioSynth_Form.ApplyLfo;
begin
  LfoRateLabel.Caption := Format('Rate  %.1f Hz', [LfoRateTrack.Position / 10]);
  LfoDepthLabel.Caption := Format('Depth  %d %%', [LfoDepthTrack.Position]);
  FLfoStep := 2 * Pi * (LfoRateTrack.Position / 10) / SAMPLE_RATE;
  if LfoCheck.Checked then
    FLfoDepth := LfoDepthTrack.Position / 100
  else
    FLfoDepth := 0;
end;

procedure T_953_MiniAudioSynth_Form.SetFrequency (aHz: Double);
var
  p: Integer;
begin
  p := Round(Max(FreqTrack.Min, Min(FreqTrack.Max, aHz)));
  FreqTrack.Position := p;
  if FWave <> nil then
    FWave.SetFrequency(p);
  if FPulse <> nil then
    FPulse.SetFrequency(p);
  FreqLabel.Caption := Format('Frequency  %d Hz', [p]);
end;

{ ----------------------------------------------------------------- device -- }

function T_953_MiniAudioSynth_Form.OpenDevice: Boolean;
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
    res := ma_context_init(ccfg, FCtx);
    if FCtx = nil then
    begin
      InfoLabel.Caption := string(ma_result_description(res));
      Log('ma_context_init failed: ' + string(ma_result_description(res)));
      Exit;
    end;
  end;

  dcfg := ma_device_config_init(ma_device_type_playback);
  dcfg.SampleRate := SAMPLE_RATE;
  dcfg.PeriodSizeInMilliseconds := 10;
  dcfg.Playback.Format := ma_format_f32;
  dcfg.Playback.Channels := CHANNELS;
  dcfg.DataCallback := AudioCallback;

  FDev := nil;
  res := ma_device_init(FCtx, dcfg, FDev);
  if FDev = nil then
  begin
    InfoLabel.Caption := string(ma_result_description(res));
    Log('ma_device_init failed: ' + string(ma_result_description(res)));
    Exit;
  end;

  res := ma_device_start(FDev);
  if res <> MA_SUCCESS then
  begin
    InfoLabel.Caption := string(ma_result_description(res));
    Log('ma_device_start failed: ' + string(ma_result_description(res)));
    ma_device_uninit(FDev);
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
  InfoLabel.Caption := Format('%s  |  %s  |  %d Hz', [FCtx.BackendName, FDev.Name, FDev.SampleRate]);
  Log(Format('device open: backend=%s rate=%d channels=%d source=%s',
    [FCtx.BackendName, FDev.SampleRate, FDev.PlaybackChannels, SOURCE_NAMES[FSourceKind]]));
  Result := True;
end;

procedure T_953_MiniAudioSynth_Form.CloseDevice;
begin
  if FDev <> nil then
  begin
    FDev.Stop;
    ma_device_uninit(FDev);
    FDev := nil;
    Log('device closed');
  end;
end;

{ ---------------------------------------------------------------- callback -- }

procedure T_953_MiniAudioSynth_Form.AudioCallback (aUserData: Pointer;
  aOutput, aInput: Pointer; aFrameCount: ma_uint32);
var
  framesRead: ma_uint64;
  p: PSingle;
  i, ch, n, frames: Integer;
  g, v, peak: Single;
begin
  if aOutput = nil then
    Exit;
  if FSource = nil then
  begin
    FillChar(aOutput^, NativeUInt(aFrameCount) * CHANNELS * SizeOf(Single), 0);
    Exit;
  end;

  framesRead := 0;
  FSource.ReadPcmFrames(aOutput, aFrameCount, framesRead);

  frames := Integer(aFrameCount);
  p := PSingle(aOutput);
  peak := 0;

  if FLfoDepth > 0 then
  begin
    for i := 0 to frames - 1 do
    begin
      g := Single(1 - FLfoDepth * (0.5 + 0.5 * Sin(FLfoPhase)));
      FLfoPhase := FLfoPhase + FLfoStep;
      if FLfoPhase > 2 * Pi then
        FLfoPhase := FLfoPhase - 2 * Pi;
      for ch := 0 to CHANNELS - 1 do
      begin
        p^ := p^ * g;
        v := Abs(p^);
        if v > peak then
          peak := v;
        Inc(p);
      end;
    end;
  end
  else
    for i := 0 to frames * CHANNELS - 1 do
    begin
      v := Abs(p^);
      if v > peak then
        peak := v;
      Inc(p);
    end;

  { Scope: first channel of what really left the callback. }
  n := frames;
  if n > SCOPE_MAX then
    n := SCOPE_MAX;
  p := PSingle(aOutput);

  FLock.Enter;
  try
    for i := 0 to n - 1 do
    begin
      FScope[i] := p^;
      Inc(p, CHANNELS);
    end;
    FScopeCount := n;
    if peak > FPeak then
      FPeak := peak;
    Inc(FCallbacks);
  finally
    FLock.Leave;
  end;
end;

{ ------------------------------------------------------------------ events -- }

procedure T_953_MiniAudioSynth_Form.SourceComboChange (Sender: TObject);
begin
  FSourceKind := SourceCombo.ItemIndex;
  if FSourceKind < 0 then
    FSourceKind := 0;
  ApplySource;
  Log('source = ' + SOURCE_NAMES[FSourceKind]);
end;

procedure T_953_MiniAudioSynth_Form.FreqTrackChange (Sender: TObject);
begin
  FreqLabel.Caption := Format('Frequency  %d Hz', [FreqTrack.Position]);
  if FWave <> nil then
    FWave.SetFrequency(FreqTrack.Position);
  if FPulse <> nil then
    FPulse.SetFrequency(FreqTrack.Position);
end;

procedure T_953_MiniAudioSynth_Form.AmpTrackChange (Sender: TObject);
begin
  AmpLabel.Caption := Format('Amplitude  %d %%', [AmpTrack.Position]);
  if FWave <> nil then
    FWave.SetAmplitude(AmpTrack.Position / 100);
  if FPulse <> nil then
    FPulse.SetAmplitude(AmpTrack.Position / 100);
  if FNoise <> nil then
    FNoise.SetAmplitude(AmpTrack.Position / 100);
end;

procedure T_953_MiniAudioSynth_Form.DutyTrackChange (Sender: TObject);
begin
  DutyLabel.Caption := Format('Pulse duty  %d %%', [DutyTrack.Position]);
  if FPulse <> nil then
    FPulse.SetDutyCycle(DutyTrack.Position / 100);
end;

procedure T_953_MiniAudioSynth_Form.LfoCheckClick (Sender: TObject);
begin
  ApplyLfo;
  Log('tremolo = ' + BoolToStr(LfoCheck.Checked, True));
end;

procedure T_953_MiniAudioSynth_Form.LfoTrackChange (Sender: TObject);
begin
  ApplyLfo;
end;

procedure T_953_MiniAudioSynth_Form.NoteClick (Sender: TObject);
var
  idx: Integer;
begin
  idx := TButton(Sender).Tag;
  if (idx < 0) or (idx > NOTE_COUNT - 1) then
    Exit;
  SetFrequency(NOTE_HZ[idx]);
  Log(Format('note %s -> %.2f Hz', [TButton(Sender).Caption, NOTE_HZ[idx]]));
end;

procedure T_953_MiniAudioSynth_Form.PlayButtonClick (Sender: TObject);
begin
  if FDev <> nil then
    Exit;
  if not OpenDevice then
  begin
    MessageBox(Handle, 'The playback device could not be opened.', 'miniaudio', MB_ICONWARNING);
    Exit;
  end;
  PlayButton.Enabled := False;
  StopButton.Enabled := True;
end;

procedure T_953_MiniAudioSynth_Form.StopButtonClick (Sender: TObject);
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
end;

procedure T_953_MiniAudioSynth_Form.UITimerTimer (Sender: TObject);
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
  InfoBar.SimpleText := Format('source %s   callbacks %d   peak %.2f   lfo %.1f Hz @ %d %%',
    [SOURCE_NAMES[FSourceKind], cb, peak, LfoRateTrack.Position / 10, LfoDepthTrack.Position]);
end;

{ ------------------------------------------------------------------- paint -- }

procedure T_953_MiniAudioSynth_Form.ScopeBoxPaint (Sender: TObject);
var
  c: TCanvas;
  r: TRect;
  mid, i, n, x, y, step, count: Integer;
  v: Single;
  buf: array [0 .. SCOPE_MAX - 1] of Single;
  pts: array of TPoint;
begin
  c := ScopeBox.Canvas;
  r := ScopeBox.ClientRect;
  c.Brush.Color := clWhite;
  c.FillRect(r);

  c.Pen.Color := COL_GRID;
  c.Pen.Width := 1;
  c.MoveTo(r.Left, r.Top + r.Height div 2);
  c.LineTo(r.Right, r.Top + r.Height div 2);
  for i := 1 to 9 do
  begin
    x := r.Left + (r.Width * i) div 10;
    c.MoveTo(x, r.Top);
    c.LineTo(x, r.Bottom);
  end;

  FLock.Enter;
  try
    count := FScopeCount;
    if count > SCOPE_MAX then
      count := SCOPE_MAX;
    if count > 0 then
      Move(FScope[0], buf[0], count * SizeOf(Single));
  finally
    FLock.Leave;
  end;

  if count < 2 then
  begin
    c.Brush.Style := bsClear;
    c.Font.Color := COL_MUTED;
    c.TextOut(r.Left + 16, r.Top + 12, 'press Play to see the generator output');
    Exit;
  end;

  mid := r.Top + r.Height div 2;
  step := Max(1, count div Max(1, r.Width));
  SetLength(pts, 0);
  n := 0;
  while n < count do
  begin
    v := buf[n];
    if v > 1 then
      v := 1;
    if v < -1 then
      v := -1;
    x := r.Left + (r.Width * n) div count;
    y := mid - Round(v * (r.Height div 2 - 12));
    SetLength(pts, Length(pts) + 1);
    pts[High(pts)] := Point(x, y);
    Inc(n, step);
  end;

  if Length(pts) > 1 then
  begin
    c.Pen.Color := COL_ACCENT;
    c.Pen.Width := 2;
    c.Polyline(pts);
  end;
end;

{ ------------------------------------------------------------------- smoke -- }

function T_953_MiniAudioSynth_Form.RunSmoke: Integer;
var
  i, k, cb: Integer;
  t0: UInt64;
  peak, directPeak: Single;
  rd: ma_uint64;
  buf: PSingle;
  q: PSingle;
  sl: TStringList;
begin
  if SameText(ParamStr(2), 'big') then
  begin
    Width := 1200;
    Height := 880;
    Application.ProcessMessages;
    Log('smoke: resized to ' + IntToStr(Width) + 'x' + IntToStr(Height));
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

      { Read straight from the generator, no device involved. }
      directPeak := 0;
      if FSource <> nil then
      begin
        GetMem(buf, 2000 * CHANNELS * SizeOf(Single));
        try
          FillChar(buf^, 2000 * CHANNELS * SizeOf(Single), 0);
          rd := 0;
          FSource.ReadPcmFrames(buf, 2000, rd);
          q := buf;
          for k := 0 to 2000 * CHANNELS - 1 do
          begin
            if Abs(q^) > directPeak then
              directPeak := Abs(q^);
            Inc(q);
          end;
        finally
          FreeMem(buf);
        end;
      end;

      if not OpenDevice then
      begin
        sl.Add(Format('%d %-12s direct=%.3f device=FAILED', [i, SOURCE_NAMES[i], directPeak]));
        Result := 1;
        Continue;
      end;

      t0 := GetTickCount64;
      while GetTickCount64 - t0 < 200 do
      begin
        Application.ProcessMessages;
        Sleep(10);
      end;

      FLock.Enter;
      try
        peak := FPeak;
        cb := FCallbacks;
      finally
        FLock.Leave;
      end;
      sl.Add(Format('%d %-12s direct=%.3f callbacks=%d peak=%.3f',
        [i, SOURCE_NAMES[i], directPeak, cb, peak]));
      if (peak < 0.02) or (cb = 0) then
      begin
        sl.Add('FAIL source ' + SOURCE_NAMES[i] + ' stayed silent');
        Result := 1;
      end;

      { The first source leaves the window in a readable state for the picture. }
      if i = 0 then
        SaveSession(True);

      CloseDevice;
      Log(Format('smoke: %s peak=%.3f callbacks=%d', [SOURCE_NAMES[i], peak, cb]));
    end;
    { Keep one log file per run: the report goes into the same session log the
      rest of the demo writes, not into a second file. }
    Log('smoke report:');
    for i := 0 to sl.Count - 1 do
      Log('  ' + sl[i]);
    SaveSession(False);
  finally
    sl.Free;
  end;
end;

end.
