unit _951_MiniAudioHello_Frm;

{ **************************************************************************** }
{ * Lesson 1 - hello world, as a window you can play with.                    * }
{ *                                                                          * }
{ * What it is for                                                           * }
{ *   Hear a tone from the shortest possible program, and see the exact       * }
{ *   samples the audio callback really wrote (no simulation, no re-render).  * }
{ *                                                                          * }
{ * Click path                                                               * }
{ *   Play -> drag Frequency / Amplitude -> switch the waveform -> Stop.      * }
{ *                                                                          * }
{ * The four calls this lesson is about, in this order:                       * }
{ *   1  ma_context_init        pick a backend, list the endpoints            * }
{ *   2  ma_device_config_init  describe the stream: rate, channels, callback * }
{ *   3  ma_device_init/start   open the device, the callback starts running  * }
{ *   4  ma_device_stop         stop and release                              * }
{ *                                                                          * }
{ * Files (all of them live next to the exe, never anywhere else):            * }
{ *   _951_MiniAudioHello_run.log     written when the window closes          * }
{ *   _951_MiniAudioHello_screen.png  a picture of the window, same moment    * }
{ **************************************************************************** }

interface

uses
  System.SysUtils, System.Classes, System.Math, System.Types, System.Diagnostics,
  System.SyncObjs,
  Winapi.Windows, Winapi.Messages,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Graphics,
  Vcl.Imaging.pngimage,
  GW.MiniAudio.Types, GW.MiniAudio.Device, GW.MiniAudio.Utils, GW.MiniAudio.Generation;

const
  SAMPLE_RATE = 48000;
  CHANNELS    = 2;
  SCOPE_MAX   = 1024;

type
  T_951_MiniAudioHello_Form = class(TForm)
    HeaderPanel: TPanel;
    TitleLabel: TLabel;
    SubTitleLabel: TLabel;
    UsageLabel: TLabel;
    InfoLabel: TLabel;
    SidePanel: TPanel;
    StepsLabel: TLabel;
    WaveGroup: TGroupBox;
    WaveRadio: TRadioGroup;
    ToneGroup: TGroupBox;
    FreqLabel: TLabel;
    FreqTrack: TTrackBar;
    AmpLabel: TLabel;
    AmpTrack: TTrackBar;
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
    procedure PlayButtonClick (Sender: TObject);
    procedure StopButtonClick (Sender: TObject);
    procedure WaveRadioClick (Sender: TObject);
    procedure FreqTrackChange (Sender: TObject);
    procedure AmpTrackChange (Sender: TObject);
    procedure UITimerTimer (Sender: TObject);
    procedure ScopeBoxPaint (Sender: TObject);
  private
    FCtx: TmaContext;
    FDev: TmaDevice;
    FWave: TmaWaveform;
    FWatch: TStopwatch;
    FLock: TCriticalSection;
    FScope: array [0 .. SCOPE_MAX - 1] of Single;
    FScopeCount: Integer;
    FPeak: Single;
    FCallbacks: Integer;
    FFrames: Int64;
    FLog: TStringList;
    FLogPath: string;
    FShotPath: string;
    { Audio thread. Pulls from the generator and keeps a copy for the scope. }
    procedure AudioCallback (aUserData: Pointer; aOutput, aInput: Pointer;
      aFrameCount: ma_uint32);
    function OpenDevice: Boolean;
    procedure CloseDevice;
    procedure Log (const aText: string);
    procedure Report;
    procedure SaveSession (aShot: Boolean);
  public
    { Automation entry point: play for a moment, write the log and the picture,
      then leave. Used by the build check, no mouse involved. }
    function RunSmoke: Integer;
  end;

var
  _951_MiniAudioHello_Form: T_951_MiniAudioHello_Form;

implementation

{$R *.dfm}

const
  COL_ACCENT = $00BE6E00;   { RGB(0, 110, 190) }
  COL_TEXT   = $00202020;
  COL_MUTED  = $00808080;
  COL_GRID   = $00E6E6E6;

{ Declared here on purpose: not every Delphi release declares PrintWindow in
  Winapi.Windows, and the import is exactly the documented one. }
function PrintWindow (hWnd: HWND; hdcBlt: HDC; nFlags: UINT): BOOL; stdcall;
  external 'user32.dll' name 'PrintWindow';

{ ------------------------------------------------------------------ files -- }

function ExeFolder: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
end;

{ PrintWindow keeps working when the window is covered by another one; plain
  BitBlt from the window DC is the fallback for the rare driver that refuses. }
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

