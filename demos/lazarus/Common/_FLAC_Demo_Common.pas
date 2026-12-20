unit _FLAC_Demo_Common;

{ Shared support for the _990.._993 Lazarus/FPC demos of GW.FLAC.

  Modelled on the MP3 demo support unit, the support unit of the MP3
  demo family. The two rules it enforces are the same:

    1. Portability. Every path is derived from ParamStr(0) at run time - the
       folder the exe sits in - and never from an absolute path compiled into
       the code. A demo, its input and its output all live in one folder, and
       that folder can be copied anywhere and still work. Nothing is written to
       %TEMP%: a demo that hides its files there cannot be inspected.

    2. The names say which program made them. A file is
       "<exe base>_<what it is>.<ext>", e.g.
         _991_FLAC_Encode_input.wav
         _991_FLAC_Encode_run.log
         _991_FLAC_Encode_screen.png
       so a folder holding several demos stays readable.

  The FLAC specific additions are:
    * DemoMakeMultiToneWav - a richer 16 bit stereo signal than a single sine,
      so the compression level sweep has structure to work with.
    * DemoMD5Hex - formats the 16 byte STREAMINFO MD5 digest for the log.
    * DemoAnchorCheck - resizes the form, verifies that every anchored control
      moves or grows as its Anchors promise, then restores the original size.
      This is the automated answer to "does the window still look right after
      the user drags its border".

  The window capture keeps the same order of trust as the MP3 unit: WM_PRINT
  with PRF_CHILDREN, then PrintWindow, then a desktop BitBlt, then LCL PaintTo.
  Every attempt is scored and the first one that carries detail wins. }

{$MODE OBJFPC}{$H+}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Types,
  Forms, Controls, StdCtrls, Graphics, LCLIntf, LCLType;

const
  { Every test signal in the demos is written at this rate; 44.1 kHz is the
    most common CD rate and FLAC stores it in six bits without extra bytes. }
  DEMO_TONE_RATE = 44100;

type
  { The bitmap the capture code renders into. It carries one name here so the
    capture code reads the same whatever the widgetset calls its bitmap. }
  TDemoBitmap = Graphics.TBitmap;

{ ---------------------------------------------------------------------------
  Paths. All of them resolve against the folder the exe sits in, so copying the
  exe plus its input files to another machine keeps every demo working.
  --------------------------------------------------------------------------- }

{ The exe file name without extension, e.g. "_991_FLAC_Encode". }
function DemoBaseName: string;

{ The exe's folder, with a trailing delimiter, or '' when the exe was started
  with a bare name and the folder is the current one. }
function DemoDir: string;

{ "<exe folder><exe base>_<aTag><aExt>". aTag is a lower case word that says
  what the file holds, aExt carries its own dot. }
function DemoFile(const aTag, aExt: string): string;

{ The two files every demo leaves behind when it is driven headless. }
function DemoRunLog: string;
function DemoScreenShot: string;

{ ---------------------------------------------------------------------------
  Logging
  --------------------------------------------------------------------------- }

{ Truncates the run log, called once at the start of a headless run so repeated
  runs do not pile up. }
procedure DemoLogReset;

{ One log line. Headless goes to the run log next to the exe (a GUI binary has
  no stdout), interactive goes to the memo. The file is opened and closed per
  line on purpose: a demo that is killed mid-run still leaves a complete log. }
procedure DemoLogLine(aHeadless: Boolean; aMemo: TMemo; const aText: string);

{ ---------------------------------------------------------------------------
  Small helpers shared by the demos
  --------------------------------------------------------------------------- }

{ Writes a WAV of aFrames frames per channel, 16 bit PCM, aFreq Hz sine. }
function DemoMakeToneWav(const aFileName: string; aFrames, aRate, aChannels: Integer;
  aFreq, aAmp: Double): Boolean;

{ Writes a WAV of aFrames frames per channel, 16 bit PCM, three sines mixed:
  fundamentals at 0.017 rad/frame with 3.1x and 11.7x partials, 70/20/5 %. The
  result has enough harmonic and inter-channel structure to make the LPC orders
  and the compression levels in the Level Lab produce visibly different sizes. }
