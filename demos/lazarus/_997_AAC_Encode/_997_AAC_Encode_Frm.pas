unit _997_AAC_Encode_Frm;

{ _997_AAC_Encode - WAV to ADTS AAC encoder front end.

  The demo works on two files in its own folder, both named from the exe:
    _997_AAC_Encode_input.wav   16-bit stereo test tone, created on first start
    _997_AAC_Encode_output.aac  the encoded ADTS stream
    _997_AAC_Encode_run.log     what the memo shows
    _997_AAC_Encode_screen.png  window capture on exit

  Pressing "Encode to AAC" runs AACEncodeWavFile at the selected bitrate,
  probes the produced ADTS stream and decodes it back in memory to report the
  reconstruction SNR against the source WAV. Nothing here hides a fixed path:
  every file name is resolved from ParamStr(0). }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes,
  Forms, Controls, StdCtrls;

type
  T_997_AAC_Encode_Form = class(TForm)
    lblTitle: TLabel;
    lblAbout: TLabel;
    lblSource: TLabel;
    lblBitrate: TLabel;
    cmbBitrate: TComboBox;
    btnCreateTone: TButton;
    btnEncode: TButton;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure cmbBitrateChange(Sender: TObject);
    procedure btnCreateToneClick(Sender: TObject);
    procedure btnEncodeClick(Sender: TObject);
  private
    FHeadless: Boolean;
    FReady: Boolean;
    function InputFile: string;
    function OutputFile: string;
    function SelectedBitrateKbps: Integer;
    procedure Log(const aText: string);
    procedure RefreshSourceInfo;
    function CreateInputWav: Boolean;
    function DoEncode(out aSnrDb: Double): Boolean;
  public
    procedure SaveExitArtifacts;
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _997_AAC_Encode_Form: T_997_AAC_Encode_Form;

implementation

uses
  Math, GW.AAC.Types, GW.AAC, _AAC_Demo_Common;

{$R *.lfm}

const
  { Bitrates offered in the combo box, in the same order as its items. }
  BITRATE_CHOICES: array [0 .. 5] of Integer = (64, 96, 128, 160, 192, 256);
  TONE_RATE = 44100;
  TONE_SECONDS = 2;
  TONE_AMP = 0.45;
  AAC_FRAME_DELAY = 1024;

function T_997_AAC_Encode_Form.InputFile: string;
begin
  Result := DemoFile('input', '.wav');
end;

function T_997_AAC_Encode_Form.OutputFile: string;
begin
  Result := DemoFile('output', '.aac');
end;

function T_997_AAC_Encode_Form.SelectedBitrateKbps: Integer;
begin
  if (cmbBitrate.ItemIndex >= 0) and
    (cmbBitrate.ItemIndex <= High(BITRATE_CHOICES)) then
    Result := BITRATE_CHOICES[cmbBitrate.ItemIndex]
  else
    Result := 128;
end;

procedure T_997_AAC_Encode_Form.Log(const aText: string);
begin
  _AAC_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

procedure T_997_AAC_Encode_Form.RefreshSourceInfo;
var
  info: TAACWavInfo;
  err: string;
  bits: string;
begin
  if not FileExists(InputFile) then
  begin
    lblSource.Caption := 'Source: ' + ExtractFileName(InputFile) +
      ' (missing; a test tone will be created automatically)';
    Exit;
  end;
  if not AACProbeWavSizeFile(InputFile, info, err) then
  begin
    lblSource.Caption := 'Source: ' + ExtractFileName(InputFile) +
      ' (unreadable: ' + err + ')';
    Exit;
  end;
  if info.IsFloat then
    bits := '32-bit float'
  else
    bits := IntToStr(info.BitsPerSample) + '-bit PCM';
  lblSource.Caption := Format('Source: %s - %s, %d Hz, %d ch, %s, %d frames',
    [ExtractFileName(InputFile), DemoSizeText(DemoFileSize(InputFile)),
     info.SampleRate, info.Channels, bits, info.Frames]);
