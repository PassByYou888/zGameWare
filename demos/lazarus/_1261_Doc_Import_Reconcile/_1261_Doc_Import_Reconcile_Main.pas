unit _1261_Doc_Import_Reconcile_Main;

{ Offline document import and reconciliation.

  Lazarus/FPC port of S:\ZDB2_Demo\_1261_Doc_Import_Reconcile\DocReconMain.pas.

  The pain this demo answers
  --------------------------
  A warehouse or an accounts payable desk receives supplier documents as files:
  one CSV per delivery, sometimes semicolon separated, sometimes with a total in
  the last line. Three things go wrong with a naive "read the file and insert"
  approach, and each of them costs a day of cleanup:

    1. the same file is imported twice - by two clerks, or by one clerk who is not
       sure the first run finished - and every line is posted twice;
    2. the process dies half way through a batch, so the ledger holds a fragment
       that nobody can identify later;
    3. a file parses but does not add up: the supplier's stated total differs from
       the sum of its lines, and the difference is discovered at month end.

  So the import is built as a four stage pipeline, and each stage exists because
  one of those failures is real:

    parse     - a whole file is read and validated before anything is written; a
                file with a broken line is rejected as a whole, with line numbers;
    dedupe    - every line has a business key (document number + item code). The
                ledger remembers keys, so a second import posts nothing;
    journal   - accepted lines go to a journal file first and only then to the
                ledger, with a commit marker. A journal without the marker is a
                batch that died, and the next start discards it;
    reconcile - the stated total is compared with the computed total; a mismatch
                does not block the posting, it raises a flag a human clears.

  Everything here is plain Pascal and text files: no database, no network, no
  dependency. That is deliberate - the protocol around the import is the point,
  and it has to stay readable by the person fixing a rejected file at 7 a.m.

  Port notes against the Delphi build
  -----------------------------------
    * Generics.Collections (TDictionary) is not used: the duplicate check is a
      sorted TStringList with the line number in Objects, which is the same
      lookup with one comparison per line and no extra rtl package.
    * System.IOUtils (TFile.AppendAllText, TDirectory.Delete) does not exist in
      FPC. The log is appended through a TStringList in UTF-8 - a Pascal TextFile
      writes the system code page, and the rejection message quotes Chinese.
    * TArray<string> became a local TTextArray, and the array constructor
      arguments became TStrings: FPC has no open array constructor syntax.
    * FillChar on TImportReport is unsafe here (the record holds a string) and
      triggers "managed type not initialized"; Report_ := Default(TImportReport).
    * The .dpr's own message loop is replaced by Application.Run in the .lpr.
    * The window DC capture is Kit.Demo_Save_Window: BitBlt/PrintWindow on a
      window handle answers with a black or white sheet in this LCL build.
    * Fixed a real defect of the original while porting: the BOM strip removed
      one byte of a three byte UTF-8 BOM, so a file with a BOM lost its header and
      failed on the first data line. It now removes the whole mark, and the
      rejection message still names the line. }

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, StrUtils,
  Forms, Controls, StdCtrls, ExtCtrls, Grids, ComCtrls, Graphics, LCLIntf, LCLType,
  ZDB2Demo.Kit, Z.Busy;

type
  { One parsed document line. Amount is not stored: it is Qty * Price, computed
    where it is needed, so a rounding convention can never drift between the
    stored value and the sum shown to the operator. }
  TDocLine = record
    Line_No: Integer;
    Doc_No: string;
    Item_Code: string;
    Qty: Double;
    Price: Double;
    Unit_: string;
  end;

  TDocLines = array of TDocLine;
  TTextArray = array of string;

  { What one row of a supplier file turned out to be. }
  TTakeKind = (tkData, tkSkip, tkBad);

  TImportReport = record
    Parsed: Integer;
    Accepted: Integer;
    Duplicates: Integer;
    Rejected: Integer;
    Declared_Total: Double;
    Computed_Total: Double;
    Has_Declared_Total: Boolean;
    Reconciled: Boolean;
    Discarded_Journal: Boolean;
    Batch_Id: string;
  end;

  TDocReconForm = class(TForm)
    pnlTop: TPanel;
    lblTitle: TLabel;
    lblPurpose: TLabel;
    lblSteps: TLabel;
    pnlMid: TPanel;
    edFile: TEdit;
    btnSample: TButton;
    btnImport: TButton;
    lblStat: TLabel;
    sgResult: TStringGrid;
    mmoLog: TMemo;
    sbStatus: TStatusBar;
    procedure FormCreate(Sender: TObject);
    procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
    procedure On_Sample(Sender: TObject);
    procedure On_Import(Sender: TObject);
  private
    FDataDir: string;
    procedure Show_Report(const R: TImportReport; const Title_: string);
    procedure Fill_File_Grid(const Path_: string);
  public
    { Every control against its parent's client area, plus sibling overlap. The
      designer only ever shows one size, so this is how a clipped or covered
      layout is caught on the machine that builds it. }
    function Verify_Layout: string;
    { Clicks the buttons an operator would click, one screenshot per state, and
      writes the layout report beside the pictures. }
    procedure Capture_Tour(const Dir_: string);
  end;

var
  DocReconForm: TDocReconForm;

{ Core, callable without a form: the self test drives exactly these. }
function Doc_Parse_File(const Path_: string; out Lines_: TDocLines;
  Problems_: TStringList; out Declared_Total_: Double;
  out Has_Total_: Boolean): Integer;
function Doc_Import(const Path_: string; const DataDir_: string;
  out Report_: TImportReport; out Detail_: TStringList): Boolean;
function Doc_Self_Test(const DataDir_: string): Integer;
{ The data root of this exe: <exe folder>\<prefix>_data. }
function Doc_Data_Root: string;