function DemoMakeMultiToneWav(const aFileName: string; aFrames, aRate,
  aChannels: Integer): Boolean;

{ Formats a 16 byte MD5 digest as 32 lower case hex digits. }
function DemoMD5Hex(const aDigest: array of Byte): string;

{ Resizes aForm by +160 x +120 pixels, checks every visible control against the
  Anchors contract, then restores the original bounds. Writes a one line report:
  "anchor check: PASS (N controls)" or lists the offending controls. }
function DemoAnchorCheck(aForm: TForm; out aReport: string): Boolean;

function DemoFileSize(const aFile: string): Int64;

function DemoSizeText(aBytes: Int64): string;

{ Human readable duration of aFrames at aRate. }
function DemoDurationText(aFrames: Int64; aRate: Integer): string;

{ Milliseconds since boot, for the timings the demos print. }
function DemoTickCount: Int64;

{ ---------------------------------------------------------------------------
  Window capture and the two scripted entry points
  --------------------------------------------------------------------------- }

{ Renders aForm into aFile as PNG and returns True only when the picture carries
  detail, i.e. it is not a blank sheet. The method that won and its score are
  appended to the run log when aHeadless is set. }
function DemoCaptureForm(aForm: TForm; const aFile: string;
  aHeadless: Boolean; aMemo: TMemo): Boolean;

{ True when the command line carries aSwitch, e.g. '--selftest'. }
function DemoHasSwitch(const aSwitch: string): Boolean;

{ Diagnostic: writes every control's class, name, bounds and anchors to aFile.
  Temporary, used to find out why a layout that reads correctly in the resource
  file lands in the wrong place at run time. }
procedure DemoDumpUi(aForm: TForm; const aFile: string);

implementation

{ Below this a capture counts as a blank sheet. A form with any text at all
  scores in the thousands, so the margin is wide and there is no tuning here. }
const
  DEMO_MIN_DETAIL = 200;

function DemoBaseName: string;
begin
  Result := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  if Result = '' then
    Result := 'demo';
end;

function DemoDir: string;
begin
  { ExtractFilePath already ends with the delimiter, or is empty when the exe
    was started as a bare name. }
  Result := ExtractFilePath(ParamStr(0));
end;

function DemoFile(const aTag, aExt: string): string;
begin
  Result := DemoDir + DemoBaseName + '_' + aTag + aExt;
end;

function DemoRunLog: string;
begin
  Result := DemoFile('run', '.log');
end;

function DemoScreenShot: string;
begin
  Result := DemoFile('screen', '.png');
end;

procedure DemoLogReset;
var
  fs: TFileStream;
begin
  { Opening with fmCreate and closing at once is the truncate; the file must
    exist afterwards so the first append finds it. }
  fs := TFileStream.Create(DemoRunLog, fmCreate);
  try
  finally
    fs.Free;
  end;
end;

procedure DemoLogLine(aHeadless: Boolean; aMemo: TMemo; const aText: string);
var
  fs: TFileStream;
  s: UTF8String;
  p: PAnsiChar;
  fn: string;
begin
  if not aHeadless then
  begin
    if aMemo <> nil then
    begin
      aMemo.Lines.Add(aText);
      { Keep the caret at the end so the newest line is the visible one. }
      aMemo.SelStart := Length(aMemo.Text);
      aMemo.SelLength := 0;
    end;
    Exit;
  end;
  fn := DemoRunLog;
  if FileExists(fn) then
    fs := TFileStream.Create(fn, fmOpenReadWrite or fmShareDenyNone)
  else
    fs := TFileStream.Create(fn, fmCreate);
  try
    fs.Seek(0, soEnd);
    s := UTF8String(aText) + UTF8String(sLineBreak);
    { The byte pointer is taken explicitly: handing "s[1]" to an untyped
      parameter reads differently in the two compilers and this form does not. }
    p := PAnsiChar(s);
    if Length(s) > 0 then
      fs.WriteBuffer(p^, Length(s));
  finally
    fs.Free;
  end;
