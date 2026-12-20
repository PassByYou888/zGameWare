unit _950_MiniAudioDemoCenter_Frm;

{ ****************************************************************************
  Demo centre - the entry point for the miniaudio lessons.
  Ported from S:\MiniAudio_Demo\_950_MiniAudioDemoCenter (Delphi 13, VCL) to
  Lazarus 4.8 / FPC 3.2.2, LCL.  The lesson texts, the click path and the
  wording are unchanged; only the toolkit moved.

  What it is for
    Pick a lesson, read what it shows and which clicks to try, then start it.
    This window plays no sound itself; every lesson is its own exe in the same
    folder, so each one stays small and readable end to end.

  Click path
    lesson in the list -> read the text on the right -> Start the lesson -> a
    lesson window opens -> close it and you are back here.

  Where the files are
    The launcher looks for the lesson exes in ITS OWN folder, never in a hard
    wired path, so copying the whole Binary folder somewhere else keeps working.

  Files, both next to the exe:
    <exe>_run.log     written when the window closes
    <exe>_screen.png  a picture of the window

  Port notes
    1  ShellExecute for the lesson became a TProcess with CurrentDirectory set
       to this launcher's folder.  The reason is the same one the Delphi code
       gives: the child must inherit the folder as its working directory, or
       the lesson cannot find its own data file with a relative name.  TProcess
       sets that explicitly and needs no Windows unit.
    2  ShellExecute for the folder became LCLIntf.OpenDocument, which asks the
       desktop to open whatever the path is with its default handler.
    3  Winapi.MessageBox became Application.MessageBox, as in the other four.
    4  The screenshot helper moved to the shared unit _950_Kit.
    5  sLineBreak became LineEnding: the former is a resourcestring in some FPC
       configurations and would not be a constant in a typed constant.
  **************************************************************************** }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Types, Process,
  Controls, Forms, Graphics, StdCtrls, ExtCtrls, ComCtrls, Dialogs, LCLType,
  LCLIntf,
  _950_Kit;

type
  TLesson = record
    Exe: string;          { file name next to this launcher }
    Title: string;
    Summary: string;
    Body: string;
  end;

const
  LESSON_COUNT = 4;

  Lessons: array [0 .. LESSON_COUNT - 1] of TLesson = (
    (Exe: '_951_MiniAudioHello.exe';
     Title: '1. Hello, sound';
     Summary: 'Four calls and you hear a tone.';
     Body: 'The shortest possible program: init a context, describe a device, ' +
       'open it, fill the callback with samples, start. The panel on the left ' +
       'walks through those four calls; the scope on the right draws the samples ' +
       'the callback really wrote.' + LineEnding + LineEnding +
       'Try: switch between sine, square, triangle and sawtooth while it plays. ' +
       'The tone changes without a click because the generator keeps its phase.'),
    (Exe: '_952_MiniAudioPlayer.exe';
     Title: '2. Play a file (MP3, WAV, FLAC)';
     Summary: 'A real player: open, play, pause, seek, loop.';
     Body: 'A decoder feeds a device directly, which is why this one can seek: ' +
       'the playhead is a frame index, not a side effect of the engine. Drop any ' +
       'file on the window or press Open; WAV, MP3 and FLAC all take the same ' +
       'code path.' + LineEnding + LineEnding +
       'Try: drop an MP3 in from Explorer, scrub the strip while it plays, and ' +
       'watch the waveform stay with the sound.'),
    (Exe: '_953_MiniAudioSynth.exe';
     Title: '3. Synthesize';
     Summary: 'Eight generators, an LFO and a keyboard.';
     Body: 'Sine, square, triangle and sawtooth from the waveform generator, a ' +
       'pulse wave with adjustable duty, and white, pink and brown noise. Every ' +
       'sample is produced in the audio callback - no file behind any of it.' +
       LineEnding + LineEnding +
       'Try: pick Pulse and sweep the duty slider, then add the tremolo and play ' +
       'the note buttons like a small keyboard.'),
    (Exe: '_954_MiniAudioSpatial.exe';
     Title: '4. 3D sound';
     Summary: 'A source moving around a listener.';
     Body: 'One call turns a sound into a positioned source; after that, moving ' +
       'it is just coordinates. The pad shows the geometry the spatializer sees, ' +
       'and the line under it shows the gain and the doppler ratio it computed.' +
       LineEnding + LineEnding +
       'Try: headphones on, then drag Radius (gain falls) and Speed (pitch ' +
       'bends). Untick Orbit to park the source and hear the attenuation alone.')
  );

