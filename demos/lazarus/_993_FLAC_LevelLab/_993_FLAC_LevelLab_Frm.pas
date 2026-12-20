unit _993_FLAC_LevelLab_Frm;

{ _993_FLAC_LevelLab - sweep the GW.FLAC encoder across compression levels 0..8.

  For each level the demo encodes the same interleaved PCM into a memory
  stream, decodes it back with FLACDecodeStreamToPcm and compares every sample
  with the source. The log table shows bytes, percentage of raw PCM, elapsed
  milliseconds and the round trip result. The smallest verified stream is
  written to <exe>_best.flac next to the exe.

  The UI is defined in the .lfm resource and all files live next to the exe. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes,
  Forms, Controls, StdCtrls;

type
  T_993_FLAC_LevelLab_Form = class(TForm)
    lblTitle: TLabel;
    lblAbout: TLabel;
    lblInput: TLabel;
    edtInput: TEdit;
    btnRun: TButton;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnRunClick(Sender: TObject);
  private
    FHeadless: Boolean;
    FBusy: Boolean;
    procedure Log(const aText: string);
    function GenerateStartupInput(aForce: Boolean): Boolean;
    function LocalPath(const aName: string; out aPath, aError: string): Boolean;
  public
    procedure SaveExitArtifacts;
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _993_FLAC_LevelLab_Form: T_993_FLAC_LevelLab_Form;

implementation

uses
  GW.FLAC, GW.FLAC.Types, _FLAC_Demo_Common;

{$R *.lfm}

procedure T_993_FLAC_LevelLab_Form.FormCreate(Sender: TObject);
begin
  Caption := 'GW.FLAC Level Lab';
  lblTitle.Caption := 'GW.FLAC Compression Level Lab';
  lblAbout.Caption :=
    'Purpose: sweep compression levels 0..8 on one multi-tone WAV, encode each ' +
    'level in memory, decode back and verify bit-exact PCM and STREAMINFO.' +
    sLineBreak +
    'Click path: 1) keep or edit the bare Input WAV name (it lives in this ' +
    'exe folder). 2) press "Run levels 0..8". 3) read the table below: bytes, ' +
    'ratio, time and round trip per level. The best stream is saved as _best.flac.' +
    sLineBreak +
    'Files use this exe name as prefix: _input.wav, _best.flac, _run.log, _screen.png.';

  edtInput.Text := ExtractFileName(DemoFile('input', '.wav'));
  Log('GW.FLAC ' + FLAC_LIBRARY_VERSION + ' - ' + FLAC_LIBRARY_NAME);
  GenerateStartupInput(False);
  Log('Ready. Press "Run levels 0..8".');
end;

procedure T_993_FLAC_LevelLab_Form.Log(const aText: string);
begin
  _FLAC_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

function T_993_FLAC_LevelLab_Form.GenerateStartupInput(aForce: Boolean): Boolean;
var
  wav: string;
begin
  wav := DemoFile('input', '.wav');
  if FileExists(wav) and not aForce then
  begin
    Result := True;
    Exit;
  end;
  Result := DemoMakeMultiToneWav(wav, DEMO_TONE_RATE, DEMO_TONE_RATE, 2);
  if Result then
    Log('generated test input: ' + ExtractFileName(wav) +
      ' (' + DemoSizeText(DemoFileSize(wav)) + ')')
  else
    Log('FAILED to generate test input: ' + ExtractFileName(wav));
end;

function T_993_FLAC_LevelLab_Form.LocalPath(const aName: string;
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

procedure T_993_FLAC_LevelLab_Form.SaveExitArtifacts;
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

procedure T_993_FLAC_LevelLab_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

function T_993_FLAC_LevelLab_Form.RunSelfTest: Boolean;
var
  wavPath, bestPath, err, anchorReport: string;
  wavInfo: TFLACWavInfo;
  srcPcm, decPcm: TFLACInt32Array;
  streamInfo: TFLACStreamInfo;
  options: TFLACEncodeOptions;
  ms: TMemoryStream;
  bestData: TBytes;
  fs: TFileStream;
  level, i, n, passed, bestLevel: Integer;
  t0, rawBytes, bytes, bestBytes: Int64;
  samePcm, headerOk, allOk, anchorOk: Boolean;
  ratio: Double;
  passText: string;
begin
  Result := False;
  passed := 0;
  bestLevel := -1;
  bestBytes := 0;
  allOk := True;
  anchorOk := False;
  Log('--- self test ---');

  if not LocalPath(edtInput.Text, wavPath, err) then
  begin
    Log('FAILED input name: ' + err);
    Exit;
  end;
  if SameText(ExtractFileName(wavPath), ExtractFileName(DemoFile('input', '.wav'))) and
     not FileExists(wavPath) then
  begin
    if not GenerateStartupInput(False) then
      Exit;
  end;
  if not FileExists(wavPath) then
  begin
    Log('FAILED input WAV not found in this folder: ' +
      ExtractFileName(wavPath));
    Exit;
  end;

  if not FLACReadWavFile(wavPath, srcPcm, wavInfo, err) then
  begin
    Log('FAILED read input WAV: ' + err);
    Exit;
  end;
  rawBytes := wavInfo.DataBytes;
  Log(Format('input: %s, %d Hz, %d ch, %d bit, %d frames, %s raw PCM',
    [ExtractFileName(wavPath), wavInfo.SampleRate, wavInfo.Channels,
     wavInfo.BitsPerSample, wavInfo.Frames, DemoSizeText(rawBytes)]));
  if (wavInfo.Frames <= 0) or (wavInfo.Channels <= 0) or (rawBytes <= 0) then
  begin
    Log('FAILED input WAV has no PCM data');
    Exit;
  end;

  for level := 0 to 8 do
  begin
    ms := TMemoryStream.Create;
    try
      options := FLACDefaultEncodeOptions;
      options.CompressionLevel := level;
      options.BlockSize := 0;
      options.WriteVorbisComment := True;
      t0 := DemoTickCount;
      if not FLACEncodePcmStream(srcPcm, wavInfo.Frames, wavInfo.SampleRate,
        wavInfo.Channels, wavInfo.BitsPerSample, ms, options, err) then
      begin
        Log(Format('L%d: ENCODE FAILED: %s', [level, err]));
        allOk := False;
        Continue;
      end;
      bytes := ms.Size;
      ms.Position := 0;
      samePcm := FLACDecodeStreamToPcm(ms, decPcm, streamInfo, err);
      if not samePcm then
        Log(Format('L%d: DECODE FAILED: %s', [level, err]))
      else
      begin
        headerOk :=
          (streamInfo.SampleRate = wavInfo.SampleRate) and
          (streamInfo.Channels = wavInfo.Channels) and
          (streamInfo.BitsPerSample = wavInfo.BitsPerSample) and
          (streamInfo.TotalSamples = wavInfo.Frames);
        samePcm := headerOk and (Length(decPcm) = Length(srcPcm));
        n := Length(srcPcm);
        if Length(decPcm) < n then
          n := Length(decPcm);
        if samePcm then
          for i := 0 to n - 1 do
            if srcPcm[i] <> decPcm[i] then
            begin
              samePcm := False;
              Break;
            end;
      end;

      if rawBytes > 0 then
        ratio := 100.0 * bytes / rawBytes
      else
        ratio := 0;
      if samePcm then
        passText := 'PASS'
      else
        passText := 'FAIL';
      Log(Format('L%d: %7d bytes  %5.1f%%  %5d ms  roundtrip=%s',
        [level, bytes, ratio, DemoTickCount - t0, passText]));

      if samePcm then
      begin
        Inc(passed);
        if (bestLevel < 0) or (bytes < bestBytes) then
        begin
          bestLevel := level;
          bestBytes := bytes;
          SetLength(bestData, bytes);
          if bytes > 0 then
          begin
            ms.Position := 0;
            ms.ReadBuffer(bestData[0], bytes);
          end;
        end;
      end
      else
        allOk := False;
    finally
      ms.Free;
    end;
    if not FHeadless then
    begin
      memoLog.Update;
      Application.ProcessMessages;
    end;
  end;

  Log(Format('levels verified: %d of 9, best level %d at %d bytes (%.1f%% of raw)',
    [passed, bestLevel, bestBytes, 100.0 * bestBytes / rawBytes]));

  if bestLevel >= 0 then
  begin
    bestPath := DemoFile('best', '.flac');
    fs := TFileStream.Create(bestPath, fmCreate);
    try
      if Length(bestData) > 0 then
        fs.WriteBuffer(bestData[0], Length(bestData));
    finally
      fs.Free;
    end;
    if FLACProbeFlacFile(bestPath, streamInfo, err) then
      Log(Format('saved best stream: %s (%s), MD5 %s',
        [ExtractFileName(bestPath), DemoSizeText(DemoFileSize(bestPath)),
         FLACMD5Hex(streamInfo.MD5)]))
    else
    begin
      Log('FAILED probe saved best stream: ' + err);
      allOk := False;
    end;
  end
  else
    allOk := False;

  anchorOk := DemoAnchorCheck(Self, anchorReport);
  Log(anchorReport);

  Result := allOk and (passed = 9) and (bestLevel >= 0) and
    (bestBytes > 0) and (bestBytes < rawBytes) and anchorOk;
  if Result then
    Log('RESULT: PASS')
  else
    Log('RESULT: CHECK (level sweep, verification or anchor check failed)');
end;

procedure T_993_FLAC_LevelLab_Form.btnRunClick(Sender: TObject);
begin
  if FBusy then
    Exit;
  FBusy := True;
  btnRun.Enabled := False;
  Screen.Cursor := crHourGlass;
  try
    RunSelfTest;
  finally
    Screen.Cursor := crDefault;
    btnRun.Enabled := True;
    FBusy := False;
  end;
end;

end.
