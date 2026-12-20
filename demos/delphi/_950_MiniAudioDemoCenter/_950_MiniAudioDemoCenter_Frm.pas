unit _950_MiniAudioDemoCenter_Frm;

{ **************************************************************************** }
{ * Demo centre - the entry point for the miniaudio lessons.                  * }
{ *                                                                          * }
{ * What it is for                                                           * }
{ *   Pick a lesson, read what it shows and which clicks to try, then start   * }
{ *   it. This window plays no sound itself; every lesson is its own exe in   * }
{ *   the same folder, so each one stays small and readable end to end.       * }
{ *                                                                          * }
{ * Click path                                                               * }
{ *   lesson in the list -> read the text on the right -> Start the lesson ->  * }
{ *   a lesson window opens -> close it and you are back here.                * }
{ *                                                                          * }
{ * Where the files are                                                      * }
{ *   The launcher looks for the lesson exes in ITS OWN folder, never in a     * }
{ *   hard wired path, so copying the whole Binary folder somewhere else      * }
{ *   keeps working.                                                          * }
{ *                                                                          * }
{ * Files, both next to the exe:                                              * }
{ *   _950_MiniAudioDemoCenter_run.log     written when the window closes      * }
{ *   _950_MiniAudioDemoCenter_screen.png  a picture of the window             * }
{ **************************************************************************** }

interface

uses
  System.SysUtils, System.Classes, System.Types,
  Winapi.Windows, Winapi.ShellAPI, Winapi.Messages,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.ComCtrls, Vcl.Graphics,
  Vcl.Imaging.pngimage;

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
       'the callback really wrote.' + sLineBreak + sLineBreak +
       'Try: switch between sine, square, triangle and sawtooth while it plays. ' +
       'The tone changes without a click because the generator keeps its phase.'),
    (Exe: '_952_MiniAudioPlayer.exe';
     Title: '2. Play a file (MP3, WAV, FLAC)';
     Summary: 'A real player: open, play, pause, seek, loop.';
     Body: 'A decoder feeds a device directly, which is why this one can seek: ' +
       'the playhead is a frame index, not a side effect of the engine. Drop any ' +
       'file on the window or press Open; WAV, MP3 and FLAC all take the same ' +
       'code path.' + sLineBreak + sLineBreak +
       'Try: drop an MP3 in from Explorer, scrub the strip while it plays, and ' +
       'watch the waveform stay with the sound.'),
    (Exe: '_953_MiniAudioSynth.exe';
     Title: '3. Synthesize';
     Summary: 'Eight generators, an LFO and a keyboard.';
     Body: 'Sine, square, triangle and sawtooth from the waveform generator, a ' +
       'pulse wave with adjustable duty, and white, pink and brown noise. Every ' +
       'sample is produced in the audio callback - no file behind any of it.' +
       sLineBreak + sLineBreak +
       'Try: pick Pulse and sweep the duty slider, then add the tremolo and play ' +
       'the note buttons like a small keyboard.'),
    (Exe: '_954_MiniAudioSpatial.exe';
     Title: '4. 3D sound';
     Summary: 'A source moving around a listener.';
     Body: 'One call turns a sound into a positioned source; after that, moving ' +
       'it is just coordinates. The pad shows the geometry the spatializer sees, ' +
       'and the line under it shows the gain and the doppler ratio it computed.' +
       sLineBreak + sLineBreak +
       'Try: headphones on, then drag Radius (gain falls) and Speed (pitch ' +
       'bends). Untick Orbit to park the source and hear the attenuation alone.')
  );

type
  T_950_MiniAudioDemoCenter_Form = class(TForm)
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
    procedure FormClose (Sender: TObject; var Action: TCloseAction);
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
    function ExeFolder: string;
    function ExePath (aIndex: Integer): string;
  public
    function RunSmoke: Integer;
  end;

var
  _950_MiniAudioDemoCenter_Form: T_950_MiniAudioDemoCenter_Form;

implementation

{$R *.dfm}

const
  COL_BG    = $00FBFBFB;
  COL_PANEL = $00F4F5F6;
  COL_TEXT  = $00202020;
  COL_MUTED = $00808080;
  COL_GREEN = $00407A2E;   { found }
  COL_RED   = $002E2E9E;   { missing, BGR }

function PrintWindow (hWnd: HWND; hdcBlt: HDC; nFlags: UINT): BOOL; stdcall;
  external 'user32.dll' name 'PrintWindow';

function GrabWindowPng (aForm: TForm; const aFileName: string): Boolean;
const
  PW_RENDERFULLCONTENT = 2;
var
  bmp: TBitmap;
  png: TPngImage;
  dc: HDC;
  ok: Boolean;
begin
  Result := False;
  bmp := TBitmap.Create;
  png := TPngImage.Create;
  try
    bmp.PixelFormat := pf32bit;
    bmp.Width := aForm.Width;
    bmp.Height := aForm.Height;
    ok := PrintWindow(aForm.Handle, bmp.Canvas.Handle, PW_RENDERFULLCONTENT);
    if not ok then
    begin
      dc := GetWindowDC(aForm.Handle);
      try
        ok := BitBlt(bmp.Canvas.Handle, 0, 0, bmp.Width, bmp.Height, dc, 0, 0, SRCCOPY);
      finally
        ReleaseDC(aForm.Handle, dc);
      end;
    end;
    if not ok then
      Exit;
    png.Assign(bmp);
    png.SaveToFile(aFileName);
    Result := True;
  finally
    png.Free;
    bmp.Free;
  end;
