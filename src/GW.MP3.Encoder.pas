{ ****************************************************************************** }
{ * Z.MP3.Encoder                                                            * }
{ * ------------------------------------------------------------------------ * }
{ * MPEG-1 Layer III encoder (CBR), written from the ISO 11172-3 pipeline:   * }
{ *   polyphase analysis filterbank -> MDCT -> alias reduction inverse ->     * }
{ *   quantisation -> Huffman coding -> frame assembly with bit reservoir.   * }
{ *                                                                          * }
{ * Scope, stated honestly:                                                   * }
{ *   - MPEG-1 only (32 / 44.1 / 48 kHz), mono or stereo, constant bitrate.  * }
{ *   - Long and short blocks. A granule whose energy triples inside one     * }
{ *     window is coded as three short blocks, which keeps its quantisation  * }
{ *     noise from smearing over 26 ms. Start and stop blocks are not        * }
{ *     produced and the decoder does not implement their windows, so a      * }
{ *     long/short boundary keeps one granule of transition error; README,   * }
{ *     "Short blocks" has the measurement.                                  * }
{ *   - No psychoacoustic model: scalefactors are flat and the rate loop      * }
{ *     drives a single global gain per granule. Quality at 128 kbps stereo  * }
{ *     is comparable to an early-90s encoder, not to LAME.                  * }
{ *   - No joint stereo. Mid/side was implemented and measured, and is       * }
{ *     withheld: without per band scalefactors it loses up to 24 dB on      * }
{ *     near-mono material. README, "Joint stereo in the encoder".           * }
{ *                                                                          * }
{ * Everything the decoder needs is produced here: header, side info, main   * }
{ * data with the bit reservoir, and an optional Xing "Info" frame carrying  * }
{ * the frame count so players can compute the duration.                     * }
{ ****************************************************************************** }

unit GW.MP3.Encoder;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{ Range and overflow checks: the DSP code narrows deliberately and is
  bit exact with them off, which is the FPC default. Delphi defaults to on. }
{$R-}{$Q-}  { Delphi does not index pointers implicitly. }

interface

uses
  SysUtils, Classes, Math, Z.Core,
  GW.MP3.Types, GW.MP3.Tables, GW.MP3.BitWriter, GW.MP3.Huffman, GW.MP3.Filterbank;

{ Per band scalefactors.

  MP3_SF_ON is a constant, not a run time switch, so the compiler folds the
  whole path away when it is off and a build without it emits byte for byte
  what it emitted before this code existed. Building with -dMP3_SF_PERBAND
  turns it on; that is how the A/B measurement in README "Per band
  scalefactors" was taken.

  MP3_SF_ALPHA says how much of a band's distance below the granule peak is
  turned into extra precision. A larger scalefactor means a finer step for that
  band (the decoder multiplies the band by 2^(-sf/2), one sf is about 3 dB), so
  a quiet band gets a smaller absolute step. Alpha 1.0 aims for equal relative
  error in every band, which is the most a memoryless scalar quantiser can do
  without a masking model. }
{ Off by default, and the measurements are the reason. With the masking model
  below driving it, per band scalefactors were a loss at every bitrate tried
  (32 to 320 kbps, four kinds of material): 12.2 dB against 19.9 dB for flat
  scaling on music at 32 kbps, 50.2 against 51.2 at 128. -dMP3_SF_PERBAND builds
  the experiment in, which is how those numbers were taken; with the define
  absent the compiler folds every line of it away and the output is the 1.2
  bitstream. }
{$IFDEF MP3_SF_PERBAND}
  {$DEFINE MP3_SF_ENABLED}
{$ENDIF}

const
  {$IFDEF MP3_SF_ENABLED}
  MP3_SF_ON = True;
  {$ELSE}
  MP3_SF_ON = False;
  {$ENDIF}
  MP3_SF_ALPHA = 0.75;
  MP3_SF_MAX   = 15;   { four bits per scalefactor is the widest the table allows }

  { The masking model. Spreads each band's energy into its neighbours the way
    the basilar membrane does - 25 dB per band going up in frequency, 10 dB per
    band going down - normalises the result so a flat spectrum reads back as
    itself, and calls the result the masked threshold of that band. A band is
    then quantised so its total noise sits MP3_PSY_TNMR_DB below that threshold.
    Lower TNMR means finer; the default is the value the measurements in
    README.md were taken at. }
  { The model and the scalefactors stand or fall together: a model without the
    per band refinement has nowhere to put its thresholds. }
  MP3_PSY_ON         = MP3_SF_ON;

  { Per granule bit allocation. The rate control bisection gives every granule
    the same offset from its own estimated gain, which is right only while the
    granules look alike. A frame that mixes a transient with near silence leaves
    money on the table: the spare bits are simply not spent. With this on, the
    leftover budget goes to whichever granule buys the most for it, one step at
    a time. -dMP3_NO_PERGRANULE builds the old behaviour for an A/B. }
  {$IFDEF MP3_NO_PERGRANULE}
  MP3_ENC_PERGRANULE = False;
  {$ELSE}
  MP3_ENC_PERGRANULE = True;
  {$ENDIF}
  MP3_PSY_TNMR_DB    = 45.0;
  MP3_PSY_SPREAD_UP   = 25.0;
  MP3_PSY_SPREAD_DOWN = 10.0;
  MP3_ENC_GRANULE_SAMPLES = 576;
  MP3_ENC_FRAME_SAMPLES   = 1152;
  MP3_ENC_MAX_BANDS       = 22;
  { A short block carries 13 scalefactor bands of three windows each, so the
    band grid is five times finer in frequency and three times coarser in time. }
  MP3_ENC_SHORT_BANDS     = 13;
  { Block types this encoder produces. 1 and 3 are the transition windows: a run
    of short granules opens with a start block, whose first half is a long window
    and whose second half is shaped like a short one, and closes with a stop
    block, which is the mirror of it. Everything else is a long block. }
  MP3_BLOCK_LONG  = 0;
  MP3_BLOCK_START = 1;
  MP3_BLOCK_SHORT = 2;
  MP3_BLOCK_STOP  = 3;
  { The decoder keeps at most this many payload bytes of history, so a frame can
    never reach further back than this and main_data_begin is nine bits wide. }
  MP3_ENC_RESERVOIR_MAX = 511;
  MP3_ENC_MAX_QUANT       = 8206;   { largest magnitude the codebooks carry }

