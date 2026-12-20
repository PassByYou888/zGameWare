unit Z.Err;

{ 最后一层网：任何漏到 Application 的异常都在这里收住。

  为什么需要它
  ------------
  这些 demo 的按钮里全是手写逻辑，只要有一处漏判（空表、已释放的窗体、越界
  的下标），VCL 就会弹一个英文的
      Access violation at address 010A9603 in module ... Read of address 00000000.
  用户看到的是"程序异常了"，既不知道哪一步没做成，也不知道还能不能继续用。

  这里把同一个异常换成两件事：

    1. 一句中文，说清"这一步没完成、程序还在、可以继续"；
    2. 一行日志（exe 同目录 crash.log），带时间、异常类、消息、地址。

  日志是给开发看的：用户只需把 crash.log 发回来，就能定位到是哪个动作炸的，
  不用再猜"你点了哪个按钮"。

  注意：处理器本身绝不能再抛异常，否则 VCL 会回到默认的裸异常框。所有调用
  都包在 try..except 里，最坏情况退化成一句 MessageBox。 }

interface

{ 装一次即可，在 Application.Initialize 之后调用。 }
procedure Install_Error_Handler;

{ 主动记一条日志（给"我捕获了但想留痕"的地方用）。 }
procedure Log_Error(const Where_, Msg_: string);

implementation

uses
  Winapi.Windows, System.SysUtils, System.Classes, System.IOUtils,
  Vcl.Forms, Vcl.Dialogs, Vcl.Controls,
  Z.Busy;

function Log_Path: string;
begin
  Result := IncludeTrailingPathDelimiter(ExtractFilePath(ParamStr(0))) + 'crash.log';
end;

procedure Log_Error(const Where_, Msg_: string);
begin
  try
    TFile.AppendAllText(Log_Path,
      Format('[%s] %s | %s%s', [FormatDateTime('yyyy-mm-dd hh:nn:ss', Now), Where_, Msg_, sLineBreak]),
      TEncoding.UTF8);
  except
  end;
end;

{ 把异常消息压成一行，去掉换行和重复的模块路径，读起来像人话。 }
function Short_Msg(E: Exception): string;
begin
  Result := '';
  if E = nil then
      exit;
  try
    Result := E.Message;
  except
    Result := '';
  end;
  Result := StringReplace(Result, #13#10, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #10, ' ', [rfReplaceAll]);
  Result := StringReplace(Result, #13, ' ', [rfReplaceAll]);
  if Length(Result) > 300 then
      Result := Copy(Result, 1, 300) + '…';
end;

function Where_Text: string;
begin
  { 记下"崩在哪张窗体上"，比只有模块偏移有用得多。 }
  Result := '-';
  try
    if (Screen <> nil) and (Screen.ActiveCustomForm <> nil) then
        Result := Screen.ActiveCustomForm.Caption;
  except
  end;
  if Result = '' then
      Result := '-';
end;

type
  { TApplication.OnException 要的是方法指针（of object），普通过程赋不上去，
    所以用一个小对象当接收器。 }
  TErr_Sink = class(TObject)
    procedure Handle(Sender: TObject; E: Exception);
  end;

var
  GErr_Sink: TErr_Sink = nil;

procedure TErr_Sink.Handle(Sender: TObject; E: Exception);
var
  cls, msg, detail: string;
  F: TCustomForm;
begin
  cls := '-';
  if E <> nil then
    try
      cls := E.ClassName;
    except
    end;
  msg := Short_Msg(E);
  if msg = '' then
      msg := '未知错误（没有错误描述）。';

  Log_Error(Where_Text + ' / ' + cls, msg + ' | addr=' + IntToHex(NativeInt(E), 8));

  detail := '这步没有完成：' + msg + sLineBreak + sLineBreak +
    '程序没有退出，可以继续操作。细节已写入 exe 同目录的 crash.log。';

  { 优先用项目里的中文提示（字号、按钮、位置都是统一的）；它自己出问题就退到
    MessageBox，绝不让异常处理器再抛一次。 }
  F := nil;
  try
    if (Application <> nil) and (Application.MainForm <> nil) and Application.MainForm.Visible then
        F := Application.MainForm
    else if (Screen <> nil) and (Screen.ActiveCustomForm <> nil) then
        F := Screen.ActiveCustomForm;
  except
    F := nil;
  end;

  if F <> nil then
    try
      Say_CN(F, detail);
      exit;
    except
    end;

  try
    MessageBoxW(0, PWideChar(detail), PWideChar('操作没有完成'),
      MB_OK or MB_ICONWARNING or MB_TASKMODAL);
  except
  end;
end;

procedure Install_Error_Handler;
begin
  if GErr_Sink = nil then
      GErr_Sink := TErr_Sink.Create;
  Application.OnException := GErr_Sink.Handle;
end;

end.
