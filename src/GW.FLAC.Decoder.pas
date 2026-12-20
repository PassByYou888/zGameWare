unit GW.FLAC.Decoder;

{ ****************************************************************************** }
{ * Z.FLAC.Decoder                                                           * }
{ * ------------------------------------------------------------------------ * }
{ * Native FLAC decoder (RFC 9639).                                          * }
{ *                                                                          * }
{ * Pipeline for one frame:                                                  * }
{ *   1. parse the frame header byte by byte and check its CRC-8             * }
{ *   2. decode one subframe per channel (CONSTANT, VERBATIM, FIXED, LPC)    * }
{ *   3. validate the zero padding, rewind prefetched bytes, check CRC-16    * }
{ *   4. undo left/side, right/side or mid/side decorrelation                * }
{ *   5. range-check every sample, feed the sink, update the running MD5     * }
{ *                                                                          * }
{ * Every failure is reported through the result code and an English message * }
{ * naming the frame and channel that went wrong; nothing is silently        * }
{ * dropped. The container itself is seekable (TCore_FileStream/TCore_MemoryStream). * }
{ ****************************************************************************** }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Z.Core,
  GW.FLAC.Types, GW.FLAC.CRC, GW.FLAC.BitIO, GW.FLAC.MD5, GW.FLAC.Metadata;

type
  { Receives interleaved Int32 PCM for every decoded frame. Return False to
    abort decoding (the decoder then reports FLAC_ERR_IO). }
  TFLACDecodeCallback = function(aUserData: Pointer; aPCM: PInt32;
    aFrames, aChannels: Integer): Boolean;

  TFLACFrameHeader = record
    VariableBlockSize: Boolean;
    BlockSize: Integer;
    SampleRate: Integer;
    Channels: Integer;
    ChannelAssignment: Integer;
    BitsPerSample: Integer;
    CodedNumber: Int64;    { frame number (fixed) or sample number (variable) }
    FrameNumber: Int64;
    SampleNumber: Int64;
    HeaderBytes: Integer;
  end;

  TFLACDecoder = class
  private
    FStream: TCore_Stream;
    FReader: TFLACBitReader;
    FInfo: TFLACStreamInfo;
    FMeta: TFLACMetadata;
    FVerifyCRC: Boolean;
    FVerifyMD5: Boolean;
    FCheckTotals: Boolean;
    FCheckContinuity: Boolean;
    FStrictPadding: Boolean;
    FErrorCode: Integer;
    FErrorMessage: string;
    FMD5: TFLACMD5Context;
    FChan: array [0 .. FLAC_MAX_CHANNELS - 1] of TFLACInt64Array;
    FResidual: TFLACInt64Array;
    FOutPCM: array of Int32;
    FMD5Bytes: array of Byte;
    FFrameCount: Int64;
    FSamplesDecoded: Int64;
    FMinFrameSize: Int64;
    FMaxFrameSize: Int64;
    FLastFrameOffset: Int64;
    FLastFrameSize: Int64;
    FLastHeader: TFLACFrameHeader;
    FCancelled: Boolean;
    procedure SetError(aCode: Integer; const aMessage: string);
    function Fail(aCode: Integer; const aMessage: string): Boolean;
    function ReadStreamByte(out aByte: Byte): Boolean;
    function ParseFrameHeader(out aHeader: TFLACFrameHeader): Boolean;
    function DecodeSubframe(aChannel, aBlockSize, aBitsPerSample: Integer): Boolean;
    function DecodeResidual(aPredictorOrder, aBlockSize, aEffBits: Integer): Boolean;
    function DecodeOneFrame(aCallback: TFLACDecodeCallback; aUserData: Pointer;
      out aGotFrame: Boolean): Boolean;
    function VerifyFrameCRC16(aFrameStart, aFooterPos: Int64): Boolean;
  public
    constructor Create;
    destructor Destroy; override;
    { Decodes every frame of aStream. On success aInfo receives STREAMINFO. }
    function DecodeStream(aStream: TCore_Stream; aCallback: TFLACDecodeCallback;
      aUserData: Pointer; out aInfo: TFLACStreamInfo): Boolean;
    property Info: TFLACStreamInfo read FInfo;
    property LastFrameHeader: TFLACFrameHeader read FLastHeader;
    property LastErrorCode: Integer read FErrorCode;
    property LastErrorMessage: string read FErrorMessage;
    property VerifyCRC: Boolean read FVerifyCRC write FVerifyCRC;
    property VerifyMD5: Boolean read FVerifyMD5 write FVerifyMD5;
    property CheckTotals: Boolean read FCheckTotals write FCheckTotals;
    property CheckContinuity: Boolean read FCheckContinuity write FCheckContinuity;
    property StrictPadding: Boolean read FStrictPadding write FStrictPadding;
    property FrameCount: Int64 read FFrameCount;
    property SamplesDecoded: Int64 read FSamplesDecoded;
    property MinFrameSize: Int64 read FMinFrameSize;
    property MaxFrameSize: Int64 read FMaxFrameSize;
    { Byte offset and byte length of the frame most recently parsed. Valid
      inside the decode callback and after DecodeStream returns. }
    property LastFrameOffset: Int64 read FLastFrameOffset;
    property LastFrameSize: Int64 read FLastFrameSize;
    function Metadata: TFLACMetadata;
  end;

