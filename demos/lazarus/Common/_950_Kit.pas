unit _950_Kit;

{ ========================================================================== }
{ Shared support for the MiniAudio demo port.                               }
{                                                                           }
{ Source: S:\MiniAudio_Demo  (Delphi 13, VCL, .dpr + .dproj + .dfm)         }
{ Target: Q:\MiniAudio_Demo  (Lazarus 4.8, FPC 3.2.2, .lpr + .lpi + .lfm)   }
{                                                                           }
{ Every one of the five demos needs the same four things, and none of them   }
{ should carry its own copy (Q:\Porting_KB\01_rules.md, "Prefer library       }
{ functions over hand-rolled equivalents"):                                 }
{                                                                           }
{   ExeFolder / ExeSideFile  the only legal way to name a runtime file:     }
{                            <exe folder>\<exe name><suffix>                 }
{   GrabWindowPng            the screenshot the evidence protocol asks for  }
{   FixLabelMetrics          the LCL defect that clips 12 pt label captions }
{                                                                           }
{ The Delphi demos each hard-coded their file names, e.g.                   }
{ '_951_MiniAudioHello_run.log'.  ExeSideFile('_run.log') yields exactly the }
{ same file, and keeps the "copy the exe anywhere and it still runs" rule.   }
{ ========================================================================== }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types, Controls, StdCtrls, Graphics, Forms, LCLType, LCLIntf;

const
  { The one UI face.  Sizes follow rule 15: nothing below 12 pt. }
  CFaceUi      = 'Segoe UI';
  CSizeTitle   = -24;   { 18 pt - page title }
  CSizeBody    = -16;   { 12 pt - body, buttons, labels }
  CSizeCaption = -16;   { 12 pt - muted caption line }

  { Palette shared by the five pages, so the port looks like one product. }
  clPageBg     = $00FBFAFA;   { RGB(250,250,251) }
  clSideBg     = $00F6F5F4;   { RGB(244,245,246) }
  clInk        = $00202020;   { RGB(32,32,32)    }
  clMuted      = $00808080;   { RGB(128,128,128) }
  clAccent     = $00BE6E00;   { RGB(0,110,190)   }
  clGrid       = $00E6E6E6;   { RGB(230,230,230) }

{ Folder of the running exe, always with a trailing delimiter. }
function ExeFolder: string;

{ <exe folder>\<exe base name><aSuffix>.  aSuffix starts with '_', so
  ExeSideFile('_run.log') is '<exe folder>\<exe name>_run.log'. }
function ExeSideFile (const aSuffix: string): string;

{ Writes the whole form, children included, as a PNG next to the exe.
  Returns False when both capture paths fail, never raises. }
function GrabWindowPng (aForm: TCustomForm; const aFileName: string): Boolean;

{ Forces a fresh text measurement on every auto-sized TLabel of the form.
  Called automatically for every form created through the LCL (see the
  initialization section), so a demo unit never has to remember it. }
procedure FixLabelMetrics (aForm: TCustomForm);

{ Writes every visible control of the form, one per line, as
  Name<TAB>left<TAB>top<TAB>width<TAB>height, with the position of the control's
  own client origin relative to the form's client area.  A verification harness
  reads the file and clicks the real widget instead of guessing pixel offsets
  from the .lfm: a child of a TGroupBox does not sit at its stored Top, because
  LCL insets the group's client origin by the frame and the title band (2 px and
  24 px with the default theme).  Guessing from the .lfm put clicks 24 px too
  high on the first attempt at this.  Never called during normal use; only the
  -rects switch asks for it. }
procedure DumpControlRects (aForm: TCustomForm; const aFileName: string);

implementation

function ExeFolder: string;
begin
  Result := IncludeTrailingPathDelimiter (ExtractFilePath (ParamStr (0)));
end;

function ExeSideFile (const aSuffix: string): string;
begin
  { ChangeFileExt(..., '') drops '.exe' but leaves a dot inside a name such as
    '_951_MiniAudioHello' untouched, so the prefix stays exact. }
  Result := ExeFolder + ChangeFileExt (ExtractFileName (ParamStr (0)), '') + aSuffix;
end;

type
  { FPC's windows unit declares TBitmap as the GDI BITMAP record, which shadows
    Graphics.TBitmap in a unit that uses both.  The alias keeps the body readable
    without repeating the unit name at every use.  Do not "simplify" it away. }
  TKbPng = Graphics.TPortableNetworkGraphic;

function GrabWindowPng (aForm: TCustomForm; const aFileName: string): Boolean;

  { A capture that painted nothing is a failure, not evidence.  Sampling a
    coarse grid catches a flat image without walking a 1000x700 bitmap. }
  function LooksFlat (aBmp: TBitmap): Boolean;
  var
    x, y, stepX, stepY: Integer;
    first, v: TColor;
  begin
    stepX := Max (1, aBmp.Width div 40);
    stepY := Max (1, aBmp.Height div 30);
    first := aBmp.Canvas.Pixels[0, 0];
    y := 0;
    while y < aBmp.Height do
    begin
      x := 0;
      while x < aBmp.Width do
      begin
        v := aBmp.Canvas.Pixels[x, y];
        if v <> first then
          Exit (False);
        Inc (x, stepX);
      end;
      Inc (y, stepY);
    end;
    Result := True;
  end;

var
  bmp: TBitmap;
  png: TKbPng;
begin
  Result := False;
  if (aForm = nil) or (not aForm.HandleAllocated) then
    Exit;

  bmp := TBitmap.Create;
  png := TKbPng.Create;
  try
    { ATask: capture the client area exactly as TCustomForm.GetFormImage does.
      That routine paints through the LCL canvas (PaintTo(TCanvas)), which is
      the only path that keeps the bitmap's own image in sync.  Painting into
      bmp.Canvas.Handle with PrintWindow or BitBlt updates the DIB behind the
      canvas' back: the PNG written afterwards is then flat black or, with a
      32 bit DIB, fully transparent (alpha 0) - both look like an empty window.

      PaintTo repaints the form and every child instead of copying screen
      pixels, so the shot is also correct when another window covers ours.
      No PixelFormat change: the canvas owns the bitmap's image here, so the
      pixels are already in a format the PNG writer understands. }
    aForm.GetFormImage (bmp);

    if LooksFlat (bmp) then
      Exit;

    png.Assign (bmp);
    png.SaveToFile (aFileName);
    Result := True;
  finally
    png.Free;
    bmp.Free;
  end;
end;

procedure FixLabelMetrics (aForm: TCustomForm);
var
  i: Integer;
  c: TComponent;
  L: TLabel;
begin
  if aForm = nil then
    Exit;
  for i := 0 to aForm.ComponentCount - 1 do
  begin
    c := aForm.Components[i];
    if c is TLabel then
    begin
      L := TLabel (c);
      { A label streamed from a .lfm keeps the height stored at design time.
        LCL does not re-measure it after the form font settles, so 12 pt CJK
        captions lose their upper half.  Flipping AutoSize forces a fresh
        measurement; doing it twice is harmless. }
      if L.AutoSize then
      begin
        L.AutoSize := False;
        L.AutoSize := True;
      end;
    end;
  end;
end;

procedure DumpControlRects (aForm: TCustomForm; const aFileName: string);
var
  L: TStringList;
  ox, oy: Integer;
  p: TPoint;

  procedure Walk (aParent: TWinControl);
  var
    i: Integer;
    c: TControl;
    q: TPoint;
  begin
    for i := 0 to aParent.ControlCount - 1 do
    begin
      c := aParent.Controls[i];
      q := c.ClientToScreen (Point (0, 0));
      L.Add (Format ('%s'#9'%d'#9'%d'#9'%d'#9'%d',
        [c.Name, q.X - ox, q.Y - oy, c.Width, c.Height]));
      if c is TWinControl then
        Walk (TWinControl (c));
    end;
  end;

begin
  if aForm = nil then
    Exit;
  p := aForm.ClientToScreen (Point (0, 0));
  ox := p.X;
  oy := p.Y;
  L := TStringList.Create;
  try
    Walk (aForm);
    try
      L.SaveToFile (aFileName);
    except
      { the harness notices a missing file; never break the app over it }
    end;
  finally
    L.Free;
  end;
end;

type
  { Registered once, so every form gets the fix without per-form boilerplate. }
  TKitLabelFix = class
    procedure FormAdded (Sender: TObject; AForm: TCustomForm);
  end;
procedure TKitLabelFix.FormAdded (Sender: TObject; AForm: TCustomForm);
begin
  FixLabelMetrics (AForm);
end;

var
  GLabelFix: TKitLabelFix;

initialization
  GLabelFix := TKitLabelFix.Create;
  { AsFirst=True: runs before the form's own OnCreate, so a demo may still
    measure labels from its OnCreate and see correct heights.
    The '@' below is required in objfpc mode: without it FPC reads
    'GLabelFix.FormAdded' as a call with zero arguments. }
  Screen.AddHandlerFormAdded (@GLabelFix.FormAdded, True);

finalization
  Screen.RemoveHandlerFormAdded (@GLabelFix.FormAdded);
  GLabelFix.Free;

end.
