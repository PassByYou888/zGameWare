program _992_MP3_Decode;

{ GW.MP3 decoder, Lazarus/FPC.

  Ported from the Delphi original. The library units come from the snapshot in
  ..\lib\mp3, addressed relatively, so this tree builds wherever it is copied.

    --selftest  tone -> MP3 -> WAV, result in <exe>_run.log
    --shot      show the window, render it to <exe>_screen.png, exit }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _992_MP3_Decode_Frm in '_992_MP3_Decode_Frm.pas' {_992_MP3_Decode_Form},
  _MP3_Demo_Common in '..\_MP3_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.MP3 Decoder';
  Application.CreateForm(T_992_MP3_Decode_Form, _992_MP3_Decode_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _992_MP3_Decode_Form.Headless := True;
    DemoLogReset;
    try
      if _992_MP3_Decode_Form.RunSelfTest then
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
    _992_MP3_Decode_Form.Show;
    Application.ProcessMessages;
    { Run the demo body before the capture, so the picture shows the screen at
      work with real numbers in the log instead of an empty form. The output
      goes to the memo, and SaveExitArtifacts turns that memo into the run log. }
    _992_MP3_Decode_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_992_MP3_Decode_Form, DemoFile('ui', '.log'));
    _992_MP3_Decode_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.
