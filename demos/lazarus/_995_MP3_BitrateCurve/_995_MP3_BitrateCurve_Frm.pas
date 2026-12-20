unit _995_MP3_BitrateCurve_Frm;

{ _995_MP3_BitrateCurve - what a bitrate costs and what it buys.

  Ported from the Delphi/VCL original; the visible contract is unchanged.

  One test signal - three steady partials at 440, 1200 and 2500 Hz, amplitudes
  chosen so the sum peaks near full scale - is encoded at every Layer III step
  and for each step the form reports

    * the file size next to what CBR prescribes for that bitrate,
    * the encode time,
    * the signal to noise ratio of the decoded result against the source.

  The ratio is a least squares fit, not a waveform comparison: the three test
  frequencies are known exactly, so fitting them absorbs any delay, polarity or
  level difference the chain introduces, and what is left is exactly the energy
  that is not the test signal. A Hann weight keeps the decoding transients at
  both ends from dominating the number.

  Files, all next to the exe and named after it:
    _995_MP3_BitrateCurve_64kbps.mp3    one stream per step, kept on purpose:
                                        the point of the demo is that they can
                                        be listened to afterwards
    _995_MP3_BitrateCurve_<step>.wav    the decode used for the measurement,
                                        removed again as soon as it is fitted
    _995_MP3_BitrateCurve_run.log       the memo content
    _995_MP3_BitrateCurve_screen.png    the window, written on close

  The layout lives in the .lfm; no control is created in code. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes, Math, GW.MP3,
  Forms, Controls, StdCtrls, ComCtrls, Dialogs;

type
  TFloatArray = array of Single;

  TCurveRow = record
    Kbps: Integer;
    Bytes: Int64;
    Expected: Int64;
    EncodeMs: Double;
    SnrDb: Double;
    Frames: Int64;
  end;

  { One row per bitrate. Grown by RunCurve so the self test can assert on the
    numbers after the table has been drawn. }
  TCurveRows = array of TCurveRow;

  T_995_MP3_BitrateCurve_Form = class(TForm)
    lblTitle: TLabel;
    lblHint: TLabel;
    cboLen: TComboBox;
    btnCurve: TButton;
    lblSum: TLabel;
    pb: TProgressBar;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnCurveClick(Sender: TObject);
  private
    FHeadless: Boolean;
    procedure Log(const aText: string);
    procedure Busy(aOn: Boolean);
    procedure MakeSignal(aSeconds: Integer; out aPcm: TFloatArray;
      out aFrames: Integer);
    function MeasureStep(aPcm: TFloatArray; aFrames, aKbps: Integer;
      out aRow: TCurveRow): Boolean;
    function RunCurve(aSeconds: Integer; var aRows: TCurveRows): Boolean;
  public
    procedure SaveExitArtifacts;
    function RunSelfTest: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _995_MP3_BitrateCurve_Form: T_995_MP3_BitrateCurve_Form;

implementation

uses
  _MP3_Demo_Common;

{$R *.lfm}

const
  CURVE_RATE = 44100;
  CURVE_STEPS: array [0 .. 6] of Integer = (64, 96, 128, 160, 192, 256, 320);
  CURVE_PARTIALS = 3;
  CURVE_BASIS = 2 * CURVE_PARTIALS;
  CURVE_FREQS: array [0 .. CURVE_PARTIALS - 1] of Integer = (440, 1200, 2500);
  CURVE_AMPS: array [0 .. CURVE_PARTIALS - 1] of Double = (0.30, 0.18, 0.12);
  { The first frames of a decode carry the filterbank ramp; the fit window
    starts after them. }
  CURVE_SKIP = 2304;

{ FPC's Format does not take the '+' flag, so the sign is spelled out here. }
function CurveSign(aValue: Double): string;
begin
  if aValue < 0 then
    Result := ''
  else
    Result := '+';
end;

procedure T_995_MP3_BitrateCurve_Form.FormCreate(Sender: TObject);
begin
  cboLen.ItemIndex := 1;
  Log('GW.MP3 ' + MP3_LIBRARY_VERSION + ' - bitrate curve.');
  Log('Pick a length and press the button; a 16 s run writes seven streams and takes a few seconds.');
  Log(MP3SimdStatus);
end;

procedure T_995_MP3_BitrateCurve_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

procedure T_995_MP3_BitrateCurve_Form.Log(const aText: string);
begin
  _MP3_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

procedure T_995_MP3_BitrateCurve_Form.Busy(aOn: Boolean);
begin
  { One step per bitrate, so the bar counts steps and nothing is invented. }
  if aOn then
    Screen.Cursor := crHourGlass
  else
  begin
    Screen.Cursor := crDefault;
    pb.Position := 0;
  end;
  Application.ProcessMessages;
end;

procedure T_995_MP3_BitrateCurve_Form.SaveExitArtifacts;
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

procedure T_995_MP3_BitrateCurve_Form.MakeSignal(aSeconds: Integer;
  out aPcm: TFloatArray; out aFrames: Integer);
var
  i, p: Integer;
begin
  aFrames := aSeconds * CURVE_RATE;
  SetLength(aPcm, aFrames);
  for i := 0 to aFrames - 1 do
  begin
    aPcm[i] := 0;
    for p := 0 to CURVE_PARTIALS - 1 do
      aPcm[i] := aPcm[i] + CURVE_AMPS[p] *
        Sin(2 * Pi * CURVE_FREQS[p] * i / CURVE_RATE);
  end;
end;

{ One row of the fit basis: cos and sin of each partial. }
function CurveBasis(aRow, aIndex: Integer): Double;
var
  w: Double;
begin
  w := 2 * Pi * CURVE_FREQS[aRow div 2] * aIndex / CURVE_RATE;
  if Odd(aRow) then
    Result := Sin(w)
  else
    Result := Cos(w);
end;

{ Gaussian elimination with partial pivoting, in place. Six unknowns is small
  enough that clarity beats any cleverness here. }
function SolveSmall(var aA: array of Double; var aB: array of Double;
  aN: Integer): Boolean;
var
  i, j, k, piv: Integer;
  t, f, best: Double;
begin
  Result := False;
  for k := 0 to aN - 1 do
  begin
    piv := k;
    best := Abs(aA[k * aN + k]);
    for i := k + 1 to aN - 1 do
      if Abs(aA[i * aN + k]) > best then
      begin
        best := Abs(aA[i * aN + k]);
        piv := i;
      end;
    if best < 1.0E-12 then
      Exit;
    if piv <> k then
    begin
      for j := 0 to aN - 1 do
      begin
        t := aA[k * aN + j];
        aA[k * aN + j] := aA[piv * aN + j];
        aA[piv * aN + j] := t;
      end;
      t := aB[k];
      aB[k] := aB[piv];
      aB[piv] := t;
    end;
    for i := k + 1 to aN - 1 do
    begin
      f := aA[i * aN + k] / aA[k * aN + k];
      if f <> 0 then
      begin
        for j := k to aN - 1 do
          aA[i * aN + j] := aA[i * aN + j] - f * aA[k * aN + j];
        aB[i] := aB[i] - f * aB[k];
      end;
    end;
  end;
  for i := aN - 1 downto 0 do
  begin
    t := aB[i];
    for j := i + 1 to aN - 1 do
      t := t - aA[i * aN + j] * aB[j];
    aB[i] := t / aA[i * aN + i];
  end;
  Result := True;
end;

{ Radii of the fit: weighted total power of the decode and the power the three
  partials explain. The ratio of the two, in dB, is what the form prints. }
function FitTones(const aBuf: TFloatArray; aFrom, aTo: Integer;
  out aSig, aTotal: Double): Boolean;
var
  i, r, c: Integer;
  A: array [0 .. CURVE_BASIS * CURVE_BASIS - 1] of Double;
  B: array [0 .. CURVE_BASIS - 1] of Double;
  win, span, e, fit: Double;
begin
  Result := False;
  aSig := 0;
  aTotal := 0;
  if (aFrom < 0) or (aTo > Length(aBuf)) or (aTo - aFrom < 64) then
    Exit;
  span := aTo - aFrom - 1;
  for r := 0 to CURVE_BASIS - 1 do
  begin
    B[r] := 0;
    for c := 0 to CURVE_BASIS - 1 do
      A[r * CURVE_BASIS + c] := 0;
  end;
  for i := aFrom to aTo - 1 do
  begin
    win := 0.5 - 0.5 * Cos(2 * Pi * (i - aFrom) / span);
    aTotal := aTotal + win * Sqr(aBuf[i]);
    for r := 0 to CURVE_BASIS - 1 do
    begin
      e := win * CurveBasis(r, i);
      B[r] := B[r] + e * aBuf[i];
      for c := 0 to CURVE_BASIS - 1 do
        A[r * CURVE_BASIS + c] := A[r * CURVE_BASIS + c] + e * CurveBasis(c, i);
    end;
  end;
  if not SolveSmall(A, B, CURVE_BASIS) then
    Exit;
  for i := aFrom to aTo - 1 do
  begin
    win := 0.5 - 0.5 * Cos(2 * Pi * (i - aFrom) / span);
    fit := 0;
    for r := 0 to CURVE_BASIS - 1 do
      fit := fit + B[r] * CurveBasis(r, i);
    aSig := aSig + win * Sqr(fit);
  end;
  Result := True;
end;

function T_995_MP3_BitrateCurve_Form.MeasureStep(aPcm: TFloatArray;
  aFrames, aKbps: Integer; out aRow: TCurveRow): Boolean;
var
  mp3, wav, err: string;
  st: TMemoryStream;
  info, wavInfo: TMP3WavInfo;
  back: TFloatArray;
  ch: Integer;
  sig, total, resid: Double;
  t0: Int64;
begin
  Result := False;
  aRow.Kbps := aKbps;
  aRow.Bytes := 0;
  aRow.Expected := 0;
  aRow.EncodeMs := 0;
  aRow.SnrDb := 0;
  aRow.Frames := 0;
  mp3 := DemoFile(IntToStr(aKbps) + 'kbps', '.mp3');
  wav := DemoFile(IntToStr(aKbps) + 'kbps', '.wav');

  st := TMemoryStream.Create;
  try
    t0 := DemoTickCount;
    if not MP3EncodePcm(@aPcm[0], aFrames, CURVE_RATE, 1, aKbps, st, err) then
    begin
      Log(Format('%6d  encode failed: %s', [aKbps, err]));
      Exit;
    end;
    aRow.EncodeMs := DemoTickCount - t0;
    aRow.Bytes := st.Size;
    st.SaveToFile(mp3);
  finally
    st.Free;
  end;

  if not MP3ProbeMp3File(mp3, info, err) then
  begin
    Log(Format('%6d  probe failed: %s', [aKbps, err]));
    Exit;
  end;
  aRow.Frames := info.Frames;
  { CBR theory: 144 * bitrate per frame, which for a whole file is just the
    duration times the bitrate. }
  aRow.Expected := Round(info.Frames / info.SampleRate * aKbps * 125);

  if not MP3DecodeToWavFile(mp3, wav, err) then
  begin
    Log(Format('%6d  decode failed: %s', [aKbps, err]));
    Exit;
  end;
  try
    if not MP3ProbeWavSizeFile(wav, wavInfo, err) then
    begin
      Log(Format('%6d  wav probe failed: %s', [aKbps, err]));
      Exit;
    end;
    ch := wavInfo.Channels;
    if ch < 1 then
      ch := 1;
    back := nil;
    SetLength(back, wavInfo.Frames * ch);
    if Length(back) < aFrames then
    begin
      Log(Format('%6d  decode is short: %d samples', [aKbps, Length(back)]));
      Exit;
    end;
    if not MP3ReadWavFile(wav, back, wavInfo, err) then
    begin
      Log(Format('%6d  wav read failed: %s', [aKbps, err]));
      Exit;
    end;
  finally
    { The WAV exists only to be measured: leaving a 1.4 MB file behind for every
      step would fill the folder with something nobody wants. The MP3 stays,
      because listening to it is the whole point of the curve. }
    SysUtils.DeleteFile(wav);
  end;

  if not FitTones(back, CURVE_SKIP, aFrames, sig, total) then
  begin
    Log(Format('%6d  fit failed', [aKbps]));
    Exit;
  end;
  resid := total - sig;
  if resid < 1.0E-9 then
    resid := 1.0E-9;
  aRow.SnrDb := 10 * Log10(sig / resid);
  Result := True;
end;

function T_995_MP3_BitrateCurve_Form.RunCurve(aSeconds: Integer;
  var aRows: TCurveRows): Boolean;
var
  pcm: TFloatArray;
  frames, i: Integer;
  dev: Double;
  okAll: Boolean;
  first, last: Double;
begin
  Result := False;
  SetLength(aRows, Length(CURVE_STEPS));
  MakeSignal(aSeconds, pcm, frames);
  Log('');
  Log(Format('source: %d s mono %d Hz, partials 440 / 1200 / 2500 Hz at %.2f / %.2f / %.2f',
    [aSeconds, CURVE_RATE, CURVE_AMPS[0], CURVE_AMPS[1], CURVE_AMPS[2]]));
  Log('');
  Log('  kbps      bytes    expect     dev    encode      SNR    frames');

  pb.Max := Length(CURVE_STEPS);
  pb.Position := 0;
  okAll := True;
  for i := Low(CURVE_STEPS) to High(CURVE_STEPS) do
  begin
    aRows[i].SnrDb := 0;
    if not MeasureStep(pcm, frames, CURVE_STEPS[i], aRows[i]) then
    begin
      okAll := False;
      Continue;
    end;
    dev := 0;
    if aRows[i].Expected > 0 then
      dev := 100.0 * (aRows[i].Bytes - aRows[i].Expected) / aRows[i].Expected;
    Log(Format('%6d  %9d  %8d  %s%.2f   %6.0f ms  %.2f dB  %d',
      [aRows[i].Kbps, aRows[i].Bytes, aRows[i].Expected, CurveSign(dev), dev,
       aRows[i].EncodeMs, aRows[i].SnrDb, aRows[i].Frames]));
    if aRows[i].SnrDb < 40 then
      okAll := False;
    pb.Position := i + 1;
    Application.ProcessMessages;
  end;
  Log('');

  if not okAll then
  begin
    Log('RESULT: CHECK (a step failed or scored under 40 dB)');
    Exit;
  end;

  first := aRows[Low(CURVE_STEPS)].SnrDb;
  last := aRows[High(CURVE_STEPS)].SnrDb;
  { The label is fixed width so a long caption cannot grow into the progress
    bar; the full sentence goes to the log, the label only carries the span. }
  lblSum.Caption := Format('SNR %.2f -> %.2f dB', [first, last]);
  Log(Format('quality spans %.2f dB from %d to %d kbps',
    [last - first, CURVE_STEPS[Low(CURVE_STEPS)], CURVE_STEPS[High(CURVE_STEPS)]]));
  if last - first < 3 then
    Log('note: the extra bits buy almost no accuracy in this build; the ' +
      'distortion floor is set by the encoder, not by the bitrate')
  else
    Log('quality improves with bitrate, as it should');
  Log('RESULT: PASS');
  Result := True;
end;

procedure T_995_MP3_BitrateCurve_Form.btnCurveClick(Sender: TObject);
var
  secs: Integer;
  rows: TCurveRows;
begin
  secs := 8;
  case cboLen.ItemIndex of
    0: secs := 4;
    2: secs := 16;
  end;
  Busy(True);
  try
    { The button only wants the picture on screen and the files on disk; the
      row buffer exists for the self test, which needs the numbers back. }
    RunCurve(secs, rows);
  finally
    Busy(False);
  end;
end;

{ The self test pins down what this build guarantees today: the byte count must
  rise with the bitrate, every step must decode above a usable floor, and the
  size must land within a few percent of the CBR theory. The floor is 40 dB
  because the encoder applies the inverse of the decoder's alias reduction;
  before that fix every step sat at 26.2 dB and this form reported a flat line.
  The test still does not demand that the ratio improve at every step: it rises
  from 64 to 128 kbps and then holds, because the quantiser has already reached
  its finest plan for this signal, and a test that claimed otherwise would be a
  lie.

  All seven steps are measured, not just the endpoints: the Delphi demo leaves
  one MP3 per step in the folder, and the curve is only worth printing if every
  point on it was actually encoded. }
function T_995_MP3_BitrateCurve_Form.RunSelfTest: Boolean;
var
  rows: TCurveRows;
  i, n: Integer;
  dev: Double;
begin
  Result := False;
  Log('--- self test ---');
  { Eight seconds, the length the Delphi demo leaves in Binary: at this setting
    the seven streams come out byte for byte the same size as the originals,
    which is the cheapest proof that the port drives the library identically. }
  if not RunCurve(8, rows) then
    Exit;
  n := Length(rows);

  for i := 1 to n - 1 do
    if rows[i].Bytes <= rows[i - 1].Bytes then
    begin
      Log(Format('RESULT: CHECK (%d kbps is not larger than %d kbps)',
        [rows[i].Kbps, rows[i - 1].Kbps]));
      Exit;
    end;

  for i := 0 to n - 1 do
  begin
    dev := 0;
    if rows[i].Expected > 0 then
      dev := 100.0 * (rows[i].Bytes - rows[i].Expected) / rows[i].Expected;
    if Abs(dev) > 3 then
    begin
      Log(Format('RESULT: CHECK (%d kbps is off CBR theory by %.2f percent)',
        [rows[i].Kbps, dev]));
      Exit;
    end;
  end;

  for i := 0 to n - 1 do
    if rows[i].SnrDb < 40 then
    begin
      Log(Format('RESULT: CHECK (%d kbps decodes at %.2f dB)',
        [rows[i].Kbps, rows[i].SnrDb]));
      Exit;
    end;

  Log(Format('size ordering and theory hold across %d steps', [n]));
  Log(Format('64 kbps %.2f dB, 320 kbps %.2f dB', [rows[0].SnrDb,
    rows[n - 1].SnrDb]));
  Log('RESULT: PASS');
  Result := True;
end;

end.