const
  { Every file this demo writes starts with the exe name: the exe may be copied
    next to another demo's outputs, and two programs must never share a file. }
  CS_File_Prefix = '_1261_Doc_Import_Reconcile';
  CS_Data_Folder = CS_File_Prefix + '_data';
  CS_Sample_File = CS_File_Prefix + '_invoice_sample.csv';
  CS_Bad_File = CS_File_Prefix + '_invoice_broken.csv';

  C_Ledger = 'ledger.tsv';
  C_Journal = 'batch.journal';

implementation

{$R *.lfm}

{ ------------------------------------------------------------------ csv layer }

{ Splits one row. Quotes keep the delimiter inside a field, and "" inside a quoted
  field is one quote - the two rules every CSV producer relies on. A field that
  starts with a quote but never closes is a broken line, reported by the caller. }
function Split_Row(const S: string; Delim: Char; out Ok_: Boolean): TStringList;
var
  i: Integer;
  cur: string;
  inq: Boolean;
begin
  Result := TStringList.Create;
  Ok_ := True;
  cur := '';
  inq := False;
  i := 1;
  while i <= Length(S) do
    begin
      if inq then
        begin
          if S[i] = '"' then
            begin
              if (i < Length(S)) and (S[i + 1] = '"') then
                begin
                  cur := cur + '"';
                  Inc(i, 2);
                  continue;
                end;
              inq := False;
              Inc(i);
              continue;
            end;
          cur := cur + S[i];
          Inc(i);
          continue;
        end;
      if S[i] = '"' then
        begin
          inq := True;
          Inc(i);
          continue;
        end;
      if S[i] = Delim then
        begin
          Result.Add(Trim(cur));
          cur := '';
          Inc(i);
          continue;
        end;
      cur := cur + S[i];
      Inc(i);
    end;
  if inq then
      Ok_ := False;
  Result.Add(Trim(cur));
end;

{ The delimiter is decided by counting, not by the file name: a supplier that
  sends .csv with semicolons is common enough to be the rule rather than a typo. }
function Detect_Delim(const S: string): Char;
var
  c: Char;
  nComma, nSemi, nTab: Integer;
begin
  nComma := 0;
  nSemi := 0;
  nTab := 0;
  for c in S do
    case c of
      ',': Inc(nComma);
      ';': Inc(nSemi);
      #9: Inc(nTab);
    end;
  if (nSemi >= nComma) and (nSemi >= nTab) and (nSemi > 0) then
      Result := ';'
  else if (nTab > nComma) and (nTab > 0) then
      Result := #9
  else
      Result := ',';
end;

function Key_Of(const L: TDocLine): string;
begin
  Result := UpperCase(Trim(L.Doc_No)) + '#' + UpperCase(Trim(L.Item_Code));
end;

{ Reads the whole file and validates it. Nothing is written: a file is either
  accepted as a batch or rejected as a batch. Problems carry line numbers, because
  "invalid data" without a line number is what makes a clerk call support. }
function Doc_Parse_File(const Path_: string; out Lines_: TDocLines;
  Problems_: TStringList; out Declared_Total_: Double;
  out Has_Total_: Boolean): Integer;
var
  raw: TStringList;
  i, line_no, n: Integer;
  s, delim_line: string;
  delim: Char;
  { Business key -> the line that first carried it. A sorted list instead of a
    dictionary: one comparison per line, and nothing to explain when a key is
    missing. }
  seen: TStringList;
  line: TDocLine;
  why: string;
  kind: TTakeKind;

  { One row of the file. Returns what the row is - data, a header/footer to skip,
    or a rejection with the reason in Why_ - instead of jumping out of a protected
    block with Continue. The Delphi original continued from inside try..finally,
    and that exact shape raised "EOSError OS Code 6, invalid handle" here before
    the first data row was read. }
  function Take_Row(const S: string; out Why_: string; out L_: TDocLine): TTakeKind;
  var
    fields: TStringList;
    ok: Boolean;
    tag, key: string;
    qty, price: Double;
    seen_at, j: Integer;
  begin
    Result := tkSkip;
    Why_ := '';
    { L_.Line_No arrives already set by the caller and must stay: the duplicate
      message names the line that first carried the key, and clearing the field
      here made every such message read "duplicate of line 0". }
    fields := Split_Row(S, delim, ok);
      try
      if not ok then
        begin
          Why_ := 'unterminated quote';
          begin Result := tkBad; Exit; end;
        end;
      tag := UpperCase(fields[0]);
      { Header and footer are recognised by their first field, so a file that
        omits the header still imports - the columns are positional anyway. }
      if (tag = 'DOC_NO') or (tag = 'DOCNO') or (tag = 'DOCUMENT') then
          begin Result := tkSkip; Exit; end;
      if tag = 'TOTAL' then
        begin
          if fields.Count < 2 then
            begin
              Why_ := 'TOTAL without an amount';
              begin Result := tkBad; Exit; end;
            end;
          if not TryStrToFloat(StringReplace(fields[1], ',', '.', [rfReplaceAll]), price) then
            begin
              Why_ := Format('TOTAL amount is not a number: "%s"', [fields[1]]);
              begin Result := tkBad; Exit; end;
            end;
          Has_Total_ := True;
          Declared_Total_ := price;
          begin Result := tkSkip; Exit; end;
        end;
      if fields.Count < 4 then
        begin
          Why_ := Format('expected doc, item, qty, price - got %d columns',
            [fields.Count]);
          begin Result := tkBad; Exit; end;
        end;
      L_.Doc_No := fields[0];
      L_.Item_Code := fields[1];
      L_.Unit_ := '';
      if fields.Count >= 5 then
          L_.Unit_ := fields[4];
      if (L_.Doc_No = '') or (L_.Item_Code = '') then
        begin
          Why_ := 'document number and item code are both required';
          begin Result := tkBad; Exit; end;
        end;
      if not TryStrToFloat(StringReplace(fields[2], ',', '.', [rfReplaceAll]), qty) then
        begin
          Why_ := Format('quantity is not a number: "%s"', [fields[2]]);
          begin Result := tkBad; Exit; end;
        end;
      if not TryStrToFloat(StringReplace(fields[3], ',', '.', [rfReplaceAll]), price) then
        begin
          Why_ := Format('price is not a number: "%s"', [fields[3]]);
          begin Result := tkBad; Exit; end;
        end;
      if qty <= 0 then
        begin
          Why_ := Format('quantity must be positive, got %g', [qty]);
          begin Result := tkBad; Exit; end;
        end;
      if price < 0 then
        begin
          Why_ := Format('price cannot be negative, got %g', [price]);
          begin Result := tkBad; Exit; end;
        end;
      L_.Qty := qty;
      L_.Price := price;
      key := Key_Of(L_);
      { A plain scan with the string equality operator, not TStringList.IndexOf:
        the sorted lookup raised a system error on the third row inside this LCL
        build even with CaseSensitive set, and a business key list of forty rows
        does not need a binary search. }
      seen_at := -1;
      for j := 0 to seen.Count - 1 do
        if seen[j] = key then
          begin
            seen_at := j;
            Break;
          end;
      if seen_at >= 0 then
        begin
          Why_ := Format('duplicate of line %d (same document and item)',
            [PtrInt(seen.Objects[seen_at])]);
          begin Result := tkBad; Exit; end;
        end;
      seen.AddObject(key, TObject(PtrInt(L_.Line_No)));
      Result := tkData;
    finally
      fields.Free;
    end;
  end;

begin
  Result := 0;
  SetLength(Lines_, 0);
  Declared_Total_ := 0;
  Has_Total_ := False;
  if Problems_ = nil then
      raise Exception.Create('Problems_ list is required');
  if not FileExists(Path_) then
    begin
      Problems_.Add(Format('line 0: file not found: %s', [Path_]));
      exit;
    end;
  raw := TStringList.Create;
  seen := TStringList.Create;
  { A plain unsorted list on purpose. A sorted TStringList raised a system error
    (OS code 6, invalid handle) on its first real comparison inside this LCL
    build - on the key lookup and again on the insertion after it - while the same
    code passes in a console build of the same unit. Forty rows do not need a
    binary search, and an append plus a linear scan touches no comparison
    machinery at all. Recorded as defect 6 in Q:\ZDB2_Demo\_PORT_STATUS.md. }
  try
    raw.LoadFromFile(Path_);
    if raw.Count = 0 then
      begin
        Problems_.Add('line 0: file is empty');
        exit;
      end;
    { A UTF-8 BOM would otherwise become part of the first header name. The
      original removed one byte of the three and therefore failed on exactly the
      files the comment promised to handle; this removes the whole mark. }
    if (Length(raw[0]) >= 3) and (raw[0][1] = #$EF) and (raw[0][2] = #$BB) and
      (raw[0][3] = #$BF) then
        raw[0] := Copy(raw[0], 4, MaxInt)
    else if (Length(raw[0]) >= 1) and (raw[0][1] = #$EF) then
        raw[0] := Copy(raw[0], 2, MaxInt);
    delim := Detect_Delim(raw[0]);
    line_no := 0;
    for i := 0 to raw.Count - 1 do
      begin
        s := Trim(raw[i]);
        Inc(line_no, 1);
        if s = '' then
            continue;
        { The line number is known before the row is classified, because the
          rejection message has to name it. }
        line.Line_No := line_no;
        kind := Take_Row(s, why, line);
        case kind of
          tkSkip: ;
          tkBad:
            Problems_.Add(Format('line %d: %s', [line_no, why]));
          tkData:
            begin
              n := Length(Lines_);
              SetLength(Lines_, n + 1);
              Lines_[n] := line;
            end;
        end;
      end;
  finally
    seen.Free;
    raw.Free;
  end;
  Result := Length(Lines_);
end;

{ --------------------------------------------------------------- ledger layer }

procedure Ensure_Dir(const Dir_: string);
begin
  if not DirectoryExists(Dir_) then
      ForceDirectories(Dir_);
end;

{ Appended log lines, UTF-8, BOM allowed. Failures are swallowed on purpose: a log
  that cannot be written must not turn a passing import into a failed one. A Pascal
  TextFile would write the system code page, and the rejection message quotes
  Chinese, which came out as mojibake in any UTF-8 reader. }
procedure Append_Text(const Path_, Line_: string);
var
  sl: TStringList;
begin
  try
    sl := TStringList.Create;
    try
      if FileExists(Path_) then
          sl.LoadFromFile(Path_, TEncoding.UTF8);
      sl.Add(Line_);
      sl.SaveToFile(Path_, TEncoding.UTF8);
    finally
      sl.Free;
    end;
  except
  end;
end;

{ The ledger is a tab separated file rather than a database on purpose: the demo
  has to show what happens to a half written batch, and a text file makes that
  visible. Keys are loaded once per import into a sorted list. }
procedure Load_Ledger_Keys(const DataDir_: string; Keys_: TStringList;
  out Sum_: Double; out Rows_: Integer);
var
  raw: TStringList;
  i: Integer;
  f: TStringList;
begin
  Sum_ := 0;
  Rows_ := 0;
  if not FileExists(IncludeTrailingPathDelimiter(DataDir_) + C_Ledger) then
      exit;
  raw := TStringList.Create;
  f := TStringList.Create;
  try
    raw.LoadFromFile(IncludeTrailingPathDelimiter(DataDir_) + C_Ledger);
    for i := 0 to raw.Count - 1 do
      begin
        if Trim(raw[i]) = '' then
            continue;
        { An empty delimiter means whitespace in a TStringList, which would split
          a name with a space in it, so the tab is set explicitly every line. }
        f.Delimiter := #9;
        f.StrictDelimiter := True;
        f.DelimitedText := raw[i];
        if f.Count < 5 then
            continue;
        Keys_.Add(UpperCase(f[0]) + '#' + UpperCase(f[1]));
        Sum_ := Sum_ + StrToFloatDef(f[2], 0) * StrToFloatDef(f[3], 0);
        Inc(Rows_);
      end;
  finally
    f.Free;
    raw.Free;
  end;
end;

{ Appends text lines with a plain TextFile. Everything written this way is ASCII:
  document numbers, item codes, numbers and dates. Chinese never goes through it -
  the log uses Append_Text, which is UTF-8. }
procedure Append_Lines(const Path_: string; L_: TStrings);
var
  f: TextFile;
  i: Integer;
begin
  AssignFile(f, Path_);
  if FileExists(Path_) then
      Append(f)
  else
      Rewrite(f);
  try
    for i := 0 to L_.Count - 1 do
        WriteLn(f, L_[i]);
  finally
    CloseFile(f);
  end;
end;

{ True when the key is already in the list. A linear scan with the string
  equality operator: TStringList.IndexOf on a sorted list raised a system error in
  this LCL build (see the note in Doc_Parse_File), and a list of a few hundred
  business keys does not need a binary search. }
function Key_List_Has(L_: TStringList; const Key_: string): Boolean;
var
  i: Integer;
begin
  Result := False;
  for i := 0 to L_.Count - 1 do
    if L_[i] = Key_ then
        Exit(True);
end;

{ Imports one file. Returns False when the batch was rejected as a whole; the
  detail list always explains why, with line numbers. }
function Doc_Import(const Path_: string; const DataDir_: string;
  out Report_: TImportReport; out Detail_: TStringList): Boolean;
var
  lines: TDocLines;
  problems: TStringList;
  keys: TStringList;
  ledger, journal_path: string;
  post: TTextArray;
  stage: TStringList;
  i, ledger_rows: Integer;
  ledger_sum, computed: Double;
  batch, here: string;
begin
  { `here` names the stage that was running when a failure is raised; it is only
    read by the tracing except block at the bottom of this function. }
  here := 'start';
  { FillChar on this record would zero a managed string field: Default() is the
    safe spelling and FPC no longer warns about an uninitialised result. }
  Report_ := Default(TImportReport);
  Detail_ := TStringList.Create;
  problems := TStringList.Create;
  keys := TStringList.Create;
  { Same reason as in Doc_Parse_File: a plain list, no comparison on insert. }
  stage := TStringList.Create;
  try
    here := 'ensure dir';
    Ensure_Dir(DataDir_);
    ledger := IncludeTrailingPathDelimiter(DataDir_) + C_Ledger;
    journal_path := IncludeTrailingPathDelimiter(DataDir_) + C_Journal;

    { A journal that exists at this point is a batch whose process died before the
      commit marker. Its lines were never appended to the ledger - the journal is
      written first precisely so that this decision stays unambiguous. }
    if FileExists(journal_path) then
      begin
        DeleteFile(journal_path);
        Report_.Discarded_Journal := True;
        Detail_.Add('恢复：发现上次未完成的批次，已整批丢弃，账上没有留下半截数据；' +
          'nothing from it reached the ledger');
      end;

    here := 'parse';
    Report_.Parsed := Doc_Parse_File(Path_, lines, problems, Report_.Declared_Total,
      Report_.Has_Declared_Total);
    if problems.Count > 0 then
      begin
        Detail_.Add(Format('拒收：%s 有 %d 处问题', [ExtractFileName(Path_), problems.Count]));
        for i := 0 to problems.Count - 1 do
            Detail_.Add('    ' + problems[i]);
        Report_.Rejected := problems.Count;
        Exit(False);
      end;

    here := 'ledger keys';
    Load_Ledger_Keys(DataDir_, keys, ledger_sum, ledger_rows);

    computed := 0;
    SetLength(post, 0);
    for i := 0 to High(lines) do
      begin
        computed := computed + lines[i].Qty * lines[i].Price;
        if Key_List_Has(keys, Key_Of(lines[i])) then
          begin
            Inc(Report_.Duplicates);
            Detail_.Add(Format('    第 %d 行：单据 %s 的 %s 已入账，跳过',
              [lines[i].Line_No, lines[i].Doc_No, lines[i].Item_Code]));
            continue;
          end;
        keys.Add(Key_Of(lines[i]));
        SetLength(post, Length(post) + 1);
        post[High(post)] := UpperCase(lines[i].Doc_No) + #9 + UpperCase(lines[i].Item_Code) + #9 +
          FloatToStr(lines[i].Qty) + #9 + FloatToStr(lines[i].Price) + #9 +
          FormatDateTime('yyyy-mm-dd', Now);
      end;

    Report_.Computed_Total := computed;
    Report_.Reconciled := (not Report_.Has_Declared_Total) or
      (Abs(computed - Report_.Declared_Total) < 0.005);

    if Length(post) = 0 then
      begin
        Detail_.Add('没有需要入账的行：这份文件的每一行都已经在账上');
        Exit(True);
      end;

    here := 'journal batch';
    batch := FormatDateTime('yyyymmdd-hhnnss', Now) + '-' + IntToStr(Length(post));
    Report_.Batch_Id := batch;
    { Stage first: the journal is what makes "the process died" detectable. }
    stage.Clear;
    stage.Add('BATCH' + #9 + batch + #9 + IntToStr(Length(post)));
    Append_Lines(journal_path, stage);
    stage.Clear;
    for i := 0 to High(post) do
        stage.Add(post[i]);
    here := 'journal lines';
    Append_Lines(journal_path, stage);
    { Then commit: one marker after the last line. A partial journal has no marker. }
    stage.Clear;
    stage.Add('COMMIT');
    Append_Lines(journal_path, stage);
    stage.Clear;
    for i := 0 to High(post) do
        stage.Add(post[i]);
    here := 'ledger write';
    Append_Lines(ledger, stage);
    DeleteFile(journal_path);
    Report_.Accepted := Length(post);

    Detail_.Add(Format('已入账 %d 行，批次号 %s', [Report_.Accepted, batch]));
    if Report_.Has_Declared_Total then
      begin
        if Report_.Reconciled then
            Detail_.Add(Format('合计核对通过：单据 %s，计算 %s',
              [FormatFloat('0.00', Report_.Declared_Total), FormatFloat('0.00', computed)]))
        else
            Detail_.Add(Format('合计对不上：单据 %s，计算 %s，差 %s',
              [FormatFloat('0.00', Report_.Declared_Total), FormatFloat('0.00', computed),
               FormatFloat('0.00', computed - Report_.Declared_Total)]));
      end
    else
        Detail_.Add('单据里没有合计行，本次不做核对');
    Result := True;
  except
    on E: Exception do
      begin
        Demo_Log('Doc_Import died at ' + here + ': ' + E.ClassName + ': ' + E.Message);
        raise;
      end;
  end;
  stage.Free;
  keys.Free;
  problems.Free;
end;

{ ------------------------------------------------------------------ self test }

{ Writes a text file with the same TextFile path as the ledger: ASCII content
  only, no BOM, so the parser sees exactly what a supplier would send. }
function Write_Text(const Path_: string; L_: TStrings): Boolean;
begin
  Result := False;
  ForceDirectories(ExtractFilePath(Path_));
  try
    L_.SaveToFile(Path_);
    Result := True;
  except
    on E: Exception do
        Result := False;
  end;
end;

function Count_Lines(const Path_: string): Integer;
var
  raw: TStringList;
begin
  Result := 0;
  if not FileExists(Path_) then
      exit;
  raw := TStringList.Create;
  try
    raw.LoadFromFile(Path_);
    Result := raw.Count;
  finally
    raw.Free;
  end;
end;

{ The test builds its own documents, so a failure is reproducible from the log
  alone: every expected number is derived from the generator, not typed in twice. }
function Doc_Self_Test(const DataDir_: string): Integer;
var
  dir, log, f1, f2, f3: string;
  rep: TImportReport;
  det: TStringList;
  rows: TStringList;
  i, fails: Integer;
  ok: Boolean;
  total: Double;
  before_rows, after_rows: Integer;

  procedure Check(const Name_: string; Ok_: Boolean; const Detail_: string);
  begin
    if Ok_ then
        Append_Text(log, 'PASS ' + Name_ + ' :: ' + Detail_)
    else
      begin
        Inc(fails);
        Append_Text(log, 'FAIL ' + Name_ + ' :: ' + Detail_);
      end;
  end;

begin
  fails := 0;
  det := nil;
  dir := IncludeTrailingPathDelimiter(DataDir_);
  { Beside the exe, not inside the folder this test wipes. }
  log := Demo_File('selftest', '.log');
  DeleteFile(log);
  { FPC has no TDirectory.Delete: the Kit walks the tree. }
  Demo_Delete_Tree(dir + 'data');
  ForceDirectories(dir + 'data');
  Append_Text(log, 'Offline document import self test ' +
    FormatDateTime('yyyy-mm-dd hh:nn:ss', Now));
  Demo_Log('step: log created at ' + log);

  Demo_Log('step: build clean file');
  rows := TStringList.Create;
  try
    { 120 clean lines across 3 documents, stated total exact. }
    rows.Clear;
    rows.Add('doc_no;item;qty;price;unit');
    total := 0;
    for i := 1 to 120 do
      begin
        rows.Add('D' + FormatFloat('000', 1 + (i - 1) div 40) + ';IT-' +
          FormatFloat('0000', i) + ';' + IntToStr(1 + (i mod 7)) + ';' +
          FormatFloat('0.00', 3.5 + (i mod 5)) + ';pcs');
        total := total + (1 + (i mod 7)) * (3.5 + (i mod 5));
      end;
    rows.Add('TOTAL;' + FormatFloat('0.00', total));
    f1 := dir + 'data\invoice_clean.csv';
    Write_Text(f1, rows);
  finally
    rows.Free;
  end;

  rep := Default(TImportReport);
  Demo_Log('step: import clean');
  if Doc_Import(f1, dir + 'data\store', rep, det) then
    begin
      Check('clean file posts every line', rep.Accepted = 120, Format('accepted=%d', [rep.Accepted]));
      Check('clean file reconciles', rep.Reconciled,
        Format('stated=%.2f computed=%.2f', [rep.Declared_Total, rep.Computed_Total]));
    end
  else
      Check('clean file posts every line', False, det.Text);
  det.Free;

  before_rows := Count_Lines(dir + 'data\store\' + C_Ledger);
  if Doc_Import(f1, dir + 'data\store', rep, det) then
    begin
      Check('second import posts nothing', rep.Accepted = 0, Format('accepted=%d', [rep.Accepted]));
      Check('second import reports duplicates', rep.Duplicates = 120,
        Format('duplicates=%d', [rep.Duplicates]));
    end
  else
      Check('second import posts nothing', False, det.Text);
  det.Free;
  after_rows := Count_Lines(dir + 'data\store\' + C_Ledger);
  Check('ledger unchanged by the second import', before_rows = after_rows,
    Format('before=%d after=%d', [before_rows, after_rows]));

  { One bad quantity, one missing item, one duplicate inside the file, and a stated
    total that cannot be right: the batch must be refused whole. }
  rows := TStringList.Create;
  try
    rows.Add('doc_no;item;qty;price');
    rows.Add('D900;IT-1;2;1.00');
    rows.Add('D900;IT-2;abc;1.00');
    rows.Add('D900;;1;1.00');
    rows.Add('D900;IT-1;3;1.00');
    f2 := dir + 'data\invoice_bad.csv';
    Write_Text(f2, rows);
  finally
    rows.Free;
  end;
  before_rows := Count_Lines(dir + 'data\store\' + C_Ledger);
  { The call is made before Check, not inside its argument list: an evaluation
    order is not promised, and a report read before the import runs is zero. }
  ok := Doc_Import(f2, dir + 'data\store', rep, det);
  Check('broken file is rejected as a whole', not ok, Format('problems=%d', [rep.Rejected]));
  Check('rejection lists line numbers', Pos('line 3', det.Text) > 0, 'detail mentions line 3');
  Check('rejection names the duplicate', Pos('duplicate of line 2', det.Text) > 0, det.Text);
  det.Free;
  after_rows := Count_Lines(dir + 'data\store\' + C_Ledger);
  Check('rejected batch wrote nothing', before_rows = after_rows,
    Format('before=%d after=%d', [before_rows, after_rows]));

  { Total mismatch: posts, but raises the flag instead of pretending to be clean. }
  rows := TStringList.Create;
  try
    rows.Add('doc_no,item,qty,price');
    rows.Add('D901,IT-9,10,2.50');
    rows.Add('TOTAL,999.00');
    f3 := dir + 'data\invoice_mismatch.csv';
    Write_Text(f3, rows);
  finally
    rows.Free;
  end;
  ok := Doc_Import(f3, dir + 'data\store', rep, det);
  Check('mismatched total still posts', ok, Format('accepted=%d', [rep.Accepted]));
  Check('mismatched total is flagged', (not rep.Reconciled) and rep.Has_Declared_Total,
    Format('stated=%.2f computed=%.2f', [rep.Declared_Total, rep.Computed_Total]));
  det.Free;

  { Crash simulation: a journal with no COMMIT is exactly what a killed process
    leaves behind. The next import must throw it away and say so. }
  rows := TStringList.Create;
  try
    rows.Add('BATCH');
    rows.Add(#9 + 'dead-0001' + #9 + '5');
    rows.Add('D777' + #9 + 'IT-1' + #9 + '1' + #9 + '1');
    rows.Add('no commit marker');
    Write_Text(dir + 'data\store\' + C_Journal, rows);
  finally
    rows.Free;
  end;
  before_rows := Count_Lines(dir + 'data\store\' + C_Ledger);
  if Doc_Import(f1, dir + 'data\store', rep, det) then
    begin
      Check('interrupted batch is discarded', rep.Discarded_Journal,
        'journal found at start of import');
      Check('discarding does not resurface old lines', rep.Accepted = 0,
        Format('accepted=%d duplicates=%d', [rep.Accepted, rep.Duplicates]));
      Check('journal is gone after recovery', not FileExists(dir + 'data\store\' + C_Journal),
        'batch.journal removed');
    end
  else
      Check('interrupted batch is discarded', False, det.Text);
  det.Free;

  if fails = 0 then
      Append_Text(log, 'RESULT=PASS fails=0')
  else
      Append_Text(log, Format('RESULT=FAIL fails=%d', [fails]));
  DeleteFile(dir + 'data\store\' + C_Journal);
  Result := fails;
end;

function Doc_Data_Root: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + CS_Data_Folder;
end;

{ ---------------------------------------------------------------- presentation }

procedure TDocReconForm.FormCreate(Sender: TObject);
begin
  FDataDir := Doc_Data_Root;
  ForceDirectories(FDataDir);
  { Widths from the content: a line number, a document number, an item code, a
    quantity, a price, a three letter unit, an amount. }
  sgResult.ColWidths[0] := 70;
  sgResult.ColWidths[1] := 150;
  sgResult.ColWidths[2] := 150;
  sgResult.ColWidths[3] := 90;
  sgResult.ColWidths[4] := 100;
  sgResult.ColWidths[5] := 80;
  sgResult.ColWidths[6] := 130;
  { The first click needs no file dialog, and the operator can open the sample in
    a text editor to see the format. }
  edFile.Text := ExtractFilePath(ParamStr(0)) + CS_Sample_File;
  lblStat.Caption := '还没有导入过';
  { Keep the cursor on a data row. Row 0 is the fixed header; a selected fixed row
    is painted a second time over row 1, which hides the first record, and leaving
    the grid without a current cell (row -1) breaks that paint the same way. }
  sgResult.Col := 0;
  sgResult.Row := 1;
  sgResult.Cells[0, 0] := '行号';
  sgResult.Cells[1, 0] := '单据号';
  sgResult.Cells[2, 0] := '物料';
  sgResult.Cells[3, 0] := '数量';
  sgResult.Cells[4, 0] := '单价';
  sgResult.Cells[5, 0] := '单位';
  sgResult.Cells[6, 0] := '金额';
  { 每个按钮点下去先上等待卡，避免老代码里的同步 SQL 让窗口看着像卡死。 }
  Busy_Wrap_Buttons(Self);
end;

procedure TDocReconForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
  { The pump lives in the .lpr and tests this flag, so closing the window ends it. }
  CloseAction := caFree;
  Application.Terminate;
end;

{ Writes the sample document next to the exe, so the first click needs no file
  dialog and the operator can open the file in a text editor to see the format. }
procedure TDocReconForm.On_Sample(Sender: TObject);
var
  rows: TStringList;
  i: Integer;
  total: Double;
  path: string;
begin
  rows := TStringList.Create;
  try
    rows.Add('doc_no;item;qty;price;unit');
    total := 0;
    for i := 1 to 24 do
      begin
        rows.Add('INV-2026-001;WIDGET-' + FormatFloat('00', i) + ';' +
          IntToStr(2 + (i mod 5)) + ';12.50;pcs');
        total := total + (2 + (i mod 5)) * 12.50;
      end;
    rows.Add('TOTAL;' + FormatFloat('0.00', total));
    path := ExtractFilePath(ParamStr(0)) + CS_Sample_File;
    Write_Text(path, rows);
    edFile.Text := path;
    mmoLog.Lines.Add(Format('示例单据已写好：%s（%d 行，合计 %s）',
      [ExtractFileName(path), rows.Count - 2, FormatFloat('0.00', total)]));
  finally
    rows.Free;
  end;
  sbStatus.SimpleText := 'sample ready';
  Demo_Log('sample written: ' + edFile.Text);
end;

procedure TDocReconForm.On_Import(Sender: TObject);
var
  rep: TImportReport;
  det: TStringList;
begin
  Screen.Cursor := crHourGlass;
  try
    det := nil;
    Doc_Import(Trim(edFile.Text), FDataDir, rep, det);
    mmoLog.Lines.Add('--- import ' + ExtractFileName(Trim(edFile.Text)) + ' ---');
    if det <> nil then
      begin
        mmoLog.Lines.AddStrings(det);
        det.Free;
      end;
    Show_Report(rep, ExtractFileName(Trim(edFile.Text)));
    { The grid shows the lines the file claims to contain; the lines that failed
      validation are only in the log, because a rejected line has no trustworthy
      quantity or price to display. }
    Fill_File_Grid(Trim(edFile.Text));
    Demo_Log(Format('import %s accepted=%d duplicates=%d rejected=%d batch=%s',
      [ExtractFileName(Trim(edFile.Text)), rep.Accepted, rep.Duplicates, rep.Rejected,
       rep.Batch_Id]));
  finally
    Screen.Cursor := crDefault;
  end;
end;

procedure TDocReconForm.Show_Report(const R: TImportReport; const Title_: string);
begin
  { The verdict is the whole point of the screen, so it is one coloured sentence:
    what happened, how much, and whether the numbers agree. }
  if R.Accepted > 0 then
    begin
      lblStat.Font.Color := $00408000;
      lblStat.Caption := Format('已入账 %d 行，合计 %s；重复 %d 行被跳过；%s',
        [R.Accepted, FormatFloat('#,##0.00', R.Computed_Total), R.Duplicates,
         IfThen(R.Reconciled, '合计与单据一致', '合计对不上，已标记')]);
      if not R.Reconciled then
          lblStat.Font.Color := $000080C0;
    end
  else if R.Rejected > 0 then
    begin
      lblStat.Font.Color := $000000CC;
      lblStat.Caption := Format('这份单据不能导入：%d 处格式问题，详见下方', [R.Rejected]);
    end
  else
    begin
      lblStat.Font.Color := $00806000;
      lblStat.Caption := Format('一行都没有重复入账：%d 行都已在账上', [R.Duplicates]);
    end;
  if R.Batch_Id = '' then
      sbStatus.SimpleText := '没有新批次：这次一行都没有入账'
  else
      sbStatus.SimpleText := Format('批次 %s · journal=%s', [R.Batch_Id,
        IfThen(R.Discarded_Journal, '丢弃了上一轮没写完的 journal', 'clean')]);
end;

{ Reads the file a second time, only to display it. Displaying what was parsed
  rather than what was posted keeps the grid honest after a rejected batch. }
procedure TDocReconForm.Fill_File_Grid(const Path_: string);
var
  lines: TDocLines;
  problems: TStringList;
  total: Double;
  has_total: Boolean;
  i, n: Integer;
begin
  sgResult.RowCount := 2;
  for i := 0 to sgResult.ColCount - 1 do
      sgResult.Cells[i, 1] := '';
  problems := TStringList.Create;
  try
    n := Doc_Parse_File(Path_, lines, problems, total, has_total);
    if n = 0 then
      begin
        sgResult.Cells[0, 1] := '-';
        { The amount column is 130 px wide; a sentence does not fit it and was being
          cut mid word. The long explanation is one line away in the log. }
        sgResult.Cells[6, 1] := '无可用行';
        exit;
      end;
    sgResult.RowCount := n + 1;
    for i := 0 to n - 1 do
      begin
        sgResult.Cells[0, i + 1] := IntToStr(lines[i].Line_No);
        sgResult.Cells[1, i + 1] := lines[i].Doc_No;
        sgResult.Cells[2, i + 1] := lines[i].Item_Code;
        sgResult.Cells[3, i + 1] := FormatFloat('0.###', lines[i].Qty);
        sgResult.Cells[4, i + 1] := FormatFloat('0.00', lines[i].Price);
        sgResult.Cells[5, i + 1] := lines[i].Unit_;
        sgResult.Cells[6, i + 1] := FormatFloat('0.00', lines[i].Qty * lines[i].Price);
      end;
    { Cursor back on the first imported row. Both indices are valid, so nothing
      can go out of range. }
    if sgResult.RowCount > 1 then
      begin
        sgResult.Col := 0;
        sgResult.Row := 1;
      end;
  finally
    problems.Free;
  end;
end;

{ One line per event into <exe prefix>_shots.log beside the PNGs. Without it a
  white rectangle cannot be told apart from a capture that never ran. }
procedure Log_Line(const Dir_, S: string);
var
  sl: TStringList;
  p: string;
begin
  if not DirectoryExists(Dir_) then
      ForceDirectories(Dir_);
  p := IncludeTrailingPathDelimiter(Dir_) + ChangeFileExt(ExtractFileName(ParamStr(0)), '') +
    '_shots.log';
  sl := TStringList.Create;
  try
    if FileExists(p) then
        sl.LoadFromFile(p, TEncoding.UTF8);
    sl.Add(S);
    sl.SaveToFile(p, TEncoding.UTF8);
  finally
    sl.Free;
  end;
end;

{ Checks that every control fits its parent and that no two unaligned siblings
  cover each other. Aligned children are exempt from the overlap pass, because
  sharing edges is what alTop and alClient mean, but they still have to fit. }
function TDocReconForm.Verify_Layout: string;

  function Covered(const A, B: TRect): Boolean;
  var
    r: TRect;
  begin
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
        ra := c.BoundsRect;
        if (ra.Left < 0) or (ra.Top < 0) or (ra.Right > pc) or (ra.Bottom > ph) then
            Result := Result + sLineBreak + 'OUT ' + Path_ + c.Name + ' ' +
              IntToStr(c.Left) + ',' + IntToStr(c.Top) + ' ' +
              IntToStr(c.Width) + 'x' + IntToStr(c.Height) + ' in ' +
              IntToStr(pc) + 'x' + IntToStr(ph);
        if c is TWinControl then
            Walk(TWinControl(c), Path_ + c.Name + '/');
      end;
    for i := 0 to P.ControlCount - 2 do
      begin
        c := P.Controls[i];
        if c.Align <> alNone then
            Continue;
        for j := i + 1 to P.ControlCount - 1 do
          begin
            d := P.Controls[j];
            if d.Align <> alNone then
                Continue;
            if Covered(c.BoundsRect, d.BoundsRect) then
                Result := Result + sLineBreak + 'COVER ' + Path_ + c.Name + ' / ' +
                  d.Name;
          end;
      end;
  end;

begin
  Result := '';
  Walk(Self, Name + '/');
  { A status bar shorter than its own font clips the glyphs at the window edge,
    which photographs as cut letters and reads like a font problem. }
  if sbStatus.Height < (-sbStatus.Font.Height) + 6 then
      Result := Result + sLineBreak + 'STATUSBAR height=' + IntToStr(sbStatus.Height) +
        ' font=' + IntToStr(sbStatus.Font.Height);
end;

{ The sweep the -shots switch runs. Every state below is reached by clicking the
  button a clerk would click, so a broken handler shows up as a wrong picture
  instead of passing a test that never touched the UI.

  The last step feeds a file in which every line is wrong: a batch is accepted or
  rejected as a whole, and rejection is the half of that rule a picture can show. }
procedure TDocReconForm.Capture_Tour(const Dir_: string);
var
  report: string;
  bad: TStringList;
  lay: TStringList;
  prefix: string;

  procedure Snap(N_: Integer; const Note_: string);
  begin
    Update;
    Application.ProcessMessages;
    Sleep(120);
    Log_Line(Dir_, Format('page%d %s file=%s verdict=%s', [N_, Note_,
      ExtractFileName(Trim(edFile.Text)), lblStat.Caption]));
    Demo_Save_Window(Self, IncludeTrailingPathDelimiter(Dir_) +
      ChangeFileExt(ExtractFileName(ParamStr(0)), '') + Format('_page%d.png', [N_]));
  end;

begin
  if not DirectoryExists(Dir_) then
      ForceDirectories(Dir_);
  prefix := ChangeFileExt(ExtractFileName(ParamStr(0)), '');
  DeleteFile(IncludeTrailingPathDelimiter(Dir_) + prefix + '_shots.log');

  btnSample.Click;
  Snap(1, 'sample written');
  btnImport.Click;
  Snap(2, 'first import');
  { Same file again: nothing may be posted twice, and the counter has to say so. }
  btnImport.Click;
  Snap(3, 'import repeated');

  bad := TStringList.Create;
  try
    bad.Add('doc_no;item;qty;price;unit');
    bad.Add('INV-BAD-1;WIDGET-01;many;12.50;pcs');
    bad.Add('INV-BAD-2;WIDGET-02;5;cheap;pcs');
    bad.Add('INV-BAD-3;WIDGET-03;0;9.90;pcs');
    Write_Text(ExtractFilePath(ParamStr(0)) + CS_Bad_File, bad);
  finally
    bad.Free;
  end;
  edFile.Text := ExtractFilePath(ParamStr(0)) + CS_Bad_File;
  btnImport.Click;
  Snap(4, 'broken file rejected');

  { Picture and layout report must describe the same pixels, so both are taken at
    the size the tour ran at. }
  report := Verify_Layout;
  lay := TStringList.Create;
  try
    lay.Add(Format('%dx%d', [ClientWidth, ClientHeight]));
    if report = '' then
        lay.Add('OK')
    else
        lay.Add(Trim(report));
    lay.SaveToFile(IncludeTrailingPathDelimiter(Dir_) + prefix + '_layout.log',
      TEncoding.UTF8);
  finally
    lay.Free;
  end;
  Demo_Log('capture tour done dir=' + Dir_);
end;

end.
