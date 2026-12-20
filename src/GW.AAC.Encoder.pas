{ ****************************************************************************** }
{ * Z.AAC.Encoder                                                            * }
{ * ------------------------------------------------------------------------ * }
{ * ISO/IEC 14496-3 AAC-LC encoder.                                          * }
{ *                                                                          * }
{ * Design:                                                                  * }
{ *  - ONLY_LONG windows with the sine window (1024 lines, 50% overlap).     * }
{ *  - Frame-wide uniform quantization step: for entropy-coded scalar        * }
{ *    quantization this minimizes MSE; weak bands quantize to zero and do   * }
{ *    not consume bits.                                                     * }
{ *  - Per band optimal Huffman codebook selection (books 1..11 including    * }
{ *    escapes) by exact bit counting.                                       * }
{ *  - Exact rate control: binary search over the scalefactor chooses the    * }
{ *    finest quantization that fits the target ADTS frame budget.           * }
{ *  - CPE uses common_window=0 (independent channel ics_info).              * }
{ *  - Streaming API: EncodePcm(...) then Finish(...). A standard 1024       * }
{ *    sample priming frame is emitted so decoded audio aligns with the      * }
{ *    source after skipping the first 1024 decoded samples.                 * }
{ ****************************************************************************** }

unit GW.AAC.Encoder;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{$R-}{$Q-}

interface

uses
  SysUtils, Classes, Z.Core, GW.AAC.Types, GW.AAC.Tables, GW.AAC.BitIO, GW.AAC.Huffman,
  GW.AAC.Filterbank;

type
  TAACEncoder = class
  private
    FSampleRate: Integer;
    FSampleRateIndex: Integer;
    FChannels: Integer;
    FBitrateKbps: Integer;
    FValid: Boolean;
    FErrorMessage: string;
    FNumSwb: Integer;
    FTargetFrameBytes: Integer;
    FFilter: TAACFilterbank;
    FHold: array [0 .. 1, 0 .. AAC_FRAME_SAMPLES - 1] of Single;
    FAccum: array [0 .. 1, 0 .. AAC_FRAME_SAMPLES - 1] of Single;
    FAccumCount: Integer;
    FPrimed: Boolean;
    FFinished: Boolean;
    FFrameCount: Int64;
    FWindowBuf: array [0 .. 1, 0 .. 2047] of Single;
    FSpec: array [0 .. 1, 0 .. AAC_FRAME_SAMPLES - 1] of Single;
    FQuant: array [0 .. 1, 0 .. AAC_FRAME_SAMPLES - 1] of SmallInt;
    FCB: array [0 .. 1, 0 .. AAC_MAX_SFB_LONG - 1] of Integer;
    FMaxSFB: array [0 .. 1] of Integer;
    FBaseSF: Integer;
    FSfMin: Integer;
    FWorstRawBytes: Integer;
    FBW: TAACBitWriter;
    function BandCost(const aQ: PSmallInt; aCount, aCB: Integer): Integer;
    function ChooseCodebook(const aQ: PSmallInt; aCount: Integer): Integer;
    procedure WriteSpectrumBand(var aBW: TAACBitWriter; aCB: Integer;
      const aQ: PSmallInt; aCount: Integer);
    procedure WriteICSChannel(var aBW: TAACBitWriter; aChannel, aSF: Integer);
    function EncodeAttempt(aGShift: Integer; out aRawBytes: Integer): Boolean;
    function EmitChunk(const aChunk0, aChunk1: array of Single;
      aOut: TCore_Stream; out aError: string): Boolean;
  public
    constructor Create(aSampleRate, aChannels, aBitrateKbps: Integer);
    procedure Reset;
    property IsValid: Boolean read FValid;
    property ErrorMessage: string read FErrorMessage;
    property SampleRate: Integer read FSampleRate;
    property Channels: Integer read FChannels;
    property BitrateKbps: Integer read FBitrateKbps;
    property TargetFrameBytes: Integer read FTargetFrameBytes;
    property FrameCount: Int64 read FFrameCount;
    { Encode interleaved float PCM. May be called repeatedly. }
    function EncodePcm(aPcm: PSingle; aFrames: Integer; aOut: TCore_Stream;
      out aError: string): Boolean;
    { Encode remaining buffered samples and the final overlap block. }
    function Finish(aOut: TCore_Stream; out aError: string): Boolean;
  end;