end;

{ The four FourCC tags of a WAV header, written as four bytes. The Delphi
  original assigned a string literal straight into an array of AnsiChar, which
  is a Delphi extension; four explicit byte moves do the same job everywhere. }
procedure DemoWriteTag(aStream: TStream; const aTag: string);
var
  b: array [0 .. 3] of AnsiChar;
  i: Integer;
begin
  for i := 1 to 4 do
    b[i - 1] := AnsiChar(aTag[i]);
  aStream.WriteBuffer(b[0], 4);
end;

function DemoMakeToneWav(const aFileName: string; aFrames, aRate, aChannels: Integer;
  aFreq, aAmp: Double): Boolean;
var
  fs: TFileStream;
  i, ch: Integer;
  dataBytes, riffBytes, byteRate, tag32: LongWord;
  blockAlign, bits, fmtTag, tag16: Word;
  v: SmallInt;
begin
  Result := False;
  if (aFrames <= 0) or (aRate <= 0) or (aChannels <= 0) then
    Exit;
  { Byte for byte the header the Delphi demo writes, so a WAV made here and one
    made there are interchangeable and the demo logs stay comparable. }
  blockAlign := aChannels * 2;
  byteRate := LongWord(aRate) * blockAlign;
  dataBytes := LongWord(aFrames) * blockAlign;
  riffBytes := 36 + dataBytes;
  fs := TFileStream.Create(aFileName, fmCreate);
  try
    DemoWriteTag(fs, 'RIFF');
    fs.WriteBuffer(riffBytes, 4);
    DemoWriteTag(fs, 'WAVE');
    DemoWriteTag(fs, 'fmt ');
    tag32 := 16;
    fs.WriteBuffer(tag32, 4);
    fmtTag := 1; { PCM }
    fs.WriteBuffer(fmtTag, 2);
    tag16 := Word(aChannels);
    fs.WriteBuffer(tag16, 2);
    tag32 := LongWord(aRate);
    fs.WriteBuffer(tag32, 4);
    tag32 := byteRate;
    fs.WriteBuffer(tag32, 4);
    tag16 := blockAlign;
    fs.WriteBuffer(tag16, 2);
    bits := 16;
    fs.WriteBuffer(bits, 2);
    DemoWriteTag(fs, 'data');
    fs.WriteBuffer(dataBytes, 4);
    for i := 0 to aFrames - 1 do
    begin
      v := Round(32767.0 * aAmp * Sin(2.0 * Pi * aFreq * i / aRate));
      { Interleaved, mono and stereo alike: the same sample in every channel,
        which is what the Delphi demo does and what its peak test expects. }
      for ch := 0 to aChannels - 1 do
        fs.WriteBuffer(v, 2);
    end;
  finally
    fs.Free;
  end;
  Result := True;
end;

function DemoMakeMultiToneWav(const aFileName: string; aFrames, aRate,
  aChannels: Integer): Boolean;
var
  fs: TFileStream;
  i, ch: Integer;
  dataBytes, riffBytes, byteRate, tag32: LongWord;
  blockAlign, bits, fmtTag, tag16: Word;
  v: Double;
  vi: SmallInt;
  phase: Double;
