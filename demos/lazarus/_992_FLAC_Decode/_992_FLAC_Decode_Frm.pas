unit _992_FLAC_Decode_Frm;

{ _992_FLAC_Decode - a FLAC decoder workbench built on GW.FLAC.

  The first button only reads the STREAMINFO header and prints it. The second
  button decodes the FLAC file to a PCM WAV in this folder and verifies:
    * WAV format fields against STREAMINFO,
    * decoded sample count against TotalSamples,
    * the MD5 of the decoded PCM against the STREAMINFO digest,
    * the decoded samples against the source WAV for the startup file,
    * signal peak and RMS so the log shows the decoded audio is not silent.

  All file names typed into the UI must be bare names in the exe folder. The
  layout and Anchors are stored in the .lfm resource. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes,
  Forms, Controls, StdCtrls,
  GW.FLAC.Types;

type
  T_992_FLAC_Decode_Form = class(TForm)
    lblTitle: TLabel;
    lblAbout: TLabel;
    lblInput: TLabel;
    edtInput: TEdit;
    lblOutput: TLabel;
    edtOutput: TEdit;
    btnAnalyse: TButton;
    btnDecode: TButton;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnAnalyseClick(Sender: TObject);
    procedure btnDecodeClick(Sender: TObject);
  private
    FHeadless: Boolean;
    procedure Log(const aText: string);
    function EnsureStartupFlac(aForce: Boolean): Boolean;
    function LocalPath(const aName: string; out aPath, aError: string): Boolean;
    function AnalyseHeader(const aFlacPath: string;
      out aInfo: TFLACStreamInfo): Boolean;
    function DecodeAndVerify(const aFlacPath, aWavPath: string;
      const aInfo: TFLACStreamInfo; out aReport: string): Boolean;
  public
    procedure SaveExitArtifacts;
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _992_FLAC_Decode_Form: T_992_FLAC_Decode_Form;

implementation

uses
  Math,
  GW.FLAC, GW.FLAC.MD5, _FLAC_Demo_Common;

{$R *.lfm}

{ Hashes interleaved signed PCM exactly like the FLAC encoder does: each
  sample is written little endian using ceil(BitsPerSample / 8) bytes. }
procedure HashPcmMd5(const aPCM: TFLACInt32Array; aBits: Integer;
  out aDigest: TFLACMD5Digest);
var
  ctx: TFLACMD5Context;
  buf: array of Byte;
  pos, i, b, bytesPerSample: Integer;
  v: LongWord;
begin
  FLACMD5Init(ctx);
  bytesPerSample := (aBits + 7) div 8;
  if bytesPerSample < 1 then
    bytesPerSample := 1;
  SetLength(buf, 65536);
  pos := 0;
  for i := 0 to High(aPCM) do
  begin
    v := LongWord(aPCM[i]);
    for b := 0 to bytesPerSample - 1 do
    begin
      buf[pos] := Byte((v shr (b * 8)) and $FF);
      Inc(pos);
      if pos = Length(buf) then
      begin
        FLACMD5Update(ctx, @buf[0], pos);
        pos := 0;
      end;
    end;
  end;
  if pos > 0 then
    FLACMD5Update(ctx, @buf[0], pos);
  FLACMD5Final(ctx, aDigest);
end;

procedure T_992_FLAC_Decode_Form.FormCreate(Sender: TObject);
begin
  Caption := 'GW.FLAC Decode';
  lblTitle.Caption := 'GW.FLAC Decode Workbench';
  lblAbout.Caption :=
    'Purpose: inspect a FLAC stream and decode it to PCM WAV, verifying the ' +
    'output against STREAMINFO, its MD5 and (for the startup file) the source PCM.' +
    sLineBreak +
    'Click path: 1) keep or edit the bare Input FLAC and Output WAV names ' +
    '(both in this exe folder). 2) press "1. Analyse FLAC header" to inspect ' +
    'STREAMINFO, or "2. Decode WAV and verify" for the full decode and check.' +
    sLineBreak +
    'Files use this exe name as prefix: _source.wav, _input.flac, _output.wav, ' +
    '_run.log, _screen.png. The startup FLAC is generated from _source.wav.';

  edtInput.Text := ExtractFileName(DemoFile('input', '.flac'));
  edtOutput.Text := ExtractFileName(DemoFile('output', '.wav'));

  Log('GW.FLAC ' + FLAC_LIBRARY_VERSION + ' - ' + FLAC_LIBRARY_NAME);
  EnsureStartupFlac(False);
  Log('Ready. Analyse the header or decode the stream.');
end;

procedure T_992_FLAC_Decode_Form.Log(const aText: string);
begin
  _FLAC_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

function T_992_FLAC_Decode_Form.EnsureStartupFlac(aForce: Boolean): Boolean;
var
  srcWav, flac: string;
  options: TFLACEncodeOptions;
  err: string;
begin
  srcWav := DemoFile('source', '.wav');
  flac := DemoFile('input', '.flac');
  if FileExists(flac) and not aForce then
  begin
    Result := True;
    Exit;
  end;
  if not FileExists(srcWav) or aForce then
  begin
    if not DemoMakeMultiToneWav(srcWav, DEMO_TONE_RATE, DEMO_TONE_RATE, 2) then
    begin
      Log('FAILED to generate startup source WAV: ' + ExtractFileName(srcWav));
      Result := False;
      Exit;
    end;
    Log('generated startup source: ' + ExtractFileName(srcWav) +
      ' (' + DemoSizeText(DemoFileSize(srcWav)) + ')');
  end;
  options := FLACDefaultEncodeOptions;
  options.CompressionLevel := 5;
  if not FLACEncodeWavFileEx(srcWav, flac, options, err) then
  begin
    Log('FAILED to encode startup FLAC: ' + err);
    Result := False;
    Exit;
  end;
  Log('generated startup FLAC: ' + ExtractFileName(flac) +
    ' (' + DemoSizeText(DemoFileSize(flac)) + ')');
  Result := True;
end;

function T_992_FLAC_Decode_Form.LocalPath(const aName: string;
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

function T_992_FLAC_Decode_Form.AnalyseHeader(const aFlacPath: string;
  out aInfo: TFLACStreamInfo): Boolean;
var
  err: string;
  bytes: Int64;
  duration: string;
begin
  Result := False;
  err := '';
  if not FLACProbeFlacFile(aFlacPath, aInfo, err) then
  begin
    Log('FAILED probe FLAC: ' + err);
    Exit;
  end;
  bytes := DemoFileSize(aFlacPath);
  duration := DemoDurationText(aInfo.TotalSamples, aInfo.SampleRate);
  Log(Format('file: %s (%s), %s', [ExtractFileName(aFlacPath),
    DemoSizeText(bytes), duration]));
  Log(Format('STREAMINFO: %.1f kHz, %d ch, %d bit, %d samples',
    [aInfo.SampleRate / 1000.0, aInfo.Channels, aInfo.BitsPerSample,
     aInfo.TotalSamples]));
  Log(Format('frames: block %d..%d samples, frame bytes %d..%d',
    [aInfo.MinBlockSize, aInfo.MaxBlockSize, aInfo.MinFrameSize,
     aInfo.MaxFrameSize]));
  if FLACMD5IsZero(aInfo.MD5) then
    Log('STREAMINFO MD5: (zero, not stored)')
  else
    Log('STREAMINFO MD5: ' + FLACMD5Hex(aInfo.MD5));
  Result := True;
end;

function T_992_FLAC_Decode_Form.DecodeAndVerify(const aFlacPath,
  aWavPath: string; const aInfo: TFLACStreamInfo;
  out aReport: string): Boolean;
var
  err, sourceWav: string;
  wavInfo: TFLACWavInfo;
  decInfo: TFLACStreamInfo;
  pcm, srcPcm: TFLACInt32Array;
  pcmMd5: TFLACMD5Digest;
  t0: Int64;
  i, n: Integer;
  formatOk, countOk, md5Ok, sourceOk, sourceChecked: Boolean;
  peakAbs, fullScale, av: Int64;
  sumSq, rms, peakPct, rmsDb: Double;
begin
  Result := False;
  aReport := '';
  Log('--- decode + verify ---');

  t0 := DemoTickCount;
  if not FLACDecodeToWavFile(aFlacPath, aWavPath, err) then
  begin
    Log('FAILED decode to WAV: ' + err);
    Exit;
  end;
  Log(Format('decoded in %d ms -> %s (%s)',
    [DemoTickCount - t0, ExtractFileName(aWavPath),
     DemoSizeText(DemoFileSize(aWavPath))]));

  if not FLACProbeWavFile(aWavPath, wavInfo, err) then
  begin
    Log('FAILED probe decoded WAV: ' + err);
    Exit;
  end;
  Log(Format('decoded WAV: %d Hz, %d ch, %d bit, %d frames',
    [wavInfo.SampleRate, wavInfo.Channels, wavInfo.BitsPerSample,
     wavInfo.Frames]));

  formatOk :=
    (wavInfo.SampleRate = aInfo.SampleRate) and
    (wavInfo.Channels = aInfo.Channels) and
    (wavInfo.BitsPerSample = aInfo.BitsPerSample) and
    (wavInfo.Frames = aInfo.TotalSamples);
  if formatOk then
    Log('format check: PASS (WAV fields match STREAMINFO)')
  else
    Log('format check: FAIL (WAV fields differ from STREAMINFO)');
  if not formatOk then
    Exit;

  { Decode once more into memory: used for the MD5 check, signal statistics
    and, for the startup stream, the comparison with the source PCM. }
  if not FLACDecodeFileToPcm(aFlacPath, pcm, decInfo, err) then
  begin
    Log('FAILED decode to PCM: ' + err);
    Exit;
  end;

  countOk := (Length(pcm) = aInfo.TotalSamples * aInfo.Channels);
  if countOk then
    Log(Format('sample count check: PASS (%d interleaved samples)',
      [Length(pcm)]))
  else
    Log(Format('sample count check: FAIL (got %d, want %d)',
      [Length(pcm), aInfo.TotalSamples * aInfo.Channels]));
  if not countOk then
    Exit;

  HashPcmMd5(pcm, aInfo.BitsPerSample, pcmMd5);
  if FLACMD5IsZero(aInfo.MD5) then
  begin
    md5Ok := True;
    Log('MD5 check: STREAMINFO digest is zero, skipped; decoded ' +
      FLACMD5Hex(pcmMd5));
  end
  else
  begin
    md5Ok := FLACMD5Equal(aInfo.MD5, pcmMd5);
    if md5Ok then
      Log('MD5 check: PASS (decoded PCM = ' + FLACMD5Hex(pcmMd5) +
        ' matches STREAMINFO)')
    else
      Log('MD5 check: FAIL (decoded ' + FLACMD5Hex(pcmMd5) +
        ', header ' + FLACMD5Hex(aInfo.MD5) + ')');
  end;
  if not md5Ok then
    Exit;

  if Length(pcm) > 0 then
  begin
    peakAbs := 0;
    sumSq := 0;
    for i := 0 to High(pcm) do
    begin
      av := Int64(pcm[i]);
      if av < 0 then
        av := -av;
      if av > peakAbs then
        peakAbs := av;
      sumSq := sumSq + Double(pcm[i]) * Double(pcm[i]);
    end;
    fullScale := Int64(1) shl (aInfo.BitsPerSample - 1);
    rms := Sqrt(sumSq / Length(pcm));
    peakPct := 0;
    rmsDb := -999;
    if fullScale > 0 then
    begin
      peakPct := 100.0 * peakAbs / fullScale;
      if rms > 0 then
        rmsDb := 20.0 * Log10(rms / fullScale);
    end;
    Log(Format('decoded PCM stats: peak %d (%.1f%% FS), RMS %.1f dBFS',
      [peakAbs, peakPct, rmsDb]));
  end;

  { The source comparison only makes sense for our own startup stream. }
  sourceChecked := False;
  sourceOk := True;
  sourceWav := DemoFile('source', '.wav');
  if SameText(ExtractFileName(aFlacPath), ExtractFileName(DemoFile('input', '.flac'))) and
     FileExists(sourceWav) then
  begin
    sourceChecked := True;
    if not FLACReadWavFile(sourceWav, srcPcm, wavInfo, err) then
    begin
      Log('source compare: FAIL (could not read ' + ExtractFileName(sourceWav) +
        ': ' + err + ')');
      sourceOk := False;
    end
    else
    begin
      sourceOk := Length(srcPcm) = Length(pcm);
      n := Length(srcPcm);
      if Length(pcm) < n then
        n := Length(pcm);
      if sourceOk then
        for i := 0 to n - 1 do
          if srcPcm[i] <> pcm[i] then
          begin
            sourceOk := False;
            Break;
          end;
      if sourceOk then
        Log(Format('source compare: PASS (%d samples identical to %s)',
          [Length(pcm), ExtractFileName(sourceWav)]))
      else
        Log('source compare: FAIL (decoded PCM differs from ' +
          ExtractFileName(sourceWav) + ')');
    end;
  end
  else
    Log('source compare: skipped (no matching _source.wav for this input)');
  if not sourceOk then
    Exit;

  Result := formatOk and countOk and md5Ok and sourceOk;
  if sourceChecked then
    aReport := 'decode verify: PASS (format, count, MD5 and source PCM)'
  else
    aReport := 'decode verify: PASS (format, count and MD5)';
  Log(aReport);
end;

procedure T_992_FLAC_Decode_Form.SaveExitArtifacts;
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

procedure T_992_FLAC_Decode_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

function T_992_FLAC_Decode_Form.RunSelfTest: Boolean;
var
  flacPath, wavPath, err, report, anchorReport: string;
  info: TFLACStreamInfo;
  decodeOk, anchorOk: Boolean;
begin
  Result := False;
  Log('--- self test ---');
  if not LocalPath(edtInput.Text, flacPath, err) then
  begin
    Log('FAILED input name: ' + err);
    Exit;
  end;
  if not LocalPath(edtOutput.Text, wavPath, err) then
  begin
    Log('FAILED output name: ' + err);
    Exit;
  end;
  if SameText(ExtractFileName(flacPath), ExtractFileName(DemoFile('input', '.flac'))) and
     not FileExists(flacPath) then
  begin
    if not EnsureStartupFlac(False) then
      Exit;
  end;
  if not FileExists(flacPath) then
  begin
    Log('FAILED input FLAC not found in this folder: ' +
      ExtractFileName(flacPath));
    Exit;
  end;

  if not AnalyseHeader(flacPath, info) then
    Exit;
  decodeOk := DecodeAndVerify(flacPath, wavPath, info, report);
  if not decodeOk then
  begin
    Log('RESULT: CHECK (decode verification failed)');
    Exit;
  end;

  anchorOk := DemoAnchorCheck(Self, anchorReport);
  Log(anchorReport);
  Result := decodeOk and anchorOk;
  if Result then
    Log('RESULT: PASS')
  else
    Log('RESULT: CHECK (anchor check failed)');
end;

procedure T_992_FLAC_Decode_Form.btnAnalyseClick(Sender: TObject);
var
  flacPath, err: string;
  info: TFLACStreamInfo;
begin
  Screen.Cursor := crHourGlass;
  try
    if not LocalPath(edtInput.Text, flacPath, err) then
    begin
      Log('FAILED input name: ' + err);
      Exit;
    end;
    if not FileExists(flacPath) then
    begin
      Log('FAILED input FLAC not found in this folder: ' +
        ExtractFileName(flacPath));
      Exit;
    end;
    Log('--- header analysis ---');
    if AnalyseHeader(flacPath, info) then
      Log('header analysis: OK');
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure T_992_FLAC_Decode_Form.btnDecodeClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    RunSelfTest;
  finally
    Screen.Cursor := crDefault;
  end;
end;

end.
