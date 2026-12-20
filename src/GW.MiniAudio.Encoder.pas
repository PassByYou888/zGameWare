{ ****************************************************************************** }
{ * Z.MiniAudio.Encoder                                                     * }
{ * ------------------------------------------------------------------------ * }
{ * Unified encoder facade (the Pascal counterpart of ma_encoder).           * }
{ *                                                                          * }
{ * Supported encoders:                                                      * }
{ *   - WAV:  PCM u8/s16/s24/s32 and IEEE float32                            * }
{ *   - FLAC: through X:\flac (Z.FLAC.Encoder, levels 0..8)                  * }
{ *   - AAC:  ADTS AAC-LC through X:\aac                                     * }
{ *   - MP3:  MPEG-1 Layer III through X:\mp3                                * }
{ *   - Opus: Ogg Opus through X:\opus (48 kHz, CELT-only encoder)            * }
{ *                                                                          * }
{ * All codec libraries are accessed through their TCore_Stream APIs.         * }
{ ****************************************************************************** }

unit GW.MiniAudio.Encoder;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{$POINTERMATH ON}

interface

uses
  SysUtils, Classes,
  Z.Core,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.Wav,
  GW.MiniAudio.Flac,
  GW.MiniAudio.Mp3,
  GW.MiniAudio.AAC,
  GW.MiniAudio.Opus;

type
  TmaEncoder = class
  private
    FStream: TCore_Stream;
    FOwnsStream: Boolean;
    FWav: TWavWriter;
    FFlac: TmaFlacEncoder;
    FAac: TmaAacEncoder;
    FMp3: TmaMp3Encoder;
    FOpus: TmaOpusOggEncoder;
    FScratch: TCore_MemoryStream;
    FFormat: ma_format;
    FChannels: ma_uint32;
    FSampleRate: ma_uint32;
    FEncoding: ma_encoding_format;
    FBitsPerSample: Integer;
    FLastError: string;
    FFinalized: Boolean;
    FPendingMp3: TmaSingleArray;
    FPendingMp3Frames: Integer;
    function ConvertInputToF32 (aSrc: Pointer; aFrameCount: Integer;
      out aPcm: TmaSingleArray): Boolean;
    function AppendScratch: Boolean;
    procedure EmitMp3Pending (aFrames: Integer);
    constructor CreateInternal;
  public
    destructor Destroy; override;

    class function InitFile (const aFileName: string;
      const aConfig: ma_encoder_config;
      out aEncoder: TmaEncoder): ma_result;
    class function InitStream (aStream: TCore_Stream; aOwnsStream: Boolean;
      const aConfig: ma_encoder_config;
      out aEncoder: TmaEncoder): ma_result;

    function WritePcmFrames (aSrc: Pointer; aFrameCount: ma_uint64;
      out aFramesWritten: ma_uint64): ma_result;
    procedure Finalize;

    property Format: ma_format read FFormat;
    property Channels: ma_uint32 read FChannels;
    property SampleRate: ma_uint32 read FSampleRate;
    property EncodingFormat: ma_encoding_format read FEncoding;
    property LastError: string read FLastError;
  end;

function ma_encoder_config_init (aFormat: ma_format; aChannels,
  aSampleRate: ma_uint32): ma_encoder_config;

implementation

const
  Mp3Bitrates: array [0 .. 13] of Integer =
    (32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320);

function NearestMp3Bitrate (aWanted: Integer): Integer;
var
  i, best: Integer;
begin
  if aWanted <= 0 then
    aWanted := 128;
  best := Mp3Bitrates[0];
  for i := 0 to High(Mp3Bitrates) do
    if Abs(Mp3Bitrates[i] - aWanted) < Abs(best - aWanted) then
      best := Mp3Bitrates[i];
  Result := best;
end;

procedure ConvertInputToF32Impl (aSrc: Pointer; aFrameCount: Integer;
  aFormat: ma_format; aChannels: Integer; out aOut: TmaSingleArray);
