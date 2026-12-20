unit GW.FLAC.Metadata;

{ ****************************************************************************** }
{ * Z.FLAC.Metadata                                                          * }
{ * ------------------------------------------------------------------------ * }
{ * Native FLAC stream header and metadata block handling.                   * }
{ *                                                                          * }
{ * Layout handled here:                                                     * }
{ *   "fLaC" marker, then a chain of metadata blocks                         * }
{ *   (1 bit last flag + 7 bit type + 24 bit big-endian length + body)       * }
{ *   STREAMINFO is mandatory and must be the first block.                   * }
{ *                                                                          * }
{ * VORBIS_COMMENT is the only other block parsed into fields (vendor and    * }
{ * comments); PADDING, APPLICATION, SEEKTABLE, CUESHEET and PICTURE are      * }
{ * skipped but recorded so tools can report them. An ID3v2 tag in front of  * }
{ * the marker is tolerated and skipped.                                     * }
{ ****************************************************************************** }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Z.Core, GW.FLAC.Types;

type
  TFLACMetadata = class
  public
    StreamInfo: TFLACStreamInfo;
    HasStreamInfo: Boolean;
    Vendor: string;
    Comments: TCore_StringList;
    Blocks: array of TFLACMetadataBlock;
    BlockCount: Integer;
    FirstFrameOffset: Int64;
    constructor Create;
    destructor Destroy; override;
    procedure Clear;
  end;

{ Big-endian field helpers shared with the encoder. }
function FLACReadBE16(aData: PByte): Integer;
function FLACReadBE24(aData: PByte): Integer;
function FLACReadBE32(aData: PByte): LongWord;
procedure FLACWriteBE16(aData: PByte; aValue: Integer);
procedure FLACWriteBE24(aData: PByte; aValue: Integer);
procedure FLACWriteBE32(aData: PByte; aValue: LongWord);

{ Parses / serializes the 34-byte STREAMINFO body. Returns False when the
  decoded values are outside the ranges RFC 9639 allows. }
function FLACParseStreamInfo(aBody: PByte; out aInfo: TFLACStreamInfo): Boolean;
procedure FLACBuildStreamInfo(const aInfo: TFLACStreamInfo; aBody: PByte);

{ Reads the marker and all metadata blocks, leaving aStream positioned on the
  first frame (also recorded in aMeta.FirstFrameOffset). Returns False with an
  English message on any structural error. }
function FLACReadMetadata(aStream: TCore_Stream; aMeta: TFLACMetadata;
  out aError: string): Boolean;

{ Parses a stream and returns only its STREAMINFO record. The stream is
  rewound to position 0 before reading and left after the first frame header. }
function FLACProbeStream(aStream: TCore_Stream; out aInfo: TFLACStreamInfo;
  out aError: string): Boolean;

{ Opens a file and reads only its metadata. }
function FLACProbeFile(const aFileName: string; out aInfo: TFLACStreamInfo;
  out aError: string): Boolean;

{ Writes "fLaC" + STREAMINFO and optionally a VORBIS_COMMENT block. The
  STREAMINFO body always starts at absolute offset 8 so it can be rewritten
  in place once the total sample count and MD5 are known. }
procedure FLACWriteMetadata(aStream: TCore_Stream; const aInfo: TFLACStreamInfo;
  aWriteVorbisComment: Boolean; const aVendor: string;
  const aComments: array of string);

{ Rewrites the STREAMINFO body at offset 8 of a seekable stream and restores
  the previous stream position. }
procedure FLACRewriteStreamInfo(aStream: TCore_Stream; const aInfo: TFLACStreamInfo);

implementation

function FLACReadBE16(aData: PByte): Integer;
begin
  Result := (Integer(aData[0]) shl 8) or Integer(aData[1]);
end;

function FLACReadBE24(aData: PByte): Integer;
begin
  Result := (Integer(aData[0]) shl 16) or (Integer(aData[1]) shl 8) or Integer(aData[2]);
