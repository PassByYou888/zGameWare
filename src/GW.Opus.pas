unit GW.Opus;

// Opus public facade: packet parsing, decoder wrapper and WAV helpers.
// The codec implements the CELT-only subset of RFC 6716 (Opus TOC configs
// 16..31) at 48 kHz. SILK and hybrid packets are reported as unsupported.

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Classes, Z.Core, GW.Opus.Types, GW.Opus.CeltDecoder, GW.Opus.CeltEncoder;

const
  OPUS_APPLICATION_VOIP = 2048;
  OPUS_APPLICATION_AUDIO = 2049;
  OPUS_APPLICATION_RESTRICTED_LOWDELAY = 2051;

type
  TPcmArray = TSingleArray;

// Parse an Opus packet (RFC 6716 section 3.2). Frames point into Data.
function OpusPacketParse(const Data: PByte; len: LongInt;
  out toc: Byte; out Frames: array of PByte; out Sizes: array of LongInt;
  out Count, PayloadOffset: LongInt): LongInt;

function OpusSamplesPerFrame(toc: Byte; Fs: LongInt): LongInt;

type
  TOpusDecoder = class
  public
    Fs: LongInt;
    Channels: LongInt;
    Cel: TCeltDecoder;
    LastFrameSize: LongInt;
    LastBandwidth: LongInt;
    LastStereo: Boolean;
    constructor Create(AFs, AChannels: LongInt);
    destructor Destroy; override;
    // Decode one Opus packet. Returns number of samples per channel
    // (frames * frame duration), or a negative OPUS_* error code.
    function Decode(const Packet: PByte; len: LongInt; var pcm: TPcmArray): LongInt;
    // Conceal a lost packet of FrameSize samples per channel.
    function DecodeLost(FrameSize: LongInt; var pcm: TPcmArray): LongInt;
  end;

type
  TOpusEncoder = class
  public
    Fs: LongInt;
    Channels: LongInt;
    Bitrate: LongInt;
    FrameSamples: LongInt;
    Bandwidth: LongInt;
    Cel: TCeltEncoder;
    constructor Create(AFs, AChannels, ABitrate: LongInt;
      ABandwidth: LongInt = OPUS_BANDWIDTH_FULLBAND);
    destructor Destroy; override;
    procedure Reset;
    // Encode one frame (FrameSamples * Channels floats, interleaved).
    // Returns the packet length in bytes, or a negative OPUS_* error code.
    function Encode(const pcm: TPcmArray; var packet: GW.Opus.Types.TByteArray): LongInt;
  end;

// WAV / raw helpers: interleaved 48 kHz float samples in [-1, 1].
// TCore_Stream is the primary interface; every stream routine reads from the
// stream's current position to its end (or writes at the current position).
function LoadWavStream(Stream: TCore_Stream; out SampleRate, Channels: LongInt;
  var Samples: TPcmArray): Boolean;
function SaveWavPcm16Stream(Stream: TCore_Stream; SampleRate, Channels: LongInt;
  const Samples: TPcmArray): Boolean;
function SaveRawF32Stream(Stream: TCore_Stream; const Samples: TPcmArray): Boolean;
function LoadRawF32Stream(Stream: TCore_Stream; var Samples: TPcmArray): Boolean;

// File helpers. They only open a TCore_FileStream and call the stream helpers.
function LoadWavFile(const FileName: string; out SampleRate, Channels: LongInt;
  var Samples: TPcmArray): Boolean;
function SaveWavPcm16File(const FileName: string; SampleRate, Channels: LongInt;
  const Samples: TPcmArray): Boolean;
function SaveRawF32File(const FileName: string; const Samples: TPcmArray): Boolean;
function LoadRawF32File(const FileName: string; var Samples: TPcmArray): Boolean;

implementation

uses
  SysUtils, Math;

