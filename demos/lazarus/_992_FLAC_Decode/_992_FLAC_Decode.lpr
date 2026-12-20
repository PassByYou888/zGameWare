program _992_FLAC_Decode;

{ GW.FLAC decode workbench, Lazarus/FPC.

  Probes a FLAC file in this folder, decodes it to a WAV file next to the exe,
  then verifies the result against STREAMINFO (rate, channels, bits, sample
  count and the embedded MD5). For the default startup file the decoded PCM is
  also compared sample by sample with the source WAV that produced it.

  The library units come from ..\lib\flac, addressed relatively.

  Switches:
    --selftest  one headless decode run, result in <exe>_run.log
    --shot      show the window, run the demo, render it to <exe>_screen.png }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _992_FLAC_Decode_Frm in '_992_FLAC_Decode_Frm.pas' {_992_FLAC_Decode_Form},
  _FLAC_Demo_Common in '..\_FLAC_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.FLAC Decode';
  Application.CreateForm(T_992_FLAC_Decode_Form, _992_FLAC_Decode_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _992_FLAC_Decode_Form.Headless := True;
    DemoLogReset;
    try
      if _992_FLAC_Decode_Form.RunSelfTest then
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
    _992_FLAC_Decode_Form.Show;
    Application.ProcessMessages;
    _992_FLAC_Decode_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_992_FLAC_Decode_Form, DemoFile('ui', '.log'));
    _992_FLAC_Decode_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.