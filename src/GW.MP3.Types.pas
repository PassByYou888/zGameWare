{ ****************************************************************************** }
{ * Z.MP3.Types                                                              * }
{ * ------------------------------------------------------------------------ * }
{ * Shared definitions for the standalone MPEG audio (MP3) codec.            * }
{ *                                                                          * }
{ * The unit owns the stream layout knowledge that both the decoder and the  * }
{ * encoder need:                                                            * }
{ *   - frame header parsing for Layer I/II/III of MPEG-1/2/2.5              * }
{ *   - bitrate, sample-rate and frame-size tables (ISO/IEC 11172-3,         * }
{ *     13818-3)                                                             * }
{ *   - ID3v2 tag skipping and first-frame scanning                          * }
{ *                                                                          * }
{ * Having a single copy of the tables prevents the classic asymmetry where  * }
{ * the encoder and decoder disagree about a frame size by one byte.         * }
{ ****************************************************************************** }

unit GW.MP3.Types;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{ Range and overflow checks: the DSP code narrows deliberately and is
  bit exact with them off, which is the FPC default. Delphi defaults to on. }
{$R-}{$Q-}  { Delphi does not index pointers implicitly. }

interface

uses
  SysUtils, Classes, Z.Core;

const
  { Largest Layer III frame produced by the standard bitrate table:
    144 * 320000 / 32000 = 1440 bytes. Free format frames may be larger, so
    the streaming code always checks the value before using a fixed buffer. }
  MP3_MAX_FRAME_BYTES       = 2880;
  MP3_MAX_SAMPLES_PER_FRAME = 1152;
  MP3_MAX_CHANNELS          = 2;
  MP3_HEADER_BYTES          = 4;
  MP3_MAX_BITRATE_KBPS      = 448;

type
  { Result code convention shared by the codec units. Zero means success, the
    negative values mirror the miniaudio codes the decoder was ported from so
    that host code can keep its existing checks. }
  TMP3Result = Integer;

const
  MP3_SUCCESS          = 0;
  MP3_ERR_ARGS         = -2;
  MP3_ERR_INVALID_FILE = -3;
  MP3_ERR_IO           = -4;
  MP3_ERR_FORMAT       = -5;
  MP3_AT_END           = -17;

type
  TMP3Version     = (mpv25, mpvReserved, mpv2, mpv1);
  TMP3Layer       = (mplReserved, mpl3, mpl2, mpl1);
  TMP3ChannelMode = (mpcStereo, mpcJointStereo, mpcDualChannel, mpcMono);

  { Decoded view of the 32 bit frame header. All derived fields are filled in
    by MP3ParseHeader, callers never have to recompute them. }
  TMP3FrameHeader = record
    Raw: LongWord;
    Version: TMP3Version;
    Layer: TMP3Layer;
    HasCRC: Boolean;
    BitrateIndex: Integer;
    SampleRateIndex: Integer;
    Padding: Boolean;
    PrivateBit: Boolean;
    Mode: TMP3ChannelMode;
    ModeExtension: Integer;
    Copyrighted: Boolean;
    IsOriginal: Boolean;
    Emphasis: Integer;
    BitrateKbps: Integer;
    SampleRate: Integer;
    Channels: Integer;
    SamplesPerFrame: Integer;
  end;

{ Parses four header bytes. Returns False for sync loss, reserved version /
  layer, bad bitrate index or bad sample-rate index. }
function MP3ParseHeader(aData: PByte; aAvail: Integer; out aHeader: TMP3FrameHeader): Boolean;

{ Frame size in bytes including header, padding and CRC. Returns 0 for free
  format frames (bitrate index 0), whose size must be discovered by scanning. }
function MP3HeaderFrameBytes(const aHeader: TMP3FrameHeader): Integer;

{ Side information size for Layer III; 0 for Layer I/II. }
function MP3HeaderSideInfoBytes(const aHeader: TMP3FrameHeader): Integer;

function MP3HeaderIsLayer3(const aHeader: TMP3FrameHeader): Boolean;

{ Returns the offset of the first byte after an ID3v2 tag (0 when absent or
  malformed). Handles the footer flag. }
function MP3SkipID3v2(aData: PByte; aSize: Integer): Integer;

{ Scans for the first plausible frame: a valid header whose successor frame
  (when the buffer is large enough) agrees on version, layer and sample rate. }
