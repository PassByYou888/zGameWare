program _1261_Doc_Import_Reconcile;

{ Demo 1261: offline document import and reconciliation.

  Lazarus/FPC entry point, ported from
  S:\ZDB2_Demo\_1261_Doc_Import_Reconcile\_1261_Doc_Import_Reconcile.dpr.

  One window, one purpose: show what an import protocol has to do so that a
  repeated or interrupted batch cannot corrupt a ledger. The core (parse, dedupe,
  journal, reconcile) lives in the form unit and is driven headlessly by
  -selftest, so the same code the buttons call is the code under test.

  Switches; the demo also runs with none of them.
    -selftest    run the core checks into <exe>_data and exit, without a window
    -shots DIR   click through the sample, the repeat and a broken file, one PNG
                 per state, then exit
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
  _1261_Doc_Import_Reconcile_Main;

var
  shots: string;
  w, h: Integer;

begin
  { The first locale comparison in a windowed build is the one that can throw,
    so it is taken here, before any library routine sorts a list. }
  Demo_Warm_Text_Compare;
  Application.Initialize;
  Application.Title := 'Offline Document Import and Reconciliation';

  { Headless: the same core the buttons use, no window, exit code = failures. }
  if Demo_Has_Switch('-selftest') then
    begin
      Demo_Log_Reset;
      try
        ExitCode := Doc_Self_Test(Doc_Data_Root + PathDelim + 'selftest');
      except
        on E: Exception do
          begin
            Demo_Log('EXCEPTION ' + E.ClassName + ': ' + E.Message);
            ExitCode := 99;
          end;
      end;
      Demo_Log(Format('selftest failures=%d', [ExitCode]));
      Halt(ExitCode);
    end;

  Application.CreateForm(TDocReconForm, DocReconForm);
  Demo_Log_Reset;

  if Demo_Size_Switch(w, h) then
    begin
      if w >= 800 then
          DocReconForm.Width := w;
      if h >= 600 then
          DocReconForm.Height := h;
    end;

  shots := Demo_Shots_Switch;
  if shots <> '' then
    begin
      DocReconForm.Show;
      DocReconForm.Update;
      Application.ProcessMessages;
      Sleep(400);
      Application.ProcessMessages;
      DocReconForm.Capture_Tour(shots);
      DocReconForm.Hide;
      Halt(0);
    end;

  Application.Run;
end.
