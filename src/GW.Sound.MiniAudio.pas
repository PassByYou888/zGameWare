{ ****************************************************************************** }
{ * sound engine for MiniAudio                                                  * }
{ * -------------------------------------------------------------------------- * }
{ * Z.Sound backend built on Z.MiniAudio.Engine (TmaEngine / TmaSound).        * }
{ *                                                                            * }
{ * It mirrors Z.Sound.Bass: Prepare* warms the decoded PCM cache, Play* starts * }
{ * playback, Stop* releases the active playback while keeping the cache warm. * }
{ *                                                                            * }
{ * Playback categories are kept separate so one file can be used as music,    * }
{ * an ambient loop and a one-shot sound at the same time without sharing a    * }
{ * single playback handle:                                                     * }
{ *   - music:   one looping track at a time (PlayMusic replaces the current)  * }
{ *              while any number of tracks may stay prepared                * }
{ *   - ambient: any number of looping files (PlayAmbient ignores an already   * }
{ *              playing file, matching Bass)                                  * }
{ *   - sound:   any number of one-shot files; replaying a file restarts it    * }
{ *                                                                            * }
{ * Every TmaSound created here has AutoRelease = False, so the mixer thread   * }
{ * never frees it behind our back. ReleasePlayback hands it back to the       * }
{ * engine under the engine lock, which makes Stop/StopAll thread safe.        * }
{ ****************************************************************************** }
unit GW.Sound.MiniAudio;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Sound, Z.UnicodeMixedLib, Z.ListEngine, Z.PascalStrings,
  GW.MiniAudio.Types, GW.MiniAudio.Engine;

type
  { One prepared file slot: its name plus the single playback instance that
    currently belongs to the slot (nil when stopped or when a one-shot sound
    has finished and been cleaned up). }
  TSoundSlot = class(TCore_Object_Intermediate)
  public
    Name: SystemString;
    Playback: TmaSound;
    constructor Create;
  end;

  TSoundEngine_MiniAudio = class(TzSound)
  protected
    { Prepared slots keyed by file name. Music and ambient loops can have many
    prepared files; only one music file is audible at a time while ambient
    files may play together. }
    FMusics: THashObjectList;
    FAmbients: THashObjectList;
    FSounds: THashObjectList;

    FEngine: TmaEngine;
    FReady: Boolean;

    function FindSlot(aList: THashObjectList; const FileName: SystemString): TSoundSlot;
    function PrepareFile(const FileName: SystemString): Boolean;
    function StartPlayback(const FileName: SystemString; aLooping: Boolean): TmaSound;
    procedure ReleasePlayback(aSlot: TSoundSlot);
    procedure CleanSlot(const Name_: PSystemString; Obj_: TCore_Object);
    procedure StopSlot(const Name_: PSystemString; Obj_: TCore_Object);

    procedure DoPrepareMusic(FileName: SystemString); override;
    procedure DoPlayMusic(FileName: SystemString); override;
    procedure DoStopMusic; override;

    procedure DoPrepareAmbient(FileName: SystemString); override;
    procedure DoPlayAmbient(FileName: SystemString); override;
    procedure DoStopAmbient; override;

    procedure DoPrepareSound(FileName: SystemString); override;
    procedure DoPlaySound(FileName: SystemString); override;
    procedure DoStopSound(FileName: SystemString); override;

    procedure DoStopAll; override;

    function DoIsPlaying(FileName: SystemString): Boolean; override;

    function SaveSoundAsLocalFile(FileName: SystemString): SystemString; override;
    function SoundReadyOk(FileName: SystemString): Boolean; override;
  public
    constructor Create(TempPath_: SystemString); override;
    destructor Destroy; override;

    procedure Progress(deltaTime: Double); override;

    { Returns True when FileName is currently audible in any category. }
    function IsPlaying(FileName: SystemString): Boolean;

    { Underlying engine (master volume, peak meter, listeners, diagnostics). }
    property Engine: TmaEngine read FEngine;
    property Ready: Boolean read FReady;
  end;

var
  SoundEngine_MiniAudio: TSoundEngine_MiniAudio = nil;

  { Configuration read when TSoundEngine_MiniAudio is created. The defaults
    select the automatic backend and let the device pick its sample rate and
    channel count. Tests point Backend at ma_backend_null for a deterministic,
    hardware-free run. }
  SoundEngine_MiniAudio_Backend: ma_backend = ma_backend_count;
  SoundEngine_MiniAudio_SampleRate: ma_uint32 = 0;
  SoundEngine_MiniAudio_Channels: ma_uint32 = 0;
  SoundEngine_MiniAudio_Volume: Single = 1.0;

implementation

{ TSoundSlot }

constructor TSoundSlot.Create;
begin
  inherited Create;
  Name := '';
  Playback := nil;
end;

{ TSoundEngine_MiniAudio }

constructor TSoundEngine_MiniAudio.Create(TempPath_: SystemString);
var
  cfg: ma_engine_config;
  res: ma_result;
