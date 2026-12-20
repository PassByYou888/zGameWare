unit GW.FLAC.Encoder;

{ ****************************************************************************** }
{ * Z.FLAC.Encoder                                                           * }
{ * ------------------------------------------------------------------------ * }
{ * Native FLAC encoder (RFC 9639).                                          * }
{ *                                                                          * }
{ * Per frame:                                                               * }
{ *   1. update the running MD5 over the interleaved source samples          * }
{ *   2. for stereo build L, R, mid=(L+R)>>1 and side=L-R and pick the       * }
{ *      decorrelation mode whose two subframes cost the fewest bits         * }
{ *   3. per channel try CONSTANT, VERBATIM, FIXED orders 0..4 and LPC       * }
{ *      orders 1..MaxLpcOrder (windowed autocorrelation + Levinson-Durbin,  * }
{ *      coefficients quantised to 15 bit with a power-of-two shift)        * }
{ *   4. code the residual with partitioned Rice (4 bit or 5 bit parameter,  * }
{ *      raw escape for uniform data), searching partition orders            * }
{ *   5. write the frame header, subframes, CRC-8 and CRC-16                 * }
{ *                                                                          * }
{ * STREAMINFO is written as a placeholder first and rewritten in place when * }
{ * Finish is called, so the output stream only has to be seekable, never    * }
{ * buffered as a whole.                                                     * }
{ ****************************************************************************** }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Math, Z.Core,
  GW.FLAC.Types, GW.FLAC.CRC, GW.FLAC.BitIO, GW.FLAC.MD5, GW.FLAC.Metadata;

type
  { One residual partition plan: method 0 is 4-bit Rice parameters with
    escape code 15, method 1 is 5-bit parameters with escape code 31. }
  TFLACPartitionPlan = record
    Method: Integer;
    PartOrder: Integer;
    TotalBits: Int64;
    Param: array [0 .. 255] of Byte;
    IsEscape: array [0 .. 255] of Byte;
    EscapeBits: array [0 .. 255] of Byte;
  end;

  TFLACSubframePlan = record
    Kind: Integer;          { 0 constant, 1 verbatim, 2 fixed, 3 LPC }
    Order: Integer;
    Wasted: Integer;
    EffBits: Integer;
    Precision: Integer;
    Shift: Integer;
    Coefs: array [0 .. FLAC_MAX_LPC_ORDER - 1] of Int64;
    Res: TFLACPartitionPlan;
    TotalBits: Int64;
  end;

  TFLACEncoder = class
  private
    FOut: TCore_Stream;
    FSampleRate: Integer;
    FChannels: Integer;
    FBitsPerSample: Integer;
    FBlockSize: Integer;
    FLevel: Integer;
    FMaxLpcOrder: Integer;
    FMaxPartOrder: Integer;
    FWriteVorbis: Boolean;
    FVendor: string;
    FInfo: TFLACStreamInfo;
    FHeaderWritten: Boolean;
    FFinished: Boolean;
    FError: string;
    FWriter: TFLACBitWriter;
    FMD5: TFLACMD5Context;
    FPending: array of Int32;
    FPendingFrames: Integer;
    FSignals: array [0 .. 3] of array of Int64;
    FShift: array of Int64;
    FShiftD: array of Double;
    FResidual: array of Int64;
    FPlans: array [0 .. 3] of TFLACSubframePlan;
    FMD5Bytes: array of Byte;
    FFrameCounter: Int64;
    FSamplesBufferedTotal: Int64;
    FMinFrameSize: Int64;
    FMaxFrameSize: Int64;
    FMinBlockSeen: Integer;
    FMaxBlockSeen: Integer;
    FBuiltFrames: Int64;
    procedure SetLevelParams;
    procedure EnsureWorkBuffers(aCount: Integer);
    procedure UpdateMD5Block(const aPCM: PInt32; aFrames: Integer);
    procedure FillStereoSignals(aInterleaved: PInt32; aFrames: Integer);
    procedure FillChannelSignal(aInterleaved: PInt32; aFrames, aChannels, aChannel: Integer);
    procedure ComputeFixedResidual(const aSig: PInt64; aCount, aOrder: Integer; aOut: PInt64);
    procedure ComputeLpcResidual(const aSig: PInt64; aCount, aOrder, aShift: Integer;
      const aCoefs: array of Int64; aOut: PInt64);
    procedure EvaluatePartition(const aRes: PInt64; aCount, aParamBits, aEscapeParam: Integer;
      out aK: Integer; out aIsEscape, aEscapeBits: Byte; out aCost: Int64);
    procedure FindBestResidualCoding(const aRes: PInt64; aCount, aBlockSize, aPredictorOrder: Integer;
      var aPartPlan: TFLACPartitionPlan);
    procedure AnalyzeSubframe(const aSig: PInt64; aCount, aBits: Integer;
      var aPlan: TFLACSubframePlan);
    procedure EmitResidual(const aRes: PInt64; aBlockSize, aPredictorOrder: Integer;
      const aPartPlan: TFLACPartitionPlan);
    procedure EmitSubframe(const aSig: PInt64; aCount: Integer;
      const aPlan: TFLACSubframePlan);
    procedure WriteFrameHeader(aFrames, aAssignment: Integer);
    function EncodeBlock(const aInterleaved: PInt32; aFrames: Integer): Boolean;
  public
    constructor Create(aOutStream: TCore_Stream);
    destructor Destroy; override;

    { Validates the settings and writes "fLaC" plus the metadata blocks with a
      placeholder STREAMINFO. Call once before WriteSamples. }
    function WriteHeader(aSampleRate, aChannels, aBitsPerSample, aBlockSize,
      aCompressionLevel: Integer; aWriteVorbisComment: Boolean;
      const aVendor: string): Boolean;

    { Encodes interleaved Int32 samples; blocks are emitted as soon as a full
      block is buffered. Returns False with LastError set on failure. }
    function WriteSamples(const aPCM: PInt32; aFrames: Integer): Boolean;

    { Flushes the final partial block, computes the MD5 and rewrites
      STREAMINFO (total samples, MD5, min/max frame size). }
    function Finish: Boolean;

    property Info: TFLACStreamInfo read FInfo;
    property LastError: string read FError;
    property FrameCount: Int64 read FBuiltFrames;
    property SamplesWritten: Int64 read FSamplesBufferedTotal;
    property MinFrameSize: Int64 read FMinFrameSize;
    property MaxFrameSize: Int64 read FMaxFrameSize;
    property CompressionLevel: Integer read FLevel;
  end;

