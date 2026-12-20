unit ZDB2Demo.Kit;

{ Shared, non-visual helpers for the ported ZDB2 demos.

  Deliberately not a UI library: every window is designed in its own .lfm and
  owns its own controls. What lives here is the plumbing every demo needs and
  none of them should re-invent:

    * where the exe is and how its side files are named - one rule for all
      23 demos, so a binary folder never collects two files with one name;
    * the evidence log (<exe>_run.log) and the window capture (<exe>_screen.png);
    * the command line switches the Delphi originals already used
      (-selftest, -shots DIR, -size WxH), parsed exactly the same way;
    * a layout audit that reports a control outside its parent or two siblings
      covering each other, because the designer only ever shows one size;
    * a recursive delete, which FPC's SysUtils does not provide.

  Every path is derived from ParamStr(0). Nothing here writes outside the
  executable's own folder, so the whole Binary folder can be copied anywhere. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Graphics, Controls, Forms, StdCtrls, ExtCtrls,
  { IntersectRect lives in LCLIntf on this widgetset, not in Types. }
  LCLIntf, LCLType;

{ Absolute path of the folder holding the running exe, with a trailing
  backslash. Every file the demo reads or writes is placed under it. }
function Demo_Exe_Dir: string;

{ <exe folder>\<exe base>_<Suffix><Ext>. The exe base already carries the demo
  number, which is what keeps two demos' data apart inside one Binary folder. }
function Demo_File(const Suffix, Ext: string): string;

{ Appends one line to <exe>_run.log. This is the evidence file: it must say what
  work was done (rows written, groups found), not just that the program started. }
procedure Demo_Log(const Line: string);
procedure Demo_Log_Reset;
function  Demo_Log_Path: string;

{ Switch helpers. The originals used a leading dash and case-insensitive
  comparison; both are preserved so a command line written for the Delphi build
  keeps working against the port. }
function Demo_Has_Switch(const Name: string): Boolean;
{ Value of "-name value" (the next argument). Empty when absent. }
function Demo_Switch_Value(const Name: string): string;

{ -size WxH. Returns False when the switch is absent or unparsable, in which
  case the form keeps the size its .lfm specifies. }
function Demo_Size_Switch(out W, H: Integer): Boolean;

{ -shots DIR. Returns '' when absent. }
function Demo_Shots_Switch: string;

{ Captures the whole window (client area plus border) into FileName as PNG.
  GetFormImage runs the normal paint path, which is the only capture method that
  produced correct pixels in the previous ports on this machine. }
function Demo_Save_Window(AForm: TCustomForm; const FileName: string): Boolean;

{ Recursive delete for FPC, which has no SysUtils.DeleteDirectory. }
procedure Demo_Delete_Tree(const Dir: string);

{ Writes Text_ to Path_ as UTF-8 with a BOM, and returns False on any I/O error.
  Raw bytes, never TEncoding: under FPC a string already holds UTF-8, and passing
  it through TEncoding.UTF8 re-encodes it as ANSI on the way, which turns every
  Chinese caption in the file into rubble. The BOM is what makes Notepad, Excel
  and the Delphi IDE agree that the bytes are UTF-8. }
function Demo_Write_Utf8_Text(const Path_, Text_: string): Boolean;

{ Makes the first locale aware string comparison in this process harmless.

  On this machine a windowed FPC 3.2.2 / LCL program raises
  "EOSError: System error, (OS Code 6): 句柄无效" on the very first
  AnsiCompareText / AnsiCompareStr call. CompareStringA returns 0 that one time
  - its internal locale tables are loaded on first use and the load reports an
  invalid handle - and SysUtils answers with RaiseLastOSError. Every later call
  returns the correct ordering, and a console build of the same code never
  fails. One guarded comparison here removes the landmine before any library
  routine sorts a TStringList (which compares case insensitively by default) and
  turns a mystery error dialog into nothing at all.

  Call it once, first thing in the program body of every demo. }
procedure Demo_Warm_Text_Compare;

{ One line per screen when everything fits, otherwise one line per problem:
    OUT   <path> x,y wxh in cxh        - control larger than its parent
    COVER <path> a / b                 - two unaligned siblings overlap
  A status bar shorter than its own font is reported too: it clips glyphs at the
  window edge and photographs as a font defect. }
function Demo_Layout_Audit(AForm: TCustomForm): string;

{ --- UTF-8 by code point -------------------------------------------------

  Under FPC a string is UTF-8, so S[i] is a byte: a full-width digit is three
  bytes, and a loop over Length(S) splits it into three meaningless pieces. The
  Z library does not hide this: TPascalString.Chars is byte-indexed on FPC
  (SystemChar = AnsiChar there, WideChar on Delphi), so a port that keeps the
  Delphi "for i := 1 to Length(S)" idiom silently stops recognising CJK and
  full-width characters.

  These two helpers walk a UTF-8 string by code point. Demo 1263 normalises
  names and phone numbers with them; the same need appears in every demo that
  compares Chinese text. }

{ Reads the code point that starts at byte position Index (1-based) and advances
  Index past it. False when Index is beyond the end. A malformed sequence is
  returned as its first byte so the caller can still make progress. }
function Demo_Utf8_Next(const S: string; var Index: Integer;
  out CodePoint: Cardinal): Boolean;

{ Encodes one code point back to UTF-8. }
function Demo_Utf8_FromCodePoint(const CodePoint: Cardinal): string;

{ Writes the audit result to <exe>_layout.log and returns the same text.
  Called by every Capture_Tour so the picture and the geometry report describe
  the same window. }
function Demo_Write_Layout_Log(AForm: TCustomForm): string;

implementation

uses
  Math;

function Demo_Exe_Dir: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0)));
end;

