unit GW.FLAC.Types;

{ ****************************************************************************** }
{ * Z.FLAC.Types                                                             * }
{ * ------------------------------------------------------------------------ * }
{ * Shared definitions for the standalone FLAC codec (RFC 9639).             * }
{ *                                                                          * }
{ * The unit owns every table and bit-level convention that both the encoder * }
{ * and the decoder depend on:                                               * }
{ *   - frame header block-size / sample-rate / bit-depth code tables        * }
{ *   - channel assignment rules                                             * }
{ *   - the UTF-8 style coded number used for frame and sample numbers       * }
{ *   - zigzag mapping, arithmetic shift and bit counting helpers            * }
{ *                                                                          * }
{ * Keeping one copy of these rules prevents the classic asymmetry where     * }
{ * encoder and decoder disagree about a frame header by one bit.            * }
{ ****************************************************************************** }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{ Pointer arithmetic on PByte, needed for Delphi which does not index
  pointers implicitly. }
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Z.Core;

const
  { Human readable library tag, also shown by the hello world demo. }
  FLAC_LIBRARY_NAME = 'Z.FLAC (native FLAC encoder + decoder)';
  FLAC_LIBRARY_VERSION = '1.0';

  FLAC_STREAM_MARKER = 'fLaC';
  FLAC_METADATA_HEADER_BYTES = 4;
  FLAC_STREAMINFO_BYTES = 34;

  FLAC_MAX_CHANNELS = 8;
  FLAC_MIN_BITS_PER_SAMPLE = 4;
  FLAC_MAX_BITS_PER_SAMPLE = 32;
  FLAC_MAX_BLOCK_SIZE = 65535;
  FLAC_MAX_FIXED_ORDER = 4;
  FLAC_MAX_LPC_ORDER = 32;
  FLAC_MAX_LPC_PRECISION = 15;
  FLAC_MAX_PARTITION_ORDER = 15;

  { The quotient of a Rice code is stored in unary. A valid 32-bit residual
    never needs more than about 2^33 zeros; the cap protects the decoder from
    corrupted streams that would otherwise spin for hours. }
  FLAC_MAX_UNARY_QUOTIENT = Int64(1) shl 42;

  { Result codes shared by the codec units. Zero means success. }
  FLAC_SUCCESS          = 0;
  FLAC_ERR_ARGS         = -2;
  FLAC_ERR_IO           = -3;
  FLAC_ERR_INVALID_DATA = -4;
  FLAC_ERR_UNSUPPORTED  = -5;
  FLAC_ERR_CRC          = -6;
  FLAC_ERR_MD5          = -7;
  FLAC_ERR_TRUNCATED    = -8;
  FLAC_ERR_MEMORY       = -9;

  { Metadata block types. }
  FLAC_META_STREAMINFO    = 0;
  FLAC_META_PADDING       = 1;
  FLAC_META_APPLICATION   = 2;
  FLAC_META_SEEKTABLE     = 3;
  FLAC_META_VORBIS_COMMENT = 4;
  FLAC_META_CUESHEET      = 5;
  FLAC_META_PICTURE       = 6;
  FLAC_META_INVALID       = 127;

  { Channel assignments. 0..7 mean that many channels minus one, independent.
    8, 9 and 10 are the three stereo decorrelation modes. }
  FLAC_CHANNEL_INDEPENDENT = 0;
  FLAC_CHANNEL_LEFT_SIDE   = 8;
  FLAC_CHANNEL_RIGHT_SIDE  = 9;
  FLAC_CHANNEL_MID_SIDE    = 10;

type
  {$IFNDEF FPC}
  { FPC's System unit provides PInt32, Delphi's does not. }
  PInt32 = PInteger;
  {$ENDIF}

  TFLACMD5Digest = array [0 .. 15] of Byte;

  { Interleaved PCM buffer: signed samples sign-extended into Int32. }
  TFLACInt32Array = array of Int32;
  { Named 64-bit sample buffer; Delphi rejects assigning two distinct
    anonymous dynamic-array types even when their element types match. }
  TFLACInt64Array = array of Int64;

  { Decoded STREAMINFO block. Channels and BitsPerSample are stored as the
    real counts, not the minus-one values carried in the bit stream. }
  TFLACStreamInfo = record
    MinBlockSize: Integer;
    MaxBlockSize: Integer;
    MinFrameSize: Integer;
    MaxFrameSize: Integer;
    SampleRate: Integer;
    Channels: Integer;
    BitsPerSample: Integer;
    TotalSamples: Int64;
    MD5: TFLACMD5Digest;
  end;

  { One parsed metadata block header, for diagnostics and probing. }
  TFLACMetadataBlock = record
    BlockType: Integer;
    Length: Integer;
    IsLast: Boolean;
    BodyOffset: Int64;
  end;