function PtrAdd(P: PByte; Offset: LongInt): PByte; inline;
begin
  Result := PByte(NativeUInt(P) + NativeUInt(Offset));
end;

function parse_size(const data: PByte; len: LongInt; off: LongInt; out size: LongInt): LongInt;
var
  b0, b1: LongInt;
begin
  size := -1;
  if len < 1 then Exit(-1);
  b0 := data[off];
  if b0 < 252 then
  begin
    size := b0;
    Exit(1);
  end;
  if len < 2 then Exit(-1);
  b1 := data[off + 1];
  size := b1 * 4 + b0;
  Result := 2;
end;

function OpusSamplesPerFrame(toc: Byte; Fs: LongInt): LongInt;
var
  config: LongInt;
  ms2: LongInt; // frame duration in tenths of ms
begin
  config := toc shr 3;
  if config >= 16 then
  begin
    // CELT-only: 2.5, 5, 10, 20 ms
    ms2 := 25 shl (config and 3);
  end
  else if config >= 12 then
  begin
    // Hybrid: configs 12,13 -> 10,20 ms; 14,15 -> 10,20 ms
    if (config and 1) = 0 then ms2 := 100 else ms2 := 200;
  end
  else
  begin
    // SILK: configs 0..11, durations 10,20,40,60 ms
    case config and 3 of
      0: ms2 := 100;
      1: ms2 := 200;
      2: ms2 := 400;
    else
      ms2 := 600;
    end;
  end;
  Result := (Fs * ms2) div 10000;
end;

function OpusPacketParse(const Data: PByte; len: LongInt;
  out toc: Byte; out Frames: array of PByte; out Sizes: array of LongInt;
  out Count, PayloadOffset: LongInt): LongInt;
var
  pos, remaining, i, bytes, countL, lastSize, pad, b, tmp, samplesPerFrame: LongInt;
  ch: Byte;
  cbr: Boolean;
  sz: LongInt;
begin
  Count := 0;
  PayloadOffset := 0;
  toc := 0;
  if (len <= 0) or (Data = nil) then Exit(OPUS_INVALID_PACKET);
  toc := Data[0];
  samplesPerFrame := OpusSamplesPerFrame(toc, 48000);
  pos := 1;
  remaining := len - 1;
  cbr := False;
  lastSize := remaining;
  case toc and 3 of
    0: countL := 1;
    1:
      begin
        countL := 2;
        cbr := True;
        if (remaining and 1) <> 0 then Exit(OPUS_INVALID_PACKET);
        lastSize := remaining div 2;
        sz := lastSize;
        if Length(Sizes) > 0 then Sizes[0] := sz;
      end;
    2:
      begin
        countL := 2;
        bytes := parse_size(Data, remaining, pos, sz);
        if bytes < 0 then Exit(OPUS_INVALID_PACKET);
        remaining := remaining - bytes;
        if (sz < 0) or (sz > remaining) then Exit(OPUS_INVALID_PACKET);
        pos := pos + bytes;
        if Length(Sizes) > 0 then Sizes[0] := sz;
        lastSize := remaining - sz;
      end;
  else
    begin
      if remaining < 1 then Exit(OPUS_INVALID_PACKET);
      ch := Data[pos];
      Inc(pos);
      Dec(remaining);
      countL := ch and $3F;
      if (countL <= 0) or (samplesPerFrame * countL > 5760) then
        Exit(OPUS_INVALID_PACKET);
      pad := 0;
      if (ch and $40) <> 0 then
      begin
        repeat
          if remaining <= 0 then Exit(OPUS_INVALID_PACKET);
          b := Data[pos];
          Inc(pos);
          Dec(remaining);
          if b = 255 then tmp := 254 else tmp := b;
          Dec(remaining, tmp);
          Inc(pad, tmp);
        until b <> 255;
      end;
      if remaining < 0 then Exit(OPUS_INVALID_PACKET);
      cbr := (ch and $80) = 0;
      if not cbr then
      begin
        lastSize := remaining;
        for i := 0 to countL - 2 do
        begin
          bytes := parse_size(Data, remaining, pos, sz);
          if bytes < 0 then Exit(OPUS_INVALID_PACKET);
          remaining := remaining - bytes;
          if (sz < 0) or (sz > remaining) then Exit(OPUS_INVALID_PACKET);
          pos := pos + bytes;
          if i < Length(Sizes) then Sizes[i] := sz;
          lastSize := lastSize - bytes - sz;
        end;
        if lastSize < 0 then Exit(OPUS_INVALID_PACKET);
      end
      else
      begin
        if countL = 0 then Exit(OPUS_INVALID_PACKET);
        lastSize := remaining div countL;
        if lastSize * countL <> remaining then Exit(OPUS_INVALID_PACKET);
        for i := 0 to countL - 2 do
          if i < Length(Sizes) then Sizes[i] := lastSize;
      end;
    end;
  end;
  if lastSize > 1275 then Exit(OPUS_INVALID_PACKET);
  if countL - 1 < Length(Sizes) then Sizes[countL - 1] := lastSize;
  PayloadOffset := pos;
  for i := 0 to countL - 1 do
  begin
    if i < Length(Frames) then Frames[i] := PtrAdd(Data, pos);
    if i < Length(Sizes) then
      Inc(pos, Sizes[i])
    else
      Break;
  end;
  Count := countL;
  Result := OPUS_OK;