begin
  Result := False;
  if (aFrames <= 0) or (aRate <= 0) or (aChannels <= 0) then
    Exit;
  blockAlign := aChannels * 2;
  byteRate := LongWord(aRate) * blockAlign;
  dataBytes := LongWord(aFrames) * blockAlign;
  riffBytes := 36 + dataBytes;
  fs := TFileStream.Create(aFileName, fmCreate);
  try
    DemoWriteTag(fs, 'RIFF');
    fs.WriteBuffer(riffBytes, 4);
    DemoWriteTag(fs, 'WAVE');
    DemoWriteTag(fs, 'fmt ');
    tag32 := 16;
    fs.WriteBuffer(tag32, 4);
    fmtTag := 1; { PCM }
    fs.WriteBuffer(fmtTag, 2);
    tag16 := Word(aChannels);
    fs.WriteBuffer(tag16, 2);
    tag32 := LongWord(aRate);
    fs.WriteBuffer(tag32, 4);
    tag32 := byteRate;
    fs.WriteBuffer(tag32, 4);
    tag16 := blockAlign;
    fs.WriteBuffer(tag16, 2);
    bits := 16;
    fs.WriteBuffer(bits, 2);
    DemoWriteTag(fs, 'data');
    fs.WriteBuffer(dataBytes, 4);
    for i := 0 to aFrames - 1 do
      for ch := 0 to aChannels - 1 do
      begin
        { The channel offset turns the stereo pair into two different phases,
          which exercises the mid/side and left/side decorrelation modes. }
        phase := (i + ch * 37) * 0.017;
        v := 32767.0 * (0.70 * Sin(phase) + 0.20 * Sin(phase * 3.1 + ch) +
          0.05 * Sin(phase * 11.7));
        if v > 32767.0 then
          vi := 32767
        else if v < -32768.0 then
          vi := -32768
        else
          vi := Round(v);
        fs.WriteBuffer(vi, 2);
      end;
  finally
    fs.Free;
  end;
  Result := True;
end;

function DemoMD5Hex(const aDigest: array of Byte): string;
var
  i: Integer;
begin
  Result := '';
  for i := 0 to High(aDigest) do
    if i < 16 then
      Result := Result + LowerCase(IntToHex(aDigest[i], 2));
end;

function DemoAnchorCheck(aForm: TForm; out aReport: string): Boolean;
var
  oldW, oldH, oldCW, oldCH, dW, dH, i, fails, tested: Integer;
  oldL, oldT, oldWc, oldHc: array of Integer;
  c: TControl;
  eL, eT, eW, eH: Integer;
  ok, wasVisible: Boolean;
  detail: string;
begin
  Result := False;
  aReport := '';
  fails := 0;
  tested := 0;
  detail := '';
  if aForm = nil then
    Exit;

  { LCL only runs the anchor layout once the form has a window handle. The
    headless self test never shows the form, so create the handle here first;
    without it the resize check would see stale bounds and report a false
    failure even though the anchors are correct. }
  if not aForm.HandleAllocated then
    aForm.HandleNeeded;

  { LCL skips its anchor layout pass while the form is not showing (see
    TWinControl.DoAllAutoSize: HandleObjectShouldBeVisible=False clears the
    request). A headless self test has not shown the form yet, so show it for
    the duration of the resize check and hide it again afterwards; otherwise
    the bounds stay stale and the check reports a false failure. }
  wasVisible := aForm.Visible;
  if not wasVisible then
  begin
    aForm.Show;
    Application.ProcessMessages;
  end;

  oldW := aForm.Width;
  oldH := aForm.Height;
  oldCW := aForm.ClientWidth;
  oldCH := aForm.ClientHeight;
  SetLength(oldL, aForm.ControlCount);
  SetLength(oldT, aForm.ControlCount);
  SetLength(oldWc, aForm.ControlCount);
  SetLength(oldHc, aForm.ControlCount);
  for i := 0 to aForm.ControlCount - 1 do
  begin
    c := aForm.Controls[i];
    oldL[i] := c.Left;
    oldT[i] := c.Top;
    oldWc[i] := c.Width;
    oldHc[i] := c.Height;
  end;

  aForm.Width := oldW + 160;
  aForm.Height := oldH + 120;
  Application.ProcessMessages;
  dW := aForm.ClientWidth - oldCW;
  dH := aForm.ClientHeight - oldCH;

  for i := 0 to aForm.ControlCount - 1 do
  begin
    c := aForm.Controls[i];
    if not c.Visible then
      Continue;
    Inc(tested);
    { The Anchors contract for an absolutely positioned child:
        left+right  -> left fixed, width follows the client width
        right only  -> left follows the client width, width fixed
        left only   -> no horizontal change
      and the same for top/bottom vertically. }
    if (akLeft in c.Anchors) and (akRight in c.Anchors) then
    begin
      eL := oldL[i];
      eW := oldWc[i] + dW;
    end
    else if akRight in c.Anchors then
    begin
      eL := oldL[i] + dW;
      eW := oldWc[i];
    end
    else
    begin
      eL := oldL[i];
      eW := oldWc[i];
    end;

    if (akTop in c.Anchors) and (akBottom in c.Anchors) then
    begin
      eT := oldT[i];
      eH := oldHc[i] + dH;
    end
    else if akBottom in c.Anchors then
    begin
      eT := oldT[i] + dH;
      eH := oldHc[i];
    end
    else
    begin
      eT := oldT[i];
      eH := oldHc[i];
    end;

    ok := (c.Left = eL) and (c.Top = eT) and (c.Width = eW) and (c.Height = eH);
    if not ok then
    begin
      Inc(fails);
      if Length(detail) < 400 then
        detail := detail + Format(' %s(%d,%d,%d,%d want %d,%d,%d,%d)',
          [c.Name, c.Left, c.Top, c.Width, c.Height, eL, eT, eW, eH]);
    end;
  end;

  aForm.Width := oldW;
  aForm.Height := oldH;
  Application.ProcessMessages;
  if not wasVisible then
  begin
    aForm.Hide;
    Application.ProcessMessages;
  end;

  Result := (fails = 0) and (tested > 0);
  if Result then
    aReport := Format('anchor check: PASS (%d controls, client delta %dx%d)',
      [tested, dW, dH])
  else
    aReport := Format('anchor check: FAIL (%d of %d controls)%s',
      [fails, tested, detail]);
