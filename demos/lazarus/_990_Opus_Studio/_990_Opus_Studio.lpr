program _990_Opus_Studio;

{ GW.Opus interactive studio, Lazarus/FPC.

  The codec units are a local snapshot in ..\lib\opus (copied from X:\Opus),
  referenced relatively so the whole Q:\Opus_demo tree can be copied anywhere
  and rebuilt without touching an absolute library path.

  Scripted entry points:
    --selftest  run the selected round trip without showing the window
    --sweep     run every channel/frame-size/bitrate combination
    --shot      show the window, run one round trip, save PNG and exit }

{$MODE OBJFPC}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, SysUtils,
  _990_Opus_Studio_Frm in '_990_Opus_Studio_Frm.pas' {_990_Opus_Studio_Form},
  _Opus_Demo_Common in '..\_Opus_Demo_Common.pas';

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'GW.Opus CELT Codec Studio';
  Application.CreateForm(T_990_Opus_Studio_Form, _990_Opus_Studio_Form);

  if DemoHasSwitch('--selftest') then
  begin
    _990_Opus_Studio_Form.Headless := True;
    DemoLogReset;
    try
      if _990_Opus_Studio_Form.RunSelfTest then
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
  else if DemoHasSwitch('--sweep') then
  begin
    _990_Opus_Studio_Form.Headless := True;
    DemoLogReset;
    try
      if _990_Opus_Studio_Form.RunSweep then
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
    _990_Opus_Studio_Form.Show;
    Application.ProcessMessages;
    _990_Opus_Studio_Form.RunSelfTest;
    Application.ProcessMessages;
    if DemoHasSwitch('--dumpui') then
      DemoDumpUi(_990_Opus_Studio_Form, DemoFile('ui', '.log'));
    _990_Opus_Studio_Form.SaveExitArtifacts;
    Halt(0);
  end;

  Application.Run;
end.