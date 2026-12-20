program _002_H264_EncoderLab;

{ H.264 Encoder Lab - Lazarus / FPC (LCL) demo for X:\h264\GW.h264.Writer.pas
  (TH264_Writer).

  Purpose: expose every encoder tuning parameter of the pure-Pascal H.264
  Baseline encoder as editable controls, with a reference memo next to them
  that explains meaning, range, default, how to change and behaviour of each
  parameter.

  Self contained by design: everything the program writes sits next to the
  executable and is named after it:
    <exe>_encoded.h264  clip produced by "Encode clip" and the self test
    <exe>_run.log       log written by every run and by auto mode
    <exe>_screen.png    screenshot captured in auto mode

  Command line:
    -auto               run the built-in self test and UI smoke test, save
                        the screenshot, close and return 0 on success or 1
                        when any check failed }

{$MODE DELPHI}{$H+}

uses
  Interfaces, Forms,
  _002_H264_EncoderLabForm;

var
  LabForm: T_002_H264_EncoderLabForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'H.264 Encoder Lab';
  Application.CreateForm(T_002_H264_EncoderLabForm, LabForm);
  Application.Run;
  ExitCode := AutoRunExitCode;
end.