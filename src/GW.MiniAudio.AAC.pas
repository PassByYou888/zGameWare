{ ****************************************************************************** }
{ * Z.MiniAudio.AAC                                                          * }
{ * ------------------------------------------------------------------------ * }
{ * AAC integration layer for MiniAudio.                                     * }
{ *                                                                          * }
{ * The standalone X:\aac library owns the AAC-LC encoder, decoder and M4A   * }
{ * mux/demux helpers. This unit exposes them through MiniAudio-friendly     * }
{ * types and functions:                                                     * }
{ *   - TmaAacEncoder: streaming ADTS encoder wrapper                        * }
{ *   - TmaAacReader: TmaPcmSource decoding ADTS or M4A to float32 PCM       * }
{ *   - ADTS header / AudioSpecificConfig helpers                            * }
{ *   - stream-based probe/decode/encode helpers                             * }
{ ****************************************************************************** }

unit GW.MiniAudio.AAC;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes,
  Z.Core,
  GW.AAC, GW.AAC.Types, GW.AAC.Encoder,
  GW.MiniAudio.Types,
  GW.MiniAudio.PcmSource;

type
  TmaAacStreamInfo = record
    Valid: Boolean;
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

  { Streaming ADTS encoder wrapper over Z.AAC.Encoder.TAACEncoder. }
  TmaAacEncoder = class
  private
    FEncoder: TAACEncoder;
    FErrorMessage: string;
    function GetIsValid: Boolean;
    function GetSampleRate: Integer;
    function GetChannels: Integer;
    function GetBitrateKbps: Integer;
    function GetFrameCount: Int64;
  public
    constructor Create (aSampleRate, aChannels, aBitrateKbps: Integer);
    destructor Destroy; override;

    function EncodePcm (aPcm: PSingle; aFrames: Integer;
      aOut: TCore_Stream; out aError: string): Boolean;
    function Finish (aOut: TCore_Stream; out aError: string): Boolean;

    property IsValid: Boolean read GetIsValid;
    property ErrorMessage: string read FErrorMessage;
    property SampleRate: Integer read GetSampleRate;
    property Channels: Integer read GetChannels;
    property BitrateKbps: Integer read GetBitrateKbps;
    property FrameCount: Int64 read GetFrameCount;
  end;

  { TmaPcmSource decoding a complete AAC stream (ADTS or M4A) to float32. }
  TmaAacReader = class (TmaPcmSource)
  private
    FStream: TStream;
    FOwnsStream: Boolean;
    FInfo: TmaAacStreamInfo;
    FPcm: TmaSingleArray;
    FTotalFrames: ma_uint64;
    FCursor: ma_uint64;
  public
    constructor Create (aStream: TStream; aOwnsStream: Boolean = True);
    destructor Destroy; override;

    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
      out aFramesRead: ma_uint64): ma_result; override;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; override;
    function NativeFormat: ma_format; override;
    function NativeChannels: ma_uint32; override;
    function NativeSampleRate: ma_uint32; override;
    function LengthInPcmFrames: ma_uint64; override;
    function CursorInPcmFrames: ma_uint64; override;

    property Info: TmaAacStreamInfo read FInfo;
  end;

{ Sniffing test for ADTS or M4A streams. Restores the stream position. }
function ma_aac_detect (aStream: TStream): Boolean;

{ ADTS frame/header helpers. }
function ma_aac_is_adts (const aData: TBytes; aOffset: Integer): Boolean;
function ma_aac_write_adts_header (aSampleRate, aChannels, aPayloadBytes: Integer;
  aDst: PByte): Integer;
function ma_aac_build_adts_header (aSampleRate, aChannels,
  aPayloadBytes: Integer): TBytes;
function ma_aac_build_audio_specific_config (aSampleRate, aChannels: Integer;
  out aASC: TBytes; out aError: string): Boolean;

{ Wrapper signatures using MiniAudio-owned records. }
function ma_aac_probe_adts_stream (aStream: TCore_Stream;
  out aInfo: TmaAacStreamInfo; out aError: string): Boolean;
function ma_aac_decode_adts_stream (aStream: TCore_Stream;
  out aInfo: TmaAacStreamInfo; out aPcm: TmaSingleArray;
  out aError: string): Boolean;
function ma_aac_decode_stream (aData: PByte; aSize: Integer;
  out aInfo: TmaAacStreamInfo; out aPcm: TmaSingleArray;
  out aError: string): Boolean;
function ma_aac_decode_stream_to_pcm (aStream: TCore_Stream;
  out aPcm: TmaSingleArray; out aInfo: TmaAacStreamInfo;
  out aError: string): Boolean;
