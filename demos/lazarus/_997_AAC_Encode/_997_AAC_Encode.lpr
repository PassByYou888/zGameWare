program _997_AAC_Encode;

{ GW.AAC encode demo, Lazarus/FPC.

  Reads <exe>_input.wav from the exe folder, encodes it to an ADTS AAC file
  next to the exe at the selected bitrate and checks the result by decoding
  it again in memory. If the input WAV is missing on startup the demo creates
  it with AACWriteWavFile, so the folder is self-contained.

  Switches:
    --selftest  headless encode, result in <exe>_run.log
    --shot      show the window, render it to <exe>_screen.png, exit }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _997_AAC_Encode_Frm in '_997_AAC_Encode_Frm.pas' {_997_AAC_Encode_Form},
  _AAC_Demo_Common in '..\_AAC_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.AAC Encode';
  Application.CreateForm(T_997_AAC_Encode_Form, _997_AAC_Encode_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _997_AAC_Encode_Form.Headless := True;
    DemoLogReset;
    try
      if _997_AAC_Encode_Form.RunSelfTest then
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
    _997_AAC_Encode_Form.Show;
    Application.ProcessMessages;
    _997_AAC_Encode_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_997_AAC_Encode_Form, DemoFile('ui', '.log'));
    _997_AAC_Encode_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.