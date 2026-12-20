{ ****************************************************************************** }
{ * Z.AAC.Decoder                                                            * }
{ * ------------------------------------------------------------------------ * }
{ * ISO/IEC 14496-3 AAC-LC decoder: ADTS framing, raw_data_block, ICS,        * }
{ * section / scalefactor Huffman, spectral decode + dequantization, pulses, * }
{ * TNS, mid/side and intensity stereo, PNS, IMDCT windowing and overlap-add.* }
{ *                                                                          * }
{ * Supported: AAC-LC (object type 2), mono/stereo, all 13 table sample      * }
{ * rates, long and short window sequences, sine and KBD windows. The tools  * }
{ * of Main profile (prediction / LTP) and SSR gain control are rejected     * }
{ * with an explicit error so malformed input never produces silent garbage. * }
{ ****************************************************************************** }

unit GW.AAC.Decoder;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{$R-}{$Q-}

interface

uses
  SysUtils, Z.Core, GW.AAC.Types, GW.AAC.Tables, GW.AAC.BitIO, GW.AAC.Huffman,
  GW.AAC.Filterbank;

type
  { Persistent per-channel synthesis state (overlap buffer and previous
    window sequence / shape). }
  TAACChannelState = record
    Saved: array [0 .. AAC_FRAME_SAMPLES - 1] of Single;
    PrevShape: Integer;
    PrevSeq: Integer;
  end;

  TAACDecoder = class
  private
    FSampleRateIndex: Integer;
    FChannels: Integer;
    FFrameCount: Int64;
    FRandomState: Cardinal;
    FState: array [0 .. AAC_MAX_CHANNELS - 1] of TAACChannelState;
    FFilterbank: TAACFilterbank;
  public
    constructor Create(aSampleRateIndex, aChannels: Integer);
    procedure Reset;
    { Decode one complete ADTS frame (header included). Output is interleaved
      float PCM, aOut must hold at least aOutFrameCapacity * Channels samples.
      On success aFramesOut is AAC_FRAME_SAMPLES (1024 per channel). }
    function DecodeAdtsFrame(aData: PByte; aSize: Integer; aOut: PSingle;
      aOutFrameCapacity: Integer; out aFramesOut: Integer;
      out aError: string): Boolean;
    { Decode one raw_data_block (no ADTS header, used by tests and by
      DecodeAdtsFrame after header validation). }
    function DecodeRawDataBlock(aData: PByte; aSize: Integer; aOut: PSingle;
      aOutFrameCapacity: Integer; out aFramesOut: Integer;
      out aError: string): Boolean;
    property SampleRateIndex: Integer read FSampleRateIndex;
    property Channels: Integer read FChannels;
    property FrameCount: Int64 read FFrameCount;
  end;

{ Expose the quantized magnitude table for tests. Returns |q|^(4/3). }
function AACQuantToPow43(aQ: Integer): Single;

var
  { When True the decoder prints a one-line tool trace per frame. }
  AACDebugTrace: Boolean = False;

implementation

const
  { Normalized-PCM output scale: 1 / 2^16. }
  AAC_PCM_OUT_SCALE = 1.52587890625E-5;

const
  NOISE_OFFSET   = 90;
  NOISE_PRE      = 256;
  NOISE_PRE_BITS = 9;
  SCALE_DIFF_ZERO = 60;
  TNS_MAX_ORDER  = 20;

type
  TAACTnsFilter = record
    Length: Integer;
    Order: Integer;
    Direction: Integer;
    Coefs: array [0 .. TNS_MAX_ORDER - 1] of Single;
  end;

  TAACTnsInfo = record
    Present: Boolean;
    NFilt: array [0 .. 7] of Integer;
    Filt: array [0 .. 7, 0 .. 2] of TAACTnsFilter;
  end;

  TAACPulseInfo = record
    Present: Boolean;
    NumPulse: Integer;
    Pos: array [0 .. 3] of Integer;
    Amp: array [0 .. 3] of Integer;
  end;

  TAACIcsInfo = record
    WindowSeq: Integer;
    WindowShape: Integer;
    PrevSeq: Integer;
    PrevShape: Integer;
    MaxSFB: Integer;
    NumWindows: Integer;
    NumGroups: Integer;
    GroupLen: array [0 .. 7] of Integer;
    NumSwb: Integer;
    RateIdx: Integer;
    TnsMaxBands: Integer;
  end;

  TAACChannelData = record
    Ics: TAACIcsInfo;
    GlobalGain: Integer;
    BandType: array [0 .. 127] of Byte;
    SFO: array [0 .. 127] of Integer;
    SFScale: array [0 .. 127] of Single;
    Pulse: TAACPulseInfo;
    Tns: TAACTnsInfo;
    Quant: array [0 .. AAC_FRAME_SAMPLES - 1] of SmallInt;
    Coeffs: array [0 .. AAC_FRAME_SAMPLES - 1] of Single;
  end;

var
  GQ43Ready: Boolean = False;
  GQ43Table: array [0 .. AAC_MAX_QUANT + 1] of Single;

procedure InitQ43;
var
  i: Integer;
  v: Double;
begin
  if GQ43Ready then
    Exit;
  GQ43Table[0] := 0;
  for i := 1 to AAC_MAX_QUANT + 1 do
  begin
    v := i;
    { |q|^(4/3) = q * cbrt(q); computed in double once at start-up. }
    GQ43Table[i] := v * Exp(Ln(v) / 3.0);
  end;
  GQ43Ready := True;
end;

function AACQuantToPow43(aQ: Integer): Single;
begin
  if aQ < 0 then
    aQ := -aQ;
  if aQ > AAC_MAX_QUANT + 1 then
    aQ := AAC_MAX_QUANT + 1;
  Result := GQ43Table[aQ];
end;

constructor TAACDecoder.Create(aSampleRateIndex, aChannels: Integer);
begin
  inherited Create;
  InitQ43;
  FSampleRateIndex := aSampleRateIndex;
  FChannels := aChannels;
  Reset;
end;

procedure TAACDecoder.Reset;
var
  c: Integer;