begin
  inherited Create(TempPath_);
  FMusics := THashObjectList.CustomCreate(True, 256);
  FAmbients := THashObjectList.CustomCreate(True, 256);
  FSounds := THashObjectList.CustomCreate(True, 512);
  FEngine := nil;
  FReady := False;
  SoundEngine_MiniAudio := Self;

  FEngine := TmaEngine.Create;
  cfg := ma_engine_config_init;
  cfg.Backend := SoundEngine_MiniAudio_Backend;
  cfg.SampleRate := SoundEngine_MiniAudio_SampleRate;
  cfg.Channels := SoundEngine_MiniAudio_Channels;
  cfg.Volume := SoundEngine_MiniAudio_Volume;

  res := FEngine.Init(cfg);
  if res = MA_SUCCESS then
    res := FEngine.Start;
  if res <> MA_SUCCESS then
  begin
    { Keep the object usable (methods become no-ops) instead of raising from a
      unit level factory; a machine without an audio device must not crash the
      host program. }
    FEngine.Uninit;
    FEngine.Free;
    FEngine := nil;
    FReady := False;
    Exit;
  end;
  FReady := True;
end;

destructor TSoundEngine_MiniAudio.Destroy;
begin
  DoStopAll;
  DisposeObject(FMusics);
  DisposeObject(FAmbients);
  DisposeObject(FSounds);
  if FEngine <> nil then
  begin
    FEngine.Uninit;
    FEngine.Free;
    FEngine := nil;
  end;
  if SoundEngine_MiniAudio = Self then
    SoundEngine_MiniAudio := nil;
  inherited Destroy;
end;

function TSoundEngine_MiniAudio.FindSlot(aList: THashObjectList;
  const FileName: SystemString): TSoundSlot;
begin
  Result := nil;
  if (aList <> nil) and aList.Exists(FileName) then
    Result := TSoundSlot(aList[FileName]);
end;

function TSoundEngine_MiniAudio.PrepareFile(const FileName: SystemString): Boolean;
var
  fn: string;
begin
  Result := False;
  if (not FReady) or (FEngine = nil) then
    Exit;
  if not umlFileExists(FileName) then
    Exit;
  fn := FileName;
  { PreloadSound decodes once into the resource manager's PCM cache; every
    later Play* reuses those frames without touching the decoder again. }
  Result := FEngine.PreloadSound(fn) = MA_SUCCESS;
end;

function TSoundEngine_MiniAudio.StartPlayback(const FileName: SystemString;
  aLooping: Boolean): TmaSound;
var
  fn: string;
begin
  Result := nil;
  if (not FReady) or (FEngine = nil) then
    Exit;
  fn := FileName;
  { The final False is AutoRelease: the slot owns the handle and releases it
    under the engine lock, so a finished one-shot sound never dangles. }
  Result := FEngine.PlaySoundCached(fn, 1.0, aLooping, nil, False);
end;

procedure TSoundEngine_MiniAudio.ReleasePlayback(aSlot: TSoundSlot);
begin
  if aSlot = nil then
    Exit;
  if aSlot.Playback <> nil then
  begin
    if FEngine <> nil then
      FEngine.ReleaseSound(aSlot.Playback);
    aSlot.Playback := nil;
  end;
end;

procedure TSoundEngine_MiniAudio.CleanSlot(const Name_: PSystemString; Obj_: TCore_Object);
var
  slot: TSoundSlot;
begin
  slot := TSoundSlot(Obj_);
  if (slot <> nil) and (slot.Playback <> nil) then
    if (FEngine <> nil) and (not FEngine.IsSoundPlaying(slot.Playback)) then
      ReleasePlayback(slot);
end;

procedure TSoundEngine_MiniAudio.StopSlot(const Name_: PSystemString; Obj_: TCore_Object);
begin
  ReleasePlayback(TSoundSlot(Obj_));
end;

{ ---------------------------------------------------------------------- }
{ Music                                                                   }
{ ---------------------------------------------------------------------- }

procedure TSoundEngine_MiniAudio.DoPrepareMusic(FileName: SystemString);
var
  slot: TSoundSlot;
begin
  if (not FReady) or (FMusics.Exists(FileName)) then
    Exit;
  if not PrepareFile(FileName) then
    Exit;
  slot := TSoundSlot.Create;
  slot.Name := FileName;
  FMusics[FileName] := slot;
end;

procedure TSoundEngine_MiniAudio.DoPlayMusic(FileName: SystemString);
var
  slot: TSoundSlot;
begin
  if (not FReady) or (FEngine = nil) then
    Exit;
  { Only one music track is audible: stop every active music slot first, then
    start the requested one from the beginning. }
  FMusics.ProgressM(StopSlot);
  slot := FindSlot(FMusics, FileName);
  if slot = nil then
  begin
    DoPrepareMusic(FileName);
    slot := FindSlot(FMusics, FileName);
  end;
  if slot = nil then
    Exit;
  slot.Playback := StartPlayback(FileName, True);
end;

