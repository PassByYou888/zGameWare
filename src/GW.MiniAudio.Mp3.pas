{ ****************************************************************************** }
{ * Z.MiniAudio.Mp3                                                        * }
{ * ------------------------------------------------------------------------ * }
{ * MPEG audio decoder: Layer III (MP3), plus the Layer I/II paths that      * }
{ * share the same frame header.                                             * }
{ *                                                                          * }
{ * The algorithm is the one miniaudio embeds (minimp3, dr_mp3 0.7.4):       * }
{ * Huffman decoding with the codebooks of ISO/IEC 11172-3 / 13818-3,        * }
{ * dequantisation, stereo processing, alias reduction, IMDCT, polyphase     * }
{ * synthesis. Output is float32 in [-1, 1), which is what the rest of this   * }
{ * library consumes.                                                        * }
{ *                                                                          * }
{ * The constant tables live in Z.MiniAudio.Mp3.Tables.inc, generated from   * }
{ * the reference header by test\smoke_mp3\gen_tables.py.                    * }
{ *                                                                          * }
{ * Verification: test\smoke_mp3 compares the decoded samples against        * }
{ * libsndfile's own MP3 decoder. MP3 reconstruction is not bit exact        * }
{ * between implementations, so the test uses an alignment + RMS tolerance   * }
{ * instead of equality.                                                     * }
{ ****************************************************************************** }

unit GW.MiniAudio.Mp3;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes,
  Z.Core, GW.MP3.Encoder,
  GW.MiniAudio.Types,
  GW.MiniAudio.PcmSource;

const
  ma_mp3_max_pcm_frames_per_frame = 1152;
  ma_mp3_max_samples_per_frame    = ma_mp3_max_pcm_frames_per_frame * 2;
  ma_mp3_max_bitreservoir_bytes   = 511;
  ma_mp3_max_free_format_frame_size = 2304;
  ma_mp3_max_l3_frame_payload_bytes = ma_mp3_max_free_format_frame_size;

type
  { Result of decoding one MPEG frame. }
  ma_mp3_frame_info = record
    FrameBytes: Integer;
    Channels: Integer;
    SampleRate: Integer;
    Layer: Integer;
    BitrateKbps: Integer;
  end;

  { One frame of the MPEG audio bitstream. The decoder keeps the previous
    frame in case it does not contain a valid header. }
  TmaMp3Decoder = class
  private
    FData: TBytes;
    FDataOwned: Boolean;
    FPcm: array of Single;
    FPcmFrames: ma_uint64;
    FChannels: ma_uint32;
    FSampleRate: ma_uint32;
    FDelay: ma_uint32;
    FPadding: ma_uint32;
    FHasGapless: Boolean;
    FCursor: ma_uint64;
    procedure DecodeAll;

    procedure ApplyGapless;
    procedure ParseXing (aFrameOffset, aFrameBytes: Integer; aChannelCount, aSampleRate, aLayer: Integer; out aFrames: ma_uint32);
  public
    class function InitFile (const aPath: string; out aDecoder: TmaMp3Decoder): ma_result; static;
    class function InitMemory (aData: Pointer; aSize: NativeUInt; out aDecoder: TmaMp3Decoder): ma_result; static;
    destructor Destroy; override;

    function ReadPcmFrames (aDst: PSingle; aFrameCount: ma_uint64; out aFramesRead: ma_uint64): ma_result;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;

    property Channels: ma_uint32 read FChannels;
    property SampleRate: ma_uint32 read FSampleRate;
    property LengthInPcmFrames: ma_uint64 read FPcmFrames;
    property DelayInPcmFrames: ma_uint32 read FDelay;
    property PaddingInPcmFrames: ma_uint32 read FPadding;
    property HasGaplessInfo: Boolean read FHasGapless;
    property CursorInPcmFrames: ma_uint64 read FCursor;
  end;

  { TmaPcmSource adapter so TmaDecoder can play MP3 through the same path as
    WAV and FLAC. The container layer decodes the whole file up front and the
    adapter then serves frames out of that buffer at the native rate. }
  TMp3Reader = class (TmaPcmSource)
  private
    FDecoder: TmaMp3Decoder;
  public
    constructor CreateFile (const aPath: string);
    constructor CreateStream (aStream: TStream);
    constructor CreateMemory (aData: Pointer; aSize: NativeUInt);
    destructor Destroy; override;
    function ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
      out aFramesRead: ma_uint64): ma_result; override;
    function SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result; override;
    function NativeFormat: ma_format; override;
    function NativeChannels: ma_uint32; override;
    function NativeSampleRate: ma_uint32; override;
    function LengthInPcmFrames: ma_uint64; override;
    function CursorInPcmFrames: ma_uint64; override;
  end;

{ Container-level MP3 stream description emitted by ma_mp3_parse_frames. }
  TmaMp3StreamInfo = record
    Valid: Boolean;
    SampleRate: Integer;
    Channels: Integer;
    BitrateKbps: Integer;
    FrameCount: Integer;
  end;

  { Configuration record matching Z.MP3.Encoder without exposing it to callers. }
  TmaMp3EncoderConfig = record
    SampleRate: Integer;
    Channels: Integer;
    BitrateKbps: Integer;
    WriteInfoFrame: Boolean;
    VbrTargetSnr: Single;
  end;

  { Streaming MP3 encoder wrapper over Z.MP3.Encoder.TMP3Encoder. }
  TmaMp3Encoder = class
  private
    FEncoder: TMP3Encoder;
    function GetConfig: TmaMp3EncoderConfig;
    function GetIsValid: Boolean;
    function GetFrameBytes: Integer;
    function GetEncodedFrames: Integer;
    function GetVbrActive: Boolean;
  public
    constructor Create (const aConfig: TmaMp3EncoderConfig;
      out aError: string);
    destructor Destroy; override;

    function EncodeAll (aPcm: PSingle; aFrames: Integer;
      aStream: TCore_Stream): Integer;

    property IsValid: Boolean read GetIsValid;
    property Config: TmaMp3EncoderConfig read GetConfig;
    property FrameBytes: Integer read GetFrameBytes;
    property EncodedFrames: Integer read GetEncodedFrames;
    property VbrActive: Boolean read GetVbrActive;
  end;

{ Sniffing test used by TmaDecoder: an ID3v2 tag, or an MPEG audio frame
  header followed by a matching successor frame inside the probe window. }
function ma_mp3_detect (aStream: TStream): Boolean;

{ MPEG-1 Layer III frame parser/encoder helpers replacing MediaKit's local
  copies so every audio codec goes through MiniAudio. }
function ma_mp3_parse_header_bytes (const aHeader: TBytes;
  out aSampleRate, aChannels, aBitrateKbps, aFrameBytes: Integer): Boolean;
function ma_mp3_parse_frames (const aData: TBytes;
  out aFrames: TmaBytesArray; out aInfo: TmaMp3StreamInfo): Boolean;
function ma_mp3_parse_stream (aStream: TCore_Stream;
  out aFrames: TmaBytesArray; out aInfo: TmaMp3StreamInfo;
  out aError: string): Boolean;
