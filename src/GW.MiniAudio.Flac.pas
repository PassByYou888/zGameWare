{ ****************************************************************************** }
{ * Z.MiniAudio.Flac                                                         * }
{ * ------------------------------------------------------------------------ * }
{ * FLAC integration layer for MiniAudio.                                    * }
{ *                                                                          * }
{ * All FLAC bitstream work is delegated to the standalone X:\flac library   * }
{ * (Z.FLAC facade, Z.FLAC.Encoder and Z.FLAC.Decoder). This unit only        * }
{ * adapts that codec to MiniAudio:                                           * }
{ *   - TFlacReader: TmaPcmSource backed by Z.FLAC, exposing float32 PCM      * }
{ *   - TmaFlacEncoder: thin wrapper over TFLACEncoder                       * }
{ *   - STREAMINFO / codec-private helpers used by container and player code  * }
{ *   - frame-span scanning for container demux/mux and raw stream splitting  * }
{ *                                                                          * }
{ * Keeping one implementation of FLAC shared between MiniAudio and MediaKit  * }
{ * removes the old embedded decoder copy and guarantees identical behaviour. * }
{ ****************************************************************************** }

unit GW.MiniAudio.Flac;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Math,
  Z.Core,
  GW.FLAC, GW.FLAC.Types, GW.FLAC.Metadata, GW.FLAC.Decoder, GW.FLAC.Encoder,
  GW.MiniAudio.Types,
  GW.MiniAudio.PcmSource;

type
  EFlacError = class(Exception);

  { Public aliases so callers do not need to import Z.FLAC.Types directly. }
  TmaFlacStreamInfo = TFLACStreamInfo;
  TmaFlacInt32Array = TFLACInt32Array;
  TmaFlacEncodeOptions = TFLACEncodeOptions;

  { One physical FLAC frame located inside a byte stream. Offset is relative
    to stream position 0; Frames is the PCM frame count per channel. }
  TmaFlacFrameSpan = record
    Offset: Int64;
    Size: Int64;
    Frames: Integer;
  end;
  TmaFlacFrameSpanArray = array of TmaFlacFrameSpan;

  { TmaPcmSource that decodes a whole FLAC stream through Z.FLAC and serves
    interleaved float32 PCM. This keeps TmaDecoder's WAV/FLAC/MP3/AAC/Opus
    pipeline uniform. }
  TFlacReader = class (TmaPcmSource)
  private
    FStream: TStream;
    FOwnsStream: Boolean;
    FInfo: TmaFlacStreamInfo;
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

    property Info: TmaFlacStreamInfo read FInfo;
    property BitsPerSample: Integer read FInfo.BitsPerSample;
  end;

  { MiniAudio-side wrapper over Z.FLAC.Encoder.TFLACEncoder. }
  TmaFlacEncoder = class
  private
    FEncoder: TFLACEncoder;
    function GetLastError: string;
    function GetInfo: TmaFlacStreamInfo;
    function GetFrameCount: Int64;
    function GetSamplesWritten: Int64;
  public
    constructor Create (aOutStream: TCore_Stream);
    destructor Destroy; override;

    function WriteHeader (aSampleRate, aChannels, aBitsPerSample, aBlockSize,
      aCompressionLevel: Integer; aWriteVorbisComment: Boolean;
      const aVendor: string): Boolean;
    function WriteSamples (aPCM: PInt32; aFrames: Integer): Boolean;
    function Finish: Boolean;

    property LastError: string read GetLastError;
    property Info: TmaFlacStreamInfo read GetInfo;
    property FrameCount: Int64 read GetFrameCount;
    property SamplesWritten: Int64 read GetSamplesWritten;
  end;

{ Sniffing test used by TmaDecoder. Restores the stream position. }
function ma_flac_detect (aStream: TStream): Boolean;

{ STREAMINFO helpers. }
function ma_flac_parse_streaminfo (aBody: PByte;
  out aInfo: TmaFlacStreamInfo): Boolean;
procedure ma_flac_build_streaminfo (const aInfo: TmaFlacStreamInfo;
  aBody: PByte);

{ Canonical 42-byte codec private data: "fLaC" + last STREAMINFO block. }
function ma_flac_build_codec_private (const aInfo: TmaFlacStreamInfo): TBytes;
function ma_flac_parse_codec_private (const aData: TBytes;
  out aInfo: TmaFlacStreamInfo): Boolean;