function Demo_File(const Suffix, Ext: string): string;
begin
  Result := Demo_Exe_Dir + ChangeFileExt(ExtractFileName(ParamStr(0)), '') +
    '_' + Suffix + Ext;
end;

function Demo_Log_Path: string;
begin
  Result := Demo_File('run', '.log');
end;

procedure Demo_Log_Reset;
var
  sl: TStringList;
begin
  { Guarded for the same reason as Demo_Log: the log must never be able to stop
    the program it reports on. }
  try
    { The log is plain UTF-8 text: a demo that writes Chinese verdicts and an
      English diagnostic must not produce two encodings in one file. }
    sl := TStringList.Create;
    try
      sl.Add('program ' + ExtractFileName(ParamStr(0)));
      sl.SaveToFile(Demo_Log_Path, TEncoding.UTF8);
    finally
      sl.Free;
    end;
  except
  end;
end;

procedure Demo_Log(const Line: string);
var
  sl: TStringList;
  p: string;
begin
  { The whole body is guarded. This log is rewritten on every call (load, add a
    line, save), and in the 1261 port an unguarded call in the middle of a
    hundred-line parse raised "EOSError OS Code 6, invalid handle" from the save,
    which surfaced as a failure of the import itself. A diagnostic that can abort
    the work it is describing is worse than no diagnostic. }
  try
    p := Demo_Log_Path;
    sl := TStringList.Create;
    try
      if FileExists(p) then
        try
          sl.LoadFromFile(p, TEncoding.UTF8);
        except
          sl.Clear;
        end;
      sl.Add(Line);
      sl.SaveToFile(p, TEncoding.UTF8);
    finally
      sl.Free;
    end;
  except
  end;
end;

function Demo_Has_Switch(const Name: string): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 1 to ParamCount do
    if CompareText(ParamStr(i), Name) = 0 then
        Exit(True);
end;

function Demo_Switch_Value(const Name: string): string;
var
  i: Integer;