{ Level table used by the encoder and exposed for documentation/tests:
  0: fixed only, no partition search; 1: fixed + partitions;
  2..8: LPC orders 4/6/8/12/16/24/32 with increasing partition orders. }
procedure FLACLevelParams(aLevel: Integer; out aMaxLpcOrder, aMaxPartOrder: Integer);

implementation

procedure FLACLevelParams(aLevel: Integer; out aMaxLpcOrder, aMaxPartOrder: Integer);
begin
  case aLevel of
    0: begin aMaxLpcOrder := 0; aMaxPartOrder := 0; end;
    1: begin aMaxLpcOrder := 0; aMaxPartOrder := 2; end;
    2: begin aMaxLpcOrder := 4; aMaxPartOrder := 3; end;
    3: begin aMaxLpcOrder := 6; aMaxPartOrder := 4; end;
    4: begin aMaxLpcOrder := 8; aMaxPartOrder := 5; end;
    5: begin aMaxLpcOrder := 12; aMaxPartOrder := 6; end;
    6: begin aMaxLpcOrder := 16; aMaxPartOrder := 6; end;
    7: begin aMaxLpcOrder := 24; aMaxPartOrder := 7; end;
  else
    begin aMaxLpcOrder := 32; aMaxPartOrder := 8; end;
  end;
end;

{ ---------------------------------------------------------------------------
  Lifecycle
  --------------------------------------------------------------------------- }

constructor TFLACEncoder.Create(aOutStream: TCore_Stream);
begin
  inherited Create;
  FOut := aOutStream;
  FWriter := TFLACBitWriter.Create;
  FBlockSize := 4096;
  FLevel := 5;
  FSampleRate := 44100;
  FChannels := 2;
  FBitsPerSample := 16;
  FWriteVorbis := True;
  FVendor := 'Z.FLAC ' + FLAC_LIBRARY_VERSION;
  FHeaderWritten := False;
  FFinished := False;
  FError := '';
  FPendingFrames := 0;
  FFrameCounter := 0;
  FSamplesBufferedTotal := 0;
  FMinFrameSize := 0;
  FMaxFrameSize := 0;
  FMinBlockSeen := 0;
  FMaxBlockSeen := 0;
  FBuiltFrames := 0;
  SetLevelParams;
end;

destructor TFLACEncoder.Destroy;
begin
  FWriter.Free;
  inherited Destroy;
end;

procedure TFLACEncoder.SetLevelParams;
begin
  FLACLevelParams(FLevel, FMaxLpcOrder, FMaxPartOrder);
end;

procedure TFLACEncoder.EnsureWorkBuffers(aCount: Integer);
var
  i: Integer;
begin
  if aCount < 1 then
    aCount := 1;
  if Length(FShift) < aCount then
  begin
    SetLength(FShift, aCount);
    SetLength(FShiftD, aCount);
    SetLength(FResidual, aCount);
    for i := 0 to 3 do
      SetLength(FSignals[i], aCount);
  end;
end;

function TFLACEncoder.WriteHeader(aSampleRate, aChannels, aBitsPerSample, aBlockSize,
  aCompressionLevel: Integer; aWriteVorbisComment: Boolean;
  const aVendor: string): Boolean;
begin
  Result := False;
  FError := '';
  try
    if FOut = nil then
    begin
      FError := 'output stream is nil';
      Exit;
    end;
    if FHeaderWritten then
    begin
      FError := 'WriteHeader called twice';
      Exit;
    end;
    if (aSampleRate < 1) or (aSampleRate > 1048575) then
    begin
      FError := Format('sample rate %d outside 1..1048575', [aSampleRate]);
      Exit;
    end;
    if (aChannels < 1) or (aChannels > FLAC_MAX_CHANNELS) then
    begin
      FError := Format('channel count %d outside 1..8', [aChannels]);
      Exit;
    end;
    if (aBitsPerSample < FLAC_MIN_BITS_PER_SAMPLE) or
       (aBitsPerSample > FLAC_MAX_BITS_PER_SAMPLE) then
    begin
      FError := Format('bits per sample %d outside 4..32', [aBitsPerSample]);
      Exit;
    end;
    if (aBlockSize < 16) or (aBlockSize > FLAC_MAX_BLOCK_SIZE) then
    begin
      FError := Format('block size %d outside 16..65535', [aBlockSize]);
      Exit;
    end;
    if (aCompressionLevel < 0) or (aCompressionLevel > 8) then
    begin
      FError := Format('compression level %d outside 0..8', [aCompressionLevel]);
      Exit;
    end;

    FSampleRate := aSampleRate;
    FChannels := aChannels;
    FBitsPerSample := aBitsPerSample;
    FBlockSize := aBlockSize;
    FLevel := aCompressionLevel;
    FWriteVorbis := aWriteVorbisComment;
    if aVendor <> '' then
      FVendor := aVendor
    else
      FVendor := 'Z.FLAC ' + FLAC_LIBRARY_VERSION;
    SetLevelParams;

    FillChar(FInfo, SizeOf(FInfo), 0);
    FInfo.MinBlockSize := FBlockSize;
    FInfo.MaxBlockSize := FBlockSize;
    FInfo.SampleRate := FSampleRate;
    FInfo.Channels := FChannels;
    FInfo.BitsPerSample := FBitsPerSample;

    FOut.Position := 0;
    FLACWriteMetadata(FOut, FInfo, FWriteVorbis, FVendor, []);
    FHeaderWritten := True;
    FFinished := False;
    FPendingFrames := 0;
    FFrameCounter := 0;
    FSamplesBufferedTotal := 0;
    FBuiltFrames := 0;
    FMinFrameSize := 0;
    FMaxFrameSize := 0;
    FMinBlockSeen := 0;
    FMaxBlockSeen := 0;
    FLACMD5Init(FMD5);
    SetLength(FPending, FBlockSize * FChannels);
    Result := True;
  except
    on e: Core_Exception do
    begin
      FError := 'header write failed: ' + e.Message;
      Result := False;
    end;
  end;
