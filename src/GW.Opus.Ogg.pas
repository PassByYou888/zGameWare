unit GW.Opus.Ogg;

// Ogg Opus container support (RFC 7845) for the pure Pascal Opus codec.
// Reads and writes standard .opus files through TCore_Stream, including OpusHead,
// OpusTags, Ogg page framing, CRC-32, granule positions, pre-skip and end trim.
// The codec itself is CELT-only (configs 16..31); SILK/hybrid streams parse as
// Ogg but decoding returns OPUS_UNIMPLEMENTED.

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  SysUtils, Classes, Z.Core, GW.Opus, GW.Opus.Types;

const
  OPUS_OGG_DEFAULT_PRE_SKIP = 120;
  OPUS_OGG_MAX_PACKET = 1275;
  OPUS_OGG_VENDOR = 'Z.Opus 1.5.2-pascal-1.0';
  OPUS_OGG_SERIAL = $5A4F5055; // 'ZOPU'

type
  TOggBytes = GW.Opus.Types.TByteArray;
  TOggBytesArray = array of TOggBytes;

  TOpusOggHead = record
    Version: Byte;
    Channels: LongInt;
    PreSkip: LongInt;
    InputSampleRate: LongInt;
    OutputGain: LongInt; // signed Q7.8 dB
    MappingFamily: LongInt;
    StreamCount: LongInt;
    CoupledCount: LongInt;
  end;

  TOpusOggStringArray = array of string;

  TOpusOggComments = record
    Vendor: string;
    Items: TOpusOggStringArray;
  end;

  TOpusOggPage = record
    HeaderType: Byte;
    GranulePos: Int64;
    Serial: LongWord;
    Sequence: LongWord;
    Crc: LongWord;
    Segs: TOggBytes;
    Body: TOggBytes;
    BodyLen: LongInt;
  end;

  // Incremental Ogg Opus writer. The stream is owned by the caller. The
  // constructor writes the OpusHead and OpusTags pages; WritePacket appends
  // packet bytes into audio pages; Finish writes the EOS page.
  TOpusOggWriter = class
  private
    FStream: TCore_Stream;
    FChannels: LongInt;
    FInputRate: LongInt;
    FPreSkip: LongInt;
    FSerial: LongWord;
    FSeq: LongWord;
    FTotalSamples: Int64; // sum of packet durations (raw decoded samples)
    FPageData: TOggBytes;
    FPageSegs: TOggBytes;
    FPageDataLen: LongInt;
    FPageSegLen: LongInt;
    FHeaderOk: Boolean;
    FFinished: Boolean;
    procedure AppendSeg(ASeg: Byte);
    procedure AppendData(const AData: PByte; ALen: LongInt);
    function WriteRawPage(AFlags: Byte; AGranule: Int64;
      const AData: TOggBytes; ADataLen: LongInt;
      const ASegs: TOggBytes; ASegCount: LongInt): Boolean;
    function FlushPage(AFlags: Byte; AGranule: Int64): Boolean;
    function WriteHeaders: Boolean;
  public
    constructor Create(AStream: TCore_Stream; AChannels, AInputSampleRate,
      APreSkip: LongInt; ASerial: LongWord = OPUS_OGG_SERIAL);
    destructor Destroy; override;
    // Write one complete Opus packet. ASamples is the packet duration in
    // samples per channel; when -1 it is computed from the TOC and frame count.
    function WritePacket(const Packet: PByte; Len: LongInt;
      ASamples: LongInt = -1): Boolean;
    // Flush remaining packets and write the EOS page. AFinalGranule is the
    // final Ogg granule position; default keeps all raw samples after pre-skip.
    function Finish(AFinalGranule: Int64 = -1): Boolean;
    property HeaderOk: Boolean read FHeaderOk;
    property Finished: Boolean read FFinished;
    property Channels: LongInt read FChannels;
    property PreSkip: LongInt read FPreSkip;
    property Serial: LongWord read FSerial;
    property TotalSamples: Int64 read FTotalSamples;
  end;

  // Incremental Ogg Opus reader. The stream is owned by the caller unless
  // AOwnsStream is True. Packets spanning Ogg pages are reassembled and page
  // CRCs are checked. DecodeNextPacket applies pre-skip and EOS end trimming.
  TOpusOggReader = class
  private
    FStream: TCore_Stream;
    FOwnsStream: Boolean;
    FHead: TOpusOggHead;
    FTags: TOpusOggComments;
    FHeadersRead: Boolean;
    FHaveSerial: Boolean;
    FSerial: LongWord;
    FLastError: LongInt;
    FStreamEOF: Boolean;
    FEOSSeen: Boolean;
    FFinalGranule: Int64;
    FFinalGranuleValid: Boolean;
    FQueue: TOggBytesArray;
    FQueueHead: LongInt;
    FQueueTail: LongInt;
    FCurData: TOggBytes;
    FCurLen: LongInt;
    FCurStarted: Boolean;
    FDecoder: TOpusDecoder;
    FPreSkip: Int64;
    FTotalDecodedRaw: Int64;
    FOutputFrames: Int64;
    function ReadPage(out Page: TOpusOggPage): Boolean;
    function PumpPage: LongInt;
    function PopQueued(out Packet: TOggBytes): Boolean;
    function NextRawPacket(out Packet: TOggBytes): Boolean;
  public
    constructor Create(AStream: TCore_Stream; AOwnsStream: Boolean = False);
    destructor Destroy; override;
    // Read OpusHead and OpusTags. Must be called before packet APIs (the
    // stream wrappers call it automatically).
    function ReadHeaders: Boolean;
    // Return the next compressed Opus packet (raw audio packet, no headers).
    function ReadNextPacket(out Packet: TOggBytes): Boolean;
    // Decode one packet to float PCM. Returns samples per channel, 0 at clean
    // end of stream, or a negative OPUS_* error code.
    function DecodeNextPacket(var PCM: TPcmArray): LongInt;
    // Decode the whole remaining stream into one interleaved buffer.
    function DecodeAll(var PCM: TPcmArray; out TotalFrames: Int64): Boolean;
    property Head: TOpusOggHead read FHead;
    property Tags: TOpusOggComments read FTags;
    property Channels: LongInt read FHead.Channels;
    property PreSkip: LongInt read FHead.PreSkip;
    property InputSampleRate: LongInt read FHead.InputSampleRate;
    property OutputGain: LongInt read FHead.OutputGain;
    property Serial: LongWord read FSerial;
    property LastError: LongInt read FLastError;
    property StreamEOF: Boolean read FStreamEOF;
    property EOSSeen: Boolean read FEOSSeen;
  end;