var
  count, i: Integer;
  p: PByte;
  v16: SmallInt;
  v24: Integer;
  v32: Int32;
  w32: LongWord;
begin
  count := aFrameCount * aChannels;
  SetLength(aOut, count);
  if count = 0 then
    Exit;
  p := PByte(aSrc);
  case aFormat of
    ma_format_f32:
      CopyPtr(aSrc, @aOut[0], count * SizeOf(Single));
    ma_format_u8:
      for i := 0 to count - 1 do
        begin
          aOut[i] := (Integer(p[i]) - 128) / 128.0;
        end;
    ma_format_s16:
      for i := 0 to count - 1 do
        begin
          v16 := SmallInt(Integer(p^) or (Integer((p + 1)^) shl 8));
          aOut[i] := v16 / 32768.0;
          Inc(p, 2);
        end;
    ma_format_s24:
      for i := 0 to count - 1 do
        begin
          v24 := Integer(p^) or (Integer((p + 1)^) shl 8) or
            (Integer((p + 2)^) shl 16);
          if (v24 and $00800000) <> 0 then
            v24 := v24 - $01000000;
          aOut[i] := v24 / 8388608.0;
          Inc(p, 3);
        end;
    ma_format_s32:
      for i := 0 to count - 1 do
        begin
          w32 := LongWord(p^) or (LongWord((p + 1)^) shl 8) or
            (LongWord((p + 2)^) shl 16) or (LongWord((p + 3)^) shl 24);
          v32 := Int32(w32);
          aOut[i] := v32 / 2147483648.0;
          Inc(p, 4);
        end;
  else
    begin
      for i := 0 to count - 1 do
        aOut[i] := 0;
    end;
  end;
end;

function ma_encoder_config_init (aFormat: ma_format; aChannels,
  aSampleRate: ma_uint32): ma_encoder_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.EncodingFormat := ma_encoding_format_wav;
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.BitrateKbps := 128;
  Result.BitsPerSample := 16;
  Result.CompressionLevel := 5;
  Result.BlockSize := 4096;
  Result.FrameSamples := 960;
  Result.OpusBandwidth := 1105; { OPUS_BANDWIDTH_FULLBAND }
  Result.OpusPreSkip := 120;
  Result.WriteVorbisComment := False;
end;

constructor TmaEncoder.CreateInternal;
begin
  inherited Create;
  FEncoding := ma_encoding_format_unknown;
end;

destructor TmaEncoder.Destroy;
begin
  try
    if (not FFinalized) and (FEncoding <> ma_encoding_format_unknown) then
      Finalize;
  except
    { Destructors must not propagate codec finalization errors. }
  end;
  FScratch.Free;
  FOpus.Free;
  FMp3.Free;
  FAac.Free;
  FFlac.Free;
  FWav.Free;
  if FOwnsStream then
    FStream.Free;
  inherited Destroy;
end;

class function TmaEncoder.InitFile (const aFileName: string;
  const aConfig: ma_encoder_config;
  out aEncoder: TmaEncoder): ma_result;
var
  stream: TCore_FileStream;
begin
  aEncoder := nil;
  if (aConfig.Channels = 0) or (aConfig.SampleRate = 0) then
    Exit(MA_INVALID_ARGS);
  try
    stream := TCore_FileStream.Create(aFileName, fmCreate or fmShareExclusive);
  except
    Exit(MA_IO_ERROR);
  end;
  Result := InitStream(stream, True, aConfig, aEncoder);
  if Result <> MA_SUCCESS then
    stream.Free;
end;

class function TmaEncoder.InitStream (aStream: TCore_Stream; aOwnsStream: Boolean;
  const aConfig: ma_encoder_config; out aEncoder: TmaEncoder): ma_result;
var
  enc: TmaEncoder;
  fmt: ma_format;
  bits, blockSize, compression, bitrate, frameSamples, bandwidth, preSkip: Integer;
  mp3Cfg: TmaMp3EncoderConfig;
  err: string;
