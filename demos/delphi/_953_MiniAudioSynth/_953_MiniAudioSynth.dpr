program _953_MiniAudioSynth;

{ Lesson 3 - synthesise it yourself.

  The window and every control in it live in _953_MiniAudioSynth_Frm.dfm; this
  file only starts the VCL application.

  Everything you hear is generated inside the audio callback: waveform, pulse
  wave or noise, plus an amplitude LFO. No sample file is involved at all, so
  this demo needs nothing beside the exe but its own log and picture.

  Output goes to ..\Binary, compiler temporaries to ..\Temp.

  -smoke: run all eight sources for 200 ms each, check that each one really
  produced samples, write _953_MiniAudioSynth_run.log and
  _953_MiniAudioSynth_screen.png next to the exe, exit 0 when all eight passed. }

uses
  System.SysUtils,
  Vcl.Forms,
  _953_MiniAudioSynth_Frm in '_953_MiniAudioSynth_Frm.pas' {_953_MiniAudioSynth_Form};

{$R *.res}

begin
  Application.Initialize;
  Application.MainFormOnTaskbar := True;
  Application.CreateForm(T_953_MiniAudioSynth_Form, _953_MiniAudioSynth_Form);
  _953_MiniAudioSynth_Form.Show;

  if SameText(ParamStr(1), '-smoke') then
  begin
    ExitCode := _953_MiniAudioSynth_Form.RunSmoke;
    Halt(ExitCode);
  end;

  Application.Run;
end.
