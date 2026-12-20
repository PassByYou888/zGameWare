{ ****************************************************************************** }
{ * Z.MiniAudio.Opus                                                         * }
{ * ------------------------------------------------------------------------ * }
{ * Opus integration layer for MiniAudio.                                    * }
{ *                                                                          * }
{ * Wraps the standalone X:\opus library (Z.Opus, Z.Opus.Ogg, Z.Opus.Types)   * }
{ * so MiniAudio can encode/decode Opus packets, read/write Ogg Opus streams  * }
{ * and expose TmaDecoder-compatible PCM sources.                            * }
{ *                                                                          * }
{ * The Pascal Opus implementation supports CELT-only configs (16..31);      * }
{ * unsupported SILK/hybrid packets return a descriptive error.              * }
{ ****************************************************************************** }

unit GW.MiniAudio.Opus;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes,
  Z.Core,
  GW.Opus, GW.Opus.Types, GW.Opus.Ogg,
  GW.MiniAudio.Types,
  GW.MiniAudio.PcmSource;

type
  TmaOpusHeadInfo = record
    Valid: Boolean;
    Version: Integer;
    Channels: Integer;
    PreSkip: Integer;
    InputSampleRate: Integer;
    OutputGain: Integer;
    MappingFamily: Integer;
  end;

  { Packet-level Opus decoder. Input packets are raw Opus packets at 48 kHz. }
  TmaOpusDecoder = class
  private
    FDecoder: TOpusDecoder;
  public
    constructor Create (aChannels: Integer; aSampleRate: Integer = 48000);
    destructor Destroy; override;

    function DecodePacket (aData: PByte; aSize: Integer;
      out aPcm: TmaSingleArray; out aFrames: Integer;
      out aError: string): Boolean;
    function DecodeLost (aFrameSize: Integer; out aPcm: TmaSingleArray;
      out aFrames: Integer; out aError: string): Boolean;
    function GetSampleRate: Integer;
    function GetChannels: Integer;

    property SampleRate: Integer read GetSampleRate;
    property Channels: Integer read GetChannels;
  end;

  { Frame-level Opus encoder for container muxers. Encodes exactly one frame
    (aFrameSamples at 48 kHz), zero-padding short input just like the Opus Ogg
    writer does. }
  TmaOpusFrameEncoder = class
  private
    FEncoder: TOpusEncoder;
    FFrameSamples: Integer;
    FChannels: Integer;
    FBandwidth: Integer;
  public
    constructor Create (aChannels, aBitrateBps, aBandwidth: Integer;
      aFrameSamples: Integer = 960);
    destructor Destroy; override;

    function EncodeFrame (aPcm: PSingle; aFrames: Integer;
      out aPacket: TBytes; out aFrameSamples: Integer;
      out aError: string): Boolean;

    property Channels: Integer read FChannels;
    property FrameSamples: Integer read FFrameSamples;
    property Bandwidth: Integer read FBandwidth;
  end;

  { Compatibility wrapper over Z.Opus.TOpusEncoder using MiniAudio arrays,
    matching the streaming frame API expected by container encoders. }
  TmaOpusEncoder = class
  private
    FEncoder: TOpusEncoder;
    FFrameSamples: Integer;
    procedure SetFrameSamples (const AValue: Integer);
    function GetChannels: Integer;
    function GetBitrate: Integer;
    function GetBandwidth: Integer;
  public
    constructor Create (aSampleRate, aChannels, aBitrateBps, aBandwidth: Integer);
    destructor Destroy; override;

    function Encode (const aPcm: TmaSingleArray;
      var aPacket: TBytes): Integer;
    procedure Reset;

    property FrameSamples: Integer read FFrameSamples write SetFrameSamples;
    property Channels: Integer read GetChannels;
    property Bitrate: Integer read GetBitrate;
    property Bandwidth: Integer read GetBandwidth;
  end;

  { Incremental Ogg Opus encoder used by the generic MiniAudio encoder. }
  TmaOpusOggEncoder = class
  private
    FStream: TCore_Stream;
    FWriter: TOpusOggWriter;
    FEncoder: TOpusEncoder;
    FChannels: Integer;
    FFrameSamples: Integer;
    FPreSkip: Integer;
    FPending: TmaSingleArray;
    FPendingFrames: Integer;
    FTotalInputFrames: Int64;
    FFinished: Boolean;
    FHeaderOk: Boolean;
  public
    constructor Create (aStream: TCore_Stream; aChannels, aBitrateBps,
      aFrameSamples, aPreSkip, aBandwidth: Integer);
    destructor Destroy; override;

    function WritePcm (aPcm: PSingle; aFrames: Integer;
      out aError: string): Boolean;
    function Finish (out aError: string): Boolean;

    property HeaderOk: Boolean read FHeaderOk;
    property Channels: Integer read FChannels;
    property FrameSamples: Integer read FFrameSamples;
    property PreSkip: Integer read FPreSkip;
  end;

  { TmaPcmSource decoding a complete Ogg Opus stream to interleaved float32. }
  TmaOpusReader = class (TmaPcmSource)
  private
    FStream: TStream;
    FOwnsStream: Boolean;
    FPcm: TmaSingleArray;
    FChannels: Integer;
    FSampleRate: Integer;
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
  end;

