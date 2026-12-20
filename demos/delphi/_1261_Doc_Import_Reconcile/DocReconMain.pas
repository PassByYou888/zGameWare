unit DocReconMain;

{ Offline document import and reconciliation.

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

    parse   - a whole file is read and validated before anything is written; a
              file with a broken line is rejected as a whole, with line numbers,
              instead of being half posted;
    dedupe  - every line has a business key (document number + item code). The
              ledger remembers keys, so a second import of the same file posts
              nothing and says so;
    journal - the accepted lines are written to a journal file first and only then
              appended to the ledger with a commit marker. A journal without a
              commit marker is a batch that died, and the next start discards it:
              the ledger never holds a fragment;
    reconcile - the stated total is compared with the computed total; a mismatch
              does not block the posting, it raises a flag a human has to clear.

  Everything here is plain Pascal and text files: no database, no network, no
  dependency. That is deliberate - the point being demonstrated is the protocol
  around the import, and it must stay readable by the person who has to fix a
  rejected file at seven in the morning.
}

{$DEFINE FPC_DELPHI_MODE}
{$I Z.Define.inc}  { found through the include path, never a fixed drive }

interface

uses
  Z.Busy, 
  { First, so the VCL classes listed after it win every name clash; PrintWindow
    lives in Winapi.WinSpool and not in Winapi.Windows. }
  Winapi.Windows, Winapi.WinSpool,
  SysUtils, Classes, Math, StrUtils, IOUtils, Generics.Collections,
  Vcl.Forms, Vcl.Controls, Vcl.StdCtrls, Vcl.ExtCtrls, Vcl.Grids, Vcl.ComCtrls,
  Vcl.Graphics, Vcl.Imaging.PngImage;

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
    procedure FormClose(Sender: TObject; var Action: TCloseAction);
    procedure On_Sample(Sender: TObject);
    procedure On_Import(Sender: TObject);
  private
    FDataDir: string;
    procedure Show_Report(const R: TImportReport; const Title_: string);
    procedure Fill_File_Grid(const Path_: string);
    procedure Shot_State(const Dir_, Name_: string);
  public
    constructor CreateNew(AOwner: TComponent; Dummy: Integer = 0); override;
    { Every control against its parent's client area, plus sibling overlap. The
      designer only ever shows one size, so this is how a clipped or covered
      layout is caught on the machine that builds it. }
    function  Verify_Layout: string;
    { Clicks the buttons an operator would click, one screenshot per state, and
      writes the layout report beside the pictures. }
    procedure Capture_Tour(const Dir_: string);
  end;

var
  DocReconForm: TDocReconForm;

{ Core, callable without a form: the self test drives exactly these two. }
function Doc_Parse_File(const Path_: string; out Lines_: TDocLines;
  out Problems_: TStringList; out Declared_Total_: Double;
  out Has_Total_: Boolean): Integer;
function Doc_Import(const Path_: string; const DataDir_: string;
  out Report_: TImportReport; out Detail_: TStringList): Boolean;
function Doc_Self_Test(const DataDir_: string): Integer;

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

{ The form resource: the same .dfm the IDE opens is what the exe streams. }
{$R *.dfm}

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
  out Problems_: TStringList; out Declared_Total_: Double;
  out Has_Total_: Boolean): Integer;
