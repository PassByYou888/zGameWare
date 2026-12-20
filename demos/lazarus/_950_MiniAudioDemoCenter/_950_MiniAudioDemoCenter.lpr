program _950_MiniAudioDemoCenter;

{ Demo centre - the entry point for the miniaudio lessons.
  Ported from S:\MiniAudio_Demo\_950_MiniAudioDemoCenter.dpr (Delphi 13, VCL).

  The window lives in _950_MiniAudioDemoCenter_Frm.lfm; this file only starts
  the LCL application.  Nothing here touches audio.

  Every lesson is a separate exe in the SAME folder as this launcher, so the
  whole folder can be copied anywhere and still works.  There is no absolute
  path in the launcher, not even for the source folders.

  Output goes to ..\Binary (the .lpi puts it there), the compiler temporaries go
  to ..\Temp\lib.

  -smoke: walk all four lessons, write <exe>_run.log and <exe>_screen.png next
  to the exe, exit 0 when all four lesson executables are present.
  -smoke big: same, after resizing the window to 1240x840 (anchor check).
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
  _950_MiniAudioDemoCenter_Frm;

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
  LPath := ExtractFilePath (ParamStr (0)) + '_950_MiniAudioDemoCenter_exception.log';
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
  Application.Title := 'MiniAudio 950 - Demo centre';
  LLogger := TExcLogger.Create;
  Application.OnException := @LLogger.Handle;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm (T_950_MiniAudioDemoCenter_Frm, MiniAudioDemoCenterForm);
  MiniAudioDemoCenterForm.Show;

  if SameText (ParamStr (1), '-rects') then
  begin
    Application.ProcessMessages;
    DumpControlRects (MiniAudioDemoCenterForm, ExeSideFile ('_rects.txt'));
    LLogger.Free;
    Halt (0);
  end;

  if SameText (ParamStr (1), '-smoke') then
  begin
    ExitCode := MiniAudioDemoCenterForm.RunSmoke;
    LLogger.Free;
    Halt (ExitCode);
  end;

  Application.Run;
  LLogger.Free;
end.