begin
  Result := '';
  for i := 1 to ParamCount - 1 do
    if CompareText(ParamStr(i), Name) = 0 then
      begin
        Result := ParamStr(i + 1);
        { A value that contains a space can only be passed quoted, and on this
          build of FPC the quotes survive ParamStr: "-shots "D:\my dir"" arrived
          as "D:\my dir" with the quotes attached, so every file operation failed
          with a name that looks right in the log. One surrounding pair is
          stripped here; no real path starts and ends with the same quote. }
        if (Length(Result) >= 2) and
           (((Result[1] = '"') and (Result[Length(Result)] = '"')) or
            ((Result[1] = '''') and (Result[Length(Result)] = ''''))) then
            Result := Copy(Result, 2, Length(Result) - 2);
        Exit;
      end;
end;

function Demo_Size_Switch(out W, H: Integer): Boolean;
var
  s: string;
  p: Integer;
begin
  W := 0;
  H := 0;
  s := Demo_Switch_Value('-size');
  if s = '' then
      Exit(False);
  p := Pos('x', LowerCase(s));
  if p = 0 then
    begin
      p := Pos('X', s);
      if p = 0 then
          Exit(False);
    end;
  W := StrToIntDef(Copy(s, 1, p - 1), 0);
  H := StrToIntDef(Copy(s, p + 1, MaxInt), 0);
  Result := (W > 0) and (H > 0);
end;

function Demo_Shots_Switch: string;
begin
  Result := Demo_Switch_Value('-shots');
end;

function Demo_Save_Window(AForm: TCustomForm; const FileName: string): Boolean;
var
  bmp: TBitmap;
  png: TPortableNetworkGraphic;
begin
  Result := False;
  if (AForm = nil) or (FileName = '') then
      Exit;
  AForm.Update;
  Application.ProcessMessages;
  bmp := AForm.GetFormImage;
  if bmp = nil then
      Exit;
  try
    if (bmp.Width < 2) or (bmp.Height < 2) then
        Exit;
    png := TPortableNetworkGraphic.Create;
    try
      png.Assign(bmp);
      png.SaveToFile(FileName);
      Result := True;
    finally
      png.Free;
    end;
  finally
    bmp.Free;
  end;
end;

procedure Demo_Delete_Tree(const Dir: string);
var
  rec: TSearchRec;
  path: string;
begin
  if not DirectoryExists(Dir) then
      Exit;
  path := IncludeTrailingPathDelimiter(Dir);
  if FindFirst(path + '*', faAnyFile, rec) = 0 then
    try
      repeat
        if (rec.Name = '.') or (rec.Name = '..') then
            Continue;
        if (rec.Attr and faDirectory) <> 0 then
            Demo_Delete_Tree(path + rec.Name)
        else
            SysUtils.DeleteFile(path + rec.Name);
      until FindNext(rec) <> 0;
    finally
      FindClose(rec);
    end;
  RemoveDir(Dir);
end;

function Demo_Write_Utf8_Text(const Path_, Text_: string): Boolean;
var
  fs: TFileStream;
  bom: array[0..2] of Byte;
  n: Integer;
begin
  Result := False;
  try
    fs := TFileStream.Create(Path_, fmCreate);
    try
      bom[0] := $EF;
      bom[1] := $BB;
      bom[2] := $BF;
      fs.WriteBuffer(bom, 3);
      n := Length(Text_);
      if n > 0 then
          fs.WriteBuffer(Text_[1], n);
      Result := True;
    finally
      fs.Free;
    end;
  except
    Result := False;
  end;
end;

procedure Demo_Warm_Text_Compare;
var
  a, b: string;
  r: Integer;
begin
  { Both the case insensitive and the case sensitive entry points, because a
    list that is case sensitive calls the second one and would otherwise be the
    first locale comparison instead. The values are compared and thrown away. }
  a := 'demo';
  b := 'demo';
  try
    r := AnsiCompareText(a, b);
    if r <> 0 then
        r := 0;
  except
    { the first call is expected to throw once; that is the whole point }
  end;
  try
    r := AnsiCompareStr(a, b);
    if r <> 0 then
        r := 0;
  except
  end;
end;

function Demo_Layout_Audit(AForm: TCustomForm): string;

  function Covered(const A, B: TRect): Boolean;
  var
    r: TRect;
  begin
    r := Rect(0, 0, 0, 0);
    Result := IntersectRect(r, A, B) and (r.Right - r.Left > 1) and
      (r.Bottom - r.Top > 1);
  end;

  procedure Walk(P: TWinControl; const Path_: string);
  var
    i, j, pc, ph: Integer;
    c, d: TControl;
    ra: TRect;
  begin
    pc := P.ClientWidth;
    ph := P.ClientHeight;
    for i := 0 to P.ControlCount - 1 do
      begin
        c := P.Controls[i];
        if not c.Visible then
            Continue;
        ra := c.BoundsRect;
        if (ra.Left < 0) or (ra.Top < 0) or (ra.Right > pc) or (ra.Bottom > ph) then
            Result := Result + LineEnding + 'OUT ' + Path_ + c.Name + ' ' +
              IntToStr(c.Left) + ',' + IntToStr(c.Top) + ' ' +
              IntToStr(c.Width) + 'x' + IntToStr(c.Height) + ' in ' +
              IntToStr(pc) + 'x' + IntToStr(ph);
        if c is TWinControl then
            Walk(TWinControl(c), Path_ + c.Name + '/');
      end;
    { Aligned children share edges by design, so the overlap pass only looks at
      unaligned siblings. }
    for i := 0 to P.ControlCount - 2 do
      begin
        c := P.Controls[i];
        if (c.Align <> alNone) or (not c.Visible) then
            Continue;
        for j := i + 1 to P.ControlCount - 1 do
          begin
            d := P.Controls[j];
            if (d.Align <> alNone) or (not d.Visible) then
                Continue;
            if Covered(c.BoundsRect, d.BoundsRect) then
                Result := Result + LineEnding + 'COVER ' + Path_ + c.Name + ' / ' +
                  d.Name;
          end;
      end;
  end;

var
  i: Integer;
  c: TControl;
begin
  Result := '';
  Walk(AForm, AForm.Name + '/');
  { A status bar that is shorter than its own font clips the glyphs. }
  for i := 0 to AForm.ControlCount - 1 do
    begin
      c := AForm.Controls[i];
      if c.ClassNameIs('TStatusBar') and c.Visible then
        if c.Height < (-c.Font.Height) + 6 then
            Result := Result + LineEnding + 'STATUSBAR height=' +
              IntToStr(c.Height) + ' font=' + IntToStr(c.Font.Height);
    end;
end;

function Demo_Utf8_Next(const S: string; var Index: Integer;
  out CodePoint: Cardinal): Boolean;
var
  b: Byte;
  n, k: Integer;
begin
  CodePoint := 0;
  if (Index < 1) or (Index > Length(S)) then
      Exit(False);
  b := Byte(S[Index]);
  if b < $80 then
    begin
      CodePoint := b;
      Inc(Index);
      Exit(True);
    end;
  if (b and $E0) = $C0 then
      n := 2
  else if (b and $F0) = $E0 then
      n := 3
  else if (b and $F8) = $F0 then
      n := 4
  else
    begin
      { Not a lead byte: report it and move one byte on, so a byte-level defect
        in the caller's data cannot turn into an infinite loop here. }
      CodePoint := b;
      Inc(Index);
      Exit(True);
    end;
  if Index + n - 1 > Length(S) then
    begin
      CodePoint := b;
      Inc(Index);
      Exit(True);
    end;
  CodePoint := b and ($7F shr n);
  for k := 1 to n - 1 do
    begin
      b := Byte(S[Index + k]);
      if (b and $C0) <> $80 then
        begin
          { Truncated sequence: same rule as above. }
          CodePoint := Byte(S[Index]);
          Inc(Index);
          Exit(True);
        end;
      CodePoint := (CodePoint shl 6) or (b and $3F);
    end;
  Inc(Index, n);
  Result := True;
end;

function Demo_Utf8_FromCodePoint(const CodePoint: Cardinal): string;
begin
  if CodePoint < $80 then
      Result := Chr(CodePoint)
  else if CodePoint < $800 then
      Result := Chr($C0 or (CodePoint shr 6)) + Chr($80 or (CodePoint and $3F))
  else if CodePoint < $10000 then
      Result := Chr($E0 or (CodePoint shr 12)) +
        Chr($80 or ((CodePoint shr 6) and $3F)) +
        Chr($80 or (CodePoint and $3F))
  else
      Result := Chr($F0 or (CodePoint shr 18)) +
        Chr($80 or ((CodePoint shr 12) and $3F)) +
        Chr($80 or ((CodePoint shr 6) and $3F)) +
        Chr($80 or (CodePoint and $3F));
end;

function Demo_Write_Layout_Log(AForm: TCustomForm): string;
var
  sl: TStringList;
begin
  Result := Demo_Layout_Audit(AForm);
  sl := TStringList.Create;
  try
    sl.Add(Format('%dx%d', [AForm.Width, AForm.Height]));
    if Result = '' then
        sl.Add('OK')
    else
        sl.Add(Trim(Result));
    sl.SaveToFile(Demo_File('layout', '.log'), TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

end.