procedure T_951_MiniAudioHello_Form.FormCreate (Sender: TObject);
begin
  FLock := TCriticalSection.Create;
  FWatch := TStopwatch.Create;
  FLog := TStringList.Create;
  FLogPath := ExeFolder + '_951_MiniAudioHello_run.log';
  FShotPath := ExeFolder + '_951_MiniAudioHello_screen.png';

  FWave := TmaWaveform.Create(ma_waveform_config_init(ma_format_f32, CHANNELS,
    SAMPLE_RATE, ma_waveform_type_sine, AmpTrack.Position / 100, FreqTrack.Position));

  InfoBar.SimpleText := 'ready - press Play';
  Log('form created, generator = sine ' + IntToStr(FreqTrack.Position) + ' Hz');
  Report;
end;

procedure T_951_MiniAudioHello_Form.FormDestroy (Sender: TObject);
begin
  CloseDevice;
  if FCtx <> nil then
    ma_context_uninit(FCtx);
  FWave.Free;
  FLock.Free;
  FLog.Free;
end;

procedure T_951_MiniAudioHello_Form.FormClose (Sender: TObject; var Action: TCloseAction);
begin
  Log('window closing, callbacks = ' + IntToStr(FCallbacks) +
    ', frames = ' + IntToStr(FFrames));
  SaveSession(True);
end;

procedure T_951_MiniAudioHello_Form.Log (const aText: string);
begin
  if FLog = nil then
    Exit;
  FLog.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + '  ' + aText);
end;

procedure T_951_MiniAudioHello_Form.SaveSession (aShot: Boolean);
begin
  if aShot then
    try
      GrabWindowPng(Self, FShotPath);
    except
      { A read-only folder must never stop the demo. }
    end;
  if FLog <> nil then
    try
      FLog.SaveToFile(FLogPath);
    except
    end;
end;

{ ----------------------------------------------------------------- device -- }

function T_951_MiniAudioHello_Form.OpenDevice: Boolean;
var
  ccfg: ma_context_config;
  dcfg: ma_device_config;
  res: ma_result;
begin
  Result := False;

  if FCtx = nil then
  begin
    ccfg := ma_context_config_init;
    res := ma_context_init(ccfg, FCtx);
    if FCtx = nil then
    begin
      InfoLabel.Caption := 'context failed: ' + string(ma_result_description(res));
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
    InfoLabel.Caption := 'device failed: ' + string(ma_result_description(res));
    Log('ma_device_init failed: ' + string(ma_result_description(res)));
    Exit;
  end;

  res := ma_device_start(FDev);
  if res <> MA_SUCCESS then
  begin
    InfoLabel.Caption := 'start failed: ' + string(ma_result_description(res));
    Log('ma_device_start failed: ' + string(ma_result_description(res)));
    ma_device_uninit(FDev);
    Exit;
  end;

  FLock.Enter;
  try
    FCallbacks := 0;
    FFrames := 0;
    FPeak := 0;
    FScopeCount := 0;
  finally
    FLock.Leave;
  end;
  FWatch.Reset;
  FWatch.Start;

  InfoLabel.Caption := Format('%s  |  %s  |  %d Hz  %d ch',
    [FCtx.BackendName, FDev.Name, FDev.SampleRate, FDev.PlaybackChannels]);
  Log(Format('device open: backend=%s name=%s rate=%d channels=%d period=%d frames',
    [FCtx.BackendName, FDev.Name, FDev.SampleRate, FDev.PlaybackChannels,
     FDev.PeriodSizeInFrames]));
  Result := True;
end;

procedure T_951_MiniAudioHello_Form.CloseDevice;
begin
  if FDev <> nil then
  begin
    FDev.Stop;
    ma_device_uninit(FDev);
    FDev := nil;
    FWatch.Stop;
    Log('device closed');
  end;
end;

{ ---------------------------------------------------------------- callback -- }

procedure T_951_MiniAudioHello_Form.AudioCallback (aUserData: Pointer;
  aOutput, aInput: Pointer; aFrameCount: ma_uint32);
var
  framesRead: ma_uint64;
  src: PSingle;
  i, n: Integer;
  v, peak: Single;
