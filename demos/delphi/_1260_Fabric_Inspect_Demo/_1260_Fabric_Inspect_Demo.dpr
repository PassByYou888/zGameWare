program _1260_Fabric_Inspect_Demo;

{ Demo 1260: cloth inspection with classical computer vision.

  Three defects, three arguments, one window. The core unit has no dependency on
  VCL or on the database, so the headless self test exercises exactly the code the
  buttons run.

  Switches; the demo also runs with none of them.
    -selftest    run the core checks into <exe>_data and exit, without a window
    -shots DIR   click through the samples, write one PNG per state, then exit
    -size WxH    open at this window size first, so the anchors can be proved

  Every path is derived from the exe location, so the folder can be copied
  anywhere and the exe still runs. }

uses
  Winapi.Windows,
  System.SysUtils,
  Vcl.Forms,
  FabricInspect.Core in 'FabricInspect.Core.pas',
  FabricDemoMain in 'FabricDemoMain.pas' {FabricDemoForm};

var
  dir, shots: string;
  i, p_, w_, h_: Integer;
  s_: string;

begin
  Application.Initialize;
  Application.Title := 'Fabric Inspection Demo';
  dir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));

  { Headless: no window is created at all, so a build script can call it. }
  if (ParamCount >= 1) and SameText(ParamStr(1), '-selftest') then
    begin
      ExitCode := Fabric_Self_Test(dir + CS_Data_Folder);
      Exit;
    end;

  w_ := 0;
  h_ := 0;
  shots := '';
  for i := 1 to ParamCount do
    if SameText(ParamStr(i), '-shots') and (i < ParamCount) then
        shots := ParamStr(i + 1)
    else if SameText(ParamStr(i), '-size') and (i < ParamCount) then
      begin
        s_ := ParamStr(i + 1);
        p_ := Pos('x', LowerCase(s_));
        if p_ > 0 then
          begin
            w_ := StrToIntDef(Copy(s_, 1, p_ - 1), 0);
            h_ := StrToIntDef(Copy(s_, p_ + 1, MaxInt), 0);
          end;
      end;

  FabricDemoForm := TFabricDemoForm.CreateNew(Application);
  { Sized before it is shown, so the window is laid out at the target size once and
    the anchors do the rest; resizing a visible window would photograph a frame in
    between. The form's own constraints decide what the smallest legal size is. }
  if (w_ >= 800) and (h_ >= 600) then
    begin
      FabricDemoForm.Width := w_;
      FabricDemoForm.Height := h_;
    end;
  FabricDemoForm.Show;
  FabricDemoForm.Update;
  Application.ProcessMessages;
  Sleep(600);
  Application.ProcessMessages;

  if shots <> '' then
    begin
      FabricDemoForm.Capture_Tour(shots);
      ExitCode := 0;
      Exit;
    end;

  { A hand written pump instead of Application.Run: the sweep has to be able to
    end the program from the window without the runner noticing a crash. }
  repeat
    try
      Application.HandleMessage;
    except
      Application.HandleException(nil);
    end;
  until Application.Terminated;
end.