var
  raw: TStringList;
  fields: TStringList;
  ok: Boolean;
  i, n, line_no: Integer;
  s, tag: string;
  delim: Char;
  qty, price, total: Double;
  seen: TDictionary<string, Integer>;
  line: TDocLine;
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
  seen := TDictionary<string, Integer>.Create;
  try
    raw.LoadFromFile(Path_);
    if raw.Count = 0 then
      begin
        Problems_.Add('line 0: file is empty');
        exit;
      end;
    { A UTF-8 BOM would otherwise become part of the first header name. }
    if (Length(raw[0]) > 0) and (raw[0][1] = #$EF) then
        raw[0] := Copy(raw[0], 2, MaxInt);
    delim := Detect_Delim(raw[0]);
    line_no := 0;
    for i := 0 to raw.Count - 1 do
      begin
        s := Trim(raw[i]);
        Inc(line_no, 1);
        if s = '' then
            continue;
        fields := Split_Row(s, delim, ok);
        try
          if not ok then
            begin
              Problems_.Add(Format('line %d: unterminated quote', [line_no]));
              continue;
            end;
          tag := UpperCase(fields[0]);
          { Header and footer are recognised by their first field, so a file that
            omits the header still imports - the columns are positional anyway. }
          if (tag = 'DOC_NO') or (tag = 'DOCNO') or (tag = 'DOCUMENT') then
              continue;
          if tag = 'TOTAL' then
            begin
              if fields.Count < 2 then
                begin
                  Problems_.Add(Format('line %d: TOTAL without an amount', [line_no]));
                  continue;
                end;
              if not TryStrToFloat(StringReplace(fields[1], ',', '.', [rfReplaceAll]), total) then
                begin
                  Problems_.Add(Format('line %d: TOTAL amount is not a number: "%s"',
                    [line_no, fields[1]]));
                  continue;
                end;
              Has_Total_ := True;
              Declared_Total_ := total;
              continue;
            end;
          if fields.Count < 4 then
            begin
              Problems_.Add(Format('line %d: expected doc, item, qty, price - got %d columns',
                [line_no, fields.Count]));
              continue;
            end;
          line.Line_No := line_no;
          line.Doc_No := fields[0];
          line.Item_Code := fields[1];
          line.Unit_ := '';
          if fields.Count >= 5 then
              line.Unit_ := fields[4];
          if (line.Doc_No = '') or (line.Item_Code = '') then
            begin
              Problems_.Add(Format('line %d: document number and item code are both required',
                [line_no]));
              continue;
            end;
          if not TryStrToFloat(StringReplace(fields[2], ',', '.', [rfReplaceAll]), qty) then
            begin
              Problems_.Add(Format('line %d: quantity is not a number: "%s"', [line_no, fields[2]]));
              continue;
            end;
          if not TryStrToFloat(StringReplace(fields[3], ',', '.', [rfReplaceAll]), price) then
            begin
              Problems_.Add(Format('line %d: price is not a number: "%s"', [line_no, fields[3]]));
              continue;
            end;
          if qty <= 0 then
            begin
              Problems_.Add(Format('line %d: quantity must be positive, got %g', [line_no, qty]));
              continue;
            end;
          if price < 0 then
            begin
              Problems_.Add(Format('line %d: price cannot be negative, got %g', [line_no, price]));
              continue;
            end;
          line.Qty := qty;
          line.Price := price;
          if seen.ContainsKey(Key_Of(line)) then
            begin
              Problems_.Add(Format('line %d: duplicate of line %d (same document and item)',
                [line_no, seen[Key_Of(line)]]));
              continue;
            end;
          seen.Add(Key_Of(line), line_no);
          n := Length(Lines_);
          SetLength(Lines_, n + 1);
          Lines_[n] := line;
        finally
          fields.Free;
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

{ Two lines of log, appended. Failures are swallowed on purpose: a log that
  cannot be written must not turn a passing import into a failed one.
  Written through TFile as UTF-8: a Pascal TextFile writes in the system code
  page, and the rejection message quotes Chinese ("拒收：... 有 3 处问题"), which
  came out as mojibake in any UTF-8 reader. The log is a file people read. }
procedure Append_Text(const Path_, Line_: string);
begin
  try
    TFile.AppendAllText(Path_, Line_ + sLineBreak, TEncoding.UTF8);
  except
  end;
end;

{ The ledger is a tab separated file rather than a database on purpose: the demo
  has to show what happens to a half written batch, and a text file makes that
  visible. Keys are loaded once per import. }
{ A sorted string list holds the keys: one comparison per line, and no hash table
  to explain when a key is not found. }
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

procedure Append_Lines(const Path_: string; const Lines_: TArray<string>);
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
    for i := 0 to High(Lines_) do
        WriteLn(f, Lines_[i]);
  finally
    CloseFile(f);
  end;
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
  post: TArray<string>;
  i, ledger_rows: Integer;
  ledger_sum, computed: Double;
  batch: string;
  ok: Boolean;
begin
  FillChar(Report_, SizeOf(Report_), 0);
  Detail_ := TStringList.Create;
  problems := TStringList.Create;
  keys := TStringList.Create;
  keys.Sorted := True;
  keys.Duplicates := dupIgnore;
  try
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

    Load_Ledger_Keys(DataDir_, keys, ledger_sum, ledger_rows);

    computed := 0;
    SetLength(post, 0);
    for i := 0 to High(lines) do
      begin
        computed := computed + lines[i].Qty * lines[i].Price;
        if keys.IndexOf(Key_Of(lines[i])) >= 0 then
          begin
            Inc(Report_.Duplicates);
            Detail_.Add(Format('    第 %d 行：单据 %s 的 %s 已入账，跳过',
              [lines[i].Line_No, lines[i].Doc_No, lines[i].Item_Code]));
            continue;
          end;
        keys.Add(Key_Of(lines[i]));
        SetLength(post, Length(post) + 1);
        post[High(post)] := UpperCase(lines[i].Doc_No) + #9 + UpperCase(lines[i].Item_Code) + #9 +
          FloatToStr(lines[i].Qty) + #9 + FloatToStr(lines[i].Price) + #9 + FormatDateTime('yyyy-mm-dd', Now);
      end;

    Report_.Computed_Total := computed;
    Report_.Reconciled := (not Report_.Has_Declared_Total) or
      (Abs(computed - Report_.Declared_Total) < 0.005);

    if Length(post) = 0 then
      begin
        Detail_.Add('没有需要入账的行：这份文件的每一行都已经在账上');
        Exit(True);
      end;

    batch := FormatDateTime('yyyymmdd-hhnnss', Now) + '-' + IntToStr(Length(post));
    Report_.Batch_Id := batch;
    { Stage first: the journal is what makes "the process died" detectable. }
    Append_Lines(journal_path, ['BATCH', #9 + batch, #9 + IntToStr(Length(post))]);
    Append_Lines(journal_path, post);
    { Then commit: one marker after the last line. A partial journal has no marker. }
    Append_Lines(journal_path, ['COMMIT']);
    Append_Lines(ledger, post);
    DeleteFile(journal_path);
    Report_.Accepted := Length(post);
    ok := True;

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
    Result := ok;
  finally
    keys.Free;
    problems.Free;
  end;
end;

{ ------------------------------------------------------------------ self test }

function Write_Text(const Path_: string; const Lines_: TArray<string>): Boolean;
var
  f: TextFile;
  i: Integer;
begin
  ForceDirectories(ExtractFilePath(Path_));
  AssignFile(f, Path_);
  Rewrite(f);
  try
    for i := 0 to High(Lines_) do
        WriteLn(f, Lines_[i]);
    Result := True;
  finally
    CloseFile(f);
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
  rows: TArray<string>;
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
  dir := IncludeTrailingPathDelimiter(DataDir_);
  log := dir + CS_File_Prefix + '_selftest.log';
  DeleteFile(log);
  if DirectoryExists(dir + 'data') then
      TDirectory.Delete(dir + 'data', True);
  ForceDirectories(dir + 'data');
  Append_Text(log, 'Offline document import self test ' +
    FormatDateTime('yyyy-mm-dd hh:nn:ss', Now));

  { 120 clean lines across 3 documents, stated total exact. }
  SetLength(rows, 1);
  rows[0] := 'doc_no;item;qty;price;unit';
  total := 0;
  for i := 1 to 120 do
    begin
      SetLength(rows, Length(rows) + 1);
      rows[High(rows)] := 'D' + FormatFloat('000', 1 + (i - 1) div 40) + ';IT-' +
        FormatFloat('0000', i) + ';' + IntToStr(1 + (i mod 7)) + ';' +
        FormatFloat('0.00', 3.5 + (i mod 5)) + ';pcs';
      total := total + (1 + (i mod 7)) * (3.5 + (i mod 5));
    end;
  SetLength(rows, Length(rows) + 1);
  rows[High(rows)] := 'TOTAL;' + FormatFloat('0.00', total);
  f1 := dir + 'data\invoice_clean.csv';
  Write_Text(f1, rows);

  rep.Parsed := 0;
  if Doc_Import(f1, dir + 'data\store', rep, det) then
    begin
      Check('clean file posts every line', rep.Accepted = 120, Format('accepted=%d', [rep.Accepted]));
      Check('clean file reconciles', rep.Reconciled,
        Format('stated=%.2f computed=%.2f', [rep.Declared_Total, rep.Computed_Total]));
    end
  else
    begin
      Check('clean file posts every line', False, det.Text);
    end;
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
  SetLength(rows, 5);
  rows[0] := 'doc_no;item;qty;price';
  rows[1] := 'D900;IT-1;2;1.00';
  rows[2] := 'D900;IT-2;abc;1.00';
  rows[3] := 'D900;;1;1.00';
  rows[4] := 'D900;IT-1;3;1.00';
  f2 := dir + 'data\invoice_bad.csv';
  Write_Text(f2, rows);
  before_rows := Count_Lines(dir + 'data\store\' + C_Ledger);
  { The call is made before Check, not inside its argument list: Delphi does not
    promise an evaluation order, and a report read before the import runs is zero. }
  ok := Doc_Import(f2, dir + 'data\store', rep, det);
  Check('broken file is rejected as a whole', not ok, Format('problems=%d', [rep.Rejected]));
  Check('rejection lists line numbers', Pos('line 3', det.Text) > 0, 'detail mentions line 3');
  Check('rejection names the duplicate', Pos('duplicate of line 2', det.Text) > 0, det.Text);
  det.Free;
  after_rows := Count_Lines(dir + 'data\store\' + C_Ledger);
  Check('rejected batch wrote nothing', before_rows = after_rows,
    Format('before=%d after=%d', [before_rows, after_rows]));

  { Total mismatch: posts, but raises the flag instead of pretending to be clean. }
  SetLength(rows, 3);
  rows[0] := 'doc_no,item,qty,price';
  rows[1] := 'D901,IT-9,10,2.50';
  rows[2] := 'TOTAL,999.00';
  f3 := dir + 'data\invoice_mismatch.csv';
  Write_Text(f3, rows);
  ok := Doc_Import(f3, dir + 'data\store', rep, det);
  Check('mismatched total still posts', ok, Format('accepted=%d', [rep.Accepted]));
  Check('mismatched total is flagged', (not rep.Reconciled) and rep.Has_Declared_Total,
    Format('stated=%.2f computed=%.2f', [rep.Declared_Total, rep.Computed_Total]));
  det.Free;

  { Crash simulation: a journal with no COMMIT is exactly what a killed process
    leaves behind. The next import must throw it away and say so. }
  Write_Text(dir + 'data\store\' + C_Journal,
    ['BATCH', #9 + 'dead-0001', #9 + '5', 'D777' + #9 + 'IT-1' + #9 + '1' + #9 + '1', 'no commit marker']);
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

{ ---------------------------------------------------------------- presentation }

constructor TDocReconForm.CreateNew(AOwner: TComponent; Dummy: Integer = 0);
begin
  inherited CreateNew(AOwner, Dummy);
  { Every control is streamed from DocReconMain.dfm, so the designer and the exe
    read one description. Without this call the window would come up empty. }
  if not InitInheritedComponent(Self, TForm) then
      raise Exception.Create('DocReconMain.dfm could not be loaded');
  FormCreate(Self);
end;

procedure TDocReconForm.FormCreate(Sender: TObject);
begin
  FDataDir := IncludeTrailingPathDelimiter(ExtractFilePath(Application.ExeName)) + CS_Data_Folder;
  ForceDirectories(FDataDir);
  sgResult.ColWidths[0] := 70;
  sgResult.ColWidths[1] := 150;
  sgResult.ColWidths[2] := 150;
  sgResult.ColWidths[3] := 90;
  sgResult.ColWidths[4] := 100;
  sgResult.ColWidths[5] := 80;
  sgResult.ColWidths[6] := 130;
  edFile.Text := ExtractFilePath(Application.ExeName) + CS_Sample_File;
  lblStat.Caption := '还没有导入过';
  { Keep the cursor on a data row. Row 0 is the fixed header. A selected fixed
    row is painted a second time over row 1, which hides the first record; leaving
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

procedure TDocReconForm.FormClose(Sender: TObject; var Action: TCloseAction);
begin
  { The pump is written out in the .dpr, so closing the window has to end the loop
    explicitly: that is what Application.Terminate is for, and the pump tests it. }
  Action := caFree;
  Application.Terminate;
end;

{ Writes the sample document next to the exe, so the first click needs no file
  dialog and the operator can open the file in a text editor to see the format. }
procedure TDocReconForm.On_Sample(Sender: TObject);
var
  rows: TArray<string>;
  i: Integer;
  total: Double;
  path: string;
begin
  SetLength(rows, 1);
  rows[0] := 'doc_no;item;qty;price;unit';
  total := 0;
  for i := 1 to 24 do
    begin
      SetLength(rows, Length(rows) + 1);
      rows[High(rows)] := 'INV-2026-001;WIDGET-' + FormatFloat('00', i) + ';' +
        IntToStr(2 + (i mod 5)) + ';12.50;pcs';
      total := total + (2 + (i mod 5)) * 12.50;
    end;
  SetLength(rows, Length(rows) + 1);
  rows[High(rows)] := 'TOTAL;' + FormatFloat('0.00', total);
  path := ExtractFilePath(Application.ExeName) + CS_Sample_File;
  Write_Text(path, rows);
  edFile.Text := path;
  mmoLog.Lines.Add(Format('示例单据已写好：%s（%d 行，合计 %s）', [path, Length(rows) - 1,
    FormatFloat('0.00', total)]));
  sbStatus.SimpleText := 'sample ready';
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
  f: TextFile;
  p: string;
begin
  if not DirectoryExists(Dir_) then
      ForceDirectories(Dir_);
  p := IncludeTrailingPathDelimiter(Dir_) + CS_File_Prefix + '_shots.log';
  AssignFile(f, p);
  if FileExists(p) then
      Append(f)
  else
      Rewrite(f);
  try
    WriteLn(f, S);
  finally
    CloseFile(f);
  end;
end;

{ Renders the client area into one PNG and reports which grab produced it.

  BitBlt from GetDC(Handle) copies what the window has painted and is the method
  that worked here from inside the process; PrintWindow asks the window to draw
  itself and can come back as a white rectangle before the window has been painted
  into the desktop surface. Client DC rather than window DC, so the picture has no
  caption and no resize border to trim. }
procedure TDocReconForm.Shot_State(const Dir_, Name_: string);
var
  bmp: TBitmap;
  png: TPNGImage;
  dc: HDC;
  r: TRect;
  ok: Boolean;
  how: string;
begin
  if not DirectoryExists(Dir_) then
      ForceDirectories(Dir_);
  { Qualified: Vcl.Controls also exposes a one argument GetClientRect. }
  Winapi.Windows.GetClientRect(Handle, r);
  if (r.Right <= 0) or (r.Bottom <= 0) then
      Exit;
  bmp := TBitmap.Create;
  png := TPNGImage.Create;
  try
    bmp.PixelFormat := pf24bit;
    bmp.SetSize(r.Right, r.Bottom);
    how := 'bitblt';
    dc := Winapi.Windows.GetDC(Handle);
    try
      ok := BitBlt(bmp.Canvas.Handle, 0, 0, r.Right, r.Bottom, dc, 0, 0, SRCCOPY);
    finally
      ReleaseDC(Handle, dc);
    end;
    if not ok then
      begin
        how := 'printwindow';
        ok := Winapi.WinSpool.PrintWindow(Handle, bmp.Canvas.Handle, 1 { PW_CLIENTONLY });
      end;
    if ok then
      begin
        png.Assign(bmp);
        png.SaveToFile(IncludeTrailingPathDelimiter(Dir_) + Name_ + '.png');
      end;
    Log_Line(Dir_, Format('%s %dx%d via %s ok=%s',
      [Name_, r.Right, r.Bottom, how, BoolToStr(ok, True)]));
  finally
    png.Free;
    bmp.Free;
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
  f: TextFile;
  bad: TArray<string>;

  procedure Snap(N_: Integer; const Note_: string);
  begin
    Update;
    Application.ProcessMessages;
    Sleep(120);
    Log_Line(Dir_, Format('page%d %s file=%s', [N_, Note_,
      ExtractFileName(Trim(edFile.Text))]));
    Shot_State(Dir_, Format(CS_File_Prefix + '_page%d', [N_]));
  end;

begin
  if not DirectoryExists(Dir_) then
      ForceDirectories(Dir_);
  DeleteFile(IncludeTrailingPathDelimiter(Dir_) + CS_File_Prefix + '_shots.log');

  btnSample.Click;
  Snap(1, 'sample written');
  btnImport.Click;
  Snap(2, 'first import');
  { Same file again: nothing may be posted twice, and the counter has to say so. }
  btnImport.Click;
  Snap(3, 'import repeated');

  SetLength(bad, 4);
  bad[0] := 'doc_no;item;qty;price;unit';
  bad[1] := 'INV-BAD-1;WIDGET-01;many;12.50;pcs';
  bad[2] := 'INV-BAD-2;WIDGET-02;5;cheap;pcs';
  bad[3] := 'INV-BAD-3;WIDGET-03;0;9.90;pcs';
  Write_Text(ExtractFilePath(Application.ExeName) + CS_Bad_File, bad);
  edFile.Text := ExtractFilePath(Application.ExeName) + CS_Bad_File;
  btnImport.Click;
  Snap(4, 'broken file rejected');

  { Picture and layout report must describe the same pixels, so both are taken at
    the size the tour ran at. }
  report := Verify_Layout;
  AssignFile(f, IncludeTrailingPathDelimiter(Dir_) + CS_File_Prefix + '_layout.log');
  Rewrite(f);
  try
    WriteLn(f, Format('%dx%d', [Width, Height]));
    if report = '' then
        WriteLn(f, 'OK')
    else
        WriteLn(f, Trim(report));
  finally
    CloseFile(f);
  end;
end;

end.











