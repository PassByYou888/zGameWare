unit _999_AAC_Probe_Frm;

{ _999_AAC_Probe - frame by frame ADTS inspector and decode meter.

  Two independent actions, both working only on files beside the exe:
    "Inspect ADTS frames" walks the raw file byte by byte, parses every 7 or 9
      byte header with AACParseAdtsHeader, checks that frame lengths add up to
      the file size and writes the complete table to _999_AAC_Probe_report.txt.
      The memo shows the first rows and the tail so the window stays readable.
    "Decode and measure" calls AACDecodeToPcmFile and reports sample rate, channel
      count, peak, RMS and clipped sample count for each channel.

  Files used, all next to the exe and named from it:
    _999_AAC_Probe_input.aac    ADTS input; a stereo test tone is encoded on
                                first start when the file is absent
    _999_AAC_Probe_report.txt   full frame table written by Inspect
    _999_AAC_Probe_run.log      what the memo shows
    _999_AAC_Probe_screen.png   window capture on exit }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes,
  Forms, Controls, StdCtrls;

type
  T_999_AAC_Probe_Form = class(TForm)
    lblTitle: TLabel;
    lblAbout: TLabel;
    lblInput: TLabel;
    btnScan: TButton;
    btnAnalyze: TButton;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnScanClick(Sender: TObject);
    procedure btnAnalyzeClick(Sender: TObject);
  private
    FHeadless: Boolean;
    function InputFile: string;
    function ReportFile: string;
    procedure Log(const aText: string);
    procedure RefreshInputInfo;
    function CreateInputAac: Boolean;
    function DoScan: Boolean;
    function DoAnalyze: Boolean;
  public
    procedure SaveExitArtifacts;
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _999_AAC_Probe_Form: T_999_AAC_Probe_Form;

implementation

uses
  Math, GW.AAC.Types, GW.AAC, _AAC_Demo_Common;

{$R *.lfm}

const
  TONE_RATE = 44100;
  TONE_SECONDS = 2;
  TONE_BITRATE = 128;
  TONE_AMP = 0.45;
  { Rows shown in the memo before and after the ellipsis line. }
  MEMO_HEAD_ROWS = 7;
  MEMO_TAIL_ROWS = 2;

function T_999_AAC_Probe_Form.InputFile: string;
begin
  Result := DemoFile('input', '.aac');
end;

function T_999_AAC_Probe_Form.ReportFile: string;
begin
  Result := DemoFile('report', '.txt');
end;

procedure T_999_AAC_Probe_Form.Log(const aText: string);
begin
  _AAC_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

procedure T_999_AAC_Probe_Form.RefreshInputInfo;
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
  lblInput.Caption := Format('Input: %s - %s, %d frames, %d Hz, %d ch, %.2f s',
    [ExtractFileName(InputFile), DemoSizeText(DemoFileSize(InputFile)),
     info.FrameCount, info.SampleRate, info.Channels,
     info.FrameCount * 1024.0 / info.SampleRate]);
end;

function T_999_AAC_Probe_Form.CreateInputAac: Boolean;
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

procedure T_999_AAC_Probe_Form.FormCreate(Sender: TObject);
begin
  Caption := 'GW.AAC ADTS Probe';
  lblTitle.Caption := 'GW.AAC ADTS Probe';
  lblAbout.Caption :=
    AAC_LIBRARY_NAME + ', version ' + AAC_LIBRARY_VERSION + sLineBreak +
    'Inspects every ADTS frame header, then decodes the stream and measures peak and RMS per channel.';

  if not FileExists(InputFile) then
  begin
    if not CreateInputAac then
      Log('cannot prepare input AAC');
  end;
  RefreshInputInfo;
  Log('Ready. Input: ' + ExtractFileName(InputFile) + '.');
end;

function T_999_AAC_Probe_Form.DoScan: Boolean;
var
  fs: TFileStream;
  data: TBytes;
  total, offset: Integer;
  hdr: TAACAdtsHeader;
  frameIndex, minBytes, maxBytes, sumBytes: Int64;
  report: TStringList;
  firstRate, firstChannels, profile, i: Integer;
  allSameFormat: Boolean;
  row: string;