{ Validates a complete metadata chain used as canonical codec private and
  returns its byte length plus PARSED STREAMINFO. }
function ma_flac_validate_metadata (const aData: TBytes;
  out aHeaderLen: Int64; out aInfo: TmaFlacStreamInfo;
  out aError: string): Boolean;

{ Default encoder options (level 5, block size 4096 default, no Vorbis tag). }
function ma_flac_default_encode_options: TmaFlacEncodeOptions;

{ Encodes interleaved Int32 PCM to a FLAC stream through Z.FLAC. }
function ma_flac_encode_pcm_stream (const aPCM: TmaFlacInt32Array;
  aFrames, aSampleRate, aChannels, aBitsPerSample: Integer;
  aOutStream: TCore_Stream; const aOptions: TmaFlacEncodeOptions;
  out aError: string): Boolean;

{ Decodes a FLAC stream to interleaved float32 PCM in [-1, 1]. }
function ma_flac_decode_stream_to_pcm_f32 (aStream: TCore_Stream;
  out aPCM: TmaSingleArray; out aInfo: TmaFlacStreamInfo;
  out aError: string): Boolean;

{ Decodes a FLAC stream to interleaved Int32 PCM (Z.FLAC signature). }
function ma_flac_decode_stream_to_pcm (aStream: TCore_Stream;
  out aPCM: TmaFlacInt32Array; out aInfo: TmaFlacStreamInfo;
  out aError: string): Boolean;

{ Scans every FLAC frame and returns byte spans, PCM lengths and STREAMINFO.
  Verification flags allow raw-stream parsing to skip checks that require a
  complete file while still validating frame continuity. }
function ma_flac_scan_stream (aStream: TCore_Stream;
  out aInfo: TmaFlacStreamInfo; out aFrames: TmaFlacFrameSpanArray;
  out aError: string; aVerifyCRC: Boolean = False;
  aVerifyMD5: Boolean = False; aCheckTotals: Boolean = False;
  aStrictPadding: Boolean = True): Boolean;

implementation

type
  PmaFlacScanContext = ^TmaFlacScanContext;
  TmaFlacScanContext = record
    Decoder: TFLACDecoder;
    SrcLen: Int64;
    Spans: TmaFlacFrameSpanArray;
    Count: Integer;
    Failed: Boolean;
    FailedMessage: string;
  end;

function  ma_flac_scan_callback (aUserData: Pointer; aPCM: PInt32;
  aFrames, aChannels: Integer): Boolean;
var
  ctx: PmaFlacScanContext;
  off, sz: Int64;
  idx, cap: Integer;
begin
  Result := True;
  ctx := PmaFlacScanContext(aUserData);
  if ctx = nil then
    begin
      Result := False;
      Exit;
    end;
  off := ctx^.Decoder.LastFrameOffset;
  sz := ctx^.Decoder.LastFrameSize;
  if (off < 0) or (sz <= 0) or (aFrames <= 0) or
    (off + sz > ctx^.SrcLen) then
    begin
      ctx^.Failed := True;
      ctx^.FailedMessage := 'FLAC frame scan produced an invalid frame span';
      Result := False;
      Exit;
    end;
  idx := ctx^.Count;
  if idx >= Length(ctx^.Spans) then
    begin
      cap := idx * 2 + 64;
      SetLength(ctx^.Spans, cap);
    end;
  ctx^.Spans[idx].Offset := off;
  ctx^.Spans[idx].Size := sz;
  ctx^.Spans[idx].Frames := aFrames;
  ctx^.Count := idx + 1;
end;

function ma_flac_detect (aStream: TStream): Boolean;
var
  saved: Int64;
  hdr: array [0 .. 9] of Byte;
  n: Integer;
  tagSize, markerPos: Int64;