end;

function FLACReadBE32(aData: PByte): LongWord;
begin
  Result := (LongWord(aData[0]) shl 24) or (LongWord(aData[1]) shl 16) or
    (LongWord(aData[2]) shl 8) or LongWord(aData[3]);
end;

procedure FLACWriteBE16(aData: PByte; aValue: Integer);
begin
  aData[0] := Byte((aValue shr 8) and $FF);
  aData[1] := Byte(aValue and $FF);
end;

procedure FLACWriteBE24(aData: PByte; aValue: Integer);
begin
  aData[0] := Byte((aValue shr 16) and $FF);
  aData[1] := Byte((aValue shr 8) and $FF);
  aData[2] := Byte(aValue and $FF);
end;

procedure FLACWriteBE32(aData: PByte; aValue: LongWord);
begin
  aData[0] := Byte((aValue shr 24) and $FF);
  aData[1] := Byte((aValue shr 16) and $FF);
  aData[2] := Byte((aValue shr 8) and $FF);
  aData[3] := Byte(aValue and $FF);
end;

{ ---------------------------------------------------------------------------
  TFLACMetadata
  --------------------------------------------------------------------------- }

constructor TFLACMetadata.Create;
begin
  inherited Create;
  Comments := TCore_StringList.Create;
  Clear;
end;

destructor TFLACMetadata.Destroy;
begin
  Comments.Free;
  inherited Destroy;
end;

procedure TFLACMetadata.Clear;
begin
  FillChar(StreamInfo, SizeOf(StreamInfo), 0);
  HasStreamInfo := False;
  Vendor := '';
  Comments.Clear;
  SetLength(Blocks, 0);
  BlockCount := 0;
  FirstFrameOffset := 0;
end;

{ ---------------------------------------------------------------------------
  STREAMINFO
  --------------------------------------------------------------------------- }

function FLACParseStreamInfo(aBody: PByte; out aInfo: TFLACStreamInfo): Boolean;
var
  hi, lo: Int64;
  i: Integer;
begin
  FillChar(aInfo, SizeOf(aInfo), 0);
  if aBody = nil then
    Exit(False);
  aInfo.MinBlockSize := FLACReadBE16(aBody + 0);
  aInfo.MaxBlockSize := FLACReadBE16(aBody + 2);
  aInfo.MinFrameSize := FLACReadBE24(aBody + 4);
  aInfo.MaxFrameSize := FLACReadBE24(aBody + 7);

  hi := 0;
  for i := 10 to 13 do
    hi := (hi shl 8) or Int64(aBody[i]);
  lo := 0;
  for i := 14 to 17 do
    lo := (lo shl 8) or Int64(aBody[i]);

  aInfo.SampleRate := Integer((hi shr 12) and $FFFFF);
  aInfo.Channels := Integer((hi shr 9) and 7) + 1;
  aInfo.BitsPerSample := Integer((hi shr 4) and $1F) + 1;
  aInfo.TotalSamples := ((hi and $F) shl 32) or lo;
  for i := 0 to 15 do
    aInfo.MD5[i] := aBody[18 + i];

  { Values outside these ranges describe a stream FLAC cannot represent. }
  Result := (aInfo.SampleRate > 0) and (aInfo.SampleRate <= 1048575) and
    (aInfo.Channels >= 1) and (aInfo.Channels <= FLAC_MAX_CHANNELS) and
    (aInfo.BitsPerSample >= FLAC_MIN_BITS_PER_SAMPLE) and
    (aInfo.BitsPerSample <= FLAC_MAX_BITS_PER_SAMPLE);
end;

procedure FLACBuildStreamInfo(const aInfo: TFLACStreamInfo; aBody: PByte);
var
  hi, lo: Int64;
