{ ****************************************************************************** }
{ * Z.AAC                                                                    * }
{ * ------------------------------------------------------------------------ * }
{ * Public facade of the standalone AAC-LC codec: WAV I/O, file conversion   * }
{ * and ADTS stream decoding/probing. The lower units (Z.AAC.Encoder,        * }
{ * Z.AAC.Decoder) deal in raw float32 PCM; everything that touches files,   * }
{ * WAV headers or memory buffers is handled here so host programs only      * }
{ * need this unit.                                                          * }
{ ****************************************************************************** }

unit GW.AAC;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{$R-}{$Q-}

interface

uses
  SysUtils, Classes, Z.Core, GW.AAC.Types, GW.AAC.Tables, GW.AAC.BitIO, GW.AAC.Huffman,
  GW.AAC.Filterbank, GW.AAC.Decoder, GW.AAC.Encoder, GW.AAC.M4A;

const
  AAC_LIBRARY_NAME = 'Z.AAC (ISO/IEC 14496-3 AAC-LC encoder + decoder)';
  AAC_LIBRARY_VERSION = '1.1';

{ Encode interleaved float32 PCM (range -1..1) into one or more ADTS frames
  appended to aStream. Supported rates: the 13 standard AAC rates; channels:
  1 or 2; bitrate 8..512 kbps. The output starts with the encoder priming
  frame, so decoded sample 1024 corresponds to source sample 0. }
