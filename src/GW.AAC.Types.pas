{ ****************************************************************************** }
{ * Z.AAC.Types                                                              * }
{ * ------------------------------------------------------------------------ * }
{ * Shared definitions for the standalone ISO/IEC 14496-3 AAC-LC codec.      * }
{ *                                                                          * }
{ * The unit owns the stream layout knowledge shared by the decoder and the  * }
{ * encoder: sample-rate table, ADTS framing, WAV metadata and configuration * }
{ * records. Keeping one copy prevents encoder/decoder asymmetry.            * }
{ ****************************************************************************** }

unit GW.AAC.Types;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{ All DSP math narrows floats and indexes fixed arrays; keep range checks off
  so Delphi and FPC produce the same numbers. }
{$R-}{$Q-}

interface

uses
  SysUtils, Classes, Z.Core;

const
  AAC_MAX_CHANNELS     = 2;
  AAC_FRAME_SAMPLES    = 1024;  { PCM samples per channel per long frame }
  AAC_SHORT_SAMPLES    = 128;   { PCM samples per short window }
  AAC_SHORT_WINDOWS    = 8;
  AAC_MAX_SFB_LONG     = 51;
  AAC_MAX_SFB_SHORT    = 15;
  AAC_MAX_GROUP_BANDS  = 120;   { 8 windows * max short sfb, worst case }

  AAC_ADTS_HEADER_BYTES = 7;
  AAC_MAX_FRAME_BYTES   = 8191; { 13 bit frame_length field limit }

  { AAC-LC object type. ADTS stores profile = object_type - 1. }
  AAC_OBJECT_LC         = 2;
  AAC_ADTS_PROFILE_LC   = 1;

  { Band type values in the bitstream (section_data). }
  AAC_BT_ZERO           = 0;
  AAC_BT_FIRST_SPECTRAL = 1;
  AAC_BT_LAST_SPECTRAL  = 11;
  AAC_BT_INTENSITY      = 14;
  AAC_BT_INTENSITY2     = 15;
  AAC_BT_NOISE          = 13;

  { Maximum quantized magnitude accepted before clamping (ISO escape limit). }
  AAC_MAX_QUANT         = 8191;

  AAC_SUPPORTED_RATES: array [0 .. 12] of Integer =
    (96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000,
     11025, 8000, 7350);

type
  TAACFloatArray = array of Single;
  TAACByteArray  = array of Byte;

  { Window sequence as transmitted in ics_info. }
  TAACWindowSequence = (wsOnlyLong = 0, wsLongStart = 1, wsEightShort = 2,
    wsLongStop = 3);

  { Parsed ADTS header. }
  TAACAdtsHeader = record
    MpegVersion: Integer;       { 0 = MPEG-4, 1 = MPEG-2 }
    Profile: Integer;           { raw profile bits, 1 = AAC-LC }
    ObjectType: Integer;        { Profile + 1 }
    SampleRateIndex: Integer;
    SampleRate: Integer;
    ChannelConfig: Integer;
    FrameLength: Integer;       { whole ADTS frame in bytes, header included }
    HeaderBytes: Integer;       { 7 or 9 when CRC is present }
    RawDataBlocks: Integer;     { number_of_raw_data_blocks_in_frame + 1 }
    HasCRC: Boolean;
  end;

  { WAV container metadata filled by the facade reader. }
  TAACWavInfo = record
    SampleRate: Integer;
    Channels: Integer;
    BitsPerSample: Integer;
    IsFloat: Boolean;
    Frames: Int64;
  end;

  { Stream summary returned by probing an ADTS file. }
  TAACStreamInfo = record
    SampleRate: Integer;
    SampleRateIndex: Integer;
    Channels: Integer;
    Profile: Integer;
    ObjectType: Integer;
    FrameCount: Integer;
    TotalBytes: Int64;
    MinFrameBytes: Integer;
    MaxFrameBytes: Integer;
    HasCRC: Boolean;
  end;

  { Result codes mirror the MP3 library convention. }
  TAACResult = Integer;
const
  AAC_OK          = 0;
  AAC_ERR_ARGS    = -2;
  AAC_ERR_IO      = -4;
  AAC_ERR_FORMAT  = -5;
  AAC_ERR_UNSUPPORTED = -6;
  AAC_ERR_OVERFLOW = -7;
  AAC_AT_END      = -17;

{ Sample rate <-> ADTS sampling_frequency_index helpers. }
function AACSampleRateIndex(aSampleRate: Integer): Integer;
function AACSampleRateFromIndex(aIndex: Integer): Integer;

{ Decode a 7/9 byte ADTS header from memory. Fails on bad sync, reserved
  profile/layer, invalid sample rate index, channel config 0 or frame length
  shorter than the header. The reserved channel config 0 (PCE inside) is
  rejected because the LC subset here only supports config 1..2. }