begin
  FLACWriteBE16(aBody + 0, aInfo.MinBlockSize);
  FLACWriteBE16(aBody + 2, aInfo.MaxBlockSize);
  FLACWriteBE24(aBody + 4, aInfo.MinFrameSize);
  FLACWriteBE24(aBody + 7, aInfo.MaxFrameSize);

  { 20 bit rate | 3 bit channels-1 | 5 bit bps-1 | high 4 bits of total }
  hi := (Int64(aInfo.SampleRate and $FFFFF) shl 44) or
    (Int64((aInfo.Channels - 1) and 7) shl 41) or
    (Int64((aInfo.BitsPerSample - 1) and $1F) shl 36) or
    ((aInfo.TotalSamples shr 32) and $F);
  lo := aInfo.TotalSamples and $FFFFFFFF;

  aBody[10] := Byte((hi shr 56) and $FF);
  aBody[11] := Byte((hi shr 48) and $FF);
  aBody[12] := Byte((hi shr 40) and $FF);
  aBody[13] := Byte((hi shr 32) and $FF);
  aBody[14] := Byte((lo shr 24) and $FF);
  aBody[15] := Byte((lo shr 16) and $FF);
  aBody[16] := Byte((lo shr 8) and $FF);
  aBody[17] := Byte(lo and $FF);

  CopyPtr(@aInfo.MD5[0], @aBody[18], 16);
end;

{ ---------------------------------------------------------------------------
  Metadata reading
  --------------------------------------------------------------------------- }

function DecodeUtf8Bytes(aData: PByte; aLen: Integer): string;
var
  i, count: Integer;
  cp: LongWord;
  b: Byte;
begin
  { Strip trailing NUL characters some taggers append. }
  while (aLen > 0) and (aData[aLen - 1] = 0) do
    Dec(aLen);
  if aLen <= 0 then
    Exit('');
  {$IFDEF UNICODE}
  { Delphi strings are UTF-16; decode the UTF-8 tag text properly so a CJK
    comment shows as text instead of mojibake. }
  SetLength(Result, aLen);
  count := 0;
  i := 0;
  while i < aLen do
  begin
    b := aData[i];
    Inc(i);
    if b < $80 then
      cp := b
    else if ((b and $E0) = $C0) and (i < aLen) then
    begin
      cp := ((LongWord(b) and $1F) shl 6) or (LongWord(aData[i]) and $3F);
      Inc(i);
    end
    else if ((b and $F0) = $E0) and (i + 1 < aLen) then
    begin
      cp := ((LongWord(b) and $0F) shl 12) or
        ((LongWord(aData[i]) and $3F) shl 6) or (LongWord(aData[i + 1]) and $3F);
      Inc(i, 2);
    end
    else if ((b and $F8) = $F0) and (i + 2 < aLen) then
    begin
      cp := ((LongWord(b) and $07) shl 18) or
        ((LongWord(aData[i]) and $3F) shl 12) or
        ((LongWord(aData[i + 1]) and $3F) shl 6) or (LongWord(aData[i + 2]) and $3F);
      Inc(i, 3);
      if cp > $FFFF then
      begin
        Dec(cp, $10000);
        Inc(count);
        Result[count] := WideChar($D800 or (cp shr 10));
        Inc(count);
        Result[count] := WideChar($DC00 or (cp and $3FF));
        Continue;
      end;
    end
    else
      cp := $FFFD;
    if cp <= $FFFF then
    begin
      Inc(count);
      Result[count] := WideChar(cp);
    end;
  end;
  SetLength(Result, count);
  {$ELSE}
  SetLength(Result, aLen);
  for i := 0 to aLen - 1 do
    Result[i + 1] := Char(aData[i]);
  {$ENDIF}
end;

function StringToUtf8Bytes(const aText: string): TBytes;
var
  i, n: Integer;
  cp: LongWord;
  w: Word;
