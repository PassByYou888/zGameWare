unit GW.FLAC;

{ ****************************************************************************** }
{ * Z.FLAC                                                                   * }
{ * ------------------------------------------------------------------------ * }
{ * Convenience facade over the native FLAC encoder and decoder:             * }
{ *   - WAV (8/16/24/32 bit PCM, plain or WAVE_FORMAT_EXTENSIBLE) in/out     * }
{ *   - FLAC file/stream encode and decode                                   * }
{ *   - interleaved Int32 PCM API for callers that keep samples in memory    * }
{ *                                                                          * }
{ * All integer samples are sign extended inside Int32; BitsPerSample says   * }
{ * how many low bits are significant. 8-bit WAV data is converted between   * }
{ * unsigned bytes and signed samples at the file boundary.                   * }
{ ****************************************************************************** }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Z.Core,
  GW.FLAC.Types, GW.FLAC.CRC, GW.FLAC.BitIO, GW.FLAC.MD5, GW.FLAC.Metadata,
  GW.FLAC.Decoder, GW.FLAC.Encoder;

type
  { What a WAV file contains. Frames is the number of sample frames. }
  TFLACWavInfo = record
    SampleRate: Integer;
    Channels: Integer;
    Frames: Int64;
    BitsPerSample: Integer;
    BlockAlign: Integer;
    DataBytes: Int64;
    IsExtensible: Boolean;
  end;

  { Encoder tuning. CompressionLevel is 0..8 (5 is the default); BlockSize 0
    selects the default 4096. }
  TFLACEncodeOptions = record
    CompressionLevel: Integer;
    BlockSize: Integer;
    WriteVorbisComment: Boolean;
    Vendor: string;
  end;

function FLACDefaultEncodeOptions: TFLACEncodeOptions;

{ TCore_Stream layer. Every stream must be seekable and is rewound to
  position 0 before use. File helpers below are thin wrappers that open a
  TCore_FileStream and call these routines. }
function FLACProbeWavStream(aStream: TCore_Stream; out aInfo: TFLACWavInfo;
  out aError: string): Boolean;
function FLACReadWavStream(aStream: TCore_Stream; out aPCM: TFLACInt32Array;
  out aInfo: TFLACWavInfo; out aError: string): Boolean;
function FLACWriteWavStream(aStream: TCore_Stream;
  const aPCM: array of Int32;
  aFrames, aSampleRate, aChannels, aBitsPerSample: Integer;
  out aError: string): Boolean;
function FLACEncodeWavStream(aWavStream, aFlacStream: TCore_Stream;
  out aError: string): Boolean;
function FLACEncodeWavStreamEx(aWavStream, aFlacStream: TCore_Stream;
  const aOptions: TFLACEncodeOptions; out aError: string): Boolean;
function FLACProbeFlacStream(aStream: TCore_Stream; out aInfo: TFLACStreamInfo;
  out aError: string): Boolean;
function FLACDecodeStreamToWav(aFlacStream, aWavStream: TCore_Stream;
  out aError: string): Boolean;

{ Reads a WAV header only. }
function FLACProbeWavFile(const aFileName: string; out aInfo: TFLACWavInfo;
  out aError: string): Boolean;

{ Reads a WAV file into interleaved Int32 samples (signed, sign extended). }
function FLACReadWavFile(const aFileName: string; out aPCM: TFLACInt32Array;
  out aInfo: TFLACWavInfo; out aError: string): Boolean;

{ Writes interleaved Int32 samples as a 8/16/24/32 bit PCM WAV file. }
function FLACWriteWavFile(const aFileName: string; const aPCM: array of Int32;
  aFrames, aSampleRate, aChannels, aBitsPerSample: Integer;
  out aError: string): Boolean;

{ Encodes a WAV file to FLAC with the default options (level 5). }
function FLACEncodeWavFile(const aWavFile, aFlacFile: string;
  out aError: string): Boolean;

{ Encodes a WAV file to FLAC with explicit options. The WAV data is streamed
  in 8192-frame chunks, so the file size is not limited by memory. }
function FLACEncodeWavFileEx(const aWavFile, aFlacFile: string;
  const aOptions: TFLACEncodeOptions; out aError: string): Boolean;

{ Encodes interleaved Int32 samples into aStream (seekable, stream written
  from position 0). }
function FLACEncodePcmStream(const aPCM: TFLACInt32Array;
  aFrames, aSampleRate, aChannels, aBitsPerSample: Integer;
  aOutStream: TCore_Stream; const aOptions: TFLACEncodeOptions;
  out aError: string): Boolean;

{ Decodes a FLAC stream into interleaved Int32 samples. }
function FLACDecodeStreamToPcm(aStream: TCore_Stream; out aPCM: TFLACInt32Array;
  out aInfo: TFLACStreamInfo; out aError: string): Boolean;