begin
  FFrameCount := 0;
  FRandomState := $1F2E3D4C;
  for c := 0 to AAC_MAX_CHANNELS - 1 do
  begin
    FillChar(FState[c].Saved[0], SizeOf(FState[c].Saved), 0);
    FState[c].PrevShape := 0;
    FState[c].PrevSeq := 0;
  end;
end;

{ ---------------------------------------------------------------- parsing }

function DecodeIcsInfo(var aBR: TAACBitReader; var aIcs: TAACIcsInfo;
  aRateIdx: Integer; out aError: string): Boolean;
var
  grouping, i: Integer;
begin
  Result := False;
  aError := '';
  { reserved bit: read and ignore like the reference decoder }
  aBR.ReadBit;
  aIcs.WindowSeq := Integer(aBR.ReadBits(2));
  aIcs.WindowShape := aBR.ReadBit;
  aIcs.RateIdx := aRateIdx;
  if aIcs.WindowSeq = Integer(wsEightShort) then
  begin
    aIcs.MaxSFB := Integer(aBR.ReadBits(4));
    grouping := Integer(aBR.ReadBits(7));
    aIcs.NumWindows := 8;
    aIcs.NumGroups := 1;
    aIcs.GroupLen[0] := 1;
    for i := 0 to 6 do
    begin
      if (grouping and (1 shl (6 - i))) <> 0 then
        Inc(aIcs.GroupLen[aIcs.NumGroups - 1])
      else
      begin
        Inc(aIcs.NumGroups);
        aIcs.GroupLen[aIcs.NumGroups - 1] := 1;
      end;
    end;
    aIcs.NumSwb := AACNumSwbShort(aRateIdx);
    aIcs.TnsMaxBands := AACTnsMaxBandsShort(aRateIdx);
  end
  else
  begin
    aIcs.MaxSFB := Integer(aBR.ReadBits(6));
    aIcs.NumWindows := 1;
    aIcs.NumGroups := 1;
    aIcs.GroupLen[0] := 1;
    if aBR.ReadBit <> 0 then
    begin
      { prediction / LTP are Main/LTP profile tools; LC forbids them }
      aError := 'predictor_data_present not allowed in AAC-LC';
      Exit;
    end;
    aIcs.NumSwb := AACNumSwbLong(aRateIdx);
    aIcs.TnsMaxBands := AACTnsMaxBandsLong(aRateIdx);
  end;
  if aBR.Overrun then
  begin
    aError := 'bitstream overrun in ics_info';
    Exit;
  end;
  if aIcs.MaxSFB > aIcs.NumSwb then
  begin
    aError := Format('max_sfb %d exceeds num_swb %d', [aIcs.MaxSFB, aIcs.NumSwb]);
    Exit;
  end;
  Result := True;
end;

function DecodeBandTypes(var aBR: TAACBitReader; var aCh: TAACChannelData;
  out aError: string): Boolean;
var
  bits, g, k, idx, sectEnd, incr, sectLen, cb, i: Integer;
begin
  Result := False;
  aError := '';
  if aCh.Ics.WindowSeq = Integer(wsEightShort) then
    bits := 3
  else
    bits := 5;
  for g := 0 to aCh.Ics.NumGroups - 1 do
  begin
    k := 0;
    while k < aCh.Ics.MaxSFB do
    begin
      cb := Integer(aBR.ReadBits(4));
      if cb = 12 then
      begin
        aError := 'invalid band type 12';
        Exit;
      end;
      sectLen := 0;
      sectEnd := k;
      repeat
        incr := Integer(aBR.ReadBits(bits));
        Inc(sectLen, incr);
        sectEnd := k + sectLen;
        if aBR.Overrun then
        begin
          aError := 'bitstream overrun in section_data';
          Exit;
        end;
        if sectEnd > aCh.Ics.MaxSFB then
        begin
          aError := 'section length exceeds max_sfb';
          Exit;
        end;
      until incr <> ((1 shl bits) - 1);
      if sectLen <= 0 then
      begin
        aError := 'zero section length';
        Exit;
      end;
      idx := g * aCh.Ics.MaxSFB + k;
      for i := k to sectEnd - 1 do
      begin
        aCh.BandType[idx] := Byte(cb);
        Inc(idx);
      end;
      k := sectEnd;
    end;
  end;
  Result := True;
end;

function DecodeScalefactors(var aBR: TAACBitReader; var aCh: TAACChannelData;
  out aError: string): Boolean;
var
  offset: array [0 .. 2] of Integer;
  noiseFlag, g, sfb, idx, bt, delta, clipped: Integer;
  valid: Boolean;
begin
  Result := False;
  aError := '';
  offset[0] := aCh.GlobalGain;
  offset[1] := aCh.GlobalGain - NOISE_OFFSET;
  offset[2] := 0;
  noiseFlag := 1;
  for g := 0 to aCh.Ics.NumGroups - 1 do
    for sfb := 0 to aCh.Ics.MaxSFB - 1 do
    begin
      idx := g * aCh.Ics.MaxSFB + sfb;
      bt := aCh.BandType[idx];
      case bt of
        0:
          begin
            aCh.SFO[idx] := 0;
            aCh.SFScale[idx] := 0;
          end;
        13:
          begin
            if noiseFlag > 0 then
            begin
              Dec(noiseFlag);
              offset[1] := offset[1] + Integer(aBR.ReadBits(NOISE_PRE_BITS)) - NOISE_PRE;
            end
            else
            begin
              delta := AACDecodeScalefactorDelta(aBR, valid);
              if not valid then
              begin
                aError := 'invalid noise scalefactor codeword';
                Exit;
              end;
              offset[1] := offset[1] + delta;
            end;
            if aBR.Overrun then
            begin
              aError := 'bitstream overrun in scalefactor_data';
              Exit;
            end;
            clipped := offset[1];
            if clipped < -100 then clipped := -100
            else if clipped > 155 then clipped := 155;
            aCh.SFO[idx] := clipped;
            { PNS target band norm 2^(offset/4); our synthesis chain uses
              the same polarity as the spectral bands. }
            aCh.SFScale[idx] := AACPow2SF(clipped + 100);
          end;
        14, 15:
          begin
            delta := AACDecodeScalefactorDelta(aBR, valid);
            if not valid then
            begin
              aError := 'invalid intensity scalefactor codeword';
              Exit;
            end;
            offset[2] := offset[2] + delta;
            clipped := offset[2];
            if clipped < -155 then clipped := -155
            else if clipped > 100 then clipped := 100;
            aCh.SFO[idx] := clipped - 100;
            aCh.SFScale[idx] := AACPow2SF(-aCh.SFO[idx]);
          end;
      else
        begin
          delta := AACDecodeScalefactorDelta(aBR, valid);
          if not valid then
          begin
            aError := 'invalid scalefactor codeword';
            Exit;
          end;
          offset[0] := offset[0] + delta;
          if (offset[0] < 0) or (offset[0] > 255) then
          begin
            aError := Format('scalefactor %d out of range', [offset[0]]);
            Exit;
          end;
          aCh.SFO[idx] := offset[0] - 100;
          aCh.SFScale[idx] := AACPow2SF(offset[0]);
        end;
      end;
    end;
  Result := True;