type
  T_950_MiniAudioDemoCenter_Frm = class(TForm)
    HeaderPanel: TPanel;
    TitleLabel: TLabel;
    SubTitleLabel: TLabel;
    UsageLabel: TLabel;
    WhereLabel: TLabel;
    LessonList: TListBox;
    DetailTitle: TLabel;
    DetailMemo: TMemo;
    RunButton: TButton;
    OpenButton: TButton;
    CloseButton: TButton;
    InfoBar: TStatusBar;
    procedure FormCreate (Sender: TObject);
    procedure FormDestroy (Sender: TObject);
    procedure FormClose (Sender: TObject; var CloseAction: TCloseAction);
    procedure LessonListClick (Sender: TObject);
    procedure RunButtonClick (Sender: TObject);
    procedure OpenButtonClick (Sender: TObject);
    procedure CloseButtonClick (Sender: TObject);
  private
    FLog: TStringList;
    FLogPath: string;
    FShotPath: string;
    procedure FillList;
    procedure ShowLesson (aIndex: Integer);
    procedure RefreshStatus;
    procedure Log (const aText: string);
    procedure SaveSession (aShot: Boolean);
    function ExePath (aIndex: Integer): string;
  public
    { Automation entry point: walk all four lessons, write the log and the
      picture, exit 0 when all four lesson executables are present. }
    function RunSmoke: Integer;
  end;