{ Opens a FLAC file and decodes it into interleaved Int32 samples. }
function FLACDecodeFileToPcm(const aFlacFile: string; out aPCM: TFLACInt32Array;
  out aInfo: TFLACStreamInfo; out aError: string): Boolean;

{ Reads a FLAC file header without decoding. }
function FLACProbeFlacFile(const aFileName: string; out aInfo: TFLACStreamInfo;
  out aError: string): Boolean;

{ Decodes a FLAC file to a PCM WAV file at the stream's native bit depth. }
function FLACDecodeToWavFile(const aFlacFile, aWavFile: string;
  out aError: string): Boolean;

implementation

{ ---------------------------------------------------------------------------
  Defaults
  --------------------------------------------------------------------------- }

function FLACDefaultEncodeOptions: TFLACEncodeOptions;
begin
  Result.CompressionLevel := 5;
  Result.BlockSize := 0;
  Result.WriteVorbisComment := True;
  Result.Vendor := '';
end;

{ ---------------------------------------------------------------------------
  Little endian helpers
  --------------------------------------------------------------------------- }

procedure WriteU16(aStream: TCore_Stream; aValue: Word);
var
  b: array [0 .. 1] of Byte;
begin
  b[0] := Byte(aValue and $FF);
  b[1] := Byte((aValue shr 8) and $FF);
  aStream.WriteBuffer(b[0], 2);
end;

procedure WriteU32(aStream: TCore_Stream; aValue: LongWord);
var
  b: array [0 .. 3] of Byte;
begin
  b[0] := Byte(aValue and $FF);
  b[1] := Byte((aValue shr 8) and $FF);
  b[2] := Byte((aValue shr 16) and $FF);
  b[3] := Byte((aValue shr 24) and $FF);
  aStream.WriteBuffer(b[0], 4);
end;

procedure WriteTag(aStream: TCore_Stream; const aTag: string);
var
  b: array [0 .. 7] of AnsiChar;
  i: Integer;
begin
  for i := 1 to Length(aTag) do
    b[i - 1] := AnsiChar(aTag[i]);
  aStream.WriteBuffer(b[0], Length(aTag));
end;

{ ---------------------------------------------------------------------------
  WAV parsing
  --------------------------------------------------------------------------- }

type
  TWavFormat = record
    FormatTag: Word;       { 1 = PCM (resolved from EXTENSIBLE) }
    RawTag: Word;
    Channels: Integer;
    SampleRate: Integer;
    BitsPerSample: Integer;
    BlockAlign: Integer;
    DataOffset: Int64;
    DataBytes: Int64;
    Extensible: Boolean;
  end;

const
  { Last 8 bytes of the KSDATAFORMAT_SUBTYPE_PCM GUID (the first 8 bytes are
    01 00 00 00 00 00 10 00). }
  WAV_PCM_SUBFORMAT_TAIL: array [0 .. 7] of Byte =
    ($80, $00, $00, $AA, $00, $38, $9B, $71);

function ParseWav(aStream: TCore_Stream; out aFmt: TWavFormat; out aError: string): Boolean;
var
  total: Int64;
  id: AnsiString;
  size: LongWord;
  body: array [0 .. 63] of Byte;
  toRead: Integer;
  tag, channels, bits, blockAlign: Integer;
  sampleRate: LongWord;
  bytesPerSample: Integer;
  i: Integer;
  guidOk: Boolean;

  function ReadId: AnsiString;
  var
    b: array [0 .. 3] of AnsiChar;
  begin
    aStream.ReadBuffer(b[0], 4);
    SetLength(Result, 4);
    CopyPtr(@b[0], @Result[1], 4);
  end;

  function GetU16(aOff: Integer): Integer;
  begin
    Result := Integer(body[aOff]) or (Integer(body[aOff + 1]) shl 8);
  end;

  function GetU32(aOff: Integer): LongWord;
  begin
    Result := LongWord(body[aOff]) or (LongWord(body[aOff + 1]) shl 8) or
      (LongWord(body[aOff + 2]) shl 16) or (LongWord(body[aOff + 3]) shl 24);
  end;

begin
  Result := False;
  aError := '';
  FillChar(aFmt, SizeOf(aFmt), 0);
  aFmt.DataOffset := -1;
  if aStream.Size < 44 then
  begin
    aError := 'not a RIFF/WAVE file (too short)';
    Exit;
  end;
  total := aStream.Size;
  aStream.Position := 0;
  if ReadId <> 'RIFF' then
  begin
    aError := 'not a RIFF/WAVE file';
    Exit;
  end;
  aStream.Position := aStream.Position + 4; { advisory RIFF size }
  if ReadId <> 'WAVE' then
  begin
    aError := 'missing WAVE form type';
    Exit;
  end;

  while aStream.Position + 8 <= total do
  begin
    id := ReadId;
    aStream.ReadBuffer(body[0], 4);
    size := LongWord(body[0]) or (LongWord(body[1]) shl 8) or
      (LongWord(body[2]) shl 16) or (LongWord(body[3]) shl 24);

    if id = 'fmt ' then
    begin
      if size < 16 then
      begin
        aError := 'fmt chunk too short';
        Exit;
      end;
      toRead := Integer(size);
      if toRead > SizeOf(body) then
        toRead := SizeOf(body);
      aStream.ReadBuffer(body[0], toRead);
      if size > LongWord(toRead) then
        aStream.Position := aStream.Position + Integer(size) - toRead;

      tag := GetU16(0);
      channels := GetU16(2);
      sampleRate := GetU32(4);
      blockAlign := GetU16(12);
      bits := GetU16(14);
      aFmt.Extensible := False;
      if tag = $FFFE then
      begin
        aFmt.Extensible := True;
        if size < 40 then
        begin
          aError := 'WAVE_FORMAT_EXTENSIBLE fmt chunk too short';
          Exit;
        end;
        { cbSize at 16, valid bits at 18, channel mask at 20, GUID at 24:
          Data1 at 24 (must be 1), Data2 at 28 (0), Data3 at 30 ($0010),
          Data4 at 32..39 = 80 00 00 AA 00 38 9B 71. }
        guidOk := (GetU16(24) = 1) and (GetU16(26) = 0) and
          (GetU16(28) = 0) and (GetU16(30) = $0010);
        if guidOk then
          for i := 0 to 7 do
            if body[32 + i] <> WAV_PCM_SUBFORMAT_TAIL[i] then
              guidOk := False;
        if not guidOk then
        begin
          aError := 'unsupported WAVE_FORMAT_EXTENSIBLE subformat (only PCM is supported)';
          Exit;
        end;
      end
      else if tag <> 1 then
      begin
        if tag = 3 then
          aError := 'IEEE float WAV is not supported; convert to integer PCM first'
        else
          aError := Format('unsupported WAV format tag %d', [tag]);
        Exit;
      end;

      if (channels < 1) or (channels > FLAC_MAX_CHANNELS) then
      begin
        aError := Format('unsupported WAV channel count %d', [channels]);
        Exit;
      end;
      if (bits <> 8) and (bits <> 16) and (bits <> 24) and (bits <> 32) then
      begin
        aError := Format('unsupported WAV bit depth %d (need 8/16/24/32)', [bits]);
        Exit;
      end;
      if (sampleRate < 1) or (sampleRate > 1048575) then
      begin
        aError := Format('sample rate %d outside the FLAC range', [sampleRate]);
        Exit;
      end;
      bytesPerSample := bits div 8;
      if blockAlign <> channels * bytesPerSample then
      begin
        aError := Format('unsupported WAV block alignment %d (expected %d)',
          [blockAlign, channels * bytesPerSample]);
        Exit;
      end;
      aFmt.FormatTag := 1;
      aFmt.RawTag := Word(tag);
      aFmt.Channels := channels;
      aFmt.SampleRate := Integer(sampleRate);
      aFmt.BitsPerSample := bits;
      aFmt.BlockAlign := blockAlign;
      Continue;
    end;

    if id = 'data' then
    begin
      aFmt.DataOffset := aStream.Position;
      aFmt.DataBytes := size;
      if (aFmt.DataBytes <= 0) or (aFmt.DataOffset + aFmt.DataBytes > total) then
        aFmt.DataBytes := total - aFmt.DataOffset;
      Break;
    end;

    { Unknown chunk: skip body and word alignment pad. }
    aStream.Position := aStream.Position + size + (size and 1);
    if aStream.Position > total then
      Break;
  end;

  if aFmt.BlockAlign = 0 then
  begin
    aError := 'WAV has no fmt chunk';
    Exit;
  end;
  if aFmt.DataOffset < 0 then
  begin
    aError := 'WAV has no data chunk';
    Exit;
  end;
  aFmt.DataBytes := (aFmt.DataBytes div aFmt.BlockAlign) * aFmt.BlockAlign;
  Result := True;
end;

{ ---------------------------------------------------------------------------
  Sample conversion between WAV byte layouts and sign extended Int32
  --------------------------------------------------------------------------- }

procedure DecodeWavSamples(const aSrc: PByte; aSampleCount, aBits: Integer;
  aDst: PInt32);
var
  i: Integer;
  p: PByte;
  v: Int32;
begin
  case aBits of
    8:
      for i := 0 to aSampleCount - 1 do
        aDst[i] := Integer(aSrc[i]) - 128;
    16:
      for i := 0 to aSampleCount - 1 do
      begin
        p := aSrc + i * 2;
        v := Integer(p[0]) or (Integer(p[1]) shl 8);
        if v >= 32768 then
          Dec(v, 65536);
        aDst[i] := v;
      end;
    24:
      for i := 0 to aSampleCount - 1 do
      begin
        p := aSrc + i * 3;
        v := Integer(p[0]) or (Integer(p[1]) shl 8) or (Integer(p[2]) shl 16);
        if (v and $800000) <> 0 then
          Dec(v, $1000000);
        aDst[i] := v;
      end;
  else
    for i := 0 to aSampleCount - 1 do
    begin
      p := aSrc + i * 4;
      v := Integer(p[0]) or (Integer(p[1]) shl 8) or
        (Integer(p[2]) shl 16) or (Integer(p[3]) shl 24);
      aDst[i] := v;
    end;
  end;
end;

procedure EncodeWavSamples(aSrc: PInt32; aSampleCount, aBits: Integer; aDst: PByte);
var
  i: Integer;
  p: PByte;
  u: LongWord;
begin
  case aBits of
    8:
      for i := 0 to aSampleCount - 1 do
        aDst[i] := Byte((aSrc[i] + 128) and $FF);
    16:
      for i := 0 to aSampleCount - 1 do
      begin
        p := aDst + i * 2;
        u := LongWord(aSrc[i]);
        p[0] := Byte(u and $FF);
        p[1] := Byte((u shr 8) and $FF);
      end;
    24:
      for i := 0 to aSampleCount - 1 do
      begin
        p := aDst + i * 3;
        u := LongWord(aSrc[i]);
        p[0] := Byte(u and $FF);
        p[1] := Byte((u shr 8) and $FF);
        p[2] := Byte((u shr 16) and $FF);
      end;
  else
    for i := 0 to aSampleCount - 1 do
    begin
      p := aDst + i * 4;
      u := LongWord(aSrc[i]);
      p[0] := Byte(u and $FF);
      p[1] := Byte((u shr 8) and $FF);
      p[2] := Byte((u shr 16) and $FF);
      p[3] := Byte((u shr 24) and $FF);
    end;
  end;
end;

{ ---------------------------------------------------------------------------
  WAV header write helpers
  --------------------------------------------------------------------------- }

function WavChannelMask(aChannels: Integer): LongWord;
begin
  case aChannels of
    1: Result := $4;
    2: Result := $3;
    3: Result := $7;
    4: Result := $33;
    5: Result := $37;
    6: Result := $3F;
    7: Result := $70F;
    8: Result := $63F;
  else
    Result := 0;
  end;
end;

{ Writes the RIFF/WAVE header for aFrames frames. Raises on >4 GiB payloads
  because the classic RIFF header stores 32-bit sizes. }
procedure WriteWavHeader(aStream: TCore_Stream; aSampleRate, aChannels, aBits: Integer;
  aFrames: Int64; out aDataBytes: Int64);
var
  bytesPerSample, blockAlign, fmtSize: Integer;
  extensible: Boolean;
  riffSize: Int64;
  byteRate: LongWord;
const
  GUID: array [0 .. 15] of Byte =
    ($01, $00, $00, $00, $00, $00, $10, $00, $80, $00, $00, $AA, $00, $38, $9B, $71);
begin
  bytesPerSample := aBits div 8;
  blockAlign := aChannels * bytesPerSample;
  extensible := (aChannels > 2) or (aBits > 16);
  if extensible then
    fmtSize := 40
  else
    fmtSize := 16;
  aDataBytes := aFrames * blockAlign;
  riffSize := 4 + (8 + fmtSize) + 8 + aDataBytes + (aDataBytes and 1);
  if riffSize > $FFFFFFFF then
    raise Core_Exception.Create('WAV payload exceeds the 4 GiB RIFF size limit');
  byteRate := LongWord(aSampleRate) * LongWord(blockAlign);

  WriteTag(aStream, 'RIFF');
  WriteU32(aStream, LongWord(riffSize));
  WriteTag(aStream, 'WAVE');
  WriteTag(aStream, 'fmt ');
  WriteU32(aStream, LongWord(fmtSize));
  if extensible then
    WriteU16(aStream, $FFFE)
  else
    WriteU16(aStream, 1);
  WriteU16(aStream, Word(aChannels));
  WriteU32(aStream, LongWord(aSampleRate));
  WriteU32(aStream, byteRate);
  WriteU16(aStream, Word(blockAlign));
  WriteU16(aStream, Word(aBits));
  if extensible then
  begin
    WriteU16(aStream, 22); { cbSize }
    WriteU16(aStream, Word(aBits)); { valid bits per sample }
    WriteU32(aStream, WavChannelMask(aChannels));
    aStream.WriteBuffer(GUID[0], 16);
  end;
  WriteTag(aStream, 'data');
  WriteU32(aStream, LongWord(aDataBytes));
end;

{ ---------------------------------------------------------------------------
  WAV read / write
  --------------------------------------------------------------------------- }

function FLACProbeWavStream(aStream: TCore_Stream; out aInfo: TFLACWavInfo;
  out aError: string): Boolean;
var
  fmt: TWavFormat;
begin
  Result := False;
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if aStream = nil then
  begin
    aError := 'stream is nil';
    Exit;
  end;
  try
    aStream.Position := 0;
    if not ParseWav(aStream, fmt, aError) then
      Exit;
    aInfo.SampleRate := fmt.SampleRate;
    aInfo.Channels := fmt.Channels;
    aInfo.BitsPerSample := fmt.BitsPerSample;
    aInfo.BlockAlign := fmt.BlockAlign;
    aInfo.DataBytes := fmt.DataBytes;
    aInfo.Frames := fmt.DataBytes div fmt.BlockAlign;
    aInfo.IsExtensible := fmt.Extensible;
    Result := True;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function FLACProbeWavFile(const aFileName: string; out aInfo: TFLACWavInfo;
  out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if not FileExists(aFileName) then
  begin
    aError := 'file not found: ' + aFileName;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
    try
      Result := FLACProbeWavStream(fs, aInfo, aError);
    finally
      fs.Free;
    end;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function FLACReadWavStream(aStream: TCore_Stream; out aPCM: TFLACInt32Array;
  out aInfo: TFLACWavInfo; out aError: string): Boolean;
var
  fmt: TWavFormat;
  frames, total, remaining, take: Int64;
  chunkFrames: Integer;
  raw: TBytes;
  pcmBuf: TFLACInt32Array;
  dst: PInt32;
  byteCount: Integer;
begin
  Result := False;
  SetLength(aPCM, 0);
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if aStream = nil then
  begin
    aError := 'stream is nil';
    Exit;
  end;
  try
    aStream.Position := 0;
    if not ParseWav(aStream, fmt, aError) then
      Exit;
    frames := fmt.DataBytes div fmt.BlockAlign;
    total := frames * fmt.Channels;
    if total > High(Integer) then
    begin
      aError := 'WAV file too large for an in-memory Int32 array';
      Exit;
    end;
    aInfo.SampleRate := fmt.SampleRate;
    aInfo.Channels := fmt.Channels;
    aInfo.BitsPerSample := fmt.BitsPerSample;
    aInfo.BlockAlign := fmt.BlockAlign;
    aInfo.DataBytes := fmt.DataBytes;
    aInfo.Frames := frames;
    aInfo.IsExtensible := fmt.Extensible;
    SetLength(aPCM, Integer(total));

    aStream.Position := fmt.DataOffset;
    chunkFrames := 8192;
    SetLength(raw, chunkFrames * fmt.BlockAlign);
    SetLength(pcmBuf, chunkFrames * fmt.Channels);
    remaining := frames;
    if frames > 0 then
      dst := @aPCM[0];
    while remaining > 0 do
    begin
      if remaining > chunkFrames then
        take := chunkFrames
      else
        take := remaining;
      byteCount := Integer(take) * fmt.BlockAlign;
      if aStream.Read(raw[0], byteCount) <> byteCount then
      begin
        aError := 'unexpected end of WAV data';
        SetLength(aPCM, 0);
        Exit;
      end;
      DecodeWavSamples(@raw[0], Integer(take) * fmt.Channels, fmt.BitsPerSample, @pcmBuf[0]);
      CopyPtr(@pcmBuf[0], @dst[0], Integer(take) * fmt.Channels * SizeOf(Int32));
      dst := @dst[Integer(take) * fmt.Channels];
      Dec(remaining, take);
    end;
    Result := True;
  except
    on e: Core_Exception do
    begin
      SetLength(aPCM, 0);
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function FLACReadWavFile(const aFileName: string; out aPCM: TFLACInt32Array;
  out aInfo: TFLACWavInfo; out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  SetLength(aPCM, 0);
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if not FileExists(aFileName) then
  begin
    aError := 'file not found: ' + aFileName;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
    try
      Result := FLACReadWavStream(fs, aPCM, aInfo, aError);
    finally
      fs.Free;
    end;
  except
    on e: Core_Exception do
    begin
      SetLength(aPCM, 0);
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function FLACWriteWavStream(aStream: TCore_Stream;
  const aPCM: array of Int32;
  aFrames, aSampleRate, aChannels, aBitsPerSample: Integer;
  out aError: string): Boolean;
var
  dataBytes: Int64;
  bytesPerSample, chunkFrames: Integer;
  remaining, take: Int64;
  raw: TBytes;
  src: PInt32;
  byteCount: Integer;
  pad: Byte;
begin
  Result := False;
  aError := '';
  if aStream = nil then
  begin
    aError := 'stream is nil';
    Exit;
  end;
  try
    if (aFrames < 0) then
    begin
      aError := 'negative frame count';
      Exit;
    end;
    if (aChannels < 1) or (aChannels > FLAC_MAX_CHANNELS) then
    begin
      aError := Format('unsupported channel count %d', [aChannels]);
      Exit;
    end;
    if (aBitsPerSample <> 8) and (aBitsPerSample <> 16) and
       (aBitsPerSample <> 24) and (aBitsPerSample <> 32) then
    begin
      aError := Format('unsupported bit depth %d (need 8/16/24/32)', [aBitsPerSample]);
      Exit;
    end;
    if (aSampleRate < 1) or (aSampleRate > 1048575) then
    begin
      aError := Format('sample rate %d outside the FLAC range', [aSampleRate]);
      Exit;
    end;
    if Length(aPCM) < Int64(aFrames) * aChannels then
    begin
      aError := 'PCM array is smaller than Frames * Channels';
      Exit;
    end;
    aStream.Position := 0;
    aStream.Size := 0;
    WriteWavHeader(aStream, aSampleRate, aChannels, aBitsPerSample, aFrames, dataBytes);
    bytesPerSample := aBitsPerSample div 8;
    chunkFrames := 8192;
    SetLength(raw, chunkFrames * aChannels * bytesPerSample);
    remaining := aFrames;
    if aFrames > 0 then
      src := @aPCM[0];
    while remaining > 0 do
    begin
      if remaining > chunkFrames then
        take := chunkFrames
      else
        take := remaining;
      byteCount := Integer(take) * aChannels * bytesPerSample;
      EncodeWavSamples(src, Integer(take) * aChannels, aBitsPerSample, @raw[0]);
      aStream.WriteBuffer(raw[0], byteCount);
      src := @src[Integer(take) * aChannels];
      Dec(remaining, take);
    end;
    if Odd(dataBytes) then
    begin
      pad := 0;
      aStream.WriteBuffer(pad, 1);
    end;
    Result := True;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function FLACWriteWavFile(const aFileName: string; const aPCM: array of Int32;
  aFrames, aSampleRate, aChannels, aBitsPerSample: Integer;
  out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  aError := '';
  try
    fs := TCore_FileStream.Create(aFileName, fmCreate);
    try
      Result := FLACWriteWavStream(fs, aPCM, aFrames, aSampleRate, aChannels,
        aBitsPerSample, aError);
    finally
      fs.Free;
    end;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

{ ---------------------------------------------------------------------------
  Encoding
  --------------------------------------------------------------------------- }

function FLACEncodeWavFile(const aWavFile, aFlacFile: string;
  out aError: string): Boolean;
begin
  Result := FLACEncodeWavFileEx(aWavFile, aFlacFile, FLACDefaultEncodeOptions, aError);
end;

function FLACEncodeWavStreamEx(aWavStream, aFlacStream: TCore_Stream;
  const aOptions: TFLACEncodeOptions; out aError: string): Boolean;
var
  fmt: TWavFormat;
  enc: TFLACEncoder;
  blockSize, chunkFrames, byteCount: Integer;
  raw: TBytes;
  pcmBuf: TFLACInt32Array;
  remaining, take: Int64;
begin
  Result := False;
  aError := '';
  if (aWavStream = nil) or (aFlacStream = nil) then
  begin
    aError := 'WAV or FLAC stream is nil';
    Exit;
  end;
  try
    aWavStream.Position := 0;
    if not ParseWav(aWavStream, fmt, aError) then
      Exit;
    aFlacStream.Position := 0;
    aFlacStream.Size := 0;
    enc := TFLACEncoder.Create(aFlacStream);
    try
      blockSize := aOptions.BlockSize;
      if blockSize = 0 then
        blockSize := 4096;
      if not enc.WriteHeader(fmt.SampleRate, fmt.Channels, fmt.BitsPerSample,
        blockSize, aOptions.CompressionLevel, aOptions.WriteVorbisComment,
        aOptions.Vendor) then
      begin
        aError := enc.LastError;
        Exit;
      end;

      aWavStream.Position := fmt.DataOffset;
      chunkFrames := 8192;
      SetLength(raw, chunkFrames * fmt.BlockAlign);
      SetLength(pcmBuf, chunkFrames * fmt.Channels);
      remaining := fmt.DataBytes div fmt.BlockAlign;
      while remaining > 0 do
      begin
        if remaining > chunkFrames then
          take := chunkFrames
        else
          take := remaining;
        byteCount := Integer(take) * fmt.BlockAlign;
        if aWavStream.Read(raw[0], byteCount) <> byteCount then
        begin
          aError := 'unexpected end of WAV data';
          Exit;
        end;
        DecodeWavSamples(@raw[0], Integer(take) * fmt.Channels,
          fmt.BitsPerSample, @pcmBuf[0]);
        if not enc.WriteSamples(@pcmBuf[0], Integer(take)) then
        begin
          aError := enc.LastError;
          Exit;
        end;
        Dec(remaining, take);
      end;
      if not enc.Finish then
      begin
        aError := enc.LastError;
        Exit;
      end;
    finally
      enc.Free;
    end;
    Result := True;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function FLACEncodeWavStream(aWavStream, aFlacStream: TCore_Stream;
  out aError: string): Boolean;
begin
  Result := FLACEncodeWavStreamEx(aWavStream, aFlacStream,
    FLACDefaultEncodeOptions, aError);
end;

function FLACEncodeWavFileEx(const aWavFile, aFlacFile: string;
  const aOptions: TFLACEncodeOptions; out aError: string): Boolean;
var
  inFs, outFs: TCore_FileStream;
begin
  Result := False;
  aError := '';
  if not FileExists(aWavFile) then
  begin
    aError := 'file not found: ' + aWavFile;
    Exit;
  end;
  if SameText(ExpandFileName(aWavFile), ExpandFileName(aFlacFile)) then
  begin
    aError := 'input and output are the same file';
    Exit;
  end;
  try
    inFs := TCore_FileStream.Create(aWavFile, fmOpenRead or fmShareDenyWrite);
    try
      outFs := TCore_FileStream.Create(aFlacFile, fmCreate);
      try
        Result := FLACEncodeWavStreamEx(inFs, outFs, aOptions, aError);
      finally
        outFs.Free;
      end;
    finally
      inFs.Free;
    end;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function FLACEncodePcmStream(const aPCM: TFLACInt32Array;
  aFrames, aSampleRate, aChannels, aBitsPerSample: Integer;
  aOutStream: TCore_Stream; const aOptions: TFLACEncodeOptions;
  out aError: string): Boolean;
var
  enc: TFLACEncoder;
  blockSize: Integer;
begin
  Result := False;
  aError := '';
  if aOutStream = nil then
  begin
    aError := 'output stream is nil';
    Exit;
  end;
  if aFrames < 0 then
  begin
    aError := 'negative frame count';
    Exit;
  end;
  if Length(aPCM) < Int64(aFrames) * aChannels then
  begin
    aError := 'PCM array is smaller than Frames * Channels';
    Exit;
  end;
  try
    blockSize := aOptions.BlockSize;
    if blockSize = 0 then
      blockSize := 4096;
    aOutStream.Position := 0;
    aOutStream.Size := 0;
    enc := TFLACEncoder.Create(aOutStream);
    try
      if not enc.WriteHeader(aSampleRate, aChannels, aBitsPerSample, blockSize,
        aOptions.CompressionLevel, aOptions.WriteVorbisComment, aOptions.Vendor) then
      begin
        aError := enc.LastError;
        Exit;
      end;
      if aFrames > 0 then
        if not enc.WriteSamples(@aPCM[0], aFrames) then
        begin
          aError := enc.LastError;
          Exit;
        end;
      if not enc.Finish then
      begin
        aError := enc.LastError;
        Exit;
      end;
    finally
      enc.Free;
    end;
    Result := True;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

{ ---------------------------------------------------------------------------
  Decoding
  --------------------------------------------------------------------------- }

function FLACDecodeStreamToPcm(aStream: TCore_Stream; out aPCM: TFLACInt32Array;
  out aInfo: TFLACStreamInfo; out aError: string): Boolean;
begin
  Result := GW.FLAC.Decoder.FLACDecodeStreamToPCM(aStream, aPCM, aInfo, aError);
end;

function FLACDecodeFileToPcm(const aFlacFile: string; out aPCM: TFLACInt32Array;
  out aInfo: TFLACStreamInfo; out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  SetLength(aPCM, 0);
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if not FileExists(aFlacFile) then
  begin
    aError := 'file not found: ' + aFlacFile;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aFlacFile, fmOpenRead or fmShareDenyWrite);
    try
      fs.Position := 0;
      Result := FLACDecodeStreamToPcm(fs, aPCM, aInfo, aError);
    finally
      fs.Free;
    end;
  except
    on e: Core_Exception do
    begin
      SetLength(aPCM, 0);
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function FLACProbeFlacStream(aStream: TCore_Stream; out aInfo: TFLACStreamInfo;
  out aError: string): Boolean;
begin
  Result := FLACProbeStream(aStream, aInfo, aError);
end;

function FLACProbeFlacFile(const aFileName: string; out aInfo: TFLACStreamInfo;
  out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if not FileExists(aFileName) then
  begin
    aError := 'file not found: ' + aFileName;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
    try
      Result := FLACProbeFlacStream(fs, aInfo, aError);
    finally
      fs.Free;
    end;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

type
  TDecodeWavSink = record
    OutStream: TCore_Stream;
    Channels: Integer;
    BitsPerSample: Integer;
    ByteBuffer: TBytes;
    Error: string;
    Failed: Boolean;
  end;
  PDecodeWavSink = ^TDecodeWavSink;

function DecodeWavSinkCallback(aUserData: Pointer; aPCM: PInt32;
  aFrames, aChannels: Integer): Boolean;
var
  sink: PDecodeWavSink;
  bytesPerSample, byteCount: Integer;
begin
  sink := PDecodeWavSink(aUserData);
  Result := False;
  try
    bytesPerSample := sink^.BitsPerSample div 8;
    byteCount := aFrames * aChannels * bytesPerSample;
    if Length(sink^.ByteBuffer) < byteCount then
      SetLength(sink^.ByteBuffer, byteCount);
    EncodeWavSamples(aPCM, aFrames * aChannels, sink^.BitsPerSample,
      @sink^.ByteBuffer[0]);
    sink^.OutStream.WriteBuffer(sink^.ByteBuffer[0], byteCount);
    Result := True;
  except
    on e: Core_Exception do
    begin
      sink^.Failed := True;
      sink^.Error := e.Message;
      Result := False;
    end;
  end;
end;

function FLACDecodeStreamToWav(aFlacStream, aWavStream: TCore_Stream;
  out aError: string): Boolean;
var
  info: TFLACStreamInfo;
  decInfo: TFLACStreamInfo;
  dec: TFLACDecoder;
  sink: TDecodeWavSink;
  dataBytes: Int64;
  pcm: TFLACInt32Array;
  pcmInfo: TFLACStreamInfo;
  pad: Byte;
  decodeOk: Boolean;
begin
  Result := False;
  aError := '';
  if (aFlacStream = nil) or (aWavStream = nil) then
  begin
    aError := 'FLAC or WAV stream is nil';
    Exit;
  end;
  try
    if not FLACProbeStream(aFlacStream, info, aError) then
      Exit;
    if info.TotalSamples = 0 then
    begin
      { Unknown stream length: decode to memory first so the WAV header can
        carry the exact size. }
      aFlacStream.Position := 0;
      if not FLACDecodeStreamToPcm(aFlacStream, pcm, pcmInfo, aError) then
        Exit;
      if not FLACWriteWavStream(aWavStream, pcm, Integer(pcmInfo.TotalSamples),
        pcmInfo.SampleRate, pcmInfo.Channels, pcmInfo.BitsPerSample, aError) then
        Exit;
      Exit(True);
    end;

    decodeOk := False;
    aFlacStream.Position := 0;
    aWavStream.Position := 0;
    aWavStream.Size := 0;
    WriteWavHeader(aWavStream, info.SampleRate, info.Channels, info.BitsPerSample,
      info.TotalSamples, dataBytes);

    sink.OutStream := aWavStream;
    sink.Channels := info.Channels;
    sink.BitsPerSample := info.BitsPerSample;
    sink.Error := '';
    sink.Failed := False;
    SetLength(sink.ByteBuffer, 0);

    dec := TFLACDecoder.Create;
    try
      decodeOk := dec.DecodeStream(aFlacStream, DecodeWavSinkCallback, @sink, decInfo);
      if not decodeOk then
      begin
        if sink.Failed then
          aError := 'WAV write failed: ' + sink.Error
        else
          aError := dec.LastErrorMessage;
      end
      else if Odd(dataBytes) then
      begin
        pad := 0;
        aWavStream.WriteBuffer(pad, 1);
      end;
    finally
      dec.Free;
    end;
    Result := decodeOk;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function FLACDecodeToWavFile(const aFlacFile, aWavFile: string;
  out aError: string): Boolean;
var
  inFs, outFs: TCore_FileStream;
begin
  Result := False;
  aError := '';
  if not FileExists(aFlacFile) then
  begin
    aError := 'file not found: ' + aFlacFile;
    Exit;
  end;
  if SameText(ExpandFileName(aFlacFile), ExpandFileName(aWavFile)) then
  begin
    aError := 'input and output are the same file';
    Exit;
  end;
  try
    inFs := TCore_FileStream.Create(aFlacFile, fmOpenRead or fmShareDenyWrite);
    try
      outFs := TCore_FileStream.Create(aWavFile, fmCreate);
      try
        Result := FLACDecodeStreamToWav(inFs, outFs, aError);
      finally
        outFs.Free;
      end;
    finally
      inFs.Free;
    end;
    if not Result then
    begin
      DeleteFile(aWavFile);
      Exit;
    end;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

end.