begin
  Result := False;
  if aStream = nil then
    Exit;
  saved := aStream.Position;
  try
    aStream.Position := 0;
    n := aStream.Read(hdr[0], SizeOf(hdr));
    markerPos := 0;
    if (n >= 10) and (hdr[0] = Ord('I')) and (hdr[1] = Ord('D')) and
      (hdr[2] = Ord('3')) then
      begin
        tagSize := ((Int64(hdr[6]) and $7F) shl 21) or
          ((Int64(hdr[7]) and $7F) shl 14) or
          ((Int64(hdr[8]) and $7F) shl 7) or
          (Int64(hdr[9]) and $7F);
        markerPos := 10 + tagSize;
        aStream.Position := markerPos;
        n := aStream.Read(hdr[0], 4);
      end;
    if n >= 4 then
      Result := (hdr[0] = Ord('f')) and (hdr[1] = Ord('L')) and
        (hdr[2] = Ord('a')) and (hdr[3] = Ord('C'));
  except
    Result := False;
  end;
  try
    aStream.Position := saved;
  except
    { Restoring a non-seekable stream is best effort. }
  end;
end;

function ma_flac_parse_streaminfo (aBody: PByte;
  out aInfo: TmaFlacStreamInfo): Boolean;
begin
  Result := FLACParseStreamInfo(aBody, aInfo);
end;

procedure ma_flac_build_streaminfo (const aInfo: TmaFlacStreamInfo;
  aBody: PByte);
begin
  FLACBuildStreamInfo(aInfo, aBody);
end;

function ma_flac_build_codec_private (const aInfo: TmaFlacStreamInfo): TBytes;
var
  body: TBytes;
begin
  SetLength(Result, 42);
  Result[0] := Ord('f');
  Result[1] := Ord('L');
  Result[2] := Ord('a');
  Result[3] := Ord('C');
  Result[4] := $80; { last-metadata-block flag + STREAMINFO type 0 }
  Result[5] := 0;
  Result[6] := 0;
  Result[7] := 34;
  SetLength(body, 34);
  ma_flac_build_streaminfo(aInfo, @body[0]);
  CopyPtr(@body[0], @Result[8], 34);
end;

function ma_flac_parse_codec_private (const aData: TBytes;
  out aInfo: TmaFlacStreamInfo): Boolean;
var
  body: TBytes;
begin
  Result := False;
  FillChar(aInfo, SizeOf(aInfo), 0);
  if Length(aData) < 42 then
    Exit;
  if not ((aData[0] = Ord('f')) and (aData[1] = Ord('L')) and
    (aData[2] = Ord('a')) and (aData[3] = Ord('C'))) then
    Exit;
  if ((aData[4] and $7F) <> 0) then
    Exit;
  SetLength(body, 34);
  CopyPtr(@aData[8], @body[0], 34);
  Result := ma_flac_parse_streaminfo(@body[0], aInfo);
end;

function ma_flac_validate_metadata (const aData: TBytes;
  out aHeaderLen: Int64; out aInfo: TmaFlacStreamInfo;
  out aError: string): Boolean;
var
  pos: Int64;
  blockLen, blockType: Int64;
  body: TBytes;
  first, isLast: Boolean;
  p: Integer;
begin
  Result := False;
  aHeaderLen := 0;
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if Length(aData) < 42 then
    begin
      aError := 'FLAC codec private must start with fLaC + STREAMINFO';
      Exit;
    end;
  if (aData[0] <> Ord('f')) or (aData[1] <> Ord('L')) or
    (aData[2] <> Ord('a')) or (aData[3] <> Ord('C')) then
    begin
      aError := 'FLAC codec private is missing the fLaC marker';
      Exit;
    end;
  pos := 4;
  first := True;
  while True do
    begin
      if pos + 4 > Length(aData) then
        begin
          aError := 'FLAC metadata block header is truncated';
          Exit;
        end;
      p := Integer(pos);
      isLast := (aData[p] and $80) <> 0;
      blockType := aData[p] and $7F;
      blockLen := (Int64(aData[p + 1]) shl 16) or
        (Int64(aData[p + 2]) shl 8) or Int64(aData[p + 3]);
      if blockType = 127 then
        begin
          aError := 'FLAC metadata block type is invalid';
          Exit;
        end;
      if first and ((blockType <> 0) or (blockLen <> 34)) then
        begin
          aError := 'FLAC metadata must begin with a 34-byte STREAMINFO block';
          Exit;
        end;
      Inc(pos, 4 + blockLen);
      if pos > Length(aData) then
        begin
          aError := 'FLAC metadata block body is truncated';
          Exit;
        end;
      if isLast then
        Break;
      first := False;
    end;
  if pos <> Length(aData) then
    begin
      aError := 'FLAC metadata has trailing bytes after the last block';
      Exit;
    end;
  SetLength(body, 34);
  CopyPtr(@aData[8], @body[0], 34);
  if not ma_flac_parse_streaminfo(@body[0], aInfo) then
    begin
      aError := 'FLAC STREAMINFO block is invalid';
      Exit;
    end;
  aHeaderLen := pos;
  Result := True;
