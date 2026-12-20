program _404_Nav_GroupMarch;

{
  Nav demo 404 - the group marches.

  Build:  lazbuild _404_Nav_GroupMarch.lpi
  Run:    _404_Nav_GroupMarch.exe               interactive
          _404_Nav_GroupMarch.exe --selftest    headless march checks
          _404_Nav_GroupMarch.exe --uitest      drives the window, saves shots
          _404_Nav_GroupMarch.exe --shot=FILE   window screenshot only
          _404_Nav_GroupMarch.exe --shape=0..3  Wedge/Grid/Line/Circle on start
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms,
  _404_Nav_GroupMarch_Form;

{$R *.res}

begin
  RequireDerivedFormResource := True;
  Application.Title := 'Nav 404 Group March';
  Application.Initialize;
  Application.CreateForm(TNavMarchForm, NavMarchForm);
  NavMarchForm.Execute;
end.
