program _1261_Doc_Import_Reconcile;

{ Demo 1261: offline document import and reconciliation.

  One window, one purpose: show what an import protocol has to do so that a
  repeated or interrupted batch cannot corrupt a ledger. The core (parse, dedupe,
  journal, reconcile) lives in DocReconMain.pas and is driven headlessly by
  -selftest, so the same code the buttons call is the code under test.

  Switches; the demo also runs with none of them.
    -selftest    run the core checks into <exe>_data and exit, without a window
    -shots DIR   click through the sample, the repeat and a broken file, one PNG
                 per state, then exit
    -size WxH    open at this window size first, so the anchors can be proved

  Every path is derived from the exe location, so the folder can be copied
  anywhere and the exe still runs. }

uses
  Winapi.Windows,
  System.SysUtils,
  Vcl.Forms,
  DocReconMain in 'DocReconMain.pas' {DocReconForm};

var
  dir, shots: string;
  i, p_, w_, h_: Integer;
  s_: string;

begin
  Application.Initialize;
  Application.Title := 'Offline Document Import and Reconciliation';
  dir := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));

  { Headless: the same core the buttons use, no window, exit code = failures. }
  if (ParamCount >= 1) and SameText(ParamStr(1), '-selftest') then
    begin
      ExitCode := Doc_Self_Test(dir + CS_Data_Folder + '\selftest');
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

  DocReconForm := TDocReconForm.CreateNew(Application);
  { Sized before it is shown: the window is laid out at the target size once and
    the anchors do the rest. The form's own constraints cap the smallest legal
    size. }
  if (w_ >= 800) and (h_ >= 600) then
    begin
      DocReconForm.Width := w_;
      DocReconForm.Height := h_;
    end;
  DocReconForm.Show;
  DocReconForm.Update;
  Application.ProcessMessages;
  Sleep(600);
  Application.ProcessMessages;

  if shots <> '' then
    begin
      DocReconForm.Capture_Tour(shots);
      ExitCode := 0;
      Exit;
    end;

  { The pump is written out because Application.Run needs MainForm, which is read
    only outside the VCL. Closing the window ends the loop. }
  repeat
    try
      Application.HandleMessage;
    except
      Application.HandleException(nil);
    end;
  until Application.Terminated;
end.