implementation

const
  { Scalefactor offset for the 2^16 AAC spectrum scaling (4 steps = x2). }
  AAC_SPECTRUM_SF_BIAS = 64;

const
  Q_ROUNDING = 0.4054;          { 3GPP TS 26.403 quantizer rounding offset }
  QREF_DEFAULT = 16.0;          { reference qmax used to derive baseSF }
  MAX_QUANT_ENC = 8191;
  SF_PRECISION_SPAN = 47;       { G down to baseSF-47 keeps qmax <= 8191 }
  G_MIN = -47;
  G_MAX = 140;

var
  GPow34InvReady: Boolean = False;
  GPow34Inv: array [0 .. 255] of Single;

procedure InitPow34Inv;
var
  i: Integer;
begin
  if GPow34InvReady then
    Exit;
  for i := 0 to 255 do
    GPow34Inv[i] := 1.0 / AACPow34SF(i);
  GPow34InvReady := True;
end;

function Pow34(aValue: Single): Single;
begin
  { a^(3/4) = sqrt(a * sqrt(a)) }
  if aValue <= 0 then
    Result := 0
  else
    Result := Sqrt(aValue * Sqrt(aValue));
end;

function Log2F(aValue: Single): Single;
begin
  if aValue <= 0 then
    Result := 0
  else
    Result := Ln(aValue) * 1.4426950408889634;
end;

procedure WriteHuffSymbol(var aBW: TAACBitWriter; aCB, aSym: Integer);
var
  code: Cardinal;
  bits: Integer;
begin
  AACGetHuffmanCode(aCB, aSym, code, bits);
  aBW.WriteBits(code, bits);
end;

constructor TAACEncoder.Create(aSampleRate, aChannels, aBitrateKbps: Integer);
begin
  inherited Create;
  InitPow34Inv;
  FValid := False;
  FErrorMessage := '';
  FSampleRate := aSampleRate;
  FChannels := aChannels;
  FBitrateKbps := aBitrateKbps;
  FSampleRateIndex := AACSampleRateIndex(aSampleRate);
  if FSampleRateIndex < 0 then
  begin
    FErrorMessage := Format('unsupported AAC sample rate %d', [aSampleRate]);
    Exit;
  end;
  if (aChannels <> 1) and (aChannels <> 2) then
  begin
    FErrorMessage := 'channel count must be 1 or 2';
    Exit;
  end;
  if (aBitrateKbps < 8) or (aBitrateKbps > 512) then
  begin
    FErrorMessage := 'bitrate must be between 8 and 512 kbps';
    Exit;
  end;
  FNumSwb := AACNumSwbLong(FSampleRateIndex);
  FTargetFrameBytes := Integer((Int64(aBitrateKbps) * 1024 * 1000) div
    (8 * Int64(aSampleRate)));
  if FTargetFrameBytes > (AAC_MAX_FRAME_BYTES - 64) then
    FTargetFrameBytes := AAC_MAX_FRAME_BYTES - 64;
  if FTargetFrameBytes < 16 then
    FTargetFrameBytes := 16;
  FBW.Init;
  Reset;
  FValid := True;
end;

procedure TAACEncoder.Reset;
var
  c, i: Integer;
begin
  FAccumCount := 0;
  FPrimed := False;
  FFinished := False;
  FFrameCount := 0;
  FWorstRawBytes := 0;
  for c := 0 to 1 do
    for i := 0 to AAC_FRAME_SAMPLES - 1 do
    begin
      FHold[c, i] := 0;
      FAccum[c, i] := 0;
    end;
end;

function TAACEncoder.BandCost(const aQ: PSmallInt; aCount, aCB: Integer): Integer;
var
  k, v0, v1, v2, v3, sym, cost, nb, m0, m1: Integer;
  code: Cardinal;
  bits: Integer;
