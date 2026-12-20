{ ****************************************************************************** }
{ * Z.MiniAudio.Wav                                                         * }
{ * ------------------------------------------------------------------------ * }
{ * RIFF/WAVE container parsing and writing, plus a streaming frame reader.    * }
{ *                                                                          * }
{ * Supported on read:                                                        * }
{ *   - PCM 8/16/24/32 bit, IEEE float 32/64 bit, WAVE_FORMAT_EXTENSIBLE,     * }
{ *     A-law and mu-law.                                                     * }
{ *   - Odd sized chunks (RIFF padding); unknown chunks are skipped.          * }
{ * Supported on write: PCM 8/16/24/32 and float 32, canonical 44 byte header. * }
{ * ADPCM is not implemented yet and is reported as MA_NOT_IMPLEMENTED.       * }
{ ****************************************************************************** }

unit GW.MiniAudio.Wav;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{$POINTERMATH ON}

interface

uses
  SysUtils, Classes,
  GW.MiniAudio.Types,
  GW.MiniAudio.Utils,
  GW.MiniAudio.Convert,
  GW.MiniAudio.PcmSource;

const
  WAVE_FORMAT_PCM        = 1;
  WAVE_FORMAT_IEEE_FLOAT = 3;
  WAVE_FORMAT_ALAW       = 6;
  WAVE_FORMAT_MULAW      = 7;
  WAVE_FORMAT_EXTENSIBLE = $FFFE;

type
  EWavError = class(Exception);

  TWavFormatInfo = record
    FormatTag: Word;
    Channels: Word;
    SampleRate: ma_uint32;
    ByteRate: ma_uint32;
    BlockAlign: Word;
    BitsPerSample: Word;
    ValidBitsPerSample: Word;
    ChannelMask: ma_uint32;
    { Result of the mapping to a ma_format; f64 is exposed as f32 and
      A-law/mu-law as s16. }
    Format: ma_format;
  end;

  { ---------------------------------------------------------------------- }
  { Reader                                                                  }
  { ---------------------------------------------------------------------- }
  TWavReader = class (TmaPcmSource)
  private
    FStream: TStream;
    FOwnsStream: Boolean;
    FInfo: TWavFormatInfo;
    FDataOffset: ma_uint64;
    FDataSize: ma_uint64;
    FFrameCount: ma_uint64;
    FCursorFrame: ma_uint64;
    FSourceBytesPerFrame: ma_uint32;
    procedure ParseHeader;
    procedure DecodeSpecial (aSrc: PByte; aFrameCount: ma_uint32; aDst: Pointer);
  public
    constructor Create (aStream: TStream; aOwnsStream: Boolean = True);
    destructor Destroy; override;

    function ReadFrames (aDst: Pointer; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result;
    function SeekToFrame (aFrameIndex: ma_uint64): ma_result;

    { TmaPcmSource }
    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
      out aFramesRead: ma_uint64): ma_result; override;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; override;
    function NativeFormat: ma_format; override;
    function NativeChannels: ma_uint32; override;
    function NativeSampleRate: ma_uint32; override;
    function LengthInPcmFrames: ma_uint64; override;
    function CursorInPcmFrames: ma_uint64; override;

    property Info: TWavFormatInfo read FInfo;
    property Format: ma_format read FInfo.Format;
    property Channels: Word read FInfo.Channels;
    property SampleRate: ma_uint32 read FInfo.SampleRate;
    property LengthInFrames: ma_uint64 read FFrameCount;
    property CursorInFrames: ma_uint64 read FCursorFrame;
  end;

  { ---------------------------------------------------------------------- }
  { Writer                                                                  }
  { ---------------------------------------------------------------------- }
  TWavWriter = class
  private
    FStream: TStream;
    FOwnsStream: Boolean;
    FFormat: ma_format;
    FChannels: ma_uint32;
    FSampleRate: ma_uint32;
    FFramesWritten: ma_uint64;
    FFinalized: Boolean;
    procedure WriteHeader;
    procedure PatchSizes;
  public
    constructor Create (aStream: TStream; aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
      aOwnsStream: Boolean = True);
    destructor Destroy; override;

    function WriteFrames (const aSrc: Pointer; aFrameCount: ma_uint64; out aFramesWritten: ma_uint64): ma_result;
    { Patches RIFF/data sizes. Also called by the destructor. }
    procedure Finalize;

    property FramesWritten: ma_uint64 read FFramesWritten;
  end;