end;

// ---------------- TOpusDecoder ----------------

constructor TOpusDecoder.Create(AFs, AChannels: LongInt);
begin
  inherited Create;
  Fs := AFs;
  Channels := AChannels;
  LastFrameSize := 0;
  LastBandwidth := OPUS_BANDWIDTH_FULLBAND;
  LastStereo := AChannels = 2;
  Cel := TCeltDecoder.Create(AChannels);
end;

destructor TOpusDecoder.Destroy;
begin
  Cel.Free;
  inherited Destroy;
end;

function TOpusDecoder.Decode(const Packet: PByte; len: LongInt; var pcm: TPcmArray): LongInt;
var
  toc: Byte;
  frames: array[0..47] of PByte;
  sizes: array[0..47] of LongInt;
  count, payloadOffset, i, cfg, bw, fsamp, ret, pos, nch, total: LongInt;
  tmpPcm: TSingleArray;
begin
  if len = 0 then Exit(DecodeLost(960, pcm));
  if Packet = nil then Exit(OPUS_BAD_ARG);
  ret := OpusPacketParse(Packet, len, toc, frames, sizes, count, payloadOffset);
  if ret <> OPUS_OK then Exit(ret);
  cfg := toc shr 3;
  if cfg < 16 then
    Exit(OPUS_UNIMPLEMENTED); // SILK / hybrid not implemented
  case cfg shr 2 of
    4: begin bw := OPUS_BANDWIDTH_NARROWBAND; Cel.endBand := 13; end;
    5: begin bw := OPUS_BANDWIDTH_WIDEBAND; Cel.endBand := 17; end;
    6: begin bw := OPUS_BANDWIDTH_SUPERWIDEBAND; Cel.endBand := 19; end;
  else
    begin bw := OPUS_BANDWIDTH_FULLBAND; Cel.endBand := 21; end;
  end;
  LastBandwidth := bw;
  LastStereo := ((toc shr 2) and 1) <> 0;
  if LastStereo then Cel.stream_channels := 2 else Cel.stream_channels := 1;
  fsamp := 120 shl (cfg and 3);
  LastFrameSize := fsamp;
  nch := Channels;
  total := fsamp * count;
  SetLength(pcm, total * nch);
  pos := 0;
  for i := 0 to count - 1 do
  begin
    ret := Cel.Decode(frames[i], sizes[i], fsamp, tmpPcm);
    if ret < 0 then
    begin
      SetLength(pcm, 0);
      Exit(ret);
    end;
    if (ret > 0) and (nch > 0) then
      CopyPtr(@tmpPcm[0], @pcm[pos * nch], ret * nch * SizeOf(Single));
    Inc(pos, fsamp);
  end;
  Result := total;
