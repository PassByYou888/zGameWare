unit _990_FLAC_HelloWorld_Frm;

{ _990_FLAC_HelloWorld - the smallest complete host of GW.FLAC.

  One button runs a full encode -> decode round trip:
    * a 2 second 440 Hz stereo 16 bit WAV is generated next to the exe,
    * encoded to FLAC with the default options (level 5),
    * the FLAC header is probed and its STREAMINFO shown,
    * the stream is decoded back to a WAV and compared sample by sample
      against the original PCM.

  Files this demo uses, all in its own folder, named after the exe:
    _990_FLAC_HelloWorld_input.wav    the generated source tone
    _990_FLAC_HelloWorld_output.flac  the encoded stream
    _990_FLAC_HelloWorld_back.wav     the decoded WAV
    _990_FLAC_HelloWorld_run.log      what the memo shows
    _990_FLAC_HelloWorld_screen.png   the window, written when the demo closes

  The UI lives in the .lfm, never in code: every control and its Anchors are
  editable in the Lazarus form designer. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes,
  Forms, Controls, StdCtrls;

type
  T_990_FLAC_HelloWorld_Form = class(TForm)
    lblTitle: TLabel;
    lblAbout: TLabel;
    btnSelfTest: TButton;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnSelfTestClick(Sender: TObject);
  private
    FHeadless: Boolean;
    procedure Log(const aText: string);
    function EnsureInputWav: Boolean;
  public
    { Writes the memo content to the run log and renders the window to the
      screen shot. Called on close and by the scripted modes. }
    procedure SaveExitArtifacts;
    { Full encode / decode round trip. True when every check passed. }
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _990_FLAC_HelloWorld_Form: T_990_FLAC_HelloWorld_Form;

implementation

uses
  GW.FLAC, GW.FLAC.Types, _FLAC_Demo_Common;

{$R *.lfm}

procedure T_990_FLAC_HelloWorld_Form.FormCreate(Sender: TObject);
begin
  Caption := 'GW.FLAC Hello World';
  lblTitle.Caption := 'GW.FLAC Hello World';
  lblAbout.Caption :=
    'Purpose: smoke-test the native GW.FLAC encoder and decoder with one button.' +
    sLineBreak +
    'Click path: 1) press "Run encode / decode round trip". 2) read the log ' +
    'below: tone -> FLAC -> WAV, byte-exact PCM comparison, compression ratio ' +
    'and the window anchor check.' + sLineBreak +
    'Files stay next to this exe and use its name as prefix: _input.wav, ' +
    '_output.flac, _back.wav, _run.log, _screen.png.';

  Log('GW.FLAC ' + FLAC_LIBRARY_VERSION + ' - ' + FLAC_LIBRARY_NAME);
  EnsureInputWav;
  Log('Ready. Press the button to run the round trip.');
end;

procedure T_990_FLAC_HelloWorld_Form.Log(const aText: string);
begin
  _FLAC_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

function T_990_FLAC_HelloWorld_Form.EnsureInputWav: Boolean;
var
  wav: string;
begin
  wav := DemoFile('input', '.wav');
  Result := FileExists(wav);
  if not Result then
  begin
    Result := DemoMakeToneWav(wav, 2 * DEMO_TONE_RATE, DEMO_TONE_RATE, 2, 440, 0.5);
    if Result then
      Log('generated startup input: ' + ExtractFileName(wav));
  end;
end;

procedure T_990_FLAC_HelloWorld_Form.SaveExitArtifacts;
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

procedure T_990_FLAC_HelloWorld_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

function T_990_FLAC_HelloWorld_Form.RunSelfTest: Boolean;
var
  wavFile, flacFile, backFile: string;
  wavInfo, backInfo: TFLACWavInfo;
  streamInfo: TFLACStreamInfo;
  pcmIn, pcmOut: TFLACInt32Array;
  options: TFLACEncodeOptions;
  err, anchorReport: string;
  t0: Int64;
  i, n: Integer;
  samePcm, anchorOk: Boolean;
  rawBytes, flacBytes: Int64;
begin
  Result := False;
  samePcm := False;
  Log('--- self test ---');

  wavFile := DemoFile('input', '.wav');
  flacFile := DemoFile('output', '.flac');
  backFile := DemoFile('back', '.wav');

  if not EnsureInputWav then
  begin
    Log('could not write the startup tone.');
    Exit;
  end;
  if not FLACProbeWavFile(wavFile, wavInfo, err) then
  begin
    Log('probe input FAILED: ' + err);
    Exit;
  end;
  Log(Format('input: %d Hz, %d ch, %d bit, %d frames, %s',
    [wavInfo.SampleRate, wavInfo.Channels, wavInfo.BitsPerSample,
     wavInfo.Frames, DemoSizeText(DemoFileSize(wavFile))]));

  options := FLACDefaultEncodeOptions;
  options.CompressionLevel := 5;
  t0 := DemoTickCount;
  if not FLACEncodeWavFileEx(wavFile, flacFile, options, err) then
  begin
    Log('encode FAILED: ' + err);
    Exit;
  end;
  Log(Format('encoded level %d in %d ms -> %s',
    [options.CompressionLevel, DemoTickCount - t0, ExtractFileName(flacFile)]));

  if not FLACProbeFlacFile(flacFile, streamInfo, err) then
  begin
    Log('probe FLAC FAILED: ' + err);
    Exit;
  end;
  flacBytes := DemoFileSize(flacFile);
  rawBytes := wavInfo.DataBytes;
  if rawBytes > 0 then
    Log(Format('FLAC header: %d Hz, %d ch, %d bit, %d samples, block %d..%d, MD5 %s',
      [streamInfo.SampleRate, streamInfo.Channels, streamInfo.BitsPerSample,
       streamInfo.TotalSamples, streamInfo.MinBlockSize, streamInfo.MaxBlockSize,
       DemoMD5Hex(streamInfo.MD5)]))
  else
    Log('FLAC header: raw byte count is zero');
  if rawBytes > 0 then
    Log(Format('size: %s FLAC vs %s raw PCM = %.1f%%',
      [DemoSizeText(flacBytes), DemoSizeText(rawBytes),
       100.0 * flacBytes / rawBytes]));

  t0 := DemoTickCount;
  if not FLACDecodeToWavFile(flacFile, backFile, err) then
  begin
    Log('decode FAILED: ' + err);
    Exit;
  end;
  Log(Format('decoded in %d ms -> %s (%s)',
    [DemoTickCount - t0, ExtractFileName(backFile),
     DemoSizeText(DemoFileSize(backFile))]));

  if not FLACProbeWavFile(backFile, backInfo, err) then
  begin
    Log('probe decoded WAV FAILED: ' + err);
    Exit;
  end;
  Log(Format('decoded WAV: %d Hz, %d ch, %d bit, %d frames',
    [backInfo.SampleRate, backInfo.Channels, backInfo.BitsPerSample,
     backInfo.Frames]));

  if not FLACReadWavFile(wavFile, pcmIn, wavInfo, err) then
  begin
    Log('read input PCM FAILED: ' + err);
    Exit;
  end;
  if not FLACReadWavFile(backFile, pcmOut, backInfo, err) then
  begin
    Log('read decoded PCM FAILED: ' + err);
    Exit;
  end;

  samePcm := Length(pcmIn) = Length(pcmOut);
  n := Length(pcmIn);
  if Length(pcmOut) < n then
    n := Length(pcmOut);
  if samePcm then
    for i := 0 to n - 1 do
      if pcmIn[i] <> pcmOut[i] then
      begin
        samePcm := False;
        Break;
      end;

  if samePcm then
    Log(Format('PCM comparison: %d samples identical (bit exact)', [Length(pcmIn)]))
  else
    Log(Format('PCM comparison: MISMATCH (in %d samples, out %d samples)',
      [Length(pcmIn), Length(pcmOut)]));

  anchorOk := DemoAnchorCheck(Self, anchorReport);
  Log(anchorReport);

  Result := samePcm and anchorOk and
    (streamInfo.SampleRate = wavInfo.SampleRate) and
    (streamInfo.Channels = wavInfo.Channels) and
    (streamInfo.BitsPerSample = wavInfo.BitsPerSample) and
    (streamInfo.TotalSamples = wavInfo.Frames) and
    (flacBytes > 0) and (flacBytes < rawBytes);
  if Result then
    Log('RESULT: PASS')
  else
    Log('RESULT: CHECK (round trip, header or compression check failed)');
end;

procedure T_990_FLAC_HelloWorld_Form.btnSelfTestClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    RunSelfTest;
  finally
    Screen.Cursor := crDefault;
  end;
end;

end.