{ Not spelled _950_MiniAudioDemoCenter_Frm: FPC puts the unit name into the
  unit's own scope, so a global variable with that name is a duplicate. }
var
  MiniAudioDemoCenterForm: T_950_MiniAudioDemoCenter_Frm;

implementation

{$R *.lfm}

const
  COL_GREEN = $00407A2E;   { found, BGR }
  COL_RED   = $002E2E9E;   { missing, BGR }

{ ------------------------------------------------------------------- life -- }

procedure T_950_MiniAudioDemoCenter_Frm.FormCreate (Sender: TObject);
begin
  FLog := TStringList.Create;
  FLogPath := ExeSideFile ('_run.log');
  FShotPath := ExeSideFile ('_screen.png');

  WhereLabel.Caption := ExeFolder;
  FillList;
  LessonList.ItemIndex := 0;
  ShowLesson (0);
  Log ('launcher created, folder = ' + ExeFolder);
end;

procedure T_950_MiniAudioDemoCenter_Frm.FormDestroy (Sender: TObject);
begin
  FLog.Free;
end;

procedure T_950_MiniAudioDemoCenter_Frm.FormClose (Sender: TObject; var CloseAction: TCloseAction);
begin
  Log ('window closing');
  SaveSession (True);
end;

function T_950_MiniAudioDemoCenter_Frm.ExePath (aIndex: Integer): string;
begin
  Result := ExeFolder + Lessons[aIndex].Exe;
end;

procedure T_950_MiniAudioDemoCenter_Frm.Log (const aText: string);
begin
  if FLog = nil then
    Exit;
  FLog.Add (FormatDateTime ('yyyy-mm-dd hh:nn:ss', Now) + '  ' + aText);
end;

procedure T_950_MiniAudioDemoCenter_Frm.SaveSession (aShot: Boolean);
var
  shotOk: Boolean;
begin
  if aShot then
  begin
    shotOk := False;
    try
      shotOk := GrabWindowPng (Self, FShotPath);
    except
      { a read-only folder must never stop the launcher }
    end;
    if not shotOk then
      Log ('screenshot failed: the window could not be captured');
  end;
  if FLog <> nil then
    try
      FLog.SaveToFile (FLogPath);
    except
    end;
end;

{ ------------------------------------------------------------------- list -- }

procedure T_950_MiniAudioDemoCenter_Frm.FillList;
var
  i: Integer;
begin
  LessonList.Items.Clear;
  for i := 0 to LESSON_COUNT - 1 do
    LessonList.Items.Add (Lessons[i].Title);
end;

procedure T_950_MiniAudioDemoCenter_Frm.ShowLesson (aIndex: Integer);
begin
  if (aIndex < 0) or (aIndex > LESSON_COUNT - 1) then
    Exit;
  DetailTitle.Caption := Lessons[aIndex].Title + '   -   ' + Lessons[aIndex].Summary;
  DetailMemo.Text := Lessons[aIndex].Body + LineEnding + LineEnding +
    'Program: ' + Lessons[aIndex].Exe + LineEnding +
    'Folder:   the one this launcher sits in';
  RefreshStatus;
end;

procedure T_950_MiniAudioDemoCenter_Frm.RefreshStatus;
var
  i: Integer;
  p: string;
begin
  i := LessonList.ItemIndex;
  if (i < 0) or (i > LESSON_COUNT - 1) then
    Exit;
  p := ExePath (i);
  if FileExists (p) then
  begin
    InfoBar.SimpleText := 'ready - ' + Lessons[i].Exe;
    RunButton.Enabled := True;
    WhereLabel.Font.Color := COL_GREEN;
  end
  else
  begin
    InfoBar.SimpleText := 'not built yet - ' + Lessons[i].Exe + ' is missing from this folder';
    RunButton.Enabled := False;
    WhereLabel.Font.Color := COL_RED;
  end;
end;

procedure T_950_MiniAudioDemoCenter_Frm.LessonListClick (Sender: TObject);
begin
  ShowLesson (LessonList.ItemIndex);
end;

procedure T_950_MiniAudioDemoCenter_Frm.RunButtonClick (Sender: TObject);
var
  i: Integer;
  p: string;
  proc: TProcess;
  started: Boolean;
begin
  i := LessonList.ItemIndex;
  if (i < 0) or (i > LESSON_COUNT - 1) then
    Exit;
  p := ExePath (i);
  if not FileExists (p) then
  begin
    Application.MessageBox (PChar ('This lesson is not built yet:' + LineEnding +
      Lessons[i].Exe + LineEnding + LineEnding +
      'It has to sit in the same folder as this launcher.'), 'miniaudio',
      MB_ICONINFORMATION);
    Exit;
  end;

  { The working folder is the launcher's own folder, so every lesson finds its
    data files without a single absolute path.  TProcess takes the folder as an
    explicit property; the child outlives this object, so Free (not Close) is
    the right cleanup - it only releases our handle. }
  started := False;
  proc := TProcess.Create (nil);
  try
    proc.Executable := p;
    proc.CurrentDirectory := ExeFolder;
    try
      proc.Execute;
      started := True;
    except
      on E: Exception do
      begin
        Log ('could not start ' + Lessons[i].Exe + ': ' + E.Message);
        Application.MessageBox (PChar ('The lesson could not be started:' +
          LineEnding + E.Message), 'miniaudio', MB_ICONWARNING);
      end;
    end;
  finally
    proc.Free;
  end;
  if started then
    Log ('started ' + Lessons[i].Exe);
end;

procedure T_950_MiniAudioDemoCenter_Frm.OpenButtonClick (Sender: TObject);
begin
  OpenDocument (ExeFolder);
  Log ('opened output folder');
end;

procedure T_950_MiniAudioDemoCenter_Frm.CloseButtonClick (Sender: TObject);
begin
  Close;
end;

{ ------------------------------------------------------------------- smoke -- }

function T_950_MiniAudioDemoCenter_Frm.RunSmoke: Integer;
var
  i: Integer;
begin
  { -smoke big: grow the window first, so the picture shows the anchors doing
    their job (the list keeps its width, the detail pane and the buttons take
    the rest, the status bar stays on the bottom edge). }
  if SameText (ParamStr (2), 'big') then
  begin
    Width := 1240;
    Height := 840;
    Application.ProcessMessages;
    Log ('smoke: resized to ' + IntToStr (Width) + 'x' + IntToStr (Height));
  end;

  Result := 0;
  for i := 0 to LESSON_COUNT - 1 do
  begin
    LessonList.ItemIndex := i;
    ShowLesson (i);
    Application.ProcessMessages;
    if FileExists (ExePath (i)) then
      Log (Format ('smoke: %-32s found', [Lessons[i].Exe]))
    else
    begin
      Log (Format ('smoke: %-32s MISSING', [Lessons[i].Exe]));
      Result := 1;
    end;
  end;
  LessonList.ItemIndex := 0;
  ShowLesson (0);
  Application.ProcessMessages;
  Log ('smoke: done');
  SaveSession (True);
end;

end.
