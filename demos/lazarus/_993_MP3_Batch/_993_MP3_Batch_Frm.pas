unit _993_MP3_Batch_Frm;

{ _993_MP3_Batch - the library used on more than one file at a time.

  Ported from the Delphi/VCL original; the visible contract is unchanged.

  Three folder level scenarios:

    1. WAV -> MP3   every selected .wav becomes a .mp3 beside it
    2. MP3 -> WAV   every selected .mp3 becomes <name>_dec.wav
    3. Round trip   encode, decode the result, compare peak level in and out

  Which files are selected is decided by two settings, and the default pair is
  the safe one. The folder box starts at the folder the exe sits in, and
  "Only files named after this exe" is ticked, so a fresh run converts the
  demo's own WAVs and nothing else - the suite's rule is that every file a demo
  touches carries the exe's name, and a batch tool that quietly rewrote the
  other demos' files would break it. Untick the box, or point the folder box
  somewhere else, to work on real material.

  Files, all next to the exe and named after it:
    _993_MP3_Batch_sample1.wav    a test tone, written by "Make sample WAVs"
    _993_MP3_Batch_sample2.wav
    _993_MP3_Batch_sample3.wav
    _993_MP3_Batch_sample1.mp3    what mode 1 produces
    _993_MP3_Batch_roundtrip.mp3  scratch file of mode 3, removed again
    _993_MP3_Batch_run.log        the memo content
    _993_MP3_Batch_screen.png     the window, written on close

  The layout lives in the .lfm; no control is created in code. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes, StrUtils,
  { SelectDirectory lives in Dialogs under LCL; under VCL it is in Vcl.FileCtrl.
    The call itself is identical, which is why only this uses clause changed. }
  Forms, Controls, StdCtrls, ComCtrls, Dialogs, ExtCtrls;

type
  T_993_MP3_Batch_Form = class(TForm)
    lblTitle: TLabel;
    lblFolder: TLabel;
    edtFolder: TEdit;
    btnBrowseFolder: TButton;
    rgMode: TRadioGroup;
    lblBitrate: TLabel;
    cboBitrate: TComboBox;
    chkOnlyOurs: TCheckBox;
    chkSkipExisting: TCheckBox;
    chkSimd: TCheckBox;
    btnSampleSet: TButton;
    btnRun: TButton;
    pb: TProgressBar;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnBrowseFolderClick(Sender: TObject);
    procedure btnSampleSetClick(Sender: TObject);
    procedure btnRunClick(Sender: TObject);
    procedure chkSimdClick(Sender: TObject);
  private
    FHeadless: Boolean;
    { Set while the form syncs its controls to the library; LCL fires OnClick
      when Checked is assigned in code and VCL does not. }
    FUpdating: Boolean;
    procedure Log(const aText: string);
    procedure Busy(aOn: Boolean);
    { Files this run may touch: the exe's own when chkOnlyOurs is set. }
    function CollectFiles(const aFolder, aExt: string; aList: TStrings): Integer;
    { Removes this demo's leftovers from aFolder so a repeated self test starts
      from the same state as the first one. }
    function ClearOwnFiles(const aFolder: string): Integer;
    function RunMode(aMode, aBitrate: Integer; const aFolder: string): Boolean;
    function EncodeOne(const aWav, aMp3: string; aBitrate: Integer): Boolean;
    function DecodeOne(const aMp3, aWav: string): Boolean;
    function LevelOf(const aWav: string; out aPeak, aRms: Double): Boolean;
  public
    procedure SaveExitArtifacts;
    { Two tones, then all three modes over the folder given to it. }
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _993_MP3_Batch_Form: T_993_MP3_Batch_Form;

implementation

uses
  GW.MP3, _MP3_Demo_Common;

{$R *.lfm}

procedure T_993_MP3_Batch_Form.FormCreate(Sender: TObject);
begin
  { The exe's own folder is the default working folder: every path the demo
    writes is then relative to the exe and survives being copied anywhere. }
  edtFolder.Text := ExcludeTrailingPathDelimiter(DemoDir);
  if edtFolder.Text = '' then
    edtFolder.Text := '.';
  rgMode.ItemIndex := 0;
  cboBitrate.ItemIndex := 2;
  { Safe default: a fresh run only touches the demo's own files, so pressing Run
    by accident cannot rewrite the other demos' WAVs that share the folder. }
  chkOnlyOurs.Checked := True;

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

  Log('GW.MP3 ' + MP3_LIBRARY_VERSION + ' - batch demo.');
  Log('Pick a folder, pick a mode, press Run. Files are converted beside their source.');
  Log(MP3SimdStatus);
end;

procedure T_993_MP3_Batch_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

procedure T_993_MP3_Batch_Form.Log(const aText: string);
begin
  _MP3_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

procedure T_993_MP3_Batch_Form.Busy(aOn: Boolean);
begin
  { Real progress is available here - one step per file - so the bar counts
    files instead of pretending to know how far inside a single file it is. }
  if aOn then
    Screen.Cursor := crHourGlass
  else
  begin
    Screen.Cursor := crDefault;
    pb.Position := 0;
  end;
  Application.ProcessMessages;
end;

procedure T_993_MP3_Batch_Form.SaveExitArtifacts;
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

procedure T_993_MP3_Batch_Form.chkSimdClick(Sender: TObject);
begin
  if FUpdating then
    Exit;
  MP3SetSimdEnabled(chkSimd.Checked);
  Log(MP3SimdStatus);
end;

procedure T_993_MP3_Batch_Form.btnBrowseFolderClick(Sender: TObject);
var
  dir: string;
begin
  dir := edtFolder.Text;
  if SelectDirectory('Pick the folder to convert', '', dir) then
    edtFolder.Text := ExcludeTrailingPathDelimiter(dir);
end;

procedure T_993_MP3_Batch_Form.btnSampleSetClick(Sender: TObject);
var
  folder, wav: string;
  i: Integer;
  freq, amp: Double;
  ch: Integer;
begin
  folder := IncludeTrailingPathDelimiter(edtFolder.Text);
  if not SysUtils.DirectoryExists(folder) then
  begin
    Log('folder does not exist: ' + folder);
    Exit;
  end;
  for i := 1 to 3 do
  begin
    wav := folder + DemoBaseName + '_sample' + IntToStr(i) + '.wav';
    { Three different shapes so the batch is not three copies of one file: a
      mono tone, a stereo tone at another pitch, and a shorter quiet one. }
    case i of
      1: begin ch := 1; freq := 440; amp := 0.5; end;
      2: begin ch := 2; freq := 880; amp := 0.4; end;
    else
      ch := 1; freq := 220; amp := 0.2;
    end;
    if DemoMakeToneWav(wav, DEMO_TONE_RATE, DEMO_TONE_RATE, ch, freq, amp) then
      Log('wrote ' + ExtractFileName(wav))
    else
      Log('could not write ' + ExtractFileName(wav));
  end;
end;

function T_993_MP3_Batch_Form.CollectFiles(const aFolder, aExt: string;
  aList: TStrings): Integer;
var
  sr: TSearchRec;
  base, mask: string;
begin
  aList.Clear;
  base := IncludeTrailingPathDelimiter(aFolder);
  if chkOnlyOurs.Checked then
    mask := DemoBaseName + '*' + aExt
  else
    mask := '*' + aExt;
  if FindFirst(base + mask, faAnyFile and not faDirectory, sr) <> 0 then
  begin
    Result := 0;
    Exit;
  end;
  try
    repeat
      if (sr.Name <> '.') and (sr.Name <> '..') then
        aList.Add(base + sr.Name);
    until FindNext(sr) <> 0;
  finally
    FindClose(sr);
  end;
  Result := aList.Count;
end;

function T_993_MP3_Batch_Form.ClearOwnFiles(const aFolder: string): Integer;
var
  sr: TSearchRec;
  base: string;
  hits: TStringList;
  i: Integer;
begin
  Result := 0;
  base := IncludeTrailingPathDelimiter(aFolder);
  hits := TStringList.Create;
  try
    { Collected first, deleted afterwards: deleting while the search handle is
      open is allowed on NTFS but the enumeration then skips entries. }
    if FindFirst(base + DemoBaseName + '*', faAnyFile and not faDirectory, sr) = 0 then
    try
      repeat
        if (sr.Name <> '.') and (sr.Name <> '..') then
          hits.Add(base + sr.Name);
      until FindNext(sr) <> 0;
    finally
      FindClose(sr);
    end;
    for i := 0 to hits.Count - 1 do
      if SysUtils.DeleteFile(hits[i]) then
        Inc(Result);
  finally
    hits.Free;
  end;
end;

function T_993_MP3_Batch_Form.EncodeOne(const aWav, aMp3: string;
  aBitrate: Integer): Boolean;
var
  err: string;
begin
  Result := MP3EncodeWavFile(aWav, aMp3, aBitrate, err);
  if not Result then
    Log('  encode failed: ' + err);
end;

function T_993_MP3_Batch_Form.DecodeOne(const aMp3, aWav: string): Boolean;
var
  err: string;
begin
  Result := MP3DecodeToWavFile(aMp3, aWav, err);
  if not Result then
    Log('  decode failed: ' + err);
end;

function T_993_MP3_Batch_Form.LevelOf(const aWav: string; out aPeak,
  aRms: Double): Boolean;
var
  info: TMP3WavInfo;
  pcm: array of Single;
  i, n: Integer;
  err: string;
  sum: Double;
begin
  Result := False;
  aPeak := 0;
  aRms := 0;
  pcm := nil;
  if not MP3ProbeWavSizeFile(aWav, info, err) then
    Exit;
  n := info.Frames * info.Channels;
  if n <= 0 then
    Exit(True);
  SetLength(pcm, n);
  if not MP3ReadWavFile(aWav, pcm, info, err) then
    Exit;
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

function T_993_MP3_Batch_Form.RunMode(aMode, aBitrate: Integer;
  const aFolder: string): Boolean;
var
  files: TStringList;
  i, ok, fail, checked: Integer;
  src, dst, scratch: string;
  peakIn, rmsIn, peakOut, rmsOut, ratio: Double;
  t0: Int64;
  ext, suffix: string;
begin
  Result := False;
  files := TStringList.Create;
  try
    case aMode of
      1: ext := '.mp3';
    else
      ext := '.wav';
    end;
    if CollectFiles(aFolder, ext, files) = 0 then
    begin
      Log('nothing to do: no ' + ext + ' ' + IfThen(chkOnlyOurs.Checked,
        'named ' + DemoBaseName + '*', '') + ' in ' + aFolder);
      Exit;
    end;
    Log(Format('mode %d over %d file(s) at %d kbps', [aMode, files.Count, aBitrate]));
    t0 := DemoTickCount;
    pb.Max := files.Count;
    pb.Position := 0;
    ok := 0;
    fail := 0;
    checked := 0;
    for i := 0 to files.Count - 1 do
    begin
      src := files[i];
      pb.Position := i;
      Application.ProcessMessages;
      case aMode of
        0:
          begin
            dst := ChangeFileExt(src, '.mp3');
            if chkSkipExisting.Checked and FileExists(dst) then
            begin
              Log(ExtractFileName(src) + ' -> skipped, target exists');
              Inc(ok);
            end
            else if EncodeOne(src, dst, aBitrate) then
            begin
              Log(Format('%s -> %s (%s)', [ExtractFileName(src), ExtractFileName(dst),
                DemoSizeText(DemoFileSize(dst))]));
              Inc(ok);
            end
            else
              Inc(fail);
          end;
        1:
          begin
            { A separate name rather than the same one back: overwriting the
              source would leave the folder holding a WAV that used to be an
              MP3 and could not be converted twice. }
            suffix := '_dec.wav';
            dst := ChangeFileExt(src, '') + suffix;
            if chkSkipExisting.Checked and FileExists(dst) then
            begin
              Log(ExtractFileName(src) + ' -> skipped, target exists');
              Inc(ok);
            end
            else if DecodeOne(src, dst) then
            begin
              Log(Format('%s -> %s (%s)', [ExtractFileName(src), ExtractFileName(dst),
                DemoSizeText(DemoFileSize(dst))]));
              Inc(ok);
            end
            else
              Inc(fail);
          end;
      else
        begin
          { The scratch stream lives beside the source like every other file of
            this demo, and is removed again so a run leaves no debris. }
          scratch := IncludeTrailingPathDelimiter(aFolder) + DemoBaseName +
            '_roundtrip.mp3';
          dst := ChangeFileExt(src, '') + '_dec.wav';
          if not LevelOf(src, peakIn, rmsIn) then
          begin
            Log(ExtractFileName(src) + ' -> cannot read input');
            Inc(fail);
            Continue;
          end;
          if not EncodeOne(src, scratch, aBitrate) then
          begin
            Inc(fail);
            Continue;
          end;
          if not DecodeOne(scratch, dst) then
          begin
            SysUtils.DeleteFile(scratch);
            Inc(fail);
            Continue;
          end;
          SysUtils.DeleteFile(scratch);
          if not LevelOf(dst, peakOut, rmsOut) then
          begin
            Inc(fail);
            Continue;
          end;
          ratio := 0;
          if peakIn > 0 then
            ratio := peakOut / peakIn;
          Inc(checked);
          Log(Format('%s -> peak %.3f -> %.3f (ratio %.3f)',
            [ExtractFileName(src), peakIn, peakOut, ratio]));
          if (ratio > 0.8) and (ratio < 1.25) then
            Inc(ok)
          else
            Inc(fail);
        end;
      end;
    end;
    pb.Position := files.Count;
    Log(Format('done: %d ok, %d failed, %d compared, %d ms', [ok, fail, checked,
      DemoTickCount - t0]));
    Result := (fail = 0);
    if Result then
      Log('RESULT: PASS')
    else
      Log('RESULT: CHECK');
  finally
    files.Free;
  end;
end;

procedure T_993_MP3_Batch_Form.btnRunClick(Sender: TObject);
var
  folder: string;
begin
  folder := Trim(edtFolder.Text);
  if not SysUtils.DirectoryExists(folder) then
  begin
    Log('folder does not exist: ' + folder);
    Exit;
  end;
  Busy(True);
  try
    RunMode(rgMode.ItemIndex, StrToIntDef(cboBitrate.Text, 128),
      IncludeTrailingPathDelimiter(folder));
  finally
    Busy(False);
  end;
end;

function T_993_MP3_Batch_Form.RunSelfTest: Boolean;
var
  folder: string;
  made: TStringList;
  i: Integer;
begin
  Result := False;
  { The self test runs in its own folder under ..\Temp: it must not convert
    whatever else happens to sit beside the exe, and scratch space belongs under
    the project's Temp, never beside the binaries. }
  folder := IncludeTrailingPathDelimiter(DemoDir) + '..' +
    PathDelim + 'Temp' + PathDelim + '_993_MP3_Batch';
  folder := ExpandFileName(folder);
  if not SysUtils.DirectoryExists(folder) and not SysUtils.ForceDirectories(folder) then
  begin
    Log('cannot create the test folder ' + folder);
    Exit;
  end;

  Log('--- self test ---');
  Log(Format('cleared %d leftover file(s) from the test folder',
    [ClearOwnFiles(folder)]));
  chkOnlyOurs.Checked := True;
  chkSkipExisting.Checked := False;

  made := TStringList.Create;
  try
    for i := 1 to 2 do
      made.Add(folder + PathDelim + DemoBaseName + '_sample' + IntToStr(i) + '.wav');
    if not DemoMakeToneWav(made[0], DEMO_TONE_RATE, DEMO_TONE_RATE, 1, 440, 0.5) then
    begin
      Log('tone 1 FAILED');
      Exit;
    end;
    if not DemoMakeToneWav(made[1], DEMO_TONE_RATE * 2, DEMO_TONE_RATE, 2, 880, 0.4) then
    begin
      Log('tone 2 FAILED');
      Exit;
    end;
    Log('two tones in ' + folder);

    Log('scenario 1: wav -> mp3');
    if not RunMode(0, 128, folder) then
    begin
      Log('scenario 1 FAILED');
      Exit;
    end;
    for i := 0 to made.Count - 1 do
      if not FileExists(ChangeFileExt(made[i], '.mp3')) then
      begin
        Log('scenario 1 left no mp3 for ' + ExtractFileName(made[i]));
        Exit;
      end;

    Log('scenario 2: mp3 -> wav');
    chkSkipExisting.Checked := False;
    if not RunMode(1, 128, folder) then
    begin
      Log('scenario 2 FAILED');
      Exit;
    end;

    Log('scenario 3: round trip');
    if not RunMode(2, 128, folder) then
    begin
      Log('scenario 3 FAILED');
      Exit;
    end;
    if FileExists(folder + PathDelim + DemoBaseName + '_roundtrip.mp3') then
    begin
      Log('scenario 3 left its scratch file behind');
      Exit;
    end;

    Log('RESULT: PASS');
    Result := True;
  finally
    made.Free;
  end;
end;

end.