begin
  SetLength(Result, Length(aText) * 4 + 4);
  n := 0;
  i := 1;
  while i <= Length(aText) do
  begin
    {$IFDEF UNICODE}
    w := Word(aText[i]);
    if (w >= $D800) and (w <= $DBFF) and (i < Length(aText)) then
    begin
      cp := $10000 + ((LongWord(w) - $D800) shl 10) +
        (LongWord(Word(aText[i + 1])) - $DC00);
      Inc(i, 2);
    end
    else
    begin
      cp := w;
      Inc(i);
    end;
    {$ELSE}
    cp := Ord(aText[i]);
    Inc(i);
    {$ENDIF}
    if cp < $80 then
    begin
      Result[n] := Byte(cp);
      Inc(n);
    end
    else if cp < $800 then
    begin
      Result[n] := Byte($C0 or (cp shr 6));
      Result[n + 1] := Byte($80 or (cp and $3F));
      Inc(n, 2);
    end
    else if cp < $10000 then
    begin
      Result[n] := Byte($E0 or (cp shr 12));
      Result[n + 1] := Byte($80 or ((cp shr 6) and $3F));
      Result[n + 2] := Byte($80 or (cp and $3F));
      Inc(n, 3);
    end
    else
    begin
      Result[n] := Byte($F0 or (cp shr 18));
      Result[n + 1] := Byte($80 or ((cp shr 12) and $3F));
      Result[n + 2] := Byte($80 or ((cp shr 6) and $3F));
      Result[n + 3] := Byte($80 or (cp and $3F));
      Inc(n, 4);
    end;
  end;
  SetLength(Result, n);
end;

procedure ParseVorbisComment(aMeta: TFLACMetadata; aData: PByte; aLen: Integer);
var
  pos, i: Integer;
  vendorLen, commentCount, cLen: LongWord;

  function ReadLE32(out aValue: LongWord): Boolean;
  begin
    if pos + 4 > aLen then
      Exit(False);
    aValue := LongWord(aData[pos]) or (LongWord(aData[pos + 1]) shl 8) or
      (LongWord(aData[pos + 2]) shl 16) or (LongWord(aData[pos + 3]) shl 24);
    Inc(pos, 4);
    Result := True;
  end;

begin
  pos := 0;
  if not ReadLE32(vendorLen) then
    Exit;
  if (vendorLen > LongWord(aLen - pos)) then
    Exit;
  aMeta.Vendor := DecodeUtf8Bytes(aData + pos, Integer(vendorLen));
  Inc(pos, Integer(vendorLen));
  if not ReadLE32(commentCount) then
    Exit;
  if commentCount > LongWord(aLen - pos) then
    Exit;
  for i := 0 to Integer(commentCount) - 1 do
  begin
    if not ReadLE32(cLen) then
      Break;
    if cLen > LongWord(aLen - pos) then
      Break;
    aMeta.Comments.Add(DecodeUtf8Bytes(aData + pos, Integer(cLen)));
    Inc(pos, Integer(cLen));
  end;
end;

function SkipID3v2(aStream: TCore_Stream): Boolean;
var
  hdr: array [0 .. 9] of Byte;
  tagSize: Int64;
  footer: Boolean;
begin
  Result := False;
  if aStream.Size - aStream.Position < 10 then
    Exit;
  aStream.ReadBuffer(hdr, 10);
  if (hdr[0] <> Ord('I')) or (hdr[1] <> Ord('D')) or (hdr[2] <> Ord('3')) then
  begin
    { Not an ID3 tag: rewind the ten bytes we peeked at. }
    aStream.Position := aStream.Position - 10;
    Exit;
  end;
  tagSize := (Int64(hdr[6] and $7F) shl 21) or (Int64(hdr[7] and $7F) shl 14) or
    (Int64(hdr[8] and $7F) shl 7) or Int64(hdr[9] and $7F);
  footer := (hdr[5] and $10) <> 0;
  tagSize := tagSize + 10;
  if footer then
    tagSize := tagSize + 10;
  aStream.Position := 10 + tagSize;
  if aStream.Position > aStream.Size then
    aStream.Position := aStream.Size;
  Result := True;
end;

function FLACReadMetadata(aStream: TCore_Stream; aMeta: TFLACMetadata;
  out aError: string): Boolean;