end;

function T_997_AAC_Encode_Form.CreateInputWav: Boolean;
var
  i, frames: Integer;
  pcm: array of Single;
  leftVal, rightVal: Double;
  err: string;
begin
  Result := False;
  frames := TONE_RATE * TONE_SECONDS;
  SetLength(pcm, frames * 2);
  for i := 0 to frames - 1 do
  begin
    { Two different two-partial tones keep left and right distinct so a channel
      swap would be visible in the decoded result. }
    leftVal := TONE_AMP * Sin(2 * Pi * 440.0 * i / TONE_RATE) +
      0.2 * TONE_AMP * Sin(2 * Pi * 880.0 * i / TONE_RATE);
    rightVal := TONE_AMP * Sin(2 * Pi * 660.0 * i / TONE_RATE) +
      0.2 * TONE_AMP * Sin(2 * Pi * 990.0 * i / TONE_RATE);
    pcm[i * 2] := leftVal;
    pcm[i * 2 + 1] := rightVal;
  end;
  if not AACWriteWavFile(InputFile, pcm, TONE_RATE, 2, err) then
  begin
    Log('create input FAILED: ' + err);
    Exit;
  end;
  Log(Format('created %s (%s, %d frames, %d Hz, 2 ch)',
    [ExtractFileName(InputFile), DemoSizeText(DemoFileSize(InputFile)),
     frames, TONE_RATE]));
  Result := True;
end;

procedure T_997_AAC_Encode_Form.FormCreate(Sender: TObject);
begin
  Caption := 'GW.AAC Encode';
  lblTitle.Caption := 'GW.AAC Encode';
  lblAbout.Caption :=
    AAC_LIBRARY_NAME + ', version ' + AAC_LIBRARY_VERSION + sLineBreak +
    'Encodes a 16-bit PCM WAV (mono or stereo, any standard AAC rate) into an ADTS AAC-LC stream.';

  { Create the input file once if the folder was copied without it. }
  if not FileExists(InputFile) then
  begin
    if not CreateInputWav then
      Log('cannot prepare input WAV');
  end;
  RefreshSourceInfo;
  Log('Ready. Input: ' + ExtractFileName(InputFile) +
    ', bitrate: ' + IntToStr(SelectedBitrateKbps) + ' kbps.');
  FReady := True;
end;

procedure T_997_AAC_Encode_Form.cmbBitrateChange(Sender: TObject);
begin
  if not FReady then
    Exit;
  Log(Format('Bitrate changed to %d kbps.', [SelectedBitrateKbps]));
end;

procedure T_997_AAC_Encode_Form.btnCreateToneClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    CreateInputWav;
    RefreshSourceInfo;
  finally
    Screen.Cursor := crDefault;
  end;
end;

function T_997_AAC_Encode_Form.DoEncode(out aSnrDb: Double): Boolean;
var
  output, err: string;
  info: TAACStreamInfo;
  srcInfo: TAACWavInfo;
  src, dec: TAACFloatArray;
  decStream: TAACStreamInfo;
  frames, i, n, shift, bitrate: Integer;
  totalSamples: Int64;
  sig, noi, d, peak, duration, avgKbps: Double;
  t0: Int64;
  ok: Boolean;