{ Sniffing test for Ogg Opus streams. Restores the stream position. }
function ma_opus_detect (aStream: TStream): Boolean;

{ OpusHead helpers (19 bytes, mapping family 0). }
function ma_opus_build_opus_head (aChannels, aInputSampleRate,
  aPreSkip: Integer): TBytes;
function ma_opus_parse_opus_head (const aData: TBytes;
  out aChannels, aInputSampleRate, aPreSkip: Integer): Boolean;
function ma_opus_parse_opus_head_ex (const aData: TBytes;
  out aHead: TmaOpusHeadInfo): Boolean;

{ Packet duration at 48 kHz from the TOC/config/frame count. }
function ma_opus_packet_duration_samples48 (const aPacket: TBytes;
  out aError: string): Integer;

{ Stream-level Ogg Opus helpers. }
function ma_opus_encode_ogg_stream (const aPCM: TmaSingleArray;
  aChannels, aBitrateKbps, aFrameSamples, aPreSkip: Integer;
  aStream: TCore_Stream; out aError: string): Boolean;
function ma_opus_decode_ogg_stream_to_pcm (aStream: TCore_Stream;
  out aPCM: TmaSingleArray; out aSampleRate, aChannels: Integer;
  out aError: string): Boolean;

implementation

procedure CopyOpusPcm (const aSrc: TPcmArray; out aDst: TmaSingleArray);
var
  i: Integer;
begin
  SetLength(aDst, Length(aSrc));
  for i := 0 to High(aSrc) do
    aDst[i] := aSrc[i];
end;

function ma_opus_detect (aStream: TStream): Boolean;
var
  saved: Int64;
  buf: array of Byte;
  n, i: Integer;
  hasOgg, hasHead: Boolean;
begin
  Result := False;
  if aStream = nil then
    Exit;
  saved := aStream.Position;
  try
    aStream.Position := 0;
    SetLength(buf, 4096);
    n := aStream.Read(buf[0], Length(buf));
    hasOgg := (n >= 4) and (buf[0] = Ord('O')) and (buf[1] = Ord('g')) and
      (buf[2] = Ord('g')) and (buf[3] = Ord('S'));
    hasHead := False;
    if hasOgg then
      for i := 4 to n - 8 do
        if (buf[i] = Ord('O')) and (buf[i + 1] = Ord('p')) and
          (buf[i + 2] = Ord('u')) and (buf[i + 3] = Ord('s')) and
          (buf[i + 4] = Ord('H')) and (buf[i + 5] = Ord('e')) and
          (buf[i + 6] = Ord('a')) and (buf[i + 7] = Ord('d')) then
          begin
            hasHead := True;
            Break;
          end;
    Result := hasOgg and hasHead;
  except
    Result := False;
  end;
  try
    aStream.Position := saved;
  except
    { Best effort for non-seekable streams. }
  end;
end;

function ma_opus_build_opus_head (aChannels, aInputSampleRate,
  aPreSkip: Integer): TBytes;
const
  Magic: array [0 .. 7] of AnsiChar = 'OpusHead';
