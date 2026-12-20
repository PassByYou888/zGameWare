program _003_H265_DecoderLab;

{ H.265 Decoder Lab - Lazarus / FPC (LCL) demo for X:\h265\GW.h265.Reader.pas
  (TH265_Reader + TH265Decoder).

  Purpose: exercise HEVC decoding options and inspect the parsed SPS/PPS:
    - fit width/height, exact frame seek, copy vs zero-copy output
    - decoder loop filter on/off (HEVC in-loop deblocking)
    - optional decoder-side beta/tc offset override
    - SPS/VUI/PPS inspector and primary NAL type (19/20/21)
  Files live next to the exe:
    <exe>_input.h265  clip decoded by the demo (Generate sample / self test)
    <exe>_run.log     log written by every run and auto mode
    <exe>_screen.png  screenshot captured in auto mode
  Run with "-auto" to run the self test, capture the screenshot and exit. }

{$MODE DELPHI}{$H+}

uses
  Interfaces, Forms,
  _003_H265_DecoderLabForm;

var
  LabForm: T_003_H265_DecoderLabForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'H.265 Decoder Lab';
  Application.CreateForm(T_003_H265_DecoderLabForm, LabForm);
  Application.Run;
  ExitCode := AutoRunExitCode;
end.