{ Decodes one A-law / mu-law byte to a signed 16-bit sample. }
function ma_alaw_to_s16 (aValue: Byte): ma_int16;
function ma_mulaw_to_s16 (aValue: Byte): ma_int16;

{ Guesses whether a stream starts with a RIFF/WAVE header. Restores position. }
function ma_wav_detect (aStream: TStream): Boolean;

implementation

var
  GAlawTable: array [0 .. 255] of ma_int16;
  GMulawTable: array [0 .. 255] of ma_int16;
  GTablesReady: Boolean = False;

procedure BuildCompandTables;
var
  i, sign, exponent, mantissa, sample, mu, a: Integer;
begin
  if GTablesReady then
    Exit;
  { A-law, G.711. }
  for i := 0 to 255 do
  begin
    a := i xor $55;
    sign := a and $80;
    exponent := (a shr 4) and $07;
    mantissa := a and $0F;
    if exponent = 0 then
      sample := (mantissa shl 4) + 8
    else if exponent = 1 then
      sample := (mantissa shl 5) + $108
    else
      sample := ((mantissa shl 4) + $108) shl (exponent - 1);
    if sign <> 0 then
      sample := -sample;
    GAlawTable[i] := ma_int16(sample);
  end;
  { mu-law, G.711. }
  for i := 0 to 255 do
  begin
    mu := (not i) and $FF;
    sign := mu and $80;
    exponent := (mu shr 4) and $07;
    mantissa := mu and $0F;
    sample := ((mantissa shl 3) + $84) shl exponent;
    sample := sample - $84;
    if sign <> 0 then
      sample := -sample;
    GMulawTable[i] := ma_int16(sample);
  end;
  GTablesReady := True;
end;

function ma_alaw_to_s16 (aValue: Byte): ma_int16;
begin
  if not GTablesReady then
    BuildCompandTables;
  Result := GAlawTable[aValue];
end;

function ma_mulaw_to_s16 (aValue: Byte): ma_int16;
begin
  if not GTablesReady then
    BuildCompandTables;
  Result := GMulawTable[aValue];
end;

function ReadU32 (aStream: TStream): ma_uint32;
begin
  aStream.ReadBuffer(Result, 4);
end;

function ReadU16 (aStream: TStream): Word;
begin
  aStream.ReadBuffer(Result, 2);
end;

function ma_wav_detect (aStream: TStream): Boolean;
var
  pos: Int64;
  riff, wave: array [0 .. 3] of AnsiChar;
begin
  Result := False;
  if aStream = nil then
    Exit;
  pos := aStream.Position;
  try
    if aStream.Size - pos < 12 then
      Exit;
    aStream.ReadBuffer(riff[0], 4);
    aStream.Seek(4, soCurrent); { skip RIFF size }
    aStream.ReadBuffer(wave[0], 4);
    Result := (riff = 'RIFF') and (wave = 'WAVE');
  finally
    aStream.Position := pos;
  end;
end;

{ ---------------------------------------------------------------------- }
{ TWavReader                                                              }
{ ---------------------------------------------------------------------- }

constructor TWavReader.Create (aStream: TStream; aOwnsStream: Boolean);
begin
  inherited Create;
  FStream := aStream;
  FOwnsStream := aOwnsStream;
  ParseHeader;
end;

destructor TWavReader.Destroy;
begin
  if FOwnsStream then
    FStream.Free;
  inherited Destroy;
end;