end;

function DecodePulses(var aBR: TAACBitReader; var aCh: TAACChannelData;
  out aError: string): Boolean;
var
  i, swb, maxPos: Integer;
begin
  Result := False;
  aError := '';
  aCh.Pulse.NumPulse := Integer(aBR.ReadBits(2)) + 1;
  swb := Integer(aBR.ReadBits(6));
  if swb >= aCh.Ics.NumSwb then
  begin
    aError := 'pulse start sfb out of range';
    Exit;
  end;
  if aCh.Ics.WindowSeq = Integer(wsEightShort) then
  begin
    aError := 'pulse tool not allowed with eight short sequence';
    Exit;
  end;
  maxPos := AACSwbLong(aCh.Ics.RateIdx, aCh.Ics.NumSwb);
  aCh.Pulse.Pos[0] := AACSwbLong(aCh.Ics.RateIdx, swb) + Integer(aBR.ReadBits(5));
  if aCh.Pulse.Pos[0] >= maxPos then
  begin
    aError := 'pulse position out of range';
    Exit;
  end;
  aCh.Pulse.Amp[0] := Integer(aBR.ReadBits(4));
  for i := 1 to aCh.Pulse.NumPulse - 1 do
  begin
    aCh.Pulse.Pos[i] := aCh.Pulse.Pos[i - 1] + Integer(aBR.ReadBits(5));
    if aCh.Pulse.Pos[i] >= maxPos then
    begin
      aError := 'pulse position out of range';
      Exit;
    end;
    aCh.Pulse.Amp[i] := Integer(aBR.ReadBits(4));
  end;
  if aBR.Overrun then
  begin
    aError := 'bitstream overrun in pulse_data';
    Exit;
  end;
  aCh.Pulse.Present := True;
  Result := True;
end;

function DecodeTnsData(var aBR: TAACBitReader; var aCh: TAACChannelData;
  out aError: string): Boolean;
var
  is8, w, filt, coefRes, coefCompress, coefLen, tmp2Idx, i, maxOrder: Integer;
  val: Integer;
  v: Single;
begin
  Result := False;
  aError := '';
  is8 := 0;
  if aCh.Ics.WindowSeq = Integer(wsEightShort) then
    is8 := 1;
  if is8 <> 0 then
    maxOrder := 7
  else
    maxOrder := 12;
  for w := 0 to aCh.Ics.NumWindows - 1 do
  begin
    if is8 <> 0 then
      aCh.Tns.NFilt[w] := aBR.ReadBit
    else
      aCh.Tns.NFilt[w] := Integer(aBR.ReadBits(2));
    if aCh.Tns.NFilt[w] <> 0 then
    begin
      coefRes := aBR.ReadBit;
      for filt := 0 to aCh.Tns.NFilt[w] - 1 do
      begin
        if is8 <> 0 then
          aCh.Tns.Filt[w, filt].Length := Integer(aBR.ReadBits(4))
        else
          aCh.Tns.Filt[w, filt].Length := Integer(aBR.ReadBits(6));
        if is8 <> 0 then
          aCh.Tns.Filt[w, filt].Order := Integer(aBR.ReadBits(3))
        else
          aCh.Tns.Filt[w, filt].Order := Integer(aBR.ReadBits(5));
        if aCh.Tns.Filt[w, filt].Order > maxOrder then
        begin
          aError := Format('TNS order %d exceeds %d', [aCh.Tns.Filt[w, filt].Order, maxOrder]);
          Exit;
        end;
        if aCh.Tns.Filt[w, filt].Order <> 0 then
        begin
          aCh.Tns.Filt[w, filt].Direction := aBR.ReadBit;
          coefCompress := aBR.ReadBit;
          coefLen := coefRes + 3 - coefCompress;
          tmp2Idx := 2 * coefCompress + coefRes;
          for i := 0 to aCh.Tns.Filt[w, filt].Order - 1 do
          begin
            val := Integer(aBR.ReadBits(coefLen));
            case tmp2Idx of
              0: v := AAC_TNS_TMP2_MAP_0_3[val];
              1: v := AAC_TNS_TMP2_MAP_0_4[val];
              2: v := AAC_TNS_TMP2_MAP_1_3[val];
            else
              v := AAC_TNS_TMP2_MAP_1_4[val];
            end;
            aCh.Tns.Filt[w, filt].Coefs[i] := v;
          end;
        end;
      end;
    end;
  end;
  if aBR.Overrun then
  begin
    aError := 'bitstream overrun in TNS data';
    Exit;
  end;
  Result := True;
end;

function DecodeGainControl(var aBR: TAACBitReader; aWindowSeq: Integer;
  out aError: string): Boolean;
var
  maxBand, bd, wd, adjustNum, ad, wdCount, wdTest, alocSize: Integer;