begin
  aEncoder := nil;
  if (aStream = nil) or (aConfig.Channels = 0) or (aConfig.SampleRate = 0) then
    Exit(MA_INVALID_ARGS);

  fmt := aConfig.Format;
  if fmt = ma_format_unknown then
    fmt := ma_format_s16;
  enc := TmaEncoder.CreateInternal;
  enc.FStream := aStream;
  { Ownership only transfers after a successful open. On failure the caller
    releases the stream, avoiding a double free in InitFile/InitStream. }
  enc.FOwnsStream := False;
  enc.FFormat := fmt;
  enc.FChannels := aConfig.Channels;
  enc.FSampleRate := aConfig.SampleRate;
  enc.FEncoding := aConfig.EncodingFormat;
  enc.FBitsPerSample := 16;

  try
    case aConfig.EncodingFormat of
      ma_encoding_format_wav:
        begin
          if not (fmt in [ma_format_u8, ma_format_s16, ma_format_s24,
            ma_format_s32, ma_format_f32]) then
            begin
              enc.Free;
              Exit(MA_INVALID_ARGS);
            end;
          enc.FWav := TWavWriter.Create(aStream, fmt, aConfig.Channels,
            aConfig.SampleRate, False);
        end;

      ma_encoding_format_flac:
        begin
          bits := aConfig.BitsPerSample;
          if bits = 0 then bits := 16;
          if (bits <> 8) and (bits <> 16) and (bits <> 24) then
            begin
              enc.Free;
              Exit(MA_INVALID_ARGS);
            end;
          blockSize := aConfig.BlockSize;
          if blockSize = 0 then blockSize := 4096;
          compression := aConfig.CompressionLevel;
          if (compression < 0) or (compression > 8) then compression := 5;
          enc.FBitsPerSample := bits;
          enc.FFlac := TmaFlacEncoder.Create(aStream);
          if not enc.FFlac.WriteHeader(aConfig.SampleRate, aConfig.Channels,
            bits, blockSize, compression, aConfig.WriteVorbisComment,
            'Z.MiniAudio') then
            begin
              err := enc.FFlac.LastError;
              enc.Free;
              aEncoder := nil;
              if err <> '' then
                ma_log.Write(ma_log_level_error, 'FLAC encoder open failed: ' + err);
              Exit(MA_INVALID_FILE);
            end;
        end;

      ma_encoding_format_aac:
        begin
          bitrate := aConfig.BitrateKbps;
          if bitrate = 0 then bitrate := 128;
          enc.FAac := TmaAacEncoder.Create(aConfig.SampleRate,
            aConfig.Channels, bitrate);
          if (enc.FAac = nil) or (not enc.FAac.IsValid) then
            begin
              err := enc.FAac.ErrorMessage;
              enc.Free;
              if err <> '' then
                ma_log.Write(ma_log_level_error, 'AAC encoder open failed: ' + err);
              Exit(MA_INVALID_ARGS);
            end;
          enc.FScratch := TCore_MemoryStream.Create;
        end;

      ma_encoding_format_mp3:
        begin
          bitrate := NearestMp3Bitrate(aConfig.BitrateKbps);
          FillChar(mp3Cfg, SizeOf(mp3Cfg), 0);
          mp3Cfg.SampleRate := aConfig.SampleRate;
          mp3Cfg.Channels := aConfig.Channels;
          mp3Cfg.BitrateKbps := bitrate;
          mp3Cfg.WriteInfoFrame := False;
          mp3Cfg.VbrTargetSnr := 0;
          enc.FMp3 := TmaMp3Encoder.Create(mp3Cfg, err);
          if (enc.FMp3 = nil) or (not enc.FMp3.IsValid) then
            begin
              enc.Free;
              if err <> '' then
                ma_log.Write(ma_log_level_error, 'MP3 encoder open failed: ' + err);
              Exit(MA_INVALID_ARGS);
            end;
          enc.FPendingMp3Frames := 0;
          SetLength(enc.FPendingMp3, 0);
        end;

      ma_encoding_format_opus:
        begin
          if (aConfig.SampleRate <> 48000) or (aConfig.Channels < 1) or
            (aConfig.Channels > 2) then
            begin
              enc.Free;
              Exit(MA_INVALID_ARGS);
            end;
          bitrate := aConfig.BitrateKbps;
          if bitrate = 0 then bitrate := 128;
          frameSamples := aConfig.FrameSamples;
          if (frameSamples <> 120) and (frameSamples <> 240) and
            (frameSamples <> 480) and (frameSamples <> 960) then
            frameSamples := 960;
          bandwidth := aConfig.OpusBandwidth;
          if bandwidth <= 0 then bandwidth := 1105;
          preSkip := aConfig.OpusPreSkip;
          if preSkip = 0 then preSkip := 120;
          enc.FOpus := TmaOpusOggEncoder.Create(aStream, aConfig.Channels,
            bitrate * 1000, frameSamples, preSkip, bandwidth);
          if (enc.FOpus = nil) or (not enc.FOpus.HeaderOk) then
            begin
              enc.Free;
              Exit(MA_INVALID_FILE);
            end;
        end;
    else
      begin
        enc.Free;
        Exit(MA_NOT_IMPLEMENTED);
      end;
    end;
  except
    on e: Exception do
      begin
        ma_log.Write(ma_log_level_error, 'Encoder open failed: ' + e.Message);
        enc.Free;
        Exit(MA_INVALID_FILE);
      end;
  end;

  enc.FOwnsStream := aOwnsStream;
  aEncoder := enc;
  Result := MA_SUCCESS;