end;

{ ---------------------------------------------------------------------------
  Sample input and MD5
  --------------------------------------------------------------------------- }

procedure TFLACEncoder.UpdateMD5Block(const aPCM: PInt32; aFrames: Integer);
var
  bytesPerSample, total, i, j, pos: Integer;
  ub: UInt32;
begin
  bytesPerSample := (FBitsPerSample + 7) div 8;
  total := aFrames * FChannels;
  if Length(FMD5Bytes) < total * bytesPerSample then
    SetLength(FMD5Bytes, total * bytesPerSample);
  pos := 0;
  for i := 0 to total - 1 do
  begin
    { Sign-extended little-endian samples, matching the FLAC MD5 rule. }
    ub := UInt32(aPCM[i]);
    for j := 0 to bytesPerSample - 1 do
    begin
      FMD5Bytes[pos] := Byte((ub shr (j * 8)) and $FF);
      Inc(pos);
    end;
  end;
  if pos > 0 then
    FLACMD5Update(FMD5, @FMD5Bytes[0], pos);
end;

function TFLACEncoder.WriteSamples(const aPCM: PInt32; aFrames: Integer): Boolean;
var
  offset, take, i: Integer;
  src, dst: PInt32;
begin
  Result := False;
  FError := '';
  if not FHeaderWritten then
  begin
    FError := 'WriteSamples called before WriteHeader';
    Exit;
  end;
  if FFinished then
  begin
    FError := 'WriteSamples called after Finish';
    Exit;
  end;
  if aFrames < 0 then
  begin
    FError := 'negative frame count';
    Exit;
  end;
  if aFrames = 0 then
    Exit(True);
  if aPCM = nil then
  begin
    FError := 'sample pointer is nil';
    Exit;
  end;
  if FSamplesBufferedTotal + aFrames > (Int64(1) shl 36) - 1 then
  begin
    FError := 'total sample count exceeds the 36-bit FLAC limit';
    Exit;
  end;
  try
    UpdateMD5Block(aPCM, aFrames);
    Inc(FSamplesBufferedTotal, aFrames);

    offset := 0;
    while offset < aFrames do
    begin
      take := FBlockSize - FPendingFrames;
      if take > aFrames - offset then
        take := aFrames - offset;
      src := @aPCM[offset * FChannels];
      dst := @FPending[FPendingFrames * FChannels];
      i := 0;
      while i < take * FChannels do
      begin
        dst[i] := src[i];
        Inc(i);
      end;
      Inc(FPendingFrames, take);
      Inc(offset, take);
      if FPendingFrames = FBlockSize then
      begin
        if not EncodeBlock(@FPending[0], FPendingFrames) then
          Exit(False);
        FPendingFrames := 0;
      end;
    end;
    Result := True;
  except
    on e: Core_Exception do
    begin
      FError := 'sample write failed: ' + e.Message;
      Result := False;
    end;
  end;
end;

function TFLACEncoder.Finish: Boolean;
var
  digest: TFLACMD5Digest;
begin
  Result := False;
  FError := '';
  if not FHeaderWritten then
  begin
    FError := 'Finish called before WriteHeader';
    Exit;
  end;
  if FFinished then
    Exit(True);
  try
    if FPendingFrames > 0 then
    begin
      if not EncodeBlock(@FPending[0], FPendingFrames) then
        Exit(False);
      FPendingFrames := 0;
    end;

    FLACMD5Final(FMD5, digest);
    FInfo.MD5 := digest;
    FInfo.TotalSamples := FSamplesBufferedTotal;
    FInfo.MinBlockSize := FBlockSize;
    FInfo.MaxBlockSize := FBlockSize;
    FInfo.MinFrameSize := Integer(FMinFrameSize);
    FInfo.MaxFrameSize := Integer(FMaxFrameSize);
    FLACRewriteStreamInfo(FOut, FInfo);
    FFinished := True;
    Result := True;
  except
    on e: Core_Exception do
    begin
      FError := 'finish failed: ' + e.Message;
      Result := False;
    end;
  end;
end;

{ ---------------------------------------------------------------------------
  Signal preparation
  --------------------------------------------------------------------------- }

procedure TFLACEncoder.FillStereoSignals(aInterleaved: PInt32; aFrames: Integer);
var
  i: Integer;
  l, r: Int64;
begin
  for i := 0 to aFrames - 1 do
  begin
    l := aInterleaved[i * 2];
    r := aInterleaved[i * 2 + 1];
    FSignals[0][i] := l;
    FSignals[1][i] := r;
    FSignals[2][i] := FLACArithmeticShiftRight(l + r, 1);
    FSignals[3][i] := l - r;
  end;