end;

function TOpusDecoder.DecodeLost(FrameSize: LongInt; var pcm: TPcmArray): LongInt;
var
  tmp: TSingleArray;
begin
  Result := Cel.DecodeLost(FrameSize, tmp);
  if Result >= 0 then
  begin
    SetLength(pcm, Length(tmp));
    if Length(tmp) > 0 then
      CopyPtr(@tmp[0], @pcm[0], Length(tmp) * SizeOf(Single));
  end;
end;

// ---------------- TOpusEncoder ----------------

constructor TOpusEncoder.Create(AFs, AChannels, ABitrate: LongInt;
  ABandwidth: LongInt);
begin
  inherited Create;
  Fs := AFs;
  Channels := AChannels;
  Bitrate := ABitrate;
  Bandwidth := ABandwidth;
  FrameSamples := 960;
  Cel := TCeltEncoder.Create(Fs, AChannels);
end;

destructor TOpusEncoder.Destroy;
begin
  Cel.Free;
  inherited Destroy;
end;

procedure TOpusEncoder.Reset;
begin
  Cel.Reset;
end;

function TOpusEncoder.Encode(const pcm: TPcmArray; var packet: GW.Opus.Types.TByteArray): LongInt;
var
  LMv, bwBase, config, totalBytes, payloadBytes, ret: LongInt;
  toc: Byte;
  payload: GW.Opus.Types.TByteArray;
begin
  if (FrameSamples <> 120) and (FrameSamples <> 240) and
     (FrameSamples <> 480) and (FrameSamples <> 960) then
    Exit(OPUS_BAD_ARG);
  LMv := 0;
  while (120 shl LMv) <> FrameSamples do Inc(LMv);
  case Bandwidth of
    OPUS_BANDWIDTH_NARROWBAND: begin bwBase := 16; Cel.EndBand := 13; end;
    OPUS_BANDWIDTH_MEDIUMBAND, OPUS_BANDWIDTH_WIDEBAND:
      begin bwBase := 20; Cel.EndBand := 17; end;
    OPUS_BANDWIDTH_SUPERWIDEBAND: begin bwBase := 24; Cel.EndBand := 19; end;
  else
    begin bwBase := 28; Cel.EndBand := 21; end;
  end;
  config := bwBase + LMv;
  toc := Byte((config shl 3) or (Ord(Channels = 2) shl 2));
  totalBytes := (Bitrate * FrameSamples + 4 * 48000) div (8 * 48000);
  if totalBytes < 3 then totalBytes := 3;
  if totalBytes > 1275 then totalBytes := 1275;
  payloadBytes := totalBytes - 1;
  if payloadBytes < 2 then payloadBytes := 2;
  totalBytes := payloadBytes + 1;
  SetLength(payload, payloadBytes);
  ret := Cel.EncodeFrame(pcm, LMv, payloadBytes, payload);
  if ret < 0 then Exit(ret);
  SetLength(packet, totalBytes);
  packet[0] := toc;
  CopyPtr(@payload[0], @packet[1], payloadBytes);
  Result := totalBytes;
end;

// ---------------- WAV / raw helpers ----------------

function LoadWavStream(Stream: TCore_Stream; out SampleRate, Channels: LongInt;
  var Samples: TPcmArray): Boolean;
var
  ms: TCore_MemoryStream;
  buf: array[0..8191] of Byte;
  got, mSize: LongInt;
  riff, wave, chunkId: array[0..3] of AnsiChar;
  chunkSize, fmtTag, bits, dataSize, blockAlign: LongInt;
  pos, nSamples, i: LongInt;
  raw: PByte;
  v: SmallInt;
  fv: Single;
