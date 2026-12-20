program _001_H264_ReaderWriterLab;

{ H.264 Reader / Writer Lab - Lazarus / FPC (LCL) demo for the two standalone
  pure-Pascal libraries added to X:\h264:

    GW.h264.Reader.pas  TH264_Reader  reads an Annex-B elementary stream frame
                                     by frame, seeks to key frames or seconds
                                     and can fit the view to any rectangle
    GW.h264.Writer.pas  TH264_Writer  encodes rasters into an Annex-B stream

  Self contained by design: everything the program reads or writes sits next
  to the executable and is named after it:

    <exe>_input.h264    optional clip opened automatically when the form shows
    <exe>_record.h264   clip written by "Record 120 frames" and the self test
    <exe>_run.log       log written by "Self test" and by auto mode
    <exe>_screen.png    screenshot written by auto mode

  Command line:
    -auto               run the built-in library self test and the UI smoke
                        test, save the screenshot, close and return 0 on
                        success or 1 when any check failed }

{$MODE DELPHI}{$H+}

uses
  Interfaces, Forms,
  _001_H264_ReaderWriterLabForm;

var
  LabForm: T_001_H264_ReaderWriterLabForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'H.264 Reader / Writer Lab';
  Application.CreateForm(T_001_H264_ReaderWriterLabForm, LabForm);
  Application.Run;
  { Auto mode stores the self-test result here; interactive runs leave it 0. }
  ExitCode := AutoRunExitCode;
end.
