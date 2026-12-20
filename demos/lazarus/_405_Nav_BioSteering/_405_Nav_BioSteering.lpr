program _405_Nav_BioSteering;

{
  Nav demo 405 - every agent plans for itself.

  Build:  lazbuild _405_Nav_BioSteering.lpi
  Run:    _405_Nav_BioSteering.exe               interactive
          _405_Nav_BioSteering.exe --selftest    headless steering checks
          _405_Nav_BioSteering.exe --uitest      drives the window, saves shots
          _405_Nav_BioSteering.exe --shot=FILE   window screenshot only
          _405_Nav_BioSteering.exe --mode=0..2   Converge / Disperse / Roam
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms, Classes, SysUtils,
  _405_Nav_BioSteering_Form;

{$R *.res}

begin
  RequireDerivedFormResource := True;
  Application.Title := 'Nav 405 Bio Steering';
  Application.Initialize;
  try
    Application.CreateForm(TNavSteerForm, NavSteerForm);
    NavSteerForm.Execute;
  except
    on E: Exception do
      begin
        with TStringList.Create do
          try
            Add(E.ClassName + ': ' + E.Message);
            SaveToFile(ExtractFilePath(ParamStr(0)) + '_405_Nav_BioSteering_fatal.txt');
          finally
            Free;
          end;
      end;
  end;
end.