begin
  Result := -1;
  cost := 0;
  case aCB of
    1, 2:
      begin
        if (aCount mod 4) <> 0 then Exit;
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1]; v2 := aQ[k + 2]; v3 := aQ[k + 3];
          if (v0 < -1) or (v0 > 1) or (v1 < -1) or (v1 > 1) or
             (v2 < -1) or (v2 > 1) or (v3 < -1) or (v3 > 1) then Exit;
          sym := (v0 + 1) * 27 + (v1 + 1) * 9 + (v2 + 1) * 3 + (v3 + 1);
          AACGetHuffmanCode(aCB, sym, code, bits);
          Inc(cost, bits);
          Inc(k, 4);
        end;
      end;
    3, 4:
      begin
        if (aCount mod 4) <> 0 then Exit;
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1]; v2 := aQ[k + 2]; v3 := aQ[k + 3];
          if (Abs(v0) > 2) or (Abs(v1) > 2) or (Abs(v2) > 2) or (Abs(v3) > 2) then Exit;
          sym := Abs(v0) * 27 + Abs(v1) * 9 + Abs(v2) * 3 + Abs(v3);
          AACGetHuffmanCode(aCB, sym, code, bits);
          Inc(cost, bits);
          if v0 <> 0 then Inc(cost);
          if v1 <> 0 then Inc(cost);
          if v2 <> 0 then Inc(cost);
          if v3 <> 0 then Inc(cost);
          Inc(k, 4);
        end;
      end;
    5, 6:
      begin
        if (aCount mod 2) <> 0 then Exit;
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1];
          if (v0 < -4) or (v0 > 4) or (v1 < -4) or (v1 > 4) then Exit;
          sym := (v0 + 4) * 9 + (v1 + 4);
          AACGetHuffmanCode(aCB, sym, code, bits);
          Inc(cost, bits);
          Inc(k, 2);
        end;
      end;
    7, 8:
      begin
        if (aCount mod 2) <> 0 then Exit;
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1];
          if (Abs(v0) > 7) or (Abs(v1) > 7) then Exit;
          sym := Abs(v0) * 8 + Abs(v1);
          AACGetHuffmanCode(aCB, sym, code, bits);
          Inc(cost, bits);
          if v0 <> 0 then Inc(cost);
          if v1 <> 0 then Inc(cost);
          Inc(k, 2);
        end;
      end;
    9, 10:
      begin
        if (aCount mod 2) <> 0 then Exit;
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1];
          if (Abs(v0) > 12) or (Abs(v1) > 12) then Exit;
          sym := Abs(v0) * 13 + Abs(v1);
          AACGetHuffmanCode(aCB, sym, code, bits);
          Inc(cost, bits);
          if v0 <> 0 then Inc(cost);
          if v1 <> 0 then Inc(cost);
          Inc(k, 2);
        end;
      end;
    11:
      begin
        if (aCount mod 2) <> 0 then Exit;
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1];
          m0 := Abs(v0); m1 := Abs(v1);
          if m0 > 16 then m0 := 16;
          if m1 > 16 then m1 := 16;
          sym := m0 * 17 + m1;
          AACGetHuffmanCode(aCB, sym, code, bits);
          Inc(cost, bits);
          if v0 <> 0 then Inc(cost);
          if v1 <> 0 then Inc(cost);
          if Abs(v0) >= 16 then
          begin
            nb := 0;
            while (1 shl (nb + 1)) <= Abs(v0) do Inc(nb);
            { escape = (nb-4) ones + zero + nb bits }
            Inc(cost, 2 * nb - 3);
          end;
          if Abs(v1) >= 16 then
          begin
            nb := 0;
            while (1 shl (nb + 1)) <= Abs(v1) do Inc(nb);
            Inc(cost, 2 * nb - 3);
          end;
          Inc(k, 2);
        end;
      end;
  else
    Exit;
  end;
  Result := cost;
end;

function TAACEncoder.ChooseCodebook(const aQ: PSmallInt; aCount: Integer): Integer;
var
  i, maxAbs, bestCost, c, cost: Integer;