begin
  if aOutput = nil then
    Exit;

  { The generator does the maths; the callback only moves buffers. }
  framesRead := 0;
  FWave.ReadPcmFrames(aOutput, aFrameCount, framesRead);

  { Keep a short window of what was just written, for the scope. }
  n := Integer(aFrameCount);
  if n > SCOPE_MAX then
    n := SCOPE_MAX;
  src := PSingle(aOutput);
  peak := 0;

  FLock.Enter;
  try
    for i := 0 to n - 1 do
    begin
      v := src^;
      FScope[i] := v;
      if Abs(v) > peak then
        peak := Abs(v);
      Inc(src, CHANNELS);
    end;
    FScopeCount := n;
    if peak > FPeak then
      FPeak := peak;
    Inc(FCallbacks);
    Inc(FFrames, aFrameCount);
  finally
    FLock.Leave;
  end;
end;

{ ------------------------------------------------------------------ events -- }

procedure T_951_MiniAudioHello_Form.PlayButtonClick (Sender: TObject);
begin
  if FDev <> nil then
    Exit;
  if not OpenDevice then
  begin
    MessageBox(Handle, 'The playback device could not be opened. The header shows why.',
      'miniaudio', MB_ICONWARNING);
    Exit;
  end;
  PlayButton.Enabled := False;
  StopButton.Enabled := True;
  Log('play pressed');
end;

procedure T_951_MiniAudioHello_Form.StopButtonClick (Sender: TObject);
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
  Log('stop pressed');
  Report;
end;

procedure T_951_MiniAudioHello_Form.WaveRadioClick (Sender: TObject);
begin
  if FWave = nil then
    Exit;
  FWave.SetType(WaveRadio.ItemIndex);
  Log('waveform = ' + WaveRadio.Items[WaveRadio.ItemIndex]);
end;

procedure T_951_MiniAudioHello_Form.FreqTrackChange (Sender: TObject);
begin
  if FWave = nil then
    Exit;
  FWave.SetFrequency(FreqTrack.Position);
  FreqLabel.Caption := Format('Frequency  %d Hz', [FreqTrack.Position]);
end;

procedure T_951_MiniAudioHello_Form.AmpTrackChange (Sender: TObject);
begin
  if FWave = nil then
    Exit;
  FWave.SetAmplitude(AmpTrack.Position / 100);
  AmpLabel.Caption := Format('Amplitude  %d %%', [AmpTrack.Position]);
end;

procedure T_951_MiniAudioHello_Form.UITimerTimer (Sender: TObject);
begin
  if FDev <> nil then
  begin
    Report;
    ScopeBox.Invalidate;
  end;
end;

procedure T_951_MiniAudioHello_Form.Report;
var
  cb, n: Integer;
  frames: Int64;
  peak: Single;
  secs: Double;
begin
  if FDev = nil then
  begin
    InfoBar.SimpleText := 'stopped - press Play';
    Exit;
  end;
  FLock.Enter;
  try
    cb := FCallbacks;
    frames := FFrames;
    peak := FPeak;
    n := FScopeCount;
  finally
    FLock.Leave;
  end;
  secs := FWatch.Elapsed.TotalSeconds;
  InfoBar.SimpleText := Format(
    'callbacks %d   frames %d   %.2f s   peak %.2f   scope %d   backend %s',
    [cb, frames, secs, peak, n, FCtx.BackendName]);
end;

{ ------------------------------------------------------------------- paint -- }

procedure T_951_MiniAudioHello_Form.ScopeBoxPaint (Sender: TObject);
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
    c.TextOut(r.Left + 16, r.Top + 12, 'press Play to see the live samples');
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

function T_951_MiniAudioHello_Form.RunSmoke: Integer;
var
  t0: UInt64;
  peak: Single;
  cb: Integer;
begin
  { -smoke big: grow the window first, so the picture shows the anchors doing
    their job (the side panel keeps its width, the scope takes the rest). }
  if SameText(ParamStr(2), 'big') then
  begin
    Width := 1200;
    Height := 840;
    Application.ProcessMessages;
    Log('smoke: resized to ' + IntToStr(Width) + 'x' + IntToStr(Height));
  end;

  PlayButtonClick(nil);
  if FDev <> nil then
  begin
    t0 := GetTickCount64;
    while GetTickCount64 - t0 < 1500 do
    begin
      Application.ProcessMessages;
      Sleep(20);
    end;
  end;

  FLock.Enter;
  try
    cb := FCallbacks;
    peak := FPeak;
  finally
    FLock.Leave;
  end;

  Log(Format('smoke: callbacks=%d peak=%.3f', [cb, peak]));
  SaveSession(True);
  CloseDevice;
  if (cb > 0) and (peak >= 0.05) then
    Result := 0
  else
    Result := 1;
end;

end.
