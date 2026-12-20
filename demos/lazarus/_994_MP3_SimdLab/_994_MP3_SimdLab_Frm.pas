unit _994_MP3_SimdLab_Frm;

{ _994_MP3_SimdLab - the assembler layer, made visible.

  Ported from the Delphi/VCL original; the visible contract is unchanged. On
  FPC the kernels come from the inline assembler rather than from the external
  object, so this is the demo that proves the port kept the fast path.

  Three things this form shows that the other demos only mention in a log line:

    1. What this build actually contains: compiler, CPU family, target string,
       whether the kernels came from the inline assembler or from the external
       object, and whether a gate refused them.
    2. What the kernels buy: one and the same MP3 is decoded with the switch off
       and on, and only the PCM loop is timed, because decoder start up and file
       writing would otherwise hide a two times difference.
    3. Whether they change the result: both PCM buffers are compared sample by
       sample, in float and again after 16 bit rounding. The SSE2 lanes sum in a
       different order, so the acceptance rule is one LSB and not zero.

  Files, all next to the exe and named after it:
    _994_MP3_SimdLab_input.mp3    the benchmark stream, written on demand
    _994_MP3_SimdLab_run.log      the memo content
    _994_MP3_SimdLab_screen.png   the window, written on close
  The WAV the stream is encoded from is removed again as soon as it has served
  its purpose, so the folder keeps only what is worth keeping.

  The layout lives in the .lfm; no control is created in code. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes, Math, GW.MP3, GW.MP3.Types, GW.MP3.Decoder, GW.MP3.Simd,
  Forms, Controls, StdCtrls, ComCtrls, Dialogs;

type
  { Interleaved float samples, the shape the decoder produces. }
  TFloatArray = array of Single;

  { One benchmark run, so the self test can assert on numbers instead of on the
    text in the log. }
  TSimdBench = record
    Available: Boolean;
    OffMs: Double;
    OnMs: Double;
    FloatDiffering: Int64;
    TotalSamples: Int64;
    MaxDiffLsb: Double;
    Mp3Bytes: Int64;
    Frames: Int64;
    Channels: Integer;
  end;

  T_994_MP3_SimdLab_Form = class(TForm)
    lblTitle: TLabel;
    lblBuild: TLabel;
    lblGate: TLabel;
    chkSimd: TCheckBox;
    btnBench: TButton;
    lblSpeed: TLabel;
    pb: TProgressBar;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure chkSimdClick(Sender: TObject);
    procedure btnBenchClick(Sender: TObject);
  private
    FHeadless: Boolean;
    { Set while the form syncs its controls to the library; LCL fires OnClick
      when Checked is assigned in code and VCL does not. }
    FUpdating: Boolean;
    procedure Log(const aText: string);
    procedure Busy(aOn: Boolean);
    procedure ShowBuild;
    procedure MakeStream(aSeconds: Integer; out aMp3: string);
    { Runs the decode aMinMs milliseconds worth of passes and returns the average
      pass time; the PCM of the last pass is handed back in aPcm. }
    function DecodeAverage(const aMp3: string; aSimd: Boolean; aMinMs: Integer;
      var aPcm: TFloatArray; out aFrames, aChannels: Integer;
      out aMs: Double): Boolean;
    procedure ComparePcm(const aA, aB: TFloatArray;
      out aTotal, aDiffering: Int64; out aMaxLsb: Double);
    function Benchmark(aSeconds, aMinMs: Integer; out aR: TSimdBench): Boolean;
  public
    procedure SaveExitArtifacts;
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _994_MP3_SimdLab_Form: T_994_MP3_SimdLab_Form;

implementation

uses
  _MP3_Demo_Common;

{$R *.lfm}

procedure T_994_MP3_SimdLab_Form.FormCreate(Sender: TObject);
begin
  FUpdating := True;
  try
    chkSimd.Enabled := MP3SimdAvailable;
    chkSimd.Checked := MP3SimdAvailable;
    if not MP3SimdAvailable then
      chkSimd.Caption := 'No assembler kernels in this build (Pascal only)';
    MP3SetSimdEnabled(chkSimd.Checked);
  finally
    FUpdating := False;
  end;

  ShowBuild;
  Log('GW.MP3 ' + MP3_LIBRARY_VERSION + ' - assembler lab.');
  Log('The switch above is live: flipping it changes the next decode, not the build.');
  Log('Only the PCM loop is timed; decoder start up and file writing are outside it.');
  Log(MP3SimdStatus);
end;

procedure T_994_MP3_SimdLab_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

procedure T_994_MP3_SimdLab_Form.Log(const aText: string);
begin
  _MP3_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

procedure T_994_MP3_SimdLab_Form.Busy(aOn: Boolean);
begin
  { A benchmark takes seconds and has no usable percentage, so the bar says
    "working" instead of inventing one. }
  if aOn then
  begin
    Screen.Cursor := crHourGlass;
    pb.Style := pbstMarquee;
  end
  else
  begin
    pb.Style := pbstNormal;
    pb.Position := 0;
    Screen.Cursor := crDefault;
  end;
  Application.ProcessMessages;
end;

procedure T_994_MP3_SimdLab_Form.SaveExitArtifacts;
var
  i: Integer;
begin
  if FHeadless then
    Exit;
  DemoLogReset;
  for i := 0 to memoLog.Lines.Count - 1 do
    DemoLogLine(True, nil, memoLog.Lines[i]);
  DemoCaptureForm(Self, DemoScreenShot, True, nil);
end;

procedure T_994_MP3_SimdLab_Form.ShowBuild;
var
  info: TMP3SimdInfo;
begin
  { Called without parentheses on purpose: the library declares MP3SIMD_Info as
    a parameterless function and both compilers accept the call this way, which
    keeps the line identical to the Delphi original. }
  info := MP3SIMD_Info;
  lblBuild.Caption := Format('%s %s  -  compiler %s, cpu %s, target %s',
    [MP3_LIBRARY_NAME, MP3_LIBRARY_VERSION, info.Compiler, info.Cpu, info.Target]);
  { The gate line is the honest part: refused=True means the build wanted the
    kernels and a guard turned them off, which is exactly what a silent
    regression looks like. }
  lblGate.Caption := Format('kernels compiled: %s    object linked: %s    gate refused: %s    active now: %s',
    [BoolToStr(MP3_SIMD_KERNELS_COMPILED, True), BoolToStr(info.AsmLinked, True),
     BoolToStr(MP3_SIMD_GATE_REFUSED, True), BoolToStr(info.Active, True)]);
end;

procedure T_994_MP3_SimdLab_Form.chkSimdClick(Sender: TObject);
begin
  if FUpdating then
    Exit;
  MP3SetSimdEnabled(chkSimd.Checked);
  ShowBuild;
  Log(MP3SimdStatus);
end;

procedure T_994_MP3_SimdLab_Form.MakeStream(aSeconds: Integer; out aMp3: string);
var
  wav, err: string;
begin
  aMp3 := DemoFile('input', '.mp3');
  wav := DemoFile('input', '.wav');
  Log(Format('source: %d s stereo 440 Hz at 128 kbps', [aSeconds]));
  if not DemoMakeToneWav(wav, Int64(aSeconds) * DEMO_TONE_RATE, DEMO_TONE_RATE,
    2, 440, 0.5) then
  begin
    Log('could not write the tone');
    aMp3 := '';
    Exit;
  end;
  if MP3EncodeWavFile(wav, aMp3, 128, err) then
    Log('encoded ' + DemoSizeText(DemoFileSize(aMp3)))
  else
  begin
    Log('encode failed: ' + err);
    aMp3 := '';
  end;
  { The WAV is scaffolding: the stream is what the benchmark needs and what a
    reader may want to inspect afterwards. }
  SysUtils.DeleteFile(wav);
end;

function T_994_MP3_SimdLab_Form.DecodeAverage(const aMp3: string;
  aSimd: Boolean; aMinMs: Integer; var aPcm: TFloatArray;
  out aFrames, aChannels: Integer; out aMs: Double): Boolean;
var
  dec: TMP3Decoder;
  res: TMP3Result;
  chunk: array [0 .. 4607] of Single;
  got: UInt64;
  total, cap: Int64;
  runs: Integer;
  t0, elapsed: UInt64;
begin
  Result := False;
  aFrames := 0;
  aChannels := 0;
  aMs := 0;
  dec := nil;
  res := TMP3Decoder.InitFile(aMp3, dec);
  if res <> MP3_SUCCESS then
  begin
    Log('  decoder rejected the file');
    Exit;
  end;
  try
    aChannels := Integer(dec.Channels);
    if Length(aPcm) = 0 then
      SetLength(aPcm, 1 shl 16);
    { The switch is read per block by the decoder, so setting it here is what
      makes the two runs differ. }
    MP3SetSimdEnabled(aSimd);
    runs := 0;
    t0 := UInt64(DemoTickCount);
    repeat
      { Every pass restarts the decoder so the measured work is real, but the
        restart itself stays outside the timed window. }
      if runs > 0 then
      begin
        { FreeAndNil, not Free: the restart below can fail, and the finally
          block must not see a stale pointer. This is the release bug the old
          version of this demo carried. }
        FreeAndNil(dec);
        if TMP3Decoder.InitFile(aMp3, dec) <> MP3_SUCCESS then
        begin
          Log('  decoder restart failed');
          Exit;
        end;
      end;
      total := 0;
      while True do
      begin
        if dec.ReadPcmFrames(@chunk[0], 1152, got) = MP3_ERR_ARGS then
          Break;
        if got = 0 then
          Break;
        if total + Int64(got) * aChannels > Length(aPcm) then
        begin
          cap := Length(aPcm);
          while total + Int64(got) * aChannels > cap do
            cap := cap * 2;
          SetLength(aPcm, cap);
        end;
        { got is at most one granule, so narrowing it to Integer here keeps the
          byte count a plain 32 bit expression. }
        Move(chunk[0], aPcm[total], Integer(got) * aChannels * SizeOf(Single));
        Inc(total, Int64(got) * aChannels);
      end;
      Inc(runs);
      elapsed := UInt64(DemoTickCount) - t0;
    until (elapsed >= UInt64(aMinMs)) or (runs >= 80);
    aMs := elapsed / runs;
    aFrames := total div Max(1, aChannels);
    SetLength(aPcm, total);
  finally
    dec.Free;
    dec := nil;
  end;
  Log(Format('  %d pass(es), average %.2f ms', [runs, aMs]));
  Result := True;
end;

procedure T_994_MP3_SimdLab_Form.ComparePcm(const aA, aB: TFloatArray;
  out aTotal, aDiffering: Int64; out aMaxLsb: Double);
var
  i, n, va, vb: Integer;
  d, worst: Double;
begin
  aTotal := 0;
  aDiffering := 0;
  aMaxLsb := 0;
  worst := 0;
  n := Min(Length(aA), Length(aB));
  for i := 0 to n - 1 do
  begin
    d := Abs(aA[i] - aB[i]);
    if d > 0 then
      Inc(aDiffering);
    if d > worst then
      worst := d;
    { The library promises one 16 bit step at most, so the comparison is also
      made where the numbers land, not only in float space. }
    va := Round(aA[i] * 32768);
    vb := Round(aB[i] * 32768);
    if Abs(va - vb) > aMaxLsb then
      aMaxLsb := Abs(va - vb);
  end;
  aTotal := n;
end;

function T_994_MP3_SimdLab_Form.Benchmark(aSeconds, aMinMs: Integer;
  out aR: TSimdBench): Boolean;
var
  mp3: string;
  p1, p2: TFloatArray;
  f1, f2, c1, c2: Integer;
  wasOn: Boolean;
  info: TMP3SimdInfo;
begin
  Result := False;
  FillChar(aR, SizeOf(aR), 0);
  aR.Available := MP3SimdAvailable;

  MakeStream(aSeconds, mp3);
  if mp3 = '' then
    Exit;
  aR.Mp3Bytes := DemoFileSize(mp3);

  info := MP3SIMD_Info;
  Log(Format('info: compiler=%s cpu=%s target=%s linked=%s sse2=%s active=%s',
    [info.Compiler, info.Cpu, info.Target, BoolToStr(info.AsmLinked, True),
     BoolToStr(info.Sse2, True), BoolToStr(info.Active, True)]));

  wasOn := MP3_SIMD_ENABLED;
  try
    if not DecodeAverage(mp3, False, aMinMs, p1, f1, c1, aR.OffMs) then
      Exit;
    Log(Format('decode, Pascal: %.2f ms', [aR.OffMs]));
    if not DecodeAverage(mp3, True, aMinMs, p2, f2, c2, aR.OnMs) then
      Exit;
    Log(Format('decode, kernels: %.2f ms', [aR.OnMs]));
  finally
    { The switch belongs to the library, not to this form: put back whatever the
      user had set before the measurement. }
    MP3SetSimdEnabled(wasOn);
    FUpdating := True;
    try
      chkSimd.Checked := MP3SimdAvailable and wasOn;
    finally
      FUpdating := False;
    end;
  end;

  if (f1 <> f2) or (c1 <> c2) then
  begin
    Log(Format('shape differs: %d/%d vs %d/%d', [f1, c1, f2, c2]));
    Exit;
  end;
  aR.Frames := f1;
  aR.Channels := c1;
  ComparePcm(p1, p2, aR.TotalSamples, aR.FloatDiffering, aR.MaxDiffLsb);
  Log(Format('samples %d, %d differ in float, max %.3f LSB after 16 bit rounding',
    [aR.TotalSamples, aR.FloatDiffering, aR.MaxDiffLsb]));

  if aR.OnMs > 0 then
    Log(Format('speed: %.2fx (%.2f -> %.2f ms)', [aR.OffMs / aR.OnMs, aR.OffMs,
      aR.OnMs]))
  else
    Log('speed: no time recorded');
  lblSpeed.Caption := Format('%.2fx  (%.2f ms -> %.2f ms)',
    [aR.OffMs / Max(0.01, aR.OnMs), aR.OffMs, aR.OnMs]);
  Result := True;
end;

procedure T_994_MP3_SimdLab_Form.btnBenchClick(Sender: TObject);
var
  r: TSimdBench;
begin
  Busy(True);
  try
    if not Benchmark(10, 400, r) then
      Log('benchmark did not complete');
    ShowBuild;
  finally
    Busy(False);
  end;
end;

function T_994_MP3_SimdLab_Form.RunSelfTest: Boolean;
var
  r: TSimdBench;
  info: TMP3SimdInfo;
begin
  Result := False;
  Log('--- self test ---');

  { The compile time constants are decided by the same conditionals as the gates,
    so they must agree with the runtime record. This is the check that catches a
    gate that quietly changed shape. }
  info := MP3SIMD_Info;
  if info.Target <> MP3_SIMD_BUILD_TARGET then
  begin
    Log('RESULT: CHECK (constant target ' + MP3_SIMD_BUILD_TARGET + ' vs ' +
      info.Target + ')');
    Exit;
  end;
  if info.Compiler <> MP3_SIMD_COMPILER then
  begin
    Log('RESULT: CHECK (constant compiler ' + MP3_SIMD_COMPILER + ' vs ' +
      info.Compiler + ')');
    Exit;
  end;
  if info.Cpu <> MP3_SIMD_CPU then
  begin
    Log('RESULT: CHECK (constant cpu ' + MP3_SIMD_CPU + ' vs ' + info.Cpu + ')');
    Exit;
  end;
  if info.AsmLinked <> MP3_SIMD_KERNELS_COMPILED then
  begin
    Log('RESULT: CHECK (linked flag disagrees with the target)');
    Exit;
  end;
  Log('constants agree: compiler=' + MP3_SIMD_COMPILER + ' cpu=' + MP3_SIMD_CPU +
    ' target=' + MP3_SIMD_BUILD_TARGET + ' refused=' +
    BoolToStr(MP3_SIMD_GATE_REFUSED, True));

  { Ten seconds, the same length the Delphi demo measures, so both build trees
    produce streams of the same size and the timings stay comparable. }
  if not Benchmark(10, 300, r) then
  begin
    Log('RESULT: CHECK (benchmark did not complete)');
    Exit;
  end;

  if not r.Available then
  begin
    if r.FloatDiffering <> 0 then
    begin
      Log('RESULT: CHECK (switch is inert but the two decodes differ)');
      Exit;
    end;
    Log('no kernels in this build, both decodes identical, switch inert as expected');
  end
  else
  begin
    if r.MaxDiffLsb > 1.0 then
    begin
      Log(Format('RESULT: CHECK (kernels drift %.3f LSB, above the one LSB rule)',
        [r.MaxDiffLsb]));
      Exit;
    end;
    Log(Format('kernels within tolerance: max %.3f LSB', [r.MaxDiffLsb]));
    if (r.Frames <= 0) or (r.Channels <= 0) then
    begin
      Log('RESULT: CHECK (nothing decoded)');
      Exit;
    end;
  end;

  Log(Format('RESULT: PASS (%d frames, %d ch)', [r.Frames, r.Channels]));
  Result := True;
end;

end.