end;

function ma_flac_default_encode_options: TmaFlacEncodeOptions;
begin
  Result := FLACDefaultEncodeOptions;
  Result.WriteVorbisComment := False;
end;

function ma_flac_encode_pcm_stream (const aPCM: TmaFlacInt32Array;
  aFrames, aSampleRate, aChannels, aBitsPerSample: Integer;
  aOutStream: TCore_Stream; const aOptions: TmaFlacEncodeOptions;
  out aError: string): Boolean;
begin
  Result := FLACEncodePcmStream(aPCM, aFrames, aSampleRate, aChannels,
    aBitsPerSample, aOutStream, aOptions, aError);
end;

function ma_flac_decode_stream_to_pcm (aStream: TCore_Stream;
  out aPCM: TmaFlacInt32Array; out aInfo: TmaFlacStreamInfo;
  out aError: string): Boolean;
begin
  Result := FLACDecodeStreamToPCM(aStream, aPCM, aInfo, aError);
end;

function ma_flac_decode_stream_to_pcm_f32 (aStream: TCore_Stream;
  out aPCM: TmaSingleArray; out aInfo: TmaFlacStreamInfo;
  out aError: string): Boolean;
var
  intPCM: TmaFlacInt32Array;
  i: Integer;
  scale: Double;
  bits: Integer;
begin
  Result := False;
  aPCM := nil;
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if not ma_flac_decode_stream_to_pcm(aStream, intPCM, aInfo, aError) then
    Exit;
  bits := aInfo.BitsPerSample;
  if (bits < 1) or (bits > 32) then
    bits := 16;
  scale := 1.0 / Double(Int64(1) shl (bits - 1));
  SetLength(aPCM, Length(intPCM));
  for i := 0 to High(intPCM) do
    aPCM[i] := intPCM[i] * scale;
  Result := True;
end;

function ma_flac_scan_stream (aStream: TCore_Stream;
  out aInfo: TmaFlacStreamInfo; out aFrames: TmaFlacFrameSpanArray;
  out aError: string; aVerifyCRC: Boolean; aVerifyMD5: Boolean;
  aCheckTotals: Boolean; aStrictPadding: Boolean): Boolean;
var
  dec: TFLACDecoder;
  ctx: TmaFlacScanContext;
  size: Int64;
  i: Integer;
begin
  Result := False;
  aFrames := nil;
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if aStream = nil then
    begin
      aError := 'FLAC stream is nil';
      Exit;
    end;
  size := aStream.Size;
  if size < 42 then
    begin
      aError := 'FLAC stream is empty or too short';
      Exit;
    end;
  aStream.Position := 0;
  dec := TFLACDecoder.Create;
  try
    dec.VerifyCRC := aVerifyCRC;
    dec.VerifyMD5 := aVerifyMD5;
    dec.CheckTotals := aCheckTotals;
    dec.CheckContinuity := True;
    dec.StrictPadding := aStrictPadding;
    FillChar(ctx, SizeOf(ctx), 0);
    ctx.Decoder := dec;
    ctx.SrcLen := size;
    if not dec.DecodeStream(aStream, @ma_flac_scan_callback, @ctx, aInfo) then
      begin
        if ctx.Failed and (ctx.FailedMessage <> '') then
          aError := ctx.FailedMessage
        else if ctx.Failed then
          aError := 'FLAC frame scan failed: invalid frame offset or size'
        else
          aError := 'FLAC parse failed: ' + dec.LastErrorMessage;
        Exit;
      end;
    if ctx.Failed then
      begin
        aError := ctx.FailedMessage;
        Exit;
      end;
    if ctx.Count = 0 then
      begin
        aError := 'FLAC parser produced no frames';
        Exit;
      end;
    SetLength(ctx.Spans, ctx.Count);
    SetLength(aFrames, ctx.Count);
    for i := 0 to ctx.Count - 1 do
      aFrames[i] := ctx.Spans[i];
  finally
    dec.Free;
  end;
  Result := True;
