{ ****************************************************************************** }
{ * Z.AAC.M4A                                                                * }
{ * ------------------------------------------------------------------------ * }
{ * Minimal ISO Base Media File Format (M4A / MP4 audio-only) container       * }
{ * support for the standalone AAC-LC library.                               * }
{ *                                                                          * }
{ * The unit does not encode or decode audio. It repackages ADTS frames as  * }
{ * raw AAC access units into a standards-compliant M4A file (ftyp + mdat +  * }
{ * moov with mp4a/esds), and extracts any AAC-LC M4A stream back into an    * }
{ * equivalent ADTS byte stream that the existing decoder consumes.          * }
{ *                                                                          * }
{ * Supported read layout: moov before or after mdat, stco/co64, stsc with   * }
{ * any number of entries (including multi-sample chunks), uniform or       * }
{ * per-sample stsz, esds descriptors with short or long BER lengths, and    * }
{ * nested wave/esds sample entries. Only AAC-LC (object type 2) mono/stereo * }
{ * is accepted, matching the rest of the codec.                             * }
{ ****************************************************************************** }

unit GW.AAC.M4A;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{$R-}{$Q-}

interface

uses
  SysUtils, Classes, Z.Core, GW.AAC.Types;

{ Convert an ADTS AAC-LC byte stream into an M4A file written to aOutput.
  The output stream is truncated and written from position 0. Each ADTS frame
  becomes one raw access unit; chunk offsets in stco/co64 are absolute stream
  offsets measured from position 0. }
function AACM4AWriteFromAdts(const aAdtsData: PByte; aAdtsSize: Integer;
  aOutput: TCore_Stream; out aError: string): Boolean;

{ Parse an M4A memory image and rebuild an equivalent ADTS stream.
  aInfo describes the M4A container: TotalBytes is the M4A byte size and
  MinFrameBytes/MaxFrameBytes are the raw AAC access-unit byte sizes. }
function AACM4AExtractAdts(const aData: PByte; aSize: Integer;
  out aAdts: TBytes; out aInfo: TAACStreamInfo; out aError: string): Boolean;

{ Inspect an M4A memory image without decoding audio. }
function AACM4AProbeData(const aData: PByte; aSize: Integer;
  out aInfo: TAACStreamInfo; out aError: string): Boolean;

implementation

const
  { Four character codes stored as big-endian 32-bit values. }
  FCC_FTYP = $66747970; { 'ftyp' }
  FCC_MOOV = $6D6F6F76; { 'moov' }
  FCC_MDAT = $6D646174; { 'mdat' }
  FCC_TRAK = $7472616B; { 'trak' }
  FCC_MDIA = $6D646961; { 'mdia' }
  FCC_MDHD = $6D646864; { 'mdhd' }
  FCC_HDLR = $68646C72; { 'hdlr' }
  FCC_MINF = $6D696E66; { 'minf' }
  FCC_STBL = $7374626C; { 'stbl' }
  FCC_STSD = $73747364; { 'stsd' }
  FCC_STSZ = $7374737A; { 'stsz' }
  FCC_STSC = $73747363; { 'stsc' }
  FCC_STCO = $7374636F; { 'stco' }
  FCC_CO64 = $636F3634; { 'co64' }
  FCC_MP4A = $6D703461; { 'mp4a' }
  FCC_ESDS = $65736473; { 'esds' }
  FCC_SOUN = $736F756E; { 'soun' }
  FCC_WAVE = $77617665; { 'wave' }

  AAC_M4A_MAX_SAMPLE_BYTES = AAC_MAX_FRAME_BYTES - AAC_ADTS_HEADER_BYTES;

type
  TM4ASampleRef = record
    Offset: Int64;
    Size: Integer;
  end;
  TM4ASampleRefArray = array of TM4ASampleRef;

  { Big-endian builder backed by a TCore_MemoryStream. Box sizes are patched when
    EndBox is called, so nested MP4 boxes are written in natural order. }
  TMP4Out = class
  private
    FS: TCore_MemoryStream;
    FStarts: array of Int64;
    FDepth: Integer;
  public
    constructor Create;
    destructor Destroy; override;
    procedure PutU8(aValue: Byte);
    procedure PutU16(aValue: Word);
    procedure PutU24(aValue: Cardinal);
    procedure PutU32(aValue: Cardinal);
    procedure PutU64(aValue: UInt64);
    procedure PutFourCC(const aText: string);
    procedure PutAnsi(const aText: string);
    procedure PutZeros(aCount: Integer);
    procedure FullBox(aVersion: Byte; aFlags: Cardinal);
    procedure BeginBox(const aType: string);
    procedure EndBox;
    procedure PutMatrix;
    property Stream: TCore_MemoryStream read FS;
  end;

  { Recursive ISO BMFF parser limited to what an AAC-LC M4A file needs. }
  TM4AParser = class
  private
    FData: PByte;
    FSize: Integer;
    FError: string;
    FMdatStarts: array of Int64;
    FMdatEnds: array of Int64;
    FMdatCount: Integer;
    // Per-track state, reset before each trak box.
    FHandlerType: Cardinal;
    FHasHandler: Boolean;
    FHasMdhd: Boolean;
    FTimescale: Cardinal;
    FHasStsd: Boolean;
    FHasStsz: Boolean;
    FHasStsc: Boolean;
    FHasChunkOffsets: Boolean;
    FHasOti: Boolean;
    FHasAsc: Boolean;
    FSampleRateIndex: Integer;
    FSampleRate: Integer;
    FChannels: Integer;
    FAsc: array [0 .. 31] of Byte;
    FAscLen: Integer;
    FSampleSizes: array of Integer;
    FChunkOffsets: array of Int64;
    FStscFirst: array of Integer;
    FStscSamples: array of Integer;
    FSamples: TM4ASampleRefArray;
    FHasTrack: Boolean;
    FOutInfo: TAACStreamInfo;
    FOutSamples: TM4ASampleRefArray;
    procedure ResetTrack;
    function ReadDescLen(var aPos: Int64; aEnd: Int64;
      out aLen: Integer): Boolean;
    function ParseMdia(aStart, aEnd: Int64): Boolean;
    function ParseMinf(aStart, aEnd: Int64): Boolean;
    function ParseStbl(aStart, aEnd: Int64): Boolean;
    function ParseStsd(aStart, aEnd: Int64): Boolean;
    function ParseStsz(aStart, aEnd: Int64): Boolean;
    function ParseStsc(aStart, aEnd: Int64): Boolean;
    function ParseStco(aStart, aEnd: Int64): Boolean;
    function ParseCo64(aStart, aEnd: Int64): Boolean;
    function FindEsdsIn(aStart, aEnd: Int64; aDepth: Integer;
      out aPayloadStart, aPayloadEnd: Int64): Boolean;
    function ParseEsdsDescs(aStart, aEnd: Int64; aDepth: Integer): Boolean;
    function ParseEsds(aStart, aEnd: Int64): Boolean;
    function ParseAsc: Boolean;
    function ParseTrak(aStart, aEnd: Int64; out aAccepted: Boolean): Boolean;
    function IsInsideMdat(aOffset: Int64; aSize: Integer): Boolean;
    function BuildSamples: Boolean;
  public
    constructor Create(aData: PByte; aSize: Integer);
    procedure AddMdat(aPayloadStart, aPayloadEnd: Int64);
    function ParseMoov(aStart, aEnd: Int64): Boolean;
    property Error: string read FError;
    property HasTrack: Boolean read FHasTrack;
    property OutInfo: TAACStreamInfo read FOutInfo;
    property OutSamples: TM4ASampleRefArray read FOutSamples;
  end;

