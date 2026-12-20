{ ****************************************************************************** }
{ * Z.MiniAudio.Decoder                                                     * }
{ * ------------------------------------------------------------------------ * }
{ * Unified decoder facade (the Pascal counterpart of ma_decoder).            * }
{ *                                                                          * }
{ * The decoder always exposes the format requested in ma_decoder_config:     * }
{ * conversion of sample format, channel count and sample rate is handled     * }
{ * internally by TmaDataConverter, so callers never see the file's native    * }
{ * layout.                                                                  * }
{ *                                                                          * }
{ * Containers currently implemented: WAV (PCM / float / A-law / mu-law),     * }
{ * FLAC (through X:\flac), MP3 (MPEG-1/2/2.5 Layer I/II/III), AAC (ADTS/M4A * }
{ * through X:\aac) and Opus (Ogg Opus through X:\opus). Vorbis is still a    * }
{ * hook that returns MA_NOT_IMPLEMENTED.                                    * }
{ ****************************************************************************** }

unit GW.MiniAudio.Decoder;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Math,
  Z.Core,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.Convert,
  GW.MiniAudio.PcmSource,
  GW.MiniAudio.Wav,
  GW.MiniAudio.Flac,
  GW.MiniAudio.Mp3,
  GW.MiniAudio.AAC,
  GW.MiniAudio.Opus;

type
  TmaDecoder = class
  private
    FStream: TStream;
    FOwnsStream: Boolean;
    FSource: TmaPcmSource;
    FCodec: ma_encoding_format;
    FConverter: TmaDataConverter;
    FFormatIn, FFormatOut: ma_format;
    FChannelsIn, FChannelsOut: ma_uint32;
    FRateIn, FRateOut: ma_uint32;
    FSourceBuffer: PByte;
    FSourceCapacityFrames: ma_uint64;
    FSourceOffsetBytes: NativeUInt;   { start of unconsumed data }
    FSourceCountFrames: ma_uint64;    { unconsumed frames }
    FSourceBpf: ma_uint32;
    FOutBpf: ma_uint32;
    FAtEnd: Boolean;
    FAllocationCallbacks: ma_allocation_callbacks;
    procedure FreeSourceBuffer;
    function EnsureSourceCapacity (aFrames: ma_uint64): Boolean;
    procedure SetupOutput (const aConfig: ma_decoder_config);
  protected
    constructor CreateInternal;
  public
    destructor Destroy; override;

    class function InitFile (const aFileName: string; const aConfig: ma_decoder_config;
      out aDecoder: TmaDecoder): ma_result;
    class function InitMemory (aData: Pointer; aSizeInBytes: NativeUInt;
      const aConfig: ma_decoder_config; out aDecoder: TmaDecoder): ma_result;
    class function InitFromStream (aStream: TStream; const aConfig: ma_decoder_config;
      out aDecoder: TmaDecoder; const aSourceName: string): ma_result;

    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;

    function GetLengthInPcmFrames: ma_uint64;
    function GetCursorInPcmFrames: ma_uint64;
    function IsAtEnd: Boolean;

    property Format: ma_format read FFormatOut;
    property Channels: ma_uint32 read FChannelsOut;
    property SampleRate: ma_uint32 read FRateOut;
    property NativeFormat: ma_format read FFormatIn;
    property NativeChannels: ma_uint32 read FChannelsIn;
    property NativeSampleRate: ma_uint32 read FRateIn;
    property EncodingFormat: ma_encoding_format read FCodec;
  end;

{ Fills a decoder config with the library defaults: f32 output, native
  channel count and sample rate. }
function ma_decoder_config_init (aFormat: ma_format = ma_format_f32;
  aChannels: ma_uint32 = 0; aSampleRate: ma_uint32 = 0): ma_decoder_config;

implementation

function ma_decoder_config_init (aFormat: ma_format; aChannels: ma_uint32;
  aSampleRate: ma_uint32): ma_decoder_config;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.DitherMode := ma_dither_mode_none;
  Result.ChannelMixMode := ma_channel_mix_mode_simple;
  Result.ResampleAlgorithm := ma_resample_algorithm_linear;
end;

{ ---------------------------------------------------------------------- }
{ TmaDecoder                                                              }
{ ---------------------------------------------------------------------- }

constructor TmaDecoder.CreateInternal;
begin
  inherited Create;
  FCodec := ma_encoding_format_unknown;
end;

destructor TmaDecoder.Destroy;
begin
  FreeSourceBuffer;
  FConverter.Free;
  FSource.Free;
  if FOwnsStream then
    FStream.Free;
  inherited Destroy;
end;

procedure TmaDecoder.FreeSourceBuffer;
begin
  if FSourceBuffer <> nil then
  begin
    ma_free(FSourceBuffer, FAllocationCallbacks);
    FSourceBuffer := nil;
  end;
  FSourceCapacityFrames := 0;
end;

function TmaDecoder.EnsureSourceCapacity (aFrames: ma_uint64): Boolean;
var
  newCap: ma_uint64;
  p: Pointer;
begin
  if aFrames <= FSourceCapacityFrames then
    Exit(True);
  newCap := FSourceCapacityFrames;
  if newCap = 0 then
    newCap := 4096;
  while newCap < aFrames do
    newCap := newCap * 2;
  p := ma_realloc(FSourceBuffer, NativeUInt(newCap) * FSourceBpf, FAllocationCallbacks);
  if p = nil then
    Exit(False);
  FSourceBuffer := p;
  FSourceCapacityFrames := newCap;
  Result := True;
end;

{ Resolves the output format requested by the caller and creates the converter
  that hides any format, channel or rate change. }
procedure TmaDecoder.SetupOutput (const aConfig: ma_decoder_config);
begin
  if aConfig.Format = ma_format_unknown then
    FFormatOut := ma_format_f32
  else
    FFormatOut := aConfig.Format;
  if aConfig.Channels = 0 then
    FChannelsOut := FChannelsIn
  else
    FChannelsOut := aConfig.Channels;
  if aConfig.SampleRate = 0 then
    FRateOut := FRateIn
  else
    FRateOut := aConfig.SampleRate;

  FSourceBpf := ma_get_bytes_per_frame(FFormatIn, FChannelsIn);
  FOutBpf := ma_get_bytes_per_frame(FFormatOut, FChannelsOut);
  FConverter := TmaDataConverter.Create(FFormatIn, FFormatOut,
    FChannelsIn, FChannelsOut, FRateIn, FRateOut,
    aConfig.ChannelMixMode, aConfig.DitherMode);
end;

class function TmaDecoder.InitFile (const aFileName: string; const aConfig: ma_decoder_config;
  out aDecoder: TmaDecoder): ma_result;
var
  stream: TCore_FileStream;
begin
  aDecoder := nil;
  if not FileExists(aFileName) then
    Exit(MA_DOES_NOT_EXIST);
  try
    stream := TCore_FileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
  except
    Exit(MA_IO_ERROR);
  end;
  Result := InitFromStream(stream, aConfig, aDecoder, aFileName);
  if Result <> MA_SUCCESS then
    stream.Free;
end;

class function TmaDecoder.InitFromStream (aStream: TStream; const aConfig: ma_decoder_config;
  out aDecoder: TmaDecoder; const aSourceName: string): ma_result;
var
  d: TmaDecoder;
begin
  aDecoder := nil;
  d := TmaDecoder.CreateInternal;
  d.FStream := aStream;
  d.FOwnsStream := True;
  d.FAllocationCallbacks := aConfig.AllocationCallbacks;

  try
    if ma_wav_detect(aStream) then
    begin
      d.FSource := TWavReader.Create(aStream, False);
      d.FCodec := ma_encoding_format_wav;
    end
    else if ma_flac_detect(aStream) then
    begin
      d.FSource := TFlacReader.Create(aStream, False);
      d.FCodec := ma_encoding_format_flac;
    end
    else if ma_opus_detect(aStream) then
    begin
      d.FSource := TmaOpusReader.Create(aStream, False);
      d.FCodec := ma_encoding_format_opus;
    end
    else if ma_aac_detect(aStream) then
    begin
      d.FSource := TmaAacReader.Create(aStream, False);
      d.FCodec := ma_encoding_format_aac;
    end
    else if ma_mp3_detect(aStream) then
    begin
      d.FSource := TMp3Reader.CreateStream(aStream);
      d.FCodec := ma_encoding_format_mp3;
    end
    else
    begin
      ma_log.Write(ma_log_level_error, 'Unsupported container: ' + aSourceName);
      { The caller remains responsible for the input stream on failure. }
      d.FOwnsStream := False;
      d.Free;
      Exit(MA_NOT_IMPLEMENTED);
    end;
  except
    on e: Exception do
    begin
      ma_log.Write(ma_log_level_error, 'Decoder open failed: ' + e.Message);
      { The input stream belongs to the caller until a decoder opens
        successfully, so it must not be freed twice on failure. }
      d.FOwnsStream := False;
      d.Free;
      Exit(MA_INVALID_FILE);
    end;
  end;

  d.FFormatIn := d.FSource.NativeFormat;
  d.FChannelsIn := d.FSource.NativeChannels;
  d.FRateIn := d.FSource.NativeSampleRate;
  d.SetupOutput(aConfig);
  aDecoder := d;
  Result := MA_SUCCESS;
end;

class function TmaDecoder.InitMemory (aData: Pointer; aSizeInBytes: NativeUInt;
  const aConfig: ma_decoder_config; out aDecoder: TmaDecoder): ma_result;
var
  stream: TCore_MemoryStream;
begin
  aDecoder := nil;
  if (aData = nil) or (aSizeInBytes = 0) then
    Exit(MA_INVALID_ARGS);
  stream := TCore_MemoryStream.Create;
  stream.WriteBuffer(aData^, aSizeInBytes);
  stream.Position := 0;
  Result := InitFromStream(stream, aConfig, aDecoder, '<memory>');
  if Result <> MA_SUCCESS then
    stream.Free;
end;

function TmaDecoder.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result;
var
  remainingOut, producedTotal, produced, consumed: ma_uint64;
  srcFramesWanted, readNow: ma_uint64;
  offFrames: ma_uint64;
  dstPtr: PByte;
  iterations: Integer;
begin
  aFramesRead := 0;
  if aDst = nil then
    Exit(MA_INVALID_ARGS);
  if FConverter = nil then
    Exit(MA_DEVICE_NOT_INITIALIZED);
  if FAtEnd then
    Exit(MA_AT_END);

  remainingOut := aFrameCount;
  iterations := 0;
  while (remainingOut > 0) and (iterations < 4096) do
  begin
    Inc(iterations);
    if FSourceCountFrames = 0 then
    begin
      { Estimate how many source frames are needed to satisfy the remaining
        output. Two extra frames give the interpolator its right neighbour. }
      if (FRateOut = 0) then
        srcFramesWanted := remainingOut + 2
      else
        srcFramesWanted := ma_uint64(Ceil(remainingOut * (FRateIn / FRateOut))) + 2;
      if not EnsureSourceCapacity(srcFramesWanted + 4) then
        Exit(MA_OUT_OF_MEMORY);
      { A source may report MA_AT_END together with the last frames it had, so
        the frame count, not the result code, decides whether anything arrived. }
      FSource.ReadPcmFrames(FSourceBuffer, srcFramesWanted, readNow);
      FSourceOffsetBytes := 0;
      FSourceCountFrames := readNow;
      if readNow = 0 then
      begin
        FAtEnd := True;
        Break;
      end;
    end;

    dstPtr := PByte(aDst) + NativeUInt(aFramesRead) * FOutBpf;
    if FConverter.Process(FSourceBuffer + FSourceOffsetBytes, FSourceCountFrames,
      dstPtr, remainingOut, consumed, produced) <> MA_SUCCESS then
      Break;

    Inc(FSourceOffsetBytes, NativeUInt(consumed) * FSourceBpf);
    Dec(FSourceCountFrames, consumed);
    Inc(aFramesRead, produced);
    Dec(remainingOut, produced);

    if (produced = 0) and (consumed = 0) then
    begin
      { Not enough input for even one output frame: read more, keeping the
        unconsumed tail in place. }
      if FSourceCountFrames > 0 then
      begin
        offFrames := FSourceOffsetBytes div FSourceBpf;
        if FSourceCapacityFrames <= offFrames + FSourceCountFrames then
          Exit(MA_OUT_OF_MEMORY);
        srcFramesWanted := FSourceCapacityFrames - offFrames - FSourceCountFrames;
        FSource.ReadPcmFrames(FSourceBuffer + NativeUInt(offFrames + FSourceCountFrames) * FSourceBpf,
          srcFramesWanted, readNow);
        if readNow = 0 then
        begin
          FAtEnd := True;
          Break;
        end;
        Inc(FSourceCountFrames, readNow);
      end;
    end;
  end;

  if aFramesRead > 0 then
    Result := MA_SUCCESS
  else if FAtEnd then
    Result := MA_AT_END
  else
    Result := MA_SUCCESS;
end;

function TmaDecoder.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
var
  srcFrame: ma_uint64;
begin
  if FSource = nil then
    Exit(MA_NOT_IMPLEMENTED);
  if FRateOut = 0 then
    Exit(MA_INVALID_ARGS);
  { Rate conversion in integer arithmetic: a float round trip loses a frame on
    ordinary rates such as 44100 (12345 / 44100 * 44100 = 12344.99...). }
  srcFrame := aFrameIndex * FRateIn div FRateOut;
  if FSource.SeekToPcmFrame(srcFrame) <> MA_SUCCESS then
    Exit(MA_INVALID_ARGS);
  FConverter.Reset;
  FSourceCountFrames := 0;
  FSourceOffsetBytes := 0;
  FAtEnd := False;
  Result := MA_SUCCESS;
end;

function TmaDecoder.GetLengthInPcmFrames: ma_uint64;
begin
  if (FSource = nil) or (FRateIn = 0) then
    Exit(0);
  Result := FSource.LengthInPcmFrames * FRateOut div FRateIn;
end;

function TmaDecoder.GetCursorInPcmFrames: ma_uint64;
var
  baseFrames: ma_uint64;
  cursorIn: ma_uint64;
begin
  if (FSource = nil) or (FRateIn = 0) then
    Exit(0);
  cursorIn := FSource.CursorInPcmFrames;
  { Account for frames still buffered but already decoded from the file. }
  if cursorIn >= FSourceCountFrames then
    baseFrames := cursorIn - FSourceCountFrames
  else
    baseFrames := 0;
  Result := baseFrames * FRateOut div FRateIn;
end;

function TmaDecoder.IsAtEnd: Boolean;
begin
  Result := FAtEnd;
end;

end.