end;

{ ---------------------------------------------------------------------- }
{ TFlacReader                                                              }
{ ---------------------------------------------------------------------- }

constructor TFlacReader.Create (aStream: TStream; aOwnsStream: Boolean);
var
  intPCM: TmaFlacInt32Array;
  err: string;
  i, bits: Integer;
  scale: Double;
begin
  inherited Create;
  if aStream = nil then
    raise EFlacError.Create('FLAC: stream is nil');
  FStream := aStream;
  FOwnsStream := aOwnsStream;
  try
    FStream.Position := 0;
    if not FLACDecodeStreamToPCM(FStream, intPCM, FInfo, err) then
      raise EFlacError.Create('FLAC decode failed: ' + err);
  except
    if FOwnsStream then
      begin
        FOwnsStream := False;
        FStream.Free;
      end;
    FStream := nil;
    raise;
  end;
  if (FInfo.SampleRate <= 0) or (FInfo.Channels <= 0) then
    raise EFlacError.Create('FLAC decoder reported an invalid stream format');
  bits := FInfo.BitsPerSample;
  if (bits < 1) or (bits > 32) then
    bits := 16;
  scale := 1.0 / Double(Int64(1) shl (bits - 1));
  SetLength(FPcm, Length(intPCM));
  for i := 0 to High(intPCM) do
    FPcm[i] := intPCM[i] * scale;
  FTotalFrames := Length(FPcm) div FInfo.Channels;
  FCursor := 0;
end;

destructor TFlacReader.Destroy;
begin
  if FOwnsStream then
    FStream.Free;
  inherited Destroy;
end;

function TFlacReader.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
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
  if FCursor >= FTotalFrames then
    Result := MA_SUCCESS
  else
    Result := MA_SUCCESS;
end;

function TFlacReader.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  if aFrameIndex > FTotalFrames then
    Exit(MA_INVALID_ARGS);
  FCursor := aFrameIndex;
  Result := MA_SUCCESS;
end;

function TFlacReader.NativeFormat: ma_format;
begin
  Result := ma_format_f32;
end;

function TFlacReader.NativeChannels: ma_uint32;
begin
  Result := FInfo.Channels;
end;

function TFlacReader.NativeSampleRate: ma_uint32;
begin
  Result := FInfo.SampleRate;
end;

function TFlacReader.LengthInPcmFrames: ma_uint64;
begin
  Result := FTotalFrames;
end;

function TFlacReader.CursorInPcmFrames: ma_uint64;
begin
  Result := FCursor;
end;

{ ---------------------------------------------------------------------- }
{ TmaFlacEncoder                                                           }
{ ---------------------------------------------------------------------- }

constructor TmaFlacEncoder.Create (aOutStream: TCore_Stream);
begin
  inherited Create;
  if aOutStream = nil then
    raise EFlacError.Create('FLAC encoder output stream is nil');
  FEncoder := TFLACEncoder.Create(aOutStream);
end;

destructor TmaFlacEncoder.Destroy;
begin
  FEncoder.Free;
  inherited Destroy;
end;

function TmaFlacEncoder.WriteHeader (aSampleRate, aChannels, aBitsPerSample,
  aBlockSize, aCompressionLevel: Integer; aWriteVorbisComment: Boolean;
  const aVendor: string): Boolean;
begin
  Result := FEncoder.WriteHeader(aSampleRate, aChannels, aBitsPerSample,
    aBlockSize, aCompressionLevel, aWriteVorbisComment, aVendor);
end;

function TmaFlacEncoder.WriteSamples (aPCM: PInt32;
  aFrames: Integer): Boolean;
begin
  Result := FEncoder.WriteSamples(aPCM, aFrames);
end;

function TmaFlacEncoder.Finish: Boolean;
begin
  Result := FEncoder.Finish;
end;

function TmaFlacEncoder.GetLastError: string;
begin
  Result := FEncoder.LastError;
end;

function TmaFlacEncoder.GetInfo: TmaFlacStreamInfo;
begin
  Result := FEncoder.Info;
end;

function TmaFlacEncoder.GetFrameCount: Int64;
begin
  Result := FEncoder.FrameCount;
end;

function TmaFlacEncoder.GetSamplesWritten: Int64;
begin
  Result := FEncoder.SamplesWritten;
end;

end.