// Low-level helpers useful for probing/tests.
function OggOpusCrc32(const Data: PByte; Len: LongInt): LongWord;
function OggOpusParseHead(const Data: PByte; Len: LongInt;
  out Head: TOpusOggHead): Boolean;
function OggOpusParseTags(const Data: PByte; Len: LongInt;
  out Tags: TOpusOggComments): Boolean;

// High-level TCore_Stream API. Encodes interleaved 48 kHz float PCM to an Ogg Opus
// stream, padding the final frame so pre-skip does not shorten the output.
function OggOpusEncodeStream(const PCM: TPcmArray; Channels, Bitrate: LongInt;
  Dest: TCore_Stream; FrameSamples: LongInt = 960;
  PreSkip: LongInt = OPUS_OGG_DEFAULT_PRE_SKIP): Boolean;

// Decodes an Ogg Opus stream to interleaved 48 kHz float PCM.
function OggOpusDecodeStream(Src: TCore_Stream; out PCM: TPcmArray;
  out SampleRate, Channels: LongInt): Boolean;

function SaveOggOpusFile(const FileName: string; const PCM: TPcmArray;
  Channels, Bitrate: LongInt; FrameSamples: LongInt = 960;
  PreSkip: LongInt = OPUS_OGG_DEFAULT_PRE_SKIP): Boolean;
function LoadOggOpusFile(const FileName: string; out PCM: TPcmArray;
  out SampleRate, Channels: LongInt): Boolean;

// Convenience: decode .opus stream/file directly to 16-bit PCM WAV stream/file.
function DecodeOggOpusToWavStream(Src, Dst: TCore_Stream): Boolean;
function DecodeOggOpusToWavFile(const OpusFile, WavFile: string): Boolean;

implementation

var
  GOggCrcTable: array[0..255] of LongWord;

procedure InitOggCrcTable;
var
  i, j: LongInt;
  c: LongWord;
begin
  for i := 0 to 255 do
  begin
    c := LongWord(i) shl 24;
    for j := 0 to 7 do
    begin
      if (c and $80000000) <> 0 then
        c := (c shl 1) xor $04C11DB7
      else
        c := c shl 1;
    end;
    GOggCrcTable[i] := c;
  end;
end;

function OggOpusCrc32(const Data: PByte; Len: LongInt): LongWord;
var
  i: LongInt;
  c: LongWord;
begin
  c := 0;
  for i := 0 to Len - 1 do
    c := (c shl 8) xor GOggCrcTable[((c shr 24) xor LongWord(Data[i])) and $FF];
  Result := c;
end;

function GetLE16(P: PByte): LongWord; inline;
begin
  Result := LongWord(P[0]) or (LongWord(P[1]) shl 8);
end;

function GetLE32(P: PByte): LongWord; inline;
begin
  Result := LongWord(P[0]) or (LongWord(P[1]) shl 8) or
    (LongWord(P[2]) shl 16) or (LongWord(P[3]) shl 24);
end;

procedure PutLE16(P: PByte; V: LongWord); inline;
begin
  P[0] := Byte(V and $FF);
  P[1] := Byte((V shr 8) and $FF);
end;

procedure PutLE32(P: PByte; V: LongWord); inline;
begin
  P[0] := Byte(V and $FF);
  P[1] := Byte((V shr 8) and $FF);
  P[2] := Byte((V shr 16) and $FF);
  P[3] := Byte((V shr 24) and $FF);
end;

function GetLE64(P: PByte): Int64;
var
  u, mask: UInt64;
  i: LongInt;