end;

procedure TFLACEncoder.FillChannelSignal(aInterleaved: PInt32; aFrames, aChannels,
  aChannel: Integer);
var
  i: Integer;
begin
  for i := 0 to aFrames - 1 do
    FSignals[0][i] := aInterleaved[i * aChannels + aChannel];
end;

{ ---------------------------------------------------------------------------
  Predictors
  --------------------------------------------------------------------------- }

procedure TFLACEncoder.ComputeFixedResidual(const aSig: PInt64; aCount, aOrder: Integer;
  aOut: PInt64);
var
  i: Integer;
  pred: Int64;
begin
  for i := aOrder to aCount - 1 do
  begin
    case aOrder of
      0: pred := 0;
      1: pred := aSig[i - 1];
      2: pred := 2 * aSig[i - 1] - aSig[i - 2];
      3: pred := 3 * aSig[i - 1] - 3 * aSig[i - 2] + aSig[i - 3];
    else
      pred := 4 * aSig[i - 1] - 6 * aSig[i - 2] + 4 * aSig[i - 3] - aSig[i - 4];
    end;
    aOut[i - aOrder] := aSig[i] - pred;
  end;
end;

procedure TFLACEncoder.ComputeLpcResidual(const aSig: PInt64; aCount, aOrder, aShift: Integer;
  const aCoefs: array of Int64; aOut: PInt64);
var
  i, j: Integer;
  sum, pred: Int64;
begin
  for i := aOrder to aCount - 1 do
  begin
    sum := 0;
    for j := 0 to aOrder - 1 do
      sum := sum + aCoefs[j] * aSig[i - 1 - j];
    pred := FLACArithmeticShiftRight(sum, aShift);
    aOut[i - aOrder] := aSig[i] - pred;
  end;
end;

{ ---------------------------------------------------------------------------
  Residual coding search
  --------------------------------------------------------------------------- }

procedure TFLACEncoder.EvaluatePartition(const aRes: PInt64; aCount, aParamBits,
  aEscapeParam: Integer; out aK: Integer; out aIsEscape, aEscapeBits: Byte;
  out aCost: Int64);
var
  i, c, k, maxK, k0, candCount: Integer;
  u, sumU, maxU, sumShift, sh: UInt64;
  mean, bits: Double;
  candidates: array [0 .. 7] of Integer;
  cost, bestCost, escCost: Int64;
  escapeBits: Integer;

  procedure AddCandidate(aVal: Integer);
  var
    t: Integer;
  begin
    if aVal < 0 then
      aVal := 0;
    if aVal > maxK then
      aVal := maxK;
    for t := 0 to candCount - 1 do
      if candidates[t] = aVal then
        Exit;
    if candCount <= High(candidates) then
    begin
      candidates[candCount] := aVal;
      Inc(candCount);
    end;
  end;

begin
  aK := 0;
  aIsEscape := 0;
  aEscapeBits := 0;
  aCost := High(Int64);
  if aCount <= 0 then
  begin
    aCost := aParamBits;
    Exit;
  end;

  sumU := 0;
  maxU := 0;
  for i := 0 to aCount - 1 do
  begin
    u := FLACZigZagEncode(aRes[i]);
    if u > maxU then
      maxU := u;
    if sumU <= High(UInt64) - u then
      Inc(sumU, u)
    else
      sumU := High(UInt64);
  end;

  escapeBits := FLACBitLength64(maxU);
  maxK := aEscapeParam - 1;
  if maxK > 30 then
    maxK := 30;

  { Rice parameter near log2(mean * ln 2); check both neighbours exactly. }
  mean := sumU;
  mean := mean / aCount;
  if mean < 1.0 then
    k0 := 0
  else
  begin
    bits := Ln(mean * 0.6931471805599453) / Ln(2.0);
    if bits > 30.0 then
      k0 := 30
    else if bits < 0.0 then
      k0 := 0
    else
      k0 := Trunc(bits);
  end;

  candCount := 0;
  AddCandidate(k0 - 1);
  AddCandidate(k0);
  AddCandidate(k0 + 1);
  AddCandidate(maxK);

  bestCost := High(Int64);
  for c := 0 to candCount - 1 do
  begin
    k := candidates[c];
    sumShift := 0;
    for i := 0 to aCount - 1 do
    begin
      u := FLACZigZagEncode(aRes[i]);
      if k = 0 then
        sh := u
      else
        sh := u shr k;
      if sumShift <= High(UInt64) - sh then
        Inc(sumShift, sh)
      else
        sumShift := High(UInt64);
    end;
    if sumShift > UInt64(High(Int64)) then
      cost := High(Int64)
    else
      cost := Int64(aParamBits) + Int64(aCount) * (Int64(k) + 1) + Int64(sumShift);
    if cost < bestCost then
    begin
      bestCost := cost;
      aK := k;
      aIsEscape := 0;
      aEscapeBits := 0;
      aCost := cost;
    end;
  end;

  { Raw escape is only possible when the sample width fits the 5-bit field. }
  if escapeBits <= 31 then
  begin
    escCost := Int64(aParamBits) + 5 + Int64(aCount) * Int64(escapeBits);
    if escCost < bestCost then
    begin
      bestCost := escCost;
      aIsEscape := 1;
      aEscapeBits := Byte(escapeBits);
      aK := 0;
      aCost := escCost;
    end;
  end;
end;

procedure TFLACEncoder.FindBestResidualCoding(const aRes: PInt64; aCount, aBlockSize,
  aPredictorOrder: Integer; var aPartPlan: TFLACPartitionPlan);