function ReadBE16(aData: PByte; aOffset: Integer): Word; inline;
begin
  Result := (Word(aData[aOffset]) shl 8) or Word(aData[aOffset + 1]);
end;

function ReadBE32(aData: PByte; aOffset: Integer): Cardinal; inline;
begin
  Result := (Cardinal(aData[aOffset]) shl 24) or
    (Cardinal(aData[aOffset + 1]) shl 16) or
    (Cardinal(aData[aOffset + 2]) shl 8) or
    Cardinal(aData[aOffset + 3]);
end;

function ReadBE64(aData: PByte; aOffset: Integer): UInt64; inline;
begin
  Result := (UInt64(ReadBE32(aData, aOffset)) shl 32) or
    UInt64(ReadBE32(aData, aOffset + 4));
end;

function ReadBoxHeader(aData: PByte; aLimit: Integer; aPos: Int64;
  out aType: Cardinal; out aPayloadStart, aBoxEnd: Int64): Boolean;
var
  size32: Cardinal;
  size64: UInt64;
  headerLen: Int64;
  boxSize: Int64;
begin
  Result := False;
  aType := 0;
  aPayloadStart := 0;
  aBoxEnd := 0;
  if (aPos < 0) or (aPos + 8 > aLimit) then
    Exit;
  size32 := ReadBE32(aData, Integer(aPos));
  aType := ReadBE32(aData, Integer(aPos) + 4);
  headerLen := 8;
  if size32 = 1 then
  begin
    if aPos + 16 > aLimit then
      Exit;
    size64 := ReadBE64(aData, Integer(aPos) + 8);
    headerLen := 16;
    if size64 < UInt64(headerLen) then
      Exit;
    if size64 > UInt64(Int64(aLimit) - aPos) then
      Exit;
    boxSize := Int64(size64);
  end
  else if size32 = 0 then
  begin
    boxSize := Int64(aLimit) - aPos;
    if boxSize < headerLen then
      Exit;
  end
  else
  begin
    if size32 < 8 then
      Exit;
    boxSize := Int64(size32);
  end;
  if boxSize < headerLen then
    Exit;
  if boxSize > Int64(aLimit) - aPos then
    Exit;
  aPayloadStart := aPos + headerLen;
  aBoxEnd := aPos + boxSize;
  Result := True;
end;

procedure StreamPutU8(aStream: TCore_Stream; aValue: Byte);
begin
  aStream.WriteBuffer(aValue, 1);
end;

procedure StreamPutU16(aStream: TCore_Stream; aValue: Word);
var
  b: array [0 .. 1] of Byte;
begin
  b[0] := Byte((aValue shr 8) and $FF);
  b[1] := Byte(aValue and $FF);
  aStream.WriteBuffer(b[0], 2);
end;

procedure StreamPutU32(aStream: TCore_Stream; aValue: Cardinal);
var
  b: array [0 .. 3] of Byte;
begin
  b[0] := Byte((aValue shr 24) and $FF);
  b[1] := Byte((aValue shr 16) and $FF);
  b[2] := Byte((aValue shr 8) and $FF);
  b[3] := Byte(aValue and $FF);
  aStream.WriteBuffer(b[0], 4);
end;

procedure StreamPutU64(aStream: TCore_Stream; aValue: UInt64);
begin
  StreamPutU32(aStream, Cardinal(aValue shr 32));
  StreamPutU32(aStream, Cardinal(aValue and $FFFFFFFF));
end;

procedure StreamPutFourCC(aStream: TCore_Stream; const aText: string);
var
  b: array [0 .. 3] of Byte;
  i: Integer;
begin
  for i := 0 to 3 do
  begin
    if i < Length(aText) then
      b[i] := Byte(Ord(aText[i + 1]) and $FF)
    else
      b[i] := 0;
  end;
  aStream.WriteBuffer(b[0], 4);
end;

constructor TMP4Out.Create;
begin
  inherited Create;
  FS := TCore_MemoryStream.Create;
  FDepth := 0;
end;

destructor TMP4Out.Destroy;
begin
  FS.Free;
  inherited Destroy;
end;

procedure TMP4Out.PutU8(aValue: Byte);
begin
  FS.WriteBuffer(aValue, 1);
end;

procedure TMP4Out.PutU16(aValue: Word);
var
  b: array [0 .. 1] of Byte;
begin
  b[0] := Byte((aValue shr 8) and $FF);
  b[1] := Byte(aValue and $FF);
  FS.WriteBuffer(b[0], 2);
end;

procedure TMP4Out.PutU24(aValue: Cardinal);
begin
  PutU8(Byte((aValue shr 16) and $FF));
  PutU8(Byte((aValue shr 8) and $FF));
  PutU8(Byte(aValue and $FF));
end;

procedure TMP4Out.PutU32(aValue: Cardinal);
var
  b: array [0 .. 3] of Byte;
begin
  b[0] := Byte((aValue shr 24) and $FF);
  b[1] := Byte((aValue shr 16) and $FF);
  b[2] := Byte((aValue shr 8) and $FF);
  b[3] := Byte(aValue and $FF);
  FS.WriteBuffer(b[0], 4);
end;

procedure TMP4Out.PutU64(aValue: UInt64);
begin
  PutU32(Cardinal(aValue shr 32));
  PutU32(Cardinal(aValue and $FFFFFFFF));
end;

procedure TMP4Out.PutFourCC(const aText: string);
begin
  PutU8(Byte(Ord(aText[1]) and $FF));
  PutU8(Byte(Ord(aText[2]) and $FF));
  PutU8(Byte(Ord(aText[3]) and $FF));
  PutU8(Byte(Ord(aText[4]) and $FF));
end;

procedure TMP4Out.PutAnsi(const aText: string);
var
  i: Integer;
begin
  for i := 1 to Length(aText) do
    PutU8(Byte(Ord(aText[i]) and $FF));
end;

procedure TMP4Out.PutZeros(aCount: Integer);
var
  zeros: array [0 .. 63] of Byte;
  n: Integer;
begin
  if aCount <= 0 then
    Exit;
  FillChar(zeros[0], SizeOf(zeros), 0);
  while aCount > 0 do
  begin
    if aCount > SizeOf(zeros) then
      n := SizeOf(zeros)
    else
      n := aCount;
    FS.WriteBuffer(zeros[0], n);
    Dec(aCount, n);
  end;
end;

procedure TMP4Out.FullBox(aVersion: Byte; aFlags: Cardinal);
begin
  PutU8(aVersion);
  PutU24(aFlags and $FFFFFF);
end;

procedure TMP4Out.BeginBox(const aType: string);
begin
  if FDepth >= Length(FStarts) then
  begin
    SetLength(FStarts, FDepth + 8);
  end;
  FStarts[FDepth] := FS.Position;
  Inc(FDepth);
  PutU32(0);
  PutFourCC(aType);
