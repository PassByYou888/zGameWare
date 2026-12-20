program _999_AAC_Probe;

{ GW.AAC ADTS probe demo, Lazarus/FPC.

  Inspects <exe>_input.aac frame by frame from the exe folder: every ADTS
  header is parsed with AACParseAdtsHeader, the report is written to
  <exe>_report.txt, and a second button decodes the stream to measure its
  level. A stereo test stream is encoded on first start if the input is absent.

  Switches:
    --selftest  headless scan + decode analysis, result in <exe>_run.log
    --shot      show the window, render it to <exe>_screen.png, exit }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _999_AAC_Probe_Frm in '_999_AAC_Probe_Frm.pas' {_999_AAC_Probe_Form},
  _AAC_Demo_Common in '..\_AAC_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.AAC ADTS Probe';
  Application.CreateForm(T_999_AAC_Probe_Form, _999_AAC_Probe_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _999_AAC_Probe_Form.Headless := True;
    DemoLogReset;
    try
      if _999_AAC_Probe_Form.RunSelfTest then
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
    _999_AAC_Probe_Form.Show;
    Application.ProcessMessages;
    _999_AAC_Probe_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_999_AAC_Probe_Form, DemoFile('ui', '.log'));
    _999_AAC_Probe_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.