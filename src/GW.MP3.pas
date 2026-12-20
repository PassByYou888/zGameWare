unit GW.MP3;

{ Convenience layer over the Layer III encoder and decoder.

  The lower units (Z.MP3.Encoder, Z.MP3.Decoder) deal in raw float32 PCM and
  streams; almost every caller however has a WAV file on one side and an MP3
  file on the other. This unit hides that plumbing behind two calls:

    MP3EncodeWavFile('in.wav', 'out.mp3', 128, err);
    MP3DecodeToWavFile('out.mp3', 'back.wav', err);

  Everything is plain 16 bit PCM / IEEE float WAV in, 16 bit PCM WAV out, which
  is what the demos and the platform tests exchange. }

{$IFDEF FPC}{$MODE DELPHI}{$ENDIF}
{ Pointer arithmetic on PByte/PSingle, needed for Delphi which does not
  index pointers implicitly. }
{$POINTERMATH ON}
{ Range and overflow checks: the DSP code narrows deliberately and is
  bit exact with them off, which is the FPC default. Delphi defaults to on. }
{$R-}{$Q-}
{$H+}

interface

uses
  SysUtils, Classes, Z.Core,
  GW.MP3.Types, GW.MP3.Encoder, GW.MP3.Decoder, GW.MP3.Simd;

const
  { Human readable library tag, also shown by the hello world demo. }
  MP3_LIBRARY_NAME = 'Z.MP3 (MPEG-1 Layer III encoder + decoder)';
  { 1.1 adds the variable bitrate path in Z.MP3.Encoder and the VbrTargetSnr
    field; nothing in the constant bitrate path changed, and the CBR logs are
    identical to 1.0 byte for byte.
    1.2 uses the bit reservoir in the constant bitrate path: a frame may start
    its main data inside the slack the previous payloads left, so the frame
    budget is no longer the only thing rate control can spend. Every stream
    is different from 1.1 as a result, by design, and the golden logs moved
    with it. No API change.
    1.3 allocates the leftover bits of a frame across its granules instead of
    giving all of them the same quantiser offset: worth about a decibel at
    128 kbps stereo and neutral elsewhere, measured in README "Bit allocation
    inside a frame". Streams of real material differ from 1.2; a pure tone plans
    the same bytes, because its slack never reaches the allocation threshold.
    No API change.
    1.4 emits the start and stop blocks around a run of short granules, so the
    mode no longer changes window types without the windows that enter and leave
    it. Only streams that enable short blocks differ - MP3EncoderShortThreshold
    still defaults to zero, and the default path is byte for byte the 1.3
    bitstream. No API change.
    1.5 stops sending the last two MDCT lines. They are 21.97 and 22.05 kHz at
    44.1 kHz, and they were the only place where a stream this encoder writes
    decoded differently in another decoder - white noise at 96 kbps per channel
    came back 0.5 percent apart from ffmpeg, all of it at the very top. Every
    stream of broad band material differs from 1.4 as a result; tones and music
    below 21.9 kHz plan the same bytes. No API change. }
  MP3_LIBRARY_VERSION = '1.5';

type
  { What a WAV file turned out to contain. Samples are always converted to the
    float32 range -1..1 before they reach the encoder. }
  TMP3WavInfo = record
    SampleRate: Integer;
    Channels: Integer;
    Frames: Int64;
    BitsPerSample: Integer;
    IsFloat: Boolean;
  end;

{ TCore_Stream layer. Every stream must be seekable and is read from
  position 0 unless stated otherwise. Output streams are truncated to zero
  length before writing. The File helpers below are thin wrappers that open a
  TCore_FileStream and delegate to these stream routines. }
function MP3ReadWavStream(aStream: TCore_Stream; var aPcm: array of Single;
  out aInfo: TMP3WavInfo; out aError: string): Boolean;
function MP3ProbeWavStream(aStream: TCore_Stream; out aInfo: TMP3WavInfo;
  out aError: string): Boolean;
function MP3ProbeWavSizeStream(aStream: TCore_Stream; out aInfo: TMP3WavInfo;
  out aError: string): Boolean;
