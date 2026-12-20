unit _954_MiniAudioSpatial_Frm;

{ ****************************************************************************
  Lesson 4 - position matters.
  Ported from S:\MiniAudio_Demo\_954_MiniAudioSpatial (Delphi 13, VCL) to
  Lazarus 4.8 / FPC 3.2.2, LCL.  The subject, the controls, the click path and
  the wording are unchanged; only the toolkit moved.

  What it is for
    One looping source orbits a listener.  Distance gives attenuation, the side
    gives panning, movement gives Doppler.  All three numbers are shown while it
    runs, so you can watch a law instead of guessing at a sound.

  Click path
    Play -> drag Radius / Speed and watch the dot -> untick Orbit to park the
    source -> drag Rolloff / Min distance -> tick Mute listener.

  What this shows about the library
    TmaSound.CreateSpatializer builds SourceNode -> ma_spatializer -> out
    TmaSpatializerNode.Spatializer holds position, velocity, rolloff, min/max
    distance and the Doppler factor
    TmaEngine.Listener is the ear: one listener per engine, copied into every
    spatializer, so setting it before or after Play gives the same room.
    SyncListener pushes a hand written state into live sounds.
    The engine folds DopplerPitch into the sound's resampler, so pitch really
    changes and not just the level.

  Files, all of them next to the exe:
    <exe>_orbit.wav      the looping source
    <exe>_run.log        written when the window closes
    <exe>_screen.png     a picture of the window

  Port notes
    1  System.Diagnostics has no FPC counterpart, so the frame clock uses
       Z.Core's GetTimeTick (monotonic milliseconds).
    2  Winapi.MessageBox became Application.MessageBox, as in 951 and 953.
    3  The screenshot helper moved to the shared unit _950_Kit.
    4  TmaEngine.SoundCount is a function in the port, not a property, so the
       status line calls it.
    5  Page height grew from 780 to 796 client pixels.  LCL's TGroupBox spends
       36 px on frame plus title where VCL spends 24, so the three side groups
       needed 6 to 20 px more and the boxes below them moved down to keep the
       8 px gaps.  Sources: the 190 px Source group already overflowed in VCL
       (last track bottom 174 against a 166 px client) and the 150 px Motion
       group by 10 px; the new heights repair both.
  **************************************************************************** }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types,
  Controls, Forms, Graphics, StdCtrls, ExtCtrls, ComCtrls, Dialogs, LCLType,
  Z.Core,
  GW.MiniAudio.Types, GW.MiniAudio.Utils, GW.MiniAudio.Spatializer,
  GW.MiniAudio.NodeGraph, GW.MiniAudio.Engine,
  _950_Kit;

const
  PAD_METERS = 10.0;         { half width of the pad, in metres, 5 rings }
  TRAIL_MAX  = 240;

type
  T_954_MiniAudioSpatial_Frm = class(TForm)
    HeaderPanel: TPanel;
    TitleLabel: TLabel;
    SubTitleLabel: TLabel;
    UsageLabel: TLabel;
    InfoLabel: TLabel;
    SidePanel: TPanel;
    EarGroup: TGroupBox;
    DopplerLabel: TLabel;
    DopplerTrack: TTrackBar;
    SrcGroup: TGroupBox;
    RolloffLabel: TLabel;
    RolloffTrack: TTrackBar;
    MinDistLabel: TLabel;
    MinDistTrack: TTrackBar;
    MaxDistLabel: TLabel;
    MaxDistTrack: TTrackBar;
    MotionGroup: TGroupBox;
    RadiusLabel: TLabel;
    RadiusTrack: TTrackBar;
    SpeedLabel: TLabel;
    SpeedTrack: TTrackBar;
    OrbitCheck: TCheckBox;
    MuteCheck: TCheckBox;
    PlayButton: TButton;
    StopButton: TButton;
    StagePanel: TPanel;
    BottomPanel: TPanel;
    PadHint: TLabel;
    ListenerInfo: TLabel;
    PadBox: TPaintBox;
    InfoBar: TStatusBar;
    UITimer: TTimer;
    procedure FormCreate (Sender: TObject);
    procedure FormDestroy (Sender: TObject);
    procedure FormClose (Sender: TObject; var CloseAction: TCloseAction);
    procedure PlayButtonClick (Sender: TObject);
    procedure StopButtonClick (Sender: TObject);
    procedure ParamsChange (Sender: TObject);
    procedure OrbitCheckClick (Sender: TObject);
    procedure MuteCheckClick (Sender: TObject);
    procedure UITimerTimer (Sender: TObject);
    procedure PadBoxPaint (Sender: TObject);
  private
    FEngine: TmaEngine;
    FSnd: TmaSound;
    FSpat: TmaSpatializerNode;
    FAngle: Double;
    FLastTick: TTimeTick;
    FX, FZ: Double;            { current source position, metres }
    FTrail: array [0 .. TRAIL_MAX - 1] of TPointF;
    FTrailCount: Integer;
    FDist: Double;
    FGain: Double;
    FPitch: Double;
    FLog: TStringList;
    FLogPath: string;
    FShotPath: string;
    procedure ApplyParams;
    procedure MoveSource (aSeconds: Double);
    procedure Log (const aText: string);
    procedure SaveSession (aShot: Boolean);
  public
    { Automation entry point: orbit for 3.4 s, check that distance, pitch and
      gain really moved, write the log and the picture, then leave. }
    function RunSmoke: Integer;
  end;

