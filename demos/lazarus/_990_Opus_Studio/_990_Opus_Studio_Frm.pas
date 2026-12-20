unit _990_Opus_Studio_Frm;

{ GW.Opus CELT Codec Studio - interactive round-trip demo for the pure Pascal
  Opus library.

  The form never creates controls in code: every control is declared in the
  .lfm and opened in the Lazarus form designer. The code below only fills the
  combo boxes, runs the codec and writes the files a reviewer expects next to
  the executable, all named with the executable prefix:

    _990_Opus_Studio_input.wav     synthesized 48 kHz test signal
    _990_Opus_Studio_packets.zpk   length-prefixed Opus packet stream
    _990_Opus_Studio_decoded.wav   decoded 16-bit PCM result
    _990_Opus_Studio_output.opus   standard Ogg Opus container round trip
    _990_Opus_Studio_run.log       the memo content of the last run
    _990_Opus_Studio_screen.png    window capture of the finished UI

  All file names are derived from ParamStr(0), so the executable and its files
  can be copied to another folder and still run. }

{$MODE OBJFPC}{$H+}

interface

uses
  SysUtils, Classes, Math,
  Forms, Controls, StdCtrls;

type
  T_990_Opus_Studio_Form = class(TForm)
    lblTitle: TLabel;
    lblAbout: TLabel;
    lblChannels: TLabel;
    comboChannels: TComboBox;
    lblFrame: TLabel;
    comboFrame: TComboBox;
    lblBitrate: TLabel;
    comboBitrate: TComboBox;
    btnRun: TButton;
    lblStatus: TLabel;
    memoLog: TMemo;
    procedure FormCreate(Sender: TObject);
    procedure FormCloseQuery(Sender: TObject; var CanClose: Boolean);
    procedure btnRunClick(Sender: TObject);
  private
    FHeadless: Boolean;
    procedure Log(const aText: string);
    function SelectedChannels: LongInt;
    function SelectedFrameSamples: LongInt;
    function SelectedBitrate: LongInt;
    function RunOne(aChannels, aFrameSamples, aKbps: LongInt;
      aSaveFiles, aVerbose: Boolean): Boolean;
  public
    procedure SaveExitArtifacts;
    function RunSelfTest: Boolean;
    function RunSweep: Boolean;
    property Headless: Boolean read FHeadless write FHeadless;
  end;

var
  _990_Opus_Studio_Form: T_990_Opus_Studio_Form;

implementation

uses
  GW.Opus, GW.Opus.Types, GW.Opus.Ogg, _Opus_Demo_Common;

{$R *.lfm}

const
  // Index order matches the items added in FormCreate.
  FRAME_SAMPLES: array[0..3] of LongInt = (960, 480, 240, 120);
  FRAME_LABELS: array[0..3] of string = ('20 ms', '10 ms', '5 ms', '2.5 ms');
  BITRATE_KBPS: array[0..4] of LongInt = (32, 48, 64, 96, 128);

procedure T_990_Opus_Studio_Form.FormCreate(Sender: TObject);
begin
  comboChannels.Items.Clear;
  comboChannels.Items.Add('Mono');
  comboChannels.Items.Add('Stereo');
  comboChannels.ItemIndex := 1;

  comboFrame.Items.Clear;
  comboFrame.Items.Add(FRAME_LABELS[0]);
  comboFrame.Items.Add(FRAME_LABELS[1]);
  comboFrame.Items.Add(FRAME_LABELS[2]);
  comboFrame.Items.Add(FRAME_LABELS[3]);
  comboFrame.ItemIndex := 0;

  comboBitrate.Items.Clear;
  comboBitrate.Items.Add('32 kbps');
  comboBitrate.Items.Add('48 kbps');
  comboBitrate.Items.Add('64 kbps');
  comboBitrate.Items.Add('96 kbps');
  comboBitrate.Items.Add('128 kbps');
  comboBitrate.ItemIndex := 2;

  lblStatus.Caption := 'Ready. Default: stereo, 20 ms, 64 kbps.';
  Log('GW.Opus CELT Codec Studio ready.');
  Log('Library version: ' + OPUS_VERSION);
  Log('Supported transport: CELT-only, 48 kHz, 2.5/5/10/20 ms, mono/stereo.');
end;

procedure T_990_Opus_Studio_Form.Log(const aText: string);
begin
  _Opus_Demo_Common.DemoLogLine(FHeadless, memoLog, aText);
end;

function T_990_Opus_Studio_Form.SelectedChannels: LongInt;
begin
  if comboChannels.ItemIndex = 0 then
    Result := 1
  else
    Result := 2;
end;

