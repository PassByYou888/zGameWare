program _401_Nav_PathFinding;

{
  Nav demo 401 - entry point.

  Kept deliberately thin: create the designed form and hand control to
  TNavPathForm.Execute, which decides between the interactive window and the
  unattended --selftest / --shot runs.  Nothing is created here except the form
  resource itself.
}

{$MODE DELPHI}{$H+}

uses
  Interfaces, Forms, SysUtils,
  _401_Nav_PathFinding_Form;

var
  MainForm: TNavPathForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Title := 'Nav 401 - PathFinding';
  Application.Initialize;
  Application.CreateForm(TNavPathForm, MainForm);
  MainForm.Execute;
end.
