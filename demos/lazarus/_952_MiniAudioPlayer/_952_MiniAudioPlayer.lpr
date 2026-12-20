program _952_MiniAudioPlayer;

{ Lesson 2 - play a real file, as a window you can play with.
  Ported from S:\MiniAudio_Demo\_952_MiniAudioPlayer.dpr (Delphi 13, VCL).

  The window and every control in it live in _952_MiniAudioPlayer_Frm.lfm; this
  file only starts the LCL application. The decoder, the device and the
  playback logic are in the form unit.

  Output goes to ..\Binary (the .lpi puts it there), the compiler temporaries go
  to ..\Temp\lib. Nothing is read or written outside the folder the exe sits in.

  -smoke: load the bundled wav, play for 1.5 s, seek to 0.5, write
  <exe>_run.log and <exe>_screen.png next to the exe, decode the wav, the mp3
  and the flac in turn, and exit with 0 only when the device really produced
  sound, the seek landed and all three samples decoded. No mouse involved.
  -smoke big: same, after resizing the window to 1200x860 (anchor check).
  -rects: write <exe>_rects.txt with every control's client rectangle and exit.
  A mouse-driving harness reads it; the normal run never does. }

{$mode objfpc}{$H+}

{ On Unix the RTL needs a thread manager linked before anything else, otherwise
  the Z.Core compute pool aborts at unit init (error 232).  The usual resource
  directive is left out on purpose: this port keeps no version resource, and
  the Lazarus project has none to import. }
uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  SysUtils,
  Interfaces,   { the LCL widgetset; without it a GUI program links nothing }
  Forms, LCLProc,
  _950_Kit,
  _952_MiniAudioPlayer_Frm;

type
  { FPC only accepts a method here, not a plain procedure.  The handler also
    keeps an unattended -smoke run from stopping on a modal box nobody can
    close: the failure lands in a file next to the exe instead. }
  TExcLogger = class
  public
    procedure Handle (Sender: TObject; E: Exception);
  end;

procedure TExcLogger.Handle (Sender: TObject; E: Exception);
var
  F: TextFile;
  LPath: string;
begin
  LPath := ExtractFilePath (ParamStr (0)) + '_952_MiniAudioPlayer_exception.log';
  AssignFile (F, LPath);
  try
    if FileExists (LPath) then
      Append (F)
    else
      Rewrite (F);
    WriteLn (F, FormatDateTime ('hh:nn:ss.zzz', Now), '  ', E.ClassName, ': ', E.Message);
    DumpExceptionBackTrace (F);
    CloseFile (F);
  except
    { never let the logger itself hide the original failure }
  end;
end;

var
  LLogger: TExcLogger;
begin
  Application.Initialize;
  Application.Title := 'MiniAudio 952 - Player';
  LLogger := TExcLogger.Create;
  Application.OnException := @LLogger.Handle;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm (T_952_MiniAudioPlayer_Form, MiniAudioPlayerForm);
  MiniAudioPlayerForm.Show;

  { -rects: write <exe>_rects.txt (every control, client coordinates) and leave.
    The mouse-driving harness reads that file so it clicks real widgets instead
    of hard-coded pixel guesses.  Nothing in the normal run touches it. }
  if SameText (ParamStr (1), '-rects') then
  begin
    Application.ProcessMessages;
    DumpControlRects (MiniAudioPlayerForm, ExeSideFile ('_rects.txt'));
    LLogger.Free;
    Halt (0);
  end;

  if SameText (ParamStr (1), '-smoke') then
  begin
    ExitCode := MiniAudioPlayerForm.RunSmoke;
    LLogger.Free;
    Halt (ExitCode);
  end;

  Application.Run;
  LLogger.Free;
end.