function MP3ScanFirstFrame(aData: PByte; aSize: Integer; out aOffset: Integer): Boolean;

{ Diagnostics helpers used by the command line tools. }
function MP3VersionText(aVersion: TMP3Version): string;
function MP3LayerText(aLayer: TMP3Layer): string;
function MP3ModeText(aMode: TMP3ChannelMode): string;

implementation

const
  { ISO bitrate tables in kbps. Index 0 is free format, 15 is invalid. }
  BITRATE_V1: array [TMP3Layer, 0 .. 15] of Word = (
    (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),            { reserved }
    (0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0), { Layer III }
    (0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384, 0), { Layer II }
    (0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448, 0) { Layer I }
  );

  BITRATE_LSF: array [TMP3Layer, 0 .. 15] of Word = (
    (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0),
    (0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0),
    (0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0),
    (0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256, 0)
  );

  { Base sample rates for MPEG-1; MPEG-2 halves them, MPEG-2.5 quarters them. }
  SAMPLE_RATES: array [0 .. 2] of Integer = (44100, 48000, 32000);

function MP3ParseHeader(aData: PByte; aAvail: Integer; out aHeader: TMP3FrameHeader): Boolean;
var
  h: LongWord;
  verBits, layerBits, modeBits: Integer;
begin
  FillChar(aHeader, SizeOf(aHeader), 0);
  aHeader.Version := mpvReserved;
  aHeader.Layer := mplReserved;
  Result := False;
  if (aData = nil) or (aAvail < MP3_HEADER_BYTES) then
    Exit;
  h := (LongWord(aData[0]) shl 24) or (LongWord(aData[1]) shl 16) or
       (LongWord(aData[2]) shl 8) or LongWord(aData[3]);

  { Sync word: 11 bits set. }
  if (h shr 21) <> $7FF then
    Exit;

  verBits := (h shr 19) and 3;
  layerBits := (h shr 17) and 3;
  if (verBits = 1) or (layerBits = 0) then
    Exit;

  aHeader.Raw := h;
  aHeader.Version := TMP3Version(verBits);
  aHeader.Layer := TMP3Layer(layerBits);
  aHeader.HasCRC := ((h shr 16) and 1) = 0;
  aHeader.BitrateIndex := (h shr 12) and $F;
  aHeader.SampleRateIndex := (h shr 10) and 3;
  aHeader.Padding := ((h shr 9) and 1) <> 0;
  aHeader.PrivateBit := ((h shr 8) and 1) <> 0;
  modeBits := (h shr 6) and 3;
  aHeader.Mode := TMP3ChannelMode(modeBits);
  aHeader.ModeExtension := (h shr 4) and 3;
  aHeader.Copyrighted := ((h shr 3) and 1) <> 0;
  aHeader.IsOriginal := ((h shr 2) and 1) <> 0;
  aHeader.Emphasis := h and 3;

  { Index 15 means "bad", and index 3 of the sample rate means "reserved". }
  if (aHeader.BitrateIndex = 15) or (aHeader.SampleRateIndex = 3) then
  begin
    aHeader.Layer := mplReserved;
    Exit;
  end;

  if aHeader.Version = mpv1 then
    aHeader.BitrateKbps := BITRATE_V1[aHeader.Layer, aHeader.BitrateIndex]
  else
    aHeader.BitrateKbps := BITRATE_LSF[aHeader.Layer, aHeader.BitrateIndex];

  aHeader.SampleRate := SAMPLE_RATES[aHeader.SampleRateIndex];
  case aHeader.Version of
    mpv2: aHeader.SampleRate := aHeader.SampleRate shr 1;
    mpv25: aHeader.SampleRate := aHeader.SampleRate shr 2;
  end;

  if aHeader.Mode = mpcMono then
    aHeader.Channels := 1
  else
    aHeader.Channels := 2;

  case aHeader.Layer of
    mpl1: aHeader.SamplesPerFrame := 384;
    mpl2: aHeader.SamplesPerFrame := 1152;
  else
    if aHeader.Version = mpv1 then
      aHeader.SamplesPerFrame := 1152
    else
      aHeader.SamplesPerFrame := 576;
  end;

  Result := (aHeader.BitrateKbps > 0) and (aHeader.SampleRate > 0);
end;