procedure TSoundEngine_MiniAudio.DoStopMusic;
begin
  FMusics.ProgressM(StopSlot);
end;

{ ---------------------------------------------------------------------- }
{ Ambient                                                                 }
{ ---------------------------------------------------------------------- }

procedure TSoundEngine_MiniAudio.DoPrepareAmbient(FileName: SystemString);
var
  slot: TSoundSlot;
begin
  if (not FReady) or (FAmbients.Exists(FileName)) then
    Exit;
  if not PrepareFile(FileName) then
    Exit;
  slot := TSoundSlot.Create;
  slot.Name := FileName;
  FAmbients[FileName] := slot;
end;

procedure TSoundEngine_MiniAudio.DoPlayAmbient(FileName: SystemString);
var
  slot: TSoundSlot;
begin
  if (not FReady) or (FEngine = nil) then
    Exit;
  slot := FindSlot(FAmbients, FileName);
  if slot = nil then
  begin
    DoPrepareAmbient(FileName);
    slot := FindSlot(FAmbients, FileName);
  end;
  if slot = nil then
    Exit;
  { Like Bass: an ambient file that is already playing is not restarted. }
  if (slot.Playback <> nil) and FEngine.IsSoundPlaying(slot.Playback) then
    Exit;
  ReleasePlayback(slot);
  slot.Playback := StartPlayback(FileName, True);
end;

procedure TSoundEngine_MiniAudio.DoStopAmbient;
begin
  if FAmbients <> nil then
    FAmbients.ProgressM(StopSlot);
end;

{ ---------------------------------------------------------------------- }
{ One-shot sound effects                                                  }
{ ---------------------------------------------------------------------- }

procedure TSoundEngine_MiniAudio.DoPrepareSound(FileName: SystemString);
var
  slot: TSoundSlot;
begin
  if (not FReady) or (FSounds.Exists(FileName)) then
    Exit;
  if not PrepareFile(FileName) then
    Exit;
  slot := TSoundSlot.Create;
  slot.Name := FileName;
  FSounds[FileName] := slot;
end;

procedure TSoundEngine_MiniAudio.DoPlaySound(FileName: SystemString);
var
  slot: TSoundSlot;
begin
  if (not FReady) or (FEngine = nil) then
    Exit;
  slot := FindSlot(FSounds, FileName);
  if slot = nil then
  begin
    DoPrepareSound(FileName);
    slot := FindSlot(FSounds, FileName);
  end;
  if slot = nil then
    Exit;
  { Replaying an active sound restarts it from the beginning (Bass uses
    BASS_ChannelPlay(..., restart := True) for the same behaviour). }
  ReleasePlayback(slot);
  slot.Playback := StartPlayback(FileName, False);
end;

procedure TSoundEngine_MiniAudio.DoStopSound(FileName: SystemString);
var
  slot: TSoundSlot;
begin
  slot := FindSlot(FSounds, FileName);
  if slot <> nil then
    ReleasePlayback(slot);
end;

procedure TSoundEngine_MiniAudio.DoStopAll;
begin
  if FMusics <> nil then
    FMusics.ProgressM(StopSlot);
  if FAmbients <> nil then
    FAmbients.ProgressM(StopSlot);
  if FSounds <> nil then
    FSounds.ProgressM(StopSlot);
end;

function TSoundEngine_MiniAudio.DoIsPlaying(FileName: SystemString): Boolean;
var
  slot: TSoundSlot;
begin
  Result := False;
  if (not FReady) or (FEngine = nil) then
    Exit;
  slot := FindSlot(FMusics, FileName);
  if (slot <> nil) and FEngine.IsSoundPlaying(slot.Playback) then
    Exit(True);
  slot := FindSlot(FAmbients, FileName);
  if (slot <> nil) and FEngine.IsSoundPlaying(slot.Playback) then
    Exit(True);
  slot := FindSlot(FSounds, FileName);
  if (slot <> nil) and FEngine.IsSoundPlaying(slot.Playback) then
    Exit(True);
end;

function TSoundEngine_MiniAudio.IsPlaying(FileName: SystemString): Boolean;
begin
  Result := DoIsPlaying(FileName);
end;

function TSoundEngine_MiniAudio.SaveSoundAsLocalFile(FileName: SystemString): SystemString;
begin
  Result := FileName;
end;

function TSoundEngine_MiniAudio.SoundReadyOk(FileName: SystemString): Boolean;
begin
  Result := True;
end;

procedure TSoundEngine_MiniAudio.Progress(deltaTime: Double);
begin
  inherited Progress(deltaTime);
  if (not FReady) or (FEngine = nil) then
    Exit;
  { Drop the handles of finished one-shot sounds so an idle engine owns no
    stale objects. Music and ambient loops are checked too in case the device
    stopped underneath them. }
  FMusics.ProgressM(CleanSlot);
  FAmbients.ProgressM(CleanSlot);
  FSounds.ProgressM(CleanSlot);
end;

initialization

  DefaultSoundEngineClass := TSoundEngine_MiniAudio;

end.