begin
  Result := False;
  aError := '';
  { SSR gain control is outside the LC subset we decode; parse and report. }
  maxBand := Integer(aBR.ReadBits(2));
  case aWindowSeq of
    0: begin wdCount := 1; wdTest := 0; alocSize := 5; end;
    1: begin wdCount := 2; wdTest := 1; alocSize := 2; end;
    2: begin wdCount := 8; wdTest := 0; alocSize := 2; end;
  else
    begin wdCount := 2; wdTest := 1; alocSize := 5; end;
  end;
  for bd := 0 to maxBand - 1 do
    for wd := 0 to wdCount - 1 do
    begin
      adjustNum := Integer(aBR.ReadBits(3));
      for ad := 0 to adjustNum - 1 do
      begin
        if (wd = 0) and (wdTest <> 0) then
          aBR.SkipBits(4 + 4)
        else
          aBR.SkipBits(4 + alocSize);
      end;
    end;
  if aBR.Overrun then
  begin
    aError := 'bitstream overrun in gain_control_data';
    Exit;
  end;
  aError := 'SSR gain control is not supported in AAC-LC';
  Result := False;
end;

function DecodeSpectrumAndDequant(var aBR: TAACBitReader;
  var aCh: TAACChannelData; var aRandomState: Cardinal;
  out aError: string): Boolean;
var
  g, gLen, sfb, idx, w, wStart, offStart, bandLen, c, k: Integer;
  bt, winIdx, base: Integer;
  q, outIdx: Integer;
  scale, raw, energy: Single;
  rnd: Cardinal;
  s32: Integer;
  ok: Boolean;
begin
  Result := False;
  aError := '';
  FillChar(aCh.Quant[0], SizeOf(aCh.Quant), 0);
  FillChar(aCh.Coeffs[0], SizeOf(aCh.Coeffs), 0);
  { Bands at and above max_sfb stay zero. }
  idx := 0;
  wStart := 0;
  for g := 0 to aCh.Ics.NumGroups - 1 do
  begin
    gLen := aCh.Ics.GroupLen[g];
    for sfb := 0 to aCh.Ics.MaxSFB - 1 do
    begin
      bt := aCh.BandType[idx];
      if aCh.Ics.WindowSeq = Integer(wsEightShort) then
      begin
        offStart := AACSwbShort(aCh.Ics.RateIdx, sfb);
        bandLen := AACSwbShort(aCh.Ics.RateIdx, sfb + 1) - offStart;
      end
      else
      begin
        offStart := AACSwbLong(aCh.Ics.RateIdx, sfb);
        bandLen := AACSwbLong(aCh.Ics.RateIdx, sfb + 1) - offStart;
      end;
      if bt = 13 then
      begin
        { Perceptual noise substitution: LCG noise normalized to band norm. }
        for w := 0 to gLen - 1 do
        begin
          winIdx := wStart + w;
          base := winIdx * 128 + offStart;
          energy := 0;
          for k := 0 to bandLen - 1 do
          begin
            rnd := aRandomState * 1664525 + 1013904223;
            aRandomState := rnd;
            { The reference decoder treats the LCG output as a signed 32-bit
              integer before converting to float (sign bit is significant).
              Cardinal/Integer are fixed 32-bit on every target; Delphi's Linux
              64-bit compiler defines LongWord/LongInt as 8 bytes, which would
              let the LCG skip its 32-bit wrap. }
            s32 := Integer(rnd);
            raw := s32;
            aCh.Coeffs[base + k] := raw;
            energy := energy + raw * raw;
          end;
          if energy > 0 then
            scale := aCh.SFScale[idx] / Sqrt(energy)
          else
            scale := 0;
          for k := 0 to bandLen - 1 do
            aCh.Coeffs[base + k] := aCh.Coeffs[base + k] * scale;
        end;
      end
      else if (bt >= AAC_BT_FIRST_SPECTRAL) and (bt <= AAC_BT_LAST_SPECTRAL) then
        begin
          for w := 0 to gLen - 1 do
          begin
            winIdx := wStart + w;
            base := winIdx * 128 + offStart;
            ok := AACDecodeSpectralCodebook(aBR, bt, bandLen, @aCh.Quant[base]);
            if not ok then
            begin
              aError := Format('spectral decode failed (cb=%d sfb=%d bitpos=%d)', [bt, sfb, aBR.BitPos]);
              Exit;
            end;
          end;
        end
      else if (bt = 14) or (bt = 15) then
        begin
          { right channel coefficients are reconstructed by intensity stereo }
        end
      else if bt <> 0 then
        begin
          aError := Format('unsupported band type %d', [bt]);
          Exit;
        end;
      Inc(idx);
    end;
    Inc(wStart, gLen);
  end;
  if aBR.Overrun then
  begin
    aError := 'bitstream overrun in spectral_data';
    Exit;
  end;

  { Pulse data modifies quantized lines before dequantization. }
  if aCh.Pulse.Present then
  begin
    for k := 0 to aCh.Pulse.NumPulse - 1 do
    begin
      { Find the band owning this line; ignore pulses landing in a zero or
        noise band, as the reference decoder does. }
      sfb := 0;
      while (sfb < aCh.Ics.MaxSFB - 1) and
        (AACSwbLong(aCh.Ics.RateIdx, sfb + 1) <= aCh.Pulse.Pos[k]) do
        Inc(sfb);
      bt := aCh.BandType[sfb];
      if (bt < AAC_BT_FIRST_SPECTRAL) or (bt > AAC_BT_LAST_SPECTRAL) then
        Continue;
      q := aCh.Quant[aCh.Pulse.Pos[k]];
      if q > 0 then
        q := q + aCh.Pulse.Amp[k]
      else if q < 0 then
        q := q - aCh.Pulse.Amp[k]
      else
        q := -aCh.Pulse.Amp[k];
      if q > 32767 then q := 32767
      else if q < -32768 then q := -32768;
      aCh.Quant[aCh.Pulse.Pos[k]] := SmallInt(q);
    end;
  end;

  { Dequantize spectral bands: sign(q) * |q|^(4/3) * 2^((sf-100)/4). }
  idx := 0;
  wStart := 0;
  for g := 0 to aCh.Ics.NumGroups - 1 do
  begin
    gLen := aCh.Ics.GroupLen[g];
    for sfb := 0 to aCh.Ics.MaxSFB - 1 do
    begin
      bt := aCh.BandType[idx];
      if (bt >= AAC_BT_FIRST_SPECTRAL) and (bt <= AAC_BT_LAST_SPECTRAL) then
      begin
        if aCh.Ics.WindowSeq = Integer(wsEightShort) then
        begin
          offStart := AACSwbShort(aCh.Ics.RateIdx, sfb);
          bandLen := AACSwbShort(aCh.Ics.RateIdx, sfb + 1) - offStart;
        end
        else
        begin
          offStart := AACSwbLong(aCh.Ics.RateIdx, sfb);
          bandLen := AACSwbLong(aCh.Ics.RateIdx, sfb + 1) - offStart;
        end;
        scale := aCh.SFScale[idx];
        for w := 0 to gLen - 1 do
        begin
          winIdx := wStart + w;
          base := winIdx * 128 + offStart;
          for k := 0 to bandLen - 1 do
          begin
            outIdx := base + k;
            q := aCh.Quant[outIdx];
            if q = 0 then
              aCh.Coeffs[outIdx] := 0
            else if q > 0 then
              aCh.Coeffs[outIdx] := GQ43Table[q] * scale
            else
              aCh.Coeffs[outIdx] := -GQ43Table[-q] * scale;
          end;
        end;
      end;
      Inc(idx);
    end;
    Inc(wStart, gLen);
  end;
  Result := True;
