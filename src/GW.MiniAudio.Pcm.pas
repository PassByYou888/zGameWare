{ ****************************************************************************** }
{ * Z.MiniAudio.Pcm                                                         * }
{ * ------------------------------------------------------------------------ * }
{ * The procedural PCM helpers of miniaudio.h that a port written with       * }
{ * classes does not get for free. These are thin, faithful wrappers:        * }
{ *   ma_copy_pcm_frames / ma_silence_pcm_frames / ma_offset_(const_)ptr      * }
{ *   ma_clip_pcm_frames (per sample clamp, a plain copy for legal input)     * }
{ *   ma_apply_volume_factor_pcm_frames and its copying twin                 * }
{ *   ma_copy_and_apply_volume_factor_per_channel_f32                        * }
{ *   ma_mix_pcm_frames_f32 (accumulate with saturation) and ma_blend_f32     * }
{ *   ma_interleave_pcm_frames / ma_deinterleave_pcm_frames                  * }
{ *   ma_version_string / ma_log_level_to_string                             * }
{ *                                                                          * }
{ * Integer volume uses upstream's 8.8 fixed point factor and a shift, so    * }
{ * the results match the C code sample for sample; the f32 path multiplies. * }
{ ****************************************************************************** }

unit GW.MiniAudio.Pcm;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils;

const
  { Same string ma_version_string() reports for the upstream header. }
  MA_MINIAUDIO_VERSION_STRING = '0.11.26';

{ ---------------------------------------------------------------------- }
{ Strings                                                                  }
{ ---------------------------------------------------------------------- }
function ma_version_string: PAnsiChar;
{ 0 quiet, 1 error, 2 warning, 3 info, 4 debug, as in ma_log_level. }
function ma_log_level_to_string (aLogLevel: ma_uint32): PAnsiChar;

{ ---------------------------------------------------------------------- }
{ Block helpers                                                            }
{ ---------------------------------------------------------------------- }
procedure ma_copy_pcm_frames (aDst, aSrc: Pointer; aFrameCount: ma_uint64;
  aFormat: ma_format; aChannels: ma_uint32);
{ u8 silence is 128, everything else is zero bytes, exactly like upstream. }
procedure ma_silence_pcm_frames (aDst: Pointer; aFrameCount: ma_uint64;
  aFormat: ma_format; aChannels: ma_uint32);
function ma_offset_pcm_frames_ptr (aBuf: Pointer; aOffset: ma_uint64;
  aFormat: ma_format; aChannels: ma_uint32): Pointer;
function ma_offset_pcm_frames_const_ptr (aBuf: Pointer; aOffset: ma_uint64;
  aFormat: ma_format; aChannels: ma_uint32): Pointer;

{ ---------------------------------------------------------------------- }
{ Volume                                                                   * }
{ ---------------------------------------------------------------------- }
procedure ma_clip_pcm_frames (aDst, aSrc: Pointer; aFrameCount: ma_uint64;
  aFormat: ma_format; aChannels: ma_uint32);
procedure ma_apply_volume_factor_pcm_frames (aFrames: Pointer;
  aFrameCount: ma_uint64; aFormat: ma_format; aChannels: ma_uint32;
  aFactor: Single);
procedure ma_copy_and_apply_volume_factor_pcm_frames (aDst, aSrc: Pointer;
  aFrameCount: ma_uint64; aFormat: ma_format; aChannels: ma_uint32;
  aFactor: Single);
procedure ma_copy_and_apply_volume_factor_per_channel_f32 (aDst, aSrc: PSingle;
  aFrameCount: ma_uint64; aChannels: ma_uint32; aChannelGains: PSingle);
{ Accumulates aSrc into aDst with aVolume, saturating at -1 and +1. }
function ma_mix_pcm_frames_f32 (aDst, aSrc: PSingle; aFrameCount: ma_uint64;
  aChannels: ma_uint32; aVolume: Single): ma_result;
function ma_blend_f32 (a, b, aFactor: Single): Single;

{ ---------------------------------------------------------------------- }
{ Interleaving                                                             * }
{ ---------------------------------------------------------------------- }
{ aPlanes holds aChannels buffers of aFrameCount frames each. }
procedure ma_interleave_pcm_frames (aFormat: ma_format; aChannels: ma_uint32;
  aFrameCount: ma_uint64; aPlanes: Pointer; aDst: Pointer);
procedure ma_deinterleave_pcm_frames (aFormat: ma_format; aChannels: ma_uint32;
  aFrameCount: ma_uint64; aSrc: Pointer; aPlanes: Pointer);

implementation

function ma_version_string: PAnsiChar;
begin
  Result := MA_MINIAUDIO_VERSION_STRING;
end;

function ma_log_level_to_string (aLogLevel: ma_uint32): PAnsiChar;
begin
  case aLogLevel of
    0: Result := 'quiet';
    1: Result := 'error';
    2: Result := 'warning';
    3: Result := 'info';
    4: Result := 'debug';
  else
    Result := '';
  end;
end;

procedure ma_copy_pcm_frames (aDst, aSrc: Pointer; aFrameCount: ma_uint64;
  aFormat: ma_format; aChannels: ma_uint32);
var
  bytes: ma_uint64;
begin
  if (aDst = nil) or (aSrc = nil) or (aDst = aSrc) then
    Exit;
  bytes := aFrameCount * ma_get_bytes_per_frame(aFormat, aChannels);
  if bytes > 0 then
    Move(aSrc^, aDst^, NativeUInt(bytes));
end;

procedure ma_silence_pcm_frames (aDst: Pointer; aFrameCount: ma_uint64;
  aFormat: ma_format; aChannels: ma_uint32);
var
  sampleCount: ma_uint64;
  p: PByte;
  i: ma_uint64;
begin
  if aDst = nil then
    Exit;

  if aFormat = ma_format_u8 then
  begin
    { u8 silence is the midpoint, not zero. }
    sampleCount := aFrameCount * aChannels;
    p := PByte(aDst);
    for i := 0 to sampleCount - 1 do
      p[i] := 128;
  end
  else
  begin
    sampleCount := aFrameCount * ma_get_bytes_per_frame(aFormat, aChannels);
    if sampleCount > 0 then
      FillChar(aDst^, NativeUInt(sampleCount), 0);
  end;
end;

function ma_offset_pcm_frames_ptr (aBuf: Pointer; aOffset: ma_uint64;
  aFormat: ma_format; aChannels: ma_uint32): Pointer;
begin
  if aBuf = nil then
    Exit(nil);
  Result := Pointer(PByte(aBuf) +
    NativeUInt(aOffset * ma_get_bytes_per_frame(aFormat, aChannels)));
end;

function ma_offset_pcm_frames_const_ptr (aBuf: Pointer; aOffset: ma_uint64;
  aFormat: ma_format; aChannels: ma_uint32): Pointer;
begin
  Result := ma_offset_pcm_frames_ptr(aBuf, aOffset, aFormat, aChannels);
end;

{ Converts a float volume to the 8.8 fixed point factor upstream uses. }
function Fixed16 (aVolume: Single): ma_int32;
var
  v: Double;
begin
  v := aVolume * 256.0;
  if v >= 32767.0 then
    v := 32767.0
  else if v <= -32768.0 then
    v := -32768.0;
  Result := Round(v);
end;

{ Arithmetic right shift, which is what C's >> does on signed values; Delphi's
  shr is always logical, so negatives would turn into huge positive numbers. }
function Sar64 (aValue: ma_int64; aBits: Integer): ma_int64; inline;
begin
  if aValue >= 0 then
    Result := aValue shr aBits
  else
    Result := not ((not aValue) shr aBits);
end;
function ClipI64 (aValue, aMin, aMax: ma_int64): ma_int64; inline;
begin
  if aValue < aMin then
    Result := aMin
  else if aValue > aMax then
    Result := aMax
  else
    Result := aValue;
end;

function ClipF32 (aValue: Single): Single; inline;
begin
  if aValue < -1.0 then
    Result := -1.0
  else if aValue > 1.0 then
    Result := 1.0
  else
    Result := aValue;
end;

procedure ClipInto (aDst, aSrc: Pointer; aSampleCount: ma_uint64;
  aFormat: ma_format);
var
  i: ma_uint64;
  srcS16: PSmallInt;
  srcS32: PInteger;
  srcS64: PInt64;
  srcF32: PSingle;
  dstS16: PSmallInt;
  dstS32: PInteger;
  dstF32: PSingle;
  dstB: PByte;
  s: ma_int64;
begin
  case aFormat of
    ma_format_u8:
    begin
      { Source for u8 clipping is an int16 domain. }
      srcS16 := PSmallInt(aSrc);
      dstB := PByte(aDst);
      for i := 0 to aSampleCount - 1 do
        dstB[i] := ma_uint8(ClipI64(srcS16[i], 0, 255));
    end;
    ma_format_s16:
    begin
      srcS32 := PInteger(aSrc);
      dstS16 := PSmallInt(aDst);
      for i := 0 to aSampleCount - 1 do
        dstS16[i] := ma_int16(ClipI64(srcS32[i], -32768, 32767));
    end;
    ma_format_s24:
    begin
      srcS64 := PInt64(aSrc);
      dstB := PByte(aDst);
      for i := 0 to aSampleCount - 1 do
      begin
        s := ClipI64(srcS64[i], -8388608, 8388607);
        dstB[i * 3 + 0] := ma_uint8(s and $FF);
        dstB[i * 3 + 1] := ma_uint8((s shr 8) and $FF);
        dstB[i * 3 + 2] := ma_uint8((s shr 16) and $FF);
      end;
    end;
    ma_format_s32:
    begin
      srcS64 := PInt64(aSrc);
      dstS32 := PInteger(aDst);
      for i := 0 to aSampleCount - 1 do
        dstS32[i] := ma_int32(ClipI64(srcS64[i], Low(ma_int32), High(ma_int32)));
    end;
    ma_format_f32:
    begin
      srcF32 := PSingle(aSrc);
      dstF32 := PSingle(aDst);
      for i := 0 to aSampleCount - 1 do
        dstF32[i] := ClipF32(srcF32[i]);
    end;
  else
    ;
  end;
end;

procedure ma_clip_pcm_frames (aDst, aSrc: Pointer; aFrameCount: ma_uint64;
  aFormat: ma_format; aChannels: ma_uint32);
begin
  if (aDst = nil) or (aSrc = nil) then
    Exit;
  ClipInto(aDst, aSrc, aFrameCount * aChannels, aFormat);
end;

procedure ApplyVolume (aDst, aSrc: Pointer; aSampleCount: ma_uint64;
  aFormat: ma_format; aFactor: Single);
var
  i: ma_uint64;
  volumeFixed: ma_int32;
  srcB, dstB: PByte;
  srcS16, dstS16: PSmallInt;
  srcS32, dstS32: PInteger;
  srcF32, dstF32: PSingle;
  s24: ma_int32;
  s: ma_int64;
begin
  if aFactor = 1.0 then
  begin
    if aDst <> aSrc then
      Move(aSrc^, aDst^, NativeUInt(aSampleCount *
        ma_get_bytes_per_sample(aFormat)));
    Exit;
  end;

  volumeFixed := Fixed16(aFactor);

  case aFormat of
    ma_format_u8:
    begin
      srcB := PByte(aSrc);
      dstB := PByte(aDst);
      for i := 0 to aSampleCount - 1 do
        dstB[i] := ma_uint8(128 + ClipI64(Sar64((ma_int32(srcB[i]) - 128) * volumeFixed, 8),
          -128, 127));
    end;
    ma_format_s16:
    begin
      srcS16 := PSmallInt(aSrc);
      dstS16 := PSmallInt(aDst);
      for i := 0 to aSampleCount - 1 do
        dstS16[i] := ma_int16(ClipI64(Sar64(ma_int64(srcS16[i]) * volumeFixed, 8),
          -32768, 32767));
    end;
    ma_format_s24:
    begin
      srcB := PByte(aSrc);
      dstB := PByte(aDst);
      for i := 0 to aSampleCount - 1 do
      begin
        s24 := ma_int32(srcB[i * 3 + 0]) or (ma_int32(srcB[i * 3 + 1]) shl 8) or
          (ma_int32(srcB[i * 3 + 2]) shl 16);
        if (s24 and $800000) <> 0 then
          s24 := s24 or ma_int32($FF000000);
        s := ClipI64(Sar64(ma_int64(s24) * volumeFixed, 8), -8388608, 8388607);
        dstB[i * 3 + 0] := ma_uint8(s and $FF);
        dstB[i * 3 + 1] := ma_uint8((s shr 8) and $FF);
        dstB[i * 3 + 2] := ma_uint8((s shr 16) and $FF);
      end;
    end;
    ma_format_s32:
    begin
      srcS32 := PInteger(aSrc);
      dstS32 := PInteger(aDst);
      for i := 0 to aSampleCount - 1 do
        dstS32[i] := ma_int32(ClipI64(Sar64(ma_int64(srcS32[i]) * volumeFixed, 8),
          Low(ma_int32), High(ma_int32)));
    end;
    ma_format_f32:
    begin
      srcF32 := PSingle(aSrc);
      dstF32 := PSingle(aDst);
      for i := 0 to aSampleCount - 1 do
        dstF32[i] := srcF32[i] * aFactor;
    end;
  else
    ;
  end;
end;

procedure ma_apply_volume_factor_pcm_frames (aFrames: Pointer;
  aFrameCount: ma_uint64; aFormat: ma_format; aChannels: ma_uint32;
  aFactor: Single);
begin
  if aFrames = nil then
    Exit;
  ApplyVolume(aFrames, aFrames, aFrameCount * aChannels, aFormat, aFactor);
end;

procedure ma_copy_and_apply_volume_factor_pcm_frames (aDst, aSrc: Pointer;
  aFrameCount: ma_uint64; aFormat: ma_format; aChannels: ma_uint32;
  aFactor: Single);
begin
  if (aDst = nil) or (aSrc = nil) then
    Exit;
  ApplyVolume(aDst, aSrc, aFrameCount * aChannels, aFormat, aFactor);
end;

procedure ma_copy_and_apply_volume_factor_per_channel_f32 (aDst, aSrc: PSingle;
  aFrameCount: ma_uint64; aChannels: ma_uint32; aChannelGains: PSingle);
var
  iFrame: ma_uint64;
  iChannel: ma_uint32;
begin
  if (aDst = nil) or (aSrc = nil) or (aChannelGains = nil) or (aChannels = 0) then
    Exit;
  for iFrame := 0 to aFrameCount - 1 do
    for iChannel := 0 to aChannels - 1 do
      aDst[iFrame * aChannels + iChannel] :=
        aSrc[iFrame * aChannels + iChannel] * aChannelGains[iChannel];
end;

function ma_mix_pcm_frames_f32 (aDst, aSrc: PSingle; aFrameCount: ma_uint64;
  aChannels: ma_uint32; aVolume: Single): ma_result;
var
  i: ma_uint64;
  sampleCount: ma_uint64;
  v: Single;
begin
  if (aDst = nil) or (aSrc = nil) or (aChannels = 0) then
    Exit(MA_INVALID_ARGS);
  if aVolume = 0 then
    Exit(MA_SUCCESS);

  sampleCount := aFrameCount * aChannels;
  for i := 0 to sampleCount - 1 do
  begin
    v := aDst[i] + aSrc[i] * aVolume;
    aDst[i] := ClipF32(v);
  end;
  Result := MA_SUCCESS;
end;

function ma_blend_f32 (a, b, aFactor: Single): Single;
begin
  Result := a + (b - a) * aFactor;
end;

procedure ma_interleave_pcm_frames (aFormat: ma_format; aChannels: ma_uint32;
  aFrameCount: ma_uint64; aPlanes: Pointer; aDst: Pointer);
var
  bytesPerSample: ma_uint32;
  planes: PPointer;
  plane: PByte;
  dst: PByte;
  iFrame: ma_uint64;
  iChannel: ma_uint32;
begin
  if (aPlanes = nil) or (aDst = nil) or (aChannels = 0) then
    Exit;
  bytesPerSample := ma_get_bytes_per_sample(aFormat);
  planes := PPointer(aPlanes);
  dst := PByte(aDst);
  for iFrame := 0 to aFrameCount - 1 do
    for iChannel := 0 to aChannels - 1 do
    begin
      plane := PByte(planes[iChannel]);
      Move(plane[iFrame * bytesPerSample],
        dst[(iFrame * aChannels + iChannel) * bytesPerSample], bytesPerSample);
    end;
end;

procedure ma_deinterleave_pcm_frames (aFormat: ma_format; aChannels: ma_uint32;
  aFrameCount: ma_uint64; aSrc: Pointer; aPlanes: Pointer);
var
  bytesPerSample: ma_uint32;
  planes: PPointer;
  plane: PByte;
  src: PByte;
  iFrame: ma_uint64;
  iChannel: ma_uint32;
begin
  if (aSrc = nil) or (aPlanes = nil) or (aChannels = 0) then
    Exit;
  bytesPerSample := ma_get_bytes_per_sample(aFormat);
  planes := PPointer(aPlanes);
  src := PByte(aSrc);
  for iFrame := 0 to aFrameCount - 1 do
    for iChannel := 0 to aChannels - 1 do
    begin
      plane := PByte(planes[iChannel]);
      Move(src[(iFrame * aChannels + iChannel) * bytesPerSample],
        plane[iFrame * bytesPerSample], bytesPerSample);
    end;
end;

end.
