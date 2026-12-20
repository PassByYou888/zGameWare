program _951_MiniAudioHello;

{ Lesson 1 - hello world, as a window you can play with.

  The window and every control in it live in _951_MiniAudioHello_Frm.dfm; this
  file only starts the VCL application. The audio work is in the form unit.

  Output goes to ..\Binary (the .dproj puts it there), the compiler temporaries
  go to ..\Temp. Nothing is read or written outside the folder the exe sits in.

  -smoke: play for 1.5 s, write _951_MiniAudioHello_run.log and
  _951_MiniAudioHello_screen.png next to the exe, exit with 0 when the device
  really produced sound. Used by the build check, no mouse involved. }

uses
  System.SysUtils,
  Vcl.Forms,
  _951_MiniAudioHello_Frm in '_951_MiniAudioHello_Frm.pas' {_951_MiniAudioHello_Form};

{$R *.res}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(T_951_MiniAudioHello_Form, _951_MiniAudioHello_Form);
  _951_MiniAudioHello_Form.Show;

  if SameText(ParamStr(1), '-smoke') then
  begin
    ExitCode := _951_MiniAudioHello_Form.RunSmoke;
    Halt(ExitCode);
  end;

  Application.Run;
end.