end;

procedure TMP4Out.EndBox;
var
  oldPos: Int64;
  startPos: Int64;
  boxSize: Int64;
begin
  if FDepth <= 0 then
    raise Core_Exception.Create('MP4 box nesting underflow');
  Dec(FDepth);
  startPos := FStarts[FDepth];
  oldPos := FS.Position;
  boxSize := oldPos - startPos;
  if (boxSize < 8) or (boxSize > $FFFFFFFF) then
    raise Core_Exception.Create('MP4 box size out of range');
  FS.Position := startPos;
  PutU32(Cardinal(boxSize));
  FS.Position := oldPos;
end;

procedure TMP4Out.PutMatrix;
begin
  PutU32($00010000); PutU32(0); PutU32(0);
  PutU32(0); PutU32($00010000); PutU32(0);
  PutU32(0); PutU32(0); PutU32($40000000);
end;

constructor TM4AParser.Create(aData: PByte; aSize: Integer);
begin
  inherited Create;
  FData := aData;
  FSize := aSize;
  FError := '';
  FMdatCount := 0;
  FHasTrack := False;
  FillChar(FOutInfo, SizeOf(FOutInfo), 0);
end;

procedure TM4AParser.AddMdat(aPayloadStart, aPayloadEnd: Int64);
begin
  if FMdatCount >= Length(FMdatStarts) then
    SetLength(FMdatStarts, FMdatCount + 8);
  if FMdatCount >= Length(FMdatEnds) then
    SetLength(FMdatEnds, FMdatCount + 8);
  FMdatStarts[FMdatCount] := aPayloadStart;
  FMdatEnds[FMdatCount] := aPayloadEnd;
  Inc(FMdatCount);
end;

procedure TM4AParser.ResetTrack;
begin
  FHandlerType := 0;
  FHasHandler := False;
  FHasMdhd := False;
  FTimescale := 0;
  FHasStsd := False;
  FHasStsz := False;
  FHasStsc := False;
  FHasChunkOffsets := False;
  FHasOti := False;
  FHasAsc := False;
  FSampleRateIndex := -1;
  FSampleRate := 0;
  FChannels := 0;
  FAscLen := 0;
  SetLength(FSampleSizes, 0);
  SetLength(FChunkOffsets, 0);
  SetLength(FStscFirst, 0);
  SetLength(FStscSamples, 0);
  SetLength(FSamples, 0);
end;

function TM4AParser.ReadDescLen(var aPos: Int64; aEnd: Int64;
  out aLen: Integer): Boolean;
var
  i, b: Integer;
begin
  Result := False;
  aLen := 0;
  for i := 0 to 3 do
  begin
    if aPos >= aEnd then
      Exit;
    b := FData[Integer(aPos)];
    Inc(aPos);
    aLen := (aLen shl 7) or (b and $7F);
    if (b and $80) = 0 then
    begin
      Result := True;
      Exit;
    end;
  end;
end;

function TM4AParser.FindEsdsIn(aStart, aEnd: Int64; aDepth: Integer;
  out aPayloadStart, aPayloadEnd: Int64): Boolean;
var
  pos: Int64;
  boxType: Cardinal;
  payStart, boxEnd: Int64;
begin
  Result := False;
  aPayloadStart := 0;
  aPayloadEnd := 0;
  if aDepth > 8 then
    Exit;
  pos := aStart;
  while pos < aEnd do
  begin
    if not ReadBoxHeader(FData, FSize, pos, boxType, payStart, boxEnd) then
      Exit;
    if boxEnd > aEnd then
      Exit;
    if boxType = FCC_ESDS then
    begin
      aPayloadStart := payStart;
      aPayloadEnd := boxEnd;
      Result := True;
      Exit;
    end;
    if boxType = FCC_WAVE then
    begin
      if FindEsdsIn(payStart, boxEnd, aDepth + 1, aPayloadStart, aPayloadEnd) then
      begin
        Result := True;
        Exit;
      end;
    end;
    pos := boxEnd;
  end;
end;

function TM4AParser.ParseEsdsDescs(aStart, aEnd: Int64;
  aDepth: Integer): Boolean;
var
  pos, bodyEnd: Int64;
  tag, len: Integer;
  n: Integer;
begin
  Result := False;
  if aDepth > 8 then
  begin
    FError := 'esds descriptor nesting too deep';
    Exit;
  end;
  pos := aStart;
  while pos < aEnd do
  begin
    tag := FData[Integer(pos)];
    Inc(pos);
    if tag = 0 then
      Break;
    if not ReadDescLen(pos, aEnd, len) then
    begin
      FError := 'invalid esds descriptor length';
      Exit;
    end;
    if (len < 0) or (pos + len > aEnd) then
    begin
      FError := 'truncated esds descriptor';
      Exit;
    end;
    bodyEnd := pos + len;
    case tag of
      $03:
        begin
          if len < 3 then
          begin
            FError := 'ES_Descriptor too small';
            Exit;
          end;
          if not ParseEsdsDescs(pos + 3, bodyEnd, aDepth + 1) then
            Exit;
        end;
      $04:
        begin
          if len < 13 then
          begin
            FError := 'DecoderConfigDescriptor too small';
            Exit;
          end;
          if FData[Integer(pos)] <> $40 then
          begin
            FError := Format('unsupported esds objectTypeIndication 0x%.2x',
              [FData[Integer(pos)]]);
            Exit;
          end;
          FHasOti := True;
          if not ParseEsdsDescs(pos + 13, bodyEnd, aDepth + 1) then
            Exit;
        end;
      $05:
        begin
          if len < 2 then
          begin
            FError := 'AudioSpecificConfig too small';
            Exit;
          end;
          FAscLen := len;
          if len > Length(FAsc) then
            n := Length(FAsc)
          else
            n := len;
          CopyPtr(@FData[Integer(pos)], @FAsc[0], n);
          FHasAsc := True;
        end;
      $06:
        ; { SLConfigDescriptor: not needed for decoding }
    else
      ; { Skip unknown descriptors, e.g. future extensions. }
    end;
    pos := bodyEnd;
  end;
  Result := True;
end;

function TM4AParser.ParseEsds(aStart, aEnd: Int64): Boolean;
begin
  Result := False;
  if aEnd - aStart < 4 then
  begin
    FError := 'esds box too small';
    Exit;
  end;
  if not ParseEsdsDescs(aStart + 4, aEnd, 0) then
    Exit;
  if not FHasOti then
  begin
    FError := 'esds missing DecoderConfigDescriptor';
    Exit;
  end;
  if not FHasAsc then
  begin
    FError := 'esds missing AudioSpecificConfig';
    Exit;
  end;
  Result := True;
end;

function TM4AParser.ParseAsc: Boolean;
var
  asc0, asc1, objectType, sfi, ch, frameFlag: Integer;