begin
  Result := False;
  aSnrDb := 0;
  if not FileExists(InputFile) then
  begin
    Log('encode FAILED: missing input ' + ExtractFileName(InputFile));
    Exit;
  end;
  bitrate := SelectedBitrateKbps;
  output := OutputFile;
  Log('--- encode ---');
  Log(Format('input: %s, target %d kbps', [ExtractFileName(InputFile), bitrate]));
  t0 := DemoTickCount;
  if not AACEncodeWavFile(InputFile, output, bitrate, err) then
  begin
    Log('encode FAILED: ' + err);
    Exit;
  end;
  Log(Format('wrote %s (%s) in %d ms', [ExtractFileName(output),
    DemoSizeText(DemoFileSize(output)), DemoTickCount - t0]));

  if not AACProbeAdtsFile(output, info, err) then
  begin
    Log('probe FAILED: ' + err);
    Exit;
  end;
  duration := info.FrameCount * 1024.0 / info.SampleRate;
  if (duration > 0) and (info.TotalBytes > 0) then
    avgKbps := info.TotalBytes * 8.0 / duration / 1000.0
  else
    avgKbps := 0;
  Log(Format('probe: %d frames, profile %d, %d Hz, %d ch, frame bytes %d..%d, CRC %s',
    [info.FrameCount, info.Profile, info.SampleRate, info.Channels,
     info.MinFrameBytes, info.MaxFrameBytes,
     BoolToStr(info.HasCRC, 'yes', 'no')]));
  Log(Format('stream: %.2f s of decoded samples, average %.1f kbps',
    [duration, avgKbps]));
  if info.FrameCount <= 0 then
  begin
    Log('probe FAILED: stream has no frames');
    Exit;
  end;

  { Decode the produced stream back into memory to measure the result. }
  if not AACProbeWavSizeFile(InputFile, srcInfo, err) then
  begin
    Log('source probe FAILED: ' + err);
    Exit;
  end;
  SetLength(src, srcInfo.Frames * srcInfo.Channels);
  if not AACReadWavFile(InputFile, src, srcInfo, err) then
  begin
    Log('source read FAILED: ' + err);
    Exit;
  end;
  SetLength(dec, 0);
  if not AACDecodeToPcmFile(output, dec, decStream, err) then
  begin
    Log('verify decode FAILED: ' + err);
    Exit;
  end;
  shift := AAC_FRAME_DELAY * srcInfo.Channels;
  frames := srcInfo.Frames;
  if (Length(dec) - shift) div srcInfo.Channels < frames then
    frames := (Length(dec) - shift) div srcInfo.Channels;
  n := frames * srcInfo.Channels;
  if (n <= 0) or (decStream.SampleRate <> srcInfo.SampleRate) or
    (decStream.Channels <> srcInfo.Channels) then
  begin
    Log(Format('verify FAILED: format mismatch: decoded %d Hz %d ch, source %d Hz %d ch',
      [decStream.SampleRate, decStream.Channels, srcInfo.SampleRate,
       srcInfo.Channels]));
    Exit;
  end;
  sig := 0;
  noi := 0;
  peak := 0;
  for i := 0 to n - 1 do
  begin
    d := src[i] - dec[shift + i];
    sig := sig + Sqr(src[i]);
    noi := noi + Sqr(d);
    if Abs(dec[shift + i]) > peak then
      peak := Abs(dec[shift + i]);
  end;
  if (sig <= 1e-20) or (noi <= 1e-30) then
  begin
    Log('verify FAILED: silent source or decoded signal');
    Exit;
  end;
  aSnrDb := 10 * Ln(sig / noi) / Ln(10);
  Log(Format('verify: decoded %d frames (%d Hz, %d ch), SNR %.2f dB, peak %.4f',
    [Length(dec) div srcInfo.Channels, decStream.SampleRate,
     decStream.Channels, aSnrDb, peak]));
  ok := aSnrDb >= 40.0;
  Result := ok;
  if ok then
    Log('RESULT: PASS')
  else
    Log('RESULT: FAIL (SNR below 40 dB)');
end;

procedure T_997_AAC_Encode_Form.btnEncodeClick(Sender: TObject);
var
  snr: Double;
begin
  Screen.Cursor := crHourGlass;
  try
    DoEncode(snr);
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure T_997_AAC_Encode_Form.SaveExitArtifacts;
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

procedure T_997_AAC_Encode_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

function T_997_AAC_Encode_Form.RunSelfTest: Boolean;
var
  snr: Double;
begin
  if not FileExists(InputFile) and not CreateInputWav then
  begin
    Result := False;
    Exit;
  end;
  RefreshSourceInfo;
  Result := DoEncode(snr) and (snr >= 40.0);
end;

end.