var
  maxPO, po, partitions, partSamples: Integer;
  total0, total1: Int64;
  par0, par1: array [0 .. 255] of Byte;
  esc0, esc1: array [0 .. 255] of Byte;
  escB0, escB1: array [0 .. 255] of Byte;
  bestTotal: Int64;
  useMethod1: Boolean;
  i: Integer;

  procedure RunPartitions(aParamBits, aEscapeParam: Integer;
    var aPar, aEsc, aEscB: array of Byte; out aTotal: Int64);
  var
    pp, pcnt, pidx: Integer;
    kk: Integer;
    iesc, ebits: Byte;
    ccost: Int64;
  begin
    aTotal := 6; { 2 bit method + 4 bit partition order }
    pidx := 0;
    for pp := 0 to partitions - 1 do
    begin
      pcnt := partSamples;
      if pp = 0 then
        Dec(pcnt, aPredictorOrder);
      EvaluatePartition(@aRes[pidx], pcnt, aParamBits, aEscapeParam, kk, iesc, ebits, ccost);
      aPar[pp] := Byte(kk);
      aEsc[pp] := iesc;
      aEscB[pp] := ebits;
      Inc(aTotal, ccost);
      Inc(pidx, pcnt);
    end;
  end;

begin
  aPartPlan.Method := 0;
  aPartPlan.PartOrder := 0;
  aPartPlan.TotalBits := High(Int64);

  if aBlockSize <= 0 then
    Exit;

  { Largest partition order that divides the block and leaves every
    partition, including the first truncated one, with at least one sample. }
  maxPO := 0;
  while (maxPO < FMaxPartOrder) and (maxPO < 8) do
  begin
    if (aBlockSize mod (1 shl (maxPO + 1))) <> 0 then
      Break;
    if (aBlockSize shr (maxPO + 1)) <= aPredictorOrder then
      Break;
    Inc(maxPO);
  end;

  bestTotal := High(Int64);
  useMethod1 := False;
  for po := 0 to maxPO do
  begin
    partitions := 1 shl po;
    partSamples := aBlockSize shr po;
    RunPartitions(4, 15, par0, esc0, escB0, total0);
    RunPartitions(5, 31, par1, esc1, escB1, total1);
    if total1 < total0 then
    begin
      bestTotal := total1;
      useMethod1 := True;
    end
    else
    begin
      bestTotal := total0;
      useMethod1 := False;
    end;
    if bestTotal < aPartPlan.TotalBits then
    begin
      aPartPlan.TotalBits := bestTotal;
      if useMethod1 then
        aPartPlan.Method := 1
      else
        aPartPlan.Method := 0;
      aPartPlan.PartOrder := po;
      for i := 0 to partitions - 1 do
      begin
        if useMethod1 then
        begin
          aPartPlan.Param[i] := par1[i];
          aPartPlan.IsEscape[i] := esc1[i];
          aPartPlan.EscapeBits[i] := escB1[i];
        end
        else
        begin
          aPartPlan.Param[i] := par0[i];
          aPartPlan.IsEscape[i] := esc0[i];
          aPartPlan.EscapeBits[i] := escB0[i];
        end;
      end;
    end;
  end;
end;

{ ---------------------------------------------------------------------------
  Subframe analysis
  --------------------------------------------------------------------------- }

procedure TFLACEncoder.AnalyzeSubframe(const aSig: PInt64; aCount, aBits: Integer;
  var aPlan: TFLACSubframePlan);
var
  i, j, k, order, maxOrder, wasted, effBits, headerBits, winIdx, edge: Integer;
  orAll: UInt64;
  firstVal: Int64;
  vEqual: Boolean;
  pSig: PInt64;
  bestBits: Int64;
  r: array [0 .. FLAC_MAX_LPC_ORDER] of Double;
  c: array [0 .. FLAC_MAX_LPC_ORDER] of Double;
  tmpC: array [0 .. FLAC_MAX_LPC_ORDER] of Double;
  e, acc, kk, ki, maxAbs, ratio, scale, w: Double;
  shift, precision, maxQ: Integer;
  qCoefs: array [0 .. FLAC_MAX_LPC_ORDER - 1] of Int64;
  qr: Int64;
  sum: Int64;
  pred: Int64;
  resBits: Int64;
  candPlan: TFLACSubframePlan;