begin
  u := 0;
  for i := 0 to 7 do
    u := u or (UInt64(P[i]) shl (8 * i));
  if (u and (UInt64(1) shl 63)) <> 0 then
  begin
    // Avoid an implementation-defined UInt64->Int64 conversion.
    mask := not u;
    Result := -Int64(mask) - 1;
  end
  else
    Result := Int64(u);
end;

procedure PutLE64(P: PByte; V: Int64);
var
  u: UInt64;
  i: LongInt;
begin
  if V < 0 then
    u := UInt64($FFFFFFFFFFFFFFFF)
  else
    u := UInt64(V);
  for i := 0 to 7 do
    P[i] := Byte((u shr (8 * i)) and $FF);
end;

function DecodeUtf8(const U: UTF8String): string;
{$IFDEF FPC}
var
  i: LongInt;
begin
  // FPC's string is an AnsiString; keep the UTF-8 byte sequence intact
  // instead of routing through the system wide-string manager.
  SetLength(Result, Length(U));
  for i := 1 to Length(U) do
    Result[i] := AnsiChar(U[i]);
end;
{$ELSE}
begin
  Result := UTF8ToString(U);
end;
{$ENDIF}

function EncodeUtf8(const S: string): UTF8String;
begin
  Result := UTF8Encode(S);
end;

function BytesToText(const Data: PByte; Offset, Len: LongInt): string;
var
  u: UTF8String;
  i: LongInt;
begin
  if Len <= 0 then Exit('');
  SetLength(u, Len);
  for i := 0 to Len - 1 do
    u[i + 1] := AnsiChar(Data[Offset + i]);
  Result := DecodeUtf8(u);
end;

function ParseU32(const Data: PByte; Len: LongInt; var Pos: LongInt;
  out V: LongWord): Boolean;
begin
  Result := False;
  V := 0;
  if (Pos < 0) or (Pos + 4 > Len) then Exit;
  V := GetLE32(Data + Pos);
  Inc(Pos, 4);
  Result := True;
end;

function OggOpusParseHead(const Data: PByte; Len: LongInt;
  out Head: TOpusOggHead): Boolean;
begin
  Result := False;
  FillChar(Head, SizeOf(Head), 0);
  if (Data = nil) or (Len < 19) then Exit;
  if (Data[0] <> Ord('O')) or (Data[1] <> Ord('p')) or
     (Data[2] <> Ord('u')) or (Data[3] <> Ord('s')) or
     (Data[4] <> Ord('H')) or (Data[5] <> Ord('e')) or
     (Data[6] <> Ord('a')) or (Data[7] <> Ord('d')) then Exit;
  Head.Version := Data[8];
  Head.Channels := Data[9];
  Head.PreSkip := GetLE16(Data + 10);
  Head.InputSampleRate := LongInt(GetLE32(Data + 12));
  Head.OutputGain := Integer(GetLE16(Data + 16));
  if Head.OutputGain >= 32768 then Dec(Head.OutputGain, 65536);
  Head.MappingFamily := Data[18];
  if Head.Version <> 1 then Exit;
  if (Head.Channels < 1) or (Head.Channels > 2) then Exit;
  if Head.MappingFamily <> 0 then Exit; // only mono/stereo mapping family 0
  if Len < 19 then Exit;
  Head.StreamCount := Head.Channels;
  Head.CoupledCount := 0;
  if Head.Channels = 2 then Head.CoupledCount := 1;
  Result := True;
end;

function OggOpusParseTags(const Data: PByte; Len: LongInt;
  out Tags: TOpusOggComments): Boolean;
var
  pos, vlen, count, clen, i: LongInt;
  v: LongWord;
begin
  Result := False;
  Tags.Vendor := '';
  SetLength(Tags.Items, 0);
  if (Data = nil) or (Len < 16) then Exit;
  if (Data[0] <> Ord('O')) or (Data[1] <> Ord('p')) or
     (Data[2] <> Ord('u')) or (Data[3] <> Ord('s')) or
     (Data[4] <> Ord('T')) or (Data[5] <> Ord('a')) or
     (Data[6] <> Ord('g')) or (Data[7] <> Ord('s')) then Exit;
  pos := 8;
  if not ParseU32(Data, Len, pos, v) then Exit;
  if v > LongWord(Len - pos) then Exit;
  vlen := LongInt(v);
  Tags.Vendor := BytesToText(Data, pos, vlen);
  Inc(pos, vlen);
  if not ParseU32(Data, Len, pos, v) then Exit;
  count := LongInt(v);
  // Each comment needs at least a 4-byte length field.
  if (v > 1000000) or (LongWord(count) * 4 > LongWord(Len - pos)) then Exit;
  SetLength(Tags.Items, count);
  for i := 0 to count - 1 do
  begin
    if not ParseU32(Data, Len, pos, v) then Exit;
    if v > LongWord(Len - pos) then Exit;
    clen := LongInt(v);
    Tags.Items[i] := BytesToText(Data, pos, clen);
    Inc(pos, clen);
  end;
  Result := True;
end;

{ ---------------- TOpusOggWriter ---------------- }