begin
  Result := False;
  SampleRate := 0;
  Channels := 0;
  SetLength(Samples, 0);
  if Stream = nil then Exit;
  ms := TCore_MemoryStream.Create;
  try
    try
      // Read from the current stream position so memory streams and sockets
      // can be passed as well as TCore_FileStream.
      repeat
        got := Stream.Read(buf[0], SizeOf(buf));
        if got > 0 then ms.WriteBuffer(buf[0], got);
      until got <= 0;
      if ms.Size < 44 then Exit;
      if ms.Size > High(LongInt) then Exit;
      mSize := LongInt(ms.Size);
      raw := PByte(ms.Memory);
      CopyPtr(raw, @riff, 4);
      CopyPtr(raw + 8, @wave, 4);
      if (riff <> 'RIFF') or (wave <> 'WAVE') then Exit;
      pos := 12;
      fmtTag := 0;
      bits := 0;
      Channels := 0;
      SampleRate := 0;
      dataSize := 0;
      blockAlign := 0;
      while pos + 8 <= mSize do
      begin
        CopyPtr(raw + pos, @chunkId, 4);
        chunkSize := PLongInt(raw + pos + 4)^;
        Inc(pos, 8);
        if chunkId = 'fmt ' then
        begin
          fmtTag := PWord(raw + pos)^;
          Channels := PWord(raw + pos + 2)^;
          SampleRate := PLongInt(raw + pos + 4)^;
          blockAlign := PWord(raw + pos + 12)^;
          bits := PWord(raw + pos + 14)^;
        end
        else if chunkId = 'data' then
        begin
          dataSize := chunkSize;
          if (dataSize < 0) or (pos + dataSize > mSize) then dataSize := mSize - pos;
          Break;
        end;
        if chunkSize < 0 then Exit;
        Inc(pos, chunkSize + (chunkSize and 1));
      end;
      if (Channels < 1) or (dataSize <= 0) or (blockAlign <= 0) then Exit;
      if (fmtTag = 1) and (bits = 16) then
      begin
        nSamples := dataSize div 2;
        SetLength(Samples, nSamples);
        for i := 0 to nSamples - 1 do
        begin
          CopyPtr(raw + pos + i * 2, @v, 2);
          Samples[i] := v / 32768.0;
        end;
      end
      else if (fmtTag = 3) and (bits = 32) then
      begin
        nSamples := dataSize div 4;
        SetLength(Samples, nSamples);
        for i := 0 to nSamples - 1 do
        begin
          CopyPtr(raw + pos + i * 4, @fv, 4);
          Samples[i] := fv;
        end;
      end
      else
        Exit;
      if Channels < 1 then Exit;
      if (SampleRate < 8000) or (SampleRate > 192000) then Exit;
      Result := True;
    except
      Result := False;
    end;
  finally
    ms.Free;
  end;
end;

function LoadWavFile(const FileName: string; out SampleRate, Channels: LongInt;
  var Samples: TPcmArray): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  SampleRate := 0;
  Channels := 0;
  SetLength(Samples, 0);
  if not FileExists(FileName) then Exit;
  try
    fs := TCore_FileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      Result := LoadWavStream(fs, SampleRate, Channels, Samples);
    finally
      fs.Free;
    end;
  except
    Result := False;
  end;
end;

function SaveWavPcm16Stream(Stream: TCore_Stream; SampleRate, Channels: LongInt;
  const Samples: TPcmArray): Boolean;
var
  nSamples, dataBytes, riffSize: LongInt;
  v: SmallInt;
  i: LongInt;
  s: Single;
  hdr: array[0..43] of Byte;
  buf: array of SmallInt;