begin
  maxAbs := 0;
  for i := 0 to aCount - 1 do
    if Abs(Integer(aQ[i])) > maxAbs then
      maxAbs := Abs(Integer(aQ[i]));
  if maxAbs = 0 then
  begin
    Result := 0;
    Exit;
  end;
  bestCost := MaxInt;
  Result := 0;
  for c := 1 to 11 do
  begin
    case c of
      1, 2: if maxAbs > 1 then Continue;
      3, 4: if maxAbs > 2 then Continue;
      5, 6: if maxAbs > 4 then Continue;
      7, 8: if maxAbs > 7 then Continue;
      9, 10: if maxAbs > 12 then Continue;
    end;
    cost := BandCost(aQ, aCount, c);
    if (cost >= 0) and (cost < bestCost) then
    begin
      bestCost := cost;
      Result := c;
    end;
  end;
end;

procedure TAACEncoder.WriteSpectrumBand(var aBW: TAACBitWriter; aCB: Integer;
  const aQ: PSmallInt; aCount: Integer);
var
  k, v0, v1, v2, v3, sym, m0, m1, nb, mag, i: Integer;
  vals: array [0 .. 3] of Integer;
begin
  case aCB of
    1, 2:
      begin
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1]; v2 := aQ[k + 2]; v3 := aQ[k + 3];
          sym := (v0 + 1) * 27 + (v1 + 1) * 9 + (v2 + 1) * 3 + (v3 + 1);
          WriteHuffSymbol(aBW, aCB, sym);
          Inc(k, 4);
        end;
      end;
    3, 4:
      begin
        k := 0;
        while k < aCount do
        begin
          vals[0] := aQ[k]; vals[1] := aQ[k + 1];
          vals[2] := aQ[k + 2]; vals[3] := aQ[k + 3];
          sym := Abs(vals[0]) * 27 + Abs(vals[1]) * 9 + Abs(vals[2]) * 3 + Abs(vals[3]);
          WriteHuffSymbol(aBW, aCB, sym);
          for i := 0 to 3 do
            if vals[i] <> 0 then
            begin
              if vals[i] < 0 then aBW.WriteBit(1) else aBW.WriteBit(0);
            end;
          Inc(k, 4);
        end;
      end;
    5, 6:
      begin
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1];
          sym := (v0 + 4) * 9 + (v1 + 4);
          WriteHuffSymbol(aBW, aCB, sym);
          Inc(k, 2);
        end;
      end;
    7, 8:
      begin
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1];
          sym := Abs(v0) * 8 + Abs(v1);
          WriteHuffSymbol(aBW, aCB, sym);
          if v0 <> 0 then
          begin
            if v0 < 0 then aBW.WriteBit(1) else aBW.WriteBit(0);
          end;
          if v1 <> 0 then
          begin
            if v1 < 0 then aBW.WriteBit(1) else aBW.WriteBit(0);
          end;
          Inc(k, 2);
        end;
      end;
    9, 10:
      begin
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1];
          sym := Abs(v0) * 13 + Abs(v1);
          WriteHuffSymbol(aBW, aCB, sym);
          if v0 <> 0 then
          begin
            if v0 < 0 then aBW.WriteBit(1) else aBW.WriteBit(0);
          end;
          if v1 <> 0 then
          begin
            if v1 < 0 then aBW.WriteBit(1) else aBW.WriteBit(0);
          end;
          Inc(k, 2);
        end;
      end;
    11:
      begin
        k := 0;
        while k < aCount do
        begin
          v0 := aQ[k]; v1 := aQ[k + 1];
          m0 := Abs(v0); m1 := Abs(v1);
          if m0 > 16 then m0 := 16;
          if m1 > 16 then m1 := 16;
          sym := m0 * 17 + m1;
          WriteHuffSymbol(aBW, aCB, sym);
          if v0 <> 0 then
          begin
            if v0 < 0 then aBW.WriteBit(1) else aBW.WriteBit(0);
          end;
          if v1 <> 0 then
          begin
            if v1 < 0 then aBW.WriteBit(1) else aBW.WriteBit(0);
          end;
          { escape sequences follow all sign bits }
          if Abs(v0) >= 16 then
          begin
            mag := Abs(v0);
            nb := 0;
            while (1 shl (nb + 1)) <= mag do Inc(nb);
            if nb > 4 then
              aBW.WriteBits((Cardinal(1) shl (nb - 4)) - 1, nb - 4);
            aBW.WriteBit(0);
            aBW.WriteBits(Cardinal(mag - (1 shl nb)), nb);
          end;
          if Abs(v1) >= 16 then
          begin
            mag := Abs(v1);
            nb := 0;
            while (1 shl (nb + 1)) <= mag do Inc(nb);
            if nb > 4 then
              aBW.WriteBits((Cardinal(1) shl (nb - 4)) - 1, nb - 4);
            aBW.WriteBit(0);
            aBW.WriteBits(Cardinal(mag - (1 shl nb)), nb);
          end;
          Inc(k, 2);
        end;
      end;
  end;