constructor TOpusOggWriter.Create(AStream: TCore_Stream; AChannels, AInputSampleRate,
  APreSkip: LongInt; ASerial: LongWord);
begin
  inherited Create;
  FStream := AStream;
  FChannels := AChannels;
  FInputRate := AInputSampleRate;
  FPreSkip := APreSkip;
  if ASerial = 0 then ASerial := OPUS_OGG_SERIAL;
  FSerial := ASerial;
  FSeq := 0;
  FTotalSamples := 0;
  FPageDataLen := 0;
  FPageSegLen := 0;
  FHeaderOk := False;
  FFinished := False;
  if (FStream <> nil) and ((AChannels = 1) or (AChannels = 2)) and
     (AInputSampleRate > 0) and (APreSkip >= 0) then
    FHeaderOk := WriteHeaders;
end;

destructor TOpusOggWriter.Destroy;
begin
  inherited Destroy;
end;

procedure TOpusOggWriter.AppendSeg(ASeg: Byte);
begin
  if FPageSegLen >= 255 then Exit;
  SetLength(FPageSegs, FPageSegLen + 1);
  FPageSegs[FPageSegLen] := ASeg;
  Inc(FPageSegLen);
end;

procedure TOpusOggWriter.AppendData(const AData: PByte; ALen: LongInt);
var
  oldLen: LongInt;
begin
  if ALen <= 0 then Exit;
  oldLen := FPageDataLen;
  SetLength(FPageData, oldLen + ALen);
  CopyPtr(@AData[0], @FPageData[oldLen], ALen);
  FPageDataLen := oldLen + ALen;
end;

function TOpusOggWriter.WriteRawPage(AFlags: Byte; AGranule: Int64;
  const AData: TOggBytes; ADataLen: LongInt;
  const ASegs: TOggBytes; ASegCount: LongInt): Boolean;
var
  page: TOggBytes;
  total, i: LongInt;
  crc: LongWord;
begin
  Result := False;
  if FStream = nil then Exit;
  total := 27 + ASegCount + ADataLen;
  SetLength(page, total);
  if total > 0 then FillChar(page[0], total, 0);
  page[0] := Ord('O');
  page[1] := Ord('g');
  page[2] := Ord('g');
  page[3] := Ord('S');
  page[4] := 0; // stream_structure_version
  page[5] := AFlags;
  PutLE64(@page[6], AGranule);
  PutLE32(@page[14], FSerial);
  PutLE32(@page[18], FSeq);
  PutLE32(@page[22], 0); // CRC placeholder
  page[26] := Byte(ASegCount);
  for i := 0 to ASegCount - 1 do
    page[27 + i] := ASegs[i];
  if ADataLen > 0 then
    CopyPtr(@AData[0], @page[27 + ASegCount], ADataLen);
  crc := OggOpusCrc32(@page[0], total);
  PutLE32(@page[22], crc);
  try
    FStream.WriteBuffer(page[0], total);
    Inc(FSeq);
    Result := True;
  except
    Result := False;
  end;
end;

function TOpusOggWriter.WriteHeaders: Boolean;
var
  head, tags: TOggBytes;
  vendor: UTF8String;
  vlen, tagsLen, rem: LongInt;
begin
  Result := False;
  // OpusHead: 19 bytes, mapping family 0 (mono/stereo).
  SetLength(head, 19);
  FillChar(head[0], 19, 0);
  CopyPtr(PAnsiChar('OpusHead'), @head[0], 8);
  head[8] := 1; // version
  head[9] := Byte(FChannels);
  PutLE16(@head[10], LongWord(FPreSkip));
  PutLE32(@head[12], LongWord(FInputRate));
  PutLE16(@head[16], 0); // output gain 0 dB
  head[18] := 0;         // mapping family 0
  AppendSeg(19);
  AppendData(@head[0], 19);
  if not FlushPage(2 {BOS}, 0) then Exit;

  // OpusTags: vendor length + vendor + zero user comments.
  vendor := UTF8Encode(OPUS_OGG_VENDOR);
  vlen := Length(vendor);
  tagsLen := 8 + 4 + vlen + 4;
  SetLength(tags, tagsLen);
  FillChar(tags[0], tagsLen, 0);
  CopyPtr(PAnsiChar('OpusTags'), @tags[0], 8);
  PutLE32(@tags[8], LongWord(vlen));
  if vlen > 0 then
    CopyPtr(@vendor[1], @tags[12], vlen);
  PutLE32(@tags[12 + vlen], 0); // user comment list length
  rem := tagsLen;
  while rem >= 255 do
  begin
    AppendSeg(255);
    Dec(rem, 255);
  end;
  AppendSeg(Byte(rem));
  AppendData(@tags[0], tagsLen);
  if not FlushPage(0, 0) then Exit;
  Result := True;
end;

function TOpusOggWriter.FlushPage(AFlags: Byte; AGranule: Int64): Boolean;
begin
  Result := False;
  if FStream = nil then Exit;
  if not WriteRawPage(AFlags, AGranule, FPageData, FPageDataLen,
    FPageSegs, FPageSegLen) then Exit;
  FPageDataLen := 0;
  FPageSegLen := 0;
  Result := True;
