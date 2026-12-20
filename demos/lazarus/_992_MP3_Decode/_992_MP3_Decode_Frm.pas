unit _992_MP3_Decode_Frm;

{ _992_MP3_Decode - the decoder half of GW.MP3.

  Ported from the Delphi/VCL original; the visible contract is unchanged.

  Open an MP3, read its frame header, decode it to WAV and then measure the WAV
  that actually came out: peak and RMS, straight from the samples. A silent or
  clipped decode is visible without an audio player, and the numbers come from
  the file on disk rather than from what the decoder reported.

  Files, all in the exe's folder and named after it:
    _992_MP3_Decode_input.mp3    the sample stream, when one is asked for
    _992_MP3_Decode_output.wav   the default target
    _992_MP3_Decode_run.log      the memo content
    _992_MP3_Decode_screen.png   the window, written on close

  The layout lives in the .lfm; no control is created in code. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes, GW.MP3,
  Forms, Controls, StdCtrls, ComCtrls, Dialogs;

type
  T_992_MP3_Decode_Form = class(TForm)
    lblTitle: TLabel;
    lblIn: TLabel;
    edtIn: TEdit;
    btnBrowseIn: TButton;
    lblOut: TLabel;
    edtOut: TEdit;
    btnBrowseOut: TButton;
    chkSimd: TCheckBox;
    lblInfo: TLabel;
    btnSample: TButton;
    btnAnalyse: TButton;
    btnDecode: TButton;
    pb: TProgressBar;
    memoLog: TMemo;
    dlgOpen: TOpenDialog;
    dlgSave: TSaveDialog;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnBrowseInClick(Sender: TObject);
    procedure btnBrowseOutClick(Sender: TObject);
    procedure chkSimdClick(Sender: TObject);
    procedure btnSampleClick(Sender: TObject);
    procedure btnAnalyseClick(Sender: TObject);
    procedure btnDecodeClick(Sender: TObject);
  private
    FHeadless: Boolean;
    { Set while the form syncs its controls to the library; LCL fires OnClick
      when Checked is assigned in code and VCL does not, so the handler needs a
      guard rather than a toolchain specific workaround. }
    FUpdating: Boolean;
    procedure Log(const aText: string);
    procedure SuggestOutput;
    procedure ProbeInput;
    procedure Busy(aOn: Boolean);
    { Peak and RMS of a 16 bit PCM WAV, read back through the library. }
    function MeasureWav(const aFile: string; out aPeak, aRms: Double;
      out aInfo: TMP3WavInfo): Boolean;
  public
    procedure SaveExitArtifacts;
    { Tone -> MP3 -> WAV, then the WAV measured. True when the numbers are sane. }
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _992_MP3_Decode_Form: T_992_MP3_Decode_Form;

implementation

uses
  _MP3_Demo_Common;

{$R *.lfm}

procedure T_992_MP3_Decode_Form.FormCreate(Sender: TObject);
begin
  FUpdating := True;
  try
    chkSimd.Enabled := MP3SimdAvailable;
    chkSimd.Checked := MP3SimdAvailable;
    if not MP3SimdAvailable then
      chkSimd.Caption := 'SSE assembler not available (Pascal only)';
    MP3SetSimdEnabled(chkSimd.Checked);
  finally
    FUpdating := False;
  end;

  { Browsing starts where the demo lives, so a copied folder opens on its own
    files instead of on whatever folder the last program happened to use. }
  dlgOpen.InitialDir := DemoDir;
  dlgSave.InitialDir := DemoDir;

  Log('GW.MP3 ' + MP3_LIBRARY_VERSION + ' - decoder demo.');
  Log('The decoder reads CBR and VBR MPEG-1 Layer III and writes 16 bit PCM WAV.');
  Log(MP3SimdStatus);
end;

procedure T_992_MP3_Decode_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

procedure T_992_MP3_Decode_Form.Log(const aText: string);
begin
  _MP3_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

procedure T_992_MP3_Decode_Form.Busy(aOn: Boolean);
begin
  { The decode call has no progress callback, so the bar runs as a marquee:
    "working, length unknown" instead of a percentage the code made up. }
  if aOn then
  begin
    Screen.Cursor := crHourGlass;
    pb.Style := pbstMarquee;
  end
  else
  begin
    pb.Style := pbstNormal;
    pb.Position := 0;
    Screen.Cursor := crDefault;
  end;
  Application.ProcessMessages;
end;

procedure T_992_MP3_Decode_Form.SaveExitArtifacts;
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

procedure T_992_MP3_Decode_Form.SuggestOutput;
begin
  if edtIn.Text = '' then
    Exit;
  { A sample stream keeps the demo's own name for its output; anything the user
    picked follows that file instead. }
  if CompareText(ExtractFileName(edtIn.Text), ExtractFileName(DemoFile('input', '.mp3'))) = 0 then
    edtOut.Text := DemoFile('output', '.wav')
  else
    edtOut.Text := ChangeFileExt(edtIn.Text, '_dec.wav');
end;

procedure T_992_MP3_Decode_Form.ProbeInput;
var
  info: TMP3WavInfo;
  err: string;
begin
  if (edtIn.Text = '') or not FileExists(edtIn.Text) then
  begin
    lblInfo.Caption := 'No input selected.';
    Exit;
  end;
  if not MP3ProbeMp3File(edtIn.Text, info, err) then
  begin
    lblInfo.Caption := 'Not an MPEG-1 Layer III stream.';
    Log('cannot read input: ' + err);
    Exit;
  end;
  lblInfo.Caption := Format('%d Hz, %d channel(s), %s, %s',
    [info.SampleRate, info.Channels, DemoDurationText(info.Frames, info.SampleRate),
     DemoSizeText(DemoFileSize(edtIn.Text))]);
  Log('input: ' + lblInfo.Caption);
end;

procedure T_992_MP3_Decode_Form.btnBrowseInClick(Sender: TObject);
begin
  if dlgOpen.Execute then
  begin
    edtIn.Text := dlgOpen.FileName;
    SuggestOutput;
    ProbeInput;
  end;
end;

procedure T_992_MP3_Decode_Form.btnBrowseOutClick(Sender: TObject);
begin
  if edtOut.Text <> '' then
    dlgSave.FileName := edtOut.Text;
  if dlgSave.Execute then
    edtOut.Text := dlgSave.FileName;
end;

procedure T_992_MP3_Decode_Form.chkSimdClick(Sender: TObject);
begin
  if FUpdating then
    Exit;
  MP3SetSimdEnabled(chkSimd.Checked);
  Log(MP3SimdStatus);
end;

procedure T_992_MP3_Decode_Form.btnSampleClick(Sender: TObject);
var
  wav, mp3: string;
  err: string;
begin
  { The tone is a stand-in for a real recording: it is written next to the exe,
    encoded, then thrown away so the demo folder keeps only the input stream. }
  wav := DemoFile('tone', '.wav');
  mp3 := DemoFile('input', '.mp3');
  if not DemoMakeToneWav(wav, DEMO_TONE_RATE * 2, DEMO_TONE_RATE, 2, 660, 0.5) then
  begin
    Log('could not write the tone to ' + ExtractFileName(wav));
    Exit;
  end;
  if not MP3EncodeWavFile(wav, mp3, 160, err) then
  begin
    SysUtils.DeleteFile(wav);
    Log('could not encode the sample: ' + err);
    Exit;
  end;
  SysUtils.DeleteFile(wav);
  edtIn.Text := mp3;
  SuggestOutput;
  Log('wrote a 2 s 660 Hz stereo sample at 160 kbps: ' + ExtractFileName(mp3));
  ProbeInput;
end;

function T_992_MP3_Decode_Form.MeasureWav(const aFile: string; out aPeak,
  aRms: Double; out aInfo: TMP3WavInfo): Boolean;
var
  pcm: array of Single;
  i, n: Integer;
  err: string;
  sum: Double;
begin
  Result := False;
  aPeak := 0;
  aRms := 0;
  pcm := nil;
  if not MP3ProbeWavSizeFile(aFile, aInfo, err) then
  begin
    Log('cannot probe ' + ExtractFileName(aFile) + ': ' + err);
    Exit;
  end;
  n := aInfo.Frames * aInfo.Channels;
  if n <= 0 then
    Exit(True);
  SetLength(pcm, n);
  if not MP3ReadWavFile(aFile, pcm, aInfo, err) then
  begin
    Log('cannot read ' + ExtractFileName(aFile) + ': ' + err);
    Exit;
  end;
  sum := 0;
  for i := 0 to n - 1 do
  begin
    if Abs(pcm[i]) > aPeak then
      aPeak := Abs(pcm[i]);
    sum := sum + Sqr(pcm[i]);
  end;
  aRms := Sqrt(sum / n);
  Result := True;
end;

procedure T_992_MP3_Decode_Form.btnAnalyseClick(Sender: TObject);
var
  info: TMP3WavInfo;
  peak, rms: Double;
begin
  { Measures the decoded WAV, not the MP3 it came from: the analyse button is
    about the result, and an MP3 has no PCM peaks to report. }
  if (edtOut.Text = '') or not FileExists(edtOut.Text) then
  begin
    Log('no decoded WAV yet: decode first, or pick one as the output.');
    Exit;
  end;
  if MeasureWav(edtOut.Text, peak, rms, info) then
  begin
    Log(Format('analysis of %s: %d Hz, %d ch, %s, peak %.4f, rms %.4f',
      [ExtractFileName(edtOut.Text), info.SampleRate, info.Channels,
       DemoDurationText(info.Frames, info.SampleRate), peak, rms]));
    if peak < 0.001 then
      Log('note: the samples are all zero.');
  end;
end;

procedure T_992_MP3_Decode_Form.btnDecodeClick(Sender: TObject);
var
  info: TMP3WavInfo;
  peak, rms: Double;
  err: string;
  t0: Int64;
begin
  if (edtIn.Text = '') or not FileExists(edtIn.Text) then
  begin
    Log('pick an input MP3 first.');
    Exit;
  end;
  if edtOut.Text = '' then
  begin
    Log('pick an output WAV first.');
    Exit;
  end;

  Busy(True);
  try
    t0 := DemoTickCount;
    if not MP3DecodeToWavFile(edtIn.Text, edtOut.Text, err) then
    begin
      Log('decode FAILED: ' + err);
      Exit;
    end;
  finally
    Busy(False);
  end;

  Log(Format('decoded in %d ms -> %s', [DemoTickCount - t0,
    DemoSizeText(DemoFileSize(edtOut.Text))]));
  if not MeasureWav(edtOut.Text, peak, rms, info) then
  begin
    Log('RESULT: CHECK (the output cannot be read back)');
    Exit;
  end;
  Log(Format('output: %d Hz, %d ch, %s, peak %.4f, rms %.4f',
    [info.SampleRate, info.Channels,
     DemoDurationText(info.Frames, info.SampleRate), peak, rms]));
  if peak < 0.001 then
    Log('RESULT: CHECK (the output is silent)')
  else if peak >= 0.999 then
    Log('RESULT: CHECK (the output sits at full scale, it may be clipped)')
  else
    Log('RESULT: PASS');
end;

function T_992_MP3_Decode_Form.RunSelfTest: Boolean;
var
  wav, mp3, back: string;
  src, dst: TMP3WavInfo;
  peak, rms: Double;
  err: string;
  t0: Int64;
begin
  Result := False;
  wav := DemoFile('tone', '.wav');
  mp3 := DemoFile('input', '.mp3');
  back := DemoFile('output', '.wav');
  Log('--- self test ---');

  if not DemoMakeToneWav(wav, DEMO_TONE_RATE, DEMO_TONE_RATE, 1, 440, 0.5) then
  begin
    Log('tone FAILED');
    Exit;
  end;
  if not MP3EncodeWavFile(wav, mp3, 128, err) then
  begin
    SysUtils.DeleteFile(wav);
    Log('encode FAILED: ' + err);
    Exit;
  end;
  SysUtils.DeleteFile(wav);
  if not MP3ProbeMp3File(mp3, src, err) then
  begin
    Log('probe of the stream FAILED: ' + err);
    Exit;
  end;
  Log(Format('stream: %d Hz, %d ch, %d frames, %s', [src.SampleRate, src.Channels,
    src.Frames, DemoSizeText(DemoFileSize(mp3))]));

  t0 := DemoTickCount;
  if not MP3DecodeToWavFile(mp3, back, err) then
  begin
    Log('decode FAILED: ' + err);
    Exit;
  end;
  if not MeasureWav(back, peak, rms, dst) then
  begin
    Log('measure FAILED');
    Exit;
  end;
  Log(Format('decoded in %d ms: %d frames = %d granules of %d; %d samples of tone plus %d samples of padding in the last granule, peak %.4f, rms %.4f',
    [DemoTickCount - t0, dst.Frames, dst.Frames div 1152, 1152, DEMO_TONE_RATE,
     dst.Frames - DEMO_TONE_RATE, peak, rms]));

  { One second of a 440 Hz tone at half scale must come back at 44.1 kHz mono and
    the amplitude must survive the round trip: a peak well below 0.35 means the
    decoder lost level, anything near 1.0 means it clipped.

    The frame count is not 44100, and it cannot be. A granule holds 1152 samples,
    so a one second stream needs 38.28 of them; the encoder writes 39 and pads
    the tail of the last one with silence. Nothing in the stream records how much
    of that tail is padding - MP3 has no gapless header, and this library does
    not invent one - so the decoder returns all 39 granules, 44928 samples. The
    bound below allows exactly that one granule of padding and no more, which is
    what separates a correct pad from a decoder that ran past the end of the
    stream or stopped early. }
  Result := (dst.SampleRate = 44100) and (dst.Channels = 1) and
    (dst.Frames >= DEMO_TONE_RATE) and (dst.Frames < DEMO_TONE_RATE + 1152) and
    (dst.Frames = src.Frames) and
    (peak > 0.35) and (peak < 0.65) and (rms > 0.2);
  if Result then
    Log('RESULT: PASS')
  else
    Log(Format('RESULT: CHECK (rate %d, frames %d of %d, peak %.4f, rms %.4f)',
      [dst.SampleRate, dst.Frames, DEMO_TONE_RATE, peak, rms]));
end;

end.