begin
  FillChar(aPlan, SizeOf(aPlan), 0);
  pSig := aSig;

  { Constant? }
  vEqual := True;
  firstVal := pSig[0];
  for i := 1 to aCount - 1 do
    if pSig[i] <> firstVal then
    begin
      vEqual := False;
      Break;
    end;
  if vEqual then
  begin
    aPlan.Kind := 0;
    aPlan.Order := 0;
    aPlan.Wasted := 0;
    aPlan.EffBits := aBits;
    aPlan.TotalBits := 8 + aBits;
    Exit;
  end;

  { Wasted low bits common to every sample. }
  orAll := 0;
  for i := 0 to aCount - 1 do
    orAll := orAll or UInt64(pSig[i]);
  wasted := FLACCountTrailingZeros64(orAll);
  if wasted > aBits - 1 then
    wasted := aBits - 1;
  effBits := aBits - wasted;
  headerBits := 8 + wasted;

  { Shifted working signal; predictors run in the effBits domain. }
  if wasted > 0 then
    for i := 0 to aCount - 1 do
      FShift[i] := FLACArithmeticShiftRight(pSig[i], wasted)
  else
    for i := 0 to aCount - 1 do
      FShift[i] := pSig[i];

  aPlan.Wasted := wasted;
  aPlan.EffBits := effBits;

  { Baseline: VERBATIM. }
  bestBits := Int64(headerBits) + Int64(aCount) * effBits;
  aPlan.Kind := 1;
  aPlan.Order := 0;
  aPlan.TotalBits := bestBits;

  { FIXED orders 0..4. }
  for order := 0 to FLAC_MAX_FIXED_ORDER do
  begin
    if order >= aCount then
      Break;
    if (FLevel = 0) and (order > 2) then
      Break;
    ComputeFixedResidual(@FShift[0], aCount, order, @FResidual[0]);
    candPlan.Res.TotalBits := High(Int64);
    FindBestResidualCoding(@FResidual[0], aCount - order, aCount, order, candPlan.Res);
    resBits := Int64(headerBits) + Int64(order) * effBits + candPlan.Res.TotalBits;
    if resBits < bestBits then
    begin
      bestBits := resBits;
      aPlan.Kind := 2;
      aPlan.Order := order;
      aPlan.TotalBits := resBits;
      aPlan.Res := candPlan.Res;
    end;
  end;

  { LPC orders 1..MaxLpcOrder via autocorrelation + Levinson-Durbin. }
  if (FMaxLpcOrder >= 1) and (aCount >= 2) then
  begin
    maxOrder := FMaxLpcOrder;
    if maxOrder > FLAC_MAX_LPC_ORDER then
      maxOrder := FLAC_MAX_LPC_ORDER;
    if maxOrder > aCount - 1 then
      maxOrder := aCount - 1;

    precision := FLAC_MAX_LPC_PRECISION;
    maxQ := (1 shl (precision - 1)) - 1;

    { Try two apodization windows: Tukey(0.5) and Hann. The autocorrelation
      matrix of a near-periodic block (for example a pure tone) is almost
      singular, so analysing the raw block leaves Levinson-Durbin
      ill-conditioned and produces predictors with a large frequency response
      error at the tone frequency. A smooth window down-weights the block
      boundary discontinuity and restores a well-conditioned Toeplitz matrix
      (libFLAC uses a Tukey(0.5) window by default for the same reason). The
      actual coded residual cost of every order is evaluated below, so the
      window that happens to suit the block wins automatically. }
    for winIdx := 0 to 1 do
    begin
      for i := 0 to aCount - 1 do
      begin
        if winIdx = 0 then
        begin
          { Tukey(0.5): raised-cosine taper over the first/last quarter. }
          edge := (aCount - 1) div 4;
          w := 1.0;
          if edge > 0 then
          begin
            if i < edge then
              w := 0.5 * (1.0 - Cos(Pi * i / edge))
            else if i > aCount - 1 - edge then
              w := 0.5 * (1.0 - Cos(Pi * (aCount - 1 - i) / edge));
          end;
        end
        else
          { Hann window. }
          w := 0.5 * (1.0 - Cos(2.0 * Pi * i / (aCount - 1)));
        FShiftD[i] := FShift[i] * w;
      end;

      for k := 0 to maxOrder do
      begin
        r[k] := 0.0;
        for i := k to aCount - 1 do
          r[k] := r[k] + FShiftD[i] * FShiftD[i - k];
      end;

      if r[0] > 0.0 then
      begin
        for j := 0 to maxOrder do
        begin
          c[j] := 0.0;
          tmpC[j] := 0.0;
        end;
        e := r[0];

        for order := 1 to maxOrder do
        begin
          if e <= r[0] * 1e-12 then
            Break;
          acc := r[order];
          for j := 1 to order - 1 do
            acc := acc - c[j] * r[order - j];
          kk := acc / e;
          if kk > 1.0 then
            kk := 1.0;
          if kk < -1.0 then
            kk := -1.0;
          for j := 1 to order - 1 do
            tmpC[j] := c[j] - kk * c[order - j];
          for j := 1 to order - 1 do
            c[j] := tmpC[j];
          c[order] := kk;
          e := e * (1.0 - kk * kk);
          if e < 0.0 then
            e := 0.0;

          { Quantise the predictor coefficients to signed `precision` bit
            values with a power-of-two shift. }
          maxAbs := 0.0;
          for j := 1 to order do
            if Abs(c[j]) > maxAbs then
              maxAbs := Abs(c[j]);
          if maxAbs < 1e-12 then
            Continue;
          if maxAbs <= maxQ then
          begin
            ratio := maxQ / maxAbs;
            ki := Ln(ratio) / Ln(2.0);
            if ki > 15.0 then
              ki := 15.0;
            if ki < 0.0 then
              ki := 15.0 * 0.0;
            shift := Trunc(ki);
          end
          else
            shift := 0;
          scale := 1.0 * (Int64(1) shl shift);
          for j := 1 to order do
          begin
            qr := Round(c[j] * scale);
            if qr > maxQ then
              qr := maxQ;
            if qr < -(maxQ + 1) then
              qr := -(maxQ + 1);
            qCoefs[j - 1] := qr;
          end;

          { Residual of the quantised predictor. }
          for i := order to aCount - 1 do
          begin
            sum := 0;
            for j := 0 to order - 1 do
              sum := sum + qCoefs[j] * FShift[i - 1 - j];
            pred := FLACArithmeticShiftRight(sum, shift);
            FResidual[i - order] := FShift[i] - pred;
          end;

          candPlan.Res.TotalBits := High(Int64);
          FindBestResidualCoding(@FResidual[0], aCount - order, aCount, order, candPlan.Res);
          resBits := Int64(headerBits) + Int64(order) * effBits + 4 + 5 +
            Int64(order) * precision + candPlan.Res.TotalBits;
          if resBits < bestBits then
          begin
            bestBits := resBits;
            aPlan.Kind := 3;
            aPlan.Order := order;
            aPlan.Precision := precision;
            aPlan.Shift := shift;
            aPlan.TotalBits := resBits;
            aPlan.Res := candPlan.Res;
            for j := 0 to order - 1 do
              aPlan.Coefs[j] := qCoefs[j];
          end;
        end;
      end;
    end;
  end;