end;

{ Decode one individual_channel_stream payload.
  When aCommon is True the ics_info and the previous window state have
  already been established by the caller (CPE common_window). }
function DecodeChannelStream(var aBR: TAACBitReader; var aCh: TAACChannelData;
  aRateIdx: Integer; aCommon: Boolean; const aStreamState: TAACChannelState;
  var aRandomState: Cardinal; out aError: string): Boolean;
var
  gainCtrlPresent: Integer;
begin
  Result := False;
  aError := '';
  aCh.GlobalGain := Integer(aBR.ReadBits(8));
  if not aCommon then
  begin
    aCh.Ics.PrevSeq := aStreamState.PrevSeq;
    aCh.Ics.PrevShape := aStreamState.PrevShape;
    if not DecodeIcsInfo(aBR, aCh.Ics, aRateIdx, aError) then
      Exit;
  end;
  if not DecodeBandTypes(aBR, aCh, aError) then
    Exit;
  if not DecodeScalefactors(aBR, aCh, aError) then
    Exit;
  { pulse_data_present }
  if aBR.ReadBit <> 0 then
  begin
    if not DecodePulses(aBR, aCh, aError) then
      Exit;
  end;
  aCh.Tns.Present := aBR.ReadBit <> 0;
  if aCh.Tns.Present then
  begin
    if not DecodeTnsData(aBR, aCh, aError) then
      Exit;
  end;
  gainCtrlPresent := aBR.ReadBit;
  if gainCtrlPresent <> 0 then
  begin
    if not DecodeGainControl(aBR, aCh.Ics.WindowSeq, aError) then
      Exit;
  end;
  if aBR.Overrun then
  begin
    aError := 'bitstream overrun in channel stream header';
    Exit;
  end;
  if not DecodeSpectrumAndDequant(aBR, aCh, aRandomState, aError) then
    Exit;
  Result := True;
end;

{ ---------------------------------------------------------------- tools }

procedure ApplyMidSideStereo(var aCh0, aCh1: TAACChannelData;
  const aMsMask: array of Byte; aMsPresent: Integer);
var
  g, sfb, idx, w, wStart, offStart, bandLen, i, winIdx, base: Integer;
  m, s: Single;
  maxBit: Integer;
begin
  maxBit := 13; { bands below NOISE_BT participate }
  wStart := 0;
  for g := 0 to aCh0.Ics.NumGroups - 1 do
  begin
    for sfb := 0 to aCh0.Ics.MaxSFB - 1 do
    begin
      idx := g * aCh0.Ics.MaxSFB + sfb;
      if (idx <= High(aMsMask)) and (aMsMask[idx] <> 0) and
        (Integer(aCh0.BandType[idx]) < maxBit) and
        (Integer(aCh1.BandType[idx]) < maxBit) then
      begin
        if aCh0.Ics.WindowSeq = Integer(wsEightShort) then
        begin
          offStart := AACSwbShort(aCh0.Ics.RateIdx, sfb);
          bandLen := AACSwbShort(aCh0.Ics.RateIdx, sfb + 1) - offStart;
        end
        else
        begin
          offStart := AACSwbLong(aCh0.Ics.RateIdx, sfb);
          bandLen := AACSwbLong(aCh0.Ics.RateIdx, sfb + 1) - offStart;
        end;
        for w := 0 to aCh0.Ics.GroupLen[g] - 1 do
        begin
          winIdx := wStart + w;
          base := winIdx * 128 + offStart;
          for i := 0 to bandLen - 1 do
          begin
            m := aCh0.Coeffs[base + i];
            s := aCh1.Coeffs[base + i];
            aCh0.Coeffs[base + i] := m + s;
            aCh1.Coeffs[base + i] := m - s;
          end;
        end;
      end;
    end;
    Inc(wStart, aCh0.Ics.GroupLen[g]);
  end;
end;

procedure ApplyIntensityStereo(var aCh0, aCh1: TAACChannelData;
  const aMsMask: array of Byte; aMsPresent: Integer);
var
  g, sfb, idx, w, wStart, offStart, bandLen, i, winIdx, base: Integer;
  bt, c: Integer;
  scale: Single;