end;

function TOpusOggWriter.WritePacket(const Packet: PByte; Len: LongInt;
  ASamples: LongInt): Boolean;
var
  frames: array[0..47] of PByte;
  sizes: array[0..47] of LongInt;
  toc: Byte;
  count, payloadOff, ret, needed, rem: LongInt;
  spf: LongInt;
  samples64: Int64;
begin
  Result := False;
  if (not FHeaderOk) or FFinished or (Packet = nil) or (Len <= 0) or
     (Len > OPUS_OGG_MAX_PACKET) or (FStream = nil) then Exit;

  if ASamples < 0 then
  begin
    ret := OpusPacketParse(Packet, Len, toc, frames, sizes, count, payloadOff);
    if ret <> OPUS_OK then Exit;
    spf := OpusSamplesPerFrame(toc, 48000);
    if spf <= 0 then Exit;
    samples64 := Int64(count) * Int64(spf);
  end
  else
    samples64 := Int64(ASamples);
  if samples64 < 0 then Exit;

  needed := (Len div 255) + 1;
  if (FPageSegLen > 0) and (FPageSegLen + needed > 255) then
  begin
    // Close the current page with the raw sample position of everything
    // already placed in it.
    if not FlushPage(0, FTotalSamples) then Exit;
  end;
  if FPageSegLen + needed > 255 then Exit;

  rem := Len;
  while rem >= 255 do
  begin
    AppendSeg(255);
    Dec(rem, 255);
  end;
  AppendSeg(Byte(rem));
  AppendData(Packet, Len);
  Inc(FTotalSamples, samples64);
  Result := True;
end;

function TOpusOggWriter.Finish(AFinalGranule: Int64): Boolean;
var
  g: Int64;
begin
  Result := False;
  if (not FHeaderOk) or (FStream = nil) then Exit;
  if FFinished then Exit(True);
  if AFinalGranule < 0 then
  begin
    // Default: keep every raw sample after pre-skip (no end trim).
    if FTotalSamples >= Int64(FPreSkip) then g := FTotalSamples
    else g := Int64(FPreSkip);
  end
  else
    g := AFinalGranule;
  if not FlushPage(4 {EOS}, g) then Exit;
  FFinished := True;
  Result := True;
end;

{ ---------------- TOpusOggReader ---------------- }

constructor TOpusOggReader.Create(AStream: TCore_Stream; AOwnsStream: Boolean);
begin
  inherited Create;
  FStream := AStream;
  FOwnsStream := AOwnsStream;
  FHeadersRead := False;
  FHaveSerial := False;
  FSerial := 0;
  FLastError := OPUS_OK;
  FStreamEOF := False;
  FEOSSeen := False;
  FFinalGranule := -1;
  FFinalGranuleValid := False;
  FQueueHead := 0;
  FQueueTail := 0;
  FCurLen := 0;
  FCurStarted := False;
  FDecoder := nil;
  FPreSkip := 0;
  FTotalDecodedRaw := 0;
  FOutputFrames := 0;
  FillChar(FHead, SizeOf(FHead), 0);
  FTags.Vendor := '';
  SetLength(FTags.Items, 0);
end;

destructor TOpusOggReader.Destroy;
begin
  FDecoder.Free;
  if FOwnsStream then
    FStream.Free;
  inherited Destroy;
end;

function ReadStreamExact(AStream: TCore_Stream; P: PByte; Count: LongInt;
  out Got: LongInt): Boolean;
var
  n, total: LongInt;
begin
  Result := False;
  Got := 0;
  if Count <= 0 then begin Result := True; Exit; end;
  total := 0;
  while total < Count do
  begin
    n := AStream.Read(P[total], Count - total);
    if n <= 0 then Break;
    Inc(total, n);
  end;
  Got := total;
  Result := (total = Count);
end;

function TOpusOggReader.ReadPage(out Page: TOpusOggPage): Boolean;
var
  hdr: array[0..26] of Byte;
  got, ns, bodyLen, i, pageLen: LongInt;
  full: TOggBytes;
  crcStored, crcCalc: LongWord;