end;

function DemoFileSize(const aFile: string): Int64;
var
  fs: TFileStream;
begin
  Result := 0;
  if not FileExists(aFile) then
    Exit;
  { The stream knows its own size, which avoids FindFirst and the name clash it
    brings on both compilers. }
  fs := TFileStream.Create(aFile, fmOpenRead or fmShareDenyNone);
  try
    Result := fs.Size;
  finally
    fs.Free;
  end;
end;

function DemoSizeText(aBytes: Int64): string;
begin
  if aBytes >= 1024 * 1024 then
    Result := Format('%.2f MB', [aBytes / (1024 * 1024)])
  else if aBytes >= 1024 then
    Result := Format('%.1f KB', [aBytes / 1024])
  else
    Result := Format('%d B', [aBytes]);
end;

function DemoDurationText(aFrames: Int64; aRate: Integer): string;
begin
  if aRate <= 0 then
    Result := 'n/a'
  else
    Result := Format('%.2f s', [aFrames / aRate]);
end;

function DemoTickCount: Int64;
begin
  Result := Int64(GetTickCount64);
end;

function DemoHasSwitch(const aSwitch: string): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 1 to ParamCount do
    if SameText(ParamStr(i), aSwitch) then
      Exit(True);
end;

procedure DemoDumpUi(aForm: TForm; const aFile: string);
var
  i, j: Integer;
  c: TControl;
  sl: TStringList;
  flags: string;