{ Convenience wrapper used by the facade and tools: decodes a whole stream
  into interleaved Int32 samples. BitsPerSample tells how many low bits of
  each Int32 are significant (sign-extended for negative values). }
function FLACDecodeStreamToPCM(aStream: TCore_Stream; out aPCM: TFLACInt32Array;
  out aInfo: TFLACStreamInfo; out aError: string): Boolean;

implementation

{ ---------------------------------------------------------------------------
  Construction
  --------------------------------------------------------------------------- }

constructor TFLACDecoder.Create;
begin
  inherited Create;
  FVerifyCRC := True;
  FVerifyMD5 := True;
  FCheckTotals := True;
  FCheckContinuity := True;
  FStrictPadding := True;
  FErrorCode := 0;
  FErrorMessage := '';
end;

destructor TFLACDecoder.Destroy;
begin
  FReader.Free;
  FMeta.Free;
  inherited Destroy;
end;

function TFLACDecoder.Metadata: TFLACMetadata;
begin
  Result := FMeta;
end;

procedure TFLACDecoder.SetError(aCode: Integer; const aMessage: string);
begin
  if FErrorCode = 0 then
  begin
    FErrorCode := aCode;
    FErrorMessage := aMessage;
  end;
end;

function TFLACDecoder.Fail(aCode: Integer; const aMessage: string): Boolean;
begin
  SetError(aCode, aMessage);
  Result := False;
end;

function TFLACDecoder.ReadStreamByte(out aByte: Byte): Boolean;
begin
  aByte := 0;
  if FStream.Position >= FStream.Size then
    Exit(Fail(FLAC_ERR_TRUNCATED, 'unexpected end of stream in frame header'));
  FStream.ReadBuffer(aByte, 1);
  Result := True;
end;

{ ---------------------------------------------------------------------------
  Frame header
  --------------------------------------------------------------------------- }

function TFLACDecoder.ParseFrameHeader(out aHeader: TFLACFrameHeader): Boolean;
var
  hdr: array [0 .. 15] of Byte;
  hdrLen: Integer;
  b0, b1, b2, b3, bcrc: Byte;
  blockCode, rateCode, assignCode, sizeCode: Integer;
  i, n: Integer;
  numBuf: array [0 .. 7] of Byte;
  numValue: UInt64;
  consumed: Integer;
  extra16: Integer;