var
  rate: LongWord;
begin
  SetLength(Result, 19);
  CopyPtr(@Magic[0], @Result[0], 8);
  Result[8] := 1; { version }
  Result[9] := Byte(aChannels);
  Result[10] := Byte(aPreSkip and $FF);
  Result[11] := Byte((aPreSkip shr 8) and $FF);
  if aInputSampleRate <= 0 then
    aInputSampleRate := 48000;
  rate := LongWord(aInputSampleRate);
  Result[12] := Byte(rate and $FF);
  Result[13] := Byte((rate shr 8) and $FF);
  Result[14] := Byte((rate shr 16) and $FF);
  Result[15] := Byte((rate shr 24) and $FF);
  Result[16] := 0; { output gain LE low }
  Result[17] := 0;
  Result[18] := 0; { channel mapping family 0 }
end;

function ma_opus_parse_opus_head_ex (const aData: TBytes;
  out aHead: TmaOpusHeadInfo): Boolean;
begin
  FillChar(aHead, SizeOf(aHead), 0);
  Result := False;
  if Length(aData) < 19 then
    Exit;
  if not ((aData[0] = Ord('O')) and (aData[1] = Ord('p')) and
    (aData[2] = Ord('u')) and (aData[3] = Ord('s')) and
    (aData[4] = Ord('H')) and (aData[5] = Ord('e')) and
    (aData[6] = Ord('a')) and (aData[7] = Ord('d'))) then
    Exit;
  aHead.Version := aData[8];
  aHead.Channels := aData[9];
  aHead.PreSkip := Integer(aData[10]) or (Integer(aData[11]) shl 8);
  aHead.InputSampleRate := Integer(aData[12]) or
    (Integer(aData[13]) shl 8) or (Integer(aData[14]) shl 16) or
    (Integer(aData[15]) shl 24);
  aHead.OutputGain := SmallInt(Integer(aData[16]) or
    (Integer(aData[17]) shl 8));
  aHead.MappingFamily := aData[18];
  if (aHead.Channels < 1) or (aHead.Channels > 2) or
    (aHead.MappingFamily <> 0) then
    Exit;
  aHead.Valid := True;
  Result := True;
end;

function ma_opus_parse_opus_head (const aData: TBytes;
  out aChannels, aInputSampleRate, aPreSkip: Integer): Boolean;
var
  head: TmaOpusHeadInfo;
begin
  aChannels := 0;
  aInputSampleRate := 0;
  aPreSkip := 0;
  Result := ma_opus_parse_opus_head_ex(aData, head);
  if Result then
    begin
      aChannels := head.Channels;
      aInputSampleRate := head.InputSampleRate;
      aPreSkip := head.PreSkip;
    end;
end;

function ma_opus_packet_duration_samples48 (const aPacket: TBytes;
  out aError: string): Integer;
var
  toc, config, code, frames, perFrame: Integer;
begin
  Result := 0;
  aError := '';
  if Length(aPacket) < 1 then
    begin
      aError := 'empty Opus packet';
      Exit;
    end;
  toc := aPacket[0];
  config := toc shr 3;
  code := toc and 3;
  if config < 12 then
    case (config and 3) of
      0: perFrame := 480;
      1: perFrame := 960;
      2: perFrame := 1920;
    else
      perFrame := 2880;
    end
  else if config < 16 then
    if (config and 1) = 0 then
      perFrame := 480
    else
      perFrame := 960
  else
    case (config and 3) of
      0: perFrame := 120;
      1: perFrame := 240;
      2: perFrame := 480;
    else
      perFrame := 960;
    end;
  case code of
    0: frames := 1;
    1: frames := 2;
    2: frames := 2;
  else
    begin
      if Length(aPacket) < 2 then
        begin
          aError := 'Opus code 3 packet missing frame count byte';
          Exit;
        end;
      frames := aPacket[1] and $3F;
      if frames < 1 then
        begin
          aError := 'Opus code 3 packet has zero frames';
          Exit;
        end;
    end;
  end;
  Result := perFrame * frames;
end;