begin
  sl := TStringList.Create;
  try
    sl.Add(Format('form %s client=%dx%d ppi=%d font.height=%d',
      [aForm.ClassName, aForm.ClientWidth, aForm.ClientHeight,
       aForm.PixelsPerInch, aForm.Font.Height]));
    for i := 0 to aForm.ControlCount - 1 do
    begin
      c := aForm.Controls[i];
      flags := '';
      if akLeft in c.Anchors then
        flags := flags + 'L';
      if akTop in c.Anchors then
        flags := flags + 'T';
      if akRight in c.Anchors then
        flags := flags + 'R';
      if akBottom in c.Anchors then
        flags := flags + 'B';
      sl.Add(Format('%-12s %-14s l=%4d t=%4d w=%4d h=%4d anchor=%s',
        [c.ClassName, c.Name, c.Left, c.Top, c.Width, c.Height, flags]));
    end;
    { Sibling overlap: the one defect a screenshot cannot be trusted to show
      after it has been scaled, and the one that makes a demo look broken. }
    for i := 0 to aForm.ControlCount - 1 do
      for j := i + 1 to aForm.ControlCount - 1 do
        if (aForm.Controls[i].Visible and aForm.Controls[j].Visible) and
           (aForm.Controls[i].Left < aForm.Controls[j].Left + aForm.Controls[j].Width) and
           (aForm.Controls[j].Left < aForm.Controls[i].Left + aForm.Controls[i].Width) and
           (aForm.Controls[i].Top < aForm.Controls[j].Top + aForm.Controls[j].Height) and
           (aForm.Controls[j].Top < aForm.Controls[i].Top + aForm.Controls[i].Height) then
          sl.Add('OVERLAP ' + aForm.Controls[i].Name + ' <-> ' +
            aForm.Controls[j].Name);
    sl.SaveToFile(aFile);
  finally
    sl.Free;
  end;
end;

{ How much a captured bitmap actually carries. A blank sheet scores 0; a real
  render of a form with a memo full of text scores in the thousands. Only every
  other pixel is sampled, which is plenty for the decision and keeps the cost
  off the run time. }
function DemoDetailScore(aBmp: TDemoBitmap): Integer;
var
  x, y: Integer;
  c, bg: Cardinal;
  r, g, b: Integer;
begin
  Result := 0;
  if (aBmp.Width < 8) or (aBmp.Height < 8) then
    Exit;
  bg := Cardinal(aBmp.Canvas.Pixels[2, 2]);
  y := 2;
  while y < aBmp.Height do
  begin
    x := 2;
    while x < aBmp.Width do
    begin
      c := Cardinal(aBmp.Canvas.Pixels[x, y]);
      r := Abs(Integer(c and $FF) - Integer(bg and $FF));
      g := Abs(Integer((c shr 8) and $FF) - Integer((bg shr 8) and $FF));
      b := Abs(Integer((c shr 16) and $FF) - Integer((bg shr 16) and $FF));
      if r + g + b > 60 then
        Inc(Result);
      Inc(x, 2);
    end;
    Inc(y, 2);
  end;
end;

function DemoSavePng(aBmp: TDemoBitmap; const aFile: string): Boolean;
var
  png: TPortableNetworkGraphic;
  r: TRect;
begin
  Result := False;
  png := TPortableNetworkGraphic.Create;
  try
    try
      { 24 bit first, then the size: a 32 bit PNG here carries alpha 0 and
        every viewer shows a blank sheet. }
      png.PixelFormat := pf24bit;
      png.Width := aBmp.Width;
      png.Height := aBmp.Height;
      r := Rect(0, 0, aBmp.Width, aBmp.Height);
      png.Canvas.CopyRect(r, aBmp.Canvas, r);
      png.SaveToFile(aFile);
      Result := True;
    except
      { A capture that cannot be written is not fatal: the demo keeps running
        and the log says so, so the caller gets a plain False instead of an
        exception escaping from a close handler. }
      Result := False;
    end;
  finally
    png.Free;
  end;
end;

{$IFDEF MSWINDOWS}

const
  WM_PRINT_MSG = $0317;
  { PRF_NONCLIENT | PRF_CLIENT | PRF_CHILDREN | PRF_ERASEBKGND. The frame comes
    along so that the children, which are placed in window coordinates, stay in
    step with the client area; the clip from the visible frame removes the
    shadow margin afterwards. }
  DEMO_PRF_ALL = $02 or $04 or $10 or $08;
  DWMWA_EXTENDED_FRAME_BOUNDS = 9;
  PW_RENDERFULLCONTENT = 2;
  SRCCOPY = $00CC0020;

{ The Win32 entry points are bound by name instead of pulling in the Windows
  unit: in the FPC Windows unit a type named TBitmap is also in scope, and an
  unqualified TBitmap.Create in this unit then stops compiling. Binding a few
  symbols is cheaper than qualifying every bitmap in every demo. }