begin
  wStart := 0;
  for g := 0 to aCh1.Ics.NumGroups - 1 do
  begin
    for sfb := 0 to aCh1.Ics.MaxSFB - 1 do
    begin
      idx := g * aCh1.Ics.MaxSFB + sfb;
      bt := aCh1.BandType[idx];
      if (bt = AAC_BT_INTENSITY) or (bt = AAC_BT_INTENSITY2) then
      begin
        c := -1 + 2 * (bt - 14);
        if aMsPresent <> 0 then
        begin
          if (idx <= High(aMsMask)) and (aMsMask[idx] <> 0) then
            c := c * (1 - 2)
          else
            c := c * 1;
        end;
        scale := c * aCh1.SFScale[idx];
        if aCh1.Ics.WindowSeq = Integer(wsEightShort) then
        begin
          offStart := AACSwbShort(aCh1.Ics.RateIdx, sfb);
          bandLen := AACSwbShort(aCh1.Ics.RateIdx, sfb + 1) - offStart;
        end
        else
        begin
          offStart := AACSwbLong(aCh1.Ics.RateIdx, sfb);
          bandLen := AACSwbLong(aCh1.Ics.RateIdx, sfb + 1) - offStart;
        end;
        for w := 0 to aCh1.Ics.GroupLen[g] - 1 do
        begin
          winIdx := wStart + w;
          base := winIdx * 128 + offStart;
          for i := 0 to bandLen - 1 do
            aCh1.Coeffs[base + i] := aCh0.Coeffs[base + i] * scale;
        end;
      end;
    end;
    Inc(wStart, aCh1.Ics.GroupLen[g]);
  end;
end;

procedure ApplyTns(var aCh: TAACChannelData);
var
  mmm, w, filt, bottom, top, order, orderMax, startPos, endPos, size, stepInc,
    m, i, j, half: Integer;
  lpc, prevLpc: array [0 .. TNS_MAX_ORDER - 1] of Single;
  r, f, b: Single;
begin
  mmm := aCh.Ics.TnsMaxBands;
  if mmm > aCh.Ics.MaxSFB then
    mmm := aCh.Ics.MaxSFB;
  if mmm <= 0 then
    Exit;
  for w := 0 to aCh.Ics.NumWindows - 1 do
  begin
    bottom := aCh.Ics.NumSwb;
    for filt := 0 to aCh.Tns.NFilt[w] - 1 do
    begin
      top := bottom;
      bottom := top - aCh.Tns.Filt[w, filt].Length;
      if bottom < 0 then
        bottom := 0;
      order := aCh.Tns.Filt[w, filt].Order;
      if order = 0 then
        Continue;
      { Convert reflection coefficients to LPC (FFmpeg compute_lpc_coefs
        with normalize=0: r = -coef[i]). }
      for i := 0 to order - 1 do
      begin
        r := -aCh.Tns.Filt[w, filt].Coefs[i];
        half := (i + 1) shr 1;
        for j := 0 to half - 1 do
        begin
          f := prevLpc[j];
          b := prevLpc[i - 1 - j];
          lpc[j] := f + r * b;
          lpc[i - 1 - j] := b + r * f;
        end;
        lpc[i] := r;
        for j := 0 to i do
          prevLpc[j] := lpc[j];
      end;
      if aCh.Ics.WindowSeq = Integer(wsEightShort) then
      begin
        if bottom > mmm then bottom := mmm;
        startPos := AACSwbShort(aCh.Ics.RateIdx, bottom);
        if top > mmm then top := mmm;
        endPos := AACSwbShort(aCh.Ics.RateIdx, top);
      end
      else
      begin
        if bottom > mmm then bottom := mmm;
        startPos := AACSwbLong(aCh.Ics.RateIdx, bottom);
        if top > mmm then top := mmm;
        endPos := AACSwbLong(aCh.Ics.RateIdx, top);
      end;
      size := endPos - startPos;
      if size <= 0 then
        Continue;
      if aCh.Tns.Filt[w, filt].Direction <> 0 then
      begin
        stepInc := -1;
        startPos := endPos - 1;
      end
      else
        stepInc := 1;
      Inc(startPos, w * 128);
      for m := 0 to size - 1 do
      begin
        orderMax := order;
        if m < orderMax then orderMax := m;
        for i := 1 to orderMax do
          aCh.Coeffs[startPos] := aCh.Coeffs[startPos] -
            aCh.Coeffs[startPos - i * stepInc] * lpc[i - 1];
        Inc(startPos, stepInc);
      end;
    end;
  end;
end;

{ ---------------------------------------------------------------- synthesis }

procedure SynthesizeChannel(var aState: TAACChannelState;
  var aCh: TAACChannelData; var aFb: TAACFilterbank; aOut: PSingle);
const
  SHORT_OFFSET = 448;
var
  z: array [0 .. 2047] of Single;
  tmp: array [0 .. 255] of Single;
  y: array [0 .. 2047] of Single;
  ws, curShape, prevShape, n, i, winIdx: Integer;
  w: Single;
  isKbd: Boolean;