{ Not spelled _954_MiniAudioSpatial_Frm: FPC puts the unit name into the unit's
  own scope, so a global variable with that name is a duplicate identifier. }
var
  MiniAudioSpatialForm: T_954_MiniAudioSpatial_Frm;

implementation

{$R *.lfm}

const
  COL_ACCENT = $00BE6E00;   { RGB(0, 110, 190) }
  COL_TEXT   = $00202020;
  COL_MUTED  = $00808080;
  COL_GRID   = $00E6E6E6;
  COL_GUIDE  = $00F0EDE8;
  COL_TRAIL  = $00C8DCF0;

{ ------------------------------------------------------------------- life -- }

procedure T_954_MiniAudioSpatial_Frm.FormCreate (Sender: TObject);
begin
  FLog := TStringList.Create;
  FLogPath := ExeSideFile ('_run.log');
  FShotPath := ExeSideFile ('_screen.png');
  FAngle := 0;
  FTrailCount := 0;
  FDist := RadiusTrack.Position / 10;
  FPitch := 1;
  ApplyParams;
  InfoBar.SimpleText := 'press Play to start the orbit';
  PadHint.Caption := 'front is up, right is right - the listener sits at the centre';
  Log ('form created');
end;

procedure T_954_MiniAudioSpatial_Frm.FormDestroy (Sender: TObject);
begin
  UITimer.Enabled := False;
  if FEngine <> nil then
  begin
    FEngine.Stop;
    FEngine.Uninit;
    FEngine.Free;
    FEngine := nil;
  end;
  FLog.Free;
end;

procedure T_954_MiniAudioSpatial_Frm.FormClose (Sender: TObject; var CloseAction: TCloseAction);
begin
  Log (Format ('window closing, last distance %.2f gain %.3f pitch %.3f',
    [FDist, FGain, FPitch]));
  SaveSession (True);
end;

procedure T_954_MiniAudioSpatial_Frm.Log (const aText: string);
begin
  if FLog = nil then
    Exit;
  FLog.Add (FormatDateTime ('yyyy-mm-dd hh:nn:ss', Now) + '  ' + aText);
end;

procedure T_954_MiniAudioSpatial_Frm.SaveSession (aShot: Boolean);
var
  shotOk: Boolean;
begin
  if aShot then
  begin
    shotOk := False;
    try
      shotOk := GrabWindowPng (Self, FShotPath);
    except
      { a read-only folder must never stop the demo }
    end;
    if not shotOk then
      Log ('screenshot failed: the window could not be captured');
  end;
  if FLog <> nil then
    try
      FLog.SaveToFile (FLogPath);
    except
    end;
end;

{ ------------------------------------------------------------------ params -- }