procedure TWavReader.ParseHeader;
var
  riff, wave, chunkId: array [0 .. 3] of AnsiChar;
  chunkSize: ma_uint32;
  chunkStart: Int64;
  fmtFound, dataFound: Boolean;
  fmt: TWavFormatInfo;
  cbSize: Word;
begin
  FillChar(fmt, SizeOf(fmt), 0);
  FStream.Position := 0;
  FStream.ReadBuffer(riff[0], 4);
  if riff <> 'RIFF' then
    raise EWavError.Create('WAV: RIFF signature missing');
  ReadU32(FStream);
  FStream.ReadBuffer(wave[0], 4);
  if wave <> 'WAVE' then
    raise EWavError.Create('WAV: WAVE signature missing');

  fmtFound := False;
  dataFound := False;
  FDataOffset := 0;
  FDataSize := 0;

  while FStream.Position + 8 <= FStream.Size do
  begin
    FStream.ReadBuffer(chunkId[0], 4);
    chunkSize := ReadU32(FStream);
    chunkStart := FStream.Position;

    if chunkId = 'fmt ' then
    begin
      if chunkSize < 16 then
        raise EWavError.Create('WAV: fmt chunk too small');
      fmt.FormatTag := ReadU16(FStream);
      fmt.Channels := ReadU16(FStream);
      fmt.SampleRate := ReadU32(FStream);
      fmt.ByteRate := ReadU32(FStream);
      fmt.BlockAlign := ReadU16(FStream);
      fmt.BitsPerSample := ReadU16(FStream);
      fmt.ValidBitsPerSample := fmt.BitsPerSample;
      if (fmt.FormatTag = WAVE_FORMAT_EXTENSIBLE) and (chunkSize >= 40) then
      begin
        cbSize := ReadU16(FStream);
        if cbSize >= 22 then
        begin
          fmt.ValidBitsPerSample := ReadU16(FStream);
          fmt.ChannelMask := ReadU32(FStream);
          fmt.FormatTag := ReadU16(FStream);
          { Remaining 12 bytes of the sub-format GUID are not needed. }
        end;
      end;
      fmtFound := True;
    end
    else if chunkId = 'data' then
    begin
      FDataOffset := FStream.Position;
      FDataSize := chunkSize;
      dataFound := True;
    end;

    { Advance to the next chunk, honouring RIFF word alignment. }
    FStream.Position := chunkStart + Int64(chunkSize);
    if Odd(chunkSize) then
      FStream.Seek(1, soCurrent);

    if fmtFound and dataFound then
      Break;
  end;

  if (not fmtFound) or (not dataFound) then
    raise EWavError.Create('WAV: fmt or data chunk missing');

  FInfo := fmt;
  case fmt.FormatTag of
    WAVE_FORMAT_PCM:
      case fmt.BitsPerSample of
        8:  FInfo.Format := ma_format_u8;
        16: FInfo.Format := ma_format_s16;
        24: FInfo.Format := ma_format_s24;
        32: FInfo.Format := ma_format_s32;
      else
        raise EWavError.CreateFmt('WAV: unsupported PCM bit depth %d', [fmt.BitsPerSample]);
      end;
    WAVE_FORMAT_IEEE_FLOAT:
      case fmt.BitsPerSample of
        32: FInfo.Format := ma_format_f32;
        64: FInfo.Format := ma_format_f32;  { converted while reading }
      else
        raise EWavError.CreateFmt('WAV: unsupported float bit depth %d', [fmt.BitsPerSample]);
      end;
    WAVE_FORMAT_ALAW, WAVE_FORMAT_MULAW:
      FInfo.Format := ma_format_s16;  { expanded while reading }
  else
    raise EWavError.CreateFmt('WAV: unsupported format tag $%x', [fmt.FormatTag]);
  end;

  FSourceBytesPerFrame := fmt.BlockAlign;
  if FSourceBytesPerFrame = 0 then
    FSourceBytesPerFrame := (fmt.BitsPerSample div 8) * fmt.Channels;
  if FSourceBytesPerFrame = 0 then
    raise EWavError.Create('WAV: invalid block alignment');

  FFrameCount := FDataSize div FSourceBytesPerFrame;
  FCursorFrame := 0;
  FStream.Position := FDataOffset;
