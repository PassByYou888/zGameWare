program _991_FLAC_Encode;

{ GW.FLAC encode workbench, Lazarus/FPC.

  Encodes a WAV file in this folder with a selectable compression level and
  block size, then checks the produced stream by probing its STREAMINFO and
  decoding it back to memory for a sample-by-sample comparison.

  The library units come from ..\lib\flac, addressed relatively so the tree can
  be copied anywhere and still build.

  Switches:
    --selftest  one headless encode run, result in <exe>_run.log
    --shot      show the window, run the demo, render it to <exe>_screen.png }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _991_FLAC_Encode_Frm in '_991_FLAC_Encode_Frm.pas' {_991_FLAC_Encode_Form},
  _FLAC_Demo_Common in '..\_FLAC_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.FLAC Encode';
  Application.CreateForm(T_991_FLAC_Encode_Form, _991_FLAC_Encode_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _991_FLAC_Encode_Form.Headless := True;
    DemoLogReset;
    try
      if _991_FLAC_Encode_Form.RunSelfTest then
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
    _991_FLAC_Encode_Form.Show;
    Application.ProcessMessages;
    _991_FLAC_Encode_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_991_FLAC_Encode_Form, DemoFile('ui', '.log'));
    _991_FLAC_Encode_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.