function ma_aac_decode_m4a_stream_to_pcm (aStream: TCore_Stream;
  out aPcm: TmaSingleArray; out aInfo: TmaAacStreamInfo;
  out aError: string): Boolean;
function ma_aac_encode_pcm (aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;
function ma_aac_encode_m4a_pcm (aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;

implementation

procedure CopyAacInfo (const aSrc: TAACStreamInfo;
  out aDst: TmaAacStreamInfo);
begin
  FillChar(aDst, SizeOf(aDst), 0);
  aDst.Valid := aSrc.FrameCount > 0;
  aDst.SampleRate := aSrc.SampleRate;
  aDst.SampleRateIndex := aSrc.SampleRateIndex;
  aDst.Channels := aSrc.Channels;
  aDst.Profile := aSrc.Profile;
  aDst.ObjectType := aSrc.ObjectType;
  aDst.FrameCount := aSrc.FrameCount;
  aDst.TotalBytes := aSrc.TotalBytes;
  aDst.MinFrameBytes := aSrc.MinFrameBytes;
  aDst.MaxFrameBytes := aSrc.MaxFrameBytes;
  aDst.HasCRC := aSrc.HasCRC;
end;

procedure CopyAacPcm (const aSrc: TAACFloatArray;
  out aDst: TmaSingleArray);
var
  i: Integer;
begin
  SetLength(aDst, Length(aSrc));
  for i := 0 to High(aSrc) do
    aDst[i] := aSrc[i];
end;

function ma_aac_detect (aStream: TStream): Boolean;
var
  saved: Int64;
  hdr: array [0 .. 31] of Byte;
  n: Integer;
  info: TAACStreamInfo;
  err: string;
begin
  Result := False;
  if aStream = nil then
    Exit;
  saved := aStream.Position;
  try
    aStream.Position := 0;
    n := aStream.Read(hdr[0], SizeOf(hdr));
    if (n >= 7) and (hdr[0] = $FF) and ((hdr[1] and $F6) = $F0) then
      begin
        { ADTS sync + layer=0. The decoder validates the remaining header
          fields; this predicate is intentionally cheap for format sniffing. }
        Result := True;
        Exit;
      end;
    if (n >= 12) and (hdr[4] = Ord('f')) and (hdr[5] = Ord('t')) and
      (hdr[6] = Ord('y')) and (hdr[7] = Ord('p')) then
      begin
        aStream.Position := 0;
        Result := AACM4AProbeStream(aStream, info, err);
      end;
  except
    Result := False;
  end;
  try
    aStream.Position := saved;
  except
    { Best effort for non-seekable streams. }
  end;
end;

function ma_aac_is_adts (const aData: TBytes; aOffset: Integer): Boolean;
begin
  Result := (aOffset >= 0) and (aOffset + 7 <= Length(aData)) and
    (aData[aOffset] = $FF) and ((aData[aOffset + 1] and $F6) = $F0);
end;

function ma_aac_write_adts_header (aSampleRate, aChannels,
  aPayloadBytes: Integer; aDst: PByte): Integer;
const
  Rates: array [0 .. 12] of Integer =
    (96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050,
     16000, 12000, 11025, 8000, 7350);
var
  i, idx, frameLen: Integer;
  p: PByte;
begin
  Result := 0;
  if aDst = nil then
    Exit;
  idx := -1;
  for i := 0 to High(Rates) do
    if Rates[i] = aSampleRate then
      begin
        idx := i;
        Break;
      end;
  if (idx < 0) or (aChannels < 1) or (aChannels > 7) then
    Exit;
  frameLen := aPayloadBytes + 7;
  if (frameLen < 7) or (frameLen > $1FFF) then
    Exit;
  p := aDst;
  p^ := $FF;
  Inc(p);
  p^ := $F1; { MPEG-4, layer=0, protection_absent=1 }
  Inc(p);
  p^ := Byte((1 shl 6) or ((idx and $F) shl 2) or ((aChannels shr 2) and 1));
  Inc(p);
  p^ := Byte(((aChannels and 3) shl 6) or ((frameLen shr 11) and 3));
  Inc(p);
  p^ := Byte((frameLen shr 3) and $FF);
  Inc(p);
  p^ := Byte(((frameLen and 7) shl 5) or $1F);
  Inc(p);
  p^ := $FC; { buffer fullness low bits + raw_data_blocks=0 }
  Result := 7;
end;

function ma_aac_build_adts_header (aSampleRate, aChannels,
  aPayloadBytes: Integer): TBytes;
var
  n: Integer;
begin
  Result := nil;
  SetLength(Result, 7);
  n := ma_aac_write_adts_header(aSampleRate, aChannels, aPayloadBytes,
    @Result[0]);
  if n <> 7 then
    Result := nil;
end;

function ma_aac_build_audio_specific_config (aSampleRate, aChannels: Integer;
  out aASC: TBytes; out aError: string): Boolean;
var
  idx: Integer;
begin
  aASC := nil;
  aError := '';
  idx := AACSampleRateIndex(aSampleRate);
  if idx < 0 then
    begin
      aError := Format('unsupported AAC sample rate %d', [aSampleRate]);
      Exit(False);
    end;
  if (aChannels < 1) or (aChannels > 7) then
    begin
      aError := Format('unsupported AAC channel count %d', [aChannels]);
      Exit(False);
    end;
  SetLength(aASC, 2);
  { audioObjectType=2 (AAC LC), 5 bits; freqIndex 4 bits; channelConfig 4 bits }
  aASC[0] := Byte((2 shl 3) or ((idx shr 1) and $F));
  aASC[1] := Byte(((idx and 1) shl 7) or ((aChannels and $F) shl 3));
  Result := True;
end;

function ma_aac_probe_adts_stream (aStream: TCore_Stream;
  out aInfo: TmaAacStreamInfo; out aError: string): Boolean;
var
  src: TAACStreamInfo;
begin
  Result := AACProbeAdtsStream(aStream, src, aError);
  if Result then
    CopyAacInfo(src, aInfo)
  else
    FillChar(aInfo, SizeOf(aInfo), 0);
end;

function ma_aac_decode_adts_stream (aStream: TCore_Stream;
  out aInfo: TmaAacStreamInfo; out aPcm: TmaSingleArray;
  out aError: string): Boolean;
var
  src: TAACStreamInfo;
  srcPcm: TAACFloatArray;
begin
  Result := AACDecodeAdtsStream(aStream, src, srcPcm, aError);
  if Result then
    begin
      CopyAacInfo(src, aInfo);
      CopyAacPcm(srcPcm, aPcm);
    end
  else
    begin
      FillChar(aInfo, SizeOf(aInfo), 0);
      aPcm := nil;
    end;
end;

function ma_aac_decode_stream (aData: PByte; aSize: Integer;
  out aInfo: TmaAacStreamInfo; out aPcm: TmaSingleArray;
  out aError: string): Boolean;
var
  src: TAACStreamInfo;
  srcPcm: TAACFloatArray;
begin
  Result := AACDecodeStream(aData, aSize, src, srcPcm, aError);
  if Result then
    begin
      CopyAacInfo(src, aInfo);
      CopyAacPcm(srcPcm, aPcm);
    end
  else
    begin
      FillChar(aInfo, SizeOf(aInfo), 0);
      aPcm := nil;
    end;
end;

function ma_aac_decode_stream_to_pcm (aStream: TCore_Stream;
  out aPcm: TmaSingleArray; out aInfo: TmaAacStreamInfo;
  out aError: string): Boolean;
var
  adtsErr: string;
begin
  FillChar(aInfo, SizeOf(aInfo), 0);
  aPcm := nil;
  aError := '';
  if ma_aac_decode_adts_stream(aStream, aInfo, aPcm, adtsErr) then
    Exit(True);
  { Non-ADTS input may be an MP4/M4A audio-only file. }
  if ma_aac_decode_m4a_stream_to_pcm(aStream, aPcm, aInfo, aError) then
    Exit(True);
  if aError = '' then
    aError := adtsErr;
  Result := False;
end;

function ma_aac_decode_m4a_stream_to_pcm (aStream: TCore_Stream;
  out aPcm: TmaSingleArray; out aInfo: TmaAacStreamInfo;
  out aError: string): Boolean;
var
  src: TAACStreamInfo;
  srcPcm: TAACFloatArray;
begin
  Result := AACM4ADecodeToPcm(aStream, srcPcm, src, aError);
  if Result then
    begin
      CopyAacInfo(src, aInfo);
      CopyAacPcm(srcPcm, aPcm);
    end
  else
    begin
      FillChar(aInfo, SizeOf(aInfo), 0);
      aPcm := nil;
    end;
end;

function ma_aac_encode_pcm (aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;
begin
  Result := AACEncodePcm(aPcm, aFrames, aSampleRate, aChannels,
    aBitrateKbps, aStream, aError);
end;

function ma_aac_encode_m4a_pcm (aPcm: PSingle; aFrames, aSampleRate,
  aChannels, aBitrateKbps: Integer; aStream: TCore_Stream;
  out aError: string): Boolean;
begin
  Result := AACM4AEncodePcm(aPcm, aFrames, aSampleRate, aChannels,
    aBitrateKbps, aStream, aError);
end;

{ ---------------------------------------------------------------------- }
{ TmaAacEncoder                                                            }
{ ---------------------------------------------------------------------- }

constructor TmaAacEncoder.Create (aSampleRate, aChannels, aBitrateKbps: Integer);
begin
  inherited Create;
  FEncoder := TAACEncoder.Create(aSampleRate, aChannels, aBitrateKbps);
  if not FEncoder.IsValid then
    FErrorMessage := FEncoder.ErrorMessage
  else
    FErrorMessage := '';
end;

destructor TmaAacEncoder.Destroy;
begin
  FEncoder.Free;
  inherited Destroy;
end;

function TmaAacEncoder.EncodePcm (aPcm: PSingle; aFrames: Integer;
  aOut: TCore_Stream; out aError: string): Boolean;
begin
  Result := FEncoder.EncodePcm(aPcm, aFrames, aOut, aError);
end;

function TmaAacEncoder.Finish (aOut: TCore_Stream;
  out aError: string): Boolean;
begin
  Result := FEncoder.Finish(aOut, aError);
end;

function TmaAacEncoder.GetIsValid: Boolean;
begin
  Result := FEncoder.IsValid;
end;

function TmaAacEncoder.GetSampleRate: Integer;
begin
  Result := FEncoder.SampleRate;
end;

function TmaAacEncoder.GetChannels: Integer;
begin
  Result := FEncoder.Channels;
end;

function TmaAacEncoder.GetBitrateKbps: Integer;
begin
  Result := FEncoder.BitrateKbps;
end;

function TmaAacEncoder.GetFrameCount: Int64;
begin
  Result := FEncoder.FrameCount;
end;

{ ---------------------------------------------------------------------- }
{ TmaAacReader                                                             }
{ ---------------------------------------------------------------------- }

constructor TmaAacReader.Create (aStream: TStream; aOwnsStream: Boolean);
var
  err: string;
begin
  inherited Create;
  if aStream = nil then
    raise Exception.Create('AAC: stream is nil');
  FStream := aStream;
  FOwnsStream := aOwnsStream;
  try
    if not ma_aac_decode_stream_to_pcm(FStream, FPcm, FInfo, err) then
      raise Exception.Create('AAC decode failed: ' + err);
  except
    if FOwnsStream then
      begin
        FOwnsStream := False;
        FStream.Free;
      end;
    FStream := nil;
    raise;
  end;
  if (FInfo.SampleRate <= 0) or (FInfo.Channels <= 0) or
    (Length(FPcm) = 0) or ((Length(FPcm) mod FInfo.Channels) <> 0) then
    raise Exception.Create('AAC decoder reported an invalid stream format');
  FTotalFrames := Length(FPcm) div FInfo.Channels;
  FCursor := 0;
end;

destructor TmaAacReader.Destroy;
begin
  if FOwnsStream then
    FStream.Free;
  inherited Destroy;
end;

function TmaAacReader.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
var
  avail, want, i: ma_uint64;
  ch: Integer;
  src, dst: PSingle;
begin
  aFramesRead := 0;
  if aDst = nil then
    Exit(MA_INVALID_ARGS);
  if FCursor >= FTotalFrames then
    Exit(MA_AT_END);
  avail := FTotalFrames - FCursor;
  want := aFrameCount;
  if want > avail then
    want := avail;
  ch := FInfo.Channels;
  src := @FPcm[FCursor * ch];
  dst := PSingle(aDst);
  for i := 0 to NativeUInt(want) * NativeUInt(ch) - 1 do
    dst[i] := src[i];
  Inc(FCursor, want);
  aFramesRead := want;
  Result := MA_SUCCESS;
end;

function TmaAacReader.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  if aFrameIndex > FTotalFrames then
    Exit(MA_INVALID_ARGS);
  FCursor := aFrameIndex;
  Result := MA_SUCCESS;
end;

function TmaAacReader.NativeFormat: ma_format;
begin
  Result := ma_format_f32;
end;

function TmaAacReader.NativeChannels: ma_uint32;
begin
  Result := FInfo.Channels;
end;

function TmaAacReader.NativeSampleRate: ma_uint32;
begin
  Result := FInfo.SampleRate;
end;

function TmaAacReader.LengthInPcmFrames: ma_uint64;
begin
  Result := FTotalFrames;
end;

function TmaAacReader.CursorInPcmFrames: ma_uint64;
begin
  Result := FCursor;
end;

end.