end;

function TWavReader.SeekToFrame (aFrameIndex: ma_uint64): ma_result;
begin
  if aFrameIndex > FFrameCount then
    Exit(MA_INVALID_ARGS);
  FStream.Position := FDataOffset + aFrameIndex * FSourceBytesPerFrame;
  FCursorFrame := aFrameIndex;
  Result := MA_SUCCESS;
end;

{ TmaPcmSource adapters: the reader predates the abstraction, so the
  interface is forwarded to the existing methods. }
function TWavReader.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
begin
  Result := ReadFrames(aDst, aFrameCount, aFramesRead);
end;

function TWavReader.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  Result := SeekToFrame(aFrameIndex);
end;

function TWavReader.NativeFormat: ma_format;
begin
  Result := FInfo.Format;
end;

function TWavReader.NativeChannels: ma_uint32;
begin
  Result := FInfo.Channels;
end;

function TWavReader.NativeSampleRate: ma_uint32;
begin
  Result := FInfo.SampleRate;
end;

function TWavReader.LengthInPcmFrames: ma_uint64;
begin
  Result := FFrameCount;
end;

function TWavReader.CursorInPcmFrames: ma_uint64;
begin
  Result := FCursorFrame;
end;

procedure TWavReader.DecodeSpecial (aSrc: PByte; aFrameCount: ma_uint32; aDst: Pointer);
var
  i, sampleCount: ma_uint32;
  dst16: PSmallInt;
  dstF32: PSingle;
  srcF64: PDouble;
begin
  sampleCount := aFrameCount * FInfo.Channels;
  if FInfo.FormatTag = WAVE_FORMAT_ALAW then
  begin
    dst16 := PSmallInt(aDst);
    for i := 0 to sampleCount - 1 do
      dst16[i] := ma_alaw_to_s16(aSrc[i]);
    Exit;
  end;
  if FInfo.FormatTag = WAVE_FORMAT_MULAW then
  begin
    dst16 := PSmallInt(aDst);
    for i := 0 to sampleCount - 1 do
      dst16[i] := ma_mulaw_to_s16(aSrc[i]);
    Exit;
  end;
  if (FInfo.FormatTag = WAVE_FORMAT_IEEE_FLOAT) and (FInfo.BitsPerSample = 64) then
  begin
    dstF32 := PSingle(aDst);
    srcF64 := PDouble(aSrc);
    for i := 0 to sampleCount - 1 do
      dstF32[i] := srcF64[i];
  end;
end;

