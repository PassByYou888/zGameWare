program _001_H265_ReaderWriterLab;

{ H.265 Reader / Writer Lab - Lazarus / FPC (LCL) demo for the two standalone
  pure-Pascal libraries in X:\h265:

    GW.h265.Reader.pas  TH265_Reader  indexes an Annex-B HEVC elementary stream
                                     into access units, decodes one picture at
                                     a time, seeks by frame/second and fits the
                                     view to any rectangle
    GW.h265.Writer.pas  TH265_Writer  encodes rasters into an Annex-B stream
                                     with the pure-Pascal intra-only H.265
                                     encoder (VPS/SPS/PPS + IDR per frame)

  Self contained by design: everything the program reads or writes sits next
  to the executable and is named after it:

    <exe>_input.h265    optional clip opened automatically when the form shows
    <exe>_record.h265   clip written by "Record 120 frames" and the self test
    <exe>_run.log       log written by "Self test" and by auto mode
    <exe>_screen.png    screenshot written by auto mode

  Command line:
    -auto               run the built-in library self test and the UI smoke
                        test, save the screenshot, close and return 0 on
                        success or 1 when any check failed }

{$MODE DELPHI}{$H+}

uses
  Interfaces, Forms,
  _001_H265_ReaderWriterLabForm;

var
  LabForm: T_001_H265_ReaderWriterLabForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Initialize;
  Application.Title := 'H.265 Reader / Writer Lab';
  Application.CreateForm(T_001_H265_ReaderWriterLabForm, LabForm);
  Application.Run;
  { Auto mode stores the self-test result here; interactive runs leave it 0. }
  ExitCode := AutoRunExitCode;
end.