begin
  Result := False;
  if FAscLen < 2 then
  begin
    FError := 'AudioSpecificConfig shorter than 2 bytes';
    Exit;
  end;
  asc0 := FAsc[0];
  asc1 := FAsc[1];
  objectType := (asc0 shr 3) and $1F;
  sfi := ((asc0 and 7) shl 1) or (asc1 shr 7);
  ch := (asc1 shr 3) and $0F;
  frameFlag := (asc1 shr 2) and 1;
  if objectType <> AAC_OBJECT_LC then
  begin
    FError := Format('unsupported AAC object type %d in M4A', [objectType]);
    Exit;
  end;
  if (sfi < 0) or (sfi > 12) then
  begin
    FError := Format('unsupported AAC sample rate index %d in M4A', [sfi]);
    Exit;
  end;
  if (ch < 1) or (ch > AAC_MAX_CHANNELS) then
  begin
    FError := Format('unsupported AAC channel config %d in M4A', [ch]);
    Exit;
  end;
  if frameFlag <> 0 then
  begin
    FError := '960-sample AAC frames are not supported';
    Exit;
  end;
  FSampleRateIndex := sfi;
  FSampleRate := AAC_SUPPORTED_RATES[sfi];
  FChannels := ch;
  Result := True;
end;

function TM4AParser.ParseStsd(aStart, aEnd: Int64): Boolean;
var
  entryCount, i: Integer;
  pos: Int64;
  boxType: Cardinal;
  payStart, boxEnd, childStart, esdsStart, esdsEnd: Int64;
  version: Word;
begin
  Result := False;
  if aEnd - aStart < 8 then
  begin
    FError := 'stsd box too small';
    Exit;
  end;
  entryCount := Integer(ReadBE32(FData, Integer(aStart) + 4));
  if entryCount <= 0 then
  begin
    FError := 'stsd has no sample entries';
    Exit;
  end;
  pos := aStart + 8;
  i := 0;
  while (i < entryCount) and (pos < aEnd) do
  begin
    if not ReadBoxHeader(FData, FSize, pos, boxType, payStart, boxEnd) then
    begin
      FError := 'invalid stsd sample entry';
      Exit;
    end;
    if boxEnd > aEnd then
    begin
      FError := 'stsd sample entry exceeds stsd box';
      Exit;
    end;
    if boxType = FCC_MP4A then
    begin
      if boxEnd - payStart < 28 then
      begin
        FError := 'mp4a sample entry too small';
        Exit;
      end;
      version := ReadBE16(FData, Integer(payStart) + 8);
      if version = 0 then
        childStart := payStart + 28
      else if version = 1 then
      begin
        if boxEnd - payStart < 44 then
        begin
          FError := 'mp4a version 1 sample entry too small';
          Exit;
        end;
        childStart := payStart + 44;
      end
      else
      begin
        FError := Format('unsupported mp4a sample entry version %d',
          [version]);
        Exit;
      end;
      if not FindEsdsIn(childStart, boxEnd, 0, esdsStart, esdsEnd) then
      begin
        FError := 'mp4a sample entry missing esds box';
        Exit;
      end;
      if not ParseEsds(esdsStart, esdsEnd) then
        Exit;
      FHasStsd := True;
    end;
    pos := boxEnd;
    Inc(i);
  end;
  Result := True;
end;

function TM4AParser.ParseStsz(aStart, aEnd: Int64): Boolean;
var
  sampleSize, sampleCount, i: Integer;
  need: Int64;
begin
  Result := False;
  if aEnd - aStart < 12 then
  begin
    FError := 'stsz box too small';
    Exit;
  end;
  sampleSize := Integer(ReadBE32(FData, Integer(aStart) + 4));
  sampleCount := Integer(ReadBE32(FData, Integer(aStart) + 8));
  if sampleCount <= 0 then
  begin
    FError := 'stsz has no samples';
    Exit;
  end;
  if sampleCount > 50000000 then
  begin
    FError := 'stsz sample count too large';
    Exit;
  end;
  if sampleSize = 0 then
  begin
    need := 12 + Int64(sampleCount) * 4;
    if need > aEnd - aStart then
    begin
      FError := 'stsz per-sample table truncated';
      Exit;
    end;
  end;
  SetLength(FSampleSizes, sampleCount);
  if sampleSize <> 0 then
  begin
    if (sampleSize <= 0) or (sampleSize > AAC_M4A_MAX_SAMPLE_BYTES) then
    begin
      FError := Format('unsupported stsz sample size %d', [sampleSize]);
      Exit;
    end;
    for i := 0 to sampleCount - 1 do
      FSampleSizes[i] := sampleSize;
  end
  else
  begin
    for i := 0 to sampleCount - 1 do
    begin
      sampleSize := Integer(ReadBE32(FData, Integer(aStart) + 12 + i * 4));
      if (sampleSize <= 0) or (sampleSize > AAC_M4A_MAX_SAMPLE_BYTES) then
      begin
        FError := Format('unsupported stsz sample %d size %d',
          [i, sampleSize]);
        Exit;
      end;
      FSampleSizes[i] := sampleSize;
    end;
  end;
  FHasStsz := True;
  Result := True;
end;

function TM4AParser.ParseStsc(aStart, aEnd: Int64): Boolean;
var
  entryCount, i: Integer;
  firstChunk, samplesPerChunk, descIndex: Integer;
  prevFirst: Integer;
  need: Int64;
begin
  Result := False;
  if aEnd - aStart < 8 then
  begin
    FError := 'stsc box too small';
    Exit;
  end;
  entryCount := Integer(ReadBE32(FData, Integer(aStart) + 4));
  if entryCount <= 0 then
  begin
    FError := 'stsc has no entries';
    Exit;
  end;
  need := 8 + Int64(entryCount) * 12;
  if need > aEnd - aStart then
  begin
    FError := 'stsc table truncated';
    Exit;
  end;
  SetLength(FStscFirst, entryCount);
  SetLength(FStscSamples, entryCount);
  prevFirst := 0;
  for i := 0 to entryCount - 1 do
  begin
    firstChunk := Integer(ReadBE32(FData, Integer(aStart) + 8 + i * 12));
    samplesPerChunk := Integer(ReadBE32(FData, Integer(aStart) + 12 + i * 12));
    descIndex := Integer(ReadBE32(FData, Integer(aStart) + 16 + i * 12));
    if (firstChunk < 1) or (firstChunk <= prevFirst) then
    begin
      FError := 'stsc first_chunk values are not ascending';
      Exit;
    end;
    if samplesPerChunk < 1 then
    begin
      FError := 'stsc samples_per_chunk is zero';
      Exit;
    end;
    if descIndex < 1 then
    begin
      FError := 'stsc sample_description_index is zero';
      Exit;
    end;
    FStscFirst[i] := firstChunk;
    FStscSamples[i] := samplesPerChunk;
    prevFirst := firstChunk;
  end;
  FHasStsc := True;
  Result := True;
end;

function TM4AParser.ParseStco(aStart, aEnd: Int64): Boolean;
var
  entryCount, i: Integer;
  need: Int64;
begin
  Result := False;
  if aEnd - aStart < 8 then
  begin
    FError := 'stco box too small';
    Exit;
  end;
  entryCount := Integer(ReadBE32(FData, Integer(aStart) + 4));
  if entryCount <= 0 then
  begin
    FError := 'stco has no chunks';
    Exit;
  end;
  need := 8 + Int64(entryCount) * 4;
  if need > aEnd - aStart then
  begin
    FError := 'stco table truncated';
    Exit;
  end;
  SetLength(FChunkOffsets, entryCount);
  for i := 0 to entryCount - 1 do
    FChunkOffsets[i] := Int64(ReadBE32(FData, Integer(aStart) + 8 + i * 4));
  FHasChunkOffsets := True;
  Result := True;