function ma_mp3_encode_pcm (aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;

{ Decodes a single frame in place, without any container handling. Used by the
  test programs and by TmaMp3Decoder itself. Returns the number of PCM frames
  written, 0 when the buffer holds no (further) frame, or -1 on a hard error. }
function ma_mp3_decode_frame (aState: Pointer; aMp3: PByte; aMp3Bytes: Integer;
  aPcm: PSingle; out aInfo: ma_mp3_frame_info): Integer;

{ Size of a decoder state, so callers can allocate one without knowing the
  internal record layout. }
function ma_mp3_state_size: NativeUInt;
procedure ma_mp3_state_init (aState: Pointer);

implementation

uses
  Math,
  GW.MP3, GW.MP3.Types;

{$I GW.MiniAudio.Mp3.Tables.inc}

const
  ma_mp3_max_frame_sync_matches = 10;
  ma_mp3_short_block_type      = 2;
  ma_mp3_stop_block_type       = 3;
  ma_mp3_mode_mono             = 3;
  ma_mp3_mode_joint_stereo     = 1;
  ma_mp3_hdr_size              = 4;
  ma_mp3_bits_dequantizer_out  = -1;
  ma_mp3_max_scf               = 255 + ma_mp3_bits_dequantizer_out * 4 - 210;
  ma_mp3_max_scfi              = (ma_mp3_max_scf + 3) and not 3;
  ma_mp3_seek_leading_frames   = 16;

type
  TmaMp3Bitstream = record
    Buf: PByte;
    Pos: Integer;
    Limit: Integer;
  end;
  PmaMp3Bitstream = ^TmaMp3Bitstream;

  TmaMp3GrInfo = record
    SfbTab: PByte;
    Part23Length: Word;
    BigValues: Word;
    ScalefacCompress: Word;
    GlobalGain: Byte;
    BlockType: Byte;
    MixedBlockFlag: Byte;
    NLongSfb: Byte;
    NShortSfb: Byte;
    TableSelect: array [0 .. 2] of Byte;
    RegionCount: array [0 .. 2] of Byte;
    SubblockGain: array [0 .. 2] of Byte;
    Preflag: Byte;
    ScalefacScale: Byte;
    Count1Table: Byte;
    Scfsi: Byte;
  end;
  PmaMp3GrInfo = ^TmaMp3GrInfo;

  TmaMp3L12ScaleInfo = record
    Scf: array [0 .. 3 * 64 - 1] of Single;
    TotalBands: Byte;
    StereoBands: Byte;
    Bitalloc: array [0 .. 63] of Byte;
    Scfcod: array [0 .. 63] of Byte;
  end;
  PmaMp3L12ScaleInfo = ^TmaMp3L12ScaleInfo;

  TmaMp3Scratch = record
    Bs: TmaMp3Bitstream;
    MainData: array [0 .. ma_mp3_max_bitreservoir_bytes + ma_mp3_max_l3_frame_payload_bytes - 1] of Byte;
    GrInfo: array [0 .. 3] of TmaMp3GrInfo;
    Grbuf: array [0 .. 1, 0 .. 575] of Single;
    Scf: array [0 .. 39] of Single;
    Syn: array [0 .. 18 + 15 - 1, 0 .. 2 * 32 - 1] of Single;
    IstPos: array [0 .. 1, 0 .. 38] of Byte;
  end;
  PmaMp3Scratch = ^TmaMp3Scratch;

  TmaMp3State = record
    MdctOverlap: array [0 .. 1, 0 .. 9 * 32 - 1] of Single;
    QmfState: array [0 .. 15 * 2 * 32 - 1] of Single;
    Reserv: Integer;
    FreeFormatBytes: Integer;
    Header: array [0 .. 3] of Byte;
    ReservBuf: array [0 .. 510] of Byte;
    Scratch: TmaMp3Scratch;
  end;
  PmaMp3State = ^TmaMp3State;

{ ---------------------------------------------------------------------- }
{ Header helpers                                                         }
{ ---------------------------------------------------------------------- }

function ma_mp3_hdr_is_mono (h: PByte): Boolean; inline;
begin
  Result := (h[3] and $C0) = $C0;
end;

function ma_mp3_hdr_is_ms_stereo (h: PByte): Boolean; inline;
begin
  Result := (h[3] and $E0) = $60;
end;

function ma_mp3_hdr_is_free_format (h: PByte): Boolean; inline;
begin
  Result := (h[2] and $F0) = 0;
end;

function ma_mp3_hdr_is_crc (h: PByte): Boolean; inline;
begin
  Result := (h[1] and 1) = 0;
end;

function ma_mp3_hdr_test_padding (h: PByte): Boolean; inline;
begin
  Result := (h[2] and $2) <> 0;
end;

function ma_mp3_hdr_test_mpeg1 (h: PByte): Boolean; inline;
begin
  Result := (h[1] and $8) <> 0;
end;

function ma_mp3_hdr_test_not_mpeg25 (h: PByte): Boolean; inline;
begin
  Result := (h[1] and $10) <> 0;
end;

function ma_mp3_hdr_test_i_stereo (h: PByte): Boolean; inline;
begin
  Result := (h[3] and $10) <> 0;
end;

function ma_mp3_hdr_test_ms_stereo (h: PByte): Boolean; inline;
begin
  Result := (h[3] and $20) <> 0;
end;

function ma_mp3_hdr_get_stereo_mode (h: PByte): Integer; inline;
begin
  Result := (h[3] shr 6) and 3;
end;

function ma_mp3_hdr_get_stereo_mode_ext (h: PByte): Integer; inline;
begin
  Result := (h[3] shr 4) and 3;
end;

function ma_mp3_hdr_get_layer (h: PByte): Integer; inline;
begin
  Result := (h[1] shr 1) and 3;
end;

function ma_mp3_hdr_get_bitrate (h: PByte): Integer; inline;
begin
  Result := h[2] shr 4;
end;

function ma_mp3_hdr_get_sample_rate (h: PByte): Integer; inline;
begin
  Result := (h[2] shr 2) and 3;
end;

function ma_mp3_hdr_get_my_sample_rate (h: PByte): Integer; inline;
var
  extra: Integer;
begin
  extra := (h[1] shr 3) and 1;
  extra := extra + ((h[1] shr 4) and 1);
  Result := ma_mp3_hdr_get_sample_rate(h) + extra * 3;
end;

function ma_mp3_hdr_is_frame_576 (h: PByte): Boolean; inline;
begin
  Result := (h[1] and 14) = 2;
end;

function ma_mp3_hdr_is_layer_1 (h: PByte): Boolean; inline;
begin
  Result := (h[1] and 6) = 6;
end;

function ma_mp3_hdr_valid (h: PByte): Boolean;
begin
  Result := (h[0] = $FF) and
    (((h[1] and $F0) = $F0) or ((h[1] and $FE) = $E2)) and
    (ma_mp3_hdr_get_layer(h) <> 0) and
    (ma_mp3_hdr_get_bitrate(h) <> 15) and
    (ma_mp3_hdr_get_sample_rate(h) <> 3);
end;

function ma_mp3_hdr_compare (h1, h2: PByte): Boolean;
begin
  Result := ma_mp3_hdr_valid(h2) and
    (((h1[1] xor h2[1]) and $FE) = 0) and
    (((h1[2] xor h2[2]) and $0C) = 0) and
    (ma_mp3_hdr_is_free_format(h1) = ma_mp3_hdr_is_free_format(h2));
end;

function ma_mp3_hdr_bitrate_kbps (h: PByte): Cardinal;
begin
  Result := 2 * Cardinal(ma_mp3_halfrate[Ord(ma_mp3_hdr_test_mpeg1(h)) * 45 +
    (ma_mp3_hdr_get_layer(h) - 1) * 15 + ma_mp3_hdr_get_bitrate(h)]);
end;

function ma_mp3_hdr_sample_rate_hz (h: PByte): Cardinal;
var
  rate: Cardinal;
begin
  case ma_mp3_hdr_get_sample_rate(h) of
    0: rate := 44100;
    1: rate := 48000;
  else
    rate := 32000;
  end;
  if not ma_mp3_hdr_test_mpeg1(h) then
    rate := rate shr 1;
  if not ma_mp3_hdr_test_not_mpeg25(h) then
    rate := rate shr 1;
  Result := rate;
end;

function ma_mp3_hdr_frame_samples (h: PByte): Cardinal;
begin
  if ma_mp3_hdr_is_layer_1(h) then
    Result := 384
  else if ma_mp3_hdr_is_frame_576(h) then
    Result := 576
  else
    Result := 1152;
end;

function ma_mp3_hdr_frame_bytes (h: PByte; aFreeFormatSize: Integer): Integer;
var
  frameBytes: Integer;
begin
  frameBytes := Integer(ma_mp3_hdr_frame_samples(h)) * Integer(ma_mp3_hdr_bitrate_kbps(h)) * 125
    div Integer(ma_mp3_hdr_sample_rate_hz(h));
  if ma_mp3_hdr_is_layer_1(h) then
    frameBytes := frameBytes and not 3;
  if frameBytes <> 0 then
    Result := frameBytes
  else
    Result := aFreeFormatSize;
end;

function ma_mp3_hdr_padding (h: PByte): Integer;
begin
  if ma_mp3_hdr_test_padding(h) then
  begin
    if ma_mp3_hdr_is_layer_1(h) then
      Result := 4
    else
      Result := 1;
  end
  else
    Result := 0;
end;

{ ---------------------------------------------------------------------- }
{ Bit reader                                                             }
{ ---------------------------------------------------------------------- }

procedure ma_mp3_bs_init (bs: PmaMp3Bitstream; aData: PByte; aBytes: Integer);
begin
  bs^.Buf := aData;
  bs^.Pos := 0;
  bs^.Limit := aBytes * 8;
end;

function ma_mp3_bs_get_bits (bs: PmaMp3Bitstream; n: Integer): Cardinal;
var
  nextBits, cache: Cardinal;
  s, sh: Integer;
  p: PByte;
begin
  cache := 0;
  s := bs^.Pos and 7;
  sh := n + s;
  p := bs^.Buf + (bs^.Pos shr 3);
  Inc(bs^.Pos, n);
  if bs^.Pos > bs^.Limit then
    Exit(0);
  nextBits := p^ and Cardinal(255 shr s);
  Inc(p);
  Dec(sh, 8);
  while sh > 0 do
  begin
    cache := cache or (nextBits shl sh);
    nextBits := p^;
    Inc(p);
    Dec(sh, 8);
  end;
  Result := cache or (nextBits shr (-sh));
end;

{ ---------------------------------------------------------------------- }
{ Layer III                                                              }
{ ---------------------------------------------------------------------- }

function ma_mp3_pow_43 (x: Integer): Single;
var
  frac, num, den: Single;
  sign, mult, xx: Integer;
begin
  if x < 129 then
    Exit(ma_mp3_g_pow43[16 + x]);
  mult := 256;
  xx := x;
  if xx < 1024 then
  begin
    mult := 16;
    xx := xx shl 3;
  end;
  sign := 2 * xx and 64;
  num := (xx and 63) - sign;
  den := (xx and not 63) + sign;
  frac := num / den;
  Result := ma_mp3_g_pow43[16 + ((xx + sign) shr 6)] *
    (1.0 + frac * (4.0 / 3.0 + frac * (2.0 / 9.0))) * mult;
end;

function ma_mp3_ldexp_q2 (y: Single; exp_q2: Integer): Single;
var
  e: Integer;
  scale: Single;
begin
  repeat
    e := exp_q2;
    if e > 30 * 4 then
      e := 30 * 4;
    { The power of two goes through a Single variable on purpose: FPC 3.2.2
      evaluates Single(Cardinal(a) shr b) as Single(a) shr b, which is zero. }
    scale := Cardinal(1 shl 30) shr (e shr 2);
    y := y * ma_mp3_g_expfrac[e and 3] * scale;
    Dec(exp_q2, e);
  until exp_q2 <= 0;
  Result := y;
end;

{ Arithmetic shift right; Delphi's shr on a signed integer is a logical shift. }
function ma_mp3_sar (aValue, aBits: Integer): Integer;
begin
  if aBits <= 0 then
    Exit(aValue);
  Result := aValue shr aBits;
  if aValue < 0 then
    Result := Result or Integer(Cardinal($FFFFFFFF) shl (32 - aBits));
end;

function ma_mp3_l3_read_side_info (bs: PmaMp3Bitstream; gr: PmaMp3GrInfo; hdr: PByte): Integer;
var
  tables: Cardinal;
  scfsi: Cardinal;
  mainDataBegin: Integer;
  part23Sum: Integer;
  grCount: Integer;
  srIdx: Integer;
begin
  scfsi := 0;
  part23Sum := 0;
  if ma_mp3_hdr_is_mono(hdr) then
    grCount := 1
  else
    grCount := 2;
  srIdx := ma_mp3_hdr_get_my_sample_rate(hdr);
  if srIdx <> 0 then
    Dec(srIdx);
  if ma_mp3_hdr_test_mpeg1(hdr) then
  begin
    grCount := grCount * 2;
    mainDataBegin := Integer(ma_mp3_bs_get_bits(bs, 9));
    scfsi := ma_mp3_bs_get_bits(bs, 7 + grCount);
  end
  else
  begin
    mainDataBegin := Integer(ma_mp3_bs_get_bits(bs, 8 + grCount)) shr grCount;
  end;

  repeat
    if ma_mp3_hdr_is_mono(hdr) then
      scfsi := scfsi shl 4;
    gr^.Part23Length := Word(ma_mp3_bs_get_bits(bs, 12));
    Inc(part23Sum, gr^.Part23Length);
    gr^.BigValues := Word(ma_mp3_bs_get_bits(bs, 9));
    if gr^.BigValues > 288 then
      Exit(-1);
    gr^.GlobalGain := Byte(ma_mp3_bs_get_bits(bs, 8));
    if ma_mp3_hdr_test_mpeg1(hdr) then
      gr^.ScalefacCompress := Word(ma_mp3_bs_get_bits(bs, 4))
    else
      gr^.ScalefacCompress := Word(ma_mp3_bs_get_bits(bs, 9));
    gr^.SfbTab := @ma_mp3_scf_long[srIdx, 0];
    gr^.NLongSfb := 22;
    gr^.NShortSfb := 0;
    if ma_mp3_bs_get_bits(bs, 1) <> 0 then
    begin
      gr^.BlockType := Byte(ma_mp3_bs_get_bits(bs, 2));
      if gr^.BlockType = 0 then
        Exit(-1);
      gr^.MixedBlockFlag := Byte(ma_mp3_bs_get_bits(bs, 1));
      gr^.RegionCount[0] := 7;
      gr^.RegionCount[1] := 255;
      if gr^.BlockType = ma_mp3_short_block_type then
      begin
        scfsi := scfsi and $0F0F;
        if gr^.MixedBlockFlag = 0 then
        begin
          gr^.RegionCount[0] := 8;
          gr^.SfbTab := @ma_mp3_scf_short[srIdx, 0];
          gr^.NLongSfb := 0;
          gr^.NShortSfb := 39;
        end
        else
        begin
          gr^.SfbTab := @ma_mp3_scf_mixed[srIdx, 0];
          if ma_mp3_hdr_test_mpeg1(hdr) then
            gr^.NLongSfb := 8
          else
            gr^.NLongSfb := 6;
          gr^.NShortSfb := 30;
        end;
      end;
      tables := ma_mp3_bs_get_bits(bs, 10);
      tables := tables shl 5;
      gr^.SubblockGain[0] := Byte(ma_mp3_bs_get_bits(bs, 3));
      gr^.SubblockGain[1] := Byte(ma_mp3_bs_get_bits(bs, 3));
      gr^.SubblockGain[2] := Byte(ma_mp3_bs_get_bits(bs, 3));
    end
    else
    begin
      gr^.BlockType := 0;
      gr^.MixedBlockFlag := 0;
      tables := ma_mp3_bs_get_bits(bs, 15);
      gr^.RegionCount[0] := Byte(ma_mp3_bs_get_bits(bs, 4));
      gr^.RegionCount[1] := Byte(ma_mp3_bs_get_bits(bs, 3));
      gr^.RegionCount[2] := 255;
    end;
    gr^.TableSelect[0] := Byte(tables shr 10);
    gr^.TableSelect[1] := Byte((tables shr 5) and 31);
    gr^.TableSelect[2] := Byte(tables and 31);
    if ma_mp3_hdr_test_mpeg1(hdr) then
      gr^.Preflag := Byte(ma_mp3_bs_get_bits(bs, 1))
    else if gr^.ScalefacCompress >= 500 then
      gr^.Preflag := 1
    else
      gr^.Preflag := 0;
    gr^.ScalefacScale := Byte(ma_mp3_bs_get_bits(bs, 1));
    gr^.Count1Table := Byte(ma_mp3_bs_get_bits(bs, 1));
    gr^.Scfsi := Byte((scfsi shr 12) and 15);
    scfsi := scfsi shl 4;
    Inc(gr);
    Dec(grCount);
  until grCount = 0;

  if part23Sum + bs^.Pos > bs^.Limit + mainDataBegin * 8 then
    Exit(-1);
  Result := mainDataBegin;
end;

procedure ma_mp3_l3_read_scalefactors (scf, ist_pos, scf_size, scf_count: PByte;
  bitbuf: PmaMp3Bitstream; scfsi: Integer);
var
  i, k, cnt, bits, maxScf, s: Integer;
begin
  i := 0;
  while (i < 4) and (scf_count[i] <> 0) do
  begin
    cnt := scf_count[i];
    if (scfsi and 8) <> 0 then
      Move(ist_pos[0], scf[0], cnt)
    else
    begin
      bits := scf_size[i];
      if bits = 0 then
      begin
        FillChar(scf^, cnt, 0);
        FillChar(ist_pos^, cnt, 0);
      end
      else
      begin
        if scfsi < 0 then
          maxScf := (1 shl bits) - 1
        else
          maxScf := -1;
        for k := 0 to cnt - 1 do
        begin
          s := Integer(ma_mp3_bs_get_bits(bitbuf, bits));
          if s = maxScf then
            ist_pos[k] := 255
          else
            ist_pos[k] := Byte(s);
          scf[k] := Byte(s);
        end;
      end;
    end;
    Inc(ist_pos, cnt);
    Inc(scf, cnt);
    scfsi := scfsi * 2;
    Inc(i);
  end;
  scf[0] := 0;
  scf[1] := 0;
  scf[2] := 0;
end;

procedure ma_mp3_l3_decode_scalefactors (hdr: PByte; ist_pos: PByte; bs: PmaMp3Bitstream;
  gr: PmaMp3GrInfo; scf: PSingle; ch: Integer);
var
  scfPartition: PByte;
  scfSize: array [0 .. 3] of Byte;
  iscf: array [0 .. 39] of Byte;
  i, scfShift, gainExp, scfsi, part, k, modprod, sfc, ist: Integer;
  gain: Single;
begin
  if gr^.NShortSfb <> 0 then
    i := 1
  else
    i := 0;
  if gr^.NLongSfb = 0 then
    Inc(i);
  scfPartition := @ma_mp3_scf_partitions[i, 0];
  scfShift := gr^.ScalefacScale + 1;
  scfsi := gr^.Scfsi;
  if ma_mp3_hdr_test_mpeg1(hdr) then
  begin
    part := ma_mp3_scfc_decode[gr^.ScalefacCompress];
    scfSize[0] := Byte(part shr 2);
    scfSize[1] := scfSize[0];
    scfSize[2] := Byte(part and 3);
    scfSize[3] := scfSize[2];
  end
  else
  begin
    if ma_mp3_hdr_test_i_stereo(hdr) and (ch <> 0) then
      ist := 1
    else
      ist := 0;
    sfc := gr^.ScalefacCompress shr ist;
    k := ist * 3 * 4;
    while sfc >= 0 do
    begin
      modprod := 1;
      for i := 3 downto 0 do
      begin
        scfSize[i] := Byte((sfc div modprod) mod ma_mp3_g_mod[k + i]);
        modprod := modprod * ma_mp3_g_mod[k + i];
      end;
      Dec(sfc, modprod);
      Inc(k, 4);
    end;
    Inc(scfPartition, k);
    scfsi := -16;
  end;
  ma_mp3_l3_read_scalefactors(@iscf[0], ist_pos, @scfSize[0], scfPartition, bs, scfsi);
  if gr^.NShortSfb <> 0 then
  begin
    i := 0;
    while i < gr^.NShortSfb do
    begin
      iscf[gr^.NLongSfb + i + 0] := Byte(iscf[gr^.NLongSfb + i + 0] +
        (gr^.SubblockGain[0] shl (3 - scfShift)));
      iscf[gr^.NLongSfb + i + 1] := Byte(iscf[gr^.NLongSfb + i + 1] +
        (gr^.SubblockGain[1] shl (3 - scfShift)));
      iscf[gr^.NLongSfb + i + 2] := Byte(iscf[gr^.NLongSfb + i + 2] +
        (gr^.SubblockGain[2] shl (3 - scfShift)));
      Inc(i, 3);
    end;
  end
  else if gr^.Preflag <> 0 then
  begin
    for i := 0 to 9 do
      iscf[11 + i] := Byte(iscf[11 + i] + ma_mp3_preamp[i]);
  end;
  gainExp := gr^.GlobalGain + ma_mp3_bits_dequantizer_out * 4 - 210;
  if ma_mp3_hdr_is_ms_stereo(hdr) then
    Dec(gainExp, 2);
  gain := ma_mp3_ldexp_q2(1 shl (ma_mp3_max_scfi div 4), ma_mp3_max_scfi - gainExp);
  for i := 0 to Integer(gr^.NLongSfb + gr^.NShortSfb) - 1 do
    scf[i] := ma_mp3_ldexp_q2(gain, Integer(iscf[i]) shl scfShift);
  {$IFDEF MA_MP3_TRACE}
  WriteLn(Format('  scf: gg=%d gexp=%d gain=%.9g scf0=%.9g iscf0=%d ns=%d nl=%d scfi=%d start=%d sf0=%d',
    [gr^.GlobalGain, gainExp, gain, scf[0], iscf[0], gr^.NShortSfb, gr^.NLongSfb,
     ma_mp3_max_scfi, ma_mp3_max_scfi - gainExp, gr^.ScalefacCompress]));
  Flush(Output);
  {$ENDIF}
end;

procedure ma_mp3_l3_huffman (dst: PSingle; bs: PmaMp3Bitstream; gr_info: PmaMp3GrInfo;
  scf: PSingle; layer3gr_limit: Integer);
var
  bsCache: Cardinal;
  bsNextPtr: PByte;
  bsSh: Integer;
  one: Single;
  ireg, bigValCnt: Integer;
  sfb: PByte;
  np, pairsToDecode: Integer;
  tabNum, sfbCnt, linbits, w: Integer;
  codebook: PSmallInt;
  cnt1: PByte;
  j, leaf, lsb, signValue: Integer;
begin
  bsCache := 0;
  one := 0;
  ireg := 0;
  bigValCnt := gr_info^.BigValues;
  sfb := gr_info^.SfbTab;
  bsNextPtr := bs^.Buf + (bs^.Pos shr 3);
  bsCache := ((Cardinal(bsNextPtr[0]) * 256 + bsNextPtr[1]) * 256 + bsNextPtr[2]) * 256 + bsNextPtr[3];
  bsCache := bsCache shl (bs^.Pos and 7);
  bsSh := (bs^.Pos and 7) - 8;
  Inc(bsNextPtr, 4);

  while bigValCnt > 0 do
  begin
    tabNum := gr_info^.TableSelect[ireg];
    sfbCnt := gr_info^.RegionCount[ireg];
    Inc(ireg);
    codebook := @ma_mp3_huff_tabs[ma_mp3_tabindex[tabNum]];
    linbits := ma_mp3_linbits[tabNum];
    repeat
      np := sfb^ div 2;
      Inc(sfb);
      if bigValCnt < np then
        pairsToDecode := bigValCnt
      else
        pairsToDecode := np;
      one := scf^;
      Inc(scf);
      repeat
        w := 5;
        leaf := codebook[bsCache shr (32 - w)];
        while leaf < 0 do
        begin
          bsCache := bsCache shl w;
          Inc(bsSh, w);
          w := leaf and 7;
          leaf := codebook[(bsCache shr (32 - w)) - ma_mp3_sar(leaf, 3)];
        end;
        j := leaf shr 8;
        if j > 0 then
        begin
          if j >= 32 then
            bsCache := 0
          else
            bsCache := bsCache shl j;
          Inc(bsSh, j);
        end;
        for j := 0 to 1 do
        begin
          lsb := leaf and $0F;
          if linbits > 0 then
          begin
            if lsb = 15 then
            begin
              lsb := lsb + Integer(bsCache shr (32 - linbits));
              bsCache := bsCache shl linbits;
              Inc(bsSh, linbits);
              while bsSh >= 0 do
              begin
                bsCache := bsCache or (Cardinal(bsNextPtr^) shl bsSh);
                Inc(bsNextPtr);
                Dec(bsSh, 8);
              end;
              if Int32(bsCache) < 0 then
                signValue := -1
              else
                signValue := 1;
              dst^ := one * ma_mp3_pow_43(lsb) * signValue;
            end
            else
            begin
              if Int32(bsCache) < 0 then
                dst^ := ma_mp3_g_pow43[16 + lsb - 16] * one
              else
                dst^ := ma_mp3_g_pow43[16 + lsb] * one;
            end;
          end
          else
          begin
            if Int32(bsCache) < 0 then
              dst^ := ma_mp3_g_pow43[16 + lsb - 16] * one
            else
              dst^ := ma_mp3_g_pow43[16 + lsb] * one;
          end;
          if lsb <> 0 then
          begin
            bsCache := bsCache shl 1;
            Inc(bsSh, 1);
          end;
          Inc(dst);
          leaf := leaf shr 4;
        end;
        while bsSh >= 0 do
        begin
          bsCache := bsCache or (Cardinal(bsNextPtr^) shl bsSh);
          Inc(bsNextPtr);
          Dec(bsSh, 8);
        end;
        Dec(pairsToDecode);
      until pairsToDecode = 0;
      Dec(bigValCnt, np);
      Dec(sfbCnt);
    until (bigValCnt <= 0) or (sfbCnt < 0);
  end;

  np := 1 - bigValCnt;
  while True do
  begin
    if gr_info^.Count1Table <> 0 then
      cnt1 := @ma_mp3_tab33[0]
    else
      cnt1 := @ma_mp3_tab32[0];
    leaf := cnt1[bsCache shr 28];
    if (leaf and 8) = 0 then
      leaf := cnt1[(leaf shr 3) + Integer((bsCache shl 4) shr Cardinal(32 - (leaf and 3)))];
    j := leaf and 7;
    bsCache := bsCache shl j;
    Inc(bsSh, j);
    if Integer((bsNextPtr - bs^.Buf) * 8 - 24 + bsSh) > layer3gr_limit then
      Break;

    { count1 quadruple; reload the band scalefactor when the band runs out }
    Dec(np);
    if np = 0 then
    begin
      np := sfb^ div 2;
      Inc(sfb);
      if np = 0 then
        Break;
      one := scf^;
      Inc(scf);
    end;
    if (leaf and 128) <> 0 then
    begin
      if Int32(bsCache) < 0 then
        dst[0] := -one
      else
        dst[0] := one;
      bsCache := bsCache shl 1;
      Inc(bsSh, 1);
    end;
    if (leaf and 64) <> 0 then
    begin
      if Int32(bsCache) < 0 then
        dst[1] := -one
      else
        dst[1] := one;
      bsCache := bsCache shl 1;
      Inc(bsSh, 1);
    end;
    Dec(np);
    if np = 0 then
    begin
      np := sfb^ div 2;
      Inc(sfb);
      if np = 0 then
        Break;
      one := scf^;
      Inc(scf);
    end;
    if (leaf and 32) <> 0 then
    begin
      if Int32(bsCache) < 0 then
        dst[2] := -one
      else
        dst[2] := one;
      bsCache := bsCache shl 1;
      Inc(bsSh, 1);
    end;
    if (leaf and 16) <> 0 then
    begin
      if Int32(bsCache) < 0 then
        dst[3] := -one
      else
        dst[3] := one;
      bsCache := bsCache shl 1;
      Inc(bsSh, 1);
    end;
    while bsSh >= 0 do
    begin
      bsCache := bsCache or (Cardinal(bsNextPtr^) shl bsSh);
      Inc(bsNextPtr);
      Dec(bsSh, 8);
    end;
    Inc(dst, 4);
  end;
  {$IFDEF MA_MP3_TRACE}
  WriteLn(Format('  huff: bv=%d next=%.6g %.6g %.6g', [gr_info^.BigValues, dst[0], dst[1], dst[2]]));
  Flush(Output);
  {$ENDIF}
  bs^.Pos := layer3gr_limit;
end;

procedure ma_mp3_l3_midside_stereo (left: PSingle; n: Integer);
var
  i: Integer;
  a, b: Single;
  right: PSingle;
begin
  right := left + 576;
  for i := 0 to n - 1 do
  begin
    a := left[i];
    b := right[i];
    left[i] := a + b;
    right[i] := a - b;
  end;
end;

procedure ma_mp3_l3_intensity_stereo_band (left: PSingle; n: Integer; kl, kr: Single);
var
  i: Integer;
begin
  for i := 0 to n - 1 do
  begin
    left[i + 576] := left[i] * kr;
    left[i] := left[i] * kl;
  end;
end;

procedure ma_mp3_l3_stereo_top_band (right: PSingle; sfb: PByte; nbands: Integer; max_band: PInteger);
var
  i, k, v: Integer;
begin
  max_band[0] := -1;
  max_band[1] := -1;
  max_band[2] := -1;
  for i := 0 to nbands - 1 do
  begin
    k := 0;
    while k < sfb[i] do
    begin
      if (right[k] <> 0) or (right[k + 1] <> 0) then
      begin
        v := i mod 3;
        max_band[v] := i;
        Break;
      end;
      Inc(k, 2);
    end;
    Inc(right, sfb[i]);
  end;
end;

procedure ma_mp3_l3_stereo_process (left: PSingle; ist_pos, sfb, hdr: PByte;
  max_band: PInteger; mpeg2_sh: Integer);
var
  i: Integer;
  maxPos: Cardinal;
  ipos: Cardinal;
  kl, kr, s: Single;
begin
  if ma_mp3_hdr_test_mpeg1(hdr) then
    maxPos := 7
  else
    maxPos := 64;
  i := 0;
  while sfb[i] <> 0 do
  begin
    ipos := ist_pos[i];
    if (i > max_band[i mod 3]) and (ipos < maxPos) then
    begin
      if ma_mp3_hdr_test_ms_stereo(hdr) then
        s := 1.41421356
      else
        s := 1;
      if ma_mp3_hdr_test_mpeg1(hdr) then
      begin
        kl := ma_mp3_g_pan[2 * ipos];
        kr := ma_mp3_g_pan[2 * ipos + 1];
      end
      else
      begin
        kl := 1;
        kr := ma_mp3_ldexp_q2(1, ((Integer(ipos) + 1) shr 1) shl mpeg2_sh);
        if (ipos and 1) <> 0 then
        begin
          kl := kr;
          kr := 1;
        end;
      end;
      ma_mp3_l3_intensity_stereo_band(left, sfb[i], kl * s, kr * s);
    end
    else if ma_mp3_hdr_test_ms_stereo(hdr) then
      ma_mp3_l3_midside_stereo(left, sfb[i]);
    Inc(left, sfb[i]);
    Inc(i);
  end;
end;

procedure ma_mp3_l3_intensity_stereo (left: PSingle; ist_pos: PByte;
  gr: PmaMp3GrInfo; hdr: PByte);
var
  maxBand: array [0 .. 2] of Integer;
  nSfb, maxBlocks, i, defaultPos, itop, prev: Integer;
begin
  nSfb := gr^.NLongSfb + gr^.NShortSfb;
  if gr^.NShortSfb <> 0 then
    maxBlocks := 3
  else
    maxBlocks := 1;
  ma_mp3_l3_stereo_top_band(left + 576, gr^.SfbTab, nSfb, @maxBand[0]);
  if gr^.NLongSfb <> 0 then
  begin
    i := maxBand[0];
    if maxBand[1] > i then i := maxBand[1];
    if maxBand[2] > i then i := maxBand[2];
    maxBand[0] := i;
    maxBand[1] := i;
    maxBand[2] := i;
  end;
  for i := 0 to maxBlocks - 1 do
  begin
    if ma_mp3_hdr_test_mpeg1(hdr) then
      defaultPos := 3
    else
      defaultPos := 0;
    itop := nSfb - maxBlocks + i;
    prev := itop - maxBlocks;
    if maxBand[i] >= prev then
      ist_pos[itop] := Byte(defaultPos)
    else
      ist_pos[itop] := ist_pos[prev];
  end;
  ma_mp3_l3_stereo_process(left, ist_pos, gr^.SfbTab, hdr, @maxBand[0],
    gr[1].ScalefacCompress and 1);
end;

procedure ma_mp3_l3_reorder (grbuf, scratch: PSingle; sfb: PByte);
var
  i, len: Integer;
  src, dst: PSingle;
begin
  src := grbuf;
  dst := scratch;
  while True do
  begin
    len := sfb^;
    if len = 0 then
      Break;
    for i := 0 to len - 1 do
    begin
      dst^ := src[0];
      Inc(dst);
      dst^ := src[len];
      Inc(dst);
      dst^ := src[2 * len];
      Inc(dst);
      Inc(src);
    end;
    Inc(sfb, 3);
    Inc(src, 2 * len);
  end;
  Move(scratch[0], grbuf[0], NativeUInt(dst - scratch) * SizeOf(Single));
end;

procedure ma_mp3_l3_antialias (grbuf: PSingle; nbands: Integer);
var
  i: Integer;
  u, d: Single;
begin
  while nbands > 0 do
  begin
    for i := 0 to 7 do
    begin
      u := grbuf[18 + i];
      d := grbuf[17 - i];
      grbuf[18 + i] := u * ma_mp3_g_aa[0 * 8 + i] - d * ma_mp3_g_aa[1 * 8 + i];
      grbuf[17 - i] := u * ma_mp3_g_aa[1 * 8 + i] + d * ma_mp3_g_aa[0 * 8 + i];
    end;
    Inc(grbuf, 18);
    Dec(nbands);
  end;
end;

procedure ma_mp3_l3_dct3_9 (y: PSingle);
var
  s0, s1, s2, s3, s4, s5, s6, s7, s8, t0, t2, t4: Single;
begin
  s0 := y[0]; s2 := y[2]; s4 := y[4]; s6 := y[6]; s8 := y[8];
  t0 := s0 + s6 * 0.5;
  s0 := s0 - s6;
  t4 := (s4 + s2) * 0.93969262;
  t2 := (s8 + s2) * 0.76604444;
  s6 := (s4 - s8) * 0.17364818;
  s4 := s4 + s8 - s2;
  s2 := s0 - s4 * 0.5;
  y[4] := s4 + s0;
  s8 := t0 - t2 + s6;
  s0 := t0 - t4 + t2;
  s4 := t0 + t4 - s6;
  s1 := y[1]; s3 := y[3]; s5 := y[5]; s7 := y[7];
  s3 := s3 * 0.86602540;
  t0 := (s5 + s1) * 0.98480775;
  t4 := (s5 - s7) * 0.34202014;
  t2 := (s1 + s7) * 0.64278761;
  s1 := (s1 - s5 - s7) * 0.86602540;
  s5 := t0 - s3 - t2;
  s7 := t4 - s3 - t0;
  s3 := t4 + s3 - t2;
  y[0] := s4 - s7;
  y[1] := s2 + s1;
  y[2] := s0 - s3;
  y[3] := s8 + s5;
  y[5] := s8 - s5;
  y[6] := s0 + s3;
  y[7] := s2 - s1;
  y[8] := s4 + s7;
end;

procedure ma_mp3_l3_imdct36 (grbuf, overlap: PSingle; window: PSingle; nbands: Integer);
var
  i, j: Integer;
  co, si: array [0 .. 8] of Single;
  ovl, sum: Single;
begin
  for j := 0 to nbands - 1 do
  begin
    co[0] := -grbuf[0];
    si[0] := grbuf[17];
    for i := 0 to 3 do
    begin
      si[8 - 2 * i] := grbuf[4 * i + 1] - grbuf[4 * i + 2];
      co[1 + 2 * i] := grbuf[4 * i + 1] + grbuf[4 * i + 2];
      si[7 - 2 * i] := grbuf[4 * i + 4] - grbuf[4 * i + 3];
      co[2 + 2 * i] := -(grbuf[4 * i + 3] + grbuf[4 * i + 4]);
    end;
    ma_mp3_l3_dct3_9(@co[0]);
    ma_mp3_l3_dct3_9(@si[0]);
    si[1] := -si[1];
    si[3] := -si[3];
    si[5] := -si[5];
    si[7] := -si[7];
    for i := 0 to 8 do
    begin
      ovl := overlap[i];
      sum := co[i] * ma_mp3_g_twid9[9 + i] + si[i] * ma_mp3_g_twid9[i];
      overlap[i] := co[i] * ma_mp3_g_twid9[i] - si[i] * ma_mp3_g_twid9[9 + i];
      grbuf[i] := ovl * window[i] - sum * window[9 + i];
      grbuf[17 - i] := ovl * window[9 + i] + sum * window[i];
    end;
    Inc(grbuf, 18);
    Inc(overlap, 9);
  end;
end;

procedure ma_mp3_l3_idct3 (x0, x1, x2: Single; dst: PSingle);
var
  m1, a1: Single;
begin
  m1 := x1 * 0.86602540;
  a1 := x0 - x2 * 0.5;
  dst[1] := x0 + x2;
  dst[0] := a1 + m1;
  dst[2] := a1 - m1;
end;

procedure ma_mp3_l3_imdct12 (x, dst, overlap: PSingle);
var
  co, si: array [0 .. 2] of Single;
  i: Integer;
  ovl, sum: Single;
begin
  ma_mp3_l3_idct3(-x[0], x[6] + x[3], x[12] + x[9], @co[0]);
  ma_mp3_l3_idct3(x[15], x[12] - x[9], x[6] - x[3], @si[0]);
  si[1] := -si[1];
  for i := 0 to 2 do
  begin
    ovl := overlap[i];
    sum := co[i] * ma_mp3_g_twid3[3 + i] + si[i] * ma_mp3_g_twid3[i];
    overlap[i] := co[i] * ma_mp3_g_twid3[i] - si[i] * ma_mp3_g_twid3[3 + i];
    dst[i] := ovl * ma_mp3_g_twid3[2 - i] - sum * ma_mp3_g_twid3[5 - i];
    dst[5 - i] := ovl * ma_mp3_g_twid3[5 - i] + sum * ma_mp3_g_twid3[2 - i];
  end;
end;

procedure ma_mp3_l3_imdct_short (grbuf, overlap: PSingle; nbands: Integer);
var
  tmp: array [0 .. 17] of Single;
begin
  while nbands > 0 do
  begin
    Move(grbuf[0], tmp[0], SizeOf(tmp));
    Move(overlap[0], grbuf[0], 6 * SizeOf(Single));
    ma_mp3_l3_imdct12(@tmp[0], grbuf + 6, overlap + 6);
    ma_mp3_l3_imdct12(@tmp[1], grbuf + 12, overlap + 6);
    ma_mp3_l3_imdct12(@tmp[2], overlap, overlap + 6);
    Inc(overlap, 9);
    Inc(grbuf, 18);
    Dec(nbands);
  end;
end;

procedure ma_mp3_l3_change_sign (grbuf: PSingle);
var
  b, i: Integer;
begin
  Inc(grbuf, 18);
  b := 0;
  while b < 32 do
  begin
    i := 1;
    while i < 18 do
    begin
      grbuf[i] := -grbuf[i];
      Inc(i, 2);
    end;
    Inc(grbuf, 36);
    Inc(b, 2);
  end;
end;

procedure ma_mp3_l3_imdct_gr (grbuf, overlap: PSingle; block_type, n_long_bands: Cardinal);
var
  window: PSingle;
begin
  if n_long_bands <> 0 then
  begin
    ma_mp3_l3_imdct36(grbuf, overlap, @ma_mp3_g_mdct_window[0], Integer(n_long_bands));
    Inc(grbuf, 18 * Integer(n_long_bands));
    Inc(overlap, 9 * Integer(n_long_bands));
  end;
  if block_type = ma_mp3_short_block_type then
    ma_mp3_l3_imdct_short(grbuf, overlap, 32 - Integer(n_long_bands))
  else
  begin
    if block_type = ma_mp3_stop_block_type then
      window := @ma_mp3_g_mdct_window[18]
    else
      window := @ma_mp3_g_mdct_window[0];
    ma_mp3_l3_imdct36(grbuf, overlap, window, 32 - Integer(n_long_bands));
  end;
end;

procedure ma_mp3_l3_save_reservoir (h: PmaMp3State; s: PmaMp3Scratch);
var
  pos, remains: Integer;
begin
  pos := (s^.Bs.Pos + 7) div 8;
  remains := s^.Bs.Limit div 8 - pos;
  if remains > ma_mp3_max_bitreservoir_bytes then
  begin
    Inc(pos, remains - ma_mp3_max_bitreservoir_bytes);
    remains := ma_mp3_max_bitreservoir_bytes;
  end;
  if remains > 0 then
    Move(s^.MainData[pos], h^.ReservBuf[0], remains);
  h^.Reserv := remains;
end;

function ma_mp3_l3_restore_reservoir (h: PmaMp3State; bs: PmaMp3Bitstream;
  s: PmaMp3Scratch; main_data_begin: Integer): Boolean;
var
  frameBytes, bytesHave, from: Integer;
begin
  frameBytes := (bs^.Limit - bs^.Pos) div 8;
  bytesHave := h^.Reserv;
  if bytesHave > main_data_begin then
    bytesHave := main_data_begin;
  from := h^.Reserv - main_data_begin;
  if from < 0 then
    from := 0;
  if bytesHave > 0 then
    Move(h^.ReservBuf[from], s^.MainData[0], bytesHave);
  Move(bs^.Buf[bs^.Pos div 8], s^.MainData[bytesHave], frameBytes);
  ma_mp3_bs_init(@s^.Bs, @s^.MainData[0], bytesHave + frameBytes);
  Result := h^.Reserv >= main_data_begin;
end;

procedure ma_mp3_l3_decode (h: PmaMp3State; s: PmaMp3Scratch;
  gr_info: PmaMp3GrInfo; nch: Integer);
var
  ch: Integer;
  layer3gr_limit, aa_bands, n_long_bands: Integer;
  gr: PmaMp3GrInfo;
begin
  for ch := 0 to nch - 1 do
  begin
    layer3gr_limit := s^.Bs.Pos + gr_info[ch].Part23Length;
    ma_mp3_l3_decode_scalefactors(@h^.Header[0], @s^.IstPos[ch, 0], @s^.Bs, gr_info + ch, @s^.Scf[0], ch);
    ma_mp3_l3_huffman(@s^.Grbuf[ch, 0], @s^.Bs, gr_info + ch, @s^.Scf[0], layer3gr_limit);
  end;
  if ma_mp3_hdr_test_i_stereo(@h^.Header[0]) then
    ma_mp3_l3_intensity_stereo(@s^.Grbuf[0, 0], @s^.IstPos[1, 0], gr_info, @h^.Header[0])
  else if ma_mp3_hdr_is_ms_stereo(@h^.Header[0]) then
    ma_mp3_l3_midside_stereo(@s^.Grbuf[0, 0], 576);

  gr := gr_info;
  for ch := 0 to nch - 1 do
  begin
    aa_bands := 31;
    n_long_bands := 0;
    if gr^.MixedBlockFlag <> 0 then
      n_long_bands := 2;
    if ma_mp3_hdr_get_my_sample_rate(@h^.Header[0]) = 2 then
      n_long_bands := n_long_bands shl 1;
    if gr^.NShortSfb <> 0 then
    begin
      aa_bands := n_long_bands - 1;
      ma_mp3_l3_reorder(@s^.Grbuf[ch, n_long_bands * 18], @s^.Syn[0, 0],
        gr^.SfbTab + gr^.NLongSfb);
    end;
    ma_mp3_l3_antialias(@s^.Grbuf[ch, 0], aa_bands);
    ma_mp3_l3_imdct_gr(@s^.Grbuf[ch, 0], @h^.MdctOverlap[ch, 0], gr^.BlockType, Cardinal(n_long_bands));
    ma_mp3_l3_change_sign(@s^.Grbuf[ch, 0]);
    Inc(gr);
  end;
end;

{ ---------------------------------------------------------------------- }
{ Synthesis filterbank                                                   }
{ ---------------------------------------------------------------------- }

procedure ma_mp3d_dct_ii (grbuf: PSingle; n: Integer);
var
  k, i: Integer;
  t: array [0 .. 3, 0 .. 7] of Single;
  y: PSingle;
  x0, x1, x2, x3, x4, x5, x6, x7, xt: Single;
  s0, s1, s2, s3: Single;
begin
  for k := 0 to n - 1 do
  begin
    y := grbuf + k;
    { Stage 1: 32 inputs folded into four vectors of eight. }
    for i := 0 to 7 do
    begin
      x0 := y[i * 18];
      x1 := y[(15 - i) * 18];
      x2 := y[(16 + i) * 18];
      x3 := y[(31 - i) * 18];
      s0 := x0 + x3;
      s1 := x1 + x2;
      s2 := (x1 - x2) * ma_mp3_g_sec[3 * i + 0];
      s3 := (x0 - x3) * ma_mp3_g_sec[3 * i + 1];
      t[0, i] := s0 + s1;
      t[1, i] := (s0 - s1) * ma_mp3_g_sec[3 * i + 2];
      t[2, i] := s3 + s2;
      t[3, i] := (s3 - s2) * ma_mp3_g_sec[3 * i + 2];
    end;
    { Stage 2: eight point butterfly on each of the four vectors. }
    for i := 0 to 3 do
    begin
      x0 := t[i, 0]; x1 := t[i, 1]; x2 := t[i, 2]; x3 := t[i, 3];
      x4 := t[i, 4]; x5 := t[i, 5]; x6 := t[i, 6]; x7 := t[i, 7];
      xt := x0 - x7; x0 := x0 + x7;
      x7 := x1 - x6; x1 := x1 + x6;
      x6 := x2 - x5; x2 := x2 + x5;
      x5 := x3 - x4; x3 := x3 + x4;
      x4 := x0 - x3; x0 := x0 + x3;
      x3 := x1 - x2; x1 := x1 + x2;
      t[i, 0] := x0 + x1;
      t[i, 4] := (x0 - x1) * 0.70710677;
      x5 := x5 + x6;
      x6 := (x6 + x7) * 0.70710677;
      x7 := x7 + xt;
      x3 := (x3 + x4) * 0.70710677;
      x5 := x5 - x7 * 0.198912367;
      x7 := x7 + x5 * 0.382683432;
      x5 := x5 - x7 * 0.198912367;
      x0 := xt - x6;
      xt := xt + x6;
      t[i, 1] := (xt + x7) * 0.50979561;
      t[i, 2] := (x4 + x3) * 0.54119611;
      t[i, 3] := (x0 - x5) * 0.60134488;
      t[i, 5] := (x0 + x5) * 0.89997619;
      t[i, 6] := (x4 - x3) * 1.30656302;
      t[i, 7] := (xt - x7) * 2.56291556;
    end;
    { Stage 3: interleave back into the 32 output rows. }
    for i := 0 to 6 do
    begin
      y[0 * 18] := t[0, i];
      y[1 * 18] := t[2, i] + t[3, i] + t[3, i + 1];
      y[2 * 18] := t[1, i] + t[1, i + 1];
      y[3 * 18] := t[2, i + 1] + t[3, i] + t[3, i + 1];
      Inc(y, 4 * 18);
    end;
    y[0 * 18] := t[0, 7];
    y[1 * 18] := t[2, 7] + t[3, 7];
    y[2 * 18] := t[1, 7];
    y[3 * 18] := t[3, 7];
  end;
end;

function ma_mp3d_scale_pcm (sample: Single): Single; inline;
begin
  Result := sample * (1.0 / 32768.0);
end;

procedure ma_mp3d_synth_pair (pcm: PSingle; nch: Integer; z: PSingle);
var
  a: Single;
begin
  a := (z[14 * 64] - z[0]) * 29;
  a := a + (z[1 * 64] + z[13 * 64]) * 213;
  a := a + (z[12 * 64] - z[2 * 64]) * 459;
  a := a + (z[3 * 64] + z[11 * 64]) * 2037;
  a := a + (z[10 * 64] - z[4 * 64]) * 5153;
  a := a + (z[5 * 64] + z[9 * 64]) * 6574;
  a := a + (z[8 * 64] - z[6 * 64]) * 37489;
  a := a + z[7 * 64] * 75038;
  pcm[0] := ma_mp3d_scale_pcm(a);
  Inc(z, 2);
  a := z[14 * 64] * 104;
  a := a + z[12 * 64] * 1567;
  a := a + z[10 * 64] * 9727;
  a := a + z[8 * 64] * 64019;
  a := a + z[6 * 64] * -9975;
  a := a + z[4 * 64] * -45;
  a := a + z[2 * 64] * 146;
  a := a + z[0 * 64] * -5;
  pcm[16 * nch] := ma_mp3d_scale_pcm(a);
end;

procedure ma_mp3d_synth (xl: PSingle; dstl: PSingle; nch: Integer; lins: PSingle);
var
  i, j, k: Integer;
  xr: PSingle;
  dstr: PSingle;
  zlin: PSingle;
  w: PSingle;
  w0, w1: Single;
  vz, vy: PSingle;
  a, b: array [0 .. 3] of Single;
begin
  xr := xl + 576 * (nch - 1);
  dstr := dstl + (nch - 1);
  zlin := lins + 15 * 64;
  w := @ma_mp3_g_win[0];

  zlin[4 * 15] := xl[18 * 16];
  zlin[4 * 15 + 1] := xr[18 * 16];
  zlin[4 * 15 + 2] := xl[0];
  zlin[4 * 15 + 3] := xr[0];
  zlin[4 * 31] := xl[1 + 18 * 16];
  zlin[4 * 31 + 1] := xr[1 + 18 * 16];
  zlin[4 * 31 + 2] := xl[1];
  zlin[4 * 31 + 3] := xr[1];

  ma_mp3d_synth_pair(dstr, nch, lins + 4 * 15 + 1);
  ma_mp3d_synth_pair(dstr + 32 * nch, nch, lins + 4 * 15 + 64 + 1);
  ma_mp3d_synth_pair(dstl, nch, lins + 4 * 15);
  ma_mp3d_synth_pair(dstl + 32 * nch, nch, lins + 4 * 15 + 64);

  for i := 14 downto 0 do
  begin
    zlin[4 * i] := xl[18 * (31 - i)];
    zlin[4 * i + 1] := xr[18 * (31 - i)];
    zlin[4 * i + 2] := xl[1 + 18 * (31 - i)];
    zlin[4 * i + 3] := xr[1 + 18 * (31 - i)];
    zlin[4 * (i + 16)] := xl[1 + 18 * (1 + i)];
    zlin[4 * (i + 16) + 1] := xr[1 + 18 * (1 + i)];
    zlin[4 * (i - 16) + 2] := xl[18 * (1 + i)];
    zlin[4 * (i - 16) + 3] := xr[18 * (1 + i)];

    for k := 0 to 7 do
    begin
      w0 := w^;
      Inc(w);
      w1 := w^;
      Inc(w);
      vz := zlin + (4 * i - k * 64);
      vy := zlin + (4 * i - (15 - k) * 64);
      if k = 0 then
      begin
        for j := 0 to 3 do
        begin
          b[j] := vz[j] * w1 + vy[j] * w0;
          a[j] := vz[j] * w0 - vy[j] * w1;
        end;
      end
      else if (k and 1) = 1 then
      begin
        { S2: the sign of the a[] accumulation flips compared with S1. }
        for j := 0 to 3 do
        begin
          b[j] := b[j] + (vz[j] * w1 + vy[j] * w0);
          a[j] := a[j] + (vy[j] * w1 - vz[j] * w0);
        end;
      end
      else
      begin
        { S1 }
        for j := 0 to 3 do
        begin
          b[j] := b[j] + (vz[j] * w1 + vy[j] * w0);
          a[j] := a[j] + (vz[j] * w0 - vy[j] * w1);
        end;
      end;
    end;

    dstr[(15 - i) * nch] := ma_mp3d_scale_pcm(a[1]);
    dstr[(17 + i) * nch] := ma_mp3d_scale_pcm(b[1]);
    dstl[(15 - i) * nch] := ma_mp3d_scale_pcm(a[0]);
    dstl[(17 + i) * nch] := ma_mp3d_scale_pcm(b[0]);
    dstr[(47 - i) * nch] := ma_mp3d_scale_pcm(a[3]);
    dstr[(49 + i) * nch] := ma_mp3d_scale_pcm(b[3]);
    dstl[(47 - i) * nch] := ma_mp3d_scale_pcm(a[2]);
    dstl[(49 + i) * nch] := ma_mp3d_scale_pcm(b[2]);
  end;
end;

procedure ma_mp3d_synth_granule (qmf_state, grbuf: PSingle; nbands, nch: Integer;
  pcm: PSingle; lins: PSingle);
var
  i: Integer;
begin
  for i := 0 to nch - 1 do
    ma_mp3d_dct_ii(grbuf + 576 * i, nbands);
  Move(qmf_state[0], lins[0], SizeOf(Single) * 15 * 64);
  i := 0;
  while i < nbands do
  begin
    ma_mp3d_synth(grbuf + i, pcm + 32 * nch * i, nch, lins + i * 64);
    Inc(i, 2);
  end;
  if nch = 1 then
  begin
    i := 0;
    while i < 15 * 64 do
    begin
      qmf_state[i] := lins[nbands * 64 + i];
      Inc(i, 2);
    end;
  end
  else
    Move(lins[nbands * 64], qmf_state[0], SizeOf(Single) * 15 * 64);
end;

{ ---------------------------------------------------------------------- }
{ Layer I / II                                                           }
{ ---------------------------------------------------------------------- }

type
  TmaMp3L12SubbandAlloc = record
    TabOffset: Byte;
    CodeTabWidth: Byte;
    BandCount: Byte;
  end;
  PmaMp3L12SubbandAlloc = ^TmaMp3L12SubbandAlloc;

const
  ma_mp3_alloc_L1: array [0 .. 0] of TmaMp3L12SubbandAlloc =
    ((TabOffset: 76; CodeTabWidth: 4; BandCount: 32));
  ma_mp3_alloc_L2M2: array [0 .. 2] of TmaMp3L12SubbandAlloc =
    ((TabOffset: 60; CodeTabWidth: 4; BandCount: 4),
     (TabOffset: 44; CodeTabWidth: 3; BandCount: 7),
     (TabOffset: 44; CodeTabWidth: 2; BandCount: 19));
  ma_mp3_alloc_L2M1: array [0 .. 3] of TmaMp3L12SubbandAlloc =
    ((TabOffset: 0; CodeTabWidth: 4; BandCount: 3),
     (TabOffset: 16; CodeTabWidth: 4; BandCount: 8),
     (TabOffset: 32; CodeTabWidth: 3; BandCount: 12),
     (TabOffset: 40; CodeTabWidth: 2; BandCount: 7));
  ma_mp3_alloc_L2M1_lowrate: array [0 .. 1] of TmaMp3L12SubbandAlloc =
    ((TabOffset: 44; CodeTabWidth: 4; BandCount: 2),
     (TabOffset: 44; CodeTabWidth: 3; BandCount: 10));

function ma_mp3_l12_subband_alloc_table (hdr: PByte; sci: PmaMp3L12ScaleInfo): PmaMp3L12SubbandAlloc;
var
  mode, nbands, stereoBands, sampleRateIdx: Integer;
  kbps: Cardinal;
begin
  mode := ma_mp3_hdr_get_stereo_mode(hdr);
  if mode = ma_mp3_mode_mono then
    stereoBands := 0
  else if mode = ma_mp3_mode_joint_stereo then
    stereoBands := (ma_mp3_hdr_get_stereo_mode_ext(hdr) shl 2) + 4
  else
    stereoBands := 32;

  if ma_mp3_hdr_is_layer_1(hdr) then
  begin
    Result := @ma_mp3_alloc_L1[0];
    nbands := 32;
  end
  else if not ma_mp3_hdr_test_mpeg1(hdr) then
  begin
    Result := @ma_mp3_alloc_L2M2[0];
    nbands := 30;
  end
  else
  begin
    sampleRateIdx := ma_mp3_hdr_get_sample_rate(hdr);
    kbps := ma_mp3_hdr_bitrate_kbps(hdr);
    if mode <> ma_mp3_mode_mono then
      kbps := kbps shr 1;
    if kbps = 0 then
      kbps := 192;
    Result := @ma_mp3_alloc_L2M1[0];
    nbands := 27;
    if kbps < 56 then
    begin
      Result := @ma_mp3_alloc_L2M1_lowrate[0];
      if sampleRateIdx = 2 then
        nbands := 12
      else
        nbands := 8;
    end
    else if (kbps >= 96) and (sampleRateIdx <> 1) then
      nbands := 30;
  end;
  sci^.TotalBands := Byte(nbands);
  if stereoBands < nbands then
    sci^.StereoBands := Byte(stereoBands)
  else
    sci^.StereoBands := Byte(nbands);
end;

procedure ma_mp3_l12_read_scalefactors (bs: PmaMp3Bitstream; pba, scfcod: PByte;
  bands: Integer; scf: PSingle);
var
  i, m, ba, mask, b, shift: Integer;
  s: Single;
begin
  for i := 0 to bands - 1 do
  begin
    s := 0;
    ba := pba^;
    Inc(pba);
    if ba <> 0 then
      mask := 4 + ((19 shr scfcod[i]) and 3)
    else
      mask := 0;
    m := 4;
    while m <> 0 do
    begin
      if (mask and m) <> 0 then
      begin
        b := Integer(ma_mp3_bs_get_bits(bs, 6));
        shift := b div 3;
        if shift >= 32 then
          s := 0
        else
          s := ma_mp3_deq_L12[ba * 3 - 6 + (b mod 3)] * (1 shl 21 shr shift);
      end;
      scf^ := s;
      Inc(scf);
      m := m shr 1;
    end;
  end;
end;

procedure ma_mp3_l12_read_scale_info (hdr: PByte; bs: PmaMp3Bitstream; sci: PmaMp3L12ScaleInfo);
var
  alloc: PmaMp3L12SubbandAlloc;
  baCodeTab: PByte;
  i, k, baBits, ba: Integer;
begin
  alloc := ma_mp3_l12_subband_alloc_table(hdr, @sci);
  k := 0;
  baBits := 0;
  baCodeTab := @ma_mp3_bitalloc_code_tab[0];
  for i := 0 to sci.TotalBands - 1 do
  begin
    if i = k then
    begin
      Inc(k, alloc^.BandCount);
      baBits := alloc^.CodeTabWidth;
      baCodeTab := @ma_mp3_bitalloc_code_tab[alloc^.TabOffset];
      Inc(alloc);
    end;
    ba := baCodeTab[ma_mp3_bs_get_bits(bs, baBits)];
    sci.Bitalloc[2 * i] := Byte(ba);
    if i < sci.StereoBands then
      ba := baCodeTab[ma_mp3_bs_get_bits(bs, baBits)];
    if sci.StereoBands <> 0 then
      sci.Bitalloc[2 * i + 1] := Byte(ba)
    else
      sci.Bitalloc[2 * i + 1] := 0;
  end;
  for i := 0 to 2 * sci.TotalBands - 1 do
  begin
    if sci.Bitalloc[i] <> 0 then
    begin
      if ma_mp3_hdr_is_layer_1(hdr) then
        sci.Scfcod[i] := 2
      else
        sci.Scfcod[i] := Byte(ma_mp3_bs_get_bits(bs, 2));
    end
    else
      sci.Scfcod[i] := 6;
  end;
  ma_mp3_l12_read_scalefactors(bs, @sci.Bitalloc[0], @sci.Scfcod[0], sci.TotalBands * 2, @sci.Scf[0]);
  for i := sci.StereoBands to sci.TotalBands - 1 do
    sci.Bitalloc[2 * i + 1] := 0;
end;

function ma_mp3_l12_dequantize_granule (grbuf: PSingle; bs: PmaMp3Bitstream;
  sci: PmaMp3L12ScaleInfo; group_size: Integer): Integer;
var
  i, j, k, choff, ba, half, modv, iv: Integer;
  dst: PSingle;
  code: Cardinal;
begin
  choff := 576;
  for j := 0 to 3 do
  begin
    dst := grbuf + group_size * j;
    for i := 0 to 2 * sci.TotalBands - 1 do
    begin
      ba := sci.Bitalloc[i];
      if ba <> 0 then
      begin
        if ba < 17 then
        begin
          half := (1 shl (ba - 1)) - 1;
          for k := 0 to group_size - 1 do
          begin
            iv := Integer(ma_mp3_bs_get_bits(bs, ba)) - half;
            dst[k] := iv;
          end;
        end
        else
        begin
          modv := (2 shl (ba - 17)) + 1;
          code := ma_mp3_bs_get_bits(bs, modv + 2 - (modv shr 3));
          for k := 0 to group_size - 1 do
          begin
            iv := Integer(code mod Cardinal(modv)) - modv div 2;
            dst[k] := iv;
            code := code div Cardinal(modv);
          end;
        end;
      end;
      Inc(dst, choff);
      choff := 18 - choff;
    end;
  end;
  Result := group_size * 4;
end;

procedure ma_mp3_l12_apply_scf_384 (sci: PmaMp3L12ScaleInfo; scf, dst: PSingle);
var
  i, k: Integer;
begin
  Move(dst[sci.StereoBands * 18], dst[576 + sci.StereoBands * 18],
    NativeUInt(sci.TotalBands - sci.StereoBands) * 18 * SizeOf(Single));
  for i := 0 to sci.TotalBands - 1 do
  begin
    for k := 0 to 11 do
    begin
      dst[k + 0] := dst[k + 0] * scf[0];
      dst[k + 576] := dst[k + 576] * scf[3];
    end;
    Inc(dst, 18);
    Inc(scf, 6);
  end;
end;

{ ---------------------------------------------------------------------- }
{ Frame scanning and the frame decoder                                   }
{ ---------------------------------------------------------------------- }

function ma_mp3d_match_frame (hdr: PByte; mp3_bytes, frame_bytes: Integer): Boolean;
var
  i, nmatch: Integer;
begin
  i := 0;
  nmatch := 0;
  while nmatch < ma_mp3_max_frame_sync_matches do
  begin
    Inc(i, ma_mp3_hdr_frame_bytes(hdr + i, frame_bytes) + ma_mp3_hdr_padding(hdr + i));
    if i + ma_mp3_hdr_size > mp3_bytes then
      Exit(nmatch > 0);
    if not ma_mp3_hdr_compare(hdr, hdr + i) then
      Exit(False);
    Inc(nmatch);
  end;
  Result := True;
end;

function ma_mp3d_find_frame (mp3: PByte; mp3_bytes: Integer;
  free_format_bytes, ptr_frame_bytes: PInteger): Integer;
var
  i, k, frame_bytes, frame_and_padding, fb, nextfb: Integer;
begin
  i := 0;
  while i < mp3_bytes - ma_mp3_hdr_size do
  begin
    if ma_mp3_hdr_valid(mp3) then
    begin
      frame_bytes := ma_mp3_hdr_frame_bytes(mp3, free_format_bytes^);
      frame_and_padding := frame_bytes + ma_mp3_hdr_padding(mp3);
      k := ma_mp3_hdr_size;
      while (frame_bytes = 0) and (k < ma_mp3_max_free_format_frame_size) and
            (i + 2 * k < mp3_bytes - ma_mp3_hdr_size) do
      begin
        if ma_mp3_hdr_compare(mp3, mp3 + k) then
        begin
          fb := k - ma_mp3_hdr_padding(mp3);
          nextfb := fb + ma_mp3_hdr_padding(mp3 + k);
          if (i + k + nextfb + ma_mp3_hdr_size <= mp3_bytes) and
             ma_mp3_hdr_compare(mp3, mp3 + k + nextfb) then
          begin
            frame_and_padding := k;
            frame_bytes := fb;
            free_format_bytes^ := fb;
          end;
        end;
        Inc(k);
      end;
      if ((frame_bytes <> 0) and (i + frame_and_padding <= mp3_bytes) and
          ma_mp3d_match_frame(mp3, mp3_bytes - i, frame_bytes)) or
         ((i = 0) and (frame_and_padding = mp3_bytes)) then
      begin
        ptr_frame_bytes^ := frame_and_padding;
        Exit(i);
      end;
      free_format_bytes^ := 0;
    end;
    Inc(i);
    Inc(mp3);
  end;
  ptr_frame_bytes^ := 0;
  Result := mp3_bytes;
end;

function ma_mp3_state_size: NativeUInt;
begin
  Result := SizeOf(TmaMp3State);
end;

procedure ma_mp3_state_init (aState: Pointer);
begin
  FillChar(aState^, SizeOf(TmaMp3State), 0);
  PmaMp3State(aState)^.Header[0] := 0;
end;

function ma_mp3_decode_frame (aState: Pointer; aMp3: PByte; aMp3Bytes: Integer;
  aPcm: PSingle; out aInfo: ma_mp3_frame_info): Integer;
var
  dec: PmaMp3State;
  i, igr, frame_size, success, main_data_begin, layer: Integer;
  hdr: PByte;
  bsFrame: TmaMp3Bitstream;
  sci: TmaMp3L12ScaleInfo;
  pcm: PSingle;
begin
  dec := PmaMp3State(aState);
  i := 0;
  frame_size := 0;
  success := 1;
  aInfo.Layer := 0;
  aInfo.FrameBytes := 0;
  aInfo.Channels := 0;
  aInfo.SampleRate := 0;
  aInfo.BitrateKbps := 0;

  if (aMp3Bytes > 4) and (dec^.Header[0] = $FF) and ma_mp3_hdr_compare(@dec^.Header[0], aMp3) then
  begin
    frame_size := ma_mp3_hdr_frame_bytes(aMp3, dec^.FreeFormatBytes) + ma_mp3_hdr_padding(aMp3);
    if (frame_size <> aMp3Bytes) and
       ((frame_size + ma_mp3_hdr_size > aMp3Bytes) or
        (not ma_mp3_hdr_compare(aMp3, aMp3 + frame_size))) then
      frame_size := 0;
  end;
  if frame_size = 0 then
  begin
    FillChar(dec^, SizeOf(TmaMp3State), 0);
    i := ma_mp3d_find_frame(aMp3, aMp3Bytes, @dec^.FreeFormatBytes, @frame_size);
    if (frame_size = 0) or (i + frame_size > aMp3Bytes) then
    begin
      aInfo.FrameBytes := i;
      Exit(0);
    end;
  end;
  hdr := aMp3 + i;
  Move(hdr^, dec^.Header[0], ma_mp3_hdr_size);
  aInfo.FrameBytes := i + frame_size;
  if ma_mp3_hdr_is_mono(hdr) then
    aInfo.Channels := 1
  else
    aInfo.Channels := 2;
  aInfo.SampleRate := Integer(ma_mp3_hdr_sample_rate_hz(hdr));
  layer := 4 - ma_mp3_hdr_get_layer(hdr);
  aInfo.Layer := layer;
  aInfo.BitrateKbps := Integer(ma_mp3_hdr_bitrate_kbps(hdr));

  ma_mp3_bs_init(@bsFrame, hdr + ma_mp3_hdr_size, frame_size - ma_mp3_hdr_size);
  if ma_mp3_hdr_is_crc(hdr) then
    ma_mp3_bs_get_bits(@bsFrame, 16);

  if layer = 3 then
  begin
    main_data_begin := ma_mp3_l3_read_side_info(@bsFrame, @dec^.Scratch.GrInfo[0], hdr);
    if (main_data_begin < 0) or (bsFrame.Pos > bsFrame.Limit) then
    begin
      ma_mp3_state_init(dec);
      Exit(0);
    end;
    success := Ord(ma_mp3_l3_restore_reservoir(dec, @bsFrame, @dec^.Scratch, main_data_begin));
    if (success <> 0) and (aPcm <> nil) then
    begin
      pcm := aPcm;
      if ma_mp3_hdr_test_mpeg1(hdr) then
        igr := 2
      else
        igr := 1;
      i := 0;
      while i < igr do
      begin
        FillChar(dec^.Scratch.Grbuf[0, 0], 576 * 2 * SizeOf(Single), 0);
        ma_mp3_l3_decode(dec, @dec^.Scratch,
          @(dec^.Scratch.GrInfo[i * aInfo.Channels]), aInfo.Channels);
        ma_mp3d_synth_granule(@dec^.QmfState[0], @dec^.Scratch.Grbuf[0, 0], 18,
          aInfo.Channels, pcm, @dec^.Scratch.Syn[0, 0]);
        Inc(pcm, 576 * aInfo.Channels);
        Inc(i);
      end;
    end;
    ma_mp3_l3_save_reservoir(dec, @dec^.Scratch);
  end
  else
  begin
    if aPcm = nil then
      Exit(Integer(ma_mp3_hdr_frame_samples(hdr)));
    ma_mp3_l12_read_scale_info(hdr, @bsFrame, @sci);
    FillChar(dec^.Scratch.Grbuf[0, 0], 576 * 2 * SizeOf(Single), 0);
    i := 0;
    pcm := aPcm;
    for igr := 0 to 2 do
    begin
      Inc(i, ma_mp3_l12_dequantize_granule(@dec^.Scratch.Grbuf[0, i], @bsFrame, @sci, layer or 1));
      if i = 12 then
      begin
        i := 0;
        ma_mp3_l12_apply_scf_384(@sci, @sci.Scf[igr], @dec^.Scratch.Grbuf[0, 0]);
        ma_mp3d_synth_granule(@dec^.QmfState[0], @dec^.Scratch.Grbuf[0, 0], 12,
          aInfo.Channels, pcm, @dec^.Scratch.Syn[0, 0]);
        FillChar(dec^.Scratch.Grbuf[0, 0], 576 * 2 * SizeOf(Single), 0);
        Inc(pcm, 384 * aInfo.Channels);
      end;
      if bsFrame.Pos > bsFrame.Limit then
      begin
        ma_mp3_state_init(dec);
        Exit(0);
      end;
    end;
  end;
  Result := success * Integer(ma_mp3_hdr_frame_samples(@dec^.Header[0]));
end;

{ ---------------------------------------------------------------------- }
{ Container level decoder                                                }
{ ---------------------------------------------------------------------- }

function ma_mp3_read_be32 (p: PByte): Cardinal; inline;
begin
  Result := (Cardinal(p[0]) shl 24) or (Cardinal(p[1]) shl 16) or
            (Cardinal(p[2]) shl 8) or Cardinal(p[3]);
end;

function ma_mp3_synchsafe32 (p: PByte): Cardinal; inline;
begin
  Result := (Cardinal(p[0] and $7F) shl 21) or (Cardinal(p[1] and $7F) shl 14) or
            (Cardinal(p[2] and $7F) shl 7) or Cardinal(p[3] and $7F);
end;

destructor TmaMp3Decoder.Destroy;
begin
  SetLength(FPcm, 0);
  SetLength(FData, 0);
  inherited Destroy;
end;

class function TmaMp3Decoder.InitFile (const aPath: string; out aDecoder: TmaMp3Decoder): ma_result;
var
  bytes: TBytes;
  fs: TFileStream;
begin
  aDecoder := nil;
  if not FileExists(aPath) then
    Exit(MA_INVALID_FILE);
  try
    fs := TFileStream.Create(aPath, fmOpenRead or fmShareDenyNone);
    try
      SetLength(bytes, fs.Size);
      if Length(bytes) > 0 then
        fs.ReadBuffer(bytes[0], Length(bytes));
    finally
      fs.Free;
    end;
  except
    Exit(MA_IO_ERROR);
  end;
  if Length(bytes) < 4 then
    Exit(MA_INVALID_FILE);
  aDecoder := TmaMp3Decoder.Create;
  aDecoder.FData := bytes;
  aDecoder.DecodeAll;
  if aDecoder.FPcmFrames = 0 then
  begin
    FreeAndNil(aDecoder);
    Exit(MA_INVALID_FILE);
  end;
  Result := MA_SUCCESS;
end;

class function TmaMp3Decoder.InitMemory (aData: Pointer; aSize: NativeUInt; out aDecoder: TmaMp3Decoder): ma_result;
begin
  aDecoder := nil;
  if (aData = nil) or (aSize < 4) then
    Exit(MA_INVALID_FILE);
  aDecoder := TmaMp3Decoder.Create;
  SetLength(aDecoder.FData, aSize);
  Move(aData^, aDecoder.FData[0], aSize);
  aDecoder.DecodeAll;
  if aDecoder.FPcmFrames = 0 then
  begin
    FreeAndNil(aDecoder);
    Exit(MA_INVALID_FILE);
  end;
  Result := MA_SUCCESS;
end;

procedure TmaMp3Decoder.ParseXing (aFrameOffset, aFrameBytes: Integer;
  aChannelCount, aSampleRate, aLayer: Integer; out aFrames: ma_uint32);
var
  sideInfo, offset, i, p, dataLen: Integer;
  flags: Cardinal;
begin
  aFrames := 0;
  FDelay := 0;
  FPadding := 0;
  FHasGapless := False;
  if aLayer <> 3 then
    Exit;

  if ma_mp3_hdr_test_mpeg1(@FData[aFrameOffset]) then
  begin
    if aChannelCount = 1 then
      sideInfo := 17
    else
      sideInfo := 32;
  end
  else
  begin
    if aChannelCount = 1 then
      sideInfo := 9
    else
      sideInfo := 17;
  end;
  offset := aFrameOffset + 4 + sideInfo;
  if ma_mp3_hdr_is_crc(@FData[aFrameOffset]) then
    Inc(offset, 2);
  dataLen := Length(FData);
  if offset + 8 > dataLen then
    Exit;
  if not (((FData[offset] = Ord('X')) and (FData[offset + 1] = Ord('i')) and
           (FData[offset + 2] = Ord('n')) and (FData[offset + 3] = Ord('g'))) or
          ((FData[offset] = Ord('I')) and (FData[offset + 1] = Ord('n')) and
           (FData[offset + 2] = Ord('f')) and (FData[offset + 3] = Ord('o')))) then
    Exit;

  flags := ma_mp3_read_be32(@FData[offset + 4]);
  p := offset + 8;
  if (flags and 1) <> 0 then
  begin
    if p + 4 > dataLen then Exit;
    aFrames := ma_mp3_read_be32(@FData[p]);
    Inc(p, 4);
  end;
  if (flags and 2) <> 0 then
    Inc(p, 4);
  if (flags and 4) <> 0 then
    Inc(p, 100);
  if (flags and 8) <> 0 then
    Inc(p, 4);
  FHasGapless := True;

  { LAME style encoder string; its bytes 21..23 hold delay (12 bits) and
    padding (12 bits), both counted in PCM frames. }
  i := p;
  while i + 24 < dataLen do
  begin
    if (FData[i] = Ord('L')) and (FData[i + 1] = Ord('A')) and
       (FData[i + 2] = Ord('M')) and (FData[i + 3] = Ord('E')) then
    begin
      FDelay := ((Cardinal(FData[i + 21]) shl 4) or Cardinal(FData[i + 22] shr 4)) + 529; { 529 = decoder queue delay }
      FPadding := (Cardinal(FData[i + 22] and $0F) shl 8) or Cardinal(FData[i + 23]);
      { The tag measures the end padding from the end of the decoder's own 529
        frame queue, so moving the start by 529 has to move the end back by the
        same amount to keep the total length. }
      if FPadding > 529 then
        FPadding := FPadding - 529;
      Break;
    end;
    Inc(i);
  end;
end;

procedure TmaMp3Decoder.ApplyGapless;
var
  total, keep, sampleCount: ma_uint64;
begin
  if (FDelay = 0) and (FPadding = 0) then
    Exit;
  total := FPcmFrames;
  if FDelay >= total then
    Exit;
  keep := total - ma_uint64(FDelay);
  if ma_uint64(FPadding) < keep then
    keep := keep - ma_uint64(FPadding)
  else
    keep := 0;
  sampleCount := keep * FChannels;
  if sampleCount = 0 then
  begin
    FPcmFrames := 0;
    Exit;
  end;
  if FDelay > 0 then
    Move(FPcm[Integer(FDelay) * Integer(FChannels)], FPcm[0], NativeUInt(sampleCount) * SizeOf(Single));
  FPcmFrames := keep;
  if sampleCount < ma_uint64(Length(FPcm)) then
    SetLength(FPcm, NativeInt(sampleCount));
end;

procedure TmaMp3Decoder.DecodeAll;
var
  state: Pointer;
  pos, dataLen, start, frameCount, channels, rate, i: Integer;
  info: ma_mp3_frame_info;
  pcmBuf: array [0 .. ma_mp3_max_samples_per_frame - 1] of Single;
  capacity, used, chunk: ma_uint64;
  firstFrame, skipFrame: Boolean;
  xingFrames: ma_uint32;
  firstOffset, firstBytes: Integer;
begin
  dataLen := Length(FData);
  start := 0;
  { ID3v2 tag in front of the first frame. }
  if (dataLen > 10) and (FData[0] = Ord('I')) and (FData[1] = Ord('D')) and (FData[2] = Ord('3')) then
  begin
    start := 10 + Integer(ma_mp3_synchsafe32(@FData[6]));
    if (FData[5] and $10) <> 0 then
      Inc(start, 10);
    if start > dataLen then
      start := 0;
  end;

  state := AllocMem(ma_mp3_state_size);
  try
    ma_mp3_state_init(state);
    pos := start;
    used := 0;
    capacity := 0;
    firstFrame := True;
    skipFrame := False;
    channels := 0;
    rate := 0;
    firstOffset := 0;
    firstBytes := 0;
    xingFrames := 0;

    while pos + 4 <= dataLen do
    begin
      frameCount := ma_mp3_decode_frame(state, @FData[pos], dataLen - pos, @pcmBuf[0], info);
      {$IFDEF MA_MP3_TRACE}
      WriteLn(Format('  mp3 pos=%d frames=%d bytes=%d ch=%d', [pos, frameCount, info.FrameBytes, info.Channels]));
      {$ENDIF}
      { frameCount = 0 with a non zero frame size is a valid frame whose audio
        depends on a reservoir we do not have yet (the first frames do this);
        it still consumes input. }
      if (frameCount < 0) or (info.FrameBytes <= 0) then
        Break;
      if channels = 0 then
      begin
        channels := info.Channels;
        rate := info.SampleRate;
        FChannels := ma_uint32(channels);
        FSampleRate := ma_uint32(rate);
      end;
      if frameCount = 0 then
      begin
        if firstFrame then
        begin
          ParseXing(pos, info.FrameBytes, info.Channels, info.SampleRate, info.Layer, xingFrames);
          skipFrame := FHasGapless;
        end;
        Inc(pos, info.FrameBytes);
        firstFrame := False;
        Continue;
      end;
      if firstFrame then
      begin
        firstOffset := pos;
        firstBytes := info.FrameBytes;
        ParseXing(firstOffset, firstBytes, info.Channels, info.SampleRate, info.Layer, xingFrames);
        { The Xing/Info frame carries metadata only, its audio is silence. }
        skipFrame := FHasGapless;
        firstFrame := False;
      end
      else
        skipFrame := False;
      if not skipFrame then
      begin
        chunk := ma_uint64(frameCount) * ma_uint64(channels);
        if used + chunk > capacity then
        begin
          if capacity = 0 then
            capacity := 65536
          else
            while capacity < used + chunk do
              capacity := capacity * 2;
          SetLength(FPcm, capacity);
        end;
        for i := 0 to Integer(chunk) - 1 do
          FPcm[used + ma_uint64(i)] := pcmBuf[i];
        Inc(used, chunk);
      end;
      Inc(pos, info.FrameBytes);
    end;

    FPcmFrames := used div ma_uint64(Max(channels, 1));
    {$IFDEF MA_MP3_TRACE}
    WriteLn(Format('  mp3 loop done used=%d frames=%d ch=%d gapless=%s delay=%d padding=%d',
      [used, FPcmFrames, channels, BoolToStr(FHasGapless, True), FDelay, FPadding]));
    {$ENDIF}
    if Length(FPcm) > used then
      SetLength(FPcm, used);
    if FHasGapless then
      ApplyGapless;
    FCursor := 0;
  finally
    FreeMem(state);
  end;
end;

function TmaMp3Decoder.ReadPcmFrames (aDst: PSingle; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
var
  available, count: ma_uint64;
begin
  aFramesRead := 0;
  {$IFDEF MA_MP3_TRACE}
  WriteLn(Format('  mp3 read enter dst=%p frames=%d ch=%d len=%d cursor=%d',
    [Pointer(aDst), aFrameCount, FChannels, Length(FPcm), FCursor]));
  Flush(Output);
  {$ENDIF}
  if (aDst = nil) or (FChannels = 0) then
    Exit(MA_INVALID_ARGS);
  if FCursor >= FPcmFrames then
    Exit(MA_AT_END);
  available := FPcmFrames - FCursor;
  if aFrameCount < available then
    count := aFrameCount
  else
    count := available;
  if count > 0 then
  begin
    {$IFDEF MA_MP3_TRACE}
    WriteLn(Format('  mp3 read cursor=%d count=%d len=%d', [FCursor, count, Length(FPcm)]));
    Flush(Output);
    {$ENDIF}
    Move(FPcm[Integer(FCursor) * Integer(FChannels)], aDst[0], NativeUInt(count) * FChannels * SizeOf(Single));
  end;
  Inc(FCursor, count);
  aFramesRead := count;
  if FCursor >= FPcmFrames then
    Result := MA_AT_END
  else
    Result := MA_SUCCESS;
end;

function TmaMp3Decoder.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  if aFrameIndex > FPcmFrames then
    Exit(MA_INVALID_ARGS);
  FCursor := aFrameIndex;
  Result := MA_SUCCESS;
end;

{ ---------------------------------------------------------------------- }
{ PcmSource adapter                                                       }
{ ---------------------------------------------------------------------- }

constructor TMp3Reader.CreateFile (const aPath: string);
var
  res: ma_result;
begin
  inherited Create;
  res := TmaMp3Decoder.InitFile(aPath, FDecoder);
  if res <> MA_SUCCESS then
    raise Exception.Create('MP3: cannot open ' + aPath);
end;

constructor TMp3Reader.CreateMemory (aData: Pointer; aSize: NativeUInt);
var
  res: ma_result;
begin
  inherited Create;
  res := TmaMp3Decoder.InitMemory(aData, aSize, FDecoder);
  if res <> MA_SUCCESS then
    raise Exception.Create('MP3: cannot open memory buffer');
end;

constructor TMp3Reader.CreateStream (aStream: TStream);
var
  bytes: TBytes;
  res: ma_result;
  size: Int64;
begin
  inherited Create;
  if aStream = nil then
    raise Exception.Create('MP3: nil stream');
  size := aStream.Size;
  if size < 4 then
    raise Exception.Create('MP3: stream too short');
  SetLength(bytes, size);
  aStream.Position := 0;
  if aStream.Read(bytes[0], size) <> size then
    raise Exception.Create('MP3: short read');
  res := TmaMp3Decoder.InitMemory(@bytes[0], NativeUInt(size), FDecoder);
  if res <> MA_SUCCESS then
    raise Exception.Create('MP3: cannot decode stream');
end;

destructor TMp3Reader.Destroy;
begin
  FDecoder.Free;
  inherited;
end;

function TMp3Reader.ReadPcmFrames (aDst: Pointer; aFrameCount: ma_uint64;
  out aFramesRead: ma_uint64): ma_result;
begin
  Result := FDecoder.ReadPcmFrames(PSingle(aDst), aFrameCount, aFramesRead);
end;

function TMp3Reader.SeekToPcmFrame (aFrameIndex: ma_uint64): ma_result;
begin
  Result := FDecoder.SeekToPcmFrame(aFrameIndex);
end;

function TMp3Reader.NativeFormat: ma_format;
begin
  Result := ma_format_f32;
end;

function TMp3Reader.NativeChannels: ma_uint32;
begin
  Result := FDecoder.Channels;
end;

function TMp3Reader.NativeSampleRate: ma_uint32;
begin
  Result := FDecoder.SampleRate;
end;

function TMp3Reader.LengthInPcmFrames: ma_uint64;
begin
  Result := FDecoder.LengthInPcmFrames;
end;

function TMp3Reader.CursorInPcmFrames: ma_uint64;
begin
  Result := FDecoder.CursorInPcmFrames;
end;

function ma_mp3_detect (aStream: TStream): Boolean;
var
  buf: TBytes;
  save, n, i, fb: Integer;
begin
  Result := False;
  if aStream = nil then
    Exit;
  save := aStream.Position;
  try
    SetLength(buf, 65536);
    aStream.Position := 0;
    n := aStream.Read(buf[0], Length(buf));
  finally
    aStream.Position := save;
  end;
  if n < 4 then
    Exit;

  i := 0;
  if (buf[0] = Ord('I')) and (buf[1] = Ord('D')) and (buf[2] = Ord('3')) and (n > 10) then
  begin
    i := 10 + Integer(ma_mp3_synchsafe32(@buf[6]));
    if (buf[5] and $10) <> 0 then
      Inc(i, 10);
    if i >= n then
      Exit;
  end;

  while i + 4 <= n do
  begin
    if (buf[i] = $FF) and ma_mp3_hdr_valid(@buf[i]) then
    begin
      fb := ma_mp3_hdr_frame_bytes(@buf[i], 0);
      if fb >= 4 then
      begin
        if i + fb + 4 <= n then
        begin
          { Two consecutive headers of the same stream: strong evidence. }
          if ma_mp3_hdr_compare(@buf[i], @buf[i + fb]) then
            Exit(True);
        end
        else
          Exit(True); { Header found but the probe window ends here. }
      end;
    end;
    Inc(i);
  end;
end;

{ ---------------------------------------------------------------------- }
{ Container-facing MP3 helpers and encoder wrapper                        }
{ ---------------------------------------------------------------------- }

function Mp3SliceBytes (const aData: TBytes; aStart, aCount: Integer): TBytes;
var
  i: Integer;
begin
  Result := nil;
  if (aStart < 0) or (aCount <= 0) or (aStart + aCount > Length(aData)) then
    Exit;
  SetLength(Result, aCount);
  for i := 0 to aCount - 1 do
    Result[i] := aData[aStart + i];
end;

function ma_mp3_parse_header_bytes (const aHeader: TBytes;
  out aSampleRate, aChannels, aBitrateKbps, aFrameBytes: Integer): Boolean;
const
  Bitrates: array [0 .. 15] of Integer =
    (0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0);
  SampleRates: array [0 .. 2] of Integer = (44100, 48000, 32000);
var
  b0, b1, b2, b3, ver, layer, brIdx, srIdx, pad, chMode: Integer;
begin
  Result := False;
  aSampleRate := 0;
  aChannels := 0;
  aBitrateKbps := 0;
  aFrameBytes := 0;
  if Length(aHeader) < 4 then
    Exit;
  b0 := aHeader[0];
  b1 := aHeader[1];
  b2 := aHeader[2];
  b3 := aHeader[3];
  if (b0 <> $FF) or ((b1 and $E0) <> $E0) then
    Exit;
  ver := (b1 shr 3) and 3;
  layer := (b1 shr 1) and 3;
  brIdx := (b2 shr 4) and 15;
  srIdx := (b2 shr 2) and 3;
  pad := (b2 shr 1) and 1;
  chMode := (b3 shr 6) and 3;
  if (ver <> 3) or (layer <> 1) then
    Exit;
  if (brIdx = 0) or (brIdx = 15) or (srIdx > 2) then
    Exit;
  aSampleRate := SampleRates[srIdx];
  aBitrateKbps := Bitrates[brIdx];
  if chMode = 3 then
    aChannels := 1
  else
    aChannels := 2;
  aFrameBytes := (144 * aBitrateKbps * 1000) div aSampleRate + pad;
  Result := (aFrameBytes >= 4) and (aBitrateKbps > 0) and (aSampleRate > 0);
end;

function ma_mp3_parse_frames (const aData: TBytes;
  out aFrames: TmaBytesArray; out aInfo: TmaMp3StreamInfo): Boolean;
var
  p, n, sz, sr, ch, br, frameLen, frameCount, firstSr, firstCh: Integer;
  hdr: TBytes;
begin
  Result := False;
  aFrames := nil;
  FillChar(aInfo, SizeOf(aInfo), 0);
  n := Length(aData);
  if n < 4 then
    Exit;
  p := 0;
  if (n >= 10) and (aData[0] = $49) and (aData[1] = $44) and
    (aData[2] = $33) then
    begin
      sz := ((LongWord(aData[6]) and $7F) shl 21) or
        ((LongWord(aData[7]) and $7F) shl 14) or
        ((LongWord(aData[8]) and $7F) shl 7) or
        (LongWord(aData[9]) and $7F);
      p := 10 + Integer(sz);
      if p >= n then
        Exit;
    end;
  firstSr := 0;
  firstCh := 0;
  frameCount := 0;
  while p + 4 <= n do
    begin
      if (aData[p] = $54) and (p + 3 < n) and (aData[p + 1] = $41) and
        (aData[p + 2] = $47) then
        Break; { trailing ID3v1 tag }
      hdr := Mp3SliceBytes(aData, p, 4);
      if not ma_mp3_parse_header_bytes(hdr, sr, ch, br, frameLen) then
        begin
          if frameCount > 0 then
            Break
          else
            Exit;
        end;
      if p + frameLen > n then
        Break;
      if frameCount = 0 then
        begin
          firstSr := sr;
          firstCh := ch;
          aInfo.BitrateKbps := br;
        end
      else if (sr <> firstSr) or (ch <> firstCh) then
        Exit;
      SetLength(aFrames, frameCount + 1);
      aFrames[frameCount] := Mp3SliceBytes(aData, p, frameLen);
      Inc(frameCount);
      Inc(p, frameLen);
    end;
  if frameCount = 0 then
    Exit;
  aInfo.Valid := True;
  aInfo.SampleRate := firstSr;
  aInfo.Channels := firstCh;
  aInfo.FrameCount := frameCount;
  Result := True;
end;

function ma_mp3_parse_stream (aStream: TCore_Stream;
  out aFrames: TmaBytesArray; out aInfo: TmaMp3StreamInfo;
  out aError: string): Boolean;
var
  data: TBytes;
  size: Int64;
begin
  Result := False;
  aFrames := nil;
  FillChar(aInfo, SizeOf(aInfo), 0);
  aError := '';
  if aStream = nil then
    begin
      aError := 'MP3 stream is nil';
      Exit;
    end;
  size := aStream.Size;
  if (size <= 0) or (size > High(Integer)) then
    begin
      aError := 'MP3 stream is empty or too large for the in-memory scanner';
      Exit;
    end;
  try
    aStream.Position := 0;
    SetLength(data, Integer(size));
    aStream.ReadBuffer(data[0], Integer(size));
  except
    on E: Exception do
      begin
        aError := 'failed to read MP3 stream: ' + E.Message;
        Exit;
      end;
  end;
  if not ma_mp3_parse_frames(data, aFrames, aInfo) then
    begin
      aError := 'no valid MPEG-1 Layer III frames found';
      Exit;
    end;
  Result := True;
end;

function ma_mp3_encode_pcm (aPcm: PSingle; aFrames, aSampleRate, aChannels,
  aBitrateKbps: Integer; aStream: TCore_Stream; out aError: string): Boolean;
begin
  Result := GW.MP3.MP3EncodePcm(aPcm, aFrames, aSampleRate, aChannels,
    aBitrateKbps, aStream, aError);
end;

constructor TmaMp3Encoder.Create (const aConfig: TmaMp3EncoderConfig;
  out aError: string);
var
  cfg: TMP3EncoderConfig;
begin
  inherited Create;
  FillChar(cfg, SizeOf(cfg), 0);
  cfg.SampleRate := aConfig.SampleRate;
  cfg.Channels := aConfig.Channels;
  cfg.BitrateKbps := aConfig.BitrateKbps;
  cfg.WriteInfoFrame := aConfig.WriteInfoFrame;
  cfg.VbrTargetSnr := aConfig.VbrTargetSnr;
  FEncoder := TMP3Encoder.Create(cfg, aError);
end;

destructor TmaMp3Encoder.Destroy;
begin
  FEncoder.Free;
  inherited Destroy;
end;

function TmaMp3Encoder.GetConfig: TmaMp3EncoderConfig;
begin
  FillChar(Result, SizeOf(Result), 0);
  Result.SampleRate := FEncoder.Config.SampleRate;
  Result.Channels := FEncoder.Config.Channels;
  Result.BitrateKbps := FEncoder.Config.BitrateKbps;
  Result.WriteInfoFrame := FEncoder.Config.WriteInfoFrame;
  Result.VbrTargetSnr := FEncoder.Config.VbrTargetSnr;
end;

function TmaMp3Encoder.EncodeAll (aPcm: PSingle; aFrames: Integer;
  aStream: TCore_Stream): Integer;
begin
  Result := FEncoder.EncodeAll(aPcm, aFrames, aStream);
end;

function TmaMp3Encoder.GetIsValid: Boolean;
begin
  Result := FEncoder.IsValid;
end;

function TmaMp3Encoder.GetFrameBytes: Integer;
begin
  Result := FEncoder.FrameBytes;
end;

function TmaMp3Encoder.GetEncodedFrames: Integer;
begin
  Result := FEncoder.EncodedFrames;
end;

function TmaMp3Encoder.GetVbrActive: Boolean;
begin
  Result := FEncoder.VbrActive;
end;

end.
