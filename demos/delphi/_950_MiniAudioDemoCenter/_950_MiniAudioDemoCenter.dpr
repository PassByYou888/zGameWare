program _950_MiniAudioDemoCenter;

{ Demo centre - the entry point for the miniaudio lessons.

  The window lives in _950_MiniAudioDemoCenter_Frm.dfm; this file only starts
  the VCL application. Nothing here touches audio.

  Every lesson is a separate exe in the SAME folder as this launcher, so the
  whole folder can be copied anywhere and still works. There is no absolute
  path in the launcher, not even for the source folders.

  Output goes to ..\Binary, compiler temporaries to ..\Temp.

  -smoke: walk all four lessons, write _950_MiniAudioDemoCenter_run.log and
  _950_MiniAudioDemoCenter_screen.png next to the exe, exit 0 when all four
  lesson executables are present. }

uses
  System.SysUtils,
  Vcl.Forms,
  _950_MiniAudioDemoCenter_Frm in '_950_MiniAudioDemoCenter_Frm.pas' {_950_MiniAudioDemoCenter_Form};

{$R *.res}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(T_950_MiniAudioDemoCenter_Form, _950_MiniAudioDemoCenter_Form);
  _950_MiniAudioDemoCenter_Form.Show;

  if SameText(ParamStr(1), '-smoke') then
  begin
    ExitCode := _950_MiniAudioDemoCenter_Form.RunSmoke;
    Halt(ExitCode);
  end;

  Application.Run;
end.