procedure T_954_MiniAudioSpatial_Frm.ApplyParams;
begin
  { The .lfm assigns OnChange to every track bar, so this can run while the
    form still streams.  FLog is made in FormCreate, i.e. after every child
    exists; until then there is nothing to apply and no label to touch. }
  if FLog = nil then
    Exit;

  DopplerLabel.Caption := Format ('Doppler factor  %.1f', [DopplerTrack.Position / 10]);
  RolloffLabel.Caption := Format ('Rolloff  %.1f', [RolloffTrack.Position / 10]);
  MinDistLabel.Caption := Format ('Min distance  %.1f m', [MinDistTrack.Position / 10]);
  MaxDistLabel.Caption := Format ('Max distance  %d m', [MaxDistTrack.Position]);
  RadiusLabel.Caption := Format ('Orbit radius  %.1f m', [RadiusTrack.Position / 10]);
  SpeedLabel.Caption := Format ('Speed  %.1f m/s', [SpeedTrack.Position / 10]);

  if FSpat <> nil then
  begin
    FSpat.Spatializer.DopplerFactor := DopplerTrack.Position / 10;
    FSpat.Spatializer.Rolloff := RolloffTrack.Position / 10;
    FSpat.Spatializer.MinDistance := MinDistTrack.Position / 10;
    FSpat.Spatializer.MaxDistance := MaxDistTrack.Position;
  end;

  { Mute lives on the engine wide listener, not on the node: SyncListener copies
    the master state into every spatializer, so a per node switch would be
    overwritten the next time the listener moves. }
  if FEngine <> nil then
  begin
    FEngine.Listener.Enabled := not MuteCheck.Checked;
    FEngine.SyncListener;
  end;
end;

procedure T_954_MiniAudioSpatial_Frm.MoveSource (aSeconds: Double);
var
  radius, speed, w, x, z, vx, vz: Double;
  s: string;
begin
  radius := Max (0.2, RadiusTrack.Position / 10);
  speed := SpeedTrack.Position / 10;

  if OrbitCheck.Checked then
  begin
    w := speed / radius;                  { angular speed, rad per second }
    FAngle := FAngle + w * aSeconds;
    if FAngle > 2 * Pi then
      FAngle := FAngle - 2 * Pi;
  end
  else
    w := 0;

  { miniaudio's listener looks down -Z, so the source moves in the X/Z plane:
    x is left/right, z is front/back (negative z = in front).

    The path is an ELLIPSE, not a circle, and that is deliberate: on a circle
    the velocity is always perpendicular to the line of sight, the radial
    velocity is zero, and Doppler would stay exactly 1.0 no matter how fast it
    runs.  The 0.5 on z makes the source come closer and go farther, which is
    what gives attenuation and Doppler something to do. }
  x := radius * Cos (FAngle);
  z := 0.5 * radius * Sin (FAngle);
  vx := -radius * Sin (FAngle) * w;
  vz := 0.5 * radius * Cos (FAngle) * w;
  if not OrbitCheck.Checked then
  begin
    vx := 0;
    vz := 0;
  end;

  FX := x;
  FZ := z;

  if FSnd <> nil then
  begin
    FSnd.SetPosition (Single (x), 0, Single (z));
    { The spatializer needs the velocity itself; the position alone would only
      give distance, never Doppler. }
    FSpat.Spatializer.Velocity := ma_vec3f_init_3f (Single (vx), 0, Single (vz));

    FDist := Sqrt (x * x + z * z);
    FGain := ma_attenuation_inverse (Single (FDist), FSpat.Spatializer.MinDistance,
      FSpat.Spatializer.MaxDistance, FSpat.Spatializer.Rolloff);
    FPitch := FSpat.Spatializer.DopplerPitch;
    { Before the graph has processed its first block the published pitch is
      still zero; showing that as 0.0000 would look like a bug. }
    if FPitch <= 0 then
      FPitch := 1;
  end
  else
  begin
    FDist := Sqrt (x * x + z * z);
    FGain := 1;
    FPitch := 1;
  end;

  s := Format ('distance %.2f m   gain %.3f   pitch %.4f', [FDist, FGain, FPitch]);
  ListenerInfo.Caption := s;
end;

{ ------------------------------------------------------------------ player -- }

procedure T_954_MiniAudioSpatial_Frm.PlayButtonClick (Sender: TObject);
var
  cfg: ma_engine_config;
  res: ma_result;
  fname: string;