{ ---------------------------------------------------------------------------
  Frame header code tables
  --------------------------------------------------------------------------- }

{ Fixed block size carried by a 4-bit code. Returns 0 for codes 6 and 7
  (explicit size follows in the header) and -1 for the reserved code 0. }
function FLACBlockSizeFromCode(aCode: Integer): Integer;

{ Smallest code that carries aBlockSize, or 6/7 when an explicit size is
  needed (6 stores size-1 in 8 bits, 7 in 16 bits). }
function FLACBlockSizeCodeFor(aBlockSize: Integer): Integer;

{ Sample rate carried by a 4-bit code. Code 0 returns the STREAMINFO rate;
  codes 12..14 return 0 because the rate follows in the header as extra
  bytes; code 15 (invalid) returns -1. }
function FLACSampleRateFromCode(aCode, aStreamRate: Integer): Integer;

{ Best code for aSampleRate: 1..11 when the table has it, otherwise 12/13/14
  for kHz / Hz / tens-of-Hz explicit forms, or 0 (take from STREAMINFO). }
function FLACSampleRateCodeFor(aSampleRate: Integer): Integer;

{ Bits per sample for a 3-bit code. Code 0 returns aStreamBits; reserved
  codes 3 and 7 return 0. }
function FLACBitsPerSampleFromCode(aCode, aStreamBits: Integer): Integer;

{ Best 3-bit code: 8/12/16/20/24 map to 1/2/4/5/6, anything else uses code 0
  (take from STREAMINFO), which is how 32-bit streams are signalled. }
function FLACBitsPerSampleCodeFor(aBitsPerSample: Integer): Integer;

{ Channel count implied by a 4-bit assignment; 0 for reserved values. }
function FLACChannelCountFromAssignment(aAssignment: Integer): Integer;

{ ---------------------------------------------------------------------------
  Bit-level numeric helpers
  --------------------------------------------------------------------------- }

{ Arithmetic right shift with sign extension (floor division by 2^n). Pascal
  shr is logical for signed types in Delphi, so the codec never uses it on
  negative values without going through this function. }
function FLACArithmeticShiftRight(aValue: Int64; aShift: Integer): Int64;

{ Zigzag mapping between signed residuals and unsigned Rice symbols:
  -1 -> 1, +1 -> 2, -2 -> 3, +2 -> 4 ... }
function FLACZigZagEncode(aValue: Int64): UInt64;
function FLACZigZagDecode(aValue: UInt64): Int64;

{ Number of leading zero bits of a 64-bit value (64 when the value is 0). }
function FLACCountLeadingZeros64(aValue: UInt64): Integer;

{ Number of trailing zero bits (64 when the value is 0). }
function FLACCountTrailingZeros64(aValue: UInt64): Integer;

{ Position of the highest set bit plus one (0 for the value 0). }
function FLACBitLength64(aValue: UInt64): Integer;

{ Minimal number of bits of a signed two's-complement value, as used for the
  raw (escape) residual mode: FLACBitLength64(FLACZigZagEncode(v)). }
function FLACSignedBitsNeeded(aValue: Int64): Integer;

{ ---------------------------------------------------------------------------
  Coded numbers (extended UTF-8, up to 36 bits)
  --------------------------------------------------------------------------- }

{ Encodes aValue into aBuf (at most 7 bytes) and returns the byte count.
  aValue must be below 2^36. }
function FLACEncodeUtf8UInt(aValue: UInt64; aBuf: PByte): Integer;

{ Decodes a coded number from aBuf. Returns False for invalid leading bytes,
  bad continuation bytes, overlong forms or truncation. }
function FLACDecodeUtf8UInt(aBuf: PByte; aAvail: Integer; out aValue: UInt64;
  out aConsumed: Integer): Boolean;

{ ---------------------------------------------------------------------------
  Diagnostics helpers
  --------------------------------------------------------------------------- }

function FLACChannelAssignmentText(aAssignment: Integer): string;
function FLACMetadataTypeText(aType: Integer): string;
function FLACStreamInfoSummary(const aInfo: TFLACStreamInfo): string;
function FLACMD5Hex(const aDigest: TFLACMD5Digest): string;
function FLACMD5IsZero(const aDigest: TFLACMD5Digest): Boolean;
function FLACMD5Equal(const aLeft, aRight: TFLACMD5Digest): Boolean;