function ma_opus_encode_ogg_stream (const aPCM: TmaSingleArray;
  aChannels, aBitrateKbps, aFrameSamples, aPreSkip: Integer;
  aStream: TCore_Stream; out aError: string): Boolean;
var
  src: TPcmArray;
  i: Integer;
begin
  aError := '';
  if (aStream = nil) or (aChannels < 1) or (aChannels > 2) or
    (aBitrateKbps <= 0) then
    begin
      aError := 'invalid Ogg Opus encoder arguments';
      Exit(False);
    end;
  if (aFrameSamples <> 120) and (aFrameSamples <> 240) and
    (aFrameSamples <> 480) and (aFrameSamples <> 960) then
    aFrameSamples := 960;
  SetLength(src, Length(aPCM));
  for i := 0 to High(aPCM) do
    src[i] := aPCM[i];
  Result := OggOpusEncodeStream(src, aChannels, aBitrateKbps * 1000,
    aStream, aFrameSamples, aPreSkip);
  if not Result then
    aError := 'Ogg Opus encoding failed';
end;

function ma_opus_decode_ogg_stream_to_pcm (aStream: TCore_Stream;
  out aPCM: TmaSingleArray; out aSampleRate, aChannels: Integer;
  out aError: string): Boolean;
var
  src: TPcmArray;
begin
  aPCM := nil;
  aSampleRate := 48000;
  aChannels := 0;
  aError := '';
  if aStream = nil then
    begin
      aError := 'nil Opus stream';
      Exit(False);
    end;
  Result := OggOpusDecodeStream(aStream, src, aSampleRate, aChannels);
  if Result then
    CopyOpusPcm(src, aPCM)
  else
    aError := 'Ogg Opus decoding failed';
end;

{ ---------------------------------------------------------------------- }
{ TmaOpusDecoder                                                           }
{ ---------------------------------------------------------------------- }

constructor TmaOpusDecoder.Create (aChannels: Integer; aSampleRate: Integer);
begin
  inherited Create;
  if aSampleRate <> 48000 then
    raise Exception.Create('Opus decoder requires 48000 Hz output');
  if (aChannels < 1) or (aChannels > 2) then
    raise Exception.Create('Opus decoder supports 1 or 2 channels');
  FDecoder := TOpusDecoder.Create(48000, aChannels);
end;

destructor TmaOpusDecoder.Destroy;
begin
  FDecoder.Free;
  inherited Destroy;
end;

function TmaOpusDecoder.DecodePacket (aData: PByte; aSize: Integer;
  out aPcm: TmaSingleArray; out aFrames: Integer;
  out aError: string): Boolean;
var
  src: TPcmArray;
  ret: LongInt;
begin
  aPcm := nil;
  aFrames := 0;
  aError := '';
  if (aData = nil) or (aSize <= 0) then
    begin
      aError := 'empty Opus packet';
      Exit(False);
    end;
  src := nil;
  ret := FDecoder.Decode(aData, aSize, src);
  if ret < 0 then
    begin
      aError := Format('Opus decode failed (%d)', [ret]);
      Exit(False);
    end;
  aFrames := ret;
  CopyOpusPcm(src, aPcm);
  Result := True;
end;

function TmaOpusDecoder.DecodeLost (aFrameSize: Integer;
  out aPcm: TmaSingleArray; out aFrames: Integer;
  out aError: string): Boolean;
var
  src: TPcmArray;
  ret: LongInt;
begin
  aPcm := nil;
  aFrames := 0;
  aError := '';
  src := nil;
  ret := FDecoder.DecodeLost(aFrameSize, src);
  if ret < 0 then
    begin
      aError := Format('Opus concealment failed (%d)', [ret]);
      Exit(False);
    end;
  aFrames := ret;
  CopyOpusPcm(src, aPcm);
  Result := True;
end;

function TmaOpusDecoder.GetSampleRate: Integer;
begin
  Result := FDecoder.Fs;
end;

function TmaOpusDecoder.GetChannels: Integer;
begin
  Result := FDecoder.Channels;
end;

{ ---------------------------------------------------------------------- }
{ TmaOpusFrameEncoder                                                      }
{ ---------------------------------------------------------------------- }

