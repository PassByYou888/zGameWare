program _990_FLAC_HelloWorld;

{ GW.FLAC hello world, Lazarus/FPC.

  The library units come from the relative snapshot in ..\lib\flac,
  addressed relatively so this whole tree can be copied anywhere and still
  build. No path to the library is written in this file.

  Switches:
    --selftest  one headless round trip, result in <exe>_run.log
    --shot      show the window, run the demo, render it to <exe>_screen.png } 

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _990_FLAC_HelloWorld_Frm in '_990_FLAC_HelloWorld_Frm.pas' {_990_FLAC_HelloWorld_Form},
  _FLAC_Demo_Common in '..\_FLAC_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.FLAC Hello World';
  Application.CreateForm(T_990_FLAC_HelloWorld_Form, _990_FLAC_HelloWorld_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _990_FLAC_HelloWorld_Form.Headless := True;
    DemoLogReset;
    try
      if _990_FLAC_HelloWorld_Form.RunSelfTest then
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
    _990_FLAC_HelloWorld_Form.Show;
    Application.ProcessMessages;
    { Run the demo body before the capture, so the picture shows the screen at
      work with real numbers in the log instead of an empty form. The output
      goes to the memo, and SaveExitArtifacts turns that memo into the run log. }
    _990_FLAC_HelloWorld_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_990_FLAC_HelloWorld_Form, DemoFile('ui', '.log'));
    _990_FLAC_HelloWorld_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.