implementation

const
  { Sample rates carried directly by header codes 1..11. }
  SAMPLE_RATE_TABLE: array [1 .. 11] of Integer = (
    88200, 176400, 192000, 8000, 16000, 22050, 24000, 32000, 44100, 48000, 96000
  );

function FLACBlockSizeFromCode(aCode: Integer): Integer;
begin
  case aCode of
    0: Result := -1;
    1: Result := 192;
    2: Result := 576;
    3: Result := 1152;
    4: Result := 2304;
    5: Result := 4608;
    6, 7: Result := 0;
    8: Result := 256;
    9: Result := 512;
    10: Result := 1024;
    11: Result := 2048;
    12: Result := 4096;
    13: Result := 8192;
    14: Result := 16384;
    15: Result := 32768;
  else
    Result := -1;
  end;
end;

function FLACBlockSizeCodeFor(aBlockSize: Integer): Integer;
begin
  case aBlockSize of
    192: Result := 1;
    576: Result := 2;
    1152: Result := 3;
    2304: Result := 4;
    4608: Result := 5;
    256: Result := 8;
    512: Result := 9;
    1024: Result := 10;
    2048: Result := 11;
    4096: Result := 12;
    8192: Result := 13;
    16384: Result := 14;
    32768: Result := 15;
  else
    if (aBlockSize >= 1) and (aBlockSize <= 256) then
      Result := 6
    else if (aBlockSize >= 1) and (aBlockSize <= 65536) then
      Result := 7
    else
      Result := -1;
  end;
end;

function FLACSampleRateFromCode(aCode, aStreamRate: Integer): Integer;
begin
  case aCode of
    0: Result := aStreamRate;
    1 .. 11: Result := SAMPLE_RATE_TABLE[aCode];
    12, 13, 14: Result := 0; { explicit value follows in the header }
  else
    Result := -1;
  end;
end;

function FLACSampleRateCodeFor(aSampleRate: Integer): Integer;
var
  i: Integer;
begin
  for i := 1 to 11 do
    if SAMPLE_RATE_TABLE[i] = aSampleRate then
      Exit(i);
  if aSampleRate <= 0 then
    Exit(0);
  if (aSampleRate mod 1000 = 0) and (aSampleRate div 1000 <= 255) then
    Result := 12
  else if aSampleRate <= 65535 then
    Result := 13
  else if (aSampleRate mod 10 = 0) and (aSampleRate div 10 <= 65535) then
    Result := 14
  else
    Result := 0;
end;

function FLACBitsPerSampleFromCode(aCode, aStreamBits: Integer): Integer;
begin
  case aCode of
    0: Result := aStreamBits;
    1: Result := 8;
    2: Result := 12;
    4: Result := 16;
    5: Result := 20;
    6: Result := 24;
    7: Result := 32; { RFC 9639: code 7 signals 32 bit samples }
  else
    Result := 0; { code 3 is reserved }
  end;
end;

function FLACBitsPerSampleCodeFor(aBitsPerSample: Integer): Integer;
begin
  case aBitsPerSample of
    8: Result := 1;
    12: Result := 2;
    16: Result := 4;
    20: Result := 5;
    24: Result := 6;
    32: Result := 7;
  else
    Result := 0;
  end;
end;

function FLACChannelCountFromAssignment(aAssignment: Integer): Integer;
begin
  if (aAssignment >= 0) and (aAssignment <= 7) then
    Result := aAssignment + 1
  else if (aAssignment >= 8) and (aAssignment <= 10) then
    Result := 2
  else
    Result := 0;
end;

function FLACArithmeticShiftRight(aValue: Int64; aShift: Integer): Int64;
begin
  if aShift <= 0 then
    Exit(aValue);
  if aShift >= 63 then
  begin
    if aValue < 0 then
      Result := -1
    else
      Result := 0;
    Exit;
  end;
  if aValue >= 0 then
    Result := aValue shr aShift
  else
    { not v is non-negative; shifting it logically and inverting back gives
      the sign-extending shift without relying on compiler behaviour. }
    Result := not ((not aValue) shr aShift);
end;

function FLACZigZagEncode(aValue: Int64): UInt64;
begin
  if aValue < 0 then
    { -(aValue + 1) avoids overflow at Low(Int64). }
    Result := (UInt64(-(aValue + 1)) shl 1) or UInt64(1)
  else
    Result := UInt64(aValue) shl 1;
end;

