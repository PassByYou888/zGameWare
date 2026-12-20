program _402_Nav_FlowField;

{
  Nav demo 402 - entry point.  Creates the designed form and hands over to
  TNavFlowForm.Execute, which selects interactive or unattended mode.
}

{$MODE DELPHI}{$H+}

uses
  Interfaces, Forms, SysUtils,
  _402_Nav_FlowField_Form;

var
  MainForm: TNavFlowForm;

begin
  RequireDerivedFormResource := True;
  Application.Scaled := True;
  Application.Title := 'Nav 402 - FlowField';
  Application.Initialize;
  Application.CreateForm(TNavFlowForm, MainForm);
  MainForm.Execute;
end.