function DemoGetWindowRect(hWnd: PtrUInt; var aRect: TRect): LongBool; stdcall;
  external 'user32' name 'GetWindowRect';
function DemoSendMessageW(hWnd: PtrUInt; aMsg: Cardinal; aWParam: PtrUInt;
  aLParam: PtrInt): PtrInt; stdcall; external 'user32' name 'SendMessageW';
function DemoGetDC(hWnd: PtrUInt): PtrUInt; stdcall;
  external 'user32' name 'GetDC';
function DemoReleaseDC(hWnd, aDC: PtrUInt): Integer; stdcall;
  external 'user32' name 'ReleaseDC';
function DemoBitBlt(aDest: PtrUInt; aX, aY, aW, aH: Integer; aSrc: PtrUInt;
  aSrcX, aSrcY: Integer; aRop: Cardinal): LongBool; stdcall;
  external 'gdi32' name 'BitBlt';
function DemoPrintWindow(hWnd, aDC: PtrUInt; aFlags: Cardinal): LongBool; stdcall;
  external 'user32' name 'PrintWindow';
function DemoSetViewportOrgEx(aDC: PtrUInt; aX, aY: Integer;
  aOld: Pointer): LongBool; stdcall; external 'gdi32' name 'SetViewportOrgEx';
function DemoDwmGetWindowAttribute(hWnd: PtrUInt; aAttr: Cardinal;
  aValue: Pointer; aSize: Cardinal): Integer; stdcall;
  external 'dwmapi' name 'DwmGetWindowAttribute';

function DemoCaptureForm(aForm: TForm; const aFile: string;
  aHeadless: Boolean; aMemo: TMemo): Boolean;
var
  wr, vr: TRect;
  ox, oy: Integer;
  w, h, i, score, best: Integer;
  bmp, bestBmp: TDemoBitmap;
  dc: PtrUInt;
  method: string;
  attemptCount: Integer;
