program _952_MiniAudioPlayer;

{ Lesson 2 - play a real file.

  The window and every control in it live in _952_MiniAudioPlayer_Frm.dfm; this
  file only starts the VCL application.

  The player is a decoder plus a device, which is why it can seek: the playhead
  is a frame index, not a side effect of the engine.

  Output goes to ..\Binary, compiler temporaries to ..\Temp. The sample files
  it opens are next to the exe with the exe name as prefix, so the pair can be
  copied anywhere and still runs.

  -smoke: open the bundled WAV, play 1.5 s, write _952_MiniAudioPlayer_run.log
  and _952_MiniAudioPlayer_screen.png next to the exe, exit 0 when the playhead
  really advanced. }

uses
  System.SysUtils,
  Vcl.Forms,
  _952_MiniAudioPlayer_Frm in '_952_MiniAudioPlayer_Frm.pas' {_952_MiniAudioPlayer_Form};

{$R *.res}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(T_952_MiniAudioPlayer_Form, _952_MiniAudioPlayer_Form);
  _952_MiniAudioPlayer_Form.Show;

  if SameText(ParamStr(1), '-smoke') then
  begin
    ExitCode := _952_MiniAudioPlayer_Form.RunSmoke;
    Halt(ExitCode);
  end;

  Application.Run;
end.
