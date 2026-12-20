{ ****************************************************************************** }
{ * Z.MiniAudio.Convert                                                     * }
{ * ------------------------------------------------------------------------ * }
{ * Sample format conversion, channel mapping / mixing and streaming linear   * }
{ * sample-rate conversion, bundled as one data converter (the Pascal          * }
{ * equivalent of miniaudio's ma_data_converter).                             * }
{ *                                                                          * }
{ * Design notes                                                             * }
{ *   1. All intermediate work is done in interleaved f32. This keeps the     * }
{ *      code small and exactly predictable; integer paths only appear at     * }
{ *      the boundaries. miniaudio instead negotiates an s16/f32 "mid"        * }
{ *      format to save a conversion; the audible result is the same.         * }
{ *   2. The resampler is a streaming linear interpolator with one frame of   * }
{ *      history, i.e. miniaudio's default (resample_algorithm_linear,        * }
{ *      lpf_order = 1). It preserves phase across Process() calls.          * }
{ *   3. Process() requires the destination to hold at least                * }
{ *      ceil(srcFrames * rateOut / rateIn) + 2 frames; the device layer      * }
{ *      always satisfies this by sizing its ring buffer accordingly.         * }
{ ****************************************************************************** }

unit GW.MiniAudio.Convert;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{ Typed pointer arithmetic (PSingle[i], PByte + n) is used throughout the
  converter; Z.Define.inc turns it off globally for backwards compatibility. }
{$POINTERMATH ON}

interface

uses
  SysUtils, Math,
  GW.MiniAudio.Types,
  GW.MiniAudio.ChannelConverter,
  GW.MiniAudio.Utils;

{ ---------------------------------------------------------------------- }
{ Public helper signatures                                                }
{ ---------------------------------------------------------------------- }

{ Converts a block of interleaved frames between any two sample formats.
  aFrames is the number of frames (not samples). Dither applies only when the
  destination format is an integer format. }
function ma_convert_pcm_frames_format (aDst: Pointer; aDstFormat: ma_format;
  aSrc: Pointer; aSrcFormat: ma_format; aChannels: ma_uint32; aFrames: ma_uint64;
  aDitherMode: ma_dither_mode = ma_dither_mode_none): ma_result;

{ Reads/writes one 24-bit little endian sample. }
function ma_read_s24 (aSrc: PByte): ma_int32; inline;
procedure ma_write_s24 (aDst: PByte; aValue: ma_int32); inline;

{ Deinterleaves / interleaves helpers used by tests and the engine later. }
procedure ma_deinterleave_f32 (aDst: PSingle; aSrc: PSingle; aChannels, aFrames: ma_uint32);
procedure ma_interleave_f32 (aDst: PSingle; aSrc: PSingle; aChannels, aFrames: ma_uint32);

type
  { ---------------------------------------------------------------------- }
  { TmaDataConverter                                                        }
  { ---------------------------------------------------------------------- }
  TmaDataConverter = class
  private
    FFormatIn, FFormatOut: ma_format;
    FChannelsIn, FChannelsOut: ma_uint32;
    FRateIn, FRateOut: ma_uint32;
    FMixMode: ma_channel_mix_mode;
    FDitherMode: ma_dither_mode;
    FMapIn, FMapOut: array of ma_channel;

    { Channel mixing is delegated to the ma_channel_converter port. It is only
      created when the channel counts differ; a map is only handed over when the
      caller actually supplied one. }
    FChanConv: TmaChannelConverter;
    FHasMapIn, FHasMapOut: Boolean;

    { Resampler state. }
    FNeedsResample: Boolean;
    FStep: Double;                 { rateIn / rateOut }
    FPos: Double;                  { 0 <= FPos < 1, position inside history }
    FLastFrame: array of Single;   { previous input frame in output channel count }
    FHaveLast: Boolean;

    { Scratch buffers, grown on demand. }
    FScratchIn: array of Single;   { format converted input }
    FScratchCh: array of Single;   { channel converted }
    FScratchWork: array of Single; { history + channel converted }
    FScratchOut: array of Single;  { resampled }
    FDither: ma_dither;

    procedure BuildChannelConverter;
    procedure ConvertToF32 (aDst: PSingle; aSrc: Pointer; aFrames: ma_uint64);
    procedure ConvertFromF32 (aDst: Pointer; aSrc: PSingle; aFrames: ma_uint64);
    procedure ApplyChannels (aDst: PSingle; aSrc: PSingle; aFrames: ma_uint64);
    function ResampleFrames (aDst: PSingle; aSrc: PSingle; aFrames: ma_uint64;
      aMaxOutFrames: ma_uint64; out aConsumed: ma_uint64): ma_uint64;
    procedure GrowScratch (aFrames: ma_uint64);
  public
    constructor Create (aFormatIn, aFormatOut: ma_format;
      aChannelsIn, aChannelsOut: ma_uint32;
      aRateIn, aRateOut: ma_uint32;
      aMixMode: ma_channel_mix_mode = ma_channel_mix_mode_simple;
      aDitherMode: ma_dither_mode = ma_dither_mode_none);
    constructor CreateFromConfig (const aConfig: ma_data_converter_config);
    destructor Destroy; override;

    { Converts up to aSrcFrames input frames, producing at most
      aDstCapacityFrames output frames. aFramesConsumed tells the caller how
      many input frames were really used so the rest can be re-submitted. }
    function Process (const aSrc: Pointer; aSrcFrames: ma_uint64;
      aDst: Pointer; aDstCapacityFrames: ma_uint64;
      out aFramesConsumed, aFramesProduced: ma_uint64): ma_result;

    { Number of output frames Process() can return for a given input count. }
    function GetOutputFrameCount (aSrcFrames: ma_uint64): ma_uint64;

    { Frames of latency introduced by the resampler (0 or 1). }
    function GetInputLatencyInFrames: ma_uint64;
    procedure Reset;

    property FormatIn: ma_format read FFormatIn;
    property FormatOut: ma_format read FFormatOut;
    property ChannelsIn: ma_uint32 read FChannelsIn;
    property ChannelsOut: ma_uint32 read FChannelsOut;
    property SampleRateIn: ma_uint32 read FRateIn;
    property SampleRateOut: ma_uint32 read FRateOut;
    property NeedsResample: Boolean read FNeedsResample;
  end;

implementation

{ ---------------------------------------------------------------------- }
{ 24-bit helpers                                                          }
{ ---------------------------------------------------------------------- }

function ma_read_s24 (aSrc: PByte): ma_int32;
var
  v: ma_uint32;
begin
  v := ma_uint32(aSrc[0]) or (ma_uint32(aSrc[1]) shl 8) or (ma_uint32(aSrc[2]) shl 16);
  { Sign extend bit 23. }
  if (v and $00800000) <> 0 then
    v := v or $FF000000;
  Result := ma_int32(v);
end;

procedure ma_write_s24 (aDst: PByte; aValue: ma_int32);
begin
  aDst[0] := ma_uint8(aValue and $FF);
  aDst[1] := ma_uint8((aValue shr 8) and $FF);
  aDst[2] := ma_uint8((aValue shr 16) and $FF);
end;

procedure ma_deinterleave_f32 (aDst: PSingle; aSrc: PSingle; aChannels, aFrames: ma_uint32);
var
  i, c: ma_uint32;
begin
  for c := 0 to aChannels - 1 do
    for i := 0 to aFrames - 1 do
      aDst[c * aFrames + i] := aSrc[i * aChannels + c];
end;

procedure ma_interleave_f32 (aDst: PSingle; aSrc: PSingle; aChannels, aFrames: ma_uint32);
var
  i, c: ma_uint32;
begin
  for c := 0 to aChannels - 1 do
    for i := 0 to aFrames - 1 do
      aDst[i * aChannels + c] := aSrc[c * aFrames + i];
end;

{ ---------------------------------------------------------------------- }
{ Format conversion                                                       }
{ ---------------------------------------------------------------------- }

type
  TFormatToF32 = procedure (aDst: PSingle; aSrc: Pointer; aCount: ma_uint64);
  TFormatFromF32 = procedure (aDst: Pointer; aSrc: PSingle; aCount: ma_uint64; aDither: Boolean);

procedure Fmt_U8_To_F32 (aDst: PSingle; aSrc: Pointer; aCount: ma_uint64);
var
  i: ma_uint64;
  p: PByte;
begin
  p := PByte(aSrc);
  for i := 0 to aCount - 1 do
  begin
    aDst[i] := (p[i] - 128) / 128;
  end;
end;

procedure Fmt_S16_To_F32 (aDst: PSingle; aSrc: Pointer; aCount: ma_uint64);
var
  i: ma_uint64;
  p: PSmallInt;
begin
  p := PSmallInt(aSrc);
  for i := 0 to aCount - 1 do
    aDst[i] := p[i] / 32768.0;
end;

procedure Fmt_S24_To_F32 (aDst: PSingle; aSrc: Pointer; aCount: ma_uint64);
var
  i: ma_uint64;
  p: PByte;
begin
  p := PByte(aSrc);
  for i := 0 to aCount - 1 do
    aDst[i] := ma_read_s24(p + i * 3) / 8388608.0;
end;

procedure Fmt_S32_To_F32 (aDst: PSingle; aSrc: Pointer; aCount: ma_uint64);
var
  i: ma_uint64;
  p: PInteger;
begin
  p := PInteger(aSrc);
  for i := 0 to aCount - 1 do
    aDst[i] := p[i] / 2147483648.0;
end;

procedure Fmt_F32_Copy (aDst: PSingle; aSrc: Pointer; aCount: ma_uint64);
begin
  if aCount > 0 then
    Move(aSrc^, aDst^, aCount * SizeOf(Single));
end;

procedure Fmt_F32_To_U8 (aDst: Pointer; aSrc: PSingle; aCount: ma_uint64; aDither: Boolean);
var
  i: ma_uint64;
  p: PByte;
begin
  p := PByte(aDst);
  for i := 0 to aCount - 1 do
    p[i] := ma_round_f32_to_u8(aSrc[i]);
end;

procedure Fmt_F32_To_S16_NoDither (aDst: Pointer; aSrc: PSingle; aCount: ma_uint64; aDither: Boolean);
var
  i: ma_uint64;
  p: PSmallInt;
begin
  p := PSmallInt(aDst);
  for i := 0 to aCount - 1 do
    p[i] := ma_round_f32_to_s16(aSrc[i]);
end;

procedure Fmt_F32_To_S24_NoDither (aDst: Pointer; aSrc: PSingle; aCount: ma_uint64; aDither: Boolean);
var
  i: ma_uint64;
  p: PByte;
  v: Single;
  s: ma_int32;
begin
  p := PByte(aDst);
  for i := 0 to aCount - 1 do
  begin
    v := aSrc[i];
    if v <= -1.0 then
      s := -8388608
    else if v >= 1.0 then
      s := 8388607
    else
      s := ma_int32(Round(v * 8388607.0));
    ma_write_s24(p + i * 3, s);
  end;
end;

procedure Fmt_F32_To_S32_NoDither (aDst: Pointer; aSrc: PSingle; aCount: ma_uint64; aDither: Boolean);
var
  i: ma_uint64;
  p: PInteger;
begin
  p := PInteger(aDst);
  for i := 0 to aCount - 1 do
    p[i] := ma_round_f32_to_s32(aSrc[i]);
end;

procedure Fmt_F32_CopyOut (aDst: Pointer; aSrc: PSingle; aCount: ma_uint64; aDither: Boolean);
begin
  Fmt_F32_Copy(PSingle(aDst), aSrc, aCount);
end;

const
  FORMAT_TO_F32: array [ma_format_u8 .. ma_format_f32] of TFormatToF32 =
    (Fmt_U8_To_F32, Fmt_S16_To_F32, Fmt_S24_To_F32, Fmt_S32_To_F32, Fmt_F32_Copy);

  FORMAT_FROM_F32: array [ma_format_u8 .. ma_format_f32] of TFormatFromF32 =
    (Fmt_F32_To_U8, Fmt_F32_To_S16_NoDither, Fmt_F32_To_S24_NoDither,
     Fmt_F32_To_S32_NoDither, Fmt_F32_CopyOut);

function ma_convert_pcm_frames_format (aDst: Pointer; aDstFormat: ma_format;
  aSrc: Pointer; aSrcFormat: ma_format; aChannels: ma_uint32; aFrames: ma_uint64;
  aDitherMode: ma_dither_mode): ma_result;
var
  sampleCount: ma_uint64;
  tmp: array of Single;
begin
  if (aDst = nil) or (aSrc = nil) or (aChannels = 0) then
    Exit(MA_INVALID_ARGS);
  if (aSrcFormat < ma_format_u8) or (aSrcFormat > ma_format_f32) or
     (aDstFormat < ma_format_u8) or (aDstFormat > ma_format_f32) then
    Exit(MA_INVALID_ARGS);
  sampleCount := aFrames * aChannels;
  if sampleCount = 0 then
    Exit(MA_SUCCESS);

  if aSrcFormat = aDstFormat then
  begin
    Move(aSrc^, aDst^, sampleCount * ma_get_bytes_per_sample(aDstFormat));
    Exit(MA_SUCCESS);
  end;

  SetLength(tmp, sampleCount);
  FORMAT_TO_F32[aSrcFormat](@tmp[0], aSrc, sampleCount);
  FORMAT_FROM_F32[aDstFormat](aDst, @tmp[0], sampleCount, aDitherMode <> ma_dither_mode_none);
  Result := MA_SUCCESS;
end;

{ ---------------------------------------------------------------------- }
{ TmaDataConverter                                                        }
{ ---------------------------------------------------------------------- }

constructor TmaDataConverter.Create (aFormatIn, aFormatOut: ma_format;
  aChannelsIn, aChannelsOut: ma_uint32; aRateIn, aRateOut: ma_uint32;
  aMixMode: ma_channel_mix_mode; aDitherMode: ma_dither_mode);
begin
  inherited Create;
  FFormatIn := aFormatIn;
  FFormatOut := aFormatOut;
  FChannelsIn := aChannelsIn;
  FChannelsOut := aChannelsOut;
  FRateIn := aRateIn;
  FRateOut := aRateOut;
  FMixMode := aMixMode;
  FDitherMode := aDitherMode;
  FPos := 0;
  FHaveLast := False;
  FNeedsResample := (FRateIn <> FRateOut) and (FRateIn > 0) and (FRateOut > 0);
  if FNeedsResample then
    FStep := FRateIn / FRateOut
  else
    FStep := 1.0;
  SetLength(FLastFrame, FChannelsOut);
  SetLength(FMapIn, FChannelsIn);
  SetLength(FMapOut, FChannelsOut);
  FillChar(FMapIn[0], FChannelsIn * SizeOf(ma_channel), 0);
  FillChar(FMapOut[0], FChannelsOut * SizeOf(ma_channel), 0);
  FHasMapIn := False;
  FHasMapOut := False;
  FDither.Init(FDitherMode);
  BuildChannelConverter;
end;

constructor TmaDataConverter.CreateFromConfig (const aConfig: ma_data_converter_config);
var
  i: ma_uint32;
begin
  Create(aConfig.FormatIn, aConfig.FormatOut, aConfig.ChannelsIn, aConfig.ChannelsOut,
    aConfig.SampleRateIn, aConfig.SampleRateOut, aConfig.ChannelMixMode, aConfig.DitherMode);
  for i := 0 to FChannelsIn - 1 do
    FMapIn[i] := aConfig.ChannelMapIn[i];
  for i := 0 to FChannelsOut - 1 do
    FMapOut[i] := aConfig.ChannelMapOut[i];
  FHasMapIn := False;
  for i := 0 to FChannelsIn - 1 do
    if FMapIn[i] <> ma_channel_none then
      FHasMapIn := True;
  FHasMapOut := False;
  for i := 0 to FChannelsOut - 1 do
    if FMapOut[i] <> ma_channel_none then
      FHasMapOut := True;
  BuildChannelConverter;
end;

destructor TmaDataConverter.Destroy;
begin
  FreeAndNil(FChanConv);
  inherited Destroy;
end;

{ Builds the upstream channel converter when the channel counts differ. The old
  hand rolled matrix (1:1 by position, uniform fold down) is gone: the ported
  ma_channel_converter uses the real rectangular weights, the standard channel
  maps and the mono expansion rules, which is what miniaudio itself applies. }
procedure TmaDataConverter.BuildChannelConverter;
var
  cfg: ma_channel_converter_config;
  mapIn, mapOut: array of ma_channel;
  i: ma_uint32;
begin
  FreeAndNil(FChanConv);
  if FChannelsIn = FChannelsOut then
    Exit;

  cfg := ma_channel_converter_config_init(ma_format_f32, FChannelsIn, nil,
    FChannelsOut, nil, FMixMode);
  if FHasMapIn and (FChannelsIn > 0) then
  begin
    SetLength(mapIn, FChannelsIn);
    for i := 0 to FChannelsIn - 1 do
      mapIn[i] := FMapIn[i];
    cfg.ChannelMapIn := @mapIn[0];
  end;
  if FHasMapOut and (FChannelsOut > 0) then
  begin
    SetLength(mapOut, FChannelsOut);
    for i := 0 to FChannelsOut - 1 do
      mapOut[i] := FMapOut[i];
    cfg.ChannelMapOut := @mapOut[0];
  end;
  FChanConv := TmaChannelConverter.Create(cfg);
end;
procedure TmaDataConverter.GrowScratch (aFrames: ma_uint64);
var
  needIn, needCh, needWork, needOut: NativeInt;
  outFrames: ma_uint64;
begin
  needIn := NativeInt(aFrames * FChannelsIn) + 8;
  if Length(FScratchIn) < needIn then
    SetLength(FScratchIn, needIn);
  needCh := NativeInt(aFrames * FChannelsOut) + 8;
  if Length(FScratchCh) < needCh then
    SetLength(FScratchCh, needCh);
  needWork := NativeInt((aFrames + 1) * FChannelsOut) + 8;
  if Length(FScratchWork) < needWork then
    SetLength(FScratchWork, needWork);
  outFrames := GetOutputFrameCount(aFrames);
  needOut := NativeInt(outFrames * FChannelsOut) + 16;
  if Length(FScratchOut) < needOut then
    SetLength(FScratchOut, needOut);
end;

procedure TmaDataConverter.ConvertToF32 (aDst: PSingle; aSrc: Pointer; aFrames: ma_uint64);
begin
  FORMAT_TO_F32[FFormatIn](aDst, aSrc, aFrames * FChannelsIn);
end;

procedure TmaDataConverter.ConvertFromF32 (aDst: Pointer; aSrc: PSingle; aFrames: ma_uint64);
var
  sampleCount: ma_uint64;
  i: ma_uint64;
  lsb: Single;
begin
  sampleCount := aFrames * FChannelsOut;

  { TPDF dither: add +-1/2 LSB rectangular noise before truncation. The noise
    is scaled to the destination's quantisation step, not to full scale. }
  if (FDitherMode <> ma_dither_mode_none) and (FFormatOut >= ma_format_u8) and (FFormatOut <= ma_format_s32) then
  begin
    case FFormatOut of
      ma_format_u8:  lsb := 1.0 / 128.0;
      ma_format_s16: lsb := 1.0 / 32768.0;
      ma_format_s24: lsb := 1.0 / 8388608.0;
    else
      lsb := 1.0 / 2147483648.0;
    end;
    for i := 0 to sampleCount - 1 do
      aSrc[i] := aSrc[i] + FDither.Next * (lsb * 0.5);
  end;

  FORMAT_FROM_F32[FFormatOut](aDst, aSrc, sampleCount, FDitherMode <> ma_dither_mode_none);
end;

procedure TmaDataConverter.ApplyChannels (aDst: PSingle; aSrc: PSingle; aFrames: ma_uint64);
begin
  if FChannelsIn = FChannelsOut then
  begin
    Move(aSrc^, aDst^, aFrames * FChannelsOut * SizeOf(Single));
    Exit;
  end;
  if aFrames = 0 then
    Exit;

  { The ported converter already did the path selection (passthrough / mono out /
    mono in / shuffle / weights) in its constructor, so this is just the call. }
  if FChanConv = nil then
    FillChar(aDst^, aFrames * FChannelsOut * SizeOf(Single), 0)
  else
    FChanConv.ProcessPcmFrames(aDst, aSrc, aFrames);
end;

function TmaDataConverter.ResampleFrames (aDst: PSingle; aSrc: PSingle; aFrames: ma_uint64;
  aMaxOutFrames: ma_uint64; out aConsumed: ma_uint64): ma_uint64;
var
  workLen: ma_uint64;
  outCount: ma_uint64;
  i0, c: ma_uint64;
  frac: Double;
  p: Double;
  dstSample: PSingle;
  base0, base1: PSingle;
begin
  { Working buffer = previous frame + current frames. }
  workLen := aFrames + 1;
  if FHaveLast then
    Move(FLastFrame[0], FScratchWork[0], FChannelsOut * SizeOf(Single))
  else
    FillChar(FScratchWork[0], FChannelsOut * SizeOf(Single), 0);
  Move(aSrc^, FScratchWork[FChannelsOut], aFrames * FChannelsOut * SizeOf(Single));

  outCount := 0;
  { Without history the first real input frame is at index 1; the virtual
    frame 0 only exists so that interpolation has a valid left neighbour. }
  if FHaveLast then
    p := FPos
  else
    p := 1.0;

  while (outCount < aMaxOutFrames) and ((p + 1.0) < workLen) do
  begin
    i0 := Trunc(p);
    frac := p - i0;
    base0 := @FScratchWork[i0 * FChannelsOut];
    base1 := @FScratchWork[(i0 + 1) * FChannelsOut];
    dstSample := @aDst[outCount * FChannelsOut];
    for c := 0 to FChannelsOut - 1 do
      dstSample[c] := base0[c] * (1.0 - frac) + base1[c] * frac;
    Inc(outCount);
    p := p + FStep;
  end;

  { Number of real input frames that the interpolator has passed. }
  if p >= workLen - 1.0 then
    aConsumed := aFrames
  else
    aConsumed := ma_uint64(Trunc(p));
  if aConsumed > aFrames then
    aConsumed := aFrames;

  { The new history is the last consumed frame. }
  if aConsumed > 0 then
  begin
    Move(FScratchWork[aConsumed * FChannelsOut], FLastFrame[0], FChannelsOut * SizeOf(Single));
    FHaveLast := True;
  end;
  FPos := p - aConsumed;
  if FPos < 0 then
    FPos := 0;
  Result := outCount;
end;

function TmaDataConverter.GetOutputFrameCount (aSrcFrames: ma_uint64): ma_uint64;
begin
  if not FNeedsResample then
    Result := aSrcFrames
  else
    Result := ma_uint64(Ceil(aSrcFrames * (FRateOut / FRateIn))) + 1;
end;

function TmaDataConverter.GetInputLatencyInFrames: ma_uint64;
begin
  if FNeedsResample then
    Result := 1
  else
    Result := 0;
end;

procedure TmaDataConverter.Reset;
begin
  FPos := 0;
  FHaveLast := False;
  if Length(FLastFrame) > 0 then
    FillChar(FLastFrame[0], Length(FLastFrame) * SizeOf(Single), 0);
end;

function TmaDataConverter.Process (const aSrc: Pointer; aSrcFrames: ma_uint64;
  aDst: Pointer; aDstCapacityFrames: ma_uint64;
  out aFramesConsumed, aFramesProduced: ma_uint64): ma_result;
var
  produced, consumed: ma_uint64;
  srcF32, chF32, resF32: PSingle;
begin
  aFramesConsumed := 0;
  aFramesProduced := 0;
  if (aSrc = nil) or (aDst = nil) then
    Exit(MA_INVALID_ARGS);
  if FChannelsIn = 0 then
    Exit(MA_INVALID_ARGS);
  if (aSrcFrames = 0) or (aDstCapacityFrames = 0) then
    Exit(MA_SUCCESS);

  GrowScratch(aSrcFrames);

  ConvertToF32(@FScratchIn[0], aSrc, aSrcFrames);
  srcF32 := @FScratchIn[0];

  if (FChannelsIn = FChannelsOut) then
    chF32 := srcF32
  else
  begin
    ApplyChannels(@FScratchCh[0], srcF32, aSrcFrames);
    chF32 := @FScratchCh[0];
  end;

  if FNeedsResample then
  begin
    produced := ResampleFrames(@FScratchOut[0], chF32, aSrcFrames, aDstCapacityFrames, consumed);
    resF32 := @FScratchOut[0];
  end
  else
  begin
    produced := aSrcFrames;
    if produced > aDstCapacityFrames then
      produced := aDstCapacityFrames;
    consumed := produced;
    { Channel conversion may have written the full block; only the produced
      prefix is emitted. }
    resF32 := chF32;
  end;

  if produced > 0 then
    ConvertFromF32(aDst, resF32, produced);

  aFramesConsumed := consumed;
  aFramesProduced := produced;
  Result := MA_SUCCESS;
end;

end.