end;

{ ------------------------------------------------------------------- life -- }

procedure T_950_MiniAudioDemoCenter_Form.FormCreate (Sender: TObject);
begin
  FLog := TStringList.Create;
  FLogPath := ExeFolder + '_950_MiniAudioDemoCenter_run.log';
  FShotPath := ExeFolder + '_950_MiniAudioDemoCenter_screen.png';

  WhereLabel.Caption := ExeFolder;
  FillList;
  LessonList.ItemIndex := 0;
  ShowLesson(0);
  Log('launcher created, folder = ' + ExeFolder);
end;

procedure T_950_MiniAudioDemoCenter_Form.FormDestroy (Sender: TObject);
begin
  FLog.Free;
end;

procedure T_950_MiniAudioDemoCenter_Form.FormClose (Sender: TObject; var Action: TCloseAction);
begin
  Log('window closing');
  SaveSession(True);
end;

function T_950_MiniAudioDemoCenter_Form.ExeFolder: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
end;

function T_950_MiniAudioDemoCenter_Form.ExePath (aIndex: Integer): string;
begin
  Result := ExeFolder + Lessons[aIndex].Exe;
end;

procedure T_950_MiniAudioDemoCenter_Form.Log (const aText: string);
begin
  if FLog = nil then
    Exit;
  FLog.Add(FormatDateTime('yyyy-mm-dd hh:nn:ss', Now) + '  ' + aText);
end;

procedure T_950_MiniAudioDemoCenter_Form.SaveSession (aShot: Boolean);
begin
  if aShot then
    try
      GrabWindowPng(Self, FShotPath);
    except
    end;
  if FLog <> nil then
    try
      FLog.SaveToFile(FLogPath);
    except
    end;
end;

{ ------------------------------------------------------------------- list -- }

procedure T_950_MiniAudioDemoCenter_Form.FillList;
var
  i: Integer;
begin
  LessonList.Items.Clear;
  for i := 0 to LESSON_COUNT - 1 do
    LessonList.Items.Add(Lessons[i].Title);
end;

procedure T_950_MiniAudioDemoCenter_Form.ShowLesson (aIndex: Integer);
begin
  if (aIndex < 0) or (aIndex > LESSON_COUNT - 1) then
    Exit;
  DetailTitle.Caption := Lessons[aIndex].Title + '   -   ' + Lessons[aIndex].Summary;
  DetailMemo.Text := Lessons[aIndex].Body + sLineBreak + sLineBreak +
    'Program: ' + Lessons[aIndex].Exe + sLineBreak +
    'Folder:   the one this launcher sits in';
  RefreshStatus;
end;

procedure T_950_MiniAudioDemoCenter_Form.RefreshStatus;
var
  i: Integer;
  p: string;
begin
  i := LessonList.ItemIndex;
  if (i < 0) or (i > LESSON_COUNT - 1) then
    Exit;
  p := ExePath(i);
  if FileExists(p) then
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

procedure T_950_MiniAudioDemoCenter_Form.LessonListClick (Sender: TObject);
begin
  ShowLesson(LessonList.ItemIndex);
end;

procedure T_950_MiniAudioDemoCenter_Form.RunButtonClick (Sender: TObject);
var
  i: Integer;
  p: string;
begin
  i := LessonList.ItemIndex;
  if (i < 0) or (i > LESSON_COUNT - 1) then
    Exit;
  p := ExePath(i);
  if not FileExists(p) then
  begin
    MessageBox(Handle, PChar('This lesson is not built yet:' + sLineBreak +
      Lessons[i].Exe + sLineBreak + sLineBreak +
      'It has to sit in the same folder as this launcher.'), 'miniaudio',
      MB_ICONINFORMATION);
    Exit;
  end;
  { The working folder is the launcher's own folder, so every lesson finds its
    data files without a single absolute path. }
  ShellExecute(Handle, 'open', PChar(p), nil, PChar(ExeFolder), SW_SHOWNORMAL);
  Log('started ' + Lessons[i].Exe);
end;

procedure T_950_MiniAudioDemoCenter_Form.OpenButtonClick (Sender: TObject);
begin
  ShellExecute(Handle, 'open', PChar(ExeFolder), nil, nil, SW_SHOWNORMAL);
  Log('opened output folder');
end;

procedure T_950_MiniAudioDemoCenter_Form.CloseButtonClick (Sender: TObject);
begin
  Close;
end;

{ ------------------------------------------------------------------- smoke -- }

function T_950_MiniAudioDemoCenter_Form.RunSmoke: Integer;
var
  i: Integer;
begin
  Result := 0;
  for i := 0 to LESSON_COUNT - 1 do
  begin
    LessonList.ItemIndex := i;
    ShowLesson(i);
    Application.ProcessMessages;
    if FileExists(ExePath(i)) then
      Log(Format('smoke: %-32s found', [Lessons[i].Exe]))
    else
    begin
      Log(Format('smoke: %-32s MISSING', [Lessons[i].Exe]));
      Result := 1;
    end;
  end;
  LessonList.ItemIndex := 0;
  ShowLesson(0);
  Application.ProcessMessages;
  Log('smoke: done');
  SaveSession(True);
end;

end.