end;

function TM4AParser.ParseCo64(aStart, aEnd: Int64): Boolean;
var
  entryCount, i: Integer;
  need: Int64;
  v: UInt64;
begin
  Result := False;
  if aEnd - aStart < 8 then
  begin
    FError := 'co64 box too small';
    Exit;
  end;
  entryCount := Integer(ReadBE32(FData, Integer(aStart) + 4));
  if entryCount <= 0 then
  begin
    FError := 'co64 has no chunks';
    Exit;
  end;
  need := 8 + Int64(entryCount) * 8;
  if need > aEnd - aStart then
  begin
    FError := 'co64 table truncated';
    Exit;
  end;
  SetLength(FChunkOffsets, entryCount);
  for i := 0 to entryCount - 1 do
  begin
    v := ReadBE64(FData, Integer(aStart) + 8 + i * 8);
    if v > UInt64(High(Int64)) then
    begin
      FError := 'co64 chunk offset out of range';
      Exit;
    end;
    FChunkOffsets[i] := Int64(v);
  end;
  FHasChunkOffsets := True;
  Result := True;
end;

function TM4AParser.ParseStbl(aStart, aEnd: Int64): Boolean;
var
  pos: Int64;
  boxType: Cardinal;
  payStart, boxEnd: Int64;
begin
  Result := False;
  pos := aStart;
  while pos < aEnd do
  begin
    if not ReadBoxHeader(FData, FSize, pos, boxType, payStart, boxEnd) then
    begin
      FError := 'invalid stbl child box';
      Exit;
    end;
    if boxEnd > aEnd then
    begin
      FError := 'stbl child box exceeds parent';
      Exit;
    end;
    if boxType = FCC_STSD then
    begin
      if not ParseStsd(payStart, boxEnd) then
        Exit;
    end
    else if boxType = FCC_STSZ then
    begin
      if not ParseStsz(payStart, boxEnd) then
        Exit;
    end
    else if boxType = FCC_STSC then
    begin
      if not ParseStsc(payStart, boxEnd) then
        Exit;
    end
    else if boxType = FCC_STCO then
    begin
      if not ParseStco(payStart, boxEnd) then
        Exit;
    end
    else if boxType = FCC_CO64 then
    begin
      if not ParseCo64(payStart, boxEnd) then
        Exit;
    end;
    pos := boxEnd;
  end;
  Result := True;
end;

function TM4AParser.ParseMinf(aStart, aEnd: Int64): Boolean;
var
  pos: Int64;
  boxType: Cardinal;
  payStart, boxEnd: Int64;
begin
  Result := False;
  pos := aStart;
  while pos < aEnd do
  begin
    if not ReadBoxHeader(FData, FSize, pos, boxType, payStart, boxEnd) then
    begin
      FError := 'invalid minf child box';
      Exit;
    end;
    if boxEnd > aEnd then
    begin
      FError := 'minf child box exceeds parent';
      Exit;
    end;
    if boxType = FCC_STBL then
    begin
      if not ParseStbl(payStart, boxEnd) then
        Exit;
    end;
    pos := boxEnd;
  end;
  Result := True;
end;

function TM4AParser.ParseMdia(aStart, aEnd: Int64): Boolean;
var
  pos: Int64;
  boxType: Cardinal;
  payStart, boxEnd: Int64;
  version: Byte;
begin
  Result := False;
  pos := aStart;
  while pos < aEnd do
  begin
    if not ReadBoxHeader(FData, FSize, pos, boxType, payStart, boxEnd) then
    begin
      FError := 'invalid mdia child box';
      Exit;
    end;
    if boxEnd > aEnd then
    begin
      FError := 'mdia child box exceeds parent';
      Exit;
    end;
    if boxType = FCC_MDHD then
    begin
      if boxEnd - payStart < 4 then
      begin
        FError := 'mdhd box too small';
        Exit;
      end;
      version := FData[Integer(payStart)];
      if version = 0 then
      begin
        if boxEnd - payStart < 24 then
        begin
          FError := 'mdhd version 0 box too small';
          Exit;
        end;
        FTimescale := ReadBE32(FData, Integer(payStart) + 12);
      end
      else if version = 1 then
      begin
        if boxEnd - payStart < 36 then
        begin
          FError := 'mdhd version 1 box too small';
          Exit;
        end;
        FTimescale := ReadBE32(FData, Integer(payStart) + 20);
      end
      else
      begin
        FError := Format('unsupported mdhd version %d', [version]);
        Exit;
      end;
      if FTimescale = 0 then
      begin
        FError := 'mdhd timescale is zero';
        Exit;
      end;
      FHasMdhd := True;
    end
    else if boxType = FCC_HDLR then
    begin
      if boxEnd - payStart < 12 then
      begin
        FError := 'hdlr box too small';
        Exit;
      end;
      FHandlerType := ReadBE32(FData, Integer(payStart) + 8);
      FHasHandler := True;
    end
    else if boxType = FCC_MINF then
    begin
      if not ParseMinf(payStart, boxEnd) then
        Exit;
    end;
    pos := boxEnd;
  end;
  Result := True;
end;

function TM4AParser.IsInsideMdat(aOffset: Int64; aSize: Integer): Boolean;
var
  i: Integer;
begin
  Result := False;
  if (aOffset < 0) or (aSize <= 0) then
    Exit;
  if aOffset + aSize > FSize then
    Exit;
  for i := 0 to FMdatCount - 1 do
  begin
    if (aOffset >= FMdatStarts[i]) and (aOffset + aSize <= FMdatEnds[i]) then
    begin
      Result := True;
      Exit;
    end;
  end;
end;

function TM4AParser.BuildSamples: Boolean;
var
  sampleCount, chunkCount, stscCount: Integer;
  sampleIdx, stscIdx, chunk, j, spc, size: Integer;
  localOffset, offset, minSize, maxSize: Int64;
