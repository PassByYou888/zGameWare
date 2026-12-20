program _996_AAC_HelloWorld;

{ GW.AAC hello world, Lazarus/FPC.

  The library units come from the snapshot in ..\lib\aac (a copy of X:\aac),
  addressed relatively so this whole tree can be copied anywhere and still
  build. No absolute path is written in this file.

  Switches:
    --selftest  one headless round trip, result in <exe>_run.log
    --shot      show the window, render it to <exe>_screen.png, exit }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _996_AAC_HelloWorld_Frm in '_996_AAC_HelloWorld_Frm.pas' {_996_AAC_HelloWorld_Form},
  _AAC_Demo_Common in '..\_AAC_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.AAC Hello World';
  Application.CreateForm(T_996_AAC_HelloWorld_Form, _996_AAC_HelloWorld_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _996_AAC_HelloWorld_Form.Headless := True;
    DemoLogReset;
    try
      if _996_AAC_HelloWorld_Form.RunSelfTest then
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
    _996_AAC_HelloWorld_Form.Show;
    Application.ProcessMessages;
    { Run the demo body before the capture, so the picture shows the screen at
      work with real numbers in the log instead of an empty form. }
    _996_AAC_HelloWorld_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_996_AAC_HelloWorld_Form, DemoFile('ui', '.log'));
    _996_AAC_HelloWorld_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.