end;

{ ---------------------------------------------------------------------------
  Bit stream emission
  --------------------------------------------------------------------------- }

procedure TFLACEncoder.EmitResidual(const aRes: PInt64; aBlockSize, aPredictorOrder: Integer;
  const aPartPlan: TFLACPartitionPlan);
var
  partitions, partSamples, p, cnt, idx, i, paramBits, escapeParam, param, eb: Integer;
  q: UInt64;
  u: UInt64;
  mask: UInt64;
begin
  if aPartPlan.Method = 1 then
  begin
    paramBits := 5;
    escapeParam := 31;
  end
  else
  begin
    paramBits := 4;
    escapeParam := 15;
  end;
  FWriter.WriteBits(aPartPlan.Method, 2);
  FWriter.WriteBits(aPartPlan.PartOrder, 4);
  partitions := 1 shl aPartPlan.PartOrder;
  partSamples := aBlockSize shr aPartPlan.PartOrder;
  idx := 0;

  for p := 0 to partitions - 1 do
  begin
    cnt := partSamples;
    if p = 0 then
      Dec(cnt, aPredictorOrder);
    if aPartPlan.IsEscape[p] <> 0 then
    begin
      FWriter.WriteBits(escapeParam, paramBits);
      eb := aPartPlan.EscapeBits[p];
      FWriter.WriteBits(eb, 5);
      if eb > 0 then
        for i := 0 to cnt - 1 do
          FWriter.WriteSignedBits(aRes[idx + i], eb);
    end
    else
    begin
      param := aPartPlan.Param[p];
      FWriter.WriteBits(param, paramBits);
      if param = 0 then
        mask := 0
      else
        mask := (UInt64(1) shl param) - 1;
      for i := 0 to cnt - 1 do
      begin
        u := FLACZigZagEncode(aRes[idx + i]);
        if param = 0 then
        begin
          q := u;
          FWriter.WriteUnary(Int64(q));
        end
        else
        begin
          q := u shr param;
          FWriter.WriteUnary(Int64(q));
          FWriter.WriteBits(u and mask, param);
        end;
      end;
    end;
    Inc(idx, cnt);
  end;
end;

procedure TFLACEncoder.EmitSubframe(const aSig: PInt64; aCount: Integer;
  const aPlan: TFLACSubframePlan);
var
  i, subType, order: Integer;
  startBits: Int64;
begin
  startBits := FWriter.TotalBits;

  { Zero padding bit, 6-bit type, wasted flag + unary count. }
  FWriter.WriteBit(0);
  case aPlan.Kind of
    0: subType := 0;
    1: subType := 1;
    2: subType := 8 + aPlan.Order;
  else
    subType := 31 + aPlan.Order;
  end;
  FWriter.WriteBits(subType, 6);
  if aPlan.Wasted > 0 then
  begin
    FWriter.WriteBit(1);
    FWriter.WriteUnary(aPlan.Wasted - 1);
  end
  else
    FWriter.WriteBit(0);

  { Work in the wasted-bit shifted domain. }
  if aPlan.Wasted > 0 then
    for i := 0 to aCount - 1 do
      FShift[i] := FLACArithmeticShiftRight(aSig[i], aPlan.Wasted)
  else
    for i := 0 to aCount - 1 do
      FShift[i] := aSig[i];

  case aPlan.Kind of
    0:
      begin
        FWriter.WriteSignedBits(FShift[0], aPlan.EffBits);
      end;
    1:
      begin
        for i := 0 to aCount - 1 do
          FWriter.WriteSignedBits(FShift[i], aPlan.EffBits);
      end;
    2:
      begin
        order := aPlan.Order;
        for i := 0 to order - 1 do
          FWriter.WriteSignedBits(FShift[i], aPlan.EffBits);
        ComputeFixedResidual(@FShift[0], aCount, order, @FResidual[0]);
        EmitResidual(@FResidual[0], aCount, order, aPlan.Res);
      end;
    3:
      begin
        order := aPlan.Order;
        for i := 0 to order - 1 do
          FWriter.WriteSignedBits(FShift[i], aPlan.EffBits);
        FWriter.WriteBits(aPlan.Precision - 1, 4);
        FWriter.WriteBits(aPlan.Shift, 5);
        for i := 0 to order - 1 do
          FWriter.WriteSignedBits(aPlan.Coefs[i], aPlan.Precision);
        ComputeLpcResidual(@FShift[0], aCount, order, aPlan.Shift, aPlan.Coefs, @FResidual[0]);
        EmitResidual(@FResidual[0], aCount, order, aPlan.Res);
      end;
  end;

  { Internal consistency check: the analysis bit count must equal what was
    actually written, otherwise the cost model and the writer disagree. }
  if FWriter.TotalBits - startBits <> aPlan.TotalBits then
    raise Core_Exception.CreateFmt('subframe bit count mismatch: plan=%d written=%d',
      [aPlan.TotalBits, FWriter.TotalBits - startBits]);
end;

procedure TFLACEncoder.WriteFrameHeader(aFrames, aAssignment: Integer);
var
  bsCode, srCode, sizeCode: Integer;
  numBuf: array [0 .. 7] of Byte;
  numLen, i: Integer;
  data: TBytes;
  crc8: Byte;