begin
  Result := False;
  Log('--- inspect ADTS frames ---');
  if not FileExists(InputFile) then
  begin
    Log('inspect FAILED: missing input ' + ExtractFileName(InputFile));
    Exit;
  end;
  fs := TFileStream.Create(InputFile, fmOpenRead or fmShareDenyNone);
  try
    if fs.Size <= 0 then
    begin
      Log('inspect FAILED: file is empty');
      Exit;
    end;
    if fs.Size > MaxInt then
    begin
      Log('inspect FAILED: file too large to load in memory');
      Exit;
    end;
    total := Integer(fs.Size);
    SetLength(data, total);
    fs.ReadBuffer(data[0], total);
  finally
    fs.Free;
  end;

  report := TStringList.Create;
  try
    report.Add('GW.AAC ADTS inspector report');
    report.Add('generated: ' + FormatDateTime('yyyy-mm-dd hh:nn:ss', Now));
    report.Add('file: ' + ExtractFileName(InputFile));
    report.Add('size: ' + IntToStr(total) + ' bytes');
    report.Add('');
    report.Add('frame   offset   bytes  hdr  profile  rate_idx  channels  raw_blocks  crc');

    offset := 0;
    frameIndex := 0;
    minBytes := MaxInt;
    maxBytes := 0;
    sumBytes := 0;
    firstRate := -1;
    firstChannels := 0;
    profile := -1;
    allSameFormat := True;
    while offset < total do
    begin
      if total - offset < AAC_ADTS_HEADER_BYTES then
      begin
        Log(Format('inspect FAILED: %d trailing bytes at offset %d are shorter than an ADTS header',
          [total - offset, offset]));
        Exit;
      end;
      if not AACParseAdtsHeader(@data[offset], total - offset, hdr) then
      begin
        Log(Format('inspect FAILED: bad ADTS header at offset %d (frame %d)',
          [offset, frameIndex]));
        Exit;
      end;
      if hdr.FrameLength > total - offset then
      begin
        Log(Format('inspect FAILED: frame %d at offset %d claims %d bytes, only %d left',
          [frameIndex, offset, hdr.FrameLength, total - offset]));
        Exit;
      end;
      row := Format('%5d %8d %7d %4d %8d %9d %9d %11d %4s', [frameIndex, offset,
        hdr.FrameLength, hdr.HeaderBytes, hdr.Profile, hdr.SampleRateIndex,
        hdr.ChannelConfig, hdr.RawDataBlocks, BoolToStr(hdr.HasCRC, 'yes', 'no')]);
      report.Add(row);
      if firstRate < 0 then
      begin
        firstRate := hdr.SampleRate;
        firstChannels := hdr.ChannelConfig;
        profile := hdr.Profile;
      end
      else if (hdr.SampleRate <> firstRate) or (hdr.Profile <> profile) or
        (hdr.ChannelConfig <> firstChannels) then
        allSameFormat := False;
      if hdr.FrameLength < minBytes then
        minBytes := hdr.FrameLength;
      if hdr.FrameLength > maxBytes then
        maxBytes := hdr.FrameLength;
      sumBytes := sumBytes + hdr.FrameLength;
      offset := offset + hdr.FrameLength;
      Inc(frameIndex);
    end;

    { The memo shows a representative head and tail; the report file (whose
      first six lines are the preamble above) keeps every frame row. }
    if frameIndex <= MEMO_HEAD_ROWS + MEMO_TAIL_ROWS then
    begin
      for i := 0 to Integer(frameIndex) - 1 do
        Log(report[6 + i]);
    end
    else
    begin
      for i := 0 to MEMO_HEAD_ROWS - 1 do
        Log(report[6 + i]);
      Log(Format('   ... %d frames omitted here; full table is in %s ...',
        [frameIndex - MEMO_HEAD_ROWS - MEMO_TAIL_ROWS,
         ExtractFileName(ReportFile)]));
      for i := Integer(frameIndex) - MEMO_TAIL_ROWS to Integer(frameIndex) - 1 do
        Log(report[6 + i]);
    end;

    report.Add('');
    report.Add(Format('frames: %d', [frameIndex]));
    report.Add(Format('bytes accounted: %d of %d (all consumed: %s)',
      [sumBytes, total, BoolToStr(offset = total, 'yes', 'no')]));
    report.Add(Format('frame bytes: min %d, max %d, average %.1f', [minBytes,
      maxBytes, sumBytes / Max(1, frameIndex)]));
    if frameIndex > 0 then
    begin
      report.Add(Format('profile: %d (object type %d)', [profile, profile + 1]));
      report.Add(Format('sample rate: %d Hz, channels: %d', [firstRate,
        firstChannels]));
    end;
    report.Add(Format('uniform sample rate, profile and channels: %s',
      [BoolToStr(allSameFormat, 'yes', 'no')]));
    report.SaveToFile(ReportFile);
    if frameIndex > 0 then
      Log(Format('format: %d Hz, %d ch, profile %d (object type %d)',
        [firstRate, firstChannels, profile, profile + 1]));
  finally
    report.Free;
  end;

  Log(Format('total: %d frames, %d bytes, frame bytes min %d / max %d / avg %.1f',
    [frameIndex, total, minBytes, maxBytes, sumBytes / Max(1, frameIndex)]));
  Log(Format('all bytes accounted for: %s; full table in %s',
    [BoolToStr(offset = total, 'yes', 'no'), ExtractFileName(ReportFile)]));
  Result := (frameIndex > 0) and (offset = total) and allSameFormat;
  if Result then
    Log('inspect: PASS')
  else
    Log('inspect: FAIL');
