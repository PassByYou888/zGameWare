program _406_Nav_ScenePersist;

{
  Nav demo 406 - a scene that survives the disk.

  Build:  lazbuild _406_Nav_ScenePersist.lpi
  Run:    _406_Nav_ScenePersist.exe                  interactive
          _406_Nav_ScenePersist.exe --selftest       headless save/load checks
          _406_Nav_ScenePersist.exe --uitest         drives the window, shots
          _406_Nav_ScenePersist.exe --shot=FILE      window screenshot only

  The scene file this demo opens on startup is
  <exe folder>/<exe name>_data.scene
}

{$MODE DELPHI}{$H+}

uses
  {$IFDEF UNIX}cthreads,{$ENDIF}
  Interfaces, Forms,
  _406_Nav_ScenePersist_Form;

{$R *.res}

begin
  RequireDerivedFormResource := True;
  Application.Title := 'Nav 406 Scene Persist';
  Application.Initialize;
  Application.CreateForm(TNavPersistForm, NavPersistForm);
  NavPersistForm.Execute;
end.