function FLACZigZagDecode(aValue: UInt64): Int64;
begin
  if (aValue and 1) <> 0 then
    Result := -Int64((aValue shr 1) + 1)
  else
    Result := Int64(aValue shr 1);
end;

function FLACCountLeadingZeros64(aValue: UInt64): Integer;
var
  v: UInt64;
  n: Integer;
begin
  if aValue = 0 then
    Exit(64);
  v := aValue;
  n := 0;
  if (v shr 32) = 0 then begin Inc(n, 32); v := v shl 32; end;
  if (v shr 48) = 0 then begin Inc(n, 16); v := v shl 16; end;
  if (v shr 56) = 0 then begin Inc(n, 8); v := v shl 8; end;
  if (v shr 60) = 0 then begin Inc(n, 4); v := v shl 4; end;
  if (v shr 62) = 0 then begin Inc(n, 2); v := v shl 2; end;
  if (v shr 63) = 0 then Inc(n);
  Result := n;
end;

function FLACCountTrailingZeros64(aValue: UInt64): Integer;
var
  v: UInt64;
  n: Integer;
begin
  if aValue = 0 then
    Exit(64);
  v := aValue;
  n := 0;
  if (v and $FFFFFFFF) = 0 then begin Inc(n, 32); v := v shr 32; end;
  if (v and $FFFF) = 0 then begin Inc(n, 16); v := v shr 16; end;
  if (v and $FF) = 0 then begin Inc(n, 8); v := v shr 8; end;
  if (v and $F) = 0 then begin Inc(n, 4); v := v shr 4; end;
  if (v and 3) = 0 then begin Inc(n, 2); v := v shr 2; end;
  if (v and 1) = 0 then Inc(n);
  Result := n;
end;

function FLACBitLength64(aValue: UInt64): Integer;
begin
  if aValue = 0 then
    Result := 0
  else
    Result := 64 - FLACCountLeadingZeros64(aValue);
end;

function FLACSignedBitsNeeded(aValue: Int64): Integer;
begin
  { A signed value fits in e two's-complement bits exactly when its zigzag
    symbol is below 2^e. }
  Result := FLACBitLength64(FLACZigZagEncode(aValue));
end;

function FLACEncodeUtf8UInt(aValue: UInt64; aBuf: PByte): Integer;
begin
  if aValue < $80 then
  begin
    aBuf[0] := Byte(aValue);
    Result := 1;
  end
  else if aValue < $800 then
  begin
    aBuf[0] := Byte($C0 or (aValue shr 6));
    aBuf[1] := Byte($80 or (aValue and $3F));
    Result := 2;
  end
  else if aValue < $10000 then
  begin
    aBuf[0] := Byte($E0 or (aValue shr 12));
    aBuf[1] := Byte($80 or ((aValue shr 6) and $3F));
    aBuf[2] := Byte($80 or (aValue and $3F));
    Result := 3;
  end
  else if aValue < $200000 then
  begin
    aBuf[0] := Byte($F0 or (aValue shr 18));
    aBuf[1] := Byte($80 or ((aValue shr 12) and $3F));
    aBuf[2] := Byte($80 or ((aValue shr 6) and $3F));
    aBuf[3] := Byte($80 or (aValue and $3F));
    Result := 4;
  end
  else if aValue < $4000000 then
  begin
    aBuf[0] := Byte($F8 or (aValue shr 24));
    aBuf[1] := Byte($80 or ((aValue shr 18) and $3F));
    aBuf[2] := Byte($80 or ((aValue shr 12) and $3F));
    aBuf[3] := Byte($80 or ((aValue shr 6) and $3F));
    aBuf[4] := Byte($80 or (aValue and $3F));
    Result := 5;
  end
  else if aValue < $80000000 then
  begin
    aBuf[0] := Byte($FC or (aValue shr 30));
    aBuf[1] := Byte($80 or ((aValue shr 24) and $3F));
    aBuf[2] := Byte($80 or ((aValue shr 18) and $3F));
    aBuf[3] := Byte($80 or ((aValue shr 12) and $3F));
    aBuf[4] := Byte($80 or ((aValue shr 6) and $3F));
    aBuf[5] := Byte($80 or (aValue and $3F));
    Result := 6;
  end
  else if aValue < $1000000000 then
  begin
    aBuf[0] := $FE;
    aBuf[1] := Byte($80 or ((aValue shr 30) and $3F));
    aBuf[2] := Byte($80 or ((aValue shr 24) and $3F));
    aBuf[3] := Byte($80 or ((aValue shr 18) and $3F));
    aBuf[4] := Byte($80 or ((aValue shr 12) and $3F));
    aBuf[5] := Byte($80 or ((aValue shr 6) and $3F));
    aBuf[6] := Byte($80 or (aValue and $3F));
    Result := 7;
  end
  else
    Result := 0;