end;

procedure TAACEncoder.WriteICSChannel(var aBW: TAACBitWriter; aChannel,
  aSF: Integer);
var
  sfb, runStart, runLen, cb, off, width: Integer;
  code: Cardinal;
  bits: Integer;
begin
  { global_gain carries the 2^16 spectral scale bias relative to the
    internal normalized-PCM quantization scalefactor. }
  if aSF + AAC_SPECTRUM_SF_BIAS > 255 then
    aBW.WriteBits(255, 8)
  else
    aBW.WriteBits(Word(aSF + AAC_SPECTRUM_SF_BIAS), 8); { global_gain }
  aBW.WriteBits(0, 1);                       { ics_reserved_bit }
  aBW.WriteBits(0, 2);                       { ONLY_LONG_SEQUENCE }
  aBW.WriteBits(0, 1);                       { window_shape = sine }
  aBW.WriteBits(Word(FMaxSFB[aChannel]), 6); { max_sfb }
  aBW.WriteBits(0, 1);                       { predictor_data_present = 0 }

  { section_data }
  sfb := 0;
  while sfb < FMaxSFB[aChannel] do
  begin
    cb := FCB[aChannel, sfb];
    runStart := sfb;
    while (sfb < FMaxSFB[aChannel]) and (FCB[aChannel, sfb] = cb) do
      Inc(sfb);
    runLen := sfb - runStart;
    aBW.WriteBits(Word(cb), 4);
    while runLen >= 31 do
    begin
      aBW.WriteBits(31, 5);
      Dec(runLen, 31);
    end;
    aBW.WriteBits(Word(runLen), 5);
  end;

  { scale_factor_data: uniform step, so every delta is zero }
  AACGetScalefactorCode(0, code, bits);
  for sfb := 0 to FMaxSFB[aChannel] - 1 do
    if FCB[aChannel, sfb] <> 0 then
      aBW.WriteBits(code, bits);

  aBW.WriteBits(0, 1);                       { pulse_data_present }
  aBW.WriteBits(0, 1);                       { tns_data_present }
  aBW.WriteBits(0, 1);                       { gain_control_data_present }

  { spectral_data }
  for sfb := 0 to FMaxSFB[aChannel] - 1 do
  begin
    cb := FCB[aChannel, sfb];
    if cb = 0 then
      Continue;
    off := AACSwbLong(FSampleRateIndex, sfb);
    width := AACSwbLong(FSampleRateIndex, sfb + 1) - off;
    WriteSpectrumBand(aBW, cb, @FQuant[aChannel, off], width);
  end;
end;

function TAACEncoder.EncodeAttempt(aGShift: Integer; out aRawBytes: Integer): Boolean;
var
  sf, c, sfb, i, off, width, q, sfQ: Integer;
  v, inv: Single;