begin
  Result := False;
  FillChar(Page, SizeOf(Page), 0);
  Page.GranulePos := -1;
  if FStream = nil then Exit;
  if not ReadStreamExact(FStream, @hdr[0], 27, got) then
  begin
    if got = 0 then
    begin
      FStreamEOF := True;
      Exit;
    end;
    FLastError := OPUS_INVALID_PACKET;
    Exit;
  end;
  if (hdr[0] <> Ord('O')) or (hdr[1] <> Ord('g')) or
     (hdr[2] <> Ord('g')) or (hdr[3] <> Ord('S')) or (hdr[4] <> 0) then
  begin
    FLastError := OPUS_INVALID_PACKET;
    Exit;
  end;
  Page.HeaderType := hdr[5];
  Page.GranulePos := GetLE64(@hdr[6]);
  Page.Serial := GetLE32(@hdr[14]);
  Page.Sequence := GetLE32(@hdr[18]);
  Page.Crc := GetLE32(@hdr[22]);
  ns := hdr[26];
  SetLength(Page.Segs, ns);
  if ns > 0 then
    if not ReadStreamExact(FStream, @Page.Segs[0], ns, got) then
    begin
      FLastError := OPUS_INVALID_PACKET;
      Exit;
    end;
  bodyLen := 0;
  for i := 0 to ns - 1 do
    Inc(bodyLen, Page.Segs[i]);
  Page.BodyLen := bodyLen;
  SetLength(Page.Body, bodyLen);
  if bodyLen > 0 then
  begin
    if not ReadStreamExact(FStream, @Page.Body[0], bodyLen, got) then
    begin
      FLastError := OPUS_INVALID_PACKET;
      Exit;
    end;
  end;

  // Rebuild the page with a zero CRC field and verify the stored CRC.
  pageLen := 27 + ns + bodyLen;
  SetLength(full, pageLen);
  FillChar(full[0], pageLen, 0);
  CopyPtr(@hdr[0], @full[0], 27);
  full[22] := 0; full[23] := 0; full[24] := 0; full[25] := 0;
  if ns > 0 then CopyPtr(@Page.Segs[0], @full[27], ns);
  if bodyLen > 0 then CopyPtr(@Page.Body[0], @full[27 + ns], bodyLen);
  crcCalc := OggOpusCrc32(@full[0], pageLen);
  crcStored := Page.Crc;
  if crcCalc <> crcStored then
  begin
    FLastError := OPUS_INVALID_PACKET;
    Exit;
  end;
  Result := True;
end;

function TOpusOggReader.PumpPage: LongInt;
var
  page: TOpusOggPage;
  off, i, k, remaining: LongInt;
  seg: LongInt;
  oldLen: LongInt;
  wasContinued: Boolean;
  newItem: TOggBytes;
begin
  Result := 0;
  if FLastError <> OPUS_OK then begin Result := -1; Exit; end;
  if FEOSSeen then begin Result := 0; Exit; end;

  if not ReadPage(page) then
  begin
    if FLastError <> OPUS_OK then Result := -1 else Result := 0;
    Exit;
  end;
  if not FHaveSerial then
  begin
    FSerial := page.Serial;
    FHaveSerial := True;
  end;
  if page.Serial <> FSerial then
  begin
    // Ignore pages of multiplexed streams other than the first Opus stream.
    Result := 1;
    Exit;
  end;

  wasContinued := FCurStarted;
  if ((page.HeaderType and 1) <> 0) <> wasContinued then
  begin
    FLastError := OPUS_INVALID_PACKET;
    Result := -1;
    Exit;
  end;

  off := 0;
  for i := 0 to Length(page.Segs) - 1 do
  begin
    seg := page.Segs[i];
    if not FCurStarted then
    begin
      SetLength(FCurData, 0);
      FCurLen := 0;
      FCurStarted := True;
    end;
    if seg > 0 then
    begin
      oldLen := FCurLen;
      SetLength(FCurData, oldLen + seg);
      CopyPtr(@page.Body[off], @FCurData[oldLen], seg);
      FCurLen := oldLen + seg;
      Inc(off, seg);
    end;
    if seg < 255 then
    begin
      // Packet complete: queue a copy.
      newItem := copy(FCurData, 0, FCurLen);
      if FQueueTail >= Length(FQueue) then
      begin
        if FQueueHead > 0 then
        begin
          // Compact consumed queue slots using managed safe assignments.
          remaining := FQueueTail - FQueueHead;
          for k := 0 to remaining - 1 do
            FQueue[k] := FQueue[FQueueHead + k];
          for k := remaining to FQueueTail - 1 do
            FQueue[k] := nil;
          FQueueHead := 0;
          FQueueTail := remaining;
        end;
        if FQueueTail >= Length(FQueue) then
          SetLength(FQueue, Length(FQueue) + 64);
      end;
      FQueue[FQueueTail] := newItem;
      Inc(FQueueTail);
      FCurStarted := False;
      FCurLen := 0;
      SetLength(FCurData, 0);
    end;
  end;

  if (page.HeaderType and 4 {EOS}) <> 0 then
  begin
    if FCurStarted then
    begin
      FLastError := OPUS_INVALID_PACKET;
      Result := -1;
      Exit;
    end;
    FEOSSeen := True;
    if page.GranulePos >= 0 then
    begin
      FFinalGranule := page.GranulePos;
      FFinalGranuleValid := True;
    end;
  end;
  Result := 1;
end;

function TOpusOggReader.PopQueued(out Packet: TOggBytes): Boolean;
begin
  Result := False;
  SetLength(Packet, 0);
  if FQueueHead >= FQueueTail then Exit;
  Packet := FQueue[FQueueHead];
  FQueue[FQueueHead] := nil;
  Inc(FQueueHead);
  if FQueueHead >= FQueueTail then
  begin
    FQueueHead := 0;
    FQueueTail := 0;
  end;
  Result := True;
end;

function TOpusOggReader.NextRawPacket(out Packet: TOggBytes): Boolean;
var
  r: LongInt;