begin
  ws := aCh.Ics.WindowSeq;
  curShape := aCh.Ics.WindowShape;
  prevShape := aState.PrevShape;
  if ws = Integer(wsEightShort) then
  begin
    FillChar(z[0], SizeOf(z), 0);
    for i := 0 to 7 do
    begin
      aFb.IMDCTShort(@aCh.Coeffs[i * 128], @tmp[0]);
      for n := 0 to 255 do
      begin
        if n < 128 then
        begin
          if i = 0 then
            isKbd := prevShape <> 0
          else
            isKbd := curShape <> 0;
          if isKbd then
            w := AAC_KBD_SHORT_HALF[n]
          else
            w := AAC_SINE_SHORT_HALF[n];
        end
        else
        begin
          isKbd := curShape <> 0;
          if isKbd then
            w := AAC_KBD_SHORT_HALF[255 - n]
          else
            w := AAC_SINE_SHORT_HALF[255 - n];
        end;
        z[SHORT_OFFSET + i * 128 + n] := z[SHORT_OFFSET + i * 128 + n] + tmp[n] * w;
      end;
    end;
  end
  else
  begin
    aFb.IMDCTLong(@aCh.Coeffs[0], @y[0]);
    for n := 0 to 1023 do
    begin
      { Left half: previous window shape; LONG_STOP uses the short tail. }
      if ws = Integer(wsLongStop) then
      begin
        if n < 448 then
          w := 0
        else if n < 576 then
        begin
          if prevShape <> 0 then
            w := AAC_KBD_SHORT_HALF[n - 448]
          else
            w := AAC_SINE_SHORT_HALF[n - 448];
        end
        else
          w := 1.0;
      end
      else
      begin
        if prevShape <> 0 then
          w := AAC_KBD_LONG_HALF[n]
        else
          w := AAC_SINE_LONG_HALF[n];
      end;
      z[n] := y[n] * w;
    end;
    for n := 1024 to 2047 do
    begin
      { Right half: current window shape; LONG_START uses the short head. }
      if ws = Integer(wsLongStart) then
      begin
        if n < 1472 then
          w := 1.0
        else if n < 1600 then
        begin
          if curShape <> 0 then
            w := AAC_KBD_SHORT_HALF[1599 - n]
          else
            w := AAC_SINE_SHORT_HALF[1599 - n];
        end
        else
          w := 0;
      end
      else
      begin
        if curShape <> 0 then
          w := AAC_KBD_LONG_HALF[2047 - n]
        else
          w := AAC_SINE_LONG_HALF[2047 - n];
      end;
      z[n] := y[n] * w;
    end;
  end;
  for n := 0 to 1023 do
    { AAC reference streams are quantized on a 16-bit-scaled spectrum; the
      library convention is normalized PCM in [-1, 1], so undo the 2^16
      scale here. }
    aOut[n] := (aState.Saved[n] + z[n]) * AAC_PCM_OUT_SCALE;
  for n := 0 to 1023 do
    aState.Saved[n] := z[n + 1024];
  aState.PrevShape := curShape;
  aState.PrevSeq := ws;
end;

{ ---------------------------------------------------------------- frame }

function TAACDecoder.DecodeRawDataBlock(aData: PByte; aSize: Integer;
  aOut: PSingle; aOutFrameCapacity: Integer; out aFramesOut: Integer;
  out aError: string): Boolean;
var
  br: TAACBitReader;
  ch: array [0 .. AAC_MAX_CHANNELS - 1] of TAACChannelData;
  sr, chIdx, elemId, tag, commonWindow, msPresent, i, numBands, g, sfb: Integer;
  nNoise, nInt: Integer;
  msMask: array [0 .. 127] of Byte;
  ch0, ch1: Integer;
  lbr: TAACBitReader;
  pceCount, numFront, numSide, numBack, numLfe, numAssoc, numCc, j: Integer;
  alignFlag, count: Integer;
  outBuf: array [0 .. AAC_MAX_CHANNELS - 1, 0 .. AAC_FRAME_SAMPLES - 1] of Single;
  wsShare: TAACIcsInfo;