begin
  FillChar(aHeader, SizeOf(aHeader), 0);
  hdrLen := 0;

  if not ReadStreamByte(b0) then Exit(False);
  if not ReadStreamByte(b1) then Exit(False);
  if b0 <> $FF then
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('frame sync missing (0x%0.2X)', [b0])));
  if (b1 and $FE) <> $F8 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('frame sync/reserved bits invalid (0x%0.2X)', [b1])));
  hdr[0] := b0; hdr[1] := b1; hdrLen := 2;
  aHeader.VariableBlockSize := (b1 and 1) <> 0;

  if not ReadStreamByte(b2) then Exit(False);
  hdr[2] := b2; hdrLen := 3;
  blockCode := (b2 shr 4) and $F;
  rateCode := b2 and $F;
  if blockCode = 0 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, 'reserved block size code 0'));
  if rateCode = 15 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, 'invalid sample rate code 15'));

  if not ReadStreamByte(b3) then Exit(False);
  hdr[3] := b3; hdrLen := 4;
  assignCode := (b3 shr 4) and $F;
  sizeCode := (b3 shr 1) and 7;
  if (b3 and 1) <> 0 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, 'reserved bit in frame header is set'));
  if assignCode > 10 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('reserved channel assignment %d', [assignCode])));
  if sizeCode = 3 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('reserved sample size code %d', [sizeCode])));

  aHeader.ChannelAssignment := assignCode;
  aHeader.Channels := FLACChannelCountFromAssignment(assignCode);

  { Coded number: 1..7 bytes, UTF-8 style. }
  if not ReadStreamByte(numBuf[0]) then Exit(False);
  if (numBuf[0] and $80) = 0 then
    n := 1
  else if (numBuf[0] and $E0) = $C0 then n := 2
  else if (numBuf[0] and $F0) = $E0 then n := 3
  else if (numBuf[0] and $F8) = $F0 then n := 4
  else if (numBuf[0] and $FC) = $F8 then n := 5
  else if (numBuf[0] and $FE) = $FC then n := 6
  else if numBuf[0] = $FE then n := 7
  else
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('invalid UTF-8 lead byte 0x%0.2X in frame number', [numBuf[0]])));
  for i := 1 to n - 1 do
    if not ReadStreamByte(numBuf[i]) then Exit(False);
  if not FLACDecodeUtf8UInt(@numBuf[0], n, numValue, consumed) then
    Exit(Fail(FLAC_ERR_INVALID_DATA, 'invalid UTF-8 coded frame/sample number'));
  if aHeader.VariableBlockSize then
  begin
    if numValue > $FFFFFFFFF then
      Exit(Fail(FLAC_ERR_INVALID_DATA, 'sample number exceeds 36 bits'));
    aHeader.SampleNumber := Int64(numValue);
    aHeader.CodedNumber := Int64(numValue);
  end
  else
  begin
    if numValue > $7FFFFFFF then
      Exit(Fail(FLAC_ERR_INVALID_DATA, 'frame number exceeds 31 bits'));
    aHeader.FrameNumber := Int64(numValue);
    aHeader.CodedNumber := Int64(numValue);
  end;
  for i := 0 to n - 1 do
  begin
    if hdrLen >= Length(hdr) then
      Exit(Fail(FLAC_ERR_INVALID_DATA, 'frame header longer than 16 bytes'));
    hdr[hdrLen] := numBuf[i];
    Inc(hdrLen);
  end;

  { Block size. }
  if blockCode = 6 then
  begin
    if not ReadStreamByte(bcrc) then Exit(False);
    hdr[hdrLen] := bcrc; Inc(hdrLen);
    aHeader.BlockSize := Integer(bcrc) + 1;
  end
  else if blockCode = 7 then
  begin
    if not ReadStreamByte(bcrc) then Exit(False);
    hdr[hdrLen] := bcrc; Inc(hdrLen);
    extra16 := Integer(bcrc) shl 8;
    if not ReadStreamByte(bcrc) then Exit(False);
    hdr[hdrLen] := bcrc; Inc(hdrLen);
    extra16 := extra16 or Integer(bcrc);
    aHeader.BlockSize := extra16 + 1;
  end
  else
  begin
    aHeader.BlockSize := FLACBlockSizeFromCode(blockCode);
  end;
  if (aHeader.BlockSize < 1) or (aHeader.BlockSize > FLAC_MAX_BLOCK_SIZE) then
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('invalid block size %d', [aHeader.BlockSize])));

  { Sample rate. }
  if rateCode = 12 then
  begin
    if not ReadStreamByte(bcrc) then Exit(False);
    hdr[hdrLen] := bcrc; Inc(hdrLen);
    aHeader.SampleRate := Integer(bcrc) * 1000;
  end
  else if rateCode = 13 then
  begin
    if not ReadStreamByte(bcrc) then Exit(False);
    hdr[hdrLen] := bcrc; Inc(hdrLen);
    extra16 := Integer(bcrc) shl 8;
    if not ReadStreamByte(bcrc) then Exit(False);
    hdr[hdrLen] := bcrc; Inc(hdrLen);
    aHeader.SampleRate := extra16 or Integer(bcrc);
  end
  else if rateCode = 14 then
  begin
    if not ReadStreamByte(bcrc) then Exit(False);
    hdr[hdrLen] := bcrc; Inc(hdrLen);
    extra16 := Integer(bcrc) shl 8;
    if not ReadStreamByte(bcrc) then Exit(False);
    hdr[hdrLen] := bcrc; Inc(hdrLen);
    aHeader.SampleRate := (extra16 or Integer(bcrc)) * 10;
  end
  else
    aHeader.SampleRate := FLACSampleRateFromCode(rateCode, FInfo.SampleRate);
  if aHeader.SampleRate <= 0 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, 'invalid sample rate in frame header'));
  if FInfo.SampleRate > 0 then
  begin
    if aHeader.SampleRate <> FInfo.SampleRate then
      Exit(Fail(FLAC_ERR_INVALID_DATA, Format('frame sample rate %d differs from STREAMINFO %d',
        [aHeader.SampleRate, FInfo.SampleRate])));
  end;

  { Bits per sample. }
  aHeader.BitsPerSample := FLACBitsPerSampleFromCode(sizeCode, FInfo.BitsPerSample);
  if aHeader.BitsPerSample <= 0 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, 'invalid bits-per-sample in frame header'));
  if aHeader.BitsPerSample <> FInfo.BitsPerSample then
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('frame bit depth %d differs from STREAMINFO %d',
      [aHeader.BitsPerSample, FInfo.BitsPerSample])));
  if aHeader.Channels <> FInfo.Channels then
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('frame channel count %d differs from STREAMINFO %d',
      [aHeader.Channels, FInfo.Channels])));

  { CRC-8 covers every header byte before the CRC byte itself. }
  if not ReadStreamByte(bcrc) then Exit(False);
  hdr[hdrLen] := bcrc; Inc(hdrLen);
  if FVerifyCRC then
  begin
    if FLACCRC8Calc(@hdr[0], hdrLen - 1) <> bcrc then
      Exit(Fail(FLAC_ERR_CRC, Format('frame header CRC-8 mismatch (stored 0x%0.2X, computed 0x%0.2X)',
        [bcrc, FLACCRC8Calc(@hdr[0], hdrLen - 1)])));
  end;
  aHeader.HeaderBytes := hdrLen;
  Result := True;
end;

{ ---------------------------------------------------------------------------
  Residual
  --------------------------------------------------------------------------- }