function AACParseAdtsHeader(aData: PByte; aAvail: Integer;
  out aHeader: TAACAdtsHeader): Boolean;

{ Build a 7 byte ADTS header for one raw_data_block. aFrameLength includes
  this header. }
procedure AACBuildAdtsHeader(var aOut: array of Byte; aSampleRateIndex,
  aChannelConfig, aFrameLength: Integer);

implementation

function AACSampleRateIndex(aSampleRate: Integer): Integer;
var
  i: Integer;
begin
  for i := 0 to 12 do
    if AAC_SUPPORTED_RATES[i] = aSampleRate then
    begin
      Result := i;
      Exit;
    end;
  Result := -1;
end;

function AACSampleRateFromIndex(aIndex: Integer): Integer;
begin
  if (aIndex >= 0) and (aIndex <= 12) then
    Result := AAC_SUPPORTED_RATES[aIndex]
  else
    Result := 0;
end;

function AACParseAdtsHeader(aData: PByte; aAvail: Integer;
  out aHeader: TAACAdtsHeader): Boolean;
var
  hdrLen, profile, sfi, chCfg, frameLen, blocks: Integer;
begin
  Result := False;
  FillChar(aHeader, SizeOf(aHeader), 0);
  if (aData = nil) or (aAvail < AAC_ADTS_HEADER_BYTES) then
    Exit;
  { Sync word is 12 bits of ones; layer must be 00 (AAC has no layer). }
  if (aData[0] <> $FF) or ((aData[1] and $F0) <> $F0) then
    Exit;
  if ((aData[1] shr 1) and $03) <> 0 then
    Exit;
  aHeader.MpegVersion := (aData[1] shr 3) and 1;
  aHeader.HasCRC := (aData[1] and 1) = 0;
  hdrLen := 7;
  if aHeader.HasCRC then
    hdrLen := 9;
  if aAvail < hdrLen then
    Exit;
  profile := (aData[2] shr 6) and 3;
  sfi := (aData[2] shr 2) and $0F;
  chCfg := ((aData[2] and 1) shl 2) or ((aData[3] shr 6) and 3);
  frameLen := ((aData[3] and 3) shl 11) or (aData[4] shl 3) or
    ((aData[5] shr 5) and 7);
  blocks := (aData[6] and 3) + 1;
  if (profile <> AAC_ADTS_PROFILE_LC) then
    Exit;
  if (sfi < 0) or (sfi > 12) then
    Exit;
  if (chCfg < 1) or (chCfg > AAC_MAX_CHANNELS) then
    Exit;
  if (frameLen < hdrLen) or (frameLen > AAC_MAX_FRAME_BYTES) then
    Exit;
  if blocks <> 1 then
    Exit;
  aHeader.Profile := profile;
  aHeader.ObjectType := profile + 1;
  aHeader.SampleRateIndex := sfi;
  aHeader.SampleRate := AAC_SUPPORTED_RATES[sfi];
  aHeader.ChannelConfig := chCfg;
  aHeader.FrameLength := frameLen;
  aHeader.HeaderBytes := hdrLen;
  aHeader.RawDataBlocks := blocks;
  Result := True;
end;

procedure AACBuildAdtsHeader(var aOut: array of Byte; aSampleRateIndex,
  aChannelConfig, aFrameLength: Integer);
var
  v: UInt64;
begin
  if Length(aOut) < 7 then
    Exit;
  { 56 bits, MSB first:
    12 sync, 1 ID, 2 layer, 1 protection_absent, 2 profile, 4 sf_index,
    1 private, 3 channel_config, 2 original/home, 2 copyright, 13 frame_len,
    11 buffer_fullness, 2 raw_blocks-1 }
  v := $FFF;                    { sync }
  v := (v shl 1) or 0;          { MPEG-4 }
  v := (v shl 2) or 0;          { layer 00 }
  v := (v shl 1) or 1;          { protection_absent = 1 }
  v := (v shl 2) or AAC_ADTS_PROFILE_LC;
  v := (v shl 4) or UInt64(aSampleRateIndex and $0F);
  v := (v shl 1) or 0;          { private_bit }
  v := (v shl 3) or UInt64(aChannelConfig and 7);
  v := (v shl 2) or 0;          { original_copy, home }
  v := (v shl 2) or 0;          { copyright bits }
  v := (v shl 13) or UInt64(aFrameLength and $1FFF);
  v := (v shl 11) or $7FF;      { VBR buffer fullness }
  v := (v shl 2) or 0;          { one raw data block }
  aOut[0] := Byte((v shr 48) and $FF);
  aOut[1] := Byte((v shr 40) and $FF);
  aOut[2] := Byte((v shr 32) and $FF);
  aOut[3] := Byte((v shr 24) and $FF);
  aOut[4] := Byte((v shr 16) and $FF);
  aOut[5] := Byte((v shr 8) and $FF);
  aOut[6] := Byte(v and $FF);
end;

end.
