program _995_MP3_BitrateCurve;

{ GW.MP3 bitrate curve, Lazarus/FPC.

  Ported from the Delphi original. The library units come from the snapshot in
  ..\lib\mp3, addressed relatively, so this tree builds wherever it is copied.

    --selftest  three bitrates measured, result in <exe>_run.log
    --shot      show the window, render it to <exe>_screen.png, exit }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _995_MP3_BitrateCurve_Frm in '_995_MP3_BitrateCurve_Frm.pas' {_995_MP3_BitrateCurve_Form},
  _MP3_Demo_Common in '..\_MP3_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.MP3 Bitrate Curve';
  Application.CreateForm(T_995_MP3_BitrateCurve_Form, _995_MP3_BitrateCurve_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _995_MP3_BitrateCurve_Form.Headless := True;
    DemoLogReset;
    try
      if _995_MP3_BitrateCurve_Form.RunSelfTest then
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
    _995_MP3_BitrateCurve_Form.Show;
    Application.ProcessMessages;
    { Run the demo body before the capture, so the picture shows the screen at
      work with real numbers in the log instead of an empty form. The output
      goes to the memo, and SaveExitArtifacts turns that memo into the run log. }
    _995_MP3_BitrateCurve_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_995_MP3_BitrateCurve_Form, DemoFile('ui', '.log'));
    _995_MP3_BitrateCurve_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.