function MP3HeaderFrameBytes(const aHeader: TMP3FrameHeader): Integer;
begin
  { Layer I frames are built from 4 byte slots; Layer II/III use the classic
    144 * bitrate / sample-rate formula, which for MPEG-2 Layer III becomes
    72 * bitrate / sample-rate because SamplesPerFrame is 576. }
  if (aHeader.BitrateKbps <= 0) or (aHeader.SampleRate <= 0) then
    Exit(0);
  Result := (aHeader.SamplesPerFrame * aHeader.BitrateKbps * 125) div aHeader.SampleRate;
  if aHeader.Layer = mpl1 then
  begin
    Result := Result and not 3;
    if aHeader.Padding then
      Inc(Result, 4);
  end
  else if aHeader.Padding then
    Inc(Result, 1);
end;

function MP3HeaderSideInfoBytes(const aHeader: TMP3FrameHeader): Integer;
begin
  if aHeader.Layer <> mpl3 then
    Exit(0);
  if aHeader.Version = mpv1 then
  begin
    if aHeader.Channels = 1 then
      Result := 17
    else
      Result := 32;
  end
  else
  begin
    if aHeader.Channels = 1 then
      Result := 9
    else
      Result := 17;
  end;
end;

function MP3HeaderIsLayer3(const aHeader: TMP3FrameHeader): Boolean;
begin
  Result := aHeader.Layer = mpl3;
end;

function MP3SkipID3v2(aData: PByte; aSize: Integer): Integer;
var
  tagSize: Integer;
begin
  Result := 0;
  if (aData = nil) or (aSize < 10) then
    Exit;
  if (aData[0] <> Ord('I')) or (aData[1] <> Ord('D')) or (aData[2] <> Ord('3')) then
    Exit;
  { ID3v2.2 uses 3 flag bytes at 3..5, size is synchsafe at 6..9. }
  tagSize := (Integer(aData[6] and $7F) shl 21) or (Integer(aData[7] and $7F) shl 14) or
             (Integer(aData[8] and $7F) shl 7) or Integer(aData[9] and $7F);
  Inc(tagSize, 10);
  if (aData[5] and $10) <> 0 then
    Inc(tagSize, 10); { footer present }
  if tagSize > aSize then
    Result := 0
  else
    Result := tagSize;
end;

function MP3ScanFirstFrame(aData: PByte; aSize: Integer; out aOffset: Integer): Boolean;
var
  i, frameBytes: Integer;
  hdr, next: TMP3FrameHeader;
begin
  aOffset := -1;
  Result := False;
  if (aData = nil) or (aSize < MP3_HEADER_BYTES) then
    Exit;
  i := MP3SkipID3v2(aData, aSize);
  while i + MP3_HEADER_BYTES <= aSize do
  begin
    if MP3ParseHeader(aData + i, aSize - i, hdr) then
    begin
      frameBytes := MP3HeaderFrameBytes(hdr);
      if frameBytes > 0 then
      begin
        if i + frameBytes + MP3_HEADER_BYTES <= aSize then
        begin
          { Validate against the successor frame: same version, layer and
            sample rate. Bitrate may change from frame to frame (VBR). }
          if MP3ParseHeader(aData + i + frameBytes, aSize - i - frameBytes, next) and
             (next.Version = hdr.Version) and (next.Layer = hdr.Layer) and
             (next.SampleRate = hdr.SampleRate) then
          begin
            aOffset := i;
            Exit(True);
          end;
        end
        else
        begin
          { Tail of the file: a single header is all we can check. }
          aOffset := i;
          Exit(True);
        end;
      end;
    end;
    Inc(i);
  end;
end;

function MP3VersionText(aVersion: TMP3Version): string;
begin
  case aVersion of
    mpv1: Result := 'MPEG-1';
    mpv2: Result := 'MPEG-2';
    mpv25: Result := 'MPEG-2.5';
  else
    Result := 'reserved';
  end;
end;

function MP3LayerText(aLayer: TMP3Layer): string;
begin
  case aLayer of
    mpl1: Result := 'Layer I';
    mpl2: Result := 'Layer II';
    mpl3: Result := 'Layer III';
  else
    Result := 'reserved';
  end;
end;

function MP3ModeText(aMode: TMP3ChannelMode): string;
begin
  case aMode of
    mpcStereo: Result := 'stereo';
    mpcJointStereo: Result := 'joint stereo';
    mpcDualChannel: Result := 'dual channel';
    mpcMono: Result := 'mono';
  else
    Result := 'unknown';
  end;
end;

end.
