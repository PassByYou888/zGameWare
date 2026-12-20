unit _991_FLAC_Encode_Frm;

{ _991_FLAC_Encode - a FLAC encoder workbench built on GW.FLAC.

  What the user can do:
    * pick a WAV file that lives next to the exe,
    * choose the compression level (0..8) and the block size,
    * encode to a FLAC file in the same folder,
    * read the STREAMINFO, the size ratio and a bit-exact memory round trip.

  All file names entered in the UI must be bare names; the demo rejects any
  path delimiter so the exe can be copied anywhere together with its files.
  The window layout and every Anchors value live in the .lfm resource. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes,
  Forms, Controls, StdCtrls;

type
  T_991_FLAC_Encode_Form = class(TForm)
    lblTitle: TLabel;
    lblAbout: TLabel;
    lblInput: TLabel;
    edtInput: TEdit;
    lblOutput: TLabel;
    edtOutput: TEdit;
    lblLevel: TLabel;
    cboLevel: TComboBox;
    lblBlock: TLabel;
    cboBlock: TComboBox;
    chkVorbis: TCheckBox;
    btnGenerate: TButton;
    btnEncode: TButton;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnGenerateClick(Sender: TObject);
    procedure btnEncodeClick(Sender: TObject);
  private
    FHeadless: Boolean;
    procedure Log(const aText: string);
    procedure FillCombos;
    function GenerateStartupInput(aForce: Boolean): Boolean;
    function LocalPath(const aName: string; out aPath, aError: string): Boolean;
    function SelectedBlockSize: Integer;
  public
    procedure SaveExitArtifacts;
    { Runs Generate (if needed), Encode and the full verification chain. }
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _991_FLAC_Encode_Form: T_991_FLAC_Encode_Form;

implementation

uses
  GW.FLAC, GW.FLAC.Types, _FLAC_Demo_Common;

{$R *.lfm}

procedure T_991_FLAC_Encode_Form.FormCreate(Sender: TObject);
begin
  Caption := 'GW.FLAC Encode';
  lblTitle.Caption := 'GW.FLAC Encode Workbench';
  lblAbout.Caption :=
    'Purpose: encode a PCM WAV file into native FLAC, then verify the stream ' +
    'by probing STREAMINFO and decoding it back for a bit-exact PCM compare.' +
    sLineBreak +
    'Click path: 1) keep or edit the bare Input WAV and Output FLAC names ' +
    '(both live in this exe folder). 2) pick a compression level 0..8 and a ' +
    'block size. 3) press "Encode WAV to FLAC". 4) read the log below.' +
    sLineBreak +
    'Files use this exe name as prefix: _input.wav, _output.flac, _run.log, ' +
    '_screen.png. "Regenerate test tone" recreates the startup WAV.';

  FillCombos;
  edtInput.Text := ExtractFileName(DemoFile('input', '.wav'));
  edtOutput.Text := ExtractFileName(DemoFile('output', '.flac'));

  Log('GW.FLAC ' + FLAC_LIBRARY_VERSION + ' - ' + FLAC_LIBRARY_NAME);
  GenerateStartupInput(False);
  Log('Ready. Choose a level and press "Encode WAV to FLAC".');
end;

procedure T_991_FLAC_Encode_Form.FillCombos;
var
  i: Integer;
  suffix: string;
begin
  cboLevel.Items.Clear;
  for i := 0 to 8 do
  begin
    if i = 5 then
      suffix := ' (default)'
    else
      suffix := '';
    cboLevel.Items.Add(Format('Level %d%s', [i, suffix]));
  end;
  cboLevel.ItemIndex := 5;

  cboBlock.Items.Clear;
  cboBlock.Items.Add('Auto (4096)');
  cboBlock.Items.Add('1152');
  cboBlock.Items.Add('4096');
  cboBlock.Items.Add('4608');
  cboBlock.Items.Add('8192');
  cboBlock.Items.Add('16384');
  cboBlock.ItemIndex := 0;
end;

procedure T_991_FLAC_Encode_Form.Log(const aText: string);
begin
  _FLAC_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

function T_991_FLAC_Encode_Form.GenerateStartupInput(aForce: Boolean): Boolean;
var
  wav: string;
begin
  wav := DemoFile('input', '.wav');
  if FileExists(wav) and not aForce then
  begin
    Result := True;
    Exit;
  end;
  { A three sine mix gives the predictor and Rice coder real structure. }
  Result := DemoMakeMultiToneWav(wav, 2 * DEMO_TONE_RATE, DEMO_TONE_RATE, 2);
  if Result then
    Log('generated test input: ' + ExtractFileName(wav) +
      ' (' + DemoSizeText(DemoFileSize(wav)) + ')')
  else
    Log('FAILED to generate test input: ' + ExtractFileName(wav));
end;

function T_991_FLAC_Encode_Form.LocalPath(const aName: string;
  out aPath, aError: string): Boolean;
var
  n: string;
begin
  Result := False;
  aPath := '';
  aError := '';
  n := Trim(aName);
  if n = '' then
  begin
    aError := 'file name is empty';
    Exit;
  end;
  if (n = '.') or (n = '..') or (Pos('\', n) > 0) or (Pos('/', n) > 0) or
     (Pos(':', n) > 0) then
  begin
    aError := 'enter a bare file name in this exe folder (no path): ' + n;
    Exit;
  end;
  if ExtractFileName(n) <> n then
  begin
    aError := 'enter a bare file name without a directory: ' + n;
    Exit;
  end;
  aPath := DemoDir + n;
  Result := True;
end;

function T_991_FLAC_Encode_Form.SelectedBlockSize: Integer;
begin
  case cboBlock.ItemIndex of
    1: Result := 1152;
    2: Result := 4096;
    3: Result := 4608;
    4: Result := 8192;
    5: Result := 16384;
  else
    Result := 0;
  end;
end;

procedure T_991_FLAC_Encode_Form.SaveExitArtifacts;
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

procedure T_991_FLAC_Encode_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

function T_991_FLAC_Encode_Form.RunSelfTest: Boolean;
var
  wavPath, flacPath, err, anchorReport: string;
  wavInfo: TFLACWavInfo;
  streamInfo, decInfo: TFLACStreamInfo;
  pcmIn, pcmOut: TFLACInt32Array;
  options: TFLACEncodeOptions;
  t0, flacBytes, rawBytes: Int64;
  level, i, n: Integer;
  samePcm, headerOk, anchorOk, compressed: Boolean;
  blockText, vorbisText, headerText: string;

  procedure Failure(const aMessage: string);
  begin
    Log('FAILED: ' + aMessage);
  end;

begin
  Result := False;
  samePcm := False;
  headerOk := False;
  anchorOk := False;
  compressed := False;
  Log('--- self test ---');

  if not LocalPath(edtInput.Text, wavPath, err) then
  begin
    Failure('input name: ' + err);
    Exit;
  end;
  if not LocalPath(edtOutput.Text, flacPath, err) then
  begin
    Failure('output name: ' + err);
    Exit;
  end;

  { If the default startup file was removed, recreate it before probing. }
  if SameText(ExtractFileName(wavPath), ExtractFileName(DemoFile('input', '.wav'))) and
     not FileExists(wavPath) then
  begin
    if not GenerateStartupInput(False) then
      Exit;
  end;

  if not FileExists(wavPath) then
  begin
    Failure('input WAV not found in this folder: ' + ExtractFileName(wavPath));
    Exit;
  end;

  if not FLACProbeWavFile(wavPath, wavInfo, err) then
  begin
    Failure('probe input: ' + err);
    Exit;
  end;
  Log(Format('input: %s, %d Hz, %d ch, %d bit, %d frames, %s',
    [ExtractFileName(wavPath), wavInfo.SampleRate, wavInfo.Channels,
     wavInfo.BitsPerSample, wavInfo.Frames, DemoSizeText(DemoFileSize(wavPath))]));

  level := cboLevel.ItemIndex;
  if level < 0 then
    level := 5;
  options := FLACDefaultEncodeOptions;
  options.CompressionLevel := level;
  options.BlockSize := SelectedBlockSize;
  options.WriteVorbisComment := chkVorbis.Checked;
  if options.BlockSize = 0 then
    blockText := 'auto 4096'
  else
    blockText := IntToStr(options.BlockSize);
  if options.WriteVorbisComment then
    vorbisText := 'on'
  else
    vorbisText := 'off';
  Log(Format('options: level %d, block %s, VORBIS_COMMENT %s',
    [level, blockText, vorbisText]));

  t0 := DemoTickCount;
  if not FLACEncodeWavFileEx(wavPath, flacPath, options, err) then
  begin
    Failure('encode: ' + err);
    Exit;
  end;
  Log(Format('encoded in %d ms -> %s (%s)',
    [DemoTickCount - t0, ExtractFileName(flacPath),
     DemoSizeText(DemoFileSize(flacPath))]));

  if not FLACProbeFlacFile(flacPath, streamInfo, err) then
  begin
    Failure('probe FLAC: ' + err);
    Exit;
  end;
  flacBytes := DemoFileSize(flacPath);
  rawBytes := wavInfo.DataBytes;
  Log(Format('FLAC STREAMINFO: %d Hz, %d ch, %d bit, %d samples, block %d..%d, MD5 %s',
    [streamInfo.SampleRate, streamInfo.Channels, streamInfo.BitsPerSample,
     streamInfo.TotalSamples, streamInfo.MinBlockSize, streamInfo.MaxBlockSize,
     FLACMD5Hex(streamInfo.MD5)]));
  if rawBytes > 0 then
  begin
    compressed := (flacBytes > 0) and (flacBytes < rawBytes);
    Log(Format('size: %s FLAC vs %s raw PCM = %.1f%%',
      [DemoSizeText(flacBytes), DemoSizeText(rawBytes),
       100.0 * flacBytes / rawBytes]));
  end;

  if not FLACReadWavFile(wavPath, pcmIn, wavInfo, err) then
  begin
    Failure('read input PCM: ' + err);
    Exit;
  end;
  if not FLACDecodeFileToPcm(flacPath, pcmOut, decInfo, err) then
  begin
    Failure('decode verify: ' + err);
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
    Log(Format('round trip: %d samples identical (bit exact)', [Length(pcmIn)]))
  else
    Log(Format('round trip: MISMATCH (in %d samples, out %d samples)',
      [Length(pcmIn), Length(pcmOut)]));

  headerOk :=
    (streamInfo.SampleRate = wavInfo.SampleRate) and
    (streamInfo.Channels = wavInfo.Channels) and
    (streamInfo.BitsPerSample = wavInfo.BitsPerSample) and
    (streamInfo.TotalSamples = wavInfo.Frames) and
    (decInfo.SampleRate = wavInfo.SampleRate) and
    (decInfo.Channels = wavInfo.Channels) and
    (decInfo.BitsPerSample = wavInfo.BitsPerSample) and
    (decInfo.TotalSamples = wavInfo.Frames);
  if headerOk then
    headerText := 'PASS'
  else
    headerText := 'FAIL';
  Log('header check: ' + headerText);

  anchorOk := DemoAnchorCheck(Self, anchorReport);
  Log(anchorReport);

  Result := samePcm and headerOk and compressed and anchorOk;
  if Result then
    Log('RESULT: PASS')
  else
    Log('RESULT: CHECK (round trip, header, compression or anchor check failed)');
end;

procedure T_991_FLAC_Encode_Form.btnGenerateClick(Sender: TObject);
begin
  edtInput.Text := ExtractFileName(DemoFile('input', '.wav'));
  edtOutput.Text := ExtractFileName(DemoFile('output', '.flac'));
  Screen.Cursor := crHourGlass;
  try
    GenerateStartupInput(True);
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure T_991_FLAC_Encode_Form.btnEncodeClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    RunSelfTest;
  finally
    Screen.Cursor := crDefault;
  end;
end;

end.