begin
  Result := False;
  aRawBytes := 0;
  sf := FBaseSF + aGShift;
  if sf > 255 then sf := 255;
  if sf < FSfMin then sf := FSfMin;
  if sf < 0 then sf := 0;
  inv := GPow34Inv[sf];

  for c := 0 to FChannels - 1 do
  begin
    FMaxSFB[c] := 0;
    for sfb := 0 to FNumSwb - 1 do
    begin
      off := AACSwbLong(FSampleRateIndex, sfb);
      width := AACSwbLong(FSampleRateIndex, sfb + 1) - off;
      for i := 0 to width - 1 do
      begin
        v := FSpec[c, off + i];
        if v = 0 then
          q := 0
        else
        begin
          q := Trunc(Pow34(Abs(v)) * inv + Q_ROUNDING);
          if q > MAX_QUANT_ENC then q := MAX_QUANT_ENC;
          if v < 0 then q := -q;
        end;
        FQuant[c, off + i] := SmallInt(q);
      end;
      FCB[c, sfb] := ChooseCodebook(@FQuant[c, off], width);
      if FCB[c, sfb] <> 0 then
        FMaxSFB[c] := sfb + 1;
    end;
  end;

  FBW.Reset;
  if FChannels = 1 then
  begin
    FBW.WriteBits(0, 3);   { ID_SCE }
    FBW.WriteBits(0, 4);   { element_instance_tag }
    WriteICSChannel(FBW, 0, sf);
  end
  else
  begin
    FBW.WriteBits(1, 3);   { ID_CPE }
    FBW.WriteBits(0, 4);   { element_instance_tag }
    FBW.WriteBits(0, 1);   { common_window = 0 }
    WriteICSChannel(FBW, 0, sf);
    WriteICSChannel(FBW, 1, sf);
  end;
  FBW.WriteBits(7, 3);     { ID_END }
  FBW.AlignToByte;
  aRawBytes := FBW.BytesWritten;

  Result := True;
end;

function TAACEncoder.EmitChunk(const aChunk0, aChunk1: array of Single;
  aOut: TCore_Stream; out aError: string): Boolean;
var
  c, n, lo, hi, mid, rawBytes, budget, bestG: Integer;
  maxAmp, amp, w, smp: Single;
  rawFits: Boolean;
  outBuf: TAACByteArray;
begin
  Result := False;
  aError := '';
  { Build the 2048 sample overlapped block [previous half | new half],
    apply the sine window and run the forward MDCT for each channel. }
  maxAmp := 0;
  for c := 0 to FChannels - 1 do
  begin
    for n := 0 to 2047 do
    begin
      if n < 1024 then
      begin
        if FPrimed then
          smp := FHold[c, n]
        else
          smp := 0;
        w := AAC_SINE_LONG_HALF[n];
      end
      else
      begin
        if c = 0 then
          smp := aChunk0[n - 1024]
        else
          smp := aChunk1[n - 1024];
        w := AAC_SINE_LONG_HALF[2047 - n];
      end;
      FWindowBuf[c, n] := smp * w;
    end;
    FFilter.MDCTLong(@FWindowBuf[c, 0], @FSpec[c, 0]);
    for n := 0 to 1023 do
    begin
      amp := Abs(FSpec[c, n]);
      if amp > maxAmp then
        maxAmp := amp;
    end;
  end;
  { advance overlap history with the new half }
  for c := 0 to FChannels - 1 do
    for n := 0 to 1023 do
    begin
      if c = 0 then
        FHold[c, n] := aChunk0[n]
      else
        FHold[c, n] := aChunk1[n];
    end;
  FPrimed := True;

  { Derive the base scalefactor so that the peak line quantizes to
    QREF_DEFAULT; G shifts the whole frame. }
  if maxAmp > 0 then
    FBaseSF := Round(100.0 + 4.0 * Log2F(maxAmp) -
      (16.0 / 3.0) * Log2F(QREF_DEFAULT))
  else
    FBaseSF := 0;
  FSfMin := FBaseSF - SF_PRECISION_SPAN;
  if FSfMin < 0 then
    FSfMin := 0;

  budget := FTargetFrameBytes - AAC_ADTS_HEADER_BYTES;
  if budget < 4 then
    budget := 4;

  { Find the smallest G (finest quantization) that fits the budget. }
  rawFits := False;
  if EncodeAttempt(G_MIN, rawBytes) and (rawBytes <= budget) then
    bestG := G_MIN
  else
  begin
    lo := G_MIN;
    hi := G_MAX;
    while lo < hi do
    begin
      { lo is negative, so use a non-negative span: Pascal div truncates
        toward zero and (lo + hi) div 2 can stall the search. }
      mid := lo + ((hi - lo) shr 1);
      if EncodeAttempt(mid, rawBytes) and (rawBytes <= budget) then
        hi := mid
      else
        lo := mid + 1;
    end;
    bestG := lo;
  end;
  EncodeAttempt(bestG, rawBytes);
  while (rawBytes > budget) and (bestG < G_MAX) do
  begin
    Inc(bestG);
    EncodeAttempt(bestG, rawBytes);
  end;
  if rawBytes > FWorstRawBytes then
    FWorstRawBytes := rawBytes;

  SetLength(outBuf, AAC_ADTS_HEADER_BYTES + rawBytes);
  AACBuildAdtsHeader(outBuf, FSampleRateIndex, FChannels,
    Length(outBuf));
  if rawBytes > 0 then
    CopyPtr(@FBW.Data[0], @outBuf[AAC_ADTS_HEADER_BYTES], rawBytes);
  aOut.WriteBuffer(outBuf[0], Length(outBuf));
  Inc(FFrameCount);
  Result := True;