end;

function T_999_AAC_Probe_Form.DoAnalyze: Boolean;
var
  pcm: TAACFloatArray;
  info: TAACStreamInfo;
  err: string;
  frameIdx, c, ch, base, clipped: Integer;
  peak: array [0 .. 1] of Double;
  sumSq: array [0 .. 1] of Double;
  v: Double;
  frames: Int64;
  t0: Int64;
begin
  Result := False;
  Log('--- decode analysis ---');
  if not FileExists(InputFile) then
  begin
    Log('analysis FAILED: missing input ' + ExtractFileName(InputFile));
    Exit;
  end;
  t0 := DemoTickCount;
  SetLength(pcm, 0);
  if not AACDecodeToPcmFile(InputFile, pcm, info, err) then
  begin
    Log('decode FAILED: ' + err);
    Exit;
  end;
  ch := info.Channels;
  if (ch < 1) or (ch > 2) or (info.FrameCount <= 0) then
  begin
    Log('decode FAILED: unexpected format');
    Exit;
  end;
  frames := Length(pcm) div ch;
  peak[0] := 0;
  peak[1] := 0;
  sumSq[0] := 0;
  sumSq[1] := 0;
  clipped := 0;
  for frameIdx := 0 to frames - 1 do
  begin
    base := frameIdx * ch;
    for c := 0 to ch - 1 do
    begin
      v := pcm[base + c];
      if Abs(v) > peak[c] then
        peak[c] := Abs(v);
      sumSq[c] := sumSq[c] + Sqr(v);
      if Abs(v) >= 0.999 then
        Inc(clipped);
    end;
  end;
  Log(Format('decoded: %d frames (%d samples), %d Hz, %d ch, %.3f s in %d ms',
    [frames, Length(pcm), info.SampleRate, ch, frames / info.SampleRate,
     DemoTickCount - t0]));
  if ch = 2 then
    Log(Format('level L: peak %.4f, RMS %.4f; level R: peak %.4f, RMS %.4f',
      [peak[0], Sqrt(sumSq[0] / Max(1, frames)), peak[1],
       Sqrt(sumSq[1] / Max(1, frames))]))
  else
    Log(Format('level mono: peak %.4f, RMS %.4f', [peak[0],
      Sqrt(sumSq[0] / Max(1, frames))]));
  Log(Format('clipped samples (|x| >= 0.999): %d', [clipped]));
  Result := (frames > 0) and (peak[0] > 0.05) and (peak[0] <= 1.0);
  if ch = 2 then
    Result := Result and (peak[1] > 0.05) and (peak[1] <= 1.0);
  if Result then
    Log('analysis: PASS')
  else
    Log('analysis: FAIL');
end;

procedure T_999_AAC_Probe_Form.btnScanClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    DoScan;
    RefreshInputInfo;
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure T_999_AAC_Probe_Form.btnAnalyzeClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    DoAnalyze;
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure T_999_AAC_Probe_Form.SaveExitArtifacts;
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

procedure T_999_AAC_Probe_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

function T_999_AAC_Probe_Form.RunSelfTest: Boolean;
begin
  if not FileExists(InputFile) and not CreateInputAac then
  begin
    Result := False;
    Exit;
  end;
  RefreshInputInfo;
  Result := DoScan and DoAnalyze and FileExists(ReportFile);
end;

end.