function AACEncodePcm(const aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;

{ Decode every ADTS frame in a memory buffer into interleaved float32.
  aSamples receives frameCount * 1024 * channels samples (including the
  encoder priming frame when the stream came from this library). }
function AACDecodeStream(aData: PByte; aSize: Integer;
  out aInfo: TAACStreamInfo; out aSamples: TAACFloatArray;
  out aError: string): Boolean;

{ ---------------------------------------------------------------------------
  TCore_Stream API (primary). These routines perform all codec, WAV, ADTS and
  M4A work. Streams are read from position 0; write operations truncate the
  destination and write from position 0.
  --------------------------------------------------------------------------- }

{ WAV helpers. }
function AACProbeWavStream(aStream: TCore_Stream; out aInfo: TAACWavInfo;
  out aError: string): Boolean;
function AACProbeWavSizeStream(aStream: TCore_Stream; out aInfo: TAACWavInfo;
  out aError: string): Boolean;
function AACReadWavStream(aStream: TCore_Stream; var aPcm: array of Single;
  out aInfo: TAACWavInfo; out aError: string): Boolean;
function AACWriteWavStream(aStream: TCore_Stream; const aPcm: array of Single;
  aSampleRate, aChannels: Integer; out aError: string): Boolean;

{ ADTS encode/decode/probe helpers. }
function AACEncodeWavStream(aWavStream, aAdtsStream: TCore_Stream;
  aBitrateKbps: Integer; out aError: string): Boolean;
function AACProbeAdtsStream(aStream: TCore_Stream; out aInfo: TAACStreamInfo;
  out aError: string): Boolean;
function AACDecodeAdtsStream(aStream: TCore_Stream; out aInfo: TAACStreamInfo;
  out aSamples: TAACFloatArray; out aError: string): Boolean;
function AACDecodeAdtsStreamToWav(aAdtsStream, aWavStream: TCore_Stream;
  out aPcmFrames: Int64; out aError: string): Boolean;
function AACDecodeWavStream(aAdtsStream, aWavStream: TCore_Stream;
  out aPcmFrames: Int64; out aError: string): Boolean;
function AACDecodeToPcmStream(aStream: TCore_Stream; out aPcm: TAACFloatArray;
  out aInfo: TAACStreamInfo; out aError: string): Boolean;

{ M4A (ISO Base Media File Format, MP4 audio-only) encode/decode helpers.
  M4A stores raw AAC-LC access units; the encoder inserts the same priming
  frame as the ADTS path, and decoding returns all frames including priming. }
function AACM4AEncodePcm(const aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;
function AACM4AEncodeWavStream(aWavStream, aM4AStream: TCore_Stream;
  aBitrateKbps: Integer; out aError: string): Boolean;
function AACM4AProbeStream(aStream: TCore_Stream; out aInfo: TAACStreamInfo;
  out aError: string): Boolean;
function AACM4ADecodeToPcm(aM4AStream: TCore_Stream; out aPcm: TAACFloatArray;
  out aInfo: TAACStreamInfo; out aError: string): Boolean;
function AACM4ADecodeStreamToWav(aM4AStream, aWavStream: TCore_Stream;
  out aPcmFrames: Int64; out aError: string): Boolean;
function AACM4ADecodeWavStream(aM4AStream, aWavStream: TCore_Stream;
  out aPcmFrames: Int64; out aError: string): Boolean;

{ ---------------------------------------------------------------------------
  File convenience wrappers. Each opens a TCore_FileStream and delegates to
  its TCore_Stream counterpart above; no file format logic lives here.
  --------------------------------------------------------------------------- }
function AACEncodeWavFile(const aWavFile, aAacFile: string;
  aBitrateKbps: Integer; out aError: string): Boolean;
function AACDecodeWavFile(const aAacFile, aWavFile: string;
  out aPcmFrames: Int64; out aError: string): Boolean;
function AACDecodeToPcmFile(const aAacFile: string; out aPcm: TAACFloatArray;
  out aInfo: TAACStreamInfo; out aError: string): Boolean;
function AACProbeAdtsFile(const aFileName: string; out aInfo: TAACStreamInfo;
  out aError: string): Boolean;
function AACReadWavFile(const aFileName: string; var aPcm: array of Single;
  out aInfo: TAACWavInfo; out aError: string): Boolean;
function AACProbeWavSizeFile(const aFileName: string; out aInfo: TAACWavInfo;
  out aError: string): Boolean;
function AACWriteWavFile(const aFileName: string; const aPcm: array of Single;
  aSampleRate, aChannels: Integer; out aError: string): Boolean;
function AACM4AEncodeWavFile(const aWavFile, aM4AFile: string;
  aBitrateKbps: Integer; out aError: string): Boolean;
function AACM4AProbeFile(const aM4AFile: string; out aInfo: TAACStreamInfo;
  out aError: string): Boolean;
function AACM4ADecodeWavFile(const aM4AFile, aWavFile: string;
  out aPcmFrames: Int64; out aError: string): Boolean;

implementation

type
  TWavFormat = record
    FormatTag: Word;
    Channels: Word;
    SampleRate: Cardinal;
    BitsPerSample: Word;
    DataOffset: Int64;
    DataBytes: Int64;
  end;

function ReadU16(aStream: TCore_Stream): Word;
var
  b: array [0 .. 1] of Byte;
begin
  aStream.ReadBuffer(b[0], 2);
  Result := Word(b[0]) or (Word(b[1]) shl 8);
end;

function ReadU32(aStream: TCore_Stream): Cardinal;
var
  b: array [0 .. 3] of Byte;
begin
  aStream.ReadBuffer(b[0], 4);
  Result := Cardinal(b[0]) or (Cardinal(b[1]) shl 8) or
    (Cardinal(b[2]) shl 16) or (Cardinal(b[3]) shl 24);
end;

function ReadTag(aStream: TCore_Stream): string;
var
  b: array [0 .. 3] of Byte;
  i: Integer;
begin
  { Read four raw ASCII bytes and widen them one by one. Reading straight into
    a string would fill two bytes per character on Delphi's UnicodeString and
    turn 'RIFF' into 'R' plus a NUL. }
  aStream.ReadBuffer(b[0], 4);
  SetLength(Result, 4);
  for i := 0 to 3 do
    Result[i + 1] := Chr(b[i]);
end;

procedure WriteU16(aStream: TCore_Stream; aValue: Word);
var
  b: array [0 .. 1] of Byte;
begin
  b[0] := Byte(aValue and $FF);
  b[1] := Byte(aValue shr 8);
  aStream.WriteBuffer(b[0], 2);
end;

procedure WriteU32(aStream: TCore_Stream; aValue: Cardinal);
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
  b: array [0 .. 3] of Byte;
  i: Integer;
begin
  { Write the four ASCII characters one byte each. Copying directly from
    aTag[1] would write UTF-16 code units under Delphi's UnicodeString and
    produce 'R#0I#0' instead of 'RIFF' in the WAV header. }
  for i := 0 to 3 do
  begin
    if i < Length(aTag) then
      b[i] := Byte(Ord(aTag[i + 1]) and $FF)
    else
      b[i] := 0;
  end;
  aStream.WriteBuffer(b[0], 4);
end;

function ParseWav(aStream: TCore_Stream; var aFmt: TWavFormat;
  out aError: string): Boolean;
var
  tag: string;
  chunkSize, remaining, chunkStart: Int64;
  fileSize, pos: Int64;
  fmtBase: Word;
  b: array [0 .. 1] of Byte;
  tmp: array [0 .. 39] of Byte;
  n: Integer;
begin
  Result := False;
  aError := '';
  aFmt.FormatTag := 0;
  aFmt.Channels := 0;
  aFmt.SampleRate := 0;
  aFmt.BitsPerSample := 0;
  aFmt.DataOffset := 0;
  aFmt.DataBytes := 0;
  fileSize := aStream.Size;
  if fileSize < 12 then
  begin
    aError := 'file too small to be a WAV';
    Exit;
  end;
  aStream.Position := 0;
  tag := ReadTag(aStream);
  if tag <> 'RIFF' then
  begin
    aError := 'missing RIFF header';
    Exit;
  end;
  ReadU32(aStream);
  tag := ReadTag(aStream);
  if tag <> 'WAVE' then
  begin
    aError := 'missing WAVE header';
    Exit;
  end;
  while aStream.Position + 8 <= fileSize do
  begin
    tag := ReadTag(aStream);
    chunkSize := ReadU32(aStream);
    chunkStart := aStream.Position;
    remaining := fileSize - chunkStart;
    if chunkSize > remaining then
      chunkSize := remaining;
    if tag = 'fmt ' then
    begin
      if chunkSize < 16 then
      begin
        aError := 'fmt chunk too small';
        Exit;
      end;
      fmtBase := ReadU16(aStream);
      aFmt.Channels := ReadU16(aStream);
      aFmt.SampleRate := ReadU32(aStream);
      ReadU32(aStream);
      ReadU16(aStream);
      aFmt.BitsPerSample := ReadU16(aStream);
      aFmt.FormatTag := fmtBase;
      if (fmtBase = $FFFE) and (chunkSize >= 40) then
      begin
        { WAVE_FORMAT_EXTENSIBLE: the subformat GUID starts with the tag }
        n := 24;
        aStream.ReadBuffer(tmp[0], n);
        b[0] := tmp[0];
        b[1] := tmp[1];
        aFmt.FormatTag := Word(b[0]) or (Word(b[1]) shl 8);
      end;
    end
    else if tag = 'data' then
    begin
      aFmt.DataOffset := aStream.Position;
      aFmt.DataBytes := chunkSize;
      Break;
    end;
    { Skip any unread payload of this chunk plus its pad byte. The position
      must be derived from the chunk start: the fmt reader already consumed
      part of the payload, so adding chunkSize to the current position would
      jump past the following chunk header. }
    pos := chunkStart + chunkSize + (chunkSize and 1);
    if pos > fileSize then
      pos := fileSize;
    aStream.Position := pos;
  end;
  if (aFmt.SampleRate = 0) or (aFmt.Channels = 0) or (aFmt.BitsPerSample = 0) then
  begin
    aError := 'WAV fmt chunk missing or invalid';
    Exit;
  end;
  if (aFmt.FormatTag <> 1) and (aFmt.FormatTag <> 3) then
  begin
    aError := Format('unsupported WAV format tag %d', [aFmt.FormatTag]);
    Exit;
  end;
  if aFmt.FormatTag = 3 then
  begin
    if aFmt.BitsPerSample <> 32 then
    begin
      aError := 'only 32 bit float WAV is supported';
      Exit;
    end;
  end
  else
  begin
    if not ((aFmt.BitsPerSample = 8) or (aFmt.BitsPerSample = 16) or
      (aFmt.BitsPerSample = 24) or (aFmt.BitsPerSample = 32)) then
    begin
      aError := Format('unsupported PCM bits per sample %d', [aFmt.BitsPerSample]);
      Exit;
    end;
  end;
  Result := True;
end;

function ReadStreamAll(aStream: TCore_Stream; out aData: TBytes;
  out aError: string): Boolean;
var
  sz: Int64;
begin
  Result := False;
  SetLength(aData, 0);
  aError := '';
  if aStream = nil then
  begin
    aError := 'nil stream';
    Exit;
  end;
  try
    sz := aStream.Size;
    if sz < 0 then
    begin
      aError := 'stream has invalid size';
      Exit;
    end;
    if sz > High(Integer) then
    begin
      aError := 'stream too large for memory buffer';
      Exit;
    end;
    aStream.Position := 0;
    SetLength(aData, Integer(sz));
    if sz > 0 then
      aStream.ReadBuffer(aData[0], Integer(sz));
    Result := True;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function AACProbeWavStream(aStream: TCore_Stream; out aInfo: TAACWavInfo;
  out aError: string): Boolean;
var
  fmt: TWavFormat;
  bytesPerFrame: Integer;
begin
  Result := False;
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.BitsPerSample := 0;
  aInfo.IsFloat := False;
  aInfo.Frames := 0;
  aError := '';
  if aStream = nil then
  begin
    aError := 'nil WAV stream';
    Exit;
  end;
  try
    if not ParseWav(aStream, fmt, aError) then
      Exit;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Exit;
    end;
  end;
  bytesPerFrame := Integer(fmt.Channels) * (Integer(fmt.BitsPerSample) div 8);
  if bytesPerFrame <= 0 then
  begin
    aError := 'invalid WAV frame size';
    Exit;
  end;
  aInfo.SampleRate := Integer(fmt.SampleRate);
  aInfo.Channels := Integer(fmt.Channels);
  aInfo.BitsPerSample := Integer(fmt.BitsPerSample);
  aInfo.IsFloat := fmt.FormatTag = 3;
  aInfo.Frames := fmt.DataBytes div bytesPerFrame;
  Result := True;
end;

function AACProbeWavSizeStream(aStream: TCore_Stream; out aInfo: TAACWavInfo;
  out aError: string): Boolean;
begin
  Result := AACProbeWavStream(aStream, aInfo, aError);
end;

function AACProbeWavSizeFile(const aFileName: string; out aInfo: TAACWavInfo;
  out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.BitsPerSample := 0;
  aInfo.IsFloat := False;
  aInfo.Frames := 0;
  aError := '';
  if not FileExists(aFileName) then
  begin
    aError := 'file not found: ' + aFileName;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
    try
      Result := AACProbeWavStream(fs, aInfo, aError);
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

function AACReadWavStream(aStream: TCore_Stream; var aPcm: array of Single;
  out aInfo: TAACWavInfo; out aError: string): Boolean;
var
  fmt: TWavFormat;
  raw: TBytes;
  frames, total, i: Int64;
  p16: PSmallInt;
  p32: PInteger;
  pf: PSingle;
  v24: Integer;
  bytesPerSample, bytesPerFrame: Integer;
begin
  Result := False;
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.BitsPerSample := 0;
  aInfo.IsFloat := False;
  aInfo.Frames := 0;
  aError := '';
  if aStream = nil then
  begin
    aError := 'nil WAV stream';
    Exit;
  end;
  try
    if not ParseWav(aStream, fmt, aError) then
      Exit;
    aInfo.SampleRate := Integer(fmt.SampleRate);
    aInfo.Channels := Integer(fmt.Channels);
    aInfo.BitsPerSample := Integer(fmt.BitsPerSample);
    aInfo.IsFloat := fmt.FormatTag = 3;
    if fmt.DataBytes <= 0 then
    begin
      aInfo.Frames := 0;
      Result := True;
      Exit;
    end;
    if fmt.DataBytes > High(Integer) then
    begin
      aError := 'WAV data chunk too large for memory buffer';
      Exit;
    end;
    SetLength(raw, Integer(fmt.DataBytes));
    aStream.Position := fmt.DataOffset;
    aStream.ReadBuffer(raw[0], Integer(fmt.DataBytes));
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Exit;
    end;
  end;

  bytesPerSample := fmt.BitsPerSample div 8;
  bytesPerFrame := Integer(fmt.Channels) * bytesPerSample;
  frames := fmt.DataBytes div bytesPerFrame;
  aInfo.Frames := frames;
  total := frames * Integer(fmt.Channels);
  if Length(aPcm) < total then
  begin
    aError := 'output buffer too small';
    Exit;
  end;
  if fmt.FormatTag = 3 then
  begin
    pf := @raw[0];
    i := 0;
    while i < total do
    begin
      if pf[i] = pf[i] then
        aPcm[i] := pf[i]
      else
        aPcm[i] := 0;
      Inc(i);
    end;
  end
  else
  begin
    case fmt.BitsPerSample of
      8:
        begin
          i := 0;
          while i < total do
          begin
            aPcm[i] := (Integer(raw[i]) - 128) / 128.0;
            Inc(i);
          end;
        end;
      16:
        begin
          p16 := @raw[0];
          i := 0;
          while i < total do
          begin
            aPcm[i] := p16[i] / 32768.0;
            Inc(i);
          end;
        end;
      24:
        begin
          i := 0;
          while i < total do
          begin
            v24 := Integer(raw[i * 3]) or (Integer(raw[i * 3 + 1]) shl 8) or
              (Integer(raw[i * 3 + 2]) shl 16);
            if (v24 and $800000) <> 0 then
              Dec(v24, $1000000);
            aPcm[i] := v24 / 8388608.0;
            Inc(i);
          end;
        end;
      32:
        begin
          p32 := @raw[0];
          i := 0;
          while i < total do
          begin
            aPcm[i] := p32[i] / 2147483648.0;
            Inc(i);
          end;
        end;
    end;
  end;
  Result := True;
end;

function AACReadWavFile(const aFileName: string; var aPcm: array of Single;
  out aInfo: TAACWavInfo; out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.BitsPerSample := 0;
  aInfo.IsFloat := False;
  aInfo.Frames := 0;
  aError := '';
  if not FileExists(aFileName) then
  begin
    aError := 'file not found: ' + aFileName;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
    try
      Result := AACReadWavStream(fs, aPcm, aInfo, aError);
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

function AACWriteWavStream(aStream: TCore_Stream; const aPcm: array of Single;
  aSampleRate, aChannels: Integer; out aError: string): Boolean;
var
  frames, total, i: Int64;
  v: Integer;
  buf: array of Byte;
  bufCount: Integer;
  dataBytes: Cardinal;
begin
  Result := False;
  aError := '';
  if aStream = nil then
  begin
    aError := 'nil WAV stream';
    Exit;
  end;
  if aChannels <= 0 then
  begin
    aError := 'channel count must be positive';
    Exit;
  end;
  if aSampleRate <= 0 then
  begin
    aError := 'sample rate must be positive';
    Exit;
  end;
  frames := Length(aPcm) div aChannels;
  if frames * aChannels * 2 > $FFFFFF00 then
  begin
    aError := 'PCM too long for a 32 bit RIFF WAV';
    Exit;
  end;
  dataBytes := Cardinal(frames * aChannels * 2);
  try
    aStream.Position := 0;
    aStream.Size := 0;
    WriteTag(aStream, 'RIFF');
    WriteU32(aStream, 36 + dataBytes);
    WriteTag(aStream, 'WAVE');
    WriteTag(aStream, 'fmt ');
    WriteU32(aStream, 16);
    WriteU16(aStream, 1);
    WriteU16(aStream, Word(aChannels));
    WriteU32(aStream, Cardinal(aSampleRate));
    WriteU32(aStream, Cardinal(aSampleRate * aChannels * 2));
    WriteU16(aStream, Word(aChannels * 2));
    WriteU16(aStream, 16);
    WriteTag(aStream, 'data');
    WriteU32(aStream, dataBytes);
    total := frames * aChannels;
    SetLength(buf, 16384);
    bufCount := 0;
    i := 0;
    while i < total do
    begin
      if aPcm[i] <> aPcm[i] then
        v := 0
      else if aPcm[i] >= 1.0 then
        v := 32767
      else if aPcm[i] <= -1.0 then
        v := -32768
      else
        v := Round(aPcm[i] * 32767);
      if v > 32767 then
        v := 32767;
      if v < -32768 then
        v := -32768;
      if bufCount + 2 > Length(buf) then
      begin
        if bufCount > 0 then
          aStream.WriteBuffer(buf[0], bufCount);
        bufCount := 0;
      end;
      buf[bufCount] := Byte(Word(v) and $FF);
      buf[bufCount + 1] := Byte(Word(v) shr 8);
      Inc(bufCount, 2);
      Inc(i);
    end;
    if bufCount > 0 then
      aStream.WriteBuffer(buf[0], bufCount);
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
      Exit;
    end;
  end;
  Result := True;
end;

function AACWriteWavFile(const aFileName: string; const aPcm: array of Single;
  aSampleRate, aChannels: Integer; out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  aError := '';
  try
    fs := TCore_FileStream.Create(aFileName, fmCreate);
    try
      Result := AACWriteWavStream(fs, aPcm, aSampleRate, aChannels, aError);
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

function AACEncodePcm(const aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;
var
  enc: TAACEncoder;
begin
  Result := False;
  aError := '';
  if aStream = nil then
  begin
    aError := 'nil output stream';
    Exit;
  end;
  enc := TAACEncoder.Create(aSampleRate, aChannels, aBitrateKbps);
  try
    if not enc.IsValid then
    begin
      aError := enc.ErrorMessage;
      Exit;
    end;
    if not enc.EncodePcm(aPcm, aFrames, aStream, aError) then
      Exit;
    Result := enc.Finish(aStream, aError);
  finally
    enc.Free;
  end;
end;

function ReadWavForEncode(aWavStream: TCore_Stream; out aPcm: TAACFloatArray;
  out aInfo: TAACWavInfo; out aError: string): Boolean;
var
  total: Int64;
begin
  Result := False;
  SetLength(aPcm, 0);
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.BitsPerSample := 0;
  aInfo.IsFloat := False;
  aInfo.Frames := 0;
  aError := '';
  if aWavStream = nil then
  begin
    aError := 'nil WAV stream';
    Exit;
  end;
  if not AACProbeWavStream(aWavStream, aInfo, aError) then
    Exit;
  if (aInfo.Channels <> 1) and (aInfo.Channels <> 2) then
  begin
    aError := 'AAC-LC library supports mono/stereo WAV input only';
    Exit;
  end;
  if AACSampleRateIndex(aInfo.SampleRate) < 0 then
  begin
    aError := Format('sample rate %d is not an AAC standard rate',
      [aInfo.SampleRate]);
    Exit;
  end;
  total := aInfo.Frames * aInfo.Channels;
  if total > High(Integer) then
  begin
    aError := 'WAV too long for AAC encoder input buffer';
    Exit;
  end;
  SetLength(aPcm, Integer(total));
  if not AACReadWavStream(aWavStream, aPcm, aInfo, aError) then
    Exit;
  Result := True;
end;

function AACEncodeWavStream(aWavStream, aAdtsStream: TCore_Stream;
  aBitrateKbps: Integer; out aError: string): Boolean;
var
  info: TAACWavInfo;
  pcm: TAACFloatArray;
  p: PSingle;
begin
  Result := False;
  aError := '';
  if aAdtsStream = nil then
  begin
    aError := 'nil output stream';
    Exit;
  end;
  if not ReadWavForEncode(aWavStream, pcm, info, aError) then
    Exit;
  if Length(pcm) > 0 then
    p := @pcm[0]
  else
    p := nil;
  Result := AACEncodePcm(p, info.Frames, info.SampleRate, info.Channels,
    aBitrateKbps, aAdtsStream, aError);
end;

function AACEncodeWavFile(const aWavFile, aAacFile: string;
  aBitrateKbps: Integer; out aError: string): Boolean;
var
  wf, ofs: TCore_FileStream;
begin
  Result := False;
  aError := '';
  if not FileExists(aWavFile) then
  begin
    aError := 'file not found: ' + aWavFile;
    Exit;
  end;
  try
    wf := TCore_FileStream.Create(aWavFile, fmOpenRead or fmShareDenyWrite);
    try
      ofs := TCore_FileStream.Create(aAacFile, fmCreate);
      try
        Result := AACEncodeWavStream(wf, ofs, aBitrateKbps, aError);
      finally
        ofs.Free;
      end;
    finally
      wf.Free;
    end;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function AACDecodeStream(aData: PByte; aSize: Integer;
  out aInfo: TAACStreamInfo; out aSamples: TAACFloatArray;
  out aError: string): Boolean;
var
  pos, consumed, i, framesOut, chSamples: Integer;
  hdr: TAACAdtsHeader;
  dec: TAACDecoder;
  rateIdx, channels: Integer;
  frameBuf: array [0 .. AAC_MAX_CHANNELS * AAC_FRAME_SAMPLES - 1] of Single;
  cap, len: Integer;
begin
  Result := False;
  aError := '';
  FillChar(aInfo, SizeOf(aInfo), 0);
  SetLength(aSamples, 0);
  if (aData = nil) or (aSize < AAC_ADTS_HEADER_BYTES) then
  begin
    aError := 'empty or too short AAC stream';
    Exit;
  end;
  if not AACParseAdtsHeader(aData, aSize, hdr) then
  begin
    aError := 'invalid first ADTS header';
    Exit;
  end;
  rateIdx := hdr.SampleRateIndex;
  channels := hdr.ChannelConfig;
  aInfo.SampleRate := hdr.SampleRate;
  aInfo.SampleRateIndex := rateIdx;
  aInfo.Channels := channels;
  aInfo.Profile := hdr.Profile;
  aInfo.ObjectType := hdr.ObjectType;
  aInfo.TotalBytes := aSize;
  aInfo.MinFrameBytes := MaxInt;
  aInfo.MaxFrameBytes := 0;
  aInfo.HasCRC := hdr.HasCRC;
  dec := TAACDecoder.Create(rateIdx, channels);
  try
    pos := 0;
    len := 0;
    cap := 0;
    while pos < aSize do
    begin
      if not AACParseAdtsHeader(aData + pos, aSize - pos, hdr) then
      begin
        aError := Format('invalid ADTS header at byte %d', [pos]);
        Exit;
      end;
      if (hdr.SampleRateIndex <> rateIdx) or (hdr.ChannelConfig <> channels) then
      begin
        aError := 'ADTS stream changes format between frames';
        Exit;
      end;
      if pos + hdr.FrameLength > aSize then
      begin
        aError := Format('truncated ADTS frame at byte %d', [pos]);
        Exit;
      end;
      if hdr.HasCRC then
        aInfo.HasCRC := True;
      if hdr.FrameLength < aInfo.MinFrameBytes then
        aInfo.MinFrameBytes := hdr.FrameLength;
      if hdr.FrameLength > aInfo.MaxFrameBytes then
        aInfo.MaxFrameBytes := hdr.FrameLength;
      if not dec.DecodeAdtsFrame(aData + pos, hdr.FrameLength, @frameBuf[0],
        AAC_FRAME_SAMPLES, framesOut, aError) then
      begin
        aError := Format('frame %d: %s', [aInfo.FrameCount, aError]);
        Exit;
      end;
      chSamples := framesOut * channels;
      if len + chSamples > cap then
      begin
        if cap = 0 then
          cap := 65536;
        while cap < len + chSamples do
          cap := cap * 2;
        SetLength(aSamples, cap);
      end;
      for i := 0 to chSamples - 1 do
        aSamples[len + i] := frameBuf[i];
      Inc(len, chSamples);
      Inc(aInfo.FrameCount);
      consumed := hdr.FrameLength;
      Inc(pos, consumed);
    end;
    SetLength(aSamples, len);
    if aInfo.FrameCount = 0 then
    begin
      aError := 'no ADTS frames';
      Exit;
    end;
    Result := True;
  finally
    dec.Free;
  end;
end;

function ProbeAdtsData(aData: PByte; aSize: Integer;
  out aInfo: TAACStreamInfo; out aError: string): Boolean;
var
  hdr: TAACAdtsHeader;
  pos, rateIdx, channels: Integer;
begin
  Result := False;
  aError := '';
  FillChar(aInfo, SizeOf(aInfo), 0);
  if (aData = nil) or (aSize < AAC_ADTS_HEADER_BYTES) then
  begin
    aError := 'file too small for ADTS';
    Exit;
  end;
  if not AACParseAdtsHeader(aData, aSize, hdr) then
  begin
    aError := 'invalid first ADTS header';
    Exit;
  end;
  rateIdx := hdr.SampleRateIndex;
  channels := hdr.ChannelConfig;
  aInfo.SampleRate := hdr.SampleRate;
  aInfo.SampleRateIndex := rateIdx;
  aInfo.Channels := channels;
  aInfo.Profile := hdr.Profile;
  aInfo.ObjectType := hdr.ObjectType;
  aInfo.TotalBytes := aSize;
  aInfo.MinFrameBytes := MaxInt;
  aInfo.MaxFrameBytes := 0;
  pos := 0;
  while pos < aSize do
  begin
    if not AACParseAdtsHeader(aData + pos, aSize - pos, hdr) then
    begin
      aError := Format('invalid ADTS header at byte %d', [pos]);
      Exit;
    end;
    if pos + hdr.FrameLength > aSize then
    begin
      aError := Format('truncated ADTS frame at byte %d', [pos]);
      Exit;
    end;
    if (hdr.SampleRateIndex <> rateIdx) or (hdr.ChannelConfig <> channels) then
    begin
      aError := 'ADTS stream changes format between frames';
      Exit;
    end;
    if hdr.HasCRC then
      aInfo.HasCRC := True;
    if hdr.FrameLength < aInfo.MinFrameBytes then
      aInfo.MinFrameBytes := hdr.FrameLength;
    if hdr.FrameLength > aInfo.MaxFrameBytes then
      aInfo.MaxFrameBytes := hdr.FrameLength;
    Inc(aInfo.FrameCount);
    Inc(pos, hdr.FrameLength);
  end;
  Result := aInfo.FrameCount > 0;
end;

function AACProbeAdtsStream(aStream: TCore_Stream; out aInfo: TAACStreamInfo;
  out aError: string): Boolean;
var
  data: TBytes;
begin
  Result := False;
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if not ReadStreamAll(aStream, data, aError) then
    Exit;
  if Length(data) = 0 then
  begin
    aError := 'empty ADTS stream';
    Exit;
  end;
  Result := ProbeAdtsData(@data[0], Length(data), aInfo, aError);
end;

function AACProbeAdtsFile(const aFileName: string; out aInfo: TAACStreamInfo;
  out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  aError := '';
  FillChar(aInfo, SizeOf(aInfo), 0);
  if not FileExists(aFileName) then
  begin
    aError := 'file not found: ' + aFileName;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
    try
      Result := AACProbeAdtsStream(fs, aInfo, aError);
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

function AACDecodeAdtsStream(aStream: TCore_Stream; out aInfo: TAACStreamInfo;
  out aSamples: TAACFloatArray; out aError: string): Boolean;
var
  data: TBytes;
begin
  Result := False;
  aError := '';
  FillChar(aInfo, SizeOf(aInfo), 0);
  SetLength(aSamples, 0);
  if not ReadStreamAll(aStream, data, aError) then
    Exit;
  if Length(data) = 0 then
  begin
    aError := 'empty ADTS stream';
    Exit;
  end;
  Result := AACDecodeStream(@data[0], Length(data), aInfo, aSamples, aError);
end;

function AACDecodeAdtsStreamToWav(aAdtsStream, aWavStream: TCore_Stream;
  out aPcmFrames: Int64; out aError: string): Boolean;
var
  pcm: TAACFloatArray;
  info: TAACStreamInfo;
begin
  Result := False;
  aPcmFrames := 0;
  aError := '';
  if not AACDecodeAdtsStream(aAdtsStream, info, pcm, aError) then
    Exit;
  if not AACWriteWavStream(aWavStream, pcm, info.SampleRate, info.Channels,
    aError) then
    Exit;
  aPcmFrames := Int64(info.FrameCount) * AAC_FRAME_SAMPLES;
  Result := True;
end;

function AACDecodeWavStream(aAdtsStream, aWavStream: TCore_Stream;
  out aPcmFrames: Int64; out aError: string): Boolean;
begin
  Result := AACDecodeAdtsStreamToWav(aAdtsStream, aWavStream, aPcmFrames,
    aError);
end;

function AACDecodeToPcmStream(aStream: TCore_Stream; out aPcm: TAACFloatArray;
  out aInfo: TAACStreamInfo; out aError: string): Boolean;
begin
  Result := AACDecodeAdtsStream(aStream, aInfo, aPcm, aError);
end;

function AACDecodeToPcmFile(const aAacFile: string; out aPcm: TAACFloatArray;
  out aInfo: TAACStreamInfo; out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  aError := '';
  SetLength(aPcm, 0);
  FillChar(aInfo, SizeOf(aInfo), 0);
  if not FileExists(aAacFile) then
  begin
    aError := 'file not found: ' + aAacFile;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aAacFile, fmOpenRead or fmShareDenyWrite);
    try
      Result := AACDecodeToPcmStream(fs, aPcm, aInfo, aError);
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

function AACDecodeWavFile(const aAacFile, aWavFile: string;
  out aPcmFrames: Int64; out aError: string): Boolean;
var
  infs, ofs: TCore_FileStream;
begin
  Result := False;
  aPcmFrames := 0;
  aError := '';
  if not FileExists(aAacFile) then
  begin
    aError := 'file not found: ' + aAacFile;
    Exit;
  end;
  try
    infs := TCore_FileStream.Create(aAacFile, fmOpenRead or fmShareDenyWrite);
    try
      ofs := TCore_FileStream.Create(aWavFile, fmCreate);
      try
        Result := AACDecodeAdtsStreamToWav(infs, ofs, aPcmFrames, aError);
      finally
        ofs.Free;
      end;
    finally
      infs.Free;
    end;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      aPcmFrames := 0;
      Result := False;
    end;
  end;
end;

function AACM4AEncodePcm(const aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;
var
  adts: TCore_MemoryStream;
  p: PByte;
begin
  Result := False;
  aError := '';
  if aStream = nil then
  begin
    aError := 'nil output stream';
    Exit;
  end;
  adts := TCore_MemoryStream.Create;
  try
    if not AACEncodePcm(aPcm, aFrames, aSampleRate, aChannels, aBitrateKbps,
      adts, aError) then
      Exit;
    if adts.Size <= 0 then
    begin
      aError := 'AAC encoder produced no output';
      Exit;
    end;
    if adts.Size > High(Integer) then
    begin
      aError := 'ADTS intermediate stream too large';
      Exit;
    end;
    p := PByte(adts.Memory);
    Result := AACM4AWriteFromAdts(p, Integer(adts.Size), aStream, aError);
  finally
    adts.Free;
  end;
end;

function AACM4AEncodeWavStream(aWavStream, aM4AStream: TCore_Stream;
  aBitrateKbps: Integer; out aError: string): Boolean;
var
  info: TAACWavInfo;
  pcm: TAACFloatArray;
  p: PSingle;
begin
  Result := False;
  aError := '';
  if aM4AStream = nil then
  begin
    aError := 'nil output stream';
    Exit;
  end;
  if not ReadWavForEncode(aWavStream, pcm, info, aError) then
    Exit;
  if Length(pcm) > 0 then
    p := @pcm[0]
  else
    p := nil;
  Result := AACM4AEncodePcm(p, info.Frames, info.SampleRate, info.Channels,
    aBitrateKbps, aM4AStream, aError);
end;

function AACM4AEncodeWavFile(const aWavFile, aM4AFile: string;
  aBitrateKbps: Integer; out aError: string): Boolean;
var
  wf, ofs: TCore_FileStream;
begin
  Result := False;
  aError := '';
  if not FileExists(aWavFile) then
  begin
    aError := 'file not found: ' + aWavFile;
    Exit;
  end;
  try
    wf := TCore_FileStream.Create(aWavFile, fmOpenRead or fmShareDenyWrite);
    try
      ofs := TCore_FileStream.Create(aM4AFile, fmCreate);
      try
        Result := AACM4AEncodeWavStream(wf, ofs, aBitrateKbps, aError);
      finally
        ofs.Free;
      end;
    finally
      wf.Free;
    end;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function AACM4AProbeStream(aStream: TCore_Stream; out aInfo: TAACStreamInfo;
  out aError: string): Boolean;
var
  data: TBytes;
begin
  Result := False;
  aError := '';
  FillChar(aInfo, SizeOf(aInfo), 0);
  if not ReadStreamAll(aStream, data, aError) then
    Exit;
  if Length(data) = 0 then
  begin
    aError := 'empty M4A stream';
    Exit;
  end;
  Result := AACM4AProbeData(@data[0], Length(data), aInfo, aError);
end;

function AACM4AProbeFile(const aM4AFile: string; out aInfo: TAACStreamInfo;
  out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  aError := '';
  FillChar(aInfo, SizeOf(aInfo), 0);
  if not FileExists(aM4AFile) then
  begin
    aError := 'file not found: ' + aM4AFile;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aM4AFile, fmOpenRead or fmShareDenyWrite);
    try
      Result := AACM4AProbeStream(fs, aInfo, aError);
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

function AACM4ADecodeToPcm(aM4AStream: TCore_Stream; out aPcm: TAACFloatArray;
  out aInfo: TAACStreamInfo; out aError: string): Boolean;
var
  data, adts: TBytes;
  m4aInfo, decInfo: TAACStreamInfo;
  decSamples: TAACFloatArray;
begin
  Result := False;
  aError := '';
  SetLength(aPcm, 0);
  FillChar(aInfo, SizeOf(aInfo), 0);
  if not ReadStreamAll(aM4AStream, data, aError) then
    Exit;
  if Length(data) = 0 then
  begin
    aError := 'empty M4A stream';
    Exit;
  end;
  if not AACM4AExtractAdts(@data[0], Length(data), adts, m4aInfo, aError) then
    Exit;
  if Length(adts) = 0 then
  begin
    aError := 'M4A contains no audio samples';
    Exit;
  end;
  if not AACDecodeStream(@adts[0], Length(adts), decInfo, decSamples,
    aError) then
    Exit;
  if (decInfo.SampleRate <> m4aInfo.SampleRate) or
    (decInfo.Channels <> m4aInfo.Channels) or
    (decInfo.FrameCount <> m4aInfo.FrameCount) then
  begin
    aError := 'M4A sample table and decoded AAC stream disagree';
    Exit;
  end;
  aPcm := decSamples;
  aInfo := m4aInfo;
  Result := True;
end;

function AACM4ADecodeStreamToWav(aM4AStream, aWavStream: TCore_Stream;
  out aPcmFrames: Int64; out aError: string): Boolean;
var
  pcm: TAACFloatArray;
  info: TAACStreamInfo;
begin
  Result := False;
  aPcmFrames := 0;
  aError := '';
  if not AACM4ADecodeToPcm(aM4AStream, pcm, info, aError) then
    Exit;
  if not AACWriteWavStream(aWavStream, pcm, info.SampleRate, info.Channels,
    aError) then
    Exit;
  aPcmFrames := Int64(info.FrameCount) * AAC_FRAME_SAMPLES;
  Result := True;
end;

function AACM4ADecodeWavStream(aM4AStream, aWavStream: TCore_Stream;
  out aPcmFrames: Int64; out aError: string): Boolean;
begin
  Result := AACM4ADecodeStreamToWav(aM4AStream, aWavStream, aPcmFrames, aError);
end;

function AACM4ADecodeWavFile(const aM4AFile, aWavFile: string;
  out aPcmFrames: Int64; out aError: string): Boolean;
var
  infs, ofs: TCore_FileStream;
begin
  Result := False;
  aPcmFrames := 0;
  aError := '';
  if not FileExists(aM4AFile) then
  begin
    aError := 'file not found: ' + aM4AFile;
    Exit;
  end;
  try
    infs := TCore_FileStream.Create(aM4AFile, fmOpenRead or fmShareDenyWrite);
    try
      ofs := TCore_FileStream.Create(aWavFile, fmCreate);
      try
        Result := AACM4ADecodeStreamToWav(infs, ofs, aPcmFrames, aError);
      finally
        ofs.Free;
      end;
    finally
      infs.Free;
    end;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      aPcmFrames := 0;
      Result := False;
    end;
  end;
end;

end.
