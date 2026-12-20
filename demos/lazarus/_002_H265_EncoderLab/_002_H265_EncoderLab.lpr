program _002_H265_EncoderLab;

{ H.265 Encoder Lab - Lazarus / FPC (LCL) demo for X:\h265\GW.h265.Writer.pas
  (TH265_Writer).

  Purpose: expose the HEVC-specific encoder parameters of the pure-Pascal
  H.265 intra-only encoder as editable controls, with a reference memo that
  explains meaning, range, default, click path and the differences from the
  H.264 encoder. Every file the program writes stays next to the executable:
    <exe>_encoded.h265  clip produced by "Encode clip" and the self test
    <exe>_run.log       run log and auto-mode log
    <exe>_screen.png    screenshot captured in auto mode
  Run with "-auto" to run the self test, capture the screenshot and exit. }

{$MODE DELPHI}{$H+}

uses
  Interfaces, Forms,
  _002_H265_EncoderLabForm;

var
  LabForm: T_002_H265_EncoderLabForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'H.265 Encoder Lab';
  Application.CreateForm(T_002_H265_EncoderLabForm, LabForm);
  Application.Run;
  ExitCode := AutoRunExitCode;
end.