function MP3WriteWavStream(aStream: TCore_Stream; const aPcm: array of Single;
  aSampleRate, aChannels: Integer; out aError: string): Boolean;
function MP3EncodeWavStream(aWavStream, aMp3Stream: TCore_Stream;
  aBitrateKbps: Integer; out aError: string): Boolean;
function MP3DecodeToWavStream(aMp3Stream, aWavStream: TCore_Stream;
  out aError: string): Boolean;
function MP3ProbeMp3Stream(aStream: TCore_Stream; out aInfo: TMP3WavInfo;
  out aError: string): Boolean;

{ File helpers. These only open TCore_FileStream and call the stream API. }
function MP3EncodeWavFile(const aWavFile, aMp3File: string; aBitrateKbps: Integer;
  out aError: string): Boolean;
function MP3DecodeToWavFile(const aMp3File, aWavFile: string;
  out aError: string): Boolean;
function MP3ReadWavFile(const aFileName: string; var aPcm: array of Single;
  out aInfo: TMP3WavInfo; out aError: string): Boolean;
function MP3ProbeWavSizeFile(const aFileName: string; out aInfo: TMP3WavInfo;
  out aError: string): Boolean;
function MP3WriteWavFile(const aFileName: string; const aPcm: array of Single;
  aSampleRate, aChannels: Integer; out aError: string): Boolean;
function MP3ProbeMp3File(const aFileName: string; out aInfo: TMP3WavInfo;
  out aError: string): Boolean;

{ Same as MP3EncodeWavFile but for samples already in memory. aPcm holds
  interleaved float32 frames; the output stream is truncated before writing. }