constructor TmaOpusFrameEncoder.Create (aChannels, aBitrateBps,
  aBandwidth, aFrameSamples: Integer);
begin
  inherited Create;
  if (aChannels < 1) or (aChannels > 2) then
    raise Exception.Create('Opus encoder supports 1 or 2 channels');
  if aBitrateBps <= 0 then
    raise Exception.Create('Opus encoder requires a positive bitrate');
  if (aFrameSamples <> 120) and (aFrameSamples <> 240) and
    (aFrameSamples <> 480) and (aFrameSamples <> 960) then
    aFrameSamples := 960;
  if aBandwidth <= 0 then
    aBandwidth := OPUS_BANDWIDTH_FULLBAND;
  FChannels := aChannels;
  FFrameSamples := aFrameSamples;
  FBandwidth := aBandwidth;
  FEncoder := TOpusEncoder.Create(48000, aChannels, aBitrateBps, aBandwidth);
  FEncoder.FrameSamples := aFrameSamples;
end;

destructor TmaOpusFrameEncoder.Destroy;
begin
  FEncoder.Free;
  inherited Destroy;
end;

function TmaOpusFrameEncoder.EncodeFrame (aPcm: PSingle; aFrames: Integer;
  out aPacket: TBytes; out aFrameSamples: Integer;
  out aError: string): Boolean;
var
  pcmBuf: TPcmArray;
  packet: GW.Opus.Types.TByteArray;
  i, n, ret: Integer;
begin
  Result := False;
  aPacket := nil;
  aFrameSamples := 0;
  aError := '';
  n := aFrames;
  if n < 0 then
    n := 0;
  if n > FFrameSamples then
    n := FFrameSamples;
  SetLength(pcmBuf, FFrameSamples * FChannels);
  if (n > 0) and (aPcm <> nil) then
    begin
      for i := 0 to n * FChannels - 1 do
        pcmBuf[i] := aPcm[i];
    end
  else
    begin
      for i := 0 to FFrameSamples * FChannels - 1 do
        pcmBuf[i] := 0;
    end;
  for i := n * FChannels to FFrameSamples * FChannels - 1 do
    pcmBuf[i] := 0;
  ret := FEncoder.Encode(pcmBuf, packet);
  if ret <= 0 then
    begin
      aError := Format('Opus encode failed (%d)', [ret]);
      Exit(False);
    end;
  SetLength(aPacket, ret);
  if ret > 0 then
    CopyPtr(@packet[0], @aPacket[0], ret);
  aFrameSamples := FFrameSamples;
  Result := True;
end;

{ ---------------------------------------------------------------------- }
{ TmaOpusEncoder                                                          }
{ ---------------------------------------------------------------------- }

constructor TmaOpusEncoder.Create (aSampleRate, aChannels, aBitrateBps,
  aBandwidth: Integer);
begin
  inherited Create;
  if aSampleRate <> 48000 then
    raise Exception.Create('Opus encoder requires 48000 Hz PCM');
  if (aChannels < 1) or (aChannels > 2) then
    raise Exception.Create('Opus encoder supports 1 or 2 channels');
  if aBandwidth <= 0 then
    aBandwidth := OPUS_BANDWIDTH_FULLBAND;
  FEncoder := TOpusEncoder.Create(48000, aChannels, aBitrateBps, aBandwidth);
  FFrameSamples := 960;
  FEncoder.FrameSamples := FFrameSamples;
end;

destructor TmaOpusEncoder.Destroy;
begin
  FEncoder.Free;
  inherited Destroy;
end;

procedure TmaOpusEncoder.SetFrameSamples (const AValue: Integer);
begin
  if (AValue = 120) or (AValue = 240) or (AValue = 480) or (AValue = 960) then
    FFrameSamples := AValue
  else
    FFrameSamples := 960;
  FEncoder.FrameSamples := FFrameSamples;
end;

function TmaOpusEncoder.Encode (const aPcm: TmaSingleArray;
  var aPacket: TBytes): Integer;
var
  src: TPcmArray;
  packet: GW.Opus.Types.TByteArray;
  i: Integer;
