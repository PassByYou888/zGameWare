unit _998_AAC_Decode_Frm;

{ _998_AAC_Decode - ADTS AAC stream inspector and WAV decoder demo.

  Files used, all next to the exe and named from it:
    _998_AAC_Decode_input.aac   ADTS stream; a stereo test tone is encoded on
                                first start when the file is absent
    _998_AAC_Decode_output.wav  decoded 16-bit PCM
    _998_AAC_Decode_run.log     what the memo shows
    _998_AAC_Decode_screen.png  window capture on exit

  "Probe ADTS stream" only reads headers and reports frame statistics.
  "Decode to WAV" calls AACDecodeWavFile and then reports the PCM properties
  and peak level of the written WAV. The first 1024 decoded frames are the
  priming delay of an ADTS AAC encoder and are kept, because a generic ADTS
  file has no gapless metadata that would say how much to trim. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes,
  Forms, Controls, StdCtrls;

type
  T_998_AAC_Decode_Form = class(TForm)
    lblTitle: TLabel;
    lblAbout: TLabel;
    lblInput: TLabel;
    btnProbe: TButton;
    btnDecode: TButton;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnProbeClick(Sender: TObject);
    procedure btnDecodeClick(Sender: TObject);
  private
    FHeadless: Boolean;
    function InputFile: string;
    function OutputFile: string;
    procedure Log(const aText: string);
    procedure RefreshInputInfo;
    function CreateInputAac: Boolean;
    function DoProbe: Boolean;
    function DoDecode: Boolean;
  public
    procedure SaveExitArtifacts;
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _998_AAC_Decode_Form: T_998_AAC_Decode_Form;

implementation

uses
  Math, GW.AAC.Types, GW.AAC, _AAC_Demo_Common;

{$R *.lfm}

const
  TONE_RATE = 44100;
  TONE_SECONDS = 2;
  TONE_BITRATE = 128;
  TONE_AMP = 0.45;
  AAC_FRAME_DELAY = 1024;

function T_998_AAC_Decode_Form.InputFile: string;
begin
  Result := DemoFile('input', '.aac');
end;

function T_998_AAC_Decode_Form.OutputFile: string;
begin
  Result := DemoFile('output', '.wav');
end;

procedure T_998_AAC_Decode_Form.Log(const aText: string);
begin
  _AAC_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

procedure T_998_AAC_Decode_Form.RefreshInputInfo;
var
  info: TAACStreamInfo;
  err: string;
begin
  if not FileExists(InputFile) then
  begin
    lblInput.Caption := 'Input: ' + ExtractFileName(InputFile) + ' (missing)';
    Exit;
  end;
  if not AACProbeAdtsFile(InputFile, info, err) then
  begin
    lblInput.Caption := 'Input: ' + ExtractFileName(InputFile) +
      ' (not a valid ADTS stream: ' + err + ')';
    Exit;
  end;
  lblInput.Caption := Format('Input: %s - %s, %d ADTS frames, %d Hz, %d ch, %.2f s',
    [ExtractFileName(InputFile), DemoSizeText(DemoFileSize(InputFile)),
     info.FrameCount, info.SampleRate, info.Channels,
     info.FrameCount * 1024.0 / info.SampleRate]);
end;

function T_998_AAC_Decode_Form.CreateInputAac: Boolean;
var
  i, frames: Integer;
  pcm: array of Single;
  ms: TMemoryStream;
  err: string;
begin
  Result := False;
  frames := TONE_RATE * TONE_SECONDS;
  SetLength(pcm, frames * 2);
  for i := 0 to frames - 1 do
  begin
    pcm[i * 2] := TONE_AMP * Sin(2 * Pi * 440.0 * i / TONE_RATE) +
      0.2 * TONE_AMP * Sin(2 * Pi * 880.0 * i / TONE_RATE);
    pcm[i * 2 + 1] := TONE_AMP * Sin(2 * Pi * 660.0 * i / TONE_RATE) +
      0.2 * TONE_AMP * Sin(2 * Pi * 990.0 * i / TONE_RATE);
  end;
  ms := TMemoryStream.Create;
  try
    if not AACEncodePcm(@pcm[0], frames, TONE_RATE, 2, TONE_BITRATE, ms, err) then
    begin
      Log('create input FAILED: ' + err);
      Exit;
    end;
    ms.SaveToFile(InputFile);
  finally
    ms.Free;
  end;
  Log(Format('created %s (%s, %d frames, %d Hz, 2 ch, %d kbps)',
    [ExtractFileName(InputFile), DemoSizeText(DemoFileSize(InputFile)),
     frames, TONE_RATE, TONE_BITRATE]));
  Result := True;
end;

procedure T_998_AAC_Decode_Form.FormCreate(Sender: TObject);
begin
  Caption := 'GW.AAC Decode';
  lblTitle.Caption := 'GW.AAC Decode';
  lblAbout.Caption :=
    AAC_LIBRARY_NAME + ', version ' + AAC_LIBRARY_VERSION + sLineBreak +
    'Decodes ADTS AAC-LC streams (mono or stereo, any standard AAC rate) to 16-bit PCM WAV.';

  if not FileExists(InputFile) then
  begin
    if not CreateInputAac then
      Log('cannot prepare input AAC');
  end;
  RefreshInputInfo;
  Log('Ready. Input: ' + ExtractFileName(InputFile) + '.');
end;

function T_998_AAC_Decode_Form.DoProbe: Boolean;
var
  info: TAACStreamInfo;
  err: string;
  duration, avgKbps: Double;
begin
  Result := False;
  Log('--- probe ---');
  if not FileExists(InputFile) then
  begin
    Log('probe FAILED: missing input ' + ExtractFileName(InputFile));
    Exit;
  end;
  if not AACProbeAdtsFile(InputFile, info, err) then
  begin
    Log('probe FAILED: ' + err);
    Exit;
  end;
  duration := info.FrameCount * 1024.0 / info.SampleRate;
  if (duration > 0) and (info.TotalBytes > 0) then
    avgKbps := info.TotalBytes * 8.0 / duration / 1000.0
  else
    avgKbps := 0;
  Log(Format('file: %s, %s, %d bytes', [ExtractFileName(InputFile),
    DemoSizeText(DemoFileSize(InputFile)), info.TotalBytes]));
  Log(Format('format: object type %d (ADTS profile %d), %d Hz (index %d), %d ch',
    [info.ObjectType, info.Profile, info.SampleRate, info.SampleRateIndex,
     info.Channels]));
  Log(Format('frames: %d, frame bytes %d..%d, average %.1f bytes, CRC %s',
    [info.FrameCount, info.MinFrameBytes, info.MaxFrameBytes,
     (info.MinFrameBytes + info.MaxFrameBytes) / 2.0,
     BoolToStr(info.HasCRC, 'yes', 'no')]));
  Log(Format('duration: %.3f s (frames x 1024 samples), average bitrate %.1f kbps',
    [duration, avgKbps]));
  Result := info.FrameCount > 0;
  if Result then
    Log('probe: PASS')
  else
    Log('probe: FAIL (no frames)');
end;

function T_998_AAC_Decode_Form.DoDecode: Boolean;
var
  err: string;
  decodedFrames: Int64;
  wavInfo: TAACWavInfo;
  pcm: TAACFloatArray;
  i: Integer;
  peak, sumSq, rms: Double;
  t0: Int64;
begin
  Result := False;
  Log('--- decode ---');
  if not FileExists(InputFile) then
  begin
    Log('decode FAILED: missing input ' + ExtractFileName(InputFile));
    Exit;
  end;
  t0 := DemoTickCount;
  decodedFrames := 0;
  if not AACDecodeWavFile(InputFile, OutputFile, decodedFrames, err) then
  begin
    Log('decode FAILED: ' + err);
    Exit;
  end;
  Log(Format('wrote %s (%s) in %d ms, %d frames returned by decoder',
    [ExtractFileName(OutputFile), DemoSizeText(DemoFileSize(OutputFile)),
     DemoTickCount - t0, decodedFrames]));

  if not AACProbeWavSizeFile(OutputFile, wavInfo, err) then
  begin
    Log('output probe FAILED: ' + err);
    Exit;
  end;
  SetLength(pcm, wavInfo.Frames * wavInfo.Channels);
  if not AACReadWavFile(OutputFile, pcm, wavInfo, err) then
  begin
    Log('output read FAILED: ' + err);
    Exit;
  end;
  peak := 0;
  sumSq := 0;
  for i := 0 to Length(pcm) - 1 do
  begin
    if Abs(pcm[i]) > peak then
      peak := Abs(pcm[i]);
    sumSq := sumSq + Sqr(pcm[i]);
  end;
  if Length(pcm) > 0 then
    rms := Sqrt(sumSq / Length(pcm))
  else
    rms := 0;
  Log(Format('output: %d frames, %d Hz, %d ch, %d-bit PCM, %.3f s',
    [wavInfo.Frames, wavInfo.SampleRate, wavInfo.Channels,
     wavInfo.BitsPerSample, wavInfo.Frames / wavInfo.SampleRate]));
  Log(Format('level: peak %.4f, RMS %.4f; first %d frames are encoder priming delay',
    [peak, rms, AAC_FRAME_DELAY]));
  Result := (wavInfo.Frames > AAC_FRAME_DELAY) and (peak > 0.1) and (peak <= 1.0);
  if Result then
    Log('RESULT: PASS')
  else
    Log('RESULT: FAIL');
end;

procedure T_998_AAC_Decode_Form.btnProbeClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    DoProbe;
    RefreshInputInfo;
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure T_998_AAC_Decode_Form.btnDecodeClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    DoDecode;
    RefreshInputInfo;
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure T_998_AAC_Decode_Form.SaveExitArtifacts;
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

procedure T_998_AAC_Decode_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

function T_998_AAC_Decode_Form.RunSelfTest: Boolean;
begin
  if not FileExists(InputFile) and not CreateInputAac then
  begin
    Result := False;
    Exit;
  end;
  RefreshInputInfo;
  Result := DoProbe and DoDecode and FileExists(OutputFile);
end;

end.