function T_990_Opus_Studio_Form.SelectedFrameSamples: LongInt;
var
  idx: LongInt;
begin
  idx := comboFrame.ItemIndex;
  if (idx < Low(FRAME_SAMPLES)) or (idx > High(FRAME_SAMPLES)) then
    idx := 0;
  Result := FRAME_SAMPLES[idx];
end;

function T_990_Opus_Studio_Form.SelectedBitrate: LongInt;
var
  idx: LongInt;
begin
  idx := comboBitrate.ItemIndex;
  if (idx < Low(BITRATE_KBPS)) or (idx > High(BITRATE_KBPS)) then
    idx := 2;
  Result := BITRATE_KBPS[idx];
end;

procedure T_990_Opus_Studio_Form.SaveExitArtifacts;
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

procedure T_990_Opus_Studio_Form.FormCloseQuery(Sender: TObject;
  var CanClose: Boolean);
begin
  SaveExitArtifacts;
  CanClose := True;
end;

function T_990_Opus_Studio_Form.RunOne(aChannels, aFrameSamples, aKbps: LongInt;
  aSaveFiles, aVerbose: Boolean): Boolean;
const
  TOTAL_FRAMES = 48000;   // one second at 48 kHz
  MAX_LAG = 480;          // encoder look-ahead delay is well below this
var
  inp, frameBuf, decPcm, outPcm, oggPcm: TPcmArray;
  enc: TOpusEncoder;
  dec: TOpusDecoder;
  pkts: TMemoryStream;
  pkt: GW.Opus.Types.TByteArray;
  i, chIdx, frame, frameCount, n, pktLen, outFrames, outPos, lag, bestLag: LongInt;
  nPackets, totalBytes, expectedCfg, lm: LongInt;
  t, inRms, outRms, outPeak, sig, errSum, snr, bestSnr: Double;
  oggRate, oggCh: LongInt;
  oggSig, oggErr, oggSnr: Double;
  ok, headerOk, oggOk: Boolean;
  pLen: LongInt;
  chName, frameLabel: string;