begin
  SetLength(src, Length(aPcm));
  for i := 0 to High(aPcm) do
    src[i] := aPcm[i];
  aPacket := nil;
  Result := FEncoder.Encode(src, packet);
  if Result > 0 then
    begin
      SetLength(aPacket, Result);
      CopyPtr(@packet[0], @aPacket[0], Result);
    end;
end;

procedure TmaOpusEncoder.Reset;
begin
  FEncoder.Reset;
end;

function TmaOpusEncoder.GetChannels: Integer;
begin
  Result := FEncoder.Channels;
end;

function TmaOpusEncoder.GetBitrate: Integer;
begin
  Result := FEncoder.Bitrate;
end;

function TmaOpusEncoder.GetBandwidth: Integer;
begin
  Result := FEncoder.Bandwidth;
end;

{ ---------------------------------------------------------------------- }
{ TmaOpusOggEncoder                                                        }
{ ---------------------------------------------------------------------- }

constructor TmaOpusOggEncoder.Create (aStream: TCore_Stream; aChannels,
  aBitrateBps, aFrameSamples, aPreSkip, aBandwidth: Integer);
begin
  inherited Create;
  if aStream = nil then
    raise Exception.Create('Ogg Opus encoder output stream is nil');
  if (aChannels < 1) or (aChannels > 2) then
    raise Exception.Create('Opus encoder supports 1 or 2 channels');
  if aBitrateBps <= 0 then
    raise Exception.Create('Opus encoder requires a positive bitrate');
  if aPreSkip < 0 then
    aPreSkip := 0;
  if (aFrameSamples <> 120) and (aFrameSamples <> 240) and
    (aFrameSamples <> 480) and (aFrameSamples <> 960) then
    aFrameSamples := 960;
  if aBandwidth <= 0 then
    aBandwidth := OPUS_BANDWIDTH_FULLBAND;
  FStream := aStream;
  FChannels := aChannels;
  FFrameSamples := aFrameSamples;
  FPreSkip := aPreSkip;
  FTotalInputFrames := 0;
  FPendingFrames := 0;
  FFinished := False;
  FWriter := TOpusOggWriter.Create(aStream, aChannels, 48000, aPreSkip);
  FHeaderOk := FWriter.HeaderOk;
  FEncoder := TOpusEncoder.Create(48000, aChannels, aBitrateBps, aBandwidth);
  FEncoder.FrameSamples := aFrameSamples;
  FEncoder.Reset;
end;

destructor TmaOpusOggEncoder.Destroy;
begin
  FEncoder.Free;
  FWriter.Free;
  inherited Destroy;
end;

function TmaOpusOggEncoder.WritePcm (aPcm: PSingle; aFrames: Integer;
  out aError: string): Boolean;
var
  n, i, need, take, frameIdx, pos: Integer;
  pcmBuf: TPcmArray;
  packet: GW.Opus.Types.TByteArray;
  ret: Integer;
begin
  Result := False;
  aError := '';
  if FFinished then
    begin
      aError := 'Opus stream is already finalized';
      Exit;
    end;
  if not FHeaderOk then
    begin
      aError := 'Ogg Opus writer failed to write headers';
      Exit;
    end;
  if (aFrames <= 0) or (aPcm = nil) then
    begin
      Result := True;
      Exit;
    end;
  n := aFrames;
  pos := 0;
  while pos < n do
    begin
      need := FFrameSamples - FPendingFrames;
      take := n - pos;
      if take > need then
        take := need;
      if FPendingFrames + take > Length(FPending) then
        SetLength(FPending, (FPendingFrames + take) * FChannels);
      for i := 0 to take * FChannels - 1 do
        FPending[FPendingFrames * FChannels + i] :=
          aPcm[pos * FChannels + i];
      Inc(FPendingFrames, take);
      Inc(pos, take);
      Inc(FTotalInputFrames, take);
      if FPendingFrames >= FFrameSamples then
        begin
          SetLength(pcmBuf, FFrameSamples * FChannels);
          for i := 0 to FFrameSamples * FChannels - 1 do
            pcmBuf[i] := FPending[i];
          ret := FEncoder.Encode(pcmBuf, packet);
          if ret <= 0 then
            begin
              aError := Format('Opus encode failed (%d)', [ret]);
              Exit;
            end;
          if not FWriter.WritePacket(@packet[0], ret, FFrameSamples) then
            begin
              aError := 'Ogg Opus writer failed to append packet';
              Exit;
            end;
          FPendingFrames := 0;
        end;
    end;
  { Silence padding at the end is emitted by Finish so partial input is not
    lost when the caller feeds arbitrary chunk sizes. }
  Result := True;