end;

function FLACDecodeUtf8UInt(aBuf: PByte; aAvail: Integer; out aValue: UInt64;
  out aConsumed: Integer): Boolean;
var
  b, cont: Byte;
  n, i: Integer;
  v: UInt64;
begin
  Result := False;
  aValue := 0;
  aConsumed := 0;
  if (aBuf = nil) or (aAvail < 1) then
    Exit;
  b := aBuf[0];
  if (b and $80) = 0 then
  begin
    aValue := b;
    aConsumed := 1;
    Exit(True);
  end
  else if (b and $E0) = $C0 then begin n := 2; v := b and $1F; end
  else if (b and $F0) = $E0 then begin n := 3; v := b and $0F; end
  else if (b and $F8) = $F0 then begin n := 4; v := b and $07; end
  else if (b and $FC) = $F8 then begin n := 5; v := b and $03; end
  else if (b and $FE) = $FC then begin n := 6; v := b and $01; end
  else if b = $FE then begin n := 7; v := 0; end
  else
    Exit; { 10xxxxxx as a lead byte, or 0xFF }

  if aAvail < n then
    Exit;
  for i := 1 to n - 1 do
  begin
    cont := aBuf[i];
    if (cont and $C0) <> $80 then
      Exit;
    v := (v shl 6) or (cont and $3F);
  end;

  { Reject overlong encodings; valid encoders always write the shortest form. }
  case n of
    2: if v < $80 then Exit;
    3: if v < $800 then Exit;
    4: if v < $10000 then Exit;
    5: if v < $200000 then Exit;
    6: if v < $4000000 then Exit;
    7: if v < $80000000 then Exit;
  end;

  aValue := v;
  aConsumed := n;
  Result := True;
end;

function FLACChannelAssignmentText(aAssignment: Integer): string;
begin
  case aAssignment of
    FLAC_CHANNEL_LEFT_SIDE: Result := 'left/side';
    FLAC_CHANNEL_RIGHT_SIDE: Result := 'right/side';
    FLAC_CHANNEL_MID_SIDE: Result := 'mid/side';
  else
    if (aAssignment >= 0) and (aAssignment <= 7) then
      Result := Format('independent %d ch', [aAssignment + 1])
    else
      Result := Format('reserved (%d)', [aAssignment]);
  end;
end;

function FLACMetadataTypeText(aType: Integer): string;
begin
  case aType of
    FLAC_META_STREAMINFO: Result := 'STREAMINFO';
    FLAC_META_PADDING: Result := 'PADDING';
    FLAC_META_APPLICATION: Result := 'APPLICATION';
    FLAC_META_SEEKTABLE: Result := 'SEEKTABLE';
    FLAC_META_VORBIS_COMMENT: Result := 'VORBIS_COMMENT';
    FLAC_META_CUESHEET: Result := 'CUESHEET';
    FLAC_META_PICTURE: Result := 'PICTURE';
  else
    Result := Format('type %d', [aType]);
  end;
end;

function FLACStreamInfoSummary(const aInfo: TFLACStreamInfo): string;
begin
  Result := Format('%d Hz, %d ch, %d bit, %s frames, block %d..%d, md5 %s',
    [aInfo.SampleRate, aInfo.Channels, aInfo.BitsPerSample,
     IntToStr(aInfo.TotalSamples), aInfo.MinBlockSize, aInfo.MaxBlockSize,
     FLACMD5Hex(aInfo.MD5)]);
end;

function FLACMD5Hex(const aDigest: TFLACMD5Digest): string;
const
  HEX: array [0 .. 15] of Char = '0123456789abcdef';
var
  i: Integer;
begin
  SetLength(Result, 32);
  for i := 0 to 15 do
  begin
    Result[i * 2 + 1] := HEX[aDigest[i] shr 4];
    Result[i * 2 + 2] := HEX[aDigest[i] and $0F];
  end;
end;

function FLACMD5IsZero(const aDigest: TFLACMD5Digest): Boolean;
var
  i: Integer;
begin
  for i := 0 to 15 do
    if aDigest[i] <> 0 then
      Exit(False);
  Result := True;
end;

function FLACMD5Equal(const aLeft, aRight: TFLACMD5Digest): Boolean;
var
  i: Integer;
begin
  for i := 0 to 15 do
    if aLeft[i] <> aRight[i] then
      Exit(False);
  Result := True;
end;

end.
