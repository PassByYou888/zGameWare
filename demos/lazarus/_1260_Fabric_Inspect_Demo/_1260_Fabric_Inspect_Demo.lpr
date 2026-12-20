program _1260_Fabric_Inspect_Demo;

{ Demo 1260: cloth inspection with classical computer vision.

  Lazarus/FPC entry point, ported from
  S:\ZDB2_Demo\_1260_Fabric_Inspect_Demo\_1260_Fabric_Inspect_Demo.dpr.

  Three defects, three arguments, one window. The core unit has no dependency on
  LCL or on the database, so the headless self test exercises exactly the code the
  buttons run.

  Switches; the demo also runs with none of them.
    -selftest    run the core checks into <exe>_data and exit, without a window
    -shots DIR   click through the samples, write one PNG per state, then exit
    -size WxH    open at this window size first, so the anchors can be proved

  Every path is derived from the exe location, so the folder can be copied
  anywhere and the exe still runs. }

{$mode objfpc}{$H+}

uses
  {$IFDEF UNIX}
  cthreads,
  {$ENDIF}
  Interfaces, Forms, Controls, SysUtils,
  ZDB2Demo.Kit,
  _1260_Fabric_Inspect_Core,
  _1260_Fabric_Inspect_Demo_Main;

var
  shots: string;
  w, h: Integer;

begin
  { The first locale comparison in a windowed build is the one that can throw,
    so it is taken here, before any library routine sorts a list. }
  Demo_Warm_Text_Compare;
  Application.Initialize;
  Application.Title := 'Fabric Inspection Demo';

  { Headless: no window is created at all, so a build script can call it. An
    exception is a failure with its own code, never a silent zero. }
  if Demo_Has_Switch('-selftest') then
    begin
      Demo_Log_Reset;
      Demo_Log('selftest branch, data=' + Demo_File(CS_Data_Folder, ''));
      try
        ExitCode := Fabric_Self_Test(Demo_File(CS_Data_Folder, ''));
        Demo_Log(Format('self test returned %d', [ExitCode]));
      except
        on E: Exception do
          begin
            Demo_Log('EXCEPTION ' + E.ClassName + ': ' + E.Message);
            ExitCode := 99;
          end;
      end;
      Halt(ExitCode);
    end;

  Application.CreateForm(TFabricDemoForm, FabricDemoForm);
  Demo_Log_Reset;

  { Sized before it is shown, so the window is laid out at the target size once
    and the anchors do the rest; resizing a visible window would photograph a
    frame in between. }
  if Demo_Size_Switch(w, h) then
    begin
      if w >= 800 then
          FabricDemoForm.Width := w;
      if h >= 600 then
          FabricDemoForm.Height := h;
    end;

  shots := Demo_Shots_Switch;
  if shots <> '' then
    begin
      FabricDemoForm.Show;
      FabricDemoForm.Update;
      Application.ProcessMessages;
      Sleep(600);
      Application.ProcessMessages;
      FabricDemoForm.Capture_Tour(shots);
      FabricDemoForm.Hide;
      Halt(0);
    end;

  Application.Run;
end.