begin
  Result := False;
  if (Stream = nil) or (Channels < 1) or (SampleRate < 1) then Exit;
  try
    nSamples := Length(Samples);
    if Int64(nSamples) * 2 > High(LongInt) - 36 then Exit;
    dataBytes := nSamples * 2;
    riffSize := 36 + dataBytes;
    FillChar(hdr, SizeOf(hdr), 0);
    CopyPtr(PAnsiChar('RIFF'), @hdr[0], 4);
    PLongInt(@hdr[4])^ := riffSize;
    CopyPtr(PAnsiChar('WAVE'), @hdr[8], 4);
    CopyPtr(PAnsiChar('fmt '), @hdr[12], 4);
    PLongInt(@hdr[16])^ := 16;
    PWord(@hdr[20])^ := 1; // PCM
    PWord(@hdr[22])^ := Channels;
    PLongInt(@hdr[24])^ := SampleRate;
    PLongInt(@hdr[28])^ := SampleRate * Channels * 2;
    PWord(@hdr[32])^ := Channels * 2;
    PWord(@hdr[34])^ := 16;
    CopyPtr(PAnsiChar('data'), @hdr[36], 4);
    PLongInt(@hdr[40])^ := dataBytes;
    Stream.WriteBuffer(hdr, 44);
    if nSamples > 0 then
    begin
      SetLength(buf, nSamples);
      for i := 0 to nSamples - 1 do
      begin
        s := Samples[i];
        if s > 0.999969 then s := 0.999969
        else if s < -1.0 then s := -1.0;
        v := Round(s * 32767.0);
        buf[i] := v;
      end;
      Stream.WriteBuffer(buf[0], dataBytes);
    end;
    Result := True;
  except
    Result := False;
  end;
end;

function SaveWavPcm16File(const FileName: string; SampleRate, Channels: LongInt;
  const Samples: TPcmArray): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  try
    fs := TCore_FileStream.Create(FileName, fmCreate);
    try
      Result := SaveWavPcm16Stream(fs, SampleRate, Channels, Samples);
    finally
      fs.Free;
    end;
  except
    Result := False;
  end;
end;

function SaveRawF32Stream(Stream: TCore_Stream; const Samples: TPcmArray): Boolean;
begin
  Result := False;
  if Stream = nil then Exit;
  try
    if Length(Samples) > 0 then
      Stream.WriteBuffer(Samples[0], Length(Samples) * SizeOf(Single));
    Result := True;
  except
    Result := False;
  end;
end;

function SaveRawF32File(const FileName: string; const Samples: TPcmArray): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  try
    fs := TCore_FileStream.Create(FileName, fmCreate);
    try
      Result := SaveRawF32Stream(fs, Samples);
    finally
      fs.Free;
    end;
  except
    Result := False;
  end;
end;

function LoadRawF32Stream(Stream: TCore_Stream; var Samples: TPcmArray): Boolean;
var
  ms: TCore_MemoryStream;
  buf: array[0..8191] of Byte;
  got, n: LongInt;
begin
  Result := False;
  SetLength(Samples, 0);
  if Stream = nil then Exit;
  ms := TCore_MemoryStream.Create;
  try
    try
      repeat
        got := Stream.Read(buf[0], SizeOf(buf));
        if got > 0 then ms.WriteBuffer(buf[0], got);
      until got <= 0;
      if ms.Size > High(LongInt) then Exit;
      n := LongInt(ms.Size) div SizeOf(Single);
      SetLength(Samples, n);
      if n > 0 then
      begin
        ms.Position := 0;
        ms.ReadBuffer(Samples[0], n * SizeOf(Single));
      end;
      Result := True;
    except
      Result := False;
    end;
  finally
    ms.Free;
  end;
end;

function LoadRawF32File(const FileName: string; var Samples: TPcmArray): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  SetLength(Samples, 0);
  if not FileExists(FileName) then Exit;
  try
    fs := TCore_FileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      Result := LoadRawF32Stream(fs, Samples);
    finally
      fs.Free;
    end;
  except
    Result := False;
  end;
end;

end.