begin
  Result := False;
  SetLength(Packet, 0);
  while FQueueHead >= FQueueTail do
  begin
    r := PumpPage;
    if r <= 0 then Exit(False);
  end;
  Result := PopQueued(Packet);
end;

function TOpusOggReader.ReadHeaders: Boolean;
var
  packet: TOggBytes;
begin
  Result := False;
  if FHeadersRead then Exit(True);
  if not NextRawPacket(packet) then
  begin
    if FLastError = OPUS_OK then FLastError := OPUS_INVALID_PACKET;
    Exit;
  end;
  if not OggOpusParseHead(@packet[0], Length(packet), FHead) then
  begin
    FLastError := OPUS_INVALID_PACKET;
    Exit;
  end;
  if not NextRawPacket(packet) then
  begin
    if FLastError = OPUS_OK then FLastError := OPUS_INVALID_PACKET;
    Exit;
  end;
  if not OggOpusParseTags(@packet[0], Length(packet), FTags) then
  begin
    FLastError := OPUS_INVALID_PACKET;
    Exit;
  end;
  FPreSkip := FHead.PreSkip;
  FTotalDecodedRaw := 0;
  FOutputFrames := 0;
  FHeadersRead := True;
  Result := True;
end;

function TOpusOggReader.ReadNextPacket(out Packet: TOggBytes): Boolean;
begin
  Result := False;
  SetLength(Packet, 0);
  if not FHeadersRead then
    if not ReadHeaders then Exit;
  Result := NextRawPacket(Packet);
end;

function TOpusOggReader.DecodeNextPacket(var PCM: TPcmArray): LongInt;
var
  packetBytes: TOggBytes;
  rawBuf: TPcmArray;
  n, skip, avail, ch: LongInt;
  allowed, limit: Int64;
begin
  Result := 0;
  SetLength(PCM, 0);
  if not FHeadersRead then
    if not ReadHeaders then
    begin
      if FLastError <> OPUS_OK then Result := FLastError else Result := OPUS_INVALID_PACKET;
      Exit;
    end;
  if FDecoder = nil then
    FDecoder := TOpusDecoder.Create(48000, FHead.Channels);

  while True do
  begin
    if not NextRawPacket(packetBytes) then
    begin
      if FLastError <> OPUS_OK then Result := FLastError else Result := 0;
      Exit;
    end;
    if Length(packetBytes) = 0 then Continue;
    n := FDecoder.Decode(@packetBytes[0], Length(packetBytes), rawBuf);
    if n < 0 then
    begin
      Result := n;
      Exit;
    end;
    if n = 0 then Continue;
    ch := FHead.Channels;
    // Discard pre-skip samples at the start of the stream.
    skip := 0;
    if FTotalDecodedRaw < FPreSkip then
    begin
      if FPreSkip - FTotalDecodedRaw >= n then skip := n
      else skip := LongInt(FPreSkip - FTotalDecodedRaw);
    end;
    Inc(FTotalDecodedRaw, n);
    avail := n - skip;
    if avail > 0 then
    begin
      // EOS granule position is the final total output + pre-skip; clamp the
      // output so the last packet can be trimmed accurately.
      if FFinalGranuleValid then
      begin
        limit := FFinalGranule - FPreSkip;
        if limit < 0 then limit := 0;
        allowed := limit - FOutputFrames;
        if allowed <= 0 then
        begin
          SetLength(PCM, 0);
          Result := 0;
          Exit;
        end;
        if Int64(avail) > allowed then avail := LongInt(allowed);
      end;
      SetLength(PCM, avail * ch);
      CopyPtr(@rawBuf[skip * ch], @PCM[0], avail * ch * SizeOf(Single));
      Inc(FOutputFrames, avail);
      Result := avail;
      Exit;
    end;
    // Entire packet covered by pre-skip: continue with the next packet unless
    // the stream has already been fully served.
    if FFinalGranuleValid then
    begin
      limit := FFinalGranule - FPreSkip;
      if limit <= 0 then
      begin
        Result := 0;
        Exit;
      end;
    end;
  end;
end;

function TOpusOggReader.DecodeAll(var PCM: TPcmArray;
  out TotalFrames: Int64): Boolean;
var
  chunk: TPcmArray;
  got: LongInt;
  oldLen: LongInt;
  ch: LongInt;
begin
  Result := False;
  SetLength(PCM, 0);
  TotalFrames := 0;
  if not ReadHeaders then Exit;
  ch := FHead.Channels;
  repeat
    got := DecodeNextPacket(chunk);
    if got < 0 then
    begin
      FLastError := got;
      Exit;
    end;
    if got = 0 then Break;
    oldLen := Length(PCM);
    SetLength(PCM, oldLen + got * ch);
    CopyPtr(@chunk[0], @PCM[oldLen], got * ch * SizeOf(Single));
    Inc(TotalFrames, got);
  until False;
  Result := True;
end;

{ ---------------- high-level stream and file helpers ---------------- }

function OggOpusEncodeStream(const PCM: TPcmArray; Channels, Bitrate: LongInt;
  Dest: TCore_Stream; FrameSamples: LongInt; PreSkip: LongInt): Boolean;
