unit _991_MP3_Encode_Frm;

{ _991_MP3_Encode - the encoder half of GW.MP3, driven the way an application
  would drive it.

  Ported from the Delphi/VCL original; the visible contract is unchanged.

  Pick a WAV, or press "Make test tone" and the demo writes one next to its own
  exe; pick a bitrate; press Encode. What lands in the MP3 file is then read
  back from the file itself, not from what the encoder claimed, so a stream
  whose header disagrees with the bitrate shows up immediately.

  Files, all in the exe's folder and named after it:
    _991_MP3_Encode_input.wav    the test tone, when one is asked for
    _991_MP3_Encode_output.mp3   the default target
    _991_MP3_Encode_run.log      the memo content
    _991_MP3_Encode_screen.png   the window, written on close

  The layout is in the .lfm; no control is created in code. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes,
  Forms, Controls, StdCtrls, ComCtrls, Dialogs;

type
  T_991_MP3_Encode_Form = class(TForm)
    lblTitle: TLabel;
    lblIn: TLabel;
    edtIn: TEdit;
    btnBrowseIn: TButton;
    lblOut: TLabel;
    edtOut: TEdit;
    btnBrowseOut: TButton;
    lblInfo: TLabel;
    lblBitrate: TLabel;
    cboBitrate: TComboBox;
    btnTone: TButton;
    btnEncode: TButton;
    pb: TProgressBar;
    memoLog: TMemo;
    dlgOpen: TOpenDialog;
    dlgSave: TSaveDialog;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnBrowseInClick(Sender: TObject);
    procedure btnBrowseOutClick(Sender: TObject);
    procedure btnToneClick(Sender: TObject);
    procedure btnEncodeClick(Sender: TObject);
  private
    FHeadless: Boolean;
    procedure Log(const aText: string);
    procedure SuggestOutput;
    procedure ProbeInput;
    procedure Busy(aOn: Boolean);
  public
    procedure SaveExitArtifacts;
    { Tone -> MP3, then the header read back. True when the file is sane. }
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _991_MP3_Encode_Form: T_991_MP3_Encode_Form;

implementation

uses
  GW.MP3, _MP3_Demo_Common;

{$R *.lfm}

procedure T_991_MP3_Encode_Form.FormCreate(Sender: TObject);
begin
  Caption := 'GW.MP3 - Encoder (WAV to MP3)';
  lblTitle.Caption := 'Encoder: WAV to MP3';

  cboBitrate.Items.Clear;
  cboBitrate.Items.Add('32');
  cboBitrate.Items.Add('48');
  cboBitrate.Items.Add('64');
  cboBitrate.Items.Add('96');
  cboBitrate.Items.Add('128');
  cboBitrate.Items.Add('160');
  cboBitrate.Items.Add('192');
  cboBitrate.Items.Add('224');
  cboBitrate.Items.Add('256');
  cboBitrate.Items.Add('320');
  cboBitrate.ItemIndex := 4;

  { Browsing starts where the demo lives, so a copied folder opens on its own
    files instead of on whatever folder the last program happened to use. }
  dlgOpen.InitialDir := DemoDir;
  dlgSave.InitialDir := DemoDir;

  Log('GW.MP3 ' + MP3_LIBRARY_VERSION + ' - encoder demo.');
  Log('Input: WAV, 32 / 44.1 / 48 kHz, mono or stereo, 8 / 16 / 24 / 32 bit or float.');
  Log('Test tone and default output are written next to this exe.');
end;

procedure T_991_MP3_Encode_Form.Log(const aText: string);
begin
  _MP3_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

procedure T_991_MP3_Encode_Form.Busy(aOn: Boolean);
begin
  { A marquee bar says "working, length unknown", which is the truth: the
    encode call has no progress callback, and a solid fraction would be a number
    the code invented. LCL and VCL both carry pbstMarquee. }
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

procedure T_991_MP3_Encode_Form.SaveExitArtifacts;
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

procedure T_991_MP3_Encode_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

procedure T_991_MP3_Encode_Form.SuggestOutput;
begin
  if edtIn.Text = '' then
    Exit;
  edtOut.Text := ChangeFileExt(edtIn.Text, '.mp3');
end;

procedure T_991_MP3_Encode_Form.ProbeInput;
var
  info: TMP3WavInfo;
  err: string;
begin
  if (edtIn.Text = '') or not FileExists(edtIn.Text) then
    Exit;
  if not MP3ProbeWavSizeFile(edtIn.Text, info, err) then
  begin
    Log('cannot read input: ' + err);
    Exit;
  end;
  lblInfo.Caption := Format('%d Hz, %d channel(s), %s, %s',
    [info.SampleRate, info.Channels, DemoDurationText(info.Frames, info.SampleRate),
     DemoSizeText(DemoFileSize(edtIn.Text))]);
  Log('input: ' + lblInfo.Caption);
  if (info.SampleRate <> 32000) and (info.SampleRate <> 44100) and
     (info.SampleRate <> 48000) then
    Log('note: MPEG-1 Layer III only carries 32 / 44.1 / 48 kHz; this file will be refused.');
end;

procedure T_991_MP3_Encode_Form.btnBrowseInClick(Sender: TObject);
begin
  if dlgOpen.Execute then
  begin
    edtIn.Text := dlgOpen.FileName;
    SuggestOutput;
    ProbeInput;
  end;
end;

procedure T_991_MP3_Encode_Form.btnBrowseOutClick(Sender: TObject);
begin
  if edtOut.Text <> '' then
    dlgSave.FileName := edtOut.Text;
  if dlgSave.Execute then
    edtOut.Text := dlgSave.FileName;
end;

procedure T_991_MP3_Encode_Form.btnToneClick(Sender: TObject);
var
  wav: string;
begin
  wav := DemoFile('input', '.wav');
  if not DemoMakeToneWav(wav, DEMO_TONE_RATE * 3, DEMO_TONE_RATE, 2, 440, 0.5) then
  begin
    Log('could not write the test tone to ' + wav);
    Exit;
  end;
  edtIn.Text := wav;
  edtOut.Text := DemoFile('output', '.mp3');
  Log('wrote a 3 s 440 Hz stereo tone: ' + ExtractFileName(wav));
  ProbeInput;
end;

procedure T_991_MP3_Encode_Form.btnEncodeClick(Sender: TObject);
var
  inInfo, outInfo: TMP3WavInfo;
  err: string;
  kbps: Integer;
  t0: Int64;
begin
  if (edtIn.Text = '') or not FileExists(edtIn.Text) then
  begin
    Log('pick an input WAV first.');
    Exit;
  end;
  if edtOut.Text = '' then
  begin
    Log('pick an output file first.');
    Exit;
  end;
  kbps := StrToIntDef(cboBitrate.Text, 128);
  if not MP3ProbeWavSizeFile(edtIn.Text, inInfo, err) then
  begin
    Log('input refused: ' + err);
    Exit;
  end;

  Busy(True);
  try
    t0 := DemoTickCount;
    if not MP3EncodeWavFile(edtIn.Text, edtOut.Text, kbps, err) then
    begin
      Log('encode FAILED: ' + err);
      Exit;
    end;
  finally
    Busy(False);
  end;

  Log(Format('%s of %d Hz, %d ch encoded in %d ms -> %s',
    [DemoDurationText(inInfo.Frames, inInfo.SampleRate), inInfo.SampleRate,
     inInfo.Channels, DemoTickCount - t0, DemoSizeText(DemoFileSize(edtOut.Text))]));
  if MP3ProbeMp3File(edtOut.Text, outInfo, err) then
  begin
    Log(Format('output header: %d Hz, %d ch, %d frames, %s', [outInfo.SampleRate,
      outInfo.Channels, outInfo.Frames,
      DemoDurationText(outInfo.Frames, outInfo.SampleRate)]));
    if outInfo.SampleRate = inInfo.SampleRate then
      Log('RESULT: PASS')
    else
      Log(Format('RESULT: CHECK (rate changed, %d -> %d)', [inInfo.SampleRate,
        outInfo.SampleRate]));
  end
  else
    Log('output header unreadable: ' + err);
end;

function T_991_MP3_Encode_Form.RunSelfTest: Boolean;
var
  wav, mp3: string;
  info: TMP3WavInfo;
  err: string;
  size: Int64;
  t0: Int64;
begin
  Result := False;
  wav := DemoFile('input', '.wav');
  mp3 := DemoFile('output', '.mp3');
  Log('--- self test ---');

  if not DemoMakeToneWav(wav, DEMO_TONE_RATE, DEMO_TONE_RATE, 1, 440, 0.5) then
  begin
    Log('tone FAILED');
    Exit;
  end;
  t0 := DemoTickCount;
  if not MP3EncodeWavFile(wav, mp3, 128, err) then
  begin
    Log('encode FAILED: ' + err);
    Exit;
  end;
  if not FileExists(mp3) then
  begin
    Log('no output file at ' + mp3);
    Exit;
  end;
  size := DemoFileSize(mp3);
  if not MP3ProbeMp3File(mp3, info, err) then
  begin
    Log('probe FAILED: ' + err);
    Exit;
  end;
  Log(Format('one second 440 Hz mono at 128 kbps -> %s in %d ms, header %d Hz %d ch %d frames',
    [DemoSizeText(size), DemoTickCount - t0, info.SampleRate, info.Channels,
     info.Frames]));
  { 128 kbps for one second is about 16 kB. Under 8 kB means the frame writer
    stopped early, over 24 kB means padding ran away. }
  Result := (size > 8000) and (size < 24000) and (info.SampleRate = 44100) and
    (info.Channels = 1);
  if Result then
    Log('RESULT: PASS')
  else
    Log('RESULT: CHECK (size or header out of range)');
end;

end.