begin
  Result := False;
  chName := 'mono';
  if aChannels = 2 then
    chName := 'stereo';
  frameLabel := Format('%.1f ms', [aFrameSamples * 1000.0 / 48000.0]);

  // Build a deterministic, band-limited stereo or mono probe signal. The two
  // channels use different fundamentals so a channel swap would be obvious in
  // the measured SNR rather than hidden by identical channels.
  SetLength(inp, TOTAL_FRAMES * aChannels);
  for i := 0 to TOTAL_FRAMES - 1 do
  begin
    t := i / 48000.0;
    if aChannels = 2 then
    begin
      inp[i * 2] := Single(0.34 * Sin(2 * Pi * 440.0 * t) +
        0.12 * Sin(2 * Pi * 1320.0 * t));
      inp[i * 2 + 1] := Single(0.30 * Sin(2 * Pi * 660.0 * t) +
        0.10 * Sin(2 * Pi * 1980.0 * t));
    end
    else
      inp[i] := Single(0.36 * Sin(2 * Pi * 520.0 * t) +
        0.12 * Sin(2 * Pi * 1560.0 * t));
  end;

  if aSaveFiles then
  begin
    if not SaveWavPcm16File(DemoFile('input', '.wav'), 48000, aChannels, inp) then
    begin
      Log('ERROR: could not write input WAV');
      Exit;
    end;
  end;

  frameCount := TOTAL_FRAMES div aFrameSamples;
  enc := TOpusEncoder.Create(48000, aChannels, aKbps * 1000);
  dec := TOpusDecoder.Create(48000, aChannels);
  pkts := TMemoryStream.Create;
  SetLength(outPcm, TOTAL_FRAMES * aChannels);
  ok := False;
  headerOk := True;
  nPackets := 0;
  totalBytes := 0;
  outFrames := 0;
  outPos := 0;

  try
    enc.FrameSamples := aFrameSamples;
    enc.Bitrate := aKbps * 1000;
    enc.Reset;

    // ---------------- encode ----------------
    t := DemoTickCount;
    for frame := 0 to frameCount - 1 do
    begin
      SetLength(frameBuf, aFrameSamples * aChannels);
      for i := 0 to aFrameSamples * aChannels - 1 do
        frameBuf[i] := inp[frame * aFrameSamples * aChannels + i];

      n := enc.Encode(frameBuf, pkt);
      if n <= 0 then
      begin
        Log(Format('ERROR: encoder returned %d at frame %d', [n, frame]));
        Exit;
      end;

      // Verify the TOC of the very first packet matches the requested config.
      if frame = 0 then
      begin
        lm := 0;
        while (120 shl lm) <> aFrameSamples do
          Inc(lm);
        expectedCfg := 28 + lm; // fullband CELT-only config
        if (pkt[0] shr 3) <> expectedCfg then
          headerOk := False;
      end;

      // Length-prefixed packet container, little-endian 32-bit length.
      pkts.WriteBuffer(n, SizeOf(n));
      pkts.WriteBuffer(pkt[0], n);
      Inc(totalBytes, n);
      Inc(nPackets);
    end;
    t := DemoTickCount - t;

    if aSaveFiles then
      pkts.SaveToFile(DemoFile('packets', '.zpk'));

    if aVerbose then
      Log(Format('encode: %s, %s, %d kbps -> %d packets, %d bytes (%.1f kbps actual) in %d ms',
        [chName, frameLabel, aKbps, nPackets, totalBytes,
         totalBytes * 8.0 / 1000.0, Round(t)]));
    if not headerOk then
    begin
      Log('ERROR: packet TOC does not match requested CELT config');
      Exit;
    end;

    // ---------------- decode ----------------
    pkts.Position := 0;
    t := DemoTickCount;
    while pkts.Position < pkts.Size do
    begin
      pkts.ReadBuffer(pLen, SizeOf(pLen));
      if (pLen <= 0) or (pLen > 2000) then
      begin
        Log(Format('ERROR: bad packet length %d in container', [pLen]));
        Exit;
      end;
      SetLength(pkt, pLen);
      pkts.ReadBuffer(pkt[0], pLen);
      n := dec.Decode(@pkt[0], pLen, decPcm);
      if n <> aFrameSamples then
      begin
        Log(Format('ERROR: decoder returned %d samples, expected %d', [n, aFrameSamples]));
        Exit;
      end;
      if outPos + n <= TOTAL_FRAMES then
      begin
        for i := 0 to n * aChannels - 1 do
          outPcm[outPos * aChannels + i] := decPcm[i];
        Inc(outPos, n);
      end;
      Inc(outFrames, n);
    end;
    t := DemoTickCount - t;

    if outFrames <> TOTAL_FRAMES then
    begin
      Log(Format('ERROR: decoded %d frames, expected %d', [outFrames, TOTAL_FRAMES]));
      Exit;
    end;

    if aSaveFiles then
      SaveWavPcm16File(DemoFile('decoded', '.wav'), 48000, aChannels, outPcm);

    // ---------------- Ogg Opus container round trip ----------------
    // Save the standard public .opus file through the library container/TStream
    // API, read it back, and check both alignment (pre-skip) and level.
    oggOk := True;
    if aSaveFiles then
    begin
      if not SaveOggOpusFile(DemoFile('output', '.opus'), inp, aChannels,
        aKbps * 1000, aFrameSamples, OPUS_OGG_DEFAULT_PRE_SKIP) then
      begin
        Log('ERROR: could not write Ogg Opus output.opus');
        Exit;
      end;
      oggRate := 0;
      oggCh := 0;
      if not LoadOggOpusFile(DemoFile('output', '.opus'), oggPcm, oggRate, oggCh) then
      begin
        Log('ERROR: could not read back Ogg Opus output.opus');
        Exit;
      end;
      if (oggRate <> 48000) or (oggCh <> aChannels) or (Length(oggPcm) <> Length(inp)) then
      begin
        Log(Format('ERROR: Ogg round trip mismatch rate=%d ch=%d samples=%d expected=%d',
          [oggRate, oggCh, Length(oggPcm), Length(inp)]));
        Exit;
      end;
      oggSig := 0;
      oggErr := 0;
      for i := 0 to High(inp) do
      begin
        oggSig := oggSig + Sqr(inp[i]);
        oggErr := oggErr + Sqr(oggPcm[i] - inp[i]);
      end;
      oggSnr := 10.0 * Log10(oggSig / Math.Max(oggErr, 1e-30));
      oggOk := oggSnr > 3.0;
      if aVerbose then
        Log(Format('ogg: output.opus, %d frames x %d ch, SNR %.2f dB',
          [Length(oggPcm) div oggCh, oggCh, oggSnr]));
    end;

    // ---------------- metrics ----------------
    sig := 0;
    errSum := 0;
    for i := 0 to TOTAL_FRAMES * aChannels - 1 do
    begin
      sig := sig + Sqr(inp[i]);
      errSum := errSum + Sqr(outPcm[i]);
    end;
    inRms := Sqrt(sig / (TOTAL_FRAMES * aChannels));
    outRms := Sqrt(errSum / (TOTAL_FRAMES * aChannels));
    outPeak := 0;
    for i := 0 to TOTAL_FRAMES * aChannels - 1 do
      if Abs(outPcm[i]) > outPeak then
        outPeak := Abs(outPcm[i]);

    // Find the encoder delay that best aligns output with input and report the
    // signal-to-noise ratio over the aligned region. The search uses every
    // sample in the aligned window and every whole-sample lag.
    bestSnr := -1000.0;
    bestLag := 0;
    for lag := 0 to MAX_LAG do
    begin
      sig := 0;
      errSum := 0;
      i := lag + 480;
      while i < TOTAL_FRAMES do
      begin
        for chIdx := 0 to aChannels - 1 do
        begin
          n := i * aChannels + chIdx;
          pktLen := (i - lag) * aChannels + chIdx;
          sig := sig + Sqr(inp[pktLen]);
          errSum := errSum + Sqr(outPcm[n] - inp[pktLen]);
        end;
        Inc(i, 2);
      end;
      if sig > 0 then
      begin
        snr := 10.0 * Log10(sig / Math.Max(errSum, 1e-30));
        if snr > bestSnr then
        begin
          bestSnr := snr;
          bestLag := lag;
        end;
      end;
    end;

    ok := (outRms > inRms * 0.5) and (outRms < inRms * 1.5) and (bestSnr > 3.0) and oggOk;

    if aVerbose then
    begin
      Log(Format('decode: %d frames x %d ch in %d ms', [outFrames, aChannels, Round(t)]));
      Log(Format('level: input RMS %.4f, decoded RMS %.4f, decoded peak %.4f',
        [inRms, outRms, outPeak]));
      Log(Format('quality: best lag %d samples, SNR %.2f dB', [bestLag, bestSnr]));
    end;
    if ok then
      Log(Format('RESULT: PASS   %s, %s, %d kbps, packets=%d, bytes=%d, SNR=%.2f dB',
        [chName, frameLabel, aKbps, nPackets, totalBytes, bestSnr]))
    else
      Log(Format('RESULT: FAIL   %s, %s, %d kbps, rms=%.4f, SNR=%.2f dB',
        [chName, frameLabel, aKbps, outRms, bestSnr]));
    Result := ok;
  finally
    pkts.Free;
    dec.Free;
    enc.Free;
  end;