function MP3EncodePcm(const aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;

{ ---------------------------------------------------------------------------
  Optional assembler acceleration

  The decoder's synthesis filterbank exists twice: as portable Pascal and, on
  Windows x86 / x64, as hand written SSE2. The Pascal path is the reference and
  runs everywhere; the kernels are a speed option the host application turns on
  or off at any time, for one file or for the whole run.

    MP3SetSimdEnabled(True)   use the kernels where this build has them
    MP3SetSimdEnabled(False)  always use Pascal
    MP3SimdStatus             human readable state, for a log or an about box

  Both calls are cheap and safe to repeat. Which targets carry kernels is
  decided by the CPU family and the compiler, never by the operating system
  alone: 32 bit x86 builds under FPC or Delphi, and 64 bit x86 builds under FPC,
  get one kernel per platform (Windows, Linux, macOS, FreeBSD); identical
  Pascal output comes from every other target, including AArch64, ARM, iOS,
  Android and Delphi's Win64 compiler. Those builds still compile and run, the
  switch reports that Pascal is in use and stays there.

  Environment overrides for A/B runs without a rebuild:
    MP3_SIMD=1               turn the kernels on at startup
    MP3_SIMD_FORCE_PASCAL=1  never use them, even if the CPU supports them
  --------------------------------------------------------------------------- }
procedure MP3SetSimdEnabled(aEnabled: Boolean);
function MP3SimdStatus: string;

{ True when this build carries kernels for the current target, i.e. when
  MP3SetSimdEnabled(True) can actually change anything. A host uses it to grey
  out its "use assembler" option instead of offering a switch that does nothing. }
function MP3SimdAvailable: Boolean;

implementation

procedure MP3SetSimdEnabled(aEnabled: Boolean);
begin
  MP3SIMD_SetEnabled(aEnabled);
end;

function MP3SimdStatus: string;
begin
  Result := MP3SIMD_Summary;
end;

function MP3SimdAvailable: Boolean;
begin
  Result := MP3SIMD_Available;
end;

type
  TWavFormat = record
    FormatTag: Word;
    Channels: Word;
    SampleRate: LongWord;
    BitsPerSample: Word;
    DataOffset: Int64;
    DataBytes: Int64;
    BlockAlign: Word;
  end;

function ReadU32(aStream: TCore_Stream): LongWord;
var
  b: array [0 .. 3] of Byte;
begin
  aStream.ReadBuffer(b, 4);
  Result := LongWord(b[0]) or (LongWord(b[1]) shl 8) or
    (LongWord(b[2]) shl 16) or (LongWord(b[3]) shl 24);
end;

function ReadU16(aStream: TCore_Stream): Word;
var
  b: array [0 .. 1] of Byte;
begin
  aStream.ReadBuffer(b, 2);
  Result := Word(b[0]) or (Word(b[1]) shl 8);
end;

procedure WriteU32(aStream: TCore_Stream; aValue: LongWord);
var
  b: array [0 .. 3] of Byte;
begin
  b[0] := Byte(aValue);
  b[1] := Byte(aValue shr 8);
  b[2] := Byte(aValue shr 16);
  b[3] := Byte(aValue shr 24);
  aStream.WriteBuffer(b, 4);
end;

procedure WriteU16(aStream: TCore_Stream; aValue: Word);
var
  b: array [0 .. 1] of Byte;
begin
  b[0] := Byte(aValue);
  b[1] := Byte(aValue shr 8);
  aStream.WriteBuffer(b, 2);
end;

{ FourCC tags must be written byte by byte: handing an AnsiString to the
  untyped WriteBuffer parameter passes the string's reference, not its text. }
procedure WriteTag(aStream: TCore_Stream; const aTag: string);
var
  b: array [0 .. 7] of AnsiChar;
  i: Integer;
begin
  for i := 1 to Length(aTag) do
    b[i - 1] := AnsiChar(aTag[i]);
  aStream.WriteBuffer(b[0], Length(aTag));
end;

{ Walks the RIFF chunk list. Only 'fmt ' and 'data' matter; anything else
  (LIST, fact, bext, ...) is skipped by its declared size. }
function ParseWav(aStream: TCore_Stream; out aFmt: TWavFormat; out aError: string): Boolean;
var
  id: AnsiString;
  size: LongWord;
  total: Int64;

  { FourCC tags are bytes. Reading them into a Delphi UnicodeString put two
    bytes per character and broke every chunk comparison, so the id is kept as
    an AnsiString on both compilers. }
  function ReadId: AnsiString;
  var
    b: array [0 .. 3] of AnsiChar;
  begin
    aStream.ReadBuffer(b[0], 4);
    SetLength(Result, 4);
    CopyPtr(@b[0], @Result[1], 4);
  end;

begin
  Result := False;
  aError := 'not a RIFF/WAVE file';
  if aStream.Size < 44 then
    Exit;
  total := aStream.Size;
  aStream.Position := 0;
  id := ReadId;
  if id <> 'RIFF' then
    Exit;
  { The RIFF size field is skipped, not kept: it is advisory, writers get it
    wrong, and readers that trust it reject files that play. }
  ReadU32(aStream);
  id := ReadId;
  if id <> 'WAVE' then
    Exit;
  FillChar(aFmt, SizeOf(aFmt), 0);
  aFmt.DataOffset := -1;
  while aStream.Position + 8 <= total do
  begin
    id := ReadId;
    size := ReadU32(aStream);
    if id = 'fmt ' then
    begin
      if size < 16 then
      begin
        aError := 'fmt chunk too short';
        Exit;
      end;
      aFmt.FormatTag := ReadU16(aStream);
      aFmt.Channels := ReadU16(aStream);
      aFmt.SampleRate := ReadU32(aStream);
      ReadU32(aStream); { byte rate, derived }
      aFmt.BlockAlign := ReadU16(aStream);
      aFmt.BitsPerSample := ReadU16(aStream);
      if size > 16 then
        aStream.Position := aStream.Position + (size - 16);
    end
    else if id = 'data' then
    begin
      aFmt.DataOffset := aStream.Position;
      aFmt.DataBytes := size;
      { A streamed file may declare 0 or $FFFFFFFF; fall back to what is there. }
      if (aFmt.DataBytes <= 0) or (aFmt.DataOffset + Int64(aFmt.DataBytes) > total) then
        aFmt.DataBytes := total - aFmt.DataOffset;
      Break;
    end
    else
      aStream.Position := aStream.Position + size + (size and 1);

    { Chunks are word aligned. }
    if Odd(size) then
      aStream.Position := aStream.Position + 1;
  end;
  if aFmt.DataOffset < 0 then
  begin
    aError := 'no data chunk';
    Exit;
  end;
  if (aFmt.FormatTag <> 1) and (aFmt.FormatTag <> 3) then
  begin
    aError := Format('unsupported WAV format tag %d', [aFmt.FormatTag]);
    Exit;
  end;
  if (aFmt.Channels < 1) or (aFmt.Channels > 2) then
  begin
    aError := Format('unsupported channel count %d', [aFmt.Channels]);
    Exit;
  end;
  Result := True;
  aError := '';
end;

function MP3ReadWavStream(aStream: TCore_Stream; var aPcm: array of Single;
  out aInfo: TMP3WavInfo; out aError: string): Boolean;
var
  fmt: TWavFormat;
  raw: TBytes;
  frames, i, n, total: Int64;
  p16: PSmallInt;
  p32: PLongInt;
  sample: Double;
begin
  Result := False;
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.Frames := 0;
  aInfo.BitsPerSample := 0;
  aInfo.IsFloat := False;
  if aStream = nil then
  begin
    aError := 'stream is nil';
    Exit;
  end;
  { A truncated header used to escape as EReadError / ERangeError instead of
    a clean False, which is what a caller that simply points at a damaged
    file expects. }
  try
    if not ParseWav(aStream, fmt, aError) then
      Exit;
    aInfo.SampleRate := Integer(fmt.SampleRate);
    aInfo.Channels := Integer(fmt.Channels);
    aInfo.BitsPerSample := Integer(fmt.BitsPerSample);
    aInfo.IsFloat := fmt.FormatTag = 3;
    n := fmt.DataBytes;
    SetLength(raw, n);
    aStream.Position := fmt.DataOffset;
    if n > 0 then
      aStream.ReadBuffer(raw[0], n);
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Exit;
    end;
  end;

  case fmt.BitsPerSample of
    8:
      begin
        frames := Length(raw) div fmt.Channels;
        if Length(aPcm) < frames * fmt.Channels then
        begin
          aError := 'output buffer too small';
          Exit;
        end;
        { FPC on a 32 bit target refuses a 64 bit for loop counter ("Ordinal
          expression expected"), so every sample loop here is a while loop over
          an explicit bound. Same code, same numbers, one portable shape. }
        total := frames * fmt.Channels;
        i := 0;
        while i < total do
        begin
          aPcm[i] := (raw[i] - 128) / 128.0;
          Inc(i);
        end;
      end;
    16:
      begin
        frames := Length(raw) div (2 * fmt.Channels);
        if Length(aPcm) < frames * fmt.Channels then
        begin
          aError := 'output buffer too small';
          Exit;
        end;
        p16 := @raw[0];
        total := frames * fmt.Channels;
        i := 0;
        while i < total do
        begin
          aPcm[i] := p16[i] / 32768.0;
          Inc(i);
        end;
      end;
    24:
      begin
        frames := Length(raw) div (3 * fmt.Channels);
        if Length(aPcm) < frames * fmt.Channels then
        begin
          aError := 'output buffer too small';
          Exit;
        end;
        total := frames * fmt.Channels;
        i := 0;
        while i < total do
        begin
          { Little endian, sign extended from 24 bits. }
          sample := Int64(raw[i * 3]) or (Int64(raw[i * 3 + 1]) shl 8) or
            (Int64(raw[i * 3 + 2]) shl 16);
          if sample >= 8388608 then
            sample := sample - 16777216;
          aPcm[i] := sample / 8388608.0;
          Inc(i);
        end;
      end;
    32:
      begin
        frames := Length(raw) div (4 * fmt.Channels);
        if Length(aPcm) < frames * fmt.Channels then
        begin
          aError := 'output buffer too small';
          Exit;
        end;
        if fmt.FormatTag = 3 then
        begin
          CopyPtr(@raw[0], @aPcm[0], frames * fmt.Channels * SizeOf(Single));
        end
        else
        begin
          p32 := @raw[0];
          total := frames * fmt.Channels;
          i := 0;
          while i < total do
          begin
            aPcm[i] := p32[i] / 2147483648.0;
            Inc(i);
          end;
        end;
      end;
  else
    aError := Format('unsupported bit depth %d', [fmt.BitsPerSample]);
    Exit;
  end;

  aInfo.Frames := frames;
  Result := True;
  aError := '';
end;

function MP3ReadWavFile(const aFileName: string; var aPcm: array of Single;
  out aInfo: TMP3WavInfo; out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.Frames := 0;
  aInfo.BitsPerSample := 0;
  aInfo.IsFloat := False;
  aError := '';
  if not FileExists(aFileName) then
  begin
    aError := 'file not found: ' + aFileName;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
    try
      Result := MP3ReadWavStream(fs, aPcm, aInfo, aError);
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

function MP3WriteWavStream(aStream: TCore_Stream; const aPcm: array of Single;
  aSampleRate, aChannels: Integer; out aError: string): Boolean;
var
  frames, i, total: Int64;
  v: Integer;
  b: array [0 .. 1] of Byte;
  buf: array of Byte;
  bufCount: Integer;
  dataBytes: LongWord;
begin
  Result := False;
  aError := '';
  { The writer only emits 16 bit PCM; a zero rate or channel count used to
    divide by zero or write a header no reader can parse. }
  if aStream = nil then
  begin
    aError := 'stream is nil';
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
  dataBytes := LongWord(frames * aChannels * 2);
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
    WriteU32(aStream, LongWord(aSampleRate));
    WriteU32(aStream, LongWord(aSampleRate * aChannels * 2));
    WriteU16(aStream, Word(aChannels * 2));
    WriteU16(aStream, 16);
    WriteTag(aStream, 'data');
    WriteU32(aStream, dataBytes);
    total := frames * aChannels;
    { Samples are collected in a byte buffer before they reach the stream.
      Writing two bytes per call is one system call per sample, which cost a
      whole second for a six second stereo file. }
    SetLength(buf, 16384);
    bufCount := 0;
    i := 0;
    while i < total do
    begin
      { Round() raises on NaN and on values outside the integer range, and a
        host buffer can contain either. }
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
      b[0] := Byte(Word(v) and $FF);
      b[1] := Byte(Word(v) shr 8);
      if bufCount + 2 > Length(buf) then
      begin
        if bufCount > 0 then
          aStream.WriteBuffer(buf[0], bufCount);
        bufCount := 0;
      end;
      buf[bufCount] := b[0];
      buf[bufCount + 1] := b[1];
      Inc(bufCount, 2);
      Inc(i);
    end;
    if bufCount > 0 then
      aStream.WriteBuffer(buf[0], bufCount);
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Exit;
    end;
  end;
  Result := True;
end;

function MP3WriteWavFile(const aFileName: string; const aPcm: array of Single;
  aSampleRate, aChannels: Integer; out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  aError := '';
  try
    fs := TCore_FileStream.Create(aFileName, fmCreate);
    try
      Result := MP3WriteWavStream(fs, aPcm, aSampleRate, aChannels, aError);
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

function NearestBitrate(aWanted: Integer): Integer;
const
  L3: array [0 .. 13] of Integer =
    (32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320);
var
  i, best: Integer;
begin
  best := L3[0];
  for i := 0 to 13 do
    if Abs(L3[i] - aWanted) < Abs(best - aWanted) then
      best := L3[i];
  Result := best;
end;

function MP3EncodePcm(const aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;
var
  cfg: TMP3EncoderConfig;
  enc: TMP3Encoder;
  written: Integer;
begin
  Result := False;
  { Reject the two inputs the encoder cannot honour before creating anything:
    a nil buffer with samples to read, and a negative frame count (which used
    to be rounded up into one silent frame and still report success here). }
  if aFrames < 0 then
  begin
    aError := 'negative frame count';
    Exit;
  end;
  if (aPcm = nil) and (aFrames > 0) then
  begin
    aError := 'nil PCM buffer';
    Exit;
  end;
  if aStream = nil then
  begin
    aError := 'nil output stream';
    Exit;
  end;
  cfg.SampleRate := aSampleRate;
  cfg.Channels := aChannels;
  cfg.BitrateKbps := NearestBitrate(aBitrateKbps);
  cfg.WriteInfoFrame := True;
  enc := TMP3Encoder.Create(cfg, aError);
  { Create returns an object with IsValid = False for a rejected config; it
    does not return nil, so checking for nil alone let an invalid encoder run
    and "succeed" whenever the frame count was zero. }
  if (enc = nil) or (not enc.IsValid) then
  begin
    enc.Free;
    Exit;
  end;
  try
    try
      aStream.Position := 0;
      aStream.Size := 0;
      written := enc.EncodeAll(aPcm, aFrames, aStream);
      Result := written = aFrames;
      if not Result then
        aError := Format('encoder consumed %d of %d frames', [written, aFrames]);
    except
      on e: Core_Exception do
      begin
        aError := e.Message;
        Result := False;
      end;
    end;
  finally
    enc.Free;
  end;
end;

function MP3EncodeWavStream(aWavStream, aMp3Stream: TCore_Stream;
  aBitrateKbps: Integer; out aError: string): Boolean;
var
  info: TMP3WavInfo;
  pcm: array of Single;
begin
  Result := False;
  aError := '';
  if (aWavStream = nil) or (aMp3Stream = nil) then
  begin
    aError := 'WAV or MP3 stream is nil';
    Exit;
  end;
  if not MP3ProbeWavStream(aWavStream, info, aError) then
    Exit;
  if info.Frames <= 0 then
  begin
    aError := 'WAV stream holds no samples';
    Exit;
  end;
  SetLength(pcm, info.Frames * info.Channels);
  if not MP3ReadWavStream(aWavStream, pcm, info, aError) then
    Exit;
  Result := MP3EncodePcm(@pcm[0], Integer(info.Frames), info.SampleRate,
    info.Channels, aBitrateKbps, aMp3Stream, aError);
end;

function MP3EncodeWavFile(const aWavFile, aMp3File: string; aBitrateKbps: Integer;
  out aError: string): Boolean;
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
  try
    inFs := TCore_FileStream.Create(aWavFile, fmOpenRead or fmShareDenyWrite);
    try
      outFs := TCore_FileStream.Create(aMp3File, fmCreate);
      try
        Result := MP3EncodeWavStream(inFs, outFs, aBitrateKbps, aError);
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

function MP3ProbeWavStream(aStream: TCore_Stream; out aInfo: TMP3WavInfo;
  out aError: string): Boolean;
var
  fmt: TWavFormat;
begin
  Result := False;
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.Frames := 0;
  aInfo.BitsPerSample := 0;
  aInfo.IsFloat := False;
  if aStream = nil then
  begin
    aError := 'stream is nil';
    Exit;
  end;
  try
    if not ParseWav(aStream, fmt, aError) then
      Exit;
    aInfo.SampleRate := Integer(fmt.SampleRate);
    aInfo.Channels := Integer(fmt.Channels);
    aInfo.BitsPerSample := Integer(fmt.BitsPerSample);
    aInfo.IsFloat := fmt.FormatTag = 3;
    { BitsPerSample below 8 makes the byte-per-sample divisor zero; the
      reader rejects those anyway, the prober has to agree. }
    if (fmt.BitsPerSample < 8) or (fmt.Channels = 0) then
    begin
      aError := Format('unsupported bit depth %d', [fmt.BitsPerSample]);
      Exit;
    end;
    aInfo.Frames := fmt.DataBytes div ((fmt.BitsPerSample div 8) * fmt.Channels);
    Result := True;
    aError := '';
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Exit;
    end;
  end;
end;

function MP3ProbeWavSizeStream(aStream: TCore_Stream; out aInfo: TMP3WavInfo;
  out aError: string): Boolean;
begin
  Result := MP3ProbeWavStream(aStream, aInfo, aError);
end;

function MP3ProbeWavSizeFile(const aFileName: string; out aInfo: TMP3WavInfo;
  out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.Frames := 0;
  aInfo.BitsPerSample := 0;
  aInfo.IsFloat := False;
  aError := '';
  if not FileExists(aFileName) then
  begin
    aError := 'file not found: ' + aFileName;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
    try
      Result := MP3ProbeWavSizeStream(fs, aInfo, aError);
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

function MP3DecodeToWavStream(aMp3Stream, aWavStream: TCore_Stream;
  out aError: string): Boolean;
var
  dec: TMP3Decoder;
  res: TMP3Result;
  chunk: array [0 .. 4607] of Single; { 1152 frames x 2 channels }
  got: UInt64;
  pcm: array of Single;
  total, cap: Int64;
begin
  Result := False;
  aError := '';
  if aMp3Stream = nil then
  begin
    aError := 'stream is nil';
    Exit;
  end;
  if aWavStream = nil then
  begin
    aError := 'output stream is nil';
    Exit;
  end;
  try
    aMp3Stream.Position := 0;
    res := TMP3Decoder.InitStream(aMp3Stream, dec);
    if res <> MP3_SUCCESS then
    begin
      aError := Format('decoder rejected the stream (error %d)', [res]);
      Exit;
    end;
    try
      SetLength(pcm, 0);
      if dec.LengthInPcmFrames > 0 then
        SetLength(pcm, dec.LengthInPcmFrames * dec.Channels)
      else
        SetLength(pcm, 1 shl 16);
      total := 0;
      while True do
      begin
        if dec.ReadPcmFrames(@chunk[0], 1152, got) = MP3_ERR_ARGS then
          Break;
        if got = 0 then
          Break;
        if total + Int64(got) * dec.Channels > Length(pcm) then
        begin
          if Length(pcm) = 0 then
            cap := 1 shl 16
          else
            cap := Length(pcm) * 2;
          while total + Int64(got) * dec.Channels > cap do
            cap := cap * 2;
          SetLength(pcm, cap);
        end;
        CopyPtr(@chunk[0], @pcm[total], got * dec.Channels * SizeOf(Single));
        Inc(total, Int64(got) * dec.Channels);
      end;
      SetLength(pcm, total);
      Result := MP3WriteWavStream(aWavStream, pcm, dec.SampleRate, dec.Channels, aError);
    finally
      dec.Free;
    end;
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function MP3DecodeToWavFile(const aMp3File, aWavFile: string;
  out aError: string): Boolean;
var
  inFs, outFs: TCore_FileStream;
begin
  Result := False;
  if not FileExists(aMp3File) then
  begin
    aError := 'file not found: ' + aMp3File;
    Exit;
  end;
  try
    inFs := TCore_FileStream.Create(aMp3File, fmOpenRead or fmShareDenyWrite);
    try
      outFs := TCore_FileStream.Create(aWavFile, fmCreate);
      try
        Result := MP3DecodeToWavStream(inFs, outFs, aError);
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

function MP3ProbeMp3Stream(aStream: TCore_Stream; out aInfo: TMP3WavInfo;
  out aError: string): Boolean;
var
  dec: TMP3Decoder;
  res: TMP3Result;
begin
  Result := False;
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.Frames := 0;
  aInfo.BitsPerSample := 16;
  aInfo.IsFloat := False;
  if aStream = nil then
  begin
    aError := 'stream is nil';
    Exit;
  end;
  try
    aStream.Position := 0;
    res := TMP3Decoder.InitStream(aStream, dec);
    if res <> MP3_SUCCESS then
    begin
      aError := Format('decoder rejected the stream (error %d)', [res]);
      Exit;
    end;
    try
      aInfo.SampleRate := Integer(dec.SampleRate);
      aInfo.Channels := Integer(dec.Channels);
      aInfo.Frames := Int64(dec.LengthInPcmFrames);
    finally
      dec.Free;
    end;
    Result := True;
    aError := '';
  except
    on e: Core_Exception do
    begin
      aError := e.Message;
      Result := False;
    end;
  end;
end;

function MP3ProbeMp3File(const aFileName: string; out aInfo: TMP3WavInfo;
  out aError: string): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  aInfo.SampleRate := 0;
  aInfo.Channels := 0;
  aInfo.Frames := 0;
  aInfo.BitsPerSample := 16;
  aInfo.IsFloat := False;
  aError := '';
  if not FileExists(aFileName) then
  begin
    aError := 'file not found: ' + aFileName;
    Exit;
  end;
  try
    fs := TCore_FileStream.Create(aFileName, fmOpenRead or fmShareDenyWrite);
    try
      Result := MP3ProbeMp3Stream(fs, aInfo, aError);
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

end.