function TFLACDecoder.DecodeResidual(aPredictorOrder, aBlockSize, aEffBits: Integer): Boolean;
var
  method, paramBits, escapeParam: Integer;
  partitionOrder, partitions, partSamples: Integer;
  totalCount, idx, p, count, k: Integer;
  param: Integer;
  escapeBits: Integer;
  u, rem, maxQ: UInt64;
  q: Int64;
  v: Int64;
  bits: UInt64;
begin
  totalCount := aBlockSize - aPredictorOrder;
  if totalCount < 0 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, 'predictor order larger than block size'));
  if Length(FResidual) < totalCount then
    SetLength(FResidual, totalCount);

  if not FReader.ReadBits(2, bits) then
    Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
  method := Integer(bits);
  if method = 0 then
  begin
    paramBits := 4;
    escapeParam := 15;
  end
  else if method = 1 then
  begin
    paramBits := 5;
    escapeParam := 31;
  end
  else
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('reserved residual coding method %d', [method])));

  if not FReader.ReadBits(4, bits) then
    Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
  partitionOrder := Integer(bits);
  partitions := 1 shl partitionOrder;
  if (aBlockSize mod partitions) <> 0 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('block size %d not divisible by %d partitions',
      [aBlockSize, partitions])));
  partSamples := aBlockSize shr partitionOrder;
  if partSamples < aPredictorOrder then
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('partition size %d smaller than predictor order %d',
      [partSamples, aPredictorOrder])));

  idx := 0;
  for p := 0 to partitions - 1 do
  begin
    count := partSamples;
    if p = 0 then
      Dec(count, aPredictorOrder);

    if not FReader.ReadBits(paramBits, bits) then
      Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
    param := Integer(bits);
    if param = escapeParam then
    begin
      if not FReader.ReadBits(5, bits) then
        Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
      escapeBits := Integer(bits);
      if escapeBits = 0 then
      begin
        for k := 0 to count - 1 do
          FResidual[idx + k] := 0;
      end
      else
      begin
        for k := 0 to count - 1 do
        begin
          if not FReader.ReadSignedBits(escapeBits, v) then
            Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
          FResidual[idx + k] := v;
        end;
      end;
    end
    else
    begin
      { Largest quotient that still keeps the rice symbol below 2^62. }
      if param >= 62 then
        maxQ := 0
      else
        maxQ := (UInt64(1) shl (62 - param));
      for k := 0 to count - 1 do
      begin
        if not FReader.ReadUnary(q) then
          Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
        if UInt64(q) >= maxQ then
          Exit(Fail(FLAC_ERR_INVALID_DATA, 'Rice quotient overflows residual range'));
        if param > 0 then
        begin
          if not FReader.ReadBits(param, rem) then
            Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
        end
        else
          rem := 0;
        u := (UInt64(q) shl param) or rem;
        FResidual[idx + k] := FLACZigZagDecode(u);
      end;
    end;
    Inc(idx, count);
  end;
  if idx <> totalCount then
    Exit(Fail(FLAC_ERR_INVALID_DATA, 'residual partition sample count mismatch'));
  Result := True;
end;

{ ---------------------------------------------------------------------------
  Subframe
  --------------------------------------------------------------------------- }

function TFLACDecoder.DecodeSubframe(aChannel, aBlockSize, aBitsPerSample: Integer): Boolean;
var
  s: TFLACInt64Array;
  bits: UInt64;
  subType, order, precisionCode, precision, shift, i, j, wasted, effBits: Integer;
  coef: array [0 .. FLAC_MAX_LPC_ORDER - 1] of Int64;
  sampleVal: Int64;
  pred, sum, combined: Int64;
  minVal, maxVal: Int64;
  minEff, maxEff: Int64;