function TWavReader.ReadFrames (aDst: Pointer; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result;
var
  remaining, toRead: ma_uint64;
  bytes: NativeUInt;
  special: Boolean;
  tmp: array of Byte;
begin
  aFramesRead := 0;
  if aDst = nil then
    Exit(MA_INVALID_ARGS);
  if FCursorFrame >= FFrameCount then
    Exit(MA_AT_END);

  remaining := FFrameCount - FCursorFrame;
  toRead := aFrameCount;
  if toRead > remaining then
    toRead := remaining;
  if toRead = 0 then
    Exit(MA_AT_END);

  bytes := NativeUInt(toRead) * FSourceBytesPerFrame;
  special := (FInfo.FormatTag in [WAVE_FORMAT_ALAW, WAVE_FORMAT_MULAW]) or
             ((FInfo.FormatTag = WAVE_FORMAT_IEEE_FLOAT) and (FInfo.BitsPerSample = 64));

  if special then
  begin
    SetLength(tmp, bytes);
    FStream.ReadBuffer(tmp[0], bytes);
    DecodeSpecial(@tmp[0], ma_uint32(toRead), aDst);
  end
  else
    FStream.ReadBuffer(aDst^, bytes);

  FCursorFrame := FCursorFrame + toRead;
  aFramesRead := toRead;
  Result := MA_SUCCESS;
end;

{ ---------------------------------------------------------------------- }
{ TWavWriter                                                              }
{ ---------------------------------------------------------------------- }

constructor TWavWriter.Create (aStream: TStream; aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aOwnsStream: Boolean);
begin
  inherited Create;
  if (aChannels = 0) or (aSampleRate = 0) then
    raise EArgumentException.Create('TWavWriter: invalid format');
  if not (aFormat in [ma_format_u8, ma_format_s16, ma_format_s24, ma_format_s32, ma_format_f32]) then
    raise EArgumentException.Create('TWavWriter: unsupported sample format');
  FStream := aStream;
  FOwnsStream := aOwnsStream;
  FFormat := aFormat;
  FChannels := aChannels;
  FSampleRate := aSampleRate;
  FFramesWritten := 0;
  FFinalized := False;
  WriteHeader;
end;

destructor TWavWriter.Destroy;
begin
  if not FFinalized then
    Finalize;
  if FOwnsStream then
    FStream.Free;
  inherited Destroy;
end;

procedure TWavWriter.WriteHeader;
var
  w: Word;
  d: ma_uint32;
  bits: Word;
  tag: array [0 .. 3] of AnsiChar;
begin
  case FFormat of
    ma_format_u8:  bits := 8;
    ma_format_s16: bits := 16;
    ma_format_s24: bits := 24;
    ma_format_s32: bits := 32;
  else
    bits := 32;
  end;

  tag := 'RIFF'; FStream.WriteBuffer(tag[0], 4);
  d := 0; FStream.WriteBuffer(d, 4);
  tag := 'WAVE'; FStream.WriteBuffer(tag[0], 4);
  tag := 'fmt '; FStream.WriteBuffer(tag[0], 4);
  d := 16; FStream.WriteBuffer(d, 4);
  if FFormat = ma_format_f32 then
    w := WAVE_FORMAT_IEEE_FLOAT
  else
    w := WAVE_FORMAT_PCM;
  FStream.WriteBuffer(w, 2);
  w := Word(FChannels); FStream.WriteBuffer(w, 2);
  FStream.WriteBuffer(FSampleRate, 4);
  d := FSampleRate * ma_get_bytes_per_frame(FFormat, FChannels);
  FStream.WriteBuffer(d, 4);
  w := Word(ma_get_bytes_per_frame(FFormat, FChannels)); FStream.WriteBuffer(w, 2);
  w := bits; FStream.WriteBuffer(w, 2);
  tag := 'data'; FStream.WriteBuffer(tag[0], 4);
  d := 0; FStream.WriteBuffer(d, 4);
end;

procedure TWavWriter.PatchSizes;
var
  dataBytes, riffBytes: ma_uint32;
begin
  dataBytes := ma_uint32(FFramesWritten * ma_get_bytes_per_frame(FFormat, FChannels));
  riffBytes := 36 + dataBytes;
  FStream.Position := 4;
  FStream.WriteBuffer(riffBytes, 4);
  FStream.Position := 40;
  FStream.WriteBuffer(dataBytes, 4);
  FStream.Position := FStream.Size;
end;

function TWavWriter.WriteFrames (const aSrc: Pointer; aFrameCount: ma_uint64; out aFramesWritten: ma_uint64): ma_result;
var
  bytes: NativeUInt;
begin
  aFramesWritten := 0;
  if aSrc = nil then
    Exit(MA_INVALID_ARGS);
  if aFrameCount = 0 then
    Exit(MA_SUCCESS);
  bytes := NativeUInt(aFrameCount) * ma_get_bytes_per_frame(FFormat, FChannels);
  FStream.WriteBuffer(aSrc^, bytes);
  FFramesWritten := FFramesWritten + aFrameCount;
  aFramesWritten := aFrameCount;
  Result := MA_SUCCESS;
end;

procedure TWavWriter.Finalize;
begin
  if FFinalized then
    Exit;
  PatchSizes;
  FFinalized := True;
end;

end.