end;

function TmaEncoder.ConvertInputToF32 (aSrc: Pointer;
  aFrameCount: Integer; out aPcm: TmaSingleArray): Boolean;
begin
  aPcm := nil;
  if (aFrameCount <= 0) then
    Exit(True);
  if aSrc = nil then
    Exit(False);
  ConvertInputToF32Impl(aSrc, aFrameCount, FFormat, FChannels, aPcm);
  Result := True;
end;

function TmaEncoder.AppendScratch: Boolean;
var
  n: Integer;
begin
  Result := True;
  if (FScratch = nil) or (FScratch.Size <= 0) then
    Exit;
  n := Integer(FScratch.Size);
  FScratch.Position := 0;
  FStream.CopyFrom(FScratch, n);
  FScratch.Clear;
  FScratch.Position := 0;
end;

procedure TmaEncoder.EmitMp3Pending (aFrames: Integer);
var
  written: Integer;
begin
  if (FMp3 = nil) or (aFrames <= 0) then
    Exit;
  written := FMp3.EncodeAll(@FPendingMp3[0], aFrames, FStream);
  if written <> aFrames then
    FLastError := SysUtils.Format('MP3 encoder consumed %d of %d frames',
      [written, aFrames]);
end;

function TmaEncoder.WritePcmFrames (aSrc: Pointer; aFrameCount: ma_uint64;
  out aFramesWritten: ma_uint64): ma_result;
var
  pcm: TmaSingleArray;
  flacPcm: TmaFlacInt32Array;
  n, i, channels, bits: Integer;
  err: string;
  whole, oldCount, rem, ch: Integer;
  scale: Double;
  v: Double;
  written: Integer;
