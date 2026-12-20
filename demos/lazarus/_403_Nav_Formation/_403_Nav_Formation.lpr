program _403_Nav_Formation;

{
  Nav demo 403 - formation slots and assignment.

  Build:  lazbuild _403_Nav_Formation.lpi
  Run:    _403_Nav_Formation.exe               interactive
          _403_Nav_Formation.exe --selftest    headless checks plus both images
          _403_Nav_Formation.exe --shot=FILE   window screenshot only
          _403_Nav_Formation.exe --shape=0..3  start on Grid/Wedge/Line/Circle
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms,
  _403_Nav_Formation_Form;

{$R *.res}

begin
  RequireDerivedFormResource := True;
  Application.Title := 'Nav 403 Formation';
  Application.Initialize;
  Application.CreateForm(TNavFormForm, NavFormForm);
  NavFormForm.Execute;
end.