begin
  if FEngine <> nil then
    Exit;

  fname := ExeSideFile ('_orbit.wav');
  if not FileExists (fname) then
  begin
    InfoLabel.Caption := 'orbit.wav missing';
    Log ('missing ' + ExtractFileName (fname));
    Application.MessageBox ('The orbit sample has to sit next to the exe.',
      'miniaudio', MB_ICONWARNING);
    Exit;
  end;

  FEngine := TmaEngine.Create;
  cfg := ma_engine_config_init;
  res := FEngine.Init (cfg);
  if res <> MA_SUCCESS then
  begin
    InfoLabel.Caption := string (ma_result_description (res));
    Log ('engine init failed: ' + string (ma_result_description (res)));
    FreeAndNil (FEngine);
    Exit;
  end;

  { The listener is set before the sound exists, on purpose: the engine keeps
    one master listener and copies it into every spatializer it builds, so this
    order and the opposite order now give the same room.  Facing -Z is the
    miniaudio default ("front" is up on the pad). }
  FEngine.SetListenerPosition (0, 0, 0);
  FEngine.SetListenerDirection (0, 0, -1);

  FSnd := FEngine.PlaySoundFile (fname, 0.9, True);
  if FSnd = nil then
  begin
    InfoLabel.Caption := 'could not play the orbit sample';
    Log ('PlaySoundFile returned nil');
    Exit;
  end;

  FSpat := FSnd.CreateSpatializer;
  if FSpat = nil then
  begin
    InfoLabel.Caption := 'spatializer could not be built';
    Log ('CreateSpatializer returned nil');
    Exit;
  end;

  ApplyParams;
  res := FEngine.Start;
  if res <> MA_SUCCESS then
  begin
    InfoLabel.Caption := string (ma_result_description (res));
    Log ('engine start failed: ' + string (ma_result_description (res)));
    Exit;
  end;

  InfoLabel.Caption := Format ('%d Hz  %d ch  |  one source, one listener',
    [FEngine.SampleRate, FEngine.Channels]);
  InfoBar.SimpleText := 'orbiting - front is up on the pad';
  PlayButton.Enabled := False;
  StopButton.Enabled := True;
  FLastTick := GetTimeTick;
  UITimer.Enabled := True;
  Log (Format ('engine started: rate=%d channels=%d file=%s',
    [FEngine.SampleRate, FEngine.Channels, ExtractFileName (fname)]));
end;

procedure T_954_MiniAudioSpatial_Frm.StopButtonClick (Sender: TObject);
begin
  UITimer.Enabled := False;
  if FEngine <> nil then
  begin
    FEngine.Stop;
    FEngine.Uninit;
    FEngine.Free;
    FEngine := nil;
  end;
  FSnd := nil;
  FSpat := nil;
  FTrailCount := 0;
  InfoBar.SimpleText := 'stopped';
  PlayButton.Enabled := True;
  StopButton.Enabled := False;
  PadBox.Invalidate;
  Log ('engine stopped');
end;

procedure T_954_MiniAudioSpatial_Frm.OrbitCheckClick (Sender: TObject);
begin
  Log ('orbit = ' + BoolToStr (OrbitCheck.Checked, True));
end;

procedure T_954_MiniAudioSpatial_Frm.MuteCheckClick (Sender: TObject);
begin
  ApplyParams;
  Log ('mute listener = ' + BoolToStr (MuteCheck.Checked, True));
end;

procedure T_954_MiniAudioSpatial_Frm.ParamsChange (Sender: TObject);
begin
  ApplyParams;
end;

procedure T_954_MiniAudioSpatial_Frm.UITimerTimer (Sender: TObject);
var
  nowTick: TTimeTick;
  dt: Double;
begin
  if FEngine = nil then
    Exit;
  nowTick := GetTimeTick;
  dt := (nowTick - FLastTick) / 1000;
  FLastTick := nowTick;
  if dt > 0.2 then
    dt := 0.2;

  MoveSource (dt);

  if FTrailCount < TRAIL_MAX then
    Inc (FTrailCount);
  Move (FTrail[1], FTrail[0], (TRAIL_MAX - 1) * SizeOf (TPointF));
  FTrail[TRAIL_MAX - 1].X := FX;
  FTrail[TRAIL_MAX - 1].Y := FZ;

  PadBox.Invalidate;
  InfoBar.SimpleText := Format (
    'frames %d   sounds %d   distance %.2f m   gain %.3f   pitch %.4f',
    [FEngine.FramesRendered, FEngine.SoundCount, FDist, FGain, FPitch]);
end;

{ ------------------------------------------------------------------- paint -- }

procedure T_954_MiniAudioSpatial_Frm.PadBoxPaint (Sender: TObject);
var
  c: TCanvas;
  r: TRect;
  cx, cy, rad, i, rr, lx, ly, tw: Integer;
  scale: Double;
  p0, p1: TPoint;
  dotX, dotY: Integer;
  s: string;

  function MapX (aMeters: Double): Integer;
  begin
    Result := cx + Round (aMeters * scale);
  end;

  function MapY (aMeters: Double): Integer;
  begin
    { -Z is in front, so a negative z has to end up above the centre. }
    Result := cy + Round (aMeters * scale);
  end;