begin
  aFramesWritten := 0;
  if FEncoding = ma_encoding_format_unknown then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FFinalized then
    Exit(MA_INVALID_OPERATION);
  if aFrameCount > High(Integer) then
    Exit(MA_INVALID_ARGS);
  n := Integer(aFrameCount);
  if n = 0 then
    begin
      aFramesWritten := 0;
      Exit(MA_SUCCESS);
    end;
  if aSrc = nil then
    Exit(MA_INVALID_ARGS);

  if FEncoding = ma_encoding_format_wav then
    begin
      Result := FWav.WriteFrames(aSrc, aFrameCount, aFramesWritten);
      Exit;
    end;

  if not ConvertInputToF32(aSrc, n, pcm) then
    Exit(MA_INVALID_ARGS);
  channels := Integer(FChannels);

  case FEncoding of
    ma_encoding_format_flac:
      begin
        bits := FBitsPerSample;
        scale := (Int64(1) shl (bits - 1)) - 1;
        SetLength(flacPcm, n * channels);
        for i := 0 to n * channels - 1 do
          begin
            v := pcm[i];
            if v > 1.0 then v := 1.0 else if v < -1.0 then v := -1.0;
            flacPcm[i] := Int32(Round(v * scale));
          end;
        if not FFlac.WriteSamples(@flacPcm[0], n) then
          begin
            FLastError := 'FLAC encode failed: ' + FFlac.LastError;
            Exit(MA_ERROR);
          end;
        aFramesWritten := n;
        Result := MA_SUCCESS;
      end;

    ma_encoding_format_aac:
      begin
        if not FAac.EncodePcm(@pcm[0], n, FScratch, err) then
          begin
            FLastError := 'AAC encode failed: ' + err;
            Exit(MA_ERROR);
          end;
        if not AppendScratch then
          begin
            FLastError := 'failed to append encoded AAC bytes';
            Exit(MA_ERROR);
          end;
        aFramesWritten := n;
        Result := MA_SUCCESS;
      end;

    ma_encoding_format_mp3:
      begin
        oldCount := FPendingMp3Frames;
        SetLength(FPendingMp3, (oldCount + n) * channels);
        for i := 0 to n * channels - 1 do
          FPendingMp3[oldCount * channels + i] := pcm[i];
        FPendingMp3Frames := oldCount + n;
        whole := (FPendingMp3Frames div 1152) * 1152;
        if whole > 0 then
          begin
            EmitMp3Pending(whole);
            if FLastError <> '' then
              Exit(MA_ERROR);
            rem := FPendingMp3Frames - whole;
            if rem > 0 then
              for i := 0 to rem * channels - 1 do
                FPendingMp3[i] := FPendingMp3[whole * channels + i];
            FPendingMp3Frames := rem;
            if rem = 0 then
              SetLength(FPendingMp3, 0)
            else
              SetLength(FPendingMp3, rem * channels);
          end;
        aFramesWritten := n;
        Result := MA_SUCCESS;
      end;

    ma_encoding_format_opus:
      begin
        if not FOpus.WritePcm(@pcm[0], n, err) then
          begin
            FLastError := 'Opus encode failed: ' + err;
            Exit(MA_ERROR);
          end;
        aFramesWritten := n;
        Result := MA_SUCCESS;
      end;
  else
    Result := MA_NOT_IMPLEMENTED;
  end;
end;

procedure TmaEncoder.Finalize;
var
  err: string;
begin
  if FFinalized or (FEncoding = ma_encoding_format_unknown) then
    Exit;
  FFinalized := True;
  case FEncoding of
    ma_encoding_format_wav:
      if FWav <> nil then
        FWav.Finalize;
    ma_encoding_format_flac:
      if FFlac <> nil then
        if not FFlac.Finish then
          FLastError := 'FLAC finalize failed: ' + FFlac.LastError;
    ma_encoding_format_aac:
      if FAac <> nil then
        begin
          if FScratch = nil then
            FScratch := TCore_MemoryStream.Create;
          FScratch.Clear;
          FScratch.Position := 0;
          if not FAac.Finish(FScratch, err) then
            FLastError := 'AAC finalize failed: ' + err
          else if not AppendScratch then
            FLastError := 'failed to append final AAC bytes';
        end;
    ma_encoding_format_mp3:
      if FMp3 <> nil then
        begin
          if FPendingMp3Frames > 0 then
            begin
              EmitMp3Pending(FPendingMp3Frames);
              FPendingMp3Frames := 0;
              SetLength(FPendingMp3, 0);
            end;
        end;
    ma_encoding_format_opus:
      if FOpus <> nil then
        if not FOpus.Finish(err) then
          FLastError := 'Opus finalize failed: ' + err;
  end;
end;

end.
