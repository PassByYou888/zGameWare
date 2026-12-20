program _954_MiniAudioSpatial;

{ Lesson 4 - position matters.

  The window and every control in it live in _954_MiniAudioSpatial_Frm.dfm; this
  file only starts the VCL application.

  One looping source, one listener, and a spatializer between them. Moving the
  source is enough to show attenuation, panning and Doppler at once, which is
  why this demo draws the room instead of a waveform.

  Output goes to ..\Binary, compiler temporaries to ..\Temp. The orbit sample it
  loops sits next to the exe with the exe name as prefix.

  -smoke: orbit for 2.6 s, check that the distance and the Doppler pitch really
  moved, write _954_MiniAudioSpatial_run.log and
  _954_MiniAudioSpatial_screen.png next to the exe. }

uses
  System.SysUtils,
  Vcl.Forms,
  _954_MiniAudioSpatial_Frm in '_954_MiniAudioSpatial_Frm.pas' {_954_MiniAudioSpatial_Form};

{$R *.res}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(T_954_MiniAudioSpatial_Form, _954_MiniAudioSpatial_Form);
  _954_MiniAudioSpatial_Form.Show;

  if SameText(ParamStr(1), '-smoke') then
  begin
    ExitCode := _954_MiniAudioSpatial_Form.RunSmoke;
    Halt(ExitCode);
  end;

  Application.Run;
end.
