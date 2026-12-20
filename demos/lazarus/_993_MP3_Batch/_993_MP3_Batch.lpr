program _993_MP3_Batch;

{ GW.MP3 batch convert, Lazarus/FPC.

  Ported from the Delphi original. The library units come from the snapshot in
  ..\lib\mp3, addressed relatively, so this tree builds wherever it is copied.

    --selftest  two tones through all three modes, in ..\Temp\_993_MP3_Batch
    --shot      show the window, render it to <exe>_screen.png, exit }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _993_MP3_Batch_Frm in '_993_MP3_Batch_Frm.pas' {_993_MP3_Batch_Form},
  _MP3_Demo_Common in '..\_MP3_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.MP3 Batch Convert';
  Application.CreateForm(T_993_MP3_Batch_Form, _993_MP3_Batch_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _993_MP3_Batch_Form.Headless := True;
    DemoLogReset;
    try
      if _993_MP3_Batch_Form.RunSelfTest then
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
    _993_MP3_Batch_Form.Show;
    Application.ProcessMessages;
    { Run the demo body before the capture, so the picture shows the screen at
      work with real numbers in the log instead of an empty form. The output
      goes to the memo, and SaveExitArtifacts turns that memo into the run log. }
    _993_MP3_Batch_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_993_MP3_Batch_Form, DemoFile('ui', '.log'));
    _993_MP3_Batch_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.