var
  writer: TOpusOggWriter;
  enc: TOpusEncoder;
  framePcm: TPcmArray;
  packet: GW.Opus.Types.TByteArray;
  totalFrames, neededRaw, frameCount, frame, base, copyFrames, i, n: Int64;
  frameLen, ch: LongInt;
begin
  Result := False;
  if (Dest = nil) or (Channels < 1) or (Channels > 2) or (Bitrate <= 0) or
     (PreSkip < 0) then Exit;
  if (FrameSamples <> 120) and (FrameSamples <> 240) and
     (FrameSamples <> 480) and (FrameSamples <> 960) then Exit;
  if (Length(PCM) mod Channels) <> 0 then Exit;
  totalFrames := Length(PCM) div Channels;
  neededRaw := totalFrames + Int64(PreSkip);
  if neededRaw <= 0 then frameCount := 0
  else frameCount := (neededRaw + Int64(FrameSamples) - 1) div Int64(FrameSamples);

  writer := TOpusOggWriter.Create(Dest, Channels, 48000, PreSkip, OPUS_OGG_SERIAL);
  enc := TOpusEncoder.Create(48000, Channels, Bitrate);
  try
    if not writer.HeaderOk then Exit;
    enc.FrameSamples := FrameSamples;
    enc.Reset;
    ch := Channels;
    frameLen := FrameSamples * ch;
    SetLength(framePcm, frameLen);
    for frame := 0 to frameCount - 1 do
    begin
      // Zero the whole frame first so padding frames at the end are silence.
      for i := 0 to frameLen - 1 do framePcm[i] := 0;
      base := frame * Int64(FrameSamples);
      if base < totalFrames then
      begin
        copyFrames := totalFrames - base;
        if copyFrames > Int64(FrameSamples) then copyFrames := Int64(FrameSamples);
        for i := 0 to copyFrames * ch - 1 do
          framePcm[i] := PCM[base * ch + i];
      end;
      n := enc.Encode(framePcm, packet);
      if n <= 0 then Exit;
      if not writer.WritePacket(@packet[0], LongInt(n), FrameSamples) then Exit;
    end;
    if not writer.Finish(Int64(PreSkip) + totalFrames) then Exit;
    Result := True;
  finally
    enc.Free;
    writer.Free;
  end;
end;

function OggOpusDecodeStream(Src: TCore_Stream; out PCM: TPcmArray;
  out SampleRate, Channels: LongInt): Boolean;
var
  reader: TOpusOggReader;
  frames: Int64;
begin
  Result := False;
  SetLength(PCM, 0);
  SampleRate := 48000;
  Channels := 0;
  if Src = nil then Exit;
  reader := TOpusOggReader.Create(Src, False);
  try
    if not reader.DecodeAll(PCM, frames) then Exit;
    SampleRate := 48000;
    Channels := reader.Channels;
    Result := True;
  finally
    reader.Free;
  end;
end;

function SaveOggOpusFile(const FileName: string; const PCM: TPcmArray;
  Channels, Bitrate: LongInt; FrameSamples: LongInt; PreSkip: LongInt): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  try
    fs := TCore_FileStream.Create(FileName, fmCreate);
    try
      Result := OggOpusEncodeStream(PCM, Channels, Bitrate, fs, FrameSamples, PreSkip);
    finally
      fs.Free;
    end;
  except
    Result := False;
  end;
end;

function LoadOggOpusFile(const FileName: string; out PCM: TPcmArray;
  out SampleRate, Channels: LongInt): Boolean;
var
  fs: TCore_FileStream;
begin
  Result := False;
  SetLength(PCM, 0);
  SampleRate := 0;
  Channels := 0;
  if not FileExists(FileName) then Exit;
  try
    fs := TCore_FileStream.Create(FileName, fmOpenRead or fmShareDenyNone);
    try
      Result := OggOpusDecodeStream(fs, PCM, SampleRate, Channels);
    finally
      fs.Free;
    end;
  except
    Result := False;
  end;
end;

function DecodeOggOpusToWavStream(Src, Dst: TCore_Stream): Boolean;
var
  PCM: TPcmArray;
  rate, channels: LongInt;
begin
  Result := False;
  if (Src = nil) or (Dst = nil) then Exit;
  if not OggOpusDecodeStream(Src, PCM, rate, channels) then Exit;
  Result := SaveWavPcm16Stream(Dst, rate, channels, PCM);
end;

function DecodeOggOpusToWavFile(const OpusFile, WavFile: string): Boolean;
var
  fsIn, fsOut: TCore_FileStream;
begin
  Result := False;
  if not FileExists(OpusFile) then Exit;
  try
    fsIn := TCore_FileStream.Create(OpusFile, fmOpenRead or fmShareDenyNone);
    try
      fsOut := TCore_FileStream.Create(WavFile, fmCreate);
      try
        Result := DecodeOggOpusToWavStream(fsIn, fsOut);
      finally
        fsOut.Free;
      end;
    finally
      fsIn.Free;
    end;
  except
    Result := False;
  end;
end;

initialization
  InitOggCrcTable;
end.
