program _993_FLAC_LevelLab;

{ GW.FLAC compression level laboratory, Lazarus/FPC.

  Encodes one startup WAV (multi-tone stereo) at compression levels 0..8 in
  memory, decodes every stream back to PCM, checks bit-exact equality and
  STREAMINFO fields, and reports size ratio plus elapsed milliseconds per level.
  The smallest verified stream is saved as <exe>_best.flac.

  The library units come from ..\lib\flac, addressed relatively.

  Switches:
    --selftest  one headless sweep, result in <exe>_run.log
    --shot      show the window, run the sweep, render <exe>_screen.png }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _993_FLAC_LevelLab_Frm in '_993_FLAC_LevelLab_Frm.pas' {_993_FLAC_LevelLab_Form},
  _FLAC_Demo_Common in '..\_FLAC_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.FLAC Level Lab';
  Application.CreateForm(T_993_FLAC_LevelLab_Form, _993_FLAC_LevelLab_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _993_FLAC_LevelLab_Form.Headless := True;
    DemoLogReset;
    try
      if _993_FLAC_LevelLab_Form.RunSelfTest then
        Halt(0)
      else
        Halt(1);
    except
      on E: Exception do
      begin
        DemoLogLine(True, nil, 'EXCEPTION: ' + E.ClassName + ': ' + E.Message);
        Halt(2);
      end;
    end;
  end
  else if DemoHasSwitch('--shot') then
  begin
    _993_FLAC_LevelLab_Form.Show;
    Application.ProcessMessages;
    _993_FLAC_LevelLab_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_993_FLAC_LevelLab_Form, DemoFile('ui', '.log'));
    _993_FLAC_LevelLab_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.