end;

function TmaOpusOggEncoder.Finish (out aError: string): Boolean;
var
  pcmBuf: TPcmArray;
  packet: GW.Opus.Types.TByteArray;
  i, ret: Integer;
begin
  Result := False;
  aError := '';
  if FFinished then
    begin
      Result := True;
      Exit;
    end;
  if not FHeaderOk then
    begin
      aError := 'Ogg Opus writer failed to write headers';
      Exit;
    end;
  if FPendingFrames > 0 then
    begin
      SetLength(pcmBuf, FFrameSamples * FChannels);
      for i := 0 to FFrameSamples * FChannels - 1 do
        pcmBuf[i] := 0;
      for i := 0 to FPendingFrames * FChannels - 1 do
        pcmBuf[i] := FPending[i];
      ret := FEncoder.Encode(pcmBuf, packet);
      if ret <= 0 then
        begin
          aError := Format('Opus encode failed (%d)', [ret]);
          Exit;
        end;
      if not FWriter.WritePacket(@packet[0], ret, FFrameSamples) then
        begin
          aError := 'Ogg Opus writer failed to append final packet';
          Exit;
        end;
      FPendingFrames := 0;
    end;
  if not FWriter.Finish(Int64(FPreSkip) + FTotalInputFrames) then
    begin
      aError := 'Ogg Opus writer failed to finalize stream';
      Exit;
    end;
  FFinished := True;
  Result := True;
end;

{ ---------------------------------------------------------------------- }
{ TmaOpusReader                                                            }
{ ---------------------------------------------------------------------- }

constructor TmaOpusReader.Create (aStream: TStream; aOwnsStream: Boolean);
var
  err: string;
begin
  inherited Create;
  if aStream = nil then
    raise Exception.Create('Opus: stream is nil');
  FStream := aStream;
  FOwnsStream := aOwnsStream;
  try
    if not ma_opus_decode_ogg_stream_to_pcm(FStream, FPcm, FSampleRate,
      FChannels, err) then
      raise Exception.Create('Opus decode failed: ' + err);
  except
    if FOwnsStream then
      begin
        FOwnsStream := False;
        FStream.Free;
      end;
    FStream := nil;
    raise;
  end;
  if (FSampleRate <= 0) or (FChannels <= 0) or
    ((Length(FPcm) mod FChannels) <> 0) then
    raise Exception.Create('Opus decoder reported an invalid stream format');
  FTotalFrames := Length(FPcm) div FChannels;
  FCursor := 0;
end;

destructor TmaOpusReader.Destroy;
begin
  if FOwnsStream then
    FStream.Free;
  inherited Destroy;
end;

function TmaOpusReader.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
var
  avail, want, i: ma_uint64;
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
  src := @FPcm[FCursor * FChannels];
  dst := PSingle(aDst);
  for i := 0 to NativeUInt(want) * NativeUInt(FChannels) - 1 do
    dst[i] := src[i];
  Inc(FCursor, want);
  aFramesRead := want;
  Result := MA_SUCCESS;
end;

function TmaOpusReader.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  if aFrameIndex > FTotalFrames then
    Exit(MA_INVALID_ARGS);
  FCursor := aFrameIndex;
  Result := MA_SUCCESS;
end;

function TmaOpusReader.NativeFormat: ma_format;
begin
  Result := ma_format_f32;
end;

function TmaOpusReader.NativeChannels: ma_uint32;
begin
  Result := FChannels;
end;

function TmaOpusReader.NativeSampleRate: ma_uint32;
begin
  Result := FSampleRate;
end;

function TmaOpusReader.LengthInPcmFrames: ma_uint64;
begin
  Result := FTotalFrames;
end;

function TmaOpusReader.CursorInPcmFrames: ma_uint64;
begin
  Result := FCursor;
end;

end.