begin
  if Length(FChan[aChannel]) < aBlockSize then
    SetLength(FChan[aChannel], aBlockSize);
  s := FChan[aChannel];

  { Zero padding bit. }
  if not FReader.ReadBits(1, bits) then
    Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
  if bits <> 0 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, 'subframe header padding bit is not zero'));

  if not FReader.ReadBits(6, bits) then
    Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
  subType := Integer(bits);

  { Wasted bits. }
  wasted := 0;
  if not FReader.ReadBits(1, bits) then
    Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
  if bits <> 0 then
  begin
    if not FReader.ReadUnary(sampleVal) then
      Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
    if sampleVal >= aBitsPerSample then
      Exit(Fail(FLAC_ERR_INVALID_DATA, Format('wasted bits count %d leaves no data bits', [sampleVal])));
    wasted := Integer(sampleVal) + 1;
  end;
  effBits := aBitsPerSample - wasted;
  if effBits < 1 then
    Exit(Fail(FLAC_ERR_INVALID_DATA, 'subframe has no effective bits left'));

  if subType = 0 then
  begin
    { CONSTANT }
    if not FReader.ReadSignedBits(effBits, sampleVal) then
      Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
    for i := 0 to aBlockSize - 1 do
      s[i] := sampleVal;
  end
  else if subType = 1 then
  begin
    { VERBATIM }
    for i := 0 to aBlockSize - 1 do
    begin
      if not FReader.ReadSignedBits(effBits, sampleVal) then
        Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
      s[i] := sampleVal;
    end;
  end
  else if (subType >= 8) and (subType <= 12) then
  begin
    { FIXED, order = subType - 8 }
    order := subType - 8;
    if order > aBlockSize then
      Exit(Fail(FLAC_ERR_INVALID_DATA, Format('fixed order %d larger than block size %d', [order, aBlockSize])));
    for i := 0 to order - 1 do
    begin
      if not FReader.ReadSignedBits(effBits, sampleVal) then
        Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
      s[i] := sampleVal;
    end;
    if not DecodeResidual(order, aBlockSize, effBits) then
      Exit(False);
    if effBits < 63 then
    begin
      minEff := -(Int64(1) shl (effBits - 1));
      maxEff := (Int64(1) shl (effBits - 1)) - 1;
    end
    else
    begin
      minEff := Low(Int64);
      maxEff := High(Int64);
    end;
    for i := order to aBlockSize - 1 do
    begin
      case order of
        0: pred := 0;
        1: pred := s[i - 1];
        2: pred := 2 * s[i - 1] - s[i - 2];
        3: pred := 3 * s[i - 1] - 3 * s[i - 2] + s[i - 3];
        4: pred := 4 * s[i - 1] - 6 * s[i - 2] + 4 * s[i - 3] - s[i - 4];
      else
        pred := 0;
      end;
      sampleVal := pred + FResidual[i - order];
      if (sampleVal < minEff) or (sampleVal > maxEff) then
        Exit(Fail(FLAC_ERR_INVALID_DATA, Format('fixed predictor sample %d out of %d-bit range', [i, effBits])));
      s[i] := sampleVal;
    end;
  end
  else if (subType >= 32) and (subType <= 63) then
  begin
    { LPC, order = subType - 31 }
    order := subType - 31;
    if order > aBlockSize then
      Exit(Fail(FLAC_ERR_INVALID_DATA, Format('LPC order %d larger than block size %d', [order, aBlockSize])));
    if order > FLAC_MAX_LPC_ORDER then
      Exit(Fail(FLAC_ERR_INVALID_DATA, 'LPC order exceeds 32'));
    for i := 0 to order - 1 do
    begin
      if not FReader.ReadSignedBits(effBits, sampleVal) then
        Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
      s[i] := sampleVal;
    end;

    if not FReader.ReadBits(4, bits) then
      Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
    precisionCode := Integer(bits);
    if precisionCode = 15 then
      Exit(Fail(FLAC_ERR_INVALID_DATA, 'reserved LPC precision code 15'));
    precision := precisionCode + 1;

    if not FReader.ReadBits(5, bits) then
      Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
    if (bits and 16) <> 0 then
      Exit(Fail(FLAC_ERR_INVALID_DATA, 'negative LPC shift'));
    shift := Integer(bits);

    for j := 0 to order - 1 do
    begin
      if not FReader.ReadSignedBits(precision, coef[j]) then
        Exit(Fail(FReader.ErrorCode, FReader.ErrorMessage));
    end;

    if not DecodeResidual(order, aBlockSize, effBits) then
      Exit(False);

    if effBits < 63 then
    begin
      minEff := -(Int64(1) shl (effBits - 1));
      maxEff := (Int64(1) shl (effBits - 1)) - 1;
    end
    else
    begin
      minEff := Low(Int64);
      maxEff := High(Int64);
    end;

    for i := order to aBlockSize - 1 do
    begin
      sum := 0;
      for j := 0 to order - 1 do
        sum := sum + coef[j] * s[i - 1 - j];
      pred := FLACArithmeticShiftRight(sum, shift);
      sampleVal := pred + FResidual[i - order];
      if (sampleVal < minEff) or (sampleVal > maxEff) then
        Exit(Fail(FLAC_ERR_INVALID_DATA, Format('LPC predictor sample %d out of %d-bit range', [i, effBits])));
      s[i] := sampleVal;
    end;
  end
  else
    Exit(Fail(FLAC_ERR_INVALID_DATA, Format('invalid subframe type %d', [subType])));

  { Restore the wasted low bits and range-check the final sample values. }
  if aBitsPerSample < 63 then
  begin
    minVal := -(Int64(1) shl (aBitsPerSample - 1));
    maxVal := (Int64(1) shl (aBitsPerSample - 1)) - 1;
  end
  else
  begin
    minVal := Low(Int64);
    maxVal := High(Int64);
  end;

  if wasted > 0 then
  begin
    for i := 0 to aBlockSize - 1 do
    begin
      combined := s[i] shl wasted;
      if (combined < minVal) or (combined > maxVal) then
        Exit(Fail(FLAC_ERR_INVALID_DATA, Format('subframe sample %d out of %d-bit range after wasted shift', [i, aBitsPerSample])));
      s[i] := combined;
    end;
  end
  else
  begin
    for i := 0 to aBlockSize - 1 do
      if (s[i] < minVal) or (s[i] > maxVal) then
        Exit(Fail(FLAC_ERR_INVALID_DATA, Format('subframe sample %d out of %d-bit range', [i, aBitsPerSample])));
  end;

  Result := True;
end;