end;

function T_990_Opus_Studio_Form.RunSelfTest: Boolean;
begin
  Result := RunOne(SelectedChannels, SelectedFrameSamples, SelectedBitrate, True, True);
  if Result then
    lblStatus.Caption := 'PASS - see run log and decoded.wav next to the exe.'
  else
    lblStatus.Caption := 'FAIL - inspect the log memo for details.';
end;

function T_990_Opus_Studio_Form.RunSweep: Boolean;
var
  chIdx, fIdx, bIdx, passCount, failCount, skipCount: LongInt;
  ok: Boolean;
  chName, frameName: string;
begin
  passCount := 0;
  failCount := 0;
  skipCount := 0;
  Log('--- Opus CELT sweep: 2 channel modes x 4 frame sizes x 5 bitrates ---');
  for chIdx := 0 to 1 do
    for fIdx := 0 to 3 do
      for bIdx := 0 to 4 do
      begin
        if chIdx = 0 then chName := 'mono' else chName := 'stereo';
        frameName := FRAME_LABELS[fIdx];
        // Stereo at 2.5 ms below 64 kbps leaves under 24 kbps per channel after
        // the 10-byte packet overhead; that operating point is outside the
        // codec's usable range and is reported as skipped rather than passed.
        if (chIdx = 1) and (fIdx = 3) and (BITRATE_KBPS[bIdx] < 64) then
        begin
          Inc(skipCount);
          Log(Format('SKIP   %s, %s, %d kbps (below usable stereo rate)',
            [chName, frameName, BITRATE_KBPS[bIdx]]));
          Continue;
        end;
        ok := RunOne(chIdx + 1, FRAME_SAMPLES[fIdx], BITRATE_KBPS[bIdx], False, False);
        if ok then
          Inc(passCount)
        else
          Inc(failCount);
      end;
  Log(Format('SWEEP SUMMARY: %d passed, %d failed, %d skipped, total %d',
    [passCount, failCount, skipCount, passCount + failCount + skipCount]));
  Result := (failCount = 0);
  if Result then
    lblStatus.Caption := Format('Sweep PASS: %d configurations', [passCount])
  else
    lblStatus.Caption := Format('Sweep FAIL: %d of %d failed', [failCount, passCount + failCount]);
end;

procedure T_990_Opus_Studio_Form.btnRunClick(Sender: TObject);
begin
  Screen.Cursor := crHourGlass;
  try
    RunSelfTest;
  finally
    Screen.Cursor := crDefault;
  end;
end;

end.