type
  TMP3EncoderConfig = record
    SampleRate: Integer;    { 32000, 44100 or 48000 }
    Channels: Integer;      { 1 or 2 }
    BitrateKbps: Integer;   { 32 .. 320, Layer III MPEG-1 table }
    WriteInfoFrame: Boolean; { prepend a Xing "Info" frame (needs the length up front) }
    { 0 keeps the constant bitrate above. A positive value switches the encoder
      to variable bitrate and is the per granule signal to noise ratio it aims
      for, in dB over the quantisation error model described at
      TargetGainForSnr. Each frame then carries the smallest Layer III bitrate
      that still holds the plan, so the stream size follows the material instead
      of the clock. 20..80 is the useful range. }
    VbrTargetSnr: Single;
  end;

  TMP3Encoder = class
  private
    type
      TAnalysisState = record
        X: array [0 .. 511] of Single;
      end;
      TGranulePlan = record
        Gain: Integer;
        BigValues: Integer;
        RegionPair: array [0 .. 2] of Integer;  { exclusive pair end per region }
        Table: array [0 .. 2] of Integer;
        Count1Table: Integer;
        Count1Quads: Integer;
        Bits: Integer;
        { Attenuation of each short window, in the format's own unit: the decoder
          adds ShortGain[w] into the scalefactor exponent as six decibels per step,
          so the encoder quantises window w with a step finer by that factor. All
          zero for a long granule. }
        ShortGain: array [0 .. 2] of Byte;
      end;
  private
    FConfig: TMP3EncoderConfig;
    FSampleRateIndex: Integer;
    FBitrateIndex: Integer;
    FFrameBytes: Integer;
    FSideInfoBytes: Integer;
    FPayloadBytes: Integer;
    FAnalysis: array [0 .. 1] of TMP3AnalysisState;
    FPrevSub: array [0 .. 1, 0 .. 31, 0 .. 17] of Single;
    { The overlap history as it stood before this frame was analysed.

      The rate control prepares the same frame several times - MeasureFrame for
      the bit estimate, then again to assemble it, and once more per retry - and
      MdctGranule overwrites FPrevSub with the samples it has just transformed.
      A second prepare therefore fed the transform a history made of its own
      input, and every repeat moved the state further from the truth: the
      coefficient peak of a steady 1 kHz tone fell from 2.1 to 1.6 to 0.4 over
      successive prepares, and an all short block encode collapsed from 0.22 to
      0.0002 and decoded to -78 dBFS. Restoring this snapshot at the top of each
      prepare makes PrepareFrame idempotent, which it has to be: the same PCM
      must always produce the same coefficients regardless of how many times the
      rate loop looks at the frame. }
    FPrevSubSaved: array [0 .. 1, 0 .. 31, 0 .. 17] of Single;
    { The polyphase filter's sliding history, on the same footing: it too is
      advanced by every prepare, so a second prepare of one frame would filter
      the same PCM a second time through a window that already contains it. The
      overlap snapshot alone left the invariant above false, and the block type
      comparison - which codes a frame as analysed and then again as long blocks -
      measured the difference at once: the coefficient sum of a 320 kbps frame
      moved from 513 to 736 on the repeat. }
    FAnalysisSaved: array [0 .. 1] of TMP3AnalysisState;
    { The last six subband samples of the granule before the previous one. The
      short window view starts six samples before the previous granule's first
      sample, so those six are needed and FPrevSub alone does not hold them. }
    FPrevTail: array [0 .. 1, 0 .. 31, 0 .. 5] of Single;
    FPrevTailSaved: array [0 .. 1, 0 .. 31, 0 .. 5] of Single;
    FPrepFrameIndex: Integer;
    { How many times PrepareFrame has run, so the trace can tell a repeat of one
      frame from the next frame. }
    FPrepCalls: Integer;
    FXr: array [0 .. 1, 0 .. 1, 0 .. 575] of Single;
    FIs: array [0 .. 1, 0 .. 1, 0 .. 575] of SmallInt;
    FPlan: array [0 .. 1, 0 .. 1] of TGranulePlan;
    { Block type per granule: 0 long, 1 start, 2 short, 3 stop. Decided from the
      subband samples before the MDCT, because the transform depends on it. }
    FBlockType: array [0 .. 1, 0 .. 1] of Byte;
    { The start and stop windows, built once. The start window is the long window
      up to sample 17, six ones, a six step fall and six zeros; the stop window is
      that shape reversed. Both are the standard 36 sample shapes, and their first
      eighteen samples are exactly what the decoder's mp3_g_mdct_window[18..35]
      holds - that table is where they were read from. }
    FStartWindow: array [0 .. 35] of Single;
    FStopWindow: array [0 .. 35] of Single;
    { Whether this channel's previous granule was short, which is what turns a run
      of short granules into start, body, stop. Snapshotted and restored with the
      rest of the state, because PrepareFrame runs several times per frame. }
    FShortBefore: array [0 .. 1] of Boolean;
    FShortBeforeSaved: array [0 .. 1] of Boolean;
    { Where each short scale factor band starts in the 576 coefficient block.
      A short band occupies three windows of its width, laid out window by
      window, which is the order the bitstream and the decoder's reorder use. }
    FShortOffset: array [0 .. MP3_ENC_SHORT_BANDS] of Integer;
    { Coefficients covered by region 0 of a short granule: the format fixes
      region0_count at eight scale factor band entries, and an entry is one
      window of one band. With four coefficient bands that is 32. }
    FShortRegion0: Integer;
    FBaseGain: array [0 .. 1, 0 .. 1] of Integer;
    { The offset from FBaseGain each granule actually ended up using. Equal for
      every granule unless the allocation moved some of the spare budget. }
    FDeltaGr: array [0 .. 1, 0 .. 1] of Integer;
    FBandOffset: array [0 .. MP3_ENC_MAX_BANDS] of Integer;
    FBandCount: Integer;
    FPadAccum: Int64;
    FFrameCount: Integer;
    FShortGranules: Integer;
    FTotalBytes: Int64;
    FValid: Boolean;

    FVbr: Boolean;

    { One frame of staging for the bit reservoir. Placement cannot be decided

      while a frame is being coded - a frame borrows room from earlier payloads

      - so the coded bytes are kept here until every frame's length, and with it

      every frame's start, is known. }

    FStageData: array of TBytes;

    FStageBits: array of Integer;

    FStageBegin: array of Integer;

    FStageOffset: array of Integer;

    FStagePayload: array of Integer;

    FStagePadding: array of Boolean;
    { The side info describes the plan of one frame, and the plan is overwritten
      by the next frame, so it has to be produced while that frame is still the
      current one. }
    FStageSide: array of TBytes;
    { Per granule scalefactors and what it costs to send them. Indexed by
      channel and granule like the plans, one entry per long scalefactor band. }
    FSf: array [0 .. 1, 0 .. 1, 0 .. MP3_ENC_MAX_BANDS - 1] of Integer;
    FSfCompress: array [0 .. 1, 0 .. 1] of Integer;
    FSfSlen1: array [0 .. 1, 0 .. 1] of Integer;
    FSfSlen2: array [0 .. 1, 0 .. 1] of Integer;
    FSfBits: array [0 .. 1, 0 .. 1] of Integer;
    { 2^(-k/2) for k = 0..15, the factor a scalefactor applies to the step. }
    FSfStep: array [0 .. MP3_SF_MAX] of Single;
    { Per granule output of the masking model: how much noise this band can hide,
      in squared coefficient units, and the energy it was derived from. The
      planner uses the first to decide what is inaudible and the second to keep
      the cheap bands from eating the budget. }
    FMasked: array [0 .. 1, 0 .. 1, 0 .. MP3_ENC_MAX_BANDS - 1] of Single;
    FBandEnergy: array [0 .. 1, 0 .. 1, 0 .. MP3_ENC_MAX_BANDS - 1] of Single;

    function HeaderBits(aPadding: Boolean): LongWord;
    procedure AnalysisBlock(aChannel: Integer; aIn: PSingle; aSub: PSingle);
    procedure ApplySignPattern(aChannel, aGranule: Integer);
    procedure ApplyAliasInverse(aChannel, aGranule: Integer);
    procedure MdctGranule(aChannel, aGranule: Integer; aOut: PSingle);
    procedure DecideBlockType(aChannel, aGranule: Integer);
    function PrepareFrame(aPcm: PSingle; aFrameIndex, aTotalFrames: Integer): Boolean;
    function EstimateGain(aXr: PSingle): Integer;
    function TargetGainForSnr(aChannel, aGranule: Integer; aSnrDb: Single): Integer;
    function MeasuredSnrDb(aChannel, aGranule, aGain: Integer): Double;
    procedure ComputeMasking(aChannel, aGranule: Integer);
    procedure ComputeScalefactors(aChannel, aGranule: Integer);
    procedure EmitScalefactors(var aWriter: TMP3BitWriter; aChannel, aGranule: Integer);
    function BuildPlan(aChannel, aGranule, aGain: Integer): Boolean;
    function Count1Value(aChannel, aGranule, aIndex: Integer): SmallInt;
    function PlanBits(aChannel, aGranule: Integer): Integer;
    procedure EmitGranule(var aWriter: TMP3BitWriter; aChannel, aGranule: Integer);
    procedure WriteSideInfo(var aWriter: TMP3BitWriter; aMainDataBegin: Integer);
    function EmitPlannedFrame(var aFrameData: TBytes; aTotalBits: Integer;
      aPadding: Boolean): Boolean;
    function AssembleFrame(aFrameBytes, aBudgetBytes: Integer;
      var aData: TBytes; out aBits: Integer): Boolean;
    function MeasureFrame(out aFrameBytes, aPayloadBytes: Integer;
      out aPadding: Boolean): Boolean;
    function AssembleVbrFrame(var aFrameData: TBytes): Boolean;
    procedure WriteInfoFrame(aStream: TCore_Stream; aAudioFrames: Integer);
  public
    constructor Create(const aConfig: TMP3EncoderConfig; out aError: string);
    destructor Destroy; override;

    { Encodes aFrames interleaved float32 frames. The last partial frame is
      padded with silence; the Info frame is written when the configuration
      asks for it. Returns the number of input frames consumed. }
    function EncodeAll(aPcm: PSingle; aFrames: Integer; aStream: TCore_Stream): Integer;

    property FrameBytes: Integer read FFrameBytes;
    property EncodedFrames: Integer read FFrameCount;
    { How many granules went out as short blocks. Diagnostics and tests only;
      the bitstream is the authority. }
    property ShortGranules: Integer read FShortGranules;
    property Config: TMP3EncoderConfig read FConfig;
    property IsValid: Boolean read FValid;
    { True when the configuration asked for a target this build accepted; the
      bitrate is chosen per frame instead of from Config.BitrateKbps. }
    property VbrActive: Boolean read FVbr;
  end;

{ Maps a sample rate to the MPEG-1 sample-rate index, -1 when unsupported. }
function MP3EncoderSampleRateIndex(aSampleRate: Integer): Integer;
function MP3EncoderScfRow(aSampleRate: Integer): Integer;
function MP3EncoderBitrateIndex(aBitrateKbps: Integer): Integer;

{ Diagnostic switch: when set, the encoder prints why a frame had to be
  abandoned. Off by default so the library never writes to stdout. }
var
  MP3EncoderTrace: Boolean = False;

{ How much a granule's energy has to jump between its three six sample windows
  before the granule is coded as short blocks, as a ratio of the loudest window's
  energy to the quietest. Zero disables short blocks entirely, which is the
  default and produces the 1.3 long-block bitstream.

  Left at zero on purpose, and the reason is now a measurement rather than a
  missing piece. The transform pair, the placement, the timeline and the bit
  allocation are all in place: a granule is allocated over its thirty nine
  (band, window) entries, each window carries its own `subblock_gain`, and a
  narrowband signal coded entirely as short blocks decodes at correlation 1.0000
  with the right level. What is still missing is the pair of transition windows
  (`block_type` 1 and 3), so a stream that mixes the two types pays for the
  missing window shape at every boundary - measured at 0.9962 against 0.9968 for
  all long on three seconds of music at 320 kbps, and worse the more often the
  type changes. Since every all-short measurement also loses to all-long on
  stationary material (0.9930 against 0.9968 at 320 kbps, 0.9875 at 160) and
  short blocks only pay for themselves on attacks that this switch cannot reach
  without the transition windows, the switch stays off. README "Short blocks" has
  the tables. }
var
  MP3EncoderShortThreshold: Single = 0.0;
  { Lowest per channel bitrate at which a short granule is attempted. See
    DecideBlockType for the measurement behind 160. Zero lifts the floor, which
    is only useful for reproducing the collapse the floor exists to prevent. }
  MP3EncoderShortMinKbps: Integer = 160;
  { Where the short window view starts inside the 42 sample buffer that holds the
    tail of the granule before last, the previous granule and the current one.
    Six is the previous granule's first sample, zero reaches six samples earlier
    and twelve six later. Chosen by decoding and correlating, see
    MP3_ENC_SHORT_ANCHOR below. }
const
  MP3_ENC_SHORT_ANCHOR = 12;
  { Largest subblock gain the allocation will ask for, one step being a doubling
    of that window's quantiser precision. Zero: the encoder writes three zeros.

    The mechanism is implemented and the field is spent correctly, but every
    non-zero value measured worse on the one signal that needs it. A 200 sample
    3 kHz burst, all short at 320 kbps, decodes at correlation 0.998554 with the
    gains zero, 0.266099 with a cap of one, 0.684973 with a cap of three and
    0.690319 unclamped; its peak moves 169 samples off the long block's position
    and its level moves by about 1.5 times. Dense music and a steady tone measure
    1.000000 either way - they never needed the gains, so they cannot vouch for
    them.

    The level behaviour is the part not explained yet. The decoder folds the gain
    into the scalefactor exponent, which for our scalefac_scale of zero is
    2^-(2g), so compensating with 4^g should be exact and 2^g should be six
    decibels light; both variants moved the level by about the same 1.5 times,
    which no single convention accounts for. Until that is understood the encoder
    asks for no gain, and the README records the measurements, not a theory. }
  MP3_ENC_SHORT_GAIN_MAX = 0;
  { The last two MDCT lines are not transmitted. They are 21.97 and 22.05 kHz at
    44.1 kHz, and leaving them in was the only place where a stream this encoder
    writes decoded differently in another decoder: white noise, stereo, 192 kbps
    - 96 kbps per channel - came back 677 LSB apart with the whole of the
    difference in the top of the spectrum. Dropping one line improved it to 418,
    dropping two took it to 1 LSB and -99 dBFS, and every value from two to
    eighteen measures the same, which is how the two lines were found. The cost
    is 76 Hz of band edge. What the two lines do inside another decoder is still
    unidentified - the measurement says where, not why - so the encoder declines
    to send them rather than send values two decoders read differently. }
  MP3_ENC_TOP_LINES_ZERO = 2;

implementation

const
  { The decoder rebuilds PCM at 1/32768 of the internal scale, and its
    synthesis bank has a further gain of 64 over one analysis block (measured
    by test\codec\mp3_synth_probe against the decoder's own synthesis). Scaling
    the coefficients by 1/64 here makes the round trip unity gain, so
    global_gain stays inside its useful range instead of saturating. }
  MP3_ENC_INPUT_SCALE = 1.0 / 64.0;

  { Reference exponent of the decoder's dequantiser: it expands a quantised
    value q to q^(4/3) * 2^((global_gain - 214) / 4). Using the same 214 here
    makes quantise and dequantise exact inverses; the 210 used by some older
    descriptions is the encoder side of a pair that assumed a halved output. }
  MP3_ENC_GAIN_REFERENCE = 214;

  { 2/N for the 18 point MDCT, i.e. the factor that pairs it with the decoder's
    IMDCT (see MdctGranule). }
  MP3_ENC_MDCT_SCALE = 2.0 / 18.0;

  { Coefficients this far below the granule peak carry no audible detail but
    cost one bit each. Truncating them is what keeps the CBR rate loop from
    destroying the signal; 2^-12 is about -72 dB. }
  MP3_ENC_ZERO_FLOOR = 1.0 / 4096.0;

function MP3EncoderSampleRateIndex(aSampleRate: Integer): Integer;
begin
  case aSampleRate of
    44100: Result := 0;
    48000: Result := 1;
    32000: Result := 2;
  else
    Result := -1;
  end;
end;

{ Row of mp3_scf_long that holds the MPEG-1 long block band widths. Rows 0..4
  of that shared table belong to MPEG-2/2.5; 44100/48000/32000 are rows 5/6/7. }
function MP3EncoderScfRow(aSampleRate: Integer): Integer;
begin
  { -1 is a hard error, not a fallback: a caller that indexes mp3_scf_long with
    the result must not silently land on the 44100 Hz row for a bad rate. }
  case aSampleRate of
    44100: Result := 5;
    48000: Result := 6;
    32000: Result := 7;
  else
    Result := -1;
  end;
end;

function MP3EncoderBitrateIndex(aBitrateKbps: Integer): Integer;
const
  L3: array [0 .. 15] of Integer =
    (0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0);
var
  i: Integer;
begin
  for i := 1 to 14 do
    if L3[i] = aBitrateKbps then
      Exit(i);
  Result := -1;
end;

{ The bitrate behind a Layer III index, so a frame can pick its own index without
  keeping a second copy of the table. Index 0 ("free format") and the reserved
  index 15 read as 0, which no caller may use for a frame size. }
function MP3EncoderKbpsForIndex(aIndex: Integer): Integer;
const
  L3: array [0 .. 15] of Integer =
    (0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0);
begin
  if (aIndex < 1) or (aIndex > 14) then
    Result := 0
  else
    Result := L3[aIndex];
end;

constructor TMP3Encoder.Create(const aConfig: TMP3EncoderConfig; out aError: string);
var
  row: PByte;
  i, sum, e, acc, w: Integer;
begin
  inherited Create;
  FConfig := aConfig;
  FValid := False;
  aError := '';
  MP3FilterbankInit;

  FSampleRateIndex := MP3EncoderSampleRateIndex(aConfig.SampleRate);
  if FSampleRateIndex < 0 then
  begin
    aError := 'unsupported sample rate (MPEG-1 Layer III: 32000/44100/48000)';
    Exit;
  end;
  if (aConfig.Channels < 1) or (aConfig.Channels > 2) then
  begin
    aError := 'unsupported channel count';
    Exit;
  end;
  FBitrateIndex := MP3EncoderBitrateIndex(aConfig.BitrateKbps);
  if FBitrateIndex < 0 then
  begin
    aError := 'unsupported bitrate for Layer III';
    Exit;
  end;

  { Variable bitrate is a per frame decision; the configured bitrate then only
    sizes the Xing header frame. Only a plausible target turns it on: 20 dB is
    about the coarsest anything still encodes, 80 dB is beyond what 320 kbps
    can carry for real material. Everything else - zero, NaN, a record that was
    only partly initialised, a typo - means constant bitrate, because refusing
    to encode at all would break code that worked before this field existed.
    VbrActive reports which way it went. }
  FVbr := False;
  if not (IsNan(aConfig.VbrTargetSnr) or IsInfinite(aConfig.VbrTargetSnr)) then
    FVbr := (aConfig.VbrTargetSnr >= 20) and (aConfig.VbrTargetSnr <= 80);

  { Scalefactor band edges for long blocks of this rate. mp3_scf_long holds
    eight rows: 0..4 are the MPEG-2/2.5 LSF tables, 5..7 are the MPEG-1 tables
    for 44100/48000/32000 Hz. The decoder indexes the same array, so the encoder
    must pick the same row or the two sides disagree about where the Huffman
    regions start (region counts are written in bands, not coefficients). }
  row := @mp3_scf_long[MP3EncoderScfRow(aConfig.SampleRate), 0];
  sum := 0;
  FBandCount := 0;
  FBandOffset[0] := 0;
  for i := 0 to 21 do
  begin
    if row[i] = 0 then
      Break;
    Inc(sum, row[i]);
    Inc(FBandCount);
    FBandOffset[FBandCount] := sum;
  end;
  if MP3EncoderTrace then
    WriteLn(Format('mp3enc: bands=%d off6=%d off12=%d off22=%d', [FBandCount,
      FBandOffset[Min(6, FBandCount)], FBandOffset[Min(12, FBandCount)],
      FBandOffset[FBandCount]]));
  if sum <> 576 then
  begin
    aError := Format('scalefactor band table for %d Hz sums to %d, expected 576',
      [aConfig.SampleRate, sum]);
    Exit;
  end;

  { Short block grid: the same sample rate row of the short table, thirteen
    bands of three windows. The coefficient block is laid out band by band,
    window by window, so a band's three windows are contiguous and the offsets
    advance by three widths. }
  row := @mp3_scf_short[MP3EncoderScfRow(aConfig.SampleRate), 0];
  sum := 0;
  i := 0;
  FShortOffset[0] := 0;
  while (i < 13) and (row[3 * i] <> 0) do
  begin
    Inc(sum, 3 * Integer(row[3 * i]));
    Inc(i);
    FShortOffset[i] := sum;
  end;
  if (i <> 13) or (sum <> 576) then
  begin
    aError := Format('short scalefactor band table for %d Hz has %d bands summing to %d',
      [aConfig.SampleRate, i, sum]);
    Exit;
  end;
  { region0_count is fixed at 8 for a short granule, and a band entry is one
    window of one band, so region 0 always covers the first two bands and the
    first two windows of the third: 32 of 576 coefficients at 44.1 kHz, and the
    same count at every rate because the first three bands are four wide. }
  acc := 0;
  e := 0;
  for i := 0 to 12 do
    for w := 0 to 2 do
      if e < 8 then
      begin
        Inc(acc, Integer(row[3 * i]));
        Inc(e);
      end;
  FShortRegion0 := acc;

  { The step factor table. Built once because BuildPlan runs a dozen times per
    granule inside the rate loop, and a Power call per coefficient would show up
    in the encoder's speed. }
  for i := 0 to MP3_SF_MAX do
    if MP3_SF_ON then
      FSfStep[i] := Power(2.0, -i / 2.0)
    else
      FSfStep[i] := 1.0;

  if aConfig.Channels = 1 then
    FSideInfoBytes := 17
  else
    FSideInfoBytes := 32;

  FFrameBytes := (MP3_ENC_FRAME_SAMPLES * aConfig.BitrateKbps * 125) div aConfig.SampleRate;
  FPayloadBytes := FFrameBytes - MP3_HEADER_BYTES - FSideInfoBytes;
  if FPayloadBytes < 32 then
  begin
    aError := 'bitrate too low for the selected sample rate';
    Exit;
  end;

  FPadAccum := 0;
  FFrameCount := 0;
  FShortGranules := 0;
  FTotalBytes := 0;
  { No frame has been prepared yet, so the next prepare takes the snapshot
    instead of restoring one. }
  FPrepFrameIndex := -1;
  FillChar(FPrevSub, SizeOf(FPrevSub), 0);
  FillChar(FPrevSubSaved, SizeOf(FPrevSubSaved), 0);
  FillChar(FPrevTail, SizeOf(FPrevTail), 0);
  FillChar(FPrevTailSaved, SizeOf(FPrevTailSaved), 0);
  { Until a granule is prepared every one of them is a long block, which is what
    a caller that never calls PrepareFrame would see. MP3_BLOCK_LONG is zero. }
  FillChar(FBlockType, SizeOf(FBlockType), 0);
  FillChar(FShortBefore, SizeOf(FShortBefore), 0);
  { Window switching. The long window is sin(pi/36 (n + 1/2)) over all 36 samples;
    the start block keeps that shape for its first half, then holds at one, falls
    over six samples with the short window's own step and ends in zeros, so that
    the short granule that follows can overlap into it. The stop block is the
    mirror image. Written out here rather than tabulated because the encoder only
    needs these two, and Sin at Create costs nothing next to a frame. }
  for i := 0 to 35 do
  begin
    FStartWindow[i] := Sin(Pi * (i + 0.5) / 36.0);
    FStopWindow[i] := FStartWindow[i];
  end;
  for i := 18 to 23 do
  begin
    FStartWindow[i] := 1;
    FStopWindow[35 - i] := 1;
  end;
  for i := 24 to 29 do
  begin
    FStartWindow[i] := Sin(Pi * (i - 18 + 0.5) / 12.0);
    FStopWindow[35 - i] := FStartWindow[i];
  end;
  for i := 30 to 35 do
  begin
    FStartWindow[i] := 0;
    FStopWindow[35 - i] := 0;
  end;
  FValid := True;
end;

destructor TMP3Encoder.Destroy;
begin
  inherited Destroy;
end;


function TMP3Encoder.HeaderBits(aPadding: Boolean): LongWord;
var
  mode: Integer;
begin
  { Mode field: 0 stereo, 3 single channel, mode_extension always 0 (no mid/side
    and no intensity stereo). See "Joint stereo in the encoder" in the README
    for why M/S is measured and withheld. }
  if FConfig.Channels = 1 then
    mode := 3
  else
    mode := 0;
  Result := ($7FF shl 21) or (LongWord(3) shl 19) or (LongWord(1) shl 17) or
            (LongWord(1) shl 16) or (LongWord(FBitrateIndex) shl 12) or
            (LongWord(FSampleRateIndex) shl 10) or
            (LongWord(Ord(aPadding)) shl 9) or
            (LongWord(mode) shl 6) or (LongWord(1) shl 2);
end;

procedure TMP3Encoder.AnalysisBlock(aChannel: Integer; aIn: PSingle; aSub: PSingle);
begin
  { The filterbank itself lives in Z.MP3.Filterbank so that it can be tested on
    its own against its inverse; the encoder only keeps the per-channel state. }
  MP3AnalysisBlock(FAnalysis[aChannel], aIn, aSub);
end;

procedure TMP3Encoder.MdctGranule(aChannel, aGranule: Integer; aOut: PSingle);
var
  band, n, i2, w, s, base, width: Integer;
  cur: array [0 .. 17] of Single;
  ext: array [0 .. 41] of Single;
  src: array [0 .. 575] of Single;
  tmp: array [0 .. 575] of Single;
  peak, subPeak, ener: Double;
begin
  { Read the whole granule out before writing anything back into it.

    A long block happens to be safe written in place, because band b's output
    slots are band b's input slots. A short block is not: its output grid is
    thirteen bands of three windows, a different partition of the same 576 slots
    than the 32 subbands, so band by band in place writing overwrote subbands the
    loop had not reached yet. The measured signature was a steady 1 kHz tone
    whose coefficient peak fell 0.22 -> 0.011 -> 0.0002 over the first three
    frames and then decoded to -78 dBFS, while a click survived at two thirds its
    amplitude because its energy is spread over every band. }
  for n := 0 to 575 do
    src[n] := aOut[n];
  subPeak := 0;
  for n := 0 to 575 do
    if Abs(src[n]) > subPeak then
      subPeak := Abs(src[n]);
  for band := 0 to 31 do
  begin
    { Copy this granule's 18 subband samples first: aOut aliases the subband
      storage, and the MDCT overlap history needs the samples, not the lines. }
    for n := 0 to 17 do
      cur[n] := src[band * 18 + n];
    { Odd subbands come out of the polyphase decomposition frequency inverted
      and the decoder's synthesis inverts them again, so the encoder has to pre
      invert them: alternating subband samples are negated. Without it a tone in
      such a band is mirrored around the band centre (1 kHz at 44.1 kHz came
      back as 689 + (1378 - 1000) = 1067 Hz). The block is 18 samples long, so
      the alternation stays aligned with the global sample parity. }
    if Odd(band) then
      for n := 1 to 17 do
        if Odd(n) then
          cur[n] := -cur[n];
    if FBlockType[aChannel, aGranule] = MP3_BLOCK_SHORT then
    begin
      { Three six point transforms over a 36 sample sliding view: the previous
        granule's 18 samples followed by this one's. Window w codes the twelve
        samples at 6w+6..6w+17 of that view, whose second half the decoder saves
        and overlap adds into the next window, which is why the view is not
        anchored at the granule's first sample.

        The result goes into a window major scratch array, not straight into the
        output: a subband produces six coefficients per window, while the
        bitstream wants the coefficients grouped by scale factor band, three
        windows per band. A band is four to forty lines wide, so the two grids do
        not line up and the scatter below has to do the permutation. Writing
        subband b's six coefficients at the scale factor band offset - which is
        what this did first - put them in the wrong place, overran the thirteen
        entry offset table with subband indices up to 31, and destroyed the
        coefficients of the granule's other windows: measured as a coefficient
        energy of 1.4e-6 against a long granule's 300. }
      for n := 0 to 5 do
        ext[n] := FPrevTail[aChannel, band, n];
      for n := 0 to 17 do
      begin
        ext[6 + n] := FPrevSub[aChannel, band, n];
        ext[24 + n] := cur[n];
      end;
      for w := 0 to 2 do
        MP3MdctShort(@ext[6 * w + MP3_ENC_SHORT_ANCHOR], @ext[6 * w + 6 + MP3_ENC_SHORT_ANCHOR], @tmp[w * 192 + band * 6]);
    end
    else
    begin
      { Start and stop blocks are long blocks with a different window: same 18
        lines, same cosine matrix, the transition shape handed in instead of the
        symmetric one. }
      case FBlockType[aChannel, aGranule] of
        MP3_BLOCK_START:
          MP3MdctLongWindowed(@FPrevSub[aChannel, band, 0], @cur[0],
            @aOut[band * 18], @FStartWindow[0]);
        MP3_BLOCK_STOP:
          MP3MdctLongWindowed(@FPrevSub[aChannel, band, 0], @cur[0],
            @aOut[band * 18], @FStopWindow[0]);
      else
        MP3MdctLong(@FPrevSub[aChannel, band, 0], @cur[0], @aOut[band * 18]);
      end;
      { 2/N with N = 18 turns the raw MDCT into the pair of the decoder's IMDCT,
        which carries no such factor. Without it every coefficient is nine times
        too large: the global gain then saturates at 255 on loud material and the
        quantiser is forced to coarsen until the signal is destroyed. }
      for n := 0 to 17 do
        aOut[band * 18 + n] := aOut[band * 18 + n] * MP3_ENC_MDCT_SCALE;
    end;
    for n := 0 to 5 do
      FPrevTail[aChannel, band, n] := FPrevSub[aChannel, band, 12 + n];
    for n := 0 to 17 do
      FPrevSub[aChannel, band, n] := cur[n];
  end;
  if FBlockType[aChannel, aGranule] = MP3_BLOCK_SHORT then
  begin
    { Permute the window major subband results into the bitstream's scale factor
      band order. Band s occupies FShortOffset[s] .. FShortOffset[s+1]-1 as three
      windows of width lines, and its line n in window w is line
      FShortOffset[s] div 3 + n of the 192 line per window frequency axis, which
      is what the subband transform produced at w * 192 + band * 6 + k. }
    for w := 0 to 2 do
      for s := 0 to MP3_ENC_SHORT_BANDS - 1 do
      begin
        base := FShortOffset[s];
        width := (FShortOffset[s + 1] - base) div 3;
        for n := 0 to width - 1 do
          aOut[base + w * width + n] := tmp[w * 192 + base div 3 + n];
      end;
  end;
  for i2 := 576 - MP3_ENC_TOP_LINES_ZERO to 575 do
    aOut[i2] := 0;
  if MP3EncoderTrace and (FFrameCount < 4) then
  begin
    peak := 0;
    ener := 0;
    for i2 := 0 to 575 do
    begin
      if Abs(aOut[i2]) > peak then
        peak := Abs(aOut[i2]);
      ener := ener + Sqr(aOut[i2]);
    end;
    { Energy as well as peak: a short window is only twelve samples long, so a
      1 kHz tone is not resolved inside it and its peak coefficient is legitimately
      smaller than a long granule's. Comparing energies separates a scale error
      from a spreading that the overlap add puts back together. }
    WriteLn(Format('mp3enc: seq%d f%d ch%d gr%d subpeak=%.6g coefpeak=%.6g coefenergy=%.6g bt=%d',
      [FPrepCalls, FPrepFrameIndex, aChannel, aGranule, subPeak, peak, ener,
       Integer(FBlockType[aChannel, aGranule])]));
  end;
end;

{ Inverse of the decoder's mp3_l3_change_sign: the decoder negates the odd
  slots of the even subbands after the IMDCT and before the synthesis bank.
  Because that operation is its own inverse, pre-applying it here makes the
  decoder's step cancel exactly. Verified end to end, not assumed. }
procedure TMP3Encoder.ApplySignPattern(aChannel, aGranule: Integer);
var
  band, slot: Integer;
begin
  for band := 0 to 31 do
    if (band and 1) = 0 then
      for slot := 1 to 17 do
        if (slot and 1) = 1 then
          FXr[aChannel, aGranule, band * 18 + slot] :=
            -FXr[aChannel, aGranule, band * 18 + slot];
end;
{ Joint stereo (mid/side) is not produced. It was implemented, measured and
  withdrawn: without per band scalefactors the side channel is quantised with
  its own gain and swallows the frame's bits, so a side channel 34 dB below the
  mid costs 24 dB of SNR at 128 kbps against true stereo. Numbers, and the
  header/level details that did work, are in README "Joint stereo in the
  encoder". }

function TMP3Encoder.PrepareFrame(aPcm: PSingle; aFrameIndex, aTotalFrames: Integer): Boolean;
var
  ch, gr, blk, band, base, i: Integer;
  pcmBlock: array [0 .. 31] of Single;
  sub: array [0 .. 31] of Single;
  p: PSingle;
  lmax: Double;
  lidx, li: Integer;
begin
  { Preparing the same frame twice has to give the same coefficients. The first
    prepare of a frame snapshots the overlap history; every later prepare of the
    same frame restores it, because MdctGranule has since overwritten it with
    this frame's own samples. See FPrevSubSaved for what not doing this costs. }
  if aFrameIndex <> FPrepFrameIndex then
  begin
    CopyPtr(@FPrevSub, @FPrevSubSaved, SizeOf(FPrevSub));
    CopyPtr(@FPrevTail, @FPrevTailSaved, SizeOf(FPrevTail));
    CopyPtr(@FAnalysis, @FAnalysisSaved, SizeOf(FAnalysis));
    CopyPtr(@FShortBefore, @FShortBeforeSaved, SizeOf(FShortBefore));
    FPrepFrameIndex := aFrameIndex;
  end
  else
  begin
    CopyPtr(@FPrevSubSaved, @FPrevSub, SizeOf(FPrevSub));
    CopyPtr(@FPrevTailSaved, @FPrevTail, SizeOf(FPrevTail));
    CopyPtr(@FAnalysisSaved, @FAnalysis, SizeOf(FAnalysis));
    CopyPtr(@FShortBeforeSaved, @FShortBefore, SizeOf(FShortBefore));
  end;
  FShortGranules := 0;
  Inc(FPrepCalls);
  for ch := 0 to FConfig.Channels - 1 do
    for gr := 0 to 1 do
    begin
      base := (aFrameIndex * MP3_ENC_FRAME_SAMPLES + gr * MP3_ENC_GRANULE_SAMPLES);
      for blk := 0 to 17 do
      begin
        for i := 0 to 31 do
        begin
          if base + blk * 32 + i < aTotalFrames then
          begin
            p := aPcm + (Int64(base + blk * 32 + i) * FConfig.Channels) + ch;
            pcmBlock[i] := p^;
            { A broken host DSP can hand us NaN or inf. Comparing those in the
              rate loop raises on the x87 control word FPC installs, so a
              sample that is not a finite number is treated as silence. }
            if (pcmBlock[i] <> pcmBlock[i]) or (Abs(pcmBlock[i]) > 1.0e30) then
              pcmBlock[i] := 0;
          end
          else
            pcmBlock[i] := 0;
        end;
        AnalysisBlock(ch, @pcmBlock[0], @sub[0]);
        for band := 0 to 31 do
          FXr[ch, gr, band * 18 + blk] := sub[band];
      end;
      { The block type has to be known before the transform, and the subband
        samples it is decided from are now in place. }
      DecideBlockType(ch, gr);
    end;
  { Turn the subband samples into MDCT coefficients, in place of FXr. }
  for ch := 0 to FConfig.Channels - 1 do
    for gr := 0 to 1 do
    begin
      { LAME and every reference encoder put the energy of a steady low band
        signal into bin 0 of band 0 (side info shows big_values = 1). Feeding
        the decoder's sign pattern here would move it to bin 17 instead, which
        is a different signal. The pattern is therefore not applied. }
      { ApplySignPattern(ch, gr); }
      MdctGranule(ch, gr, @FXr[ch, gr, 0]);
      { The decoder will rotate the coefficients on both sides of every subband
        boundary; undo that rotation here so the two cancel. A pure short granule
        is the exception: mp3_l3_decode sets aa_bands to n_long_bands - 1, which
        is -1 when nothing of the granule is long, so the decoder does no alias
        reduction at all and an inverse here would inject a rotation nobody
        undoes. }
      if FBlockType[ch, gr] <> MP3_BLOCK_SHORT then
        ApplyAliasInverse(ch, gr);
      { Report where the granule's energy actually lands: a steady low band
        signal must end up in bin 0..1 of band 0, which is what a reference
        encoder writes (big_values = 1). }
      if MP3EncoderTrace and (FFrameCount < 3) then
      begin
        lmax := 0;
        lidx := 0;
        for li := 0 to 575 do
          if Abs(FXr[ch, gr, li]) > lmax then
          begin
            lmax := Abs(FXr[ch, gr, li]);
            lidx := li;
          end;
        WriteLn(Format('mp3enc: f%d ch%d gr%d strongest bin=%d val=%.5g bv_expected=%d',
          [FFrameCount, ch, gr, lidx, FXr[ch, gr, lidx], lidx div 2 + 1]));
      end;
      ComputeMasking(ch, gr);
      FBaseGain[ch, gr] := EstimateGain(@FXr[ch, gr, 0]);
      ComputeScalefactors(ch, gr);
    end;
  Result := True;
end;

{ Chooses long or short blocks for one granule.

  The decision is made on the subband samples, where a transient is a jump
  between adjacent six sample windows. Energy is summed over all 32 bands for
  each of the three windows and the loudest is compared with the quietest:
  steady material keeps them within a few dB, an attack puts one window far
  above the other two. The ratio threshold is MP3EncoderShortThreshold.

  Two guards keep the switch from being taken for the wrong reason. Silence has
  no ratio worth measuring, and a granule whose energy is negligible cannot
  smear anything audible, so both stay long. }
procedure TMP3Encoder.DecideBlockType(aChannel, aGranule: Integer);
var
  band, blk, w: Integer;
  e: array [0 .. 2] of Double;
  emax, emin: Double;
  useShort: Boolean;
begin
  useShort := False;
  e[0] := 0;
  e[1] := 0;
  e[2] := 0;
  for band := 0 to 31 do
    for blk := 0 to 17 do
      e[blk div 6] := e[blk div 6] + Sqr(FXr[aChannel, aGranule, band * 18 + blk]);
  emax := e[0];
  emin := e[0];
  for w := 1 to 2 do
  begin
    if e[w] > emax then
      emax := e[w];
    if e[w] < emin then
      emin := e[w];
  end;

  { Bitrate floor, measured rather than guessed, and per channel because that is
    where the bits are.

    A short granule carries the same 576 coefficients as a long one but they are
    split across three windows, so the spectrum is far less concentrated and the
    same content costs several times the bits. Below the floor the frame budget
    cannot cover it, and what the rate control then does is not graceful: on
    3 s of dense mono music, all short blocks decoded to 0.9836 correlation at
    112 kbps, 0.9239 at 96 and 0.4452 at 128, against 0.9984 for long blocks at
    the same bitrates - and the 128 kbps file came out 1.83 times too loud with
    its peaks clipped, because the step had been forced so coarse that surviving
    coefficients overshot. From 160 kbps up the same material holds 0.987 to
    0.994. A stereo pair at 320 kbps is 160 per channel and behaves like mono at
    160. }
  if (MP3EncoderShortThreshold > 0) and
     ((MP3EncoderShortMinKbps <= 0) or
      ((FConfig.BitrateKbps div FConfig.Channels) >= MP3EncoderShortMinKbps)) and
     (emax >= 1.0e-9) and (emax > emin * MP3EncoderShortThreshold) then
    useShort := True;

  { A short granule never stands alone in the bitstream: the window that enters
    the mode and the one that leaves it are different shapes from the long
    window, and without them the overlap on both sides of the run is between
    windows that were never designed to meet. So the run opens with a start block
    and the first long granule after it takes the stop window. The state only
    depends on the previous granule, so no look ahead is needed. }
  if useShort then
  begin
    if FShortBefore[aChannel] then
      FBlockType[aChannel, aGranule] := MP3_BLOCK_SHORT
    else
      FBlockType[aChannel, aGranule] := MP3_BLOCK_START;
    Inc(FShortGranules);
  end
  else
  begin
    if FShortBefore[aChannel] then
      FBlockType[aChannel, aGranule] := MP3_BLOCK_STOP
    else
      FBlockType[aChannel, aGranule] := MP3_BLOCK_LONG;
  end;
  FShortBefore[aChannel] := useShort;
end;

{ Inverse of the decoder's alias reduction. Every Layer III decoder rotates the
  eight coefficients on each side of a subband boundary (the cs/ca butterflies
  in mp3_l3_antialias); if the encoder leaves its MDCT coefficients untouched,
  that rotation is not undone but *added*, and the damage is worst exactly where
  a tone sits near a band edge. Measured on single tones at 320 kbps before this
  step: 600 Hz came back at 9 dB SNR and 2000 Hz at 7 dB, while 300 Hz managed
  58 dB. Applying the transpose here makes the decoder's rotation the identity:
  the same tones then measure 69 and 67 dB. Full band sweep after the change:
  72.5 / 71.8 / 69.2 / 69.7 / 67.0 / 70.4 / 68.9 dB at 300..5000 Hz. }
procedure TMP3Encoder.ApplyAliasInverse(aChannel, aGranule: Integer);
const
  { ISO/IEC 11172-3 alias reduction coefficients, the same table the decoder
    uses; cs is the diagonal, ca the coupling term. }
  AA: array [0 .. 15] of Single = (
    0.85749293, 0.88174200, 0.94962865, 0.98331459,
    0.99551782, 0.99916056, 0.99989920, 0.99999316,
    0.51449576, 0.47173197, 0.31337745, 0.18191320,
    0.09457419, 0.04096558, 0.01419856, 0.00369997);
var
  b, i, base: Integer;
  cs, ca, up, dn: Single;
  p: PSingle;
begin
  p := @FXr[aChannel, aGranule, 0];
  for b := 0 to 30 do
  begin
    base := b * 18;
    for i := 0 to 7 do
    begin
      cs := AA[i];
      ca := AA[8 + i];
      up := p[base + 18 + i];
      dn := p[base + 17 - i];
      p[base + 18 + i] := up * cs + dn * ca;
      p[base + 17 - i] := dn * cs - up * ca;
    end;
  end;
end;

{ First guess for the global gain: place the loudest coefficient near the top
  of the codebook range. With q = (|xr| / step)^0.75 and
  step = 2^((gg - MP3_ENC_GAIN_REFERENCE)/4), q = 8000 at the peak implies
  gg = reference + 4*log2(peak) - 4*log2(8000^(4/3)).
  The rate loop then moves the gain up until the frame fits, so this only has
  to be in the right neighbourhood. }
function TMP3Encoder.EstimateGain(aXr: PSingle): Integer;
var
  i: Integer;
  maxAbs: Single;
begin
  maxAbs := 0;
  for i := 0 to 575 do
    if Abs(aXr[i]) > maxAbs then
      maxAbs := Abs(aXr[i]);
  if maxAbs <= 0 then
    Exit(200);
  { 4 * log2(8000^1.3333) = 69.15 }
  Result := Round(MP3_ENC_GAIN_REFERENCE +
    4 * Log2(maxAbs * MP3_ENC_INPUT_SCALE) - 69.15);
  if Result < 0 then
    Result := 0;
  if Result > 255 then
    Result := 255;
end;

{ A count1 quad always covers four coefficients, but the last quad can start at
  index 574 and therefore reach 576 and 577. Those two positions are outside the
  576 coefficient block: in this array they are the first coefficients of the
  next granule, which is planned separately and rewritten before the frame is
  emitted. Reading them directly gave the planner one value and the emitter
  another, the two disagreed by the sign bits of those phantom coefficients, and
  the frame was thrown away as an emit mismatch. Positions past the block have
  to read as zero. }
function TMP3Encoder.Count1Value(aChannel, aGranule, aIndex: Integer): SmallInt;
begin
  if aIndex > 575 then
    Result := 0
  else
    Result := FIs[aChannel, aGranule, aIndex];
end;

function TMP3Encoder.BuildPlan(aChannel, aGranule, aGain: Integer): Boolean;
var
  i, band, pair, lastPair, x, y, bits, regionBits, first, count, t: Integer;
  step, s, peak, t2: Single;
  bstep: array [0 .. MP3_ENC_MAX_BANDS - 1] of Single;
  zeroThr: array [0 .. MP3_ENC_MAX_BANDS - 1] of Single;
  plan: ^TGranulePlan;
  quads, qb, qv, lastNonZero: Integer;
  bestCount1, c1bits, c1best: Integer;
  winPeak: array [0 .. 2] of Double;
  winMul: array [0 .. 2] of Single;
  mulCur: Single;
  wCur, wIdx, wBase, wWidth, wGain: Integer;
  isShort: Boolean;
begin
  plan := @FPlan[aChannel, aGranule];
  plan^.Gain := aGain;
  plan^.RegionPair[0] := 0;
  plan^.RegionPair[1] := 0;
  plan^.RegionPair[2] := 0;
  plan^.Table[0] := 0;
  plan^.Table[1] := 0;
  plan^.Table[2] := 0;
  plan^.Count1Table := 0;
  plan^.Count1Quads := 0;
  plan^.Bits := 0;

  if aGain > 255 then
    aGain := 255;
  if aGain < 0 then
    aGain := 0;
  plan^.Gain := aGain;

  step := Power(2.0, (aGain - MP3_ENC_GAIN_REFERENCE) / 4.0) / MP3_ENC_INPUT_SCALE;
  isShort := FBlockType[aChannel, aGranule] = MP3_BLOCK_SHORT;
  { With scalefactors off every entry is the same number and the division below
    degenerates into the flat one this encoder always used. With them on, each
    band divides by its own step, which is exactly what the decoder multiplies
    back, so the two sides stay consistent by construction. A short granule is
    always flat: ComputeScalefactors zeroes it, so the same code covers it. }
  for i := 0 to FBandCount - 1 do
    bstep[i] := step * FSfStep[FSf[aChannel, aGranule, i]];
  peak := 0;
  for i := 0 to 575 do
    if Abs(FXr[aChannel, aGranule, i]) > peak then
      peak := Abs(FXr[aChannel, aGranule, i]);

  { Per window peaks and the subblock gain they would justify.

    The three windows of a short granule share one global gain, so a single loud
    window forces the other two to be quantised at the coarse step it needs. The
    format offers three bits per window to correct that, and the encoder asks for
    a gain of MP3_ENC_SHORT_GAIN_MAX steps of it - currently none, because every
    non-zero value measured worse; the constant carries the numbers. The peaks are
    still measured and the gain is still formed, so the choice stays a measurement
    instead of a delete, and the trace prints it. }
  plan^.ShortGain[0] := 0;
  plan^.ShortGain[1] := 0;
  plan^.ShortGain[2] := 0;
  winMul[0] := 1;
  winMul[1] := 1;
  winMul[2] := 1;
  if isShort then
  begin
    winPeak[0] := 0;
    winPeak[1] := 0;
    winPeak[2] := 0;
    for wIdx := 0 to MP3_ENC_SHORT_BANDS - 1 do
    begin
      wBase := FShortOffset[wIdx];
      wWidth := (FShortOffset[wIdx + 1] - wBase) div 3;
      for wCur := 0 to 2 do
        for i := 0 to wWidth - 1 do
          if Abs(FXr[aChannel, aGranule, wBase + wCur * wWidth + i]) > winPeak[wCur] then
            winPeak[wCur] := Abs(FXr[aChannel, aGranule, wBase + wCur * wWidth + i]);
    end;
    for wCur := 0 to 2 do
      if (winPeak[wCur] > 0) and (peak > 0) then
      begin
        { One doubling of precision per step, so the gain that would equalise a
          window is the rounded base two logarithm of its peak ratio to the
          granule peak. The decoder's side of this is recorded next to
          MP3_ENC_SHORT_GAIN_MAX, along with why the number written there is
          zero. }
        wGain := Round(Ln(peak / winPeak[wCur]) / Ln(2.0));
        if wGain > MP3_ENC_SHORT_GAIN_MAX then
          wGain := MP3_ENC_SHORT_GAIN_MAX;
        if wGain < 0 then
          wGain := 0;
        plan^.ShortGain[wCur] := Byte(wGain);
        winMul[wCur] := Power(2.0, wGain);
      end;
    if MP3EncoderTrace and (FFrameCount < 2) then
      WriteLn(Format('mp3enc: f%d ch%d gr%d short gains=%d,%d,%d peaks=%.4g/%.4g/%.4g',
        [FFrameCount, aChannel, aGranule, plan^.ShortGain[0], plan^.ShortGain[1],
         plan^.ShortGain[2], winPeak[0], winPeak[1], winPeak[2]]));
  end;

  { What may be thrown away. Two thresholds compete: the peak relative floor,
    which keeps the -100 dB MDCT skirt from becoming +-1 values, and the masked
    threshold, which allows a coefficient the ear cannot hear to go whether or
    not it is loud in absolute terms. The larger of the two wins, so the model
    can only ever remove detail it has a reason to remove. }
  for i := 0 to FBandCount - 1 do
  begin
    zeroThr[i] := peak * MP3_ENC_ZERO_FLOOR;
    if MP3_PSY_ON then
    begin
      { FMasked holds what the whole band may lose, so a single coefficient has
        to be measured against its share of it. Comparing it with the band total
        instead - which this did first - zeroes nearly every band of a quiet
        signal and cost 40 dB before the mistake was found. }
      t2 := FMasked[aChannel, aGranule, i];
      if (t2 > 0) and (FBandOffset[i + 1] > FBandOffset[i]) then
      begin
        t2 := Sqrt(t2 / (FBandOffset[i + 1] - FBandOffset[i]));
        if t2 > zeroThr[i] then
          zeroThr[i] := t2;
      end;
    end;
  end;
  band := 0;
  mulCur := 1;
  for i := 0 to 575 do
  begin
    if isShort then
    begin
      while (band < MP3_ENC_SHORT_BANDS - 1) and (i >= FShortOffset[band + 1]) do
        Inc(band);
      { Which of the three windows this coefficient belongs to, so that its step
        carries that window's subblock gain. }
      wCur := (i - FShortOffset[band]) div ((FShortOffset[band + 1] - FShortOffset[band]) div 3);
      if (wCur >= 0) and (wCur <= 2) then
        mulCur := winMul[wCur];
    end
    else
    begin
      mulCur := 1;
      while (band < FBandCount - 1) and (i >= FBandOffset[band + 1]) do
        Inc(band);
    end;
    if Abs(FXr[aChannel, aGranule, i]) * mulCur <= zeroThr[band] then
      s := 0
    else
    begin
      s := Abs(FXr[aChannel, aGranule, i]) * mulCur / bstep[band];
      if s <= 0 then
        s := 0
      else
      begin
        s := Sqrt(s);
        s := s * Sqrt(s); { x^0.75 without calling Power per coefficient }
      end;
    end;
    if s > MP3_ENC_MAX_QUANT then
      Exit(False); { too coarse for this table; rate loop will raise the gain }
    x := Trunc(s + 0.5);
    if FXr[aChannel, aGranule, i] < 0 then
      x := -x;
    FIs[aChannel, aGranule, i] := SmallInt(x);
  end;

  { big_values: pairs up to the last one containing a magnitude above one. }
  lastPair := -1;
  for pair := 287 downto 0 do
  begin
    x := Abs(FIs[aChannel, aGranule, pair * 2]);
    y := Abs(FIs[aChannel, aGranule, pair * 2 + 1]);
    if (x > 1) or (y > 1) then
    begin
      lastPair := pair;
      Break;
    end;
  end;
  plan^.BigValues := lastPair + 1;

  { Regions cover bands 0..5, 6..11 and 12..end; convert to pair indices and
    clamp to big_values. A short granule gets the fixed split the format
    prescribes: region0_count is eight band entries - two bands plus two windows
    of the third - and region 1 runs to the end, which is why a short granule
    carries only two table selects. }
  if isShort then
  begin
    plan^.RegionPair[0] := Min(FShortRegion0, plan^.BigValues * 2) div 2;
    plan^.RegionPair[1] := plan^.BigValues;
    plan^.RegionPair[2] := plan^.BigValues;
  end
  else if FBlockType[aChannel, aGranule] <> MP3_BLOCK_LONG then
  begin
    { A start or stop granule is a long spectrum written with the switching side
      information, which has no region counts: the decoder fixes region0_count at
      seven bands and lets region 1 run to big_values. Two table selects, not
      three. }
    plan^.RegionPair[0] := Min(FBandOffset[Min(7, FBandCount)], plan^.BigValues * 2) div 2;
    plan^.RegionPair[1] := plan^.BigValues;
    plan^.RegionPair[2] := plan^.BigValues;
  end
  else
  begin
    plan^.RegionPair[0] := Min(FBandOffset[Min(6, FBandCount)], plan^.BigValues * 2) div 2;
    plan^.RegionPair[1] := Min(FBandOffset[Min(12, FBandCount)], plan^.BigValues * 2) div 2;
    plan^.RegionPair[2] := plan^.BigValues;
  end;

  bits := 0;
  first := 0;
  for t := 0 to 2 do
  begin
    count := plan^.RegionPair[t] - first;
    if count > 0 then
    begin
      plan^.Table[t] := MP3HuffChooseTable(@FIs[aChannel, aGranule, first * 2], count, regionBits);
      if plan^.Table[t] < 0 then
        Exit(False); { no codebook covers this run: coarsen the gain }
      Inc(bits, regionBits);
    end
    else
      plan^.Table[t] := 1;
    first := plan^.RegionPair[t];
  end;

  { Count1: everything from 2*big_values onwards is -1/0/+1. Encode only the
    quads that still contain a non-zero value; the decoder stops at the
    declared bit length and leaves the rest zero. }
  lastNonZero := -1;
  for i := 575 downto plan^.BigValues * 2 do
    if FIs[aChannel, aGranule, i] <> 0 then
    begin
      lastNonZero := i;
      Break;
    end;
  if lastNonZero >= 0 then
  begin
    quads := (lastNonZero - plan^.BigValues * 2) div 4 + 1;
    plan^.Count1Quads := quads;
    c1best := High(Integer);
    bestCount1 := 0;
    for t := 0 to 1 do
    begin
      c1bits := 0;
      for qb := 0 to quads - 1 do
      begin
        qv := plan^.BigValues * 2 + qb * 4;
        Inc(c1bits, MP3HuffCount1Cost(t, Count1Value(aChannel, aGranule, qv),
          Count1Value(aChannel, aGranule, qv + 1),
          Count1Value(aChannel, aGranule, qv + 2),
          Count1Value(aChannel, aGranule, qv + 3)));
      end;
      if c1bits < c1best then
      begin
        c1best := c1bits;
        bestCount1 := t;
      end;
    end;
    plan^.Count1Table := bestCount1;
    Inc(bits, c1best);
  end;

  { The scalefactors are part of this granule's part2_3_length: they are written
    in front of the Huffman data, so the length the decoder is told has to cover
    them or the tail of the granule is read as the next one's data. }
  plan^.Bits := bits + FSfBits[aChannel, aGranule];
  { A granule's length field is 12 bits wide. }
  if bits > 4090 then
    Result := False
  else
    Result := True;
end;

function TMP3Encoder.PlanBits(aChannel, aGranule: Integer): Integer;
begin
  Result := FPlan[aChannel, aGranule].Bits;
end;

{ Builds the masked threshold of every band for one granule.

  This is what the encoder was missing, and the reason scalefactors measured as
  a loss before they had it: without a threshold the only thing a band could be
  compared against was its own peak, and equalising relative error across bands
  is the wrong objective. Here each band is told how much noise it can hide, and
  the quantiser is then free to spend bits where the ear is paying attention.

  Two simplifications are deliberate. The bands are treated as one Bark each
  rather than converted properly, which stretches the spreading at low
  frequencies where the bands are narrower than a Bark - the model is then
  slightly too generous below 1 kHz. And there is no absolute threshold of
  hearing: without a calibrated SPL there would be nothing to hang it on, so the
  existing peak relative floor stays as the hard stop instead. }
procedure TMP3Encoder.ComputeMasking(aChannel, aGranule: Integer);
var
  b, j, i, d: Integer;
  e, acc, wsum, w: Double;
begin
  for b := 0 to MP3_ENC_MAX_BANDS - 1 do
  begin
    FMasked[aChannel, aGranule, b] := 0;
    FBandEnergy[aChannel, aGranule, b] := 0;
  end;
  if not MP3_PSY_ON then
    Exit;
  { The model works on the long band grid; a short granule would index the wrong
    bands. Short granules are flat by construction anyway (ComputeScalefactors
    zeroes them), so there is nothing for a threshold to drive. }
  if FBlockType[aChannel, aGranule] = MP3_BLOCK_SHORT then
    Exit;

  for b := 0 to FBandCount - 1 do
  begin
    e := 0;
    for i := FBandOffset[b] to FBandOffset[b + 1] - 1 do
      e := e + Sqr(FXr[aChannel, aGranule, i]);
    FBandEnergy[aChannel, aGranule, b] := e;
  end;

  for b := 0 to FBandCount - 1 do
  begin
    acc := 0;
    wsum := 0;
    for j := 0 to FBandCount - 1 do
    begin
      d := b - j;
      if d = 0 then
        w := 1
      else if d > 0 then
        w := Power(10.0, -(MP3_PSY_SPREAD_UP * d) / 10.0)
      else
        w := Power(10.0, -(MP3_PSY_SPREAD_DOWN * (-d)) / 10.0);
      acc := acc + FBandEnergy[aChannel, aGranule, j] * w;
      wsum := wsum + w;
    end;
    { Dividing by the weight sum is what keeps a flat spectrum flat. Without it
      every threshold comes out some 20 dB too high and the encoder throws away
      detail the ear can hear, which is a mistake this model would otherwise
      inherit from every naive implementation of it. }
    if wsum > 0 then
      FMasked[aChannel, aGranule, b] := acc / wsum * Power(10.0, -MP3_PSY_TNMR_DB / 10.0);
  end;
end;

procedure TMP3Encoder.ComputeScalefactors(aChannel, aGranule: Integer);
const
  { A long block carries its scalefactor bands in four groups of 6, 5, 5 and 5.
    Groups 0 and 1 are sent with slen1 bits, groups 2 and 3 with slen2, and the
    two widths are whatever mp3_scfc_decode returns for scalefac_compress. }
  GroupCount: array [0 .. 3] of Integer = (6, 5, 5, 5);
  { mp3_scfc_decode expanded to (slen1, slen2). Only sixteen combinations exist,
    so a pattern that asks for more precision than the widest entry is clamped. }
  Slen: array [0 .. 15, 0 .. 1] of Integer = (
    (0, 0), (0, 1), (0, 2), (0, 3), (3, 0), (1, 1), (1, 2), (1, 3),
    (2, 1), (2, 2), (2, 3), (3, 1), (3, 2), (3, 3), (4, 2), (4, 3));
var
  b, i, c, best, bestBits, want: Integer;
  peak, bandPeak: Single;
  need1, need2, cap1, cap2: Integer;
  step, q, need: Double;
  width: Integer;
begin
  { Flat mode leaves everything at zero, which is the bitstream version 1.1 wrote.
    A short granule is flat in every build: its 39 scalefactors and three subblock
    gains are a separate code path (groups of 9, 9, 6 and 12 with the last band's
    three entries forced to zero), and the measurements that turned per band
    scaling off for long blocks apply to it unchanged. }
  if (not MP3_SF_ON) or (FBlockType[aChannel, aGranule] = MP3_BLOCK_SHORT) then
  begin
    for b := 0 to MP3_ENC_MAX_BANDS - 1 do
      FSf[aChannel, aGranule, b] := 0;
    FSfCompress[aChannel, aGranule] := 0;
    FSfSlen1[aChannel, aGranule] := 0;
    FSfSlen2[aChannel, aGranule] := 0;
    FSfBits[aChannel, aGranule] := 0;
    Exit;
  end;

  for b := 0 to MP3_ENC_MAX_BANDS - 1 do
    FSf[aChannel, aGranule, b] := 0;

  peak := 0;
  for i := 0 to 575 do
    if Abs(FXr[aChannel, aGranule, i]) > peak then
      peak := Abs(FXr[aChannel, aGranule, i]);

  if MP3_PSY_ON then
  begin
    { The step the global gain already implies, in coefficient units. Each band
      then asks for the scalefactor that brings its own step down to what its
      masked threshold allows, and zero when the global step is already coarser
      than the band can afford to notice. }
    step := Power(2.0, (FBaseGain[aChannel, aGranule] - MP3_ENC_GAIN_REFERENCE) / 4.0) /
      MP3_ENC_INPUT_SCALE;
    for b := 0 to FBandCount - 1 do
    begin
      width := FBandOffset[b + 1] - FBandOffset[b];
      need := FMasked[aChannel, aGranule, b];
      if (need > 0) and (width > 0) and (step > 0) then
      begin
        { Uniform quantisation of width coefficients at step q puts q^2/12 of
          noise into each of them, so the band's total noise is width*q^2/12 and
          the step that exactly spends the allowance is this one. }
        q := Sqrt(12.0 * need / width);
        if q < step then
          want := Round(2.0 * (Ln(step / q) / Ln(2.0)))
        else
          want := 0;
      end
      else
        want := 0;
      if want < 0 then
        want := 0
      else if want > MP3_SF_MAX then
        want := MP3_SF_MAX;
      FSf[aChannel, aGranule, b] := want;
    end;
  end
  else if peak > 0 then
    for b := 0 to FBandCount - 1 do
    begin
      bandPeak := 0;
      for i := FBandOffset[b] to FBandOffset[b + 1] - 1 do
        if Abs(FXr[aChannel, aGranule, i]) > bandPeak then
          bandPeak := Abs(FXr[aChannel, aGranule, i]);
      if bandPeak > 0 then
      begin
        { How far this band sits below the granule peak, in scalefactor units of
          3.01 dB each, scaled by alpha. A band 24 dB down asks for eight steps
          of extra precision; anything past fifteen is clamped, which caps the
          refinement at 45 dB. The factor two in front comes from the decoder's
          exponent of sf/2 rather than sf/4. }
        want := Round(MP3_SF_ALPHA * 2.0 * (Ln(peak / bandPeak) / Ln(2.0)));
        if want < 0 then
          want := 0
        else if want > MP3_SF_MAX then
          want := MP3_SF_MAX;
        FSf[aChannel, aGranule, b] := want;
      end;
    end;

  need1 := 0;
  need2 := 0;
  for b := 0 to 10 do
    if FSf[aChannel, aGranule, b] > need1 then
      need1 := FSf[aChannel, aGranule, b];
  for b := 11 to 20 do
    if FSf[aChannel, aGranule, b] > need2 then
      need2 := FSf[aChannel, aGranule, b];

  { Cheapest entry that can carry both halves of the pattern. The cost is
    11 * slen1 + 10 * slen2 bits and it is paid whether the values are zero or
    not, which is why the search starts at the narrowest pair that fits. }
  best := 0;
  bestBits := MaxInt;
  for c := 0 to 15 do
    if (Slen[c, 0] >= need1) and (Slen[c, 1] >= need2) then
    begin
      b := 11 * Slen[c, 0] + 10 * Slen[c, 1];
      if b < bestBits then
      begin
        bestBits := b;
        best := c;
      end;
    end;
  if bestBits = MaxInt then
  begin
    best := 15;   { (4, 3), the widest entry there is }
    bestBits := 11 * 4 + 10 * 3;
  end;

  cap1 := (1 shl Slen[best, 0]) - 1;
  cap2 := (1 shl Slen[best, 1]) - 1;
  for b := 0 to 10 do
    if FSf[aChannel, aGranule, b] > cap1 then
      FSf[aChannel, aGranule, b] := cap1;
  for b := 11 to 20 do
    if FSf[aChannel, aGranule, b] > cap2 then
      FSf[aChannel, aGranule, b] := cap2;

  FSfCompress[aChannel, aGranule] := best;
  FSfSlen1[aChannel, aGranule] := Slen[best, 0];
  FSfSlen2[aChannel, aGranule] := Slen[best, 1];
  FSfBits[aChannel, aGranule] := bestBits;
end;

procedure TMP3Encoder.EmitScalefactors(var aWriter: TMP3BitWriter; aChannel, aGranule: Integer);
const
  GroupCount: array [0 .. 3] of Integer = (6, 5, 5, 5);
var
  g, k, bits, idx: Integer;
begin
  if not MP3_SF_ON then
    Exit;
  { Scalefactors are the first thing in part2_3 data, in band order, one group
    after the other. A group whose width is zero sends nothing at all, but its
    bands still occupy their places in the pattern. }
  idx := 0;
  for g := 0 to 3 do
  begin
    if g < 2 then
      bits := FSfSlen1[aChannel, aGranule]
    else
      bits := FSfSlen2[aChannel, aGranule];
    if bits = 0 then
      Inc(idx, GroupCount[g])
    else
      for k := 0 to GroupCount[g] - 1 do
      begin
        MP3BWPutBits(aWriter, LongWord(FSf[aChannel, aGranule, idx]), bits);
        Inc(idx);
      end;
  end;
end;

procedure TMP3Encoder.EmitGranule(var aWriter: TMP3BitWriter; aChannel, aGranule: Integer);
var
  plan: ^TGranulePlan;
  t, first, pair, q, qv, i, startBits: Integer;
begin
  plan := @FPlan[aChannel, aGranule];
  startBits := aWriter.BitPos;
  EmitScalefactors(aWriter, aChannel, aGranule);
  first := 0;
  for t := 0 to 2 do
  begin
    for pair := first to plan^.RegionPair[t] - 1 do
    begin
      i := pair * 2;
      MP3HuffPutPair(aWriter, plan^.Table[t], FIs[aChannel, aGranule, i],
        FIs[aChannel, aGranule, i + 1]);
    end;
    first := plan^.RegionPair[t];
  end;
  for q := 0 to plan^.Count1Quads - 1 do
  begin
    qv := plan^.BigValues * 2 + q * 4;
    MP3HuffPutCount1(aWriter, plan^.Count1Table,
      Count1Value(aChannel, aGranule, qv),
      Count1Value(aChannel, aGranule, qv + 1),
      Count1Value(aChannel, aGranule, qv + 2),
      Count1Value(aChannel, aGranule, qv + 3));
  end;
  if MP3EncoderTrace and (aWriter.BitPos - startBits <> plan^.Bits) then
    WriteLn(Format('mp3enc: granule ch=%d gr=%d emit=%d planned=%d big=%d c1=%d',
      [aChannel, aGranule, aWriter.BitPos - startBits, plan^.Bits,
       plan^.BigValues, plan^.Count1Quads]));
end;

procedure TMP3Encoder.WriteSideInfo(var aWriter: TMP3BitWriter; aMainDataBegin: Integer);
var
  gr, ch: Integer;
begin
  MP3BWPutBits(aWriter, LongWord(aMainDataBegin), 9);
  if FConfig.Channels = 1 then
    MP3BWPutBits(aWriter, 0, 5)
  else
    MP3BWPutBits(aWriter, 0, 3);
  for ch := 0 to FConfig.Channels - 1 do
    MP3BWPutBits(aWriter, 0, 4); { scfsi, unused with flat scalefactors }

  for gr := 0 to 1 do
    for ch := 0 to FConfig.Channels - 1 do
    begin
      with FPlan[ch, gr] do
      begin
        MP3BWPutBits(aWriter, LongWord(Bits), 12);
        MP3BWPutBits(aWriter, LongWord(BigValues), 9);
        MP3BWPutBits(aWriter, LongWord(Gain), 8);
        MP3BWPutBits(aWriter, LongWord(FSfCompress[ch, gr]), 4); { scalefac_compress }
        if FBlockType[ch, gr] <> MP3_BLOCK_LONG then
        begin
          { Window switching. The format drops table_select[2] and both region
            counts here and spends the rest on the three subblock gains, so the
            granule stays 59 bits. A start or stop block writes no gains - the
            fields exist in this layout but only a short granule uses them - and
            carries its own block type. }
          MP3BWPutBits(aWriter, 1, 1); { window_switching }
          MP3BWPutBits(aWriter, LongWord(FBlockType[ch, gr]), 2);
          MP3BWPutBits(aWriter, 0, 1); { mixed_block_flag }
          MP3BWPutBits(aWriter, LongWord(Table[0]), 5);
          MP3BWPutBits(aWriter, LongWord(Table[1]), 5);
          if FBlockType[ch, gr] = MP3_BLOCK_SHORT then
          begin
            MP3BWPutBits(aWriter, LongWord(ShortGain[0]), 3);
            MP3BWPutBits(aWriter, LongWord(ShortGain[1]), 3);
            MP3BWPutBits(aWriter, LongWord(ShortGain[2]), 3);
          end
          else
            MP3BWPutBits(aWriter, 0, 9); { subblock_gain, unused by 1 and 3 }
        end
        else
        begin
          MP3BWPutBits(aWriter, 0, 1); { window_switching: long block }
          MP3BWPutBits(aWriter, LongWord(Table[0]), 5);
          MP3BWPutBits(aWriter, LongWord(Table[1]), 5);
          MP3BWPutBits(aWriter, LongWord(Table[2]), 5);
          MP3BWPutBits(aWriter, 5, 4);  { region0_count: 6 bands }
          MP3BWPutBits(aWriter, 5, 3);  { region1_count: 6 bands }
        end;
        MP3BWPutBits(aWriter, 0, 1);  { preflag }
        MP3BWPutBits(aWriter, 0, 1);  { scalefac_scale }
        MP3BWPutBits(aWriter, LongWord(Count1Table), 1);
      end;
    end;
end;

{ Target gain for one granule from a signal to noise ratio target.

  The model: the quantiser rounds a coefficient to the nearest multiple of the
  step in the companded domain, so the reconstruction error of one coefficient
  is uniform inside +-step/2 with variance step^2/12, independent of the
  coefficient. A granule has nz coefficients above the zero floor, so the error
  energy is nz*step^2/12 against a signal energy that is simply the sum of
  squares. Inverting that for a target SNR gives the step, and the step gives
  the gain through the same relation BuildPlan uses.

  It is a control signal, not a measurement. Two things make the result coarser
  than the target: a coefficient quantised to zero contributes its whole value
  to the error rather than step/2, and the Huffman coder still has to fit the
  frame. The VBR test prints target and measured SNR side by side so the gap is
  visible instead of claimed away. }
function TMP3Encoder.TargetGainForSnr(aChannel, aGranule: Integer; aSnrDb: Single): Integer;
var
  i, nz: Integer;
  peak, energy, step, x: Double;
begin
  peak := 0;
  energy := 0;
  for i := 0 to 575 do
  begin
    x := FXr[aChannel, aGranule, i];
    energy := energy + x * x;
    if Abs(x) > peak then
      peak := Abs(x);
  end;
  nz := 0;
  if peak > 0 then
    for i := 0 to 575 do
      if Abs(FXr[aChannel, aGranule, i]) > peak * MP3_ENC_ZERO_FLOOR then
        Inc(nz);
  { Silence has no ratio to hit; the coarsest gain encodes it in the fewest
    side info bits and the frame comes out at the lowest bitrate. }
  if (energy <= 0) or (nz = 0) then
    Exit(255);
  step := Sqrt(12 * energy / (nz * Power(10, aSnrDb / 10)));
  Result := Round(MP3_ENC_GAIN_REFERENCE + 4 * Log2(step * MP3_ENC_INPUT_SCALE));
  if Result < 0 then
    Result := 0;
  if Result > 255 then
    Result := 255;
end;

{ Actual signal to noise ratio of a granule that is already planned at aGain,
  measured against the reconstruction the decoder will produce: every
  coefficient is pushed back through q^(4/3)*step, the same relation
  mp3_l3_huffman uses on the other side, and the error is summed over all 576
  positions including the ones the zero floor removed.

  TargetGainForSnr is a model and it is optimistic by several dB - half a step
  of error is not what a coefficient quantised to zero costs, and the companded
  domain makes the error grow with amplitude. This is the measurement the
  variable bitrate path closes the loop with, so the number in the configuration
  is the number a caller gets rather than a number that was hoped for. }
function TMP3Encoder.MeasuredSnrDb(aChannel, aGranule, aGain: Integer): Double;
var
  i, q: Integer;
  step, x, rec, sig, err: Double;
begin
  step := Power(2.0, (aGain - MP3_ENC_GAIN_REFERENCE) / 4.0) / MP3_ENC_INPUT_SCALE;
  sig := 0;
  err := 0;
  for i := 0 to 575 do
  begin
    x := FXr[aChannel, aGranule, i];
    q := FIs[aChannel, aGranule, i];
    if q = 0 then
      rec := 0
    else if q > 0 then
      rec := Power(q, 4 / 3) * step
    else
      rec := -Power(-q, 4 / 3) * step;
    sig := sig + x * x;
    err := err + Sqr(x - rec);
  end;
  if err <= 0 then
    Exit(240);
  if sig <= 0 then
    Exit(0);
  Result := 10 * Log10(sig / err);
end;

{ Header, side info and payload for a plan that is already in FPlan. Both rate
  control paths end here, so the parts that must agree with the decoder cannot
  drift apart between them. }
function TMP3Encoder.EmitPlannedFrame(var aFrameData: TBytes; aTotalBits: Integer;
  aPadding: Boolean): Boolean;
var
  dataW, sideW: TMP3BitWriter;
  gr, ch, dataBytes: Integer;
  hdr: LongWord;
begin
  Result := False;

  hdr := HeaderBits(aPadding);
  SetLength(aFrameData, FFrameBytes);
  FillChar(aFrameData[0], FFrameBytes, 0);
  aFrameData[0] := Byte(hdr shr 24);
  aFrameData[1] := Byte(hdr shr 16);
  aFrameData[2] := Byte(hdr shr 8);
  aFrameData[3] := Byte(hdr);

  MP3BWInit(dataW, FPayloadBytes + 16);
  for gr := 0 to 1 do
    for ch := 0 to FConfig.Channels - 1 do
      EmitGranule(dataW, ch, gr);
  dataBytes := MP3BWByteCount(dataW);

  { The bit lengths written into the side info must describe exactly the bits
    emitted; any mismatch here means the plan and the emitter disagree. }
  if (dataW.BitPos <> aTotalBits) or (dataBytes > FPayloadBytes) then
  begin
    if MP3EncoderTrace then
      WriteLn(Format('mp3enc: frame %d emit mismatch bitpos=%d planned=%d bytes=%d capacity=%d',
        [FFrameCount, dataW.BitPos, aTotalBits, dataBytes, FPayloadBytes]));
    MP3BWClear(dataW);
    Exit;
  end;

  MP3BWInit(sideW, FSideInfoBytes + 4);
  WriteSideInfo(sideW, 0);
  if MP3BWByteCount(sideW) <> FSideInfoBytes then
  begin
    if MP3EncoderTrace then
      WriteLn(Format('mp3enc: side info size %d, expected %d',
        [MP3BWByteCount(sideW), FSideInfoBytes]));
    MP3BWClear(sideW);
    MP3BWClear(dataW);
    Exit;
  end;
  CopyPtr(@sideW.Data[0], @aFrameData[4], FSideInfoBytes);
  MP3BWClear(sideW);

  if dataBytes > 0 then
    CopyPtr(@dataW.Data[0], @aFrameData[4 + FSideInfoBytes], dataBytes);
  MP3BWClear(dataW);

  Result := True;
end;

{ Frame geometry, decided before anything is coded: the padding accumulator only
  depends on how many frames went out, so both sizes are known up front. Rate
  control needs them before it plans, and so does the reservoir. }
function TMP3Encoder.MeasureFrame(out aFrameBytes, aPayloadBytes: Integer;
  out aPadding: Boolean): Boolean;
begin
  Result := False;
  FPadAccum := FPadAccum + (Int64(144) * FConfig.BitrateKbps * 1000 mod FConfig.SampleRate);
  if FPadAccum >= FConfig.SampleRate then
  begin
    aPadding := True;
    Dec(FPadAccum, FConfig.SampleRate);
  end
  else
    aPadding := False;
  aFrameBytes := (MP3_ENC_FRAME_SAMPLES * FConfig.BitrateKbps * 125) div FConfig.SampleRate +
    Ord(aPadding);
  aPayloadBytes := aFrameBytes - MP3_HEADER_BYTES - FSideInfoBytes;
  Result := aPayloadBytes > 0;
end;

{ Codes one frame's main data and reports how many bytes it took. Placement is
  not this function's business any more: the bit reservoir lets a frame that
  needs more room than its own payload start inside the slack earlier frames left
  behind, and only the caller knows how much room a frame really has.

  aBudgetBytes is that room - the payload plus the reservoir history in front of
  it. The rate control loop treats it as the frame budget, so a frame with slack
  behind it can afford a finer quantiser instead of coarsening. Pass the payload
  alone and the behaviour is what it was before the reservoir existed. }
function TMP3Encoder.AssembleFrame(aFrameBytes, aBudgetBytes: Integer;
  var aData: TBytes; out aBits: Integer): Boolean;
var
  ch, gr, delta, totalBits, targetBits: Integer;
  lo, hi, mid, midBits: Integer;
  slack, bestCost, cost, cur, bestC, bestG: Integer;
  dataW: TMP3BitWriter;

  { Plans every granule of the frame at FBaseGain + aDelta and reports whether
    the result encodes and fits the budget. Plans the last call produced stay in
    FPlan, so the caller must call it once more for the chosen offset. }
  function PlanFits(aDelta: Integer; out aBits: Integer): Boolean;
  var
    g, c: Integer;
  begin
    aBits := 0;
    Result := True;
    for g := 0 to 1 do
      for c := 0 to FConfig.Channels - 1 do
      begin
        if not BuildPlan(c, g, FBaseGain[c, g] + aDelta) then
        begin
          Result := False;
          Exit;
        end;
        Inc(aBits, FPlan[c, g].Bits);
      end;
    Result := Result and (aBits <= targetBits);
  end;

begin
  Result := False;
  aData := nil;
  aBits := 0;
  FFrameBytes := aFrameBytes;
  FPayloadBytes := aFrameBytes - MP3_HEADER_BYTES - FSideInfoBytes;
  if (FPayloadBytes <= 0) or (aBudgetBytes < FPayloadBytes) then
    Exit;
  targetBits := aBudgetBytes * 8;

  { Rate control. EstimateGain maps the loudest coefficient onto the top of the
    quantiser range, which fixes quality but ignores the frame budget: a pure
    tone would then spend 300 of 1500 bits and collapse to three coefficients.
    Bits fall monotonically as the offset grows, so search the offset that is
    finest (most negative) while the frame still fits its budget. The window is
    wide enough to cover full silence (offset positive, coarsening) and full
    budget use (offset negative, refining); BuildPlan clamps the final gain to
    0..255, so out-of-range offsets simply saturate. }
  PlanFits(0, totalBits);
  delta := 0;
  lo := -96;
  hi := 96;
  if not PlanFits(hi, totalBits) then
  begin
    if MP3EncoderTrace then
      WriteLn(Format('mp3enc: frame %d no plan at coarsest offset target=%d',
        [FFrameCount, targetBits]));
    Exit;
  end;
  if not PlanFits(lo, totalBits) then
  begin
    { Monotone search for the smallest offset that still fits. }
    { Midpoint must use a non-negative span: Pascal's div truncates toward
      zero, so (lo + hi) div 2 sticks at 0 when lo = -1 and hi = 0. }
    while lo < hi do
    begin
      mid := lo + (hi - lo) div 2;
      if PlanFits(mid, midBits) then
        hi := mid
      else
        lo := mid + 1;
    end;
  end
  else
    hi := lo;
  delta := hi;
  { Materialise the plan for the offset that was finally chosen. }
  if not PlanFits(delta, totalBits) then
  begin
    if MP3EncoderTrace then
      WriteLn(Format('mp3enc: frame %d refine failed delta=%d target=%d',
        [FFrameCount, delta, targetBits]));
    Exit;
  end;

  { Where the equal offset is a waste. The bisection finds the smallest offset
    that fits and stops; whatever room is left over is not spent at all, and the
    granules within a frame rarely want the same step. One granule refinement
    step costs a single plan each, so the search below tries all of them and
    keeps the one that buys the most precision per bit. }
  if MP3_ENC_PERGRANULE then
  begin
    for gr := 0 to 1 do
      for ch := 0 to FConfig.Channels - 1 do
        FDeltaGr[ch, gr] := delta;
    slack := targetBits - totalBits;
    if slack > 32 then
    begin
      bestCost := MaxInt;
      bestC := -1;
      bestG := -1;
      for gr := 0 to 1 do
        for ch := 0 to FConfig.Channels - 1 do
        begin
          { Building the candidate overwrites this granule's plan, which is why
            every granule is rebuilt from its final offset below. }
          cur := FPlan[ch, gr].Bits;
          if (FDeltaGr[ch, gr] > -96) and
             BuildPlan(ch, gr, FBaseGain[ch, gr] + FDeltaGr[ch, gr] - 1) then
          begin
            cost := FPlan[ch, gr].Bits - cur;
            if (cost <= slack) and (cost < bestCost) then
            begin
              bestCost := cost;
              bestC := ch;
              bestG := gr;
            end;
          end;
        end;
      if bestC >= 0 then
        Dec(FDeltaGr[bestC, bestG]);
    end;
    totalBits := 0;
    for gr := 0 to 1 do
      for ch := 0 to FConfig.Channels - 1 do
      begin
        if not BuildPlan(ch, gr, FBaseGain[ch, gr] + FDeltaGr[ch, gr]) then
        begin
          if MP3EncoderTrace then
            WriteLn(Format('mp3enc: frame %d per granule rebuild failed', [FFrameCount]));
          Exit;
        end;
        Inc(totalBits, FPlan[ch, gr].Bits);
      end;
    if totalBits > targetBits then
      Exit;
  end;

  if MP3EncoderTrace and (FFrameCount = 0) then
    WriteLn(Format('mp3enc: frame 0 delta=%d bits=%d target=%d gains=%d,%d',
      [delta, totalBits, targetBits, FPlan[0, 0].Gain, FPlan[0, 1].Gain]));

  { The side info states each granule's bit length, so the emitter has to agree
    with the plan to the bit; the reservoir moves bytes, never bits. }
  MP3BWInit(dataW, targetBits div 8 + 16);
  for gr := 0 to 1 do
    for ch := 0 to FConfig.Channels - 1 do
      EmitGranule(dataW, ch, gr);
  if dataW.BitPos <> totalBits then
  begin
    if MP3EncoderTrace then
      WriteLn(Format('mp3enc: frame %d emit mismatch bitpos=%d planned=%d',
        [FFrameCount, dataW.BitPos, totalBits]));
    MP3BWClear(dataW);
    Exit;
  end;
  SetLength(aData, MP3BWByteCount(dataW));
  if Length(aData) > aBudgetBytes then
  begin
    MP3BWClear(dataW);
    Exit;
  end;
  if Length(aData) > 0 then
    CopyPtr(@dataW.Data[0], @aData[0], Length(aData));
  MP3BWClear(dataW);
  aBits := totalBits;
  Result := True;
end;
{ Variable bitrate. The frame's quality is fixed first - one gain per granule
  from the SNR target - and the bitrate is then the smallest Layer III index
  whose payload holds those plans. The constant path searches the other way
  round, a bitrate first and the gain that fits it; both end in the same
  emitter, and when the chosen gain is the same the bytes are the same.

  Silence is the case that shows why the order matters: a digital-silence
  granule plans at 255 with a handful of bits, so the frame drops to 32 kbps
  instead of burning the configured bitrate on nothing. }
function TMP3Encoder.AssembleVbrFrame(var aFrameData: TBytes): Boolean;
var
  c, gr, idx, totalBits, fb, pay, gain, guard, d: Integer;
  snr: Double;
  gains: array [0 .. 1, 0 .. 1] of Integer;
begin
  Result := False;
  totalBits := 0;

  for gr := 0 to 1 do
    for c := 0 to FConfig.Channels - 1 do
    begin
      gain := TargetGainForSnr(c, gr, FConfig.VbrTargetSnr);
      { The target can land finer than the codebooks can represent on a very
        peaky granule; coarsen one step at a time until BuildPlan accepts it.
        The loop is bounded because 255 always plans. }
      while (gain <= 255) and not BuildPlan(c, gr, gain) do
        Inc(gain);
      if gain > 255 then
        Exit;

      { Close the loop on the real quantiser. One gain step moves the error by
        about 1.5 dB because the step doubles every four of them; the measured
        value decides the next guess, so the model above only has to be in the
        right neighbourhood. Three passes are enough for the model to be within
        8 dB, and the loop stops as soon as the target is met. }
      for guard := 1 to 3 do
      begin
        snr := MeasuredSnrDb(c, gr, gain);
        if snr >= FConfig.VbrTargetSnr - 0.5 then
          Break;
        d := Round((FConfig.VbrTargetSnr - snr) / 1.5);
        if d < 1 then
          d := 1;
        if gain - d < 0 then
          d := gain;
        if d = 0 then
          Break;
        Dec(gain, d);
        while (gain <= 255) and not BuildPlan(c, gr, gain) do
          Inc(gain);
        if gain > 255 then
          Exit;
      end;
      gains[c, gr] := FPlan[c, gr].Gain;
      Inc(totalBits, FPlan[c, gr].Bits);
    end;

  { Smallest index whose payload holds the plan. Layer III indexes run 1..14,
    32 to 320 kbps. }
  idx := 0;
  for c := 1 to 14 do
  begin
    fb := (MP3_ENC_FRAME_SAMPLES * MP3EncoderKbpsForIndex(c) * 125) div FConfig.SampleRate;
    pay := fb - MP3_HEADER_BYTES - FSideInfoBytes;
    if pay * 8 >= totalBits then
    begin
      idx := c;
      Break;
    end;
  end;

  { The target did not fit even at 320 kbps: coarsen all granules together
    until it does. Same monotone direction as the constant path, just in the
    other control variable. }
  if idx = 0 then
  begin
    idx := 14;
    guard := 0;
    while guard < 256 do
    begin
      Inc(guard);
      fb := (MP3_ENC_FRAME_SAMPLES * MP3EncoderKbpsForIndex(idx) * 125) div FConfig.SampleRate;
      pay := fb - MP3_HEADER_BYTES - FSideInfoBytes;
      if totalBits <= pay * 8 then
        Break;
      totalBits := 0;
      for gr := 0 to 1 do
        for c := 0 to FConfig.Channels - 1 do
        begin
          if gains[c, gr] < 255 then
            Inc(gains[c, gr]);
          if not BuildPlan(c, gr, gains[c, gr]) then
            Exit;
          Inc(totalBits, FPlan[c, gr].Bits);
        end;
    end;
  end;

  FBitrateIndex := idx;
  fb := (MP3_ENC_FRAME_SAMPLES * MP3EncoderKbpsForIndex(idx) * 125) div FConfig.SampleRate;
  pay := fb - MP3_HEADER_BYTES - FSideInfoBytes;
  if totalBits > pay * 8 then
    Exit;
  FFrameBytes := fb;
  FPayloadBytes := pay;

  Result := EmitPlannedFrame(aFrameData, totalBits, False);
end;

procedure TMP3Encoder.WriteInfoFrame(aStream: TCore_Stream; aAudioFrames: Integer);
var
  hdr: LongWord;
  frame: TBytes;
  w: TMP3BitWriter;
  totalBytes: Int64;
  v: LongWord;
begin
  FFrameBytes := (MP3_ENC_FRAME_SAMPLES * FConfig.BitrateKbps * 125) div FConfig.SampleRate;
  FPayloadBytes := FFrameBytes - MP3_HEADER_BYTES - FSideInfoBytes;
  SetLength(frame, FFrameBytes);
  FillChar(frame[0], FFrameBytes, 0);

  { The Info frame carries no audio. }
  hdr := HeaderBits(False);
  frame[0] := Byte(hdr shr 24);
  frame[1] := Byte(hdr shr 16);
  frame[2] := Byte(hdr shr 8);
  frame[3] := Byte(hdr);

  { Xing tag. A constant stream says "Info" and carries frames + bytes; a
    variable stream must say "Xing", and it cannot carry a byte count because
    each frame picks its own bitrate while the header is written first. Flags
    bit 0 alone (frames present) is legal and is what every player needs to
    compute a duration; the byte count is optional. }
  MP3BWInit(w, 256);
  if FVbr then
  begin
    MP3BWPutBits(w, Ord('X'), 8);
    MP3BWPutBits(w, Ord('i'), 8);
    MP3BWPutBits(w, Ord('n'), 8);
    MP3BWPutBits(w, Ord('g'), 8);
    MP3BWPutBits(w, 1, 32);
    MP3BWPutBits(w, LongWord(aAudioFrames), 32);
  end
  else
  begin
    MP3BWPutBits(w, Ord('I'), 8);
    MP3BWPutBits(w, Ord('n'), 8);
    MP3BWPutBits(w, Ord('f'), 8);
    MP3BWPutBits(w, Ord('o'), 8);
    MP3BWPutBits(w, 3, 32);
    MP3BWPutBits(w, LongWord(aAudioFrames), 32);
    totalBytes := Int64(aAudioFrames) * FFrameBytes;
    MP3BWPutBits(w, LongWord(totalBytes and $FFFFFFFF), 32);
  end;
  MP3BWAlignByte(w);
  CopyPtr(@w.Data[0], @frame[4 + FSideInfoBytes], MP3BWByteCount(w));
  MP3BWClear(w);

  aStream.WriteBuffer(frame[0], FFrameBytes);
  Inc(FTotalBytes, FFrameBytes);
end;

function TMP3Encoder.EncodeAll(aPcm: PSingle; aFrames: Integer; aStream: TCore_Stream): Integer;
var
  framesToWrite, i, pay, frameBytes, budget, payloadStart, dataEnd: Integer;
  payTotal, cum, start, frameOff, totalBytes: Integer;
  padding: Boolean;
  bits: Integer;
  frameData, payloadData, buf: TBytes;
  hdr: LongWord;
  sideW: TMP3BitWriter;
begin
  Result := 0;
  if not FValid or (aStream = nil) then
    Exit;
  { Guard the two ways a caller can ask for work that cannot be done: a
    negative count used to produce one frame and a "successful" -5 return, and
    a nil buffer with a positive count dereferenced null inside PrepareFrame. }
  if aFrames < 0 then
    Exit;
  if (aPcm = nil) and (aFrames > 0) then
    Exit;
  framesToWrite := (aFrames + MP3_ENC_FRAME_SAMPLES - 1) div MP3_ENC_FRAME_SAMPLES;
  if framesToWrite = 0 then
    framesToWrite := 1;

  if FConfig.WriteInfoFrame then
    WriteInfoFrame(aStream, framesToWrite);

  { Variable bitrate keeps the direct path. It picks a bitrate per frame from
    the plan, so there is no fixed payload whose slack could be borrowed, and
    every frame's data begins at its own payload: main_data_begin stays zero. }
  if FVbr then
  begin
    for i := 0 to framesToWrite - 1 do
    begin
      PrepareFrame(aPcm, i, aFrames);
      if not AssembleVbrFrame(frameData) then
        Exit;
      aStream.WriteBuffer(frameData[0], Length(frameData));
      Inc(FFrameCount);
      Inc(FTotalBytes, Length(frameData));
    end;
    Exit(aFrames);
  end;

  SetLength(FStageData, framesToWrite);
  SetLength(FStageBits, framesToWrite);
  SetLength(FStageBegin, framesToWrite);
  SetLength(FStageOffset, framesToWrite);
  SetLength(FStagePayload, framesToWrite);
  SetLength(FStagePadding, framesToWrite);
  SetLength(FStageSide, framesToWrite);

  { Pass one: code every frame and decide where its bytes land.

    Placement happens in payload space, not in file offsets. The decoder's
    reservoir holds payload bytes only - headers and side info never enter it -
    so main_data_begin counts back through the concatenation of previous
    payloads. A frame's data may therefore start before its own payload, and the
    bytes it borrows live at the tail of the previous frames' payloads. }
  frameOff := 0;
  payTotal := 0;
  dataEnd := 0;
  for i := 0 to framesToWrite - 1 do
  begin
    if not MeasureFrame(frameBytes, pay, padding) then
      Exit;
    payloadStart := payTotal;
    { How far back this frame may reach: whatever slack the earlier payloads
      left, capped at what the decoder can remember. }
    budget := payloadStart - dataEnd;
    if budget > MP3_ENC_RESERVOIR_MAX then
      budget := MP3_ENC_RESERVOIR_MAX;
    if budget < 0 then
      budget := 0;

    PrepareFrame(aPcm, i, aFrames);
    if not AssembleFrame(frameBytes, pay + budget, FStageData[i], bits) then
    begin
      if MP3EncoderTrace then
        WriteLn(Format('mp3enc: frame %d assemble failed budget=%d', [i, pay + budget]));
      Exit;
    end;

    { Side info now, not later: WriteSideInfo reads what BuildPlan left behind,
      and by the third pass that is the last frame's plan, not this one's. }
    MP3BWInit(sideW, FSideInfoBytes + 4);
    WriteSideInfo(sideW, budget);
    if MP3BWByteCount(sideW) <> FSideInfoBytes then
    begin
      MP3BWClear(sideW);
      Exit;
    end;
    SetLength(FStageSide[i], FSideInfoBytes);
    CopyPtr(@sideW.Data[0], @FStageSide[i][0], FSideInfoBytes);
    MP3BWClear(sideW);

    FStageBits[i] := bits;
    FStageBegin[i] := budget;
    FStagePadding[i] := padding;
    FStageOffset[i] := frameOff;
    FStagePayload[i] := pay;
    dataEnd := payloadStart - budget + Length(FStageData[i]);
    Inc(payTotal, pay);
    Inc(frameOff, frameBytes);
  end;

  { Pass two: lay the coded bytes into the payload space, in order. }
  SetLength(payloadData, payTotal);
  if payTotal > 0 then
    FillChar(payloadData[0], payTotal, 0);
  cum := 0;
  for i := 0 to framesToWrite - 1 do
  begin
    if Length(FStageData[i]) > 0 then
    begin
      start := cum - FStageBegin[i];
      if (start < 0) or (start + Length(FStageData[i]) > payTotal) then
      begin
        if MP3EncoderTrace then
          WriteLn(Format('mp3enc: frame %d placement out of range start=%d len=%d',
            [i, start, Length(FStageData[i])]));
        Exit;
      end;
      CopyPtr(@FStageData[i][0], @payloadData[start], Length(FStageData[i]));
    end;
    Inc(cum, FStagePayload[i]);
  end;

  { Pass three: headers, side info, and each frame's slice of the payload. }
  totalBytes := frameOff;
  SetLength(buf, totalBytes);
  if totalBytes > 0 then
    FillChar(buf[0], totalBytes, 0);
  cum := 0;
  for i := 0 to framesToWrite - 1 do
  begin
    frameOff := FStageOffset[i];
    hdr := HeaderBits(FStagePadding[i]);
    buf[frameOff] := Byte(hdr shr 24);
    buf[frameOff + 1] := Byte(hdr shr 16);
    buf[frameOff + 2] := Byte(hdr shr 8);
    buf[frameOff + 3] := Byte(hdr);
    CopyPtr(@FStageSide[i][0], @buf[frameOff + MP3_HEADER_BYTES], FSideInfoBytes);
    if FStagePayload[i] > 0 then
      CopyPtr(@payloadData[cum], @buf[frameOff + MP3_HEADER_BYTES + FSideInfoBytes], FStagePayload[i]);
    Inc(cum, FStagePayload[i]);
  end;

  aStream.WriteBuffer(buf[0], totalBytes);
  Inc(FFrameCount, framesToWrite);
  Inc(FTotalBytes, totalBytes);
  Result := aFrames;
end;
end.