begin
  if FLog = nil then
    Exit;

  c := PadBox.Canvas;
  r := PadBox.ClientRect;
  c.Brush.Color := clWhite;
  c.FillRect (r);

  cx := r.Left + r.Width div 2;
  cy := r.Top + r.Height div 2;
  rad := Min (r.Width, r.Height) div 2 - 34;
  if rad < 40 then
    Exit;
  scale := rad / PAD_METERS;

  { Range rings every 2 m, and the two axes. }
  c.Pen.Color := COL_GRID;
  c.Pen.Width := 1;
  c.Brush.Style := bsClear;
  for i := 1 to 5 do
  begin
    rr := Round (rad * i / 5);
    c.Ellipse (cx - rr, cy - rr, cx + rr, cy + rr);
  end;
  c.MoveTo (cx - rad, cy);
  c.LineTo (cx + rad, cy);
  c.MoveTo (cx, cy - rad);
  c.LineTo (cx, cy + rad);

  c.Font.Color := COL_MUTED;
  c.Brush.Style := bsClear;
  c.TextOut (cx - 18, cy - rad - 24, 'front');
  c.TextOut (cx + rad + 8, cy - 10, 'R');
  c.TextOut (cx - rad - 20, cy - 10, 'L');

  { The path itself, drawn as a quiet guide so the picture explains where the
    dot is going to go before it gets there. }
  c.Pen.Color := COL_GUIDE;
  c.Pen.Width := 1;
  rr := Round (RadiusTrack.Position / 10 * scale);
  if rr > 2 then
    for i := 0 to 71 do
    begin
      p0 := Point (cx + Round (rr * Cos (i * 2 * Pi / 72)),
        cy + Round (0.5 * rr * Sin (i * 2 * Pi / 72)));
      p1 := Point (cx + Round (rr * Cos ((i + 1) * 2 * Pi / 72)),
        cy + Round (0.5 * rr * Sin ((i + 1) * 2 * Pi / 72)));
      c.MoveTo (p0.X, p0.Y);
      c.LineTo (p1.X, p1.Y);
    end;

  { Trail of where the source has been. }
  if FTrailCount > 1 then
  begin
    c.Pen.Color := COL_TRAIL;
    c.Pen.Width := 2;
    for i := 1 to FTrailCount - 1 do
    begin
      p0 := Point (MapX (FTrail[i - 1].X), MapY (FTrail[i - 1].Y));
      p1 := Point (MapX (FTrail[i].X), MapY (FTrail[i].Y));
      c.MoveTo (p0.X, p0.Y);
      c.LineTo (p1.X, p1.Y);
    end;
  end;

  { The listener: a head on the centre line, looking up the pad. }
  c.Pen.Width := 1;
  c.Brush.Color := COL_TEXT;
  c.Pen.Color := COL_TEXT;
  c.Ellipse (cx - 7, cy - 7, cx + 7, cy + 7);
  c.Pen.Width := 2;
  c.MoveTo (cx, cy - 8);
  c.LineTo (cx, cy - 26);
  c.MoveTo (cx - 7, cy - 19);
  c.LineTo (cx, cy - 26);
  c.LineTo (cx + 7, cy - 19);
  c.Brush.Style := bsClear;
  c.Font.Color := COL_MUTED;
  c.TextOut (cx + 11, cy - 30, 'listener');

  { The source dot, the line of sight, and the numbers on a white plate so the
    label never fights with the grid or with the listener icon. }
  dotX := MapX (FX);
  dotY := MapY (FZ);

  c.Pen.Color := COL_ACCENT;
  c.Pen.Width := 1;
  c.MoveTo (cx, cy);
  c.LineTo (dotX, dotY);

  c.Brush.Color := COL_ACCENT;
  c.Pen.Color := clWhite;
  c.Ellipse (dotX - 8, dotY - 8, dotX + 8, dotY + 8);

  s := Format ('%.2f m  gain %.2f', [FDist, FGain]);
  tw := c.TextWidth (s);
  lx := dotX + 12;
  if lx + tw > r.Right - 10 then
    lx := dotX - 12 - tw;
  ly := dotY - 10;
  if ly < r.Top + 6 then
    ly := dotY + 10;

  c.Brush.Style := bsSolid;
  c.Brush.Color := clWhite;
  c.Pen.Style := psClear;
  c.Rectangle (lx - 4, ly - 2, lx + tw + 4, ly + c.TextHeight (s) + 2);
  c.Pen.Style := psSolid;

  c.Font.Color := COL_TEXT;
  c.Brush.Style := bsClear;
  c.TextOut (lx, ly, s);

  { True legend, top left, out of the way of everything else. }
  c.Font.Color := COL_MUTED;
  c.TextOut (r.Left + 14, r.Top + 6,
    Format ('light line = path, dot = source, pitch %.4f', [FPitch]));
  c.TextOut (r.Left + 14, r.Top + 30, Format ('rings = %.0f m apart', [PAD_METERS / 5]));
