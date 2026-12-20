program _998_AAC_Decode;

{ GW.AAC decode demo, Lazarus/FPC.

  Reads <exe>_input.aac (an ADTS AAC-LC stream) from the exe folder, probes it
  and decodes it to <exe>_output.wav as 16-bit PCM next to the exe. If the
  input stream is missing on first start the demo creates a 2 second stereo
  tone with the GW.AAC encoder, so the folder works on its own.

  Switches:
    --selftest  headless probe + decode, result in <exe>_run.log
    --shot      show the window, render it to <exe>_screen.png, exit }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _998_AAC_Decode_Frm in '_998_AAC_Decode_Frm.pas' {_998_AAC_Decode_Form},
  _AAC_Demo_Common in '..\_AAC_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.AAC Decode';
  Application.CreateForm(T_998_AAC_Decode_Form, _998_AAC_Decode_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _998_AAC_Decode_Form.Headless := True;
    DemoLogReset;
    try
      if _998_AAC_Decode_Form.RunSelfTest then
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
    _998_AAC_Decode_Form.Show;
    Application.ProcessMessages;
    _998_AAC_Decode_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_998_AAC_Decode_Form, DemoFile('ui', '.log'));
    _998_AAC_Decode_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.