var
  marker: array [0 .. 3] of Byte;
  blkHdr: array [0 .. 3] of Byte;
  blkType, blkLen: Integer;
  isLast: Boolean;
  body: TBytes;
  blk: TFLACMetadataBlock;
  firstBlock: Boolean;
begin
  Result := False;
  aError := '';
  aMeta.Clear;
  try
    aStream.Position := 0;
    if aStream.Size < 8 then
    begin
      aError := 'stream too short to hold a FLAC header';
      Exit;
    end;

    SkipID3v2(aStream);
    aStream.ReadBuffer(marker, 4);
    if (marker[0] <> Ord('f')) or (marker[1] <> Ord('L')) or
       (marker[2] <> Ord('a')) or (marker[3] <> Ord('C')) then
    begin
      aError := 'missing fLaC stream marker';
      Exit;
    end;

    firstBlock := True;
    repeat
      if aStream.Position + 4 > aStream.Size then
      begin
        aError := 'truncated metadata block header';
        Exit;
      end;
      aStream.ReadBuffer(blkHdr, 4);
      isLast := (blkHdr[0] and $80) <> 0;
      blkType := blkHdr[0] and $7F;
      blkLen := (Integer(blkHdr[1]) shl 16) or (Integer(blkHdr[2]) shl 8) or Integer(blkHdr[3]);

      if (blkType < 0) or (blkType > 6) then
      begin
        { RFC 9639: types 7..126 are reserved and must be skipped by readers
          that do not understand them; type 127 is invalid. }
        if blkType = FLAC_META_INVALID then
        begin
          aError := 'invalid metadata block type 127';
          Exit;
        end;
      end;

      if firstBlock and (blkType <> FLAC_META_STREAMINFO) then
      begin
        aError := 'first metadata block is not STREAMINFO';
        Exit;
      end;
      if aStream.Position + blkLen > aStream.Size then
      begin
        aError := Format('truncated metadata block %s (declared %d bytes)',
          [FLACMetadataTypeText(blkType), blkLen]);
        Exit;
      end;

      blk.BlockType := blkType;
      blk.Length := blkLen;
      blk.IsLast := isLast;
      blk.BodyOffset := aStream.Position;
      if aMeta.BlockCount >= Length(aMeta.Blocks) then
        SetLength(aMeta.Blocks, aMeta.BlockCount * 2 + 8);
      aMeta.Blocks[aMeta.BlockCount] := blk;
      Inc(aMeta.BlockCount);

      if blkType = FLAC_META_STREAMINFO then
      begin
        if blkLen <> FLAC_STREAMINFO_BYTES then
        begin
          aError := Format('STREAMINFO block has length %d, expected 34', [blkLen]);
          Exit;
        end;
        SetLength(body, 34);
        aStream.ReadBuffer(body[0], 34);
        if not FLACParseStreamInfo(@body[0], aMeta.StreamInfo) then
        begin
          aError := 'STREAMINFO carries values outside the FLAC ranges';
          Exit;
        end;
        aMeta.HasStreamInfo := True;
      end
      else if blkType = FLAC_META_VORBIS_COMMENT then
      begin
        SetLength(body, blkLen);
        if blkLen > 0 then
          aStream.ReadBuffer(body[0], blkLen);
        ParseVorbisComment(aMeta, @body[0], blkLen);
      end
      else
      begin
        { Skip the body; metadata block lengths are part of the format, a
          stream that ends inside one is caught by the bounds check above. }
        aStream.Position := aStream.Position + blkLen;
      end;

      firstBlock := False;
    until isLast;

    if not aMeta.HasStreamInfo then
    begin
      aError := 'no STREAMINFO block found';
      Exit;
    end;
    aMeta.FirstFrameOffset := aStream.Position;
    Result := True;
  except
    on e: Core_Exception do
      aError := 'metadata read failed: ' + e.Message;
  end;
end;

function FLACProbeStream(aStream: TCore_Stream; out aInfo: TFLACStreamInfo;
  out aError: string): Boolean;
var
  meta: TFLACMetadata;
begin
  Result := False;
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if aStream = nil then
  begin
    aError := 'stream is nil';
    Exit;
  end;
  meta := TFLACMetadata.Create;
  try
    try
      aStream.Position := 0;
      Result := FLACReadMetadata(aStream, meta, aError);
      if Result then
        aInfo := meta.StreamInfo;
    except
      on e: Core_Exception do
      begin
        aError := e.Message;
        Result := False;
      end;
    end;
  finally
    meta.Free;
  end;
end;

function FLACProbeFile(const aFileName: string; out aInfo: TFLACStreamInfo;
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
      Result := FLACProbeStream(fs, aInfo, aError);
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
  Metadata writing
  --------------------------------------------------------------------------- }

procedure WriteLE32(aStream: TCore_Stream; aValue: LongWord);
var
  b: array [0 .. 3] of Byte;
begin
  b[0] := Byte(aValue and $FF);
  b[1] := Byte((aValue shr 8) and $FF);
  b[2] := Byte((aValue shr 16) and $FF);
  b[3] := Byte((aValue shr 24) and $FF);
  aStream.WriteBuffer(b, 4);
end;

procedure WriteUtf8String(aStream: TCore_Stream; const aText: string);
var
  u: TBytes;
begin
  u := StringToUtf8Bytes(aText);
  WriteLE32(aStream, LongWord(Length(u)));
  if Length(u) > 0 then
    aStream.WriteBuffer(u[0], Length(u));
end;

procedure FLACWriteMetadata(aStream: TCore_Stream; const aInfo: TFLACStreamInfo;
  aWriteVorbisComment: Boolean; const aVendor: string;
  const aComments: array of string);
var
  body: array [0 .. 33] of Byte;
  hdr: array [0 .. 3] of Byte;
  marker: array [0 .. 3] of Byte;
  i, commentBytes: Integer;
  meta: TCore_MemoryStream;
begin
  marker[0] := Ord('f');
  marker[1] := Ord('L');
  marker[2] := Ord('a');
  marker[3] := Ord('C');
  aStream.WriteBuffer(marker[0], 4);

  FLACBuildStreamInfo(aInfo, @body[0]);
  hdr[0] := FLAC_META_STREAMINFO;
  if not aWriteVorbisComment then
    hdr[0] := hdr[0] or $80;
  hdr[1] := 0;
  hdr[2] := 0;
  hdr[3] := 34;
  aStream.WriteBuffer(hdr, 4);
  aStream.WriteBuffer(body, 34);

  if aWriteVorbisComment then
  begin
    { Build the comment block in memory first so its 24-bit length is known
      before the block header is written. }
    meta := TCore_MemoryStream.Create;
    try
      WriteUtf8String(meta, aVendor);
      WriteLE32(meta, LongWord(Length(aComments)));
      for i := 0 to High(aComments) do
        WriteUtf8String(meta, aComments[i]);
      commentBytes := Integer(meta.Size);
      hdr[0] := $80 or FLAC_META_VORBIS_COMMENT;
      hdr[1] := Byte((commentBytes shr 16) and $FF);
      hdr[2] := Byte((commentBytes shr 8) and $FF);
      hdr[3] := Byte(commentBytes and $FF);
      aStream.WriteBuffer(hdr, 4);
      if commentBytes > 0 then
        aStream.WriteBuffer(meta.Memory^, commentBytes);
    finally
      meta.Free;
    end;
  end;
end;

procedure FLACRewriteStreamInfo(aStream: TCore_Stream; const aInfo: TFLACStreamInfo);
var
  body: array [0 .. 33] of Byte;
  saved: Int64;
begin
  FLACBuildStreamInfo(aInfo, @body[0]);
  saved := aStream.Position;
  aStream.Position := 8;
  aStream.WriteBuffer(body, 34);
  aStream.Position := saved;
end;

end.
