program _994_MP3_SimdLab;

{ GW.MP3 assembler lab, Lazarus/FPC.

  Ported from the Delphi original. The library units come from the snapshot in
  ..\lib\mp3, addressed relatively, so this tree builds wherever it is copied.

    --selftest  benchmark and kernel agreement, result in <exe>_run.log
    --shot      show the window, render it to <exe>_screen.png, exit }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _994_MP3_SimdLab_Frm in '_994_MP3_SimdLab_Frm.pas' {_994_MP3_SimdLab_Form},
  _MP3_Demo_Common in '..\_MP3_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.MP3 SIMD Lab';
  Application.CreateForm(T_994_MP3_SimdLab_Form, _994_MP3_SimdLab_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _994_MP3_SimdLab_Form.Headless := True;
    DemoLogReset;
    try
      if _994_MP3_SimdLab_Form.RunSelfTest then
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
    _994_MP3_SimdLab_Form.Show;
    Application.ProcessMessages;
    { Run the demo body before the capture, so the picture shows the screen at
      work with real numbers in the log instead of an empty form. The output
      goes to the memo, and SaveExitArtifacts turns that memo into the run log. }
    _994_MP3_SimdLab_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_994_MP3_SimdLab_Form, DemoFile('ui', '.log'));
    _994_MP3_SimdLab_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.