{ ---------------------------------------------------------------------------
  CRC-16 over a file range
  --------------------------------------------------------------------------- }

function TFLACDecoder.VerifyFrameCRC16(aFrameStart, aFooterPos: Int64): Boolean;
var
  buf: array [0 .. 4095] of Byte;
  left: Int64;
  n: Integer;
  crc: Word;
  stored: Integer;
  b: array [0 .. 1] of Byte;
begin
  crc := 0;
  FStream.Position := aFrameStart;
  left := aFooterPos - aFrameStart;
  while left > 0 do
  begin
    if left > SizeOf(buf) then
      n := SizeOf(buf)
    else
      n := Integer(left);
    FStream.ReadBuffer(buf[0], n);
    crc := FLACCRC16Update(crc, @buf[0], n);
    Dec(left, n);
  end;

  { Stream is now at the footer position. }
  FStream.ReadBuffer(b[0], 2);
  stored := (Integer(b[0]) shl 8) or Integer(b[1]);
  if FVerifyCRC and (crc <> Word(stored)) then
  begin
    Exit(Fail(FLAC_ERR_CRC, Format('frame CRC-16 mismatch (stored 0x%0.4X, computed 0x%0.4X)',
      [stored, crc])));
  end;
  Result := True;
end;

{ ---------------------------------------------------------------------------
  One frame
  --------------------------------------------------------------------------- }

function TFLACDecoder.DecodeOneFrame(aCallback: TFLACDecodeCallback;
  aUserData: Pointer; out aGotFrame: Boolean): Boolean;
var
  hdr: TFLACFrameHeader;
  frameStart, footerPos, frameSize: Int64;
  ch, i, channels, bps, effectiveBps: Integer;
  skipped: Integer;
  nonZeroPad: Boolean;
  side, mid, mid2, left, right: Int64;
  minVal, maxVal: Int64;
  bytesPerSample, md5Len, pos: Integer;
  value: Int64;
  j: Integer;
  ub: UInt32;