begin
  Result := False;
  sampleCount := Length(FSampleSizes);
  chunkCount := Length(FChunkOffsets);
  stscCount := Length(FStscFirst);
  if (sampleCount <= 0) or (chunkCount <= 0) or (stscCount <= 0) then
  begin
    FError := 'incomplete sample table';
    Exit;
  end;
  if FMdatCount <= 0 then
  begin
    FError := 'M4A has no mdat box';
    Exit;
  end;
  if FStscFirst[0] <> 1 then
  begin
    FError := 'stsc first entry must start at chunk 1';
    Exit;
  end;
  SetLength(FSamples, sampleCount);
  sampleIdx := 0;
  stscIdx := 0;
  minSize := High(Int64);
  maxSize := 0;
  for chunk := 1 to chunkCount do
  begin
    while (stscIdx + 1 < stscCount) and
      (FStscFirst[stscIdx + 1] <= chunk) do
      Inc(stscIdx);
    if FStscFirst[stscIdx] > chunk then
    begin
      FError := 'stsc does not cover chunk';
      Exit;
    end;
    spc := FStscSamples[stscIdx];
    localOffset := 0;
    for j := 0 to spc - 1 do
    begin
      if sampleIdx >= sampleCount then
      begin
        FError := 'stsc references more samples than stsz';
        Exit;
      end;
      size := FSampleSizes[sampleIdx];
      offset := FChunkOffsets[chunk - 1] + localOffset;
      if not IsInsideMdat(offset, size) then
      begin
        FError := Format('AAC sample %d points outside mdat', [sampleIdx]);
        Exit;
      end;
      FSamples[sampleIdx].Offset := offset;
      FSamples[sampleIdx].Size := size;
      Inc(localOffset, size);
      Inc(sampleIdx);
      if size < minSize then
        minSize := size;
      if size > maxSize then
        maxSize := size;
    end;
  end;
  if sampleIdx <> sampleCount then
  begin
    FError := Format('stsc maps %d samples but stsz has %d',
      [sampleIdx, sampleCount]);
    Exit;
  end;
  FillChar(FOutInfo, SizeOf(FOutInfo), 0);
  FOutInfo.SampleRate := FSampleRate;
  FOutInfo.SampleRateIndex := FSampleRateIndex;
  FOutInfo.Channels := FChannels;
  FOutInfo.Profile := AAC_ADTS_PROFILE_LC;
  FOutInfo.ObjectType := AAC_OBJECT_LC;
  FOutInfo.FrameCount := sampleCount;
  FOutInfo.TotalBytes := FSize;
  FOutInfo.MinFrameBytes := Integer(minSize);
  FOutInfo.MaxFrameBytes := Integer(maxSize);
  FOutInfo.HasCRC := False;
  Result := True;
end;

function TM4AParser.ParseTrak(aStart, aEnd: Int64;
  out aAccepted: Boolean): Boolean;
var
  pos: Int64;
  boxType: Cardinal;
  payStart, boxEnd: Int64;
begin
  Result := False;
  aAccepted := False;
  ResetTrack;
  pos := aStart;
  while pos < aEnd do
  begin
    if not ReadBoxHeader(FData, FSize, pos, boxType, payStart, boxEnd) then
    begin
      FError := 'invalid trak child box';
      Exit;
    end;
    if boxEnd > aEnd then
    begin
      FError := 'trak child box exceeds parent';
      Exit;
    end;
    if boxType = FCC_MDIA then
    begin
      if not ParseMdia(payStart, boxEnd) then
        Exit;
    end;
    pos := boxEnd;
  end;
  if (not FHasHandler) or (FHandlerType <> FCC_SOUN) then
  begin
    { Video or metadata tracks are simply skipped. }
    Result := True;
    Exit;
  end;
  if not FHasMdhd then
  begin
    FError := 'audio trak missing mdhd';
    Exit;
  end;
  if not FHasStsd then
  begin
    FError := 'audio trak missing mp4a sample entry';
    Exit;
  end;
  if not FHasStsz then
  begin
    FError := 'audio trak missing stsz';
    Exit;
  end;
  if not FHasStsc then
  begin
    FError := 'audio trak missing stsc';
    Exit;
  end;
  if not FHasChunkOffsets then
  begin
    FError := 'audio trak missing stco/co64';
    Exit;
  end;
  if not ParseAsc then
    Exit;
  if not BuildSamples then
    Exit;
  aAccepted := True;
  Result := True;
end;

function TM4AParser.ParseMoov(aStart, aEnd: Int64): Boolean;
var
  pos: Int64;
  boxType: Cardinal;
  payStart, boxEnd: Int64;
  accepted: Boolean;
begin
  Result := False;
  pos := aStart;
  while pos < aEnd do
  begin
    if not ReadBoxHeader(FData, FSize, pos, boxType, payStart, boxEnd) then
    begin
      FError := 'invalid moov child box';
      Exit;
    end;
    if boxEnd > aEnd then
    begin
      FError := 'moov child box exceeds parent';
      Exit;
    end;
    if boxType = FCC_TRAK then
    begin
      if not ParseTrak(payStart, boxEnd, accepted) then
        Exit;
      if accepted and (not FHasTrack) then
      begin
        FHasTrack := True;
        FOutSamples := FSamples;
      end;
    end;
    pos := boxEnd;
  end;
  Result := True;
end;

function ParseM4AData(aData: PByte; aSize: Integer;
  out aInfo: TAACStreamInfo; out aSamples: TM4ASampleRefArray;
  out aError: string): Boolean;
var
  parser: TM4AParser;
  pos, moovStart, moovEnd: Int64;
  boxType: Cardinal;
  payStart, boxEnd: Int64;
  foundMoov: Boolean;
begin
  Result := False;
  aError := '';
  FillChar(aInfo, SizeOf(aInfo), 0);
  SetLength(aSamples, 0);
  if (aData = nil) or (aSize < 8) then
  begin
    aError := 'empty or too short M4A data';
    Exit;
  end;
  parser := TM4AParser.Create(aData, aSize);
  try
    foundMoov := False;
    moovStart := 0;
    moovEnd := 0;
    pos := 0;
    while pos + 8 <= aSize do
    begin
      if not ReadBoxHeader(aData, aSize, pos, boxType, payStart, boxEnd) then
      begin
        aError := Format('invalid MP4 box at byte %d', [pos]);
        Exit;
      end;
      if boxType = FCC_MOOV then
      begin
        if not foundMoov then
        begin
          foundMoov := True;
          moovStart := payStart;
          moovEnd := boxEnd;
        end;
      end
      else if boxType = FCC_MDAT then
        parser.AddMdat(payStart, boxEnd);
      pos := boxEnd;
    end;
    if not foundMoov then
    begin
      aError := 'moov box not found';
      Exit;
    end;
    if not parser.ParseMoov(moovStart, moovEnd) then
    begin
      aError := parser.Error;
      Exit;
    end;
    if not parser.HasTrack then
    begin
      aError := 'no supported AAC-LC audio track found';
      Exit;
    end;
    aInfo := parser.OutInfo;
    aSamples := parser.OutSamples;
    Result := True;
  finally
    parser.Free;
  end;
end;

procedure BuildMoov(aOut: TMP4Out; aSampleCount: Integer;
  const aOffsets: array of Int64; const aSizes: array of Integer;
  aSampleRate, aChannels, aRateIndex: Integer;
  aMaxBitrate, aAvgBitrate: Cardinal);
var
  totalSamples: Int64;
  useV1: Boolean;
  i: Integer;
  maxOffset: Int64;
  asc0, asc1: Byte;
  srField: Cardinal;