begin
  Result := False;
  if (aForm = nil) or not aForm.HandleAllocated then
    Exit;

  { Geometry first, because the two coordinate systems are not the same one:
    the window paints its own client area at the DC origin, while PRF_CHILDREN
    positions the child windows in window coordinates. Painting the client area
    alone therefore lands every edit and button one title bar too low, on top of
    the label above it. The capture is painted in window coordinates instead -
    frame included - and clipped to the visible frame.

    The visible frame is not GetWindowRect: on Windows 10 and 11 that rectangle
    also covers the drop shadow, and painting into it leaves strips of whatever
    was behind the window along the edges. DWM knows the real bounds. }
  DemoGetWindowRect(PtrUInt(aForm.Handle), wr);
  vr := wr;
  if DemoDwmGetWindowAttribute(PtrUInt(aForm.Handle),
    DWMWA_EXTENDED_FRAME_BOUNDS, @vr, SizeOf(vr)) <> 0 then
    vr := wr;
  w := vr.Right - vr.Left;
  h := vr.Bottom - vr.Top;
  if (w < 8) or (h < 8) then
    Exit;
  { How far the visible frame starts inside the window rectangle; painting is
    shifted by this so the frame lands at 0,0 of the bitmap. }
  ox := vr.Left - wr.Left;
  oy := vr.Top - wr.Top;

  best := -1;
  bestBmp := nil;
  method := 'none';
  attemptCount := 4;
  try
    for i := 0 to attemptCount - 1 do
    begin
      bmp := TDemoBitmap.Create;
      try
        { 24 bit: a 32 bit canvas carries alpha 0, and the PNG then saves as a
          blank sheet even when the colour channels hold the picture. }
        bmp.PixelFormat := pf24bit;
        bmp.SetSize(w, h);
        bmp.Canvas.Brush.Color := clWhite;
        bmp.Canvas.FillRect(Rect(0, 0, w, h));

        case i of
          0:
            begin
              { The window renders itself and its children into our canvas; no
                desktop compositor involved, which is why this one works on a
                session where a screen copy comes back white. }
              method := 'WmPrint';
              DemoSetViewportOrgEx(PtrUInt(bmp.Canvas.Handle), -ox, -oy, nil);
              DemoSendMessageW(PtrUInt(aForm.Handle), WM_PRINT_MSG,
                PtrUInt(bmp.Canvas.Handle), PtrInt(DEMO_PRF_ALL));
              DemoSetViewportOrgEx(PtrUInt(bmp.Canvas.Handle), 0, 0, nil);
            end;
          1:
            begin
              method := 'PrintWindow';
              DemoSetViewportOrgEx(PtrUInt(bmp.Canvas.Handle), -ox, -oy, nil);
              DemoPrintWindow(PtrUInt(aForm.Handle), PtrUInt(bmp.Canvas.Handle),
                PW_RENDERFULLCONTENT);
              DemoSetViewportOrgEx(PtrUInt(bmp.Canvas.Handle), 0, 0, nil);
            end;
          2:
            begin
              method := 'ScreenBitBlt';
              dc := DemoGetDC(0);
              try
                DemoBitBlt(PtrUInt(bmp.Canvas.Handle), 0, 0, w, h, dc,
                  vr.Left, vr.Top, SRCCOPY);
              finally
                DemoReleaseDC(0, dc);
              end;
            end;
        else
          begin
            { Last resort, and the only attempt that needs no Win32 call at
              all: LCL paints the form and its children into our canvas. It is
              listed last because a native EDIT control (the memo) may not come
              along, while WM_PRINT always brings it. }
            method := 'LclPaintTo';
            aForm.PaintTo(bmp.Canvas, 0, 0);
          end;
        end;

        score := DemoDetailScore(bmp);
        if aHeadless then
          DemoLogLine(aHeadless, aMemo, Format('shot: %s detail=%d',
            [method, score]));
        { The first method that renders something wins. Ranking by score would
          pick whichever attempt happened to catch more noise; the order above
          is the order of trust, and a method that returns a blank sheet is
          simply skipped. }
        if score >= DEMO_MIN_DETAIL then
        begin
          best := score;
          bestBmp := bmp;
          bmp := nil;
          Break;
        end;
      finally
        bmp.Free;
      end;
    end;

    if (bestBmp <> nil) and (best > 0) then
      Result := DemoSavePng(bestBmp, aFile);
    if aHeadless and not Result then
      DemoLogLine(aHeadless, aMemo,
        Format('shot: nothing rendered, best detail=%d, file not written', [best]));
  finally
    bestBmp.Free;
  end;
end;

{$ELSE MSWINDOWS}

function DemoCaptureForm(aForm: TForm; const aFile: string;
  aHeadless: Boolean; aMemo: TMemo): Boolean;
var
  bmp: TDemoBitmap;
  score, w, h: Integer;
  r: TRect;
begin
  Result := False;
  if (aForm = nil) or not aForm.HandleAllocated then
    Exit;
  w := aForm.Width;
  h := aForm.Height;
  if (w < 8) or (h < 8) then
    Exit;
  bmp := TDemoBitmap.Create;
  try
    bmp.PixelFormat := pf24bit;
    bmp.SetSize(w, h);
    bmp.Canvas.Brush.Color := clBtnFace;
    r := Rect(0, 0, w, h);
    bmp.Canvas.FillRect(r);
    { Off Windows there is no WM_PRINT to borrow: the widgetset paints the
      control tree into our canvas itself. }
    aForm.PaintTo(bmp.Canvas, 0, 0);
    score := DemoDetailScore(bmp);
    if aHeadless then
      DemoLogLine(aHeadless, aMemo, Format('shot: %s detail=%d',
        ['LclPaintTo', score]));
    if score >= DEMO_MIN_DETAIL then
      Result := DemoSavePng(bmp, aFile)
    else if aHeadless then
      DemoLogLine(aHeadless, aMemo,
        Format('shot: nothing rendered, best detail=%d, file not written', [score]));
  finally
    bmp.Free;
  end;
end;

{$ENDIF MSWINDOWS}

end.
