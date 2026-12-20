unit _990_MP3_HelloWorld_Frm;

{ _990_MP3_HelloWorld - the smallest possible host of GW.MP3.

  Ported from the Delphi/VCL original; the visible contract is unchanged.

  The form says what the library is, and one button runs a complete encode ->
  decode round trip: one second of a 440 Hz tone is encoded in memory, written
  next to the exe, decoded back and measured. Nothing is loaded from outside, so
  the demo proves the library works on a machine that has no audio files at all.

  Files this demo uses, all in its own folder, named after the exe:
    _990_MP3_HelloWorld_output.mp3   the encoded stream
    _990_MP3_HelloWorld_back.wav     the decoded result
    _990_MP3_HelloWorld_run.log      what the memo shows
    _990_MP3_HelloWorld_screen.png   the window, written when the demo closes

  The UI lives in the .lfm, never in code: a form built with CreateNew and hand
  placed controls cannot be opened in the designer, and this demo is meant to be
  read and edited by a person. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes, Math,
  Forms, Controls, StdCtrls;

type
  T_990_MP3_HelloWorld_Form = class(TForm)
    lblTitle: TLabel;
    lblAbout: TLabel;
    chkSimd: TCheckBox;
    btnSelfTest: TButton;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure chkSimdClick(Sender: TObject);
    procedure btnSelfTestClick(Sender: TObject);
  private
    FHeadless: Boolean;
    procedure Log(const aText: string);
  public
    { Writes the memo content to the run log and renders the window to the
      screen shot. Called on close and by the scripted modes. }
    procedure SaveExitArtifacts;
    { One encode / decode round trip. Returns True when the decoded tone came
      back at the level that went in. }
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _990_MP3_HelloWorld_Form: T_990_MP3_HelloWorld_Form;

implementation

uses
  GW.MP3, _MP3_Demo_Common;

{$R *.lfm}

procedure T_990_MP3_HelloWorld_Form.FormCreate(Sender: TObject);
begin
  Caption := 'GW.MP3 Hello World';
  lblTitle.Caption := 'GW.MP3 Hello World';
  lblAbout.Caption :=
    MP3_LIBRARY_NAME + ', version ' + MP3_LIBRARY_VERSION + sLineBreak +
    'MPEG-1 Layer III, 32 / 44.1 / 48 kHz, mono and stereo, CBR 32..320 kbps.' +
    sLineBreak +
    'Press the button: one second of a 440 Hz tone is encoded, decoded and measured.';

  { The assembler switch belongs to the host, not to the library: the library
    only reports whether this build carries kernels. Where it does not, the box
    is greyed out so nobody wonders why flipping it changes nothing. }
  chkSimd.Enabled := MP3SimdAvailable;
  { Assigning Checked fires OnClick in LCL, which would log the SIMD state once
    and then again below; the handler is attached after the initial state is
    set. This is the one behavioural difference from VCL the port has to pay
    attention to, and every demo here does it the same way. }
  chkSimd.OnClick := nil;
  chkSimd.Checked := MP3SimdAvailable;
  chkSimd.OnClick := @chkSimdClick;
  MP3SetSimdEnabled(chkSimd.Checked);
  if MP3SimdAvailable then
    chkSimd.Caption := 'Use the SSE assembler for the synthesis filterbank'
  else
    chkSimd.Caption := 'SSE assembler not in this build (Pascal path only)';

  Log('Ready. Library reports version ' + MP3_LIBRARY_VERSION + '.');
  Log(MP3SimdStatus);
end;

procedure T_990_MP3_HelloWorld_Form.Log(const aText: string);
begin
  _MP3_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

procedure T_990_MP3_HelloWorld_Form.chkSimdClick(Sender: TObject);
begin
  MP3SetSimdEnabled(chkSimd.Checked);
  Log(MP3SimdStatus);
end;

procedure T_990_MP3_HelloWorld_Form.SaveExitArtifacts;
var
  i: Integer;
begin
  if FHeadless then
    Exit;
  { The memo is the record of the run; writing it out means the numbers can be
    read after the window is gone. }
  DemoLogReset;
  for i := 0 to memoLog.Lines.Count - 1 do
    DemoLogLine(True, nil, memoLog.Lines[i]);
  DemoCaptureForm(Self, DemoScreenShot, True, nil);
end;

procedure T_990_MP3_HelloWorld_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  { Capture while the window still exists: after the close the handle is gone
    and there would be nothing left to render. }
  SaveExitArtifacts;
  CanClose := True;
end;

function T_990_MP3_HelloWorld_Form.RunSelfTest: Boolean;
const
  RATE = 44100;
  TONE_HZ = 440;
  AMP = 0.5;
var
  i, frames: Integer;
  pcm, back: array of Single;
  ms: TMemoryStream;
  mp3File, wavFile: string;
  info: TMP3WavInfo;
  err: string;
  peak, sa, sb, cross, corr: Double;
  t0: Int64;
begin
  Result := False;
  frames := RATE;
  SetLength(pcm, frames);
  for i := 0 to frames - 1 do
    pcm[i] := AMP * Sin(2 * Pi * TONE_HZ * i / RATE);

  Log('--- self test ---');
  Log(Format('input: %d frames, %d Hz, mono, %.3f peak', [frames, RATE, AMP]));
  Log(MP3SimdStatus);

  mp3File := DemoFile('output', '.mp3');
  wavFile := DemoFile('back', '.wav');

  { Encoded once into memory, then saved: encoding twice and keeping the second
    copy only to reach the file API would hide how long an encode actually
    takes. }
  ms := TMemoryStream.Create;
  try
    t0 := DemoTickCount;
    if not MP3EncodePcm(@pcm[0], frames, RATE, 1, 128, ms, err) then
    begin
      Log('encode FAILED: ' + err);
      Exit;
    end;
    Log(Format('encoded to %s in %d ms', [DemoSizeText(ms.Size),
      DemoTickCount - t0]));
    ms.SaveToFile(mp3File);
  finally
    ms.Free;
  end;
  Log('wrote ' + ExtractFileName(mp3File));

  t0 := DemoTickCount;
  if not MP3DecodeToWavFile(mp3File, wavFile, err) then
  begin
    Log('decode FAILED: ' + err);
    Exit;
  end;
  Log(Format('decoded to %s in %d ms', [DemoSizeText(DemoFileSize(wavFile)),
    DemoTickCount - t0]));

  if not MP3ProbeWavSizeFile(wavFile, info, err) then
  begin
    Log('probe FAILED: ' + err);
    Exit;
  end;
  SetLength(back, info.Frames * info.Channels);
  if not MP3ReadWavFile(wavFile, back, info, err) then
  begin
    Log('read FAILED: ' + err);
    Exit;
  end;

  { Level and energy only. The decoder delays the signal by a whole number of
    frames, so a sample by sample correlation would depend on where that delay
    happens to land; the peak and the energy do not. }
  peak := 0;
  cross := 0;
  sa := 0;
  sb := 0;
  for i := 0 to Length(back) - 1 do
    if Abs(back[i]) > peak then
      peak := Abs(back[i]);
  for i := 0 to Min(Length(pcm), Length(back)) - 1 do
  begin
    cross := cross + pcm[i] * back[i];
    sa := sa + Sqr(pcm[i]);
    sb := sb + Sqr(back[i]);
  end;
  corr := 0;
  if (sa > 0) and (sb > 0) then
    corr := cross / Sqrt(sa * sb);

  Log(Format('decoded: %d frames, %d Hz, %d ch, %s',
    [info.Frames, info.SampleRate, info.Channels,
     DemoDurationText(info.Frames, info.SampleRate)]));
  Log(Format('peak %.4f (input %.4f), raw correlation %.4f', [peak, AMP, corr]));

  Result := (peak > 0.45) and (peak < 0.56);
  if Result then
    Log('RESULT: PASS')
  else
    Log('RESULT: CHECK (peak outside 0.45..0.56)');
end;

procedure T_990_MP3_HelloWorld_Form.btnSelfTestClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    RunSelfTest;
  finally
    Screen.Cursor := crDefault;
  end;
end;

end.