begin
  aGotFrame := False;
  frameStart := FStream.Position;
  if not ParseFrameHeader(hdr) then
  begin
    SetError(FErrorCode, Format('frame #%d: %s', [FFrameCount, FErrorMessage]));
    Exit(False);
  end;
  FLastHeader := hdr;

  { Continuity of the frame number / sample number. }
  if FCheckContinuity then
  begin
    if hdr.VariableBlockSize then
    begin
      if hdr.SampleNumber <> FSamplesDecoded then
      begin
        SetError(FLAC_ERR_INVALID_DATA, Format('frame #%d: sample number %d, expected %d',
          [FFrameCount, hdr.SampleNumber, FSamplesDecoded]));
        Exit(False);
      end;
    end
    else
    begin
      if hdr.FrameNumber <> FFrameCount then
      begin
        SetError(FLAC_ERR_INVALID_DATA, Format('frame #%d: frame number %d, expected %d',
          [FFrameCount, hdr.FrameNumber, FFrameCount]));
        Exit(False);
      end;
    end;
  end;

  channels := hdr.Channels;
  bps := hdr.BitsPerSample;

  { Decode all subframes; the side channel carries one extra bit. }
  FReader.ResetState;
  for ch := 0 to channels - 1 do
  begin
    effectiveBps := bps;
    if (hdr.ChannelAssignment = FLAC_CHANNEL_LEFT_SIDE) and (ch = 1) then
      Inc(effectiveBps)
    else if (hdr.ChannelAssignment = FLAC_CHANNEL_RIGHT_SIDE) and (ch = 0) then
      Inc(effectiveBps)
    else if (hdr.ChannelAssignment = FLAC_CHANNEL_MID_SIDE) and (ch = 1) then
      Inc(effectiveBps);
    if not DecodeSubframe(ch, hdr.BlockSize, effectiveBps) then
    begin
      SetError(FErrorCode, Format('frame #%d channel %d: %s',
        [FFrameCount, ch, FErrorMessage]));
      Exit(False);
    end;
  end;

  { Zero padding to the next byte boundary. }
  if not FReader.AlignToByte(skipped, nonZeroPad) then
  begin
    SetError(FErrorCode, Format('frame #%d: %s', [FFrameCount, FErrorMessage]));
    Exit(False);
  end;
  if FStrictPadding and nonZeroPad then
  begin
    SetError(FLAC_ERR_INVALID_DATA, Format('frame #%d: non-zero padding bits at frame end', [FFrameCount]));
    Exit(False);
  end;

  if not FReader.RewindUnusedBytes then
  begin
    SetError(FErrorCode, Format('frame #%d: %s', [FFrameCount, FErrorMessage]));
    Exit(False);
  end;
  footerPos := FStream.Position;

  { CRC-16 covers header and subframes including the padding bits. }
  if not VerifyFrameCRC16(frameStart, footerPos) then
  begin
    SetError(FErrorCode, Format('frame #%d: %s', [FFrameCount, FErrorMessage]));
    Exit(False);
  end;
  frameSize := FStream.Position - frameStart;
  FLastFrameOffset := frameStart;
  FLastFrameSize := frameSize;
  if frameSize > $FFFFFF then
  begin
    SetError(FLAC_ERR_INVALID_DATA, Format('frame #%d: frame size %d exceeds 24-bit limit',
      [FFrameCount, frameSize]));
    Exit(False);
  end;

  { Decorrelation into interleaved Int32 output. }
  if Length(FOutPCM) < hdr.BlockSize * channels then
    SetLength(FOutPCM, hdr.BlockSize * channels);
  if bps < 63 then
  begin
    minVal := -(Int64(1) shl (bps - 1));
    maxVal := (Int64(1) shl (bps - 1)) - 1;
  end
  else
  begin
    minVal := Low(Int64);
    maxVal := High(Int64);
  end;

  for i := 0 to hdr.BlockSize - 1 do
  begin
    if hdr.ChannelAssignment <= 7 then
    begin
      for ch := 0 to channels - 1 do
      begin
        value := FChan[ch][i];
        if (value < minVal) or (value > maxVal) then
        begin
          SetError(FLAC_ERR_INVALID_DATA, Format('frame #%d sample %d channel %d out of %d-bit range',
            [FFrameCount, i, ch, bps]));
          Exit(False);
        end;
        FOutPCM[i * channels + ch] := Int32(value);
      end;
    end
    else
    begin
      if hdr.ChannelAssignment = FLAC_CHANNEL_LEFT_SIDE then
      begin
        left := FChan[0][i];
        side := FChan[1][i];
        right := left - side;
      end
      else if hdr.ChannelAssignment = FLAC_CHANNEL_RIGHT_SIDE then
      begin
        side := FChan[0][i];
        right := FChan[1][i];
        left := side + right;
      end
      else
      begin
        { MID_SIDE: mid = (L+R)>>1, side = L-R; restore with the low bit
          carried by the side parity. }
        mid := FChan[0][i];
        side := FChan[1][i];
        mid2 := (mid shl 1) or (side and 1);
        left := FLACArithmeticShiftRight(mid2 + side, 1);
        right := FLACArithmeticShiftRight(mid2 - side, 1);
      end;
      if (left < minVal) or (left > maxVal) or (right < minVal) or (right > maxVal) then
      begin
        SetError(FLAC_ERR_INVALID_DATA, Format('frame #%d sample %d stereo reconstruction out of %d-bit range',
          [FFrameCount, i, bps]));
        Exit(False);
      end;
      FOutPCM[i * channels] := Int32(left);
      FOutPCM[i * channels + 1] := Int32(right);
    end;
  end;

  { Running MD5 over interleaved little-endian signed samples. }
  if FVerifyMD5 then
  begin
    bytesPerSample := (bps + 7) div 8;
    md5Len := hdr.BlockSize * channels * bytesPerSample;
    if Length(FMD5Bytes) < md5Len then
      SetLength(FMD5Bytes, md5Len);
    pos := 0;
    for i := 0 to hdr.BlockSize * channels - 1 do
    begin
      ub := UInt32(FOutPCM[i]);
      for j := 0 to bytesPerSample - 1 do
      begin
        FMD5Bytes[pos] := Byte((ub shr (j * 8)) and $FF);
        Inc(pos);
      end;
    end;
    FLACMD5Update(FMD5, @FMD5Bytes[0], md5Len);
  end;

  { Deliver the frame. }
  if Assigned(aCallback) then
  begin
    if not aCallback(aUserData, @FOutPCM[0], hdr.BlockSize, channels) then
    begin
      FCancelled := True;
      SetError(FLAC_ERR_IO, Format('frame #%d: sample sink requested stop', [FFrameCount]));
      Exit(False);
    end;
  end;

  if FInfo.TotalSamples > 0 then
  begin
    if FSamplesDecoded + hdr.BlockSize > FInfo.TotalSamples then
    begin
      SetError(FLAC_ERR_INVALID_DATA, Format('frame #%d: decoded samples exceed STREAMINFO total (%d > %d)',
        [FFrameCount, FSamplesDecoded + hdr.BlockSize, FInfo.TotalSamples]));
      Exit(False);
    end;
  end;
  Inc(FSamplesDecoded, hdr.BlockSize);
  Inc(FFrameCount);
  if (FFrameCount = 1) or (frameSize < FMinFrameSize) then
    FMinFrameSize := frameSize;
  if frameSize > FMaxFrameSize then
    FMaxFrameSize := frameSize;
  aGotFrame := True;
  Result := True;
end;

{ ---------------------------------------------------------------------------
  Whole stream
  --------------------------------------------------------------------------- }

function TFLACDecoder.DecodeStream(aStream: TCore_Stream; aCallback: TFLACDecodeCallback;
  aUserData: Pointer; out aInfo: TFLACStreamInfo): Boolean;
var
  gotFrame: Boolean;
  digest: TFLACMD5Digest;