begin
  FWriter.WriteBits($3FFE, 14); { sync code }
  FWriter.WriteBit(0);          { reserved }
  FWriter.WriteBit(0);          { fixed block size strategy }
  bsCode := FLACBlockSizeCodeFor(aFrames);
  if bsCode < 0 then
    raise Core_Exception.CreateFmt('invalid block size %d', [aFrames]);
  srCode := FLACSampleRateCodeFor(FSampleRate);
  sizeCode := FLACBitsPerSampleCodeFor(FBitsPerSample);
  FWriter.WriteBits(bsCode, 4);
  FWriter.WriteBits(srCode, 4);
  FWriter.WriteBits(aAssignment, 4);
  FWriter.WriteBits(sizeCode, 3);
  FWriter.WriteBit(0); { reserved }

  { UTF-8 style frame number (fixed-blocksize stream). }
  numLen := FLACEncodeUtf8UInt(UInt64(FFrameCounter), @numBuf[0]);
  if numLen = 0 then
    raise Core_Exception.Create('frame number exceeds the coded number range');
  for i := 0 to numLen - 1 do
    FWriter.WriteBits(numBuf[i], 8);

  if bsCode = 6 then
    FWriter.WriteBits(aFrames - 1, 8)
  else if bsCode = 7 then
    FWriter.WriteBits(aFrames - 1, 16);

  if srCode = 12 then
    FWriter.WriteBits(FSampleRate div 1000, 8)
  else if srCode = 13 then
    FWriter.WriteBits(FSampleRate, 16)
  else if srCode = 14 then
    FWriter.WriteBits(FSampleRate div 10, 16);

  { Header ends on a byte boundary; append CRC-8 over the header bytes. }
  if FWriter.TotalBits mod 8 <> 0 then
    raise Core_Exception.Create('frame header is not byte aligned');
  data := FWriter.Data;
  crc8 := FLACCRC8Calc(@data[0], FWriter.ByteCount);
  FWriter.WriteBits(crc8, 8);
end;

function TFLACEncoder.EncodeBlock(const aInterleaved: PInt32; aFrames: Integer): Boolean;
var
  ch, assignment: Integer;
  data: TBytes;
  crc16: Word;
  frameSize: Int64;
  costLR, costLS, costRS, costMS, bestCost: Int64;
  sigIdx0, sigIdx1: Integer;
begin
  Result := False;
  EnsureWorkBuffers(aFrames);

  { Analysis phase (header depends on the chosen stereo mode). }
  if FChannels = 1 then
  begin
    assignment := 0;
    FillChannelSignal(aInterleaved, aFrames, 1, 0);
    AnalyzeSubframe(@FSignals[0][0], aFrames, FBitsPerSample, FPlans[0]);
    sigIdx0 := 0;
    sigIdx1 := 0;
  end
  else if FChannels = 2 then
  begin
    FillStereoSignals(aInterleaved, aFrames);
    AnalyzeSubframe(@FSignals[0][0], aFrames, FBitsPerSample, FPlans[0]);
    AnalyzeSubframe(@FSignals[1][0], aFrames, FBitsPerSample, FPlans[1]);
    AnalyzeSubframe(@FSignals[2][0], aFrames, FBitsPerSample, FPlans[2]);
    AnalyzeSubframe(@FSignals[3][0], aFrames, FBitsPerSample + 1, FPlans[3]);

    costLR := FPlans[0].TotalBits + FPlans[1].TotalBits;
    costLS := FPlans[0].TotalBits + FPlans[3].TotalBits;
    costRS := FPlans[3].TotalBits + FPlans[1].TotalBits;
    costMS := FPlans[2].TotalBits + FPlans[3].TotalBits;

    assignment := 1; { independent }
    bestCost := costLR;
    sigIdx0 := 0; sigIdx1 := 1;

    if costLS < bestCost then
    begin
      bestCost := costLS;
      assignment := FLAC_CHANNEL_LEFT_SIDE;
      sigIdx0 := 0; sigIdx1 := 3;
    end;
    if costRS < bestCost then
    begin
      bestCost := costRS;
      assignment := FLAC_CHANNEL_RIGHT_SIDE;
      sigIdx0 := 3; sigIdx1 := 1;
    end;
    if costMS < bestCost then
    begin
      bestCost := costMS;
      assignment := FLAC_CHANNEL_MID_SIDE;
      sigIdx0 := 2; sigIdx1 := 3;
    end;
  end
  else
  begin
    assignment := FChannels - 1;
    sigIdx0 := 0;
    sigIdx1 := 0;
  end;

  { Frame assembly. }
  FWriter.ResetState;
  WriteFrameHeader(aFrames, assignment);

  if FChannels <= 2 then
  begin
    EmitSubframe(@FSignals[sigIdx0][0], aFrames, FPlans[sigIdx0]);
    if FChannels = 2 then
      EmitSubframe(@FSignals[sigIdx1][0], aFrames, FPlans[sigIdx1]);
  end
  else
  begin
    for ch := 0 to FChannels - 1 do
    begin
      FillChannelSignal(aInterleaved, aFrames, FChannels, ch);
      AnalyzeSubframe(@FSignals[0][0], aFrames, FBitsPerSample, FPlans[0]);
      EmitSubframe(@FSignals[0][0], aFrames, FPlans[0]);
    end;
  end;

  FWriter.AlignToByte;
  data := FWriter.Data;
  crc16 := FLACCRC16Calc(@data[0], FWriter.ByteCount);
  FWriter.WriteBits(crc16, 16);
  frameSize := FWriter.ByteCount;
  FWriter.WriteToStream(FOut);

  Inc(FFrameCounter);
  Inc(FBuiltFrames);
  if (FBuiltFrames = 1) or (frameSize < FMinFrameSize) then
    FMinFrameSize := frameSize;
  if frameSize > FMaxFrameSize then
    FMaxFrameSize := frameSize;
  if (FBuiltFrames = 1) or (aFrames < FMinBlockSeen) then
    FMinBlockSeen := aFrames;
  if aFrames > FMaxBlockSeen then
    FMaxBlockSeen := aFrames;
  Result := True;
end;

end.