begin
  totalSamples := Int64(aSampleCount) * AAC_FRAME_SAMPLES;
  useV1 := totalSamples > Int64($FFFFFFFF);
  asc0 := Byte((AAC_OBJECT_LC shl 3) or (aRateIndex shr 1));
  asc1 := Byte(((aRateIndex and 1) shl 7) or
    ((aChannels and $0F) shl 3));
  if aSampleRate <= $FFFF then
    srField := Cardinal(aSampleRate) shl 16
  else
    srField := 0; { rates above 64 kHz are signalled authoritatively in ASC }

  aOut.BeginBox('moov');
    { Movie header. Timescale equals the audio sample rate so all durations
      can be kept in PCM samples without rounding. }
    aOut.BeginBox('mvhd');
    if useV1 then
    begin
      aOut.FullBox(1, 0);
      aOut.PutU64(0);
      aOut.PutU64(0);
      aOut.PutU32(Cardinal(aSampleRate));
      aOut.PutU64(UInt64(totalSamples));
    end
    else
    begin
      aOut.FullBox(0, 0);
      aOut.PutU32(0);
      aOut.PutU32(0);
      aOut.PutU32(Cardinal(aSampleRate));
      aOut.PutU32(Cardinal(totalSamples));
    end;
    aOut.PutU32($00010000); { rate 1.0 }
    aOut.PutU16($0100);     { volume 1.0 }
    aOut.PutZeros(10);      { reserved }
    aOut.PutMatrix;
    aOut.PutZeros(24);      { pre_defined[6] }
    aOut.PutU32(2);         { next_track_ID }
    aOut.EndBox;

    aOut.BeginBox('trak');
      aOut.BeginBox('tkhd');
      if useV1 then
      begin
        aOut.FullBox(1, 3); { enabled | in_movie }
        aOut.PutU64(0);
        aOut.PutU64(0);
        aOut.PutU32(1); { track_ID }
        aOut.PutU32(0);
        aOut.PutU64(UInt64(totalSamples));
      end
      else
      begin
        aOut.FullBox(0, 3);
        aOut.PutU32(0);
        aOut.PutU32(0);
        aOut.PutU32(1);
        aOut.PutU32(0);
        aOut.PutU32(Cardinal(totalSamples));
      end;
      aOut.PutZeros(8);       { reserved[2] }
      aOut.PutU16(0);         { layer }
      aOut.PutU16(0);         { alternate_group }
      aOut.PutU16($0100);     { volume 1.0 }
      aOut.PutU16(0);         { reserved }
      aOut.PutMatrix;
      aOut.PutU32(0);         { width }
      aOut.PutU32(0);         { height }
      aOut.EndBox;

      aOut.BeginBox('mdia');
        aOut.BeginBox('mdhd');
        if useV1 then
        begin
          aOut.FullBox(1, 0);
          aOut.PutU64(0);
          aOut.PutU64(0);
          aOut.PutU32(Cardinal(aSampleRate));
          aOut.PutU64(UInt64(totalSamples));
        end
        else
        begin
          aOut.FullBox(0, 0);
          aOut.PutU32(0);
          aOut.PutU32(0);
          aOut.PutU32(Cardinal(aSampleRate));
          aOut.PutU32(Cardinal(totalSamples));
        end;
        aOut.PutU16($55C4);   { language = 'und' }
        aOut.PutU16(0);       { pre_defined }
        aOut.EndBox;

        aOut.BeginBox('hdlr');
        aOut.FullBox(0, 0);
        aOut.PutU32(0);
        aOut.PutFourCC('soun');
        aOut.PutZeros(12);
        aOut.PutAnsi('SoundHandler');
        aOut.PutU8(0);
        aOut.EndBox;

        aOut.BeginBox('minf');
          aOut.BeginBox('smhd');
          aOut.FullBox(0, 0);
          aOut.PutU16(0);     { balance }
          aOut.PutU16(0);     { reserved }
          aOut.EndBox;

          aOut.BeginBox('dinf');
            aOut.BeginBox('dref');
            aOut.FullBox(0, 0);
            aOut.PutU32(1);
            aOut.BeginBox('url ');
            aOut.FullBox(0, 1); { media data is in this file }
            aOut.EndBox;
            aOut.EndBox;
          aOut.EndBox;

          aOut.BeginBox('stbl');
            aOut.BeginBox('stsd');
            aOut.FullBox(0, 0);
            aOut.PutU32(1);
              aOut.BeginBox('mp4a');
              aOut.PutZeros(6);       { reserved }
              aOut.PutU16(1);         { data_reference_index }
              aOut.PutU16(0);         { version }
              aOut.PutU16(0);         { revision }
              aOut.PutU32(0);         { vendor }
              aOut.PutU16(Word(aChannels));
              aOut.PutU16(16);        { sample_size }
              aOut.PutU16(0);         { pre_defined / compression id }
              aOut.PutU16(0);         { packet size }
              aOut.PutU32(srField);
                aOut.BeginBox('esds');
                aOut.FullBox(0, 0);
                { ES_Descriptor }
                aOut.PutU8($03);
                aOut.PutU8($19);      { 3 + 2+17 + 2+1 = 25 }
                aOut.PutU16(1);       { ES_ID }
                aOut.PutU8(0);        { flags }
                { DecoderConfigDescriptor }
                aOut.PutU8($04);
                aOut.PutU8($11);      { 13 + 4 = 17 }
                aOut.PutU8($40);      { objectTypeIndication: MPEG-4 Audio }
                aOut.PutU8($15);      { audio stream type }
                aOut.PutU24(0);       { bufferSizeDB }
                aOut.PutU32(aMaxBitrate);
                aOut.PutU32(aAvgBitrate);
                { DecoderSpecificInfo -> AudioSpecificConfig }
                aOut.PutU8($05);
                aOut.PutU8($02);
                aOut.PutU8(asc0);
                aOut.PutU8(asc1);
                { SLConfigDescriptor }
                aOut.PutU8($06);
                aOut.PutU8($01);
                aOut.PutU8($02);
                aOut.EndBox;
              aOut.EndBox;
            aOut.EndBox;

            aOut.BeginBox('stts');
            aOut.FullBox(0, 0);
            aOut.PutU32(1);
            aOut.PutU32(Cardinal(aSampleCount));
            aOut.PutU32(AAC_FRAME_SAMPLES);
            aOut.EndBox;

            aOut.BeginBox('stsc');
            aOut.FullBox(0, 0);
            aOut.PutU32(1);
            aOut.PutU32(1);       { first_chunk }
            aOut.PutU32(1);       { samples_per_chunk }
            aOut.PutU32(1);       { sample_description_index }
            aOut.EndBox;

            aOut.BeginBox('stsz');
            aOut.FullBox(0, 0);
            aOut.PutU32(0);       { per-sample sizes follow }
            aOut.PutU32(Cardinal(aSampleCount));
            for i := 0 to aSampleCount - 1 do
              aOut.PutU32(Cardinal(aSizes[i]));
            aOut.EndBox;

            maxOffset := 0;
            for i := 0 to aSampleCount - 1 do
              if aOffsets[i] > maxOffset then
                maxOffset := aOffsets[i];
            if maxOffset <= Int64($FFFFFFFF) then
            begin
              aOut.BeginBox('stco');
              aOut.FullBox(0, 0);
              aOut.PutU32(Cardinal(aSampleCount));
              for i := 0 to aSampleCount - 1 do
                aOut.PutU32(Cardinal(aOffsets[i]));
              aOut.EndBox;
            end
            else
            begin
              aOut.BeginBox('co64');
              aOut.FullBox(0, 0);
              aOut.PutU32(Cardinal(aSampleCount));
              for i := 0 to aSampleCount - 1 do
                aOut.PutU64(UInt64(aOffsets[i]));
              aOut.EndBox;
            end;
          aOut.EndBox; { stbl }
        aOut.EndBox; { minf }
      aOut.EndBox; { mdia }
    aOut.EndBox; { trak }
  aOut.EndBox; { moov }
end;

function AACM4AWriteFromAdts(const aAdtsData: PByte; aAdtsSize: Integer;
  aOutput: TCore_Stream; out aError: string): Boolean;