end;

function TAACEncoder.EncodePcm(aPcm: PSingle; aFrames: Integer; aOut: TCore_Stream;
  out aError: string): Boolean;
var
  i, c: Integer;
  chunk0, chunk1: array [0 .. AAC_FRAME_SAMPLES - 1] of Single;
begin
  Result := False;
  aError := '';
  if not FValid then
  begin
    aError := FErrorMessage;
    Exit;
  end;
  if FFinished then
  begin
    aError := 'encoder already finished';
    Exit;
  end;
  if (aFrames < 0) or ((aFrames > 0) and ((aPcm = nil) or (aOut = nil))) then
  begin
    aError := 'invalid encoder arguments';
    Exit;
  end;
  for i := 0 to aFrames - 1 do
  begin
    for c := 0 to FChannels - 1 do
      FAccum[c, FAccumCount] := aPcm[i * FChannels + c];
    Inc(FAccumCount);
    if FAccumCount = AAC_FRAME_SAMPLES then
    begin
      CopyPtr(@FAccum[0, 0], @chunk0[0], SizeOf(Single) * AAC_FRAME_SAMPLES);
      if FChannels = 2 then
        CopyPtr(@FAccum[1, 0], @chunk1[0], SizeOf(Single) * AAC_FRAME_SAMPLES)
      else
        FillChar(chunk1[0], SizeOf(Single) * AAC_FRAME_SAMPLES, 0);
      if not EmitChunk(chunk0, chunk1, aOut, aError) then
        Exit;
      FAccumCount := 0;
    end;
  end;
  Result := True;
end;

function TAACEncoder.Finish(aOut: TCore_Stream; out aError: string): Boolean;
var
  chunk0, chunk1: array [0 .. AAC_FRAME_SAMPLES - 1] of Single;
  i: Integer;
begin
  Result := False;
  aError := '';
  if not FValid then
  begin
    aError := FErrorMessage;
    Exit;
  end;
  if FFinished then
  begin
    aError := 'encoder already finished';
    Exit;
  end;
  if aOut = nil then
  begin
    aError := 'nil output stream';
    Exit;
  end;
  if FAccumCount > 0 then
  begin
    for i := FAccumCount to AAC_FRAME_SAMPLES - 1 do
    begin
      FAccum[0, i] := 0;
      if FChannels = 2 then
        FAccum[1, i] := 0;
    end;
    CopyPtr(@FAccum[0, 0], @chunk0[0], SizeOf(Single) * AAC_FRAME_SAMPLES);
    if FChannels = 2 then
      CopyPtr(@FAccum[1, 0], @chunk1[0], SizeOf(Single) * AAC_FRAME_SAMPLES)
    else
      FillChar(chunk1[0], SizeOf(Single) * AAC_FRAME_SAMPLES, 0);
    if not EmitChunk(chunk0, chunk1, aOut, aError) then
      Exit;
    FAccumCount := 0;
  end;
  if FPrimed then
  begin
    { final overlap block [last half | zeros] }
    FillChar(chunk0[0], SizeOf(Single) * AAC_FRAME_SAMPLES, 0);
    FillChar(chunk1[0], SizeOf(Single) * AAC_FRAME_SAMPLES, 0);
    if not EmitChunk(chunk0, chunk1, aOut, aError) then
      Exit;
  end;
  FFinished := True;
  Result := True;
end;

initialization
  InitPow34Inv;

end.
