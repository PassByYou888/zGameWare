unit _996_AAC_HelloWorld_Frm;

{ _996_AAC_HelloWorld - the smallest host of GW.AAC.

  One second of a two-partial tone is encoded straight from memory into an
  ADTS stream, written next to the exe, decoded back to a WAV and compared
  against the source. The AAC encoder introduces a fixed delay of 1024 samples
  per channel, so the SNR comparison skips that many samples at the start of the
  decoded signal. No input file is needed, which makes this the test to run on a
  machine that has no audio material at all.

  Files used, all in the exe folder and named from the exe:
    _996_AAC_HelloWorld_output.aac   encoded stream
    _996_AAC_HelloWorld_back.wav     decoded audio
    _996_AAC_HelloWorld_run.log      log of the run
    _996_AAC_HelloWorld_screen.png   window capture on exit

  The UI lives in the .lfm: no control is created in code. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes, Math,
  Forms, Controls, StdCtrls;

type
  T_996_AAC_HelloWorld_Form = class(TForm)
    lblTitle: TLabel;
    lblAbout: TLabel;
    lblRate: TLabel;
    cmbRate: TComboBox;
    btnSelfTest: TButton;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure cmbRateChange(Sender: TObject);
    procedure btnSelfTestClick(Sender: TObject);
  private
    FHeadless: Boolean;
    FReady: Boolean;
    function SelectedRate: Integer;
    procedure Log(const aText: string);
  public
    procedure SaveExitArtifacts;
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _996_AAC_HelloWorld_Form: T_996_AAC_HelloWorld_Form;

implementation

uses
  GW.AAC.Types, GW.AAC, _AAC_Demo_Common;

{$R *.lfm}

const
  { Sample rates offered by the combo box; one entry maps to one item. }
  RATE_CHOICES: array [0 .. 2] of Integer = (44100, 48000, 32000);
  RATE_CAPTIONS: array [0 .. 2] of string = ('44100 Hz', '48000 Hz', '32000 Hz');
  BITRATE_KBPS = 128;
  TONE_HZ = 440.0;
  TONE_AMP = 0.5;
  AAC_FRAME_DELAY = 1024;

procedure T_996_AAC_HelloWorld_Form.FormCreate(Sender: TObject);
var
  i: Integer;
begin
  Caption := 'GW.AAC Hello World';
  lblTitle.Caption := 'GW.AAC Hello World';
  lblAbout.Caption :=
    AAC_LIBRARY_NAME + ', version ' + AAC_LIBRARY_VERSION + sLineBreak +
    'Pure Pascal AAC-LC encoder and decoder, ADTS transport, 13 standard sample rates, ' +
    'mono and stereo.' + sLineBreak +
    'Pick a sample rate and press the button: one second of a 440 Hz tone is ' +
    'encoded at 128 kbps, decoded and measured.';

  { Fill the combo box in code but keep it in the .lfm: assigning Items is data,
    not a control created at run time. Events are attached after the defaults
    so the initial selection is not logged twice. }
  cmbRate.Items.Clear;
  for i := 0 to High(RATE_CAPTIONS) do
    cmbRate.Items.Add(RATE_CAPTIONS[i]);
  cmbRate.ItemIndex := 0;
  FReady := False;
  Log(Format('Ready. %s %s, %s.', [AAC_LIBRARY_NAME, AAC_LIBRARY_VERSION,
    'pure Pascal AAC-LC']));
  Log(Format('Selected rate: %d Hz, target bitrate %d kbps.', [SelectedRate,
    BITRATE_KBPS]));
  FReady := True;
end;

function T_996_AAC_HelloWorld_Form.SelectedRate: Integer;
begin
  if (cmbRate.ItemIndex >= 0) and (cmbRate.ItemIndex <= High(RATE_CHOICES)) then
    Result := RATE_CHOICES[cmbRate.ItemIndex]
  else
    Result := RATE_CHOICES[0];
end;

procedure T_996_AAC_HelloWorld_Form.Log(const aText: string);
begin
  _AAC_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

procedure T_996_AAC_HelloWorld_Form.cmbRateChange(Sender: TObject);
begin
  if not FReady then
    Exit;
  Log(Format('Sample rate changed to %d Hz; press the button to test it.',
    [SelectedRate]));
end;

procedure T_996_AAC_HelloWorld_Form.SaveExitArtifacts;
var
  i: Integer;
begin
  if FHeadless then
    Exit;
  DemoLogReset;
  for i := 0 to memoLog.Lines.Count - 1 do
    DemoLogLine(True, nil, memoLog.Lines[i]);
  DemoCaptureForm(Self, DemoScreenShot, True, nil);
end;

procedure T_996_AAC_HelloWorld_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

function T_996_AAC_HelloWorld_Form.RunSelfTest: Boolean;
var
  i, frames, rate, n, shift: Integer;
  pcm, back: TAACFloatArray;
  ms: TMemoryStream;
  aacFile, wavFile, err: string;
  info: TAACWavInfo;
  sig, noi, d, snr, peak, rawCorr, sa, sb, cross: Double;
  t0: Int64;
  decodedFrames: Int64;
begin
  Result := False;
  rate := SelectedRate;
  frames := rate; { exactly one second }
  SetLength(pcm, frames);
  { Two partials keep the spectrum non-trivial while keeping the test signal
    fully deterministic. }
  for i := 0 to frames - 1 do
    pcm[i] := TONE_AMP * Sin(2 * Pi * TONE_HZ * i / rate) +
      0.2 * TONE_AMP * Sin(2 * Pi * 2.0 * TONE_HZ * i / rate);

  Log('--- self test ---');
  Log(Format('input: %d frames, %d Hz, mono, peak %.3f, bitrate %d kbps',
    [frames, rate, TONE_AMP, BITRATE_KBPS]));

  aacFile := DemoFile('output', '.aac');
  wavFile := DemoFile('back', '.wav');

  ms := TMemoryStream.Create;
  try
    t0 := DemoTickCount;
    if not AACEncodePcm(@pcm[0], frames, rate, 1, BITRATE_KBPS, ms, err) then
    begin
      Log('encode FAILED: ' + err);
      Exit;
    end;
    Log(Format('encoded to %s in %d ms', [DemoSizeText(ms.Size),
      DemoTickCount - t0]));
    if ms.Size = 0 then
    begin
      Log('encode FAILED: empty stream');
      Exit;
    end;
    ms.SaveToFile(aacFile);
  finally
    ms.Free;
  end;
  Log('wrote ' + ExtractFileName(aacFile));

  t0 := DemoTickCount;
  if not AACDecodeWavFile(aacFile, wavFile, decodedFrames, err) then
  begin
    Log('decode FAILED: ' + err);
    Exit;
  end;
  Log(Format('decoded to %s in %d ms', [DemoSizeText(DemoFileSize(wavFile)),
    DemoTickCount - t0]));

  if not AACProbeWavSizeFile(wavFile, info, err) then
  begin
    Log('probe FAILED: ' + err);
    Exit;
  end;
  SetLength(back, info.Frames * info.Channels);
  if not AACReadWavFile(wavFile, back, info, err) then
  begin
    Log('read FAILED: ' + err);
    Exit;
  end;

  { Align decoded output with the input using the known codec delay. }
  shift := AAC_FRAME_DELAY * info.Channels;
  n := Length(pcm);
  if Length(back) - shift < n then
    n := Length(back) - shift;
  if n <= 0 then
  begin
    Log('measure FAILED: decoded output shorter than the codec delay');
    Exit;
  end;
  sig := 0;
  noi := 0;
  peak := 0;
  sa := 0;
  sb := 0;
  cross := 0;
  for i := 0 to n - 1 do
  begin
    d := pcm[i] - back[shift + i];
    sig := sig + Sqr(pcm[i]);
    noi := noi + Sqr(d);
    if Abs(back[shift + i]) > peak then
      peak := Abs(back[shift + i]);
    sa := sa + Sqr(pcm[i]);
    sb := sb + Sqr(back[shift + i]);
    cross := cross + pcm[i] * back[shift + i];
  end;
  if noi > 1e-30 then
    snr := 10 * Ln(sig / noi) / Ln(10)
  else
    snr := 999;
  rawCorr := 0;
  if (sa > 0) and (sb > 0) then
    rawCorr := cross / Sqrt(sa * sb);

  Log(Format('decoded: %d frames, %d Hz, %d ch, %s',
    [info.Frames, info.SampleRate, info.Channels,
     DemoDurationText(info.Frames, info.SampleRate)]));
  Log(Format('measured after %d-sample delay: SNR %.2f dB, peak %.4f, correlation %.4f',
    [AAC_FRAME_DELAY, snr, peak, rawCorr]));

  Result := (info.SampleRate = rate) and (info.Channels = 1) and
    (snr >= 45.0);
  if Result then
    Log('RESULT: PASS')
  else
    Log('RESULT: FAIL');
end;

procedure T_996_AAC_HelloWorld_Form.btnSelfTestClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    RunSelfTest;
  finally
    Screen.Cursor := crDefault;
  end;
end;

end.