end;

{ ------------------------------------------------------------------- smoke -- }

function T_954_MiniAudioSpatial_Frm.RunSmoke: Integer;
var
  t0: TTimeTick;
  i: Integer;
  minD, maxD, minP, maxP: Double;
  gainNear, gainFar, orbitR: Double;
  muteOk: Boolean;
begin
  if SameText (ParamStr (2), 'big') then
  begin
    Width := 1240;
    Height := 900;
    Application.ProcessMessages;
    Log ('smoke: resized to ' + IntToStr (Width) + 'x' + IntToStr (Height));
  end;

  { A slow default orbit would not cover the ellipse inside a smoke run, so the
    check drives it at 3 m/s on the 3 m path: one radian per second, most of a
    lap in three seconds. }
  SpeedTrack.Position := 30;
  RadiusTrack.Position := 30;
  ApplyParams;

  Result := 1;
  PlayButtonClick (nil);
  if FEngine = nil then
  begin
    Log ('smoke: engine did not start');
    SaveSession (True);
    Exit;
  end;

  { Give the graph one block, so the published pitch is real before sampling. }
  FLastTick := GetTimeTick - 60;
  UITimerTimer (nil);

  minD := 1e9;
  maxD := -1e9;
  minP := 1e9;
  maxP := -1e9;
  t0 := GetTimeTick;
  i := 0;
  while GetTimeTick - t0 < 3400 do
  begin
    Application.ProcessMessages;
    Sleep (20);
    if FDist < minD then
      minD := FDist;
    if FDist > maxD then
      maxD := FDist;
    if FPitch < minP then
      minP := FPitch;
    if FPitch > maxP then
      maxP := FPitch;
    Inc (i);
    { Half way round: worth a picture while the dot is on the left. }
    if i = 70 then
      SaveSession (True);
  end;

  Log (Format ('smoke: distance %.2f..%.2f m, pitch %.4f..%.4f, frames %d',
    [minD, maxD, minP, maxP, FEngine.FramesRendered]));

  { The attenuation law itself: the same source at 10 m must be quieter than at
    3 m.  Measured through the spatializer, not recomputed by hand. }
  orbitR := RadiusTrack.Position / 10;
  RadiusTrack.Position := 30;
  MoveSource (0);
  gainNear := FGain;
  RadiusTrack.Position := 100;
  MoveSource (0);
  gainFar := FGain;
  RadiusTrack.Position := Round (orbitR * 10);
  Log (Format ('smoke: gain at 3 m = %.3f, at 10 m = %.3f', [gainNear, gainFar]));

  { Mute is a listener flag now: ticking the box has to land on the master
    listener and, through SyncListener, on the node that is already playing.
    This runs before Stop, because Stop frees the engine and with it the node.
    Assigning Checked fires OnClick on the LCL (the VCL does not), so the
    handler runs by itself - calling it again would only log the same state. }
  MuteCheck.Checked := True;
  muteOk := (FEngine.Listener.Enabled = False) and (FSpat.Listener.Enabled = False);
  MuteCheck.Checked := False;
  muteOk := muteOk and FEngine.Listener.Enabled and FSpat.Listener.Enabled;
  Log (Format ('smoke: mute round trip ok = %s', [BoolToStr (muteOk, True)]));

  StopButtonClick (nil);

  { The path is an ellipse: the distance has to swing between 0.5 r and r, and
    the radial velocity has to produce a real Doppler ratio. }
  if (minD < 0.55 * orbitR) and (maxD > 0.9 * orbitR) and
     (maxP - minP > 0.001) and (gainFar < gainNear * 0.9) and muteOk then
    Result := 0
  else
    Log ('smoke: ellipse, doppler, attenuation or mute did not behave');

  SaveSession (False);
end;

end.