begin
  Result := False;
  FillChar(FInfo, SizeOf(FInfo), 0);
  FillChar(aInfo, SizeOf(aInfo), 0);
  FErrorCode := 0;
  FErrorMessage := '';
  FCancelled := False;
  FFrameCount := 0;
  FSamplesDecoded := 0;
  FMinFrameSize := 0;
  FMaxFrameSize := 0;
  FLastFrameOffset := 0;
  FLastFrameSize := 0;
  FillChar(FLastHeader, SizeOf(FLastHeader), 0);

  if aStream = nil then
  begin
    SetError(FLAC_ERR_ARGS, 'stream is nil');
    Exit(False);
  end;
  FStream := aStream;

  if FMeta = nil then
    FMeta := TFLACMetadata.Create;
  if not FLACReadMetadata(FStream, FMeta, FErrorMessage) then
  begin
    if FErrorCode = 0 then
      FErrorCode := FLAC_ERR_INVALID_DATA;
    Exit(False);
  end;
  FInfo := FMeta.StreamInfo;
  aInfo := FInfo;

  if FReader = nil then
    FReader := TFLACBitReader.Create(FStream)
  else
    FReader.ResetState;
  FLACMD5Init(FMD5);

  try
    while FStream.Position < FStream.Size do
    begin
      if not DecodeOneFrame(aCallback, aUserData, gotFrame) then
        Exit(False);
      if not gotFrame then
        Break;
    end;
  except
    on e: Core_Exception do
    begin
      SetError(FLAC_ERR_IO, 'decode failed: ' + e.Message);
      Exit(False);
    end;
  end;

  if FCancelled then
    Exit(False);

  if FCheckTotals and (FInfo.TotalSamples > 0) and (FSamplesDecoded <> FInfo.TotalSamples) then
  begin
    SetError(FLAC_ERR_INVALID_DATA, Format('decoded %d samples, STREAMINFO declares %d',
      [FSamplesDecoded, FInfo.TotalSamples]));
    Exit(False);
  end;

  if FVerifyMD5 then
  begin
    FLACMD5Final(FMD5, digest);
    if not FLACMD5IsZero(FInfo.MD5) and not FLACMD5Equal(digest, FInfo.MD5) then
    begin
      SetError(FLAC_ERR_MD5, Format('MD5 mismatch (stream %s, decoded %s)',
        [FLACMD5Hex(FInfo.MD5), FLACMD5Hex(digest)]));
      Exit(False);
    end;
  end;

  Result := True;
end;

{ ---------------------------------------------------------------------------
  Convenience array decoder
  --------------------------------------------------------------------------- }

type
  TDecodeArraySink = record
    PCM: ^TFLACInt32Array;
    ChannelCount: Integer;
    FrameCount: Int64;
    Capacity: Int64;
    Overflow: Boolean;
  end;
  PDecodeArraySink = ^TDecodeArraySink;

function ArraySinkCallback(aUserData: Pointer; aPCM: PInt32; aFrames, aChannels: Integer): Boolean;
var
  sink: PDecodeArraySink;
  need, newCap, i: Int64;
  oldLen: Int64;
  src, dst: PInt32;
begin
  sink := PDecodeArraySink(aUserData);
  sink^.ChannelCount := aChannels;
  need := Int64(sink^.FrameCount + aFrames) * aChannels;
  { Keep the buffer below 1 GiB so 32-bit targets can index it with Integer. }
  if need > (Int64(1) shl 30) then
  begin
    sink^.Overflow := True;
    Exit(False);
  end;
  while sink^.Capacity < need do
  begin
    if sink^.Capacity = 0 then
      newCap := 65536
    else
      newCap := sink^.Capacity * 2;
    if newCap < need then
      newCap := need;
    if newCap > (Int64(1) shl 30) then
      newCap := Int64(1) shl 30;
    SetLength(sink^.PCM^, Integer(newCap));
    sink^.Capacity := newCap;
  end;
  oldLen := sink^.FrameCount * aChannels;
  if aFrames * aChannels > 0 then
  begin
    src := aPCM;
    dst := @sink^.PCM^[Integer(oldLen)];
    i := 0;
    while i < Int64(aFrames) * aChannels do
    begin
      dst[i] := src[i];
      Inc(i);
    end;
  end;
  Inc(sink^.FrameCount, aFrames);
  Result := True;
end;

function FLACDecodeStreamToPCM(aStream: TCore_Stream; out aPCM: TFLACInt32Array;
  out aInfo: TFLACStreamInfo; out aError: string): Boolean;
var
  dec: TFLACDecoder;
  sink: TDecodeArraySink;
begin
  Result := False;
  SetLength(aPCM, 0);
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  dec := TFLACDecoder.Create;
  try
    sink.PCM := @aPCM;
    sink.ChannelCount := 0;
    sink.FrameCount := 0;
    sink.Capacity := 0;
    sink.Overflow := False;
    Result := dec.DecodeStream(aStream, ArraySinkCallback, @sink, aInfo);
    if Result then
    begin
      SetLength(aPCM, Integer(sink.FrameCount * sink.ChannelCount));
    end
    else
    begin
      if sink.Overflow then
        aError := 'decoded PCM exceeds the addressable buffer size'
      else
        aError := dec.LastErrorMessage;
      SetLength(aPCM, 0);
    end;
  finally
    dec.Free;
  end;
end;

end.