begin
  Result := False;
  aFramesOut := 0;
  aError := '';
  if aOutFrameCapacity < AAC_FRAME_SAMPLES then
  begin
    aError := 'output buffer too small';
    Exit;
  end;
  if (aData = nil) or (aSize <= 0) then
  begin
    aError := 'empty raw data block';
    Exit;
  end;
  InitQ43;
  br.Init(aData, aSize);
  FillChar(ch[0], SizeOf(ch[0]), 0);
  FillChar(ch[1], SizeOf(ch[1]), 0);
  FillChar(msMask[0], SizeOf(msMask), 0);
  chIdx := 0;
  ch0 := -1;
  ch1 := -1;

  while True do
  begin
    if br.Overrun then
    begin
      aError := 'bitstream overrun in raw_data_block';
      Exit;
    end;
    elemId := Integer(br.ReadBits(3));
    if elemId = 7 then
      Break; { ID_END }
    case elemId of
      0, 3:
        begin
          { SCE / LFE: a single channel element. }
          if elemId = 3 then
          begin
            aError := 'LFE element is not supported';
            Exit;
          end;
          if chIdx >= FChannels then
          begin
            aError := 'too many channel elements for configured channel count';
            Exit;
          end;
          tag := Integer(br.ReadBits(4));
          if tag <> 0 then
          begin
            { element_instance_tag is informational; accept any value }
          end;
          if not DecodeChannelStream(br, ch[chIdx], FSampleRateIndex, False,
            FState[chIdx], FRandomState, aError) then
            Exit;
          Inc(chIdx);
        end;
      1:
        begin
          { CPE: channel pair element. }
          if chIdx + 1 >= FChannels then
          begin
            aError := 'channel pair exceeds configured channel count';
            Exit;
          end;
          tag := Integer(br.ReadBits(4));
          commonWindow := br.ReadBit;
          msPresent := 0;
          ch0 := chIdx;
          ch1 := chIdx + 1;
          if commonWindow <> 0 then
          begin
            ch[ch0].Ics.PrevSeq := FState[ch0].PrevSeq;
            ch[ch0].Ics.PrevShape := FState[ch0].PrevShape;
            if not DecodeIcsInfo(br, ch[ch0].Ics, FSampleRateIndex, aError) then
              Exit;
            wsShare := ch[ch0].Ics;
            { channel 1 shares the ics info but keeps its own history }
            ch[ch1].Ics := wsShare;
            ch[ch1].Ics.PrevSeq := FState[ch1].PrevSeq;
            ch[ch1].Ics.PrevShape := FState[ch1].PrevShape;
            msPresent := Integer(br.ReadBits(2));
            if msPresent = 3 then
            begin
              aError := 'ms_present=3 is reserved';
              Exit;
            end;
            numBands := ch[ch0].Ics.NumGroups * ch[ch0].Ics.MaxSFB;
            if numBands > 128 then
            begin
              aError := 'mid/side mask exceeds 128 bands';
              Exit;
            end;
            FillChar(msMask[0], SizeOf(msMask), 0);
            if msPresent = 1 then
            begin
              for i := 0 to numBands - 1 do
                msMask[i] := Byte(br.ReadBits(1));
            end
            else if msPresent = 2 then
            begin
              for i := 0 to numBands - 1 do
                msMask[i] := 1;
            end;
            { channel 0 stream with shared ics_info }
            if not DecodeChannelStream(br, ch[ch0], FSampleRateIndex, True,
              FState[ch0], FRandomState, aError) then
              Exit;
            if not DecodeChannelStream(br, ch[ch1], FSampleRateIndex, True,
              FState[ch1], FRandomState, aError) then
              Exit;
            if msPresent <> 0 then
              ApplyMidSideStereo(ch[ch0], ch[ch1], msMask, msPresent);
            ApplyIntensityStereo(ch[ch0], ch[ch1], msMask, msPresent);
          end
          else
          begin
            if not DecodeChannelStream(br, ch[ch0], FSampleRateIndex, False,
              FState[ch0], FRandomState, aError) then
              Exit;
            if not DecodeChannelStream(br, ch[ch1], FSampleRateIndex, False,
              FState[ch1], FRandomState, aError) then
              Exit;
          end;
          Inc(chIdx, 2);
        end;
      2:
        begin
          aError := 'CCE coupling channel element is not supported';
          Exit;
        end;
      4:
        begin
          { DSE: data stream element, skip. }
          tag := Integer(br.ReadBits(4));
          alignFlag := br.ReadBit;
          count := Integer(br.ReadBits(8)) + 1;
          if alignFlag <> 0 then
            br.AlignToByte;
          br.SkipBits(count * 8);
        end;
      5:
        begin
          { PCE: program config element, skip. }
          tag := Integer(br.ReadBits(4));
          br.SkipBits(2 + 4); { object_type, sampling_index }
          numFront := Integer(br.ReadBits(4));
          numSide := Integer(br.ReadBits(4));
          numBack := Integer(br.ReadBits(4));
          numLfe := Integer(br.ReadBits(2));
          numAssoc := Integer(br.ReadBits(3));
          numCc := Integer(br.ReadBits(4));
          for i := 0 to numFront - 1 do
            br.SkipBits(1 + 4);
          for i := 0 to numSide - 1 do
            br.SkipBits(1 + 4);
          for i := 0 to numBack - 1 do
            br.SkipBits(1 + 4);
          for i := 0 to numLfe - 1 do
            br.SkipBits(4);
          for i := 0 to numAssoc - 1 do
            br.SkipBits(4);
          for i := 0 to numCc - 1 do
            br.SkipBits(1 + 4);
          br.AlignToByte;
          count := Integer(br.ReadBits(8));
          br.SkipBits(count * 8);
        end;
      6:
        begin
          { FIL: fill element, skip extension payload. }
          count := Integer(br.ReadBits(4));
          if count = 15 then
            count := count + Integer(br.ReadBits(8)) - 1;
          if count < 0 then
          begin
            aError := 'invalid fill element count';
            Exit;
          end;
          br.SkipBits(count * 8);
        end;
    else
      begin
        aError := Format('unsupported element id %d', [elemId]);
        Exit;
      end;
    end;
  end;

  if br.Overrun then
  begin
    aError := 'bitstream overrun at end of raw_data_block';
    Exit;
  end;
  if chIdx <> FChannels then
  begin
    aError := Format('decoded %d channels, expected %d', [chIdx, FChannels]);
    Exit;
  end;

  if AACDebugTrace then
  begin
    Write('frame ', FFrameCount, ' common=', commonWindow, ' ms=', msPresent);
    for i := 0 to FChannels - 1 do
    begin
      nNoise := 0; nInt := 0;
      for sr := 0 to ch[i].Ics.NumGroups * ch[i].Ics.MaxSFB - 1 do
      begin
        if ch[i].BandType[sr] = 13 then Inc(nNoise)
        else if (ch[i].BandType[sr] = 14) or (ch[i].BandType[sr] = 15) then Inc(nInt);
      end;
      Write(Format(' | ch%d ws=%d shape=%d maxsfb=%d noise=%d int=%d tns=%d pulse=%d',
        [i, ch[i].Ics.WindowSeq, ch[i].Ics.WindowShape, ch[i].Ics.MaxSFB,
         nNoise, nInt, Ord(ch[i].Tns.Present), Ord(ch[i].Pulse.Present)]));
    end;
    WriteLn;
  end;
  for i := 0 to FChannels - 1 do
  begin
    if ch[i].Tns.Present then
      ApplyTns(ch[i]);
    SynthesizeChannel(FState[i], ch[i], FFilterbank, @outBuf[i, 0]);
  end;
  for i := 0 to AAC_FRAME_SAMPLES - 1 do
    for sr := 0 to FChannels - 1 do
      aOut[i * FChannels + sr] := outBuf[sr, i];
  Inc(FFrameCount);
  aFramesOut := AAC_FRAME_SAMPLES;
  Result := True;
end;

function TAACDecoder.DecodeAdtsFrame(aData: PByte; aSize: Integer;
  aOut: PSingle; aOutFrameCapacity: Integer; out aFramesOut: Integer;
  out aError: string): Boolean;
var
  hdr: TAACAdtsHeader;
  payload: PByte;
  payloadBytes: Integer;
begin
  Result := False;
  aFramesOut := 0;
  aError := '';
  InitQ43;
  if not AACParseAdtsHeader(aData, aSize, hdr) then
  begin
    aError := 'invalid ADTS header';
    Exit;
  end;
  if hdr.SampleRateIndex <> FSampleRateIndex then
  begin
    aError := Format('ADTS sample rate index %d differs from decoder %d',
      [hdr.SampleRateIndex, FSampleRateIndex]);
    Exit;
  end;
  if hdr.ChannelConfig <> FChannels then
  begin
    aError := Format('ADTS channel config %d differs from decoder %d',
      [hdr.ChannelConfig, FChannels]);
    Exit;
  end;
  if hdr.FrameLength > aSize then
  begin
    aError := 'truncated ADTS frame';
    Exit;
  end;
  payload := aData + hdr.HeaderBytes;
  payloadBytes := hdr.FrameLength - hdr.HeaderBytes;
  Result := DecodeRawDataBlock(payload, payloadBytes, aOut, aOutFrameCapacity,
    aFramesOut, aError);
end;

initialization
  InitQ43;

end.