var
  pos, framePos: Integer;
  hdr: TAACAdtsHeader;
  rateIdx, channels, frameCount, i: Integer;
  payloadOffsets: array of Integer;
  payloadSizes: array of Integer;
  totalPayload: Int64;
  maxSample: Int64;
  avgBitrate, maxBitrate: Cardinal;
  dataStart: Int64;
  sampleOffsets: array of Int64;
  written: Int64;
  moov: TMP4Out;
  mdatHeaderLen: Int64;
  payloadStart: Integer;
begin
  Result := False;
  aError := '';
  if aOutput = nil then
  begin
    aError := 'nil output stream';
    Exit;
  end;
  if (aAdtsData = nil) or (aAdtsSize < AAC_ADTS_HEADER_BYTES) then
  begin
    aError := 'empty or too short ADTS stream';
    Exit;
  end;
  rateIdx := -1;
  channels := 0;
  frameCount := 0;
  totalPayload := 0;
  maxSample := 0;
  SetLength(payloadOffsets, 0);
  SetLength(payloadSizes, 0);
  pos := 0;
  while pos < aAdtsSize do
  begin
    if not AACParseAdtsHeader(aAdtsData + pos, aAdtsSize - pos, hdr) then
    begin
      aError := Format('invalid ADTS header at byte %d', [pos]);
      Exit;
    end;
    if pos + hdr.FrameLength > aAdtsSize then
    begin
      aError := Format('truncated ADTS frame at byte %d', [pos]);
      Exit;
    end;
    if rateIdx < 0 then
    begin
      rateIdx := hdr.SampleRateIndex;
      channels := hdr.ChannelConfig;
    end
    else if (hdr.SampleRateIndex <> rateIdx) or
      (hdr.ChannelConfig <> channels) then
    begin
      aError := 'ADTS stream changes format between frames';
      Exit;
    end;
    payloadStart := pos + hdr.HeaderBytes;
    framePos := hdr.FrameLength - hdr.HeaderBytes;
    if (framePos <= 0) or (framePos > AAC_M4A_MAX_SAMPLE_BYTES) then
    begin
      aError := Format('ADTS frame %d payload size %d out of range',
        [frameCount, framePos]);
      Exit;
    end;
    SetLength(payloadOffsets, frameCount + 1);
    SetLength(payloadSizes, frameCount + 1);
    payloadOffsets[frameCount] := payloadStart;
    payloadSizes[frameCount] := framePos;
    Inc(totalPayload, framePos);
    if framePos > maxSample then
      maxSample := framePos;
    Inc(frameCount);
    Inc(pos, hdr.FrameLength);
  end;
  if frameCount <= 0 then
  begin
    aError := 'no ADTS frames to write';
    Exit;
  end;
  if totalPayload > High(Int64) - 64 then
  begin
    aError := 'M4A payload too large';
    Exit;
  end;
  avgBitrate := Cardinal((totalPayload * 8 * Int64(AAC_SUPPORTED_RATES[rateIdx]))
    div (Int64(frameCount) * AAC_FRAME_SAMPLES));
  maxBitrate := Cardinal((maxSample * 8 * Int64(AAC_SUPPORTED_RATES[rateIdx]))
    div AAC_FRAME_SAMPLES);
  if avgBitrate = 0 then
    avgBitrate := 1;
  if maxBitrate < avgBitrate then
    maxBitrate := avgBitrate;

  try
    aOutput.Position := 0;
    aOutput.Size := 0;
    { ftyp: 28 bytes total. }
    StreamPutU32(aOutput, 28);
    StreamPutFourCC(aOutput, 'ftyp');
    StreamPutFourCC(aOutput, 'M4A ');
    StreamPutU32(aOutput, 0);
    StreamPutFourCC(aOutput, 'M4A ');
    StreamPutFourCC(aOutput, 'mp42');
    StreamPutFourCC(aOutput, 'isom');
    { mdat: use 64-bit size field only when the payload needs it. }
    if totalPayload + 8 <= Int64($FFFFFFFF) then
      mdatHeaderLen := 8
    else
      mdatHeaderLen := 16;
    if mdatHeaderLen = 8 then
    begin
      StreamPutU32(aOutput, Cardinal(totalPayload + 8));
      StreamPutFourCC(aOutput, 'mdat');
    end
    else
    begin
      StreamPutU32(aOutput, 1);
      StreamPutFourCC(aOutput, 'mdat');
      StreamPutU64(aOutput, UInt64(totalPayload + 16));
    end;
    dataStart := aOutput.Position;
    SetLength(sampleOffsets, frameCount);
    written := 0;
    for i := 0 to frameCount - 1 do
    begin
      sampleOffsets[i] := dataStart + written;
      aOutput.WriteBuffer(aAdtsData[payloadOffsets[i]], payloadSizes[i]);
      Inc(written, payloadSizes[i]);
    end;
    moov := TMP4Out.Create;
    try
      BuildMoov(moov, frameCount, sampleOffsets, payloadSizes,
        AAC_SUPPORTED_RATES[rateIdx], channels, rateIdx,
        maxBitrate, avgBitrate);
      if moov.Stream.Size > 0 then
        aOutput.WriteBuffer(moov.Stream.Memory^, moov.Stream.Size);
    finally
      moov.Free;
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

function AACM4AProbeData(const aData: PByte; aSize: Integer;
  out aInfo: TAACStreamInfo; out aError: string): Boolean;
var
  samples: TM4ASampleRefArray;
begin
  Result := ParseM4AData(aData, aSize, aInfo, samples, aError);
end;

function AACM4AExtractAdts(const aData: PByte; aSize: Integer;
  out aAdts: TBytes; out aInfo: TAACStreamInfo; out aError: string): Boolean;
var
  samples: TM4ASampleRefArray;
  total: Int64;
  i, pos: Integer;
  hdr: array [0 .. 6] of Byte;
  frameLen: Integer;
begin
  Result := False;
  aError := '';
  SetLength(aAdts, 0);
  FillChar(aInfo, SizeOf(aInfo), 0);
  if not ParseM4AData(aData, aSize, aInfo, samples, aError) then
    Exit;
  total := 0;
  for i := 0 to Length(samples) - 1 do
  begin
    total := total + AAC_ADTS_HEADER_BYTES + samples[i].Size;
    if total > High(Integer) - 8 then
    begin
      aError := 'M4A expanded ADTS stream too large';
      Exit;
    end;
  end;
  SetLength(aAdts, Integer(total));
  pos := 0;
  for i := 0 to Length(samples) - 1 do
  begin
    frameLen := AAC_ADTS_HEADER_BYTES + samples[i].Size;
    AACBuildAdtsHeader(hdr, aInfo.SampleRateIndex, aInfo.Channels, frameLen);
    CopyPtr(@hdr[0], @aAdts[pos], AAC_ADTS_HEADER_BYTES);
    Inc(pos, AAC_ADTS_HEADER_BYTES);
    if samples[i].Size > 0 then
    begin
      CopyPtr(@aData[Integer(samples[i].Offset)], @aAdts[pos], samples[i].Size);
      Inc(pos, samples[i].Size);
    end;
  end;
  Result := True;
end;

end.
