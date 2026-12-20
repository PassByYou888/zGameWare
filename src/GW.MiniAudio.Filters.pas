{ ****************************************************************************** }
{ * Z.MiniAudio.Filters                                                     * }
{ * ------------------------------------------------------------------------ * }
{ * The rest of miniaudio's filter family, ported from 0.11.26:               * }
{ *                                                                          * }
{ *   - ma_lpf1 / ma_hpf1        one pole low/high pass (y[n] from one state)  * }
{ *   - ma_lpf2 / ma_hpf2        single second order section with a Q          * }
{ *   - ma_bpf2 / ma_bpf         second order band pass, and the even order    * }
{ *                              cascade of identical sections                 * }
{ *   - ma_notch2                notching filter (unity everywhere but f0)     * }
{ *   - ma_peak2                 peaking EQ                                    * }
{ *   - ma_loshelf2/ma_hishelf2  low/high shelf EQ                             * }
{ *   - nodes for all of the above, 1 input bus and 1 output bus               * }
{ *                                                                          * }
{ * The coefficient formulas are the ones in miniaudio's *_get_biquad_config   * }
{ * helpers (RBJ audio EQ cookbook), normalised by a0 because this port's      * }
{ * ma_biquad_config keeps normalised coefficients (see Z.MiniAudio.NodeGraph).*}
{ *                                                                          * }
{ * Deliberate differences from upstream, stated openly:                      * }
{ *   - f32 only, like every other DSP object in this port. Upstream also      * }
{ *     carries s16 fixed point paths (ma_biquad's Q4.28 arithmetic); they are  * }
{ *     an optimisation of the same maths and are not reproduced.             * }
{ *   - the classes own their state arrays; upstream splits heap layout from   * }
{ *     initialisation (init_preallocated) so it can embed filters in one      * }
{ *     arena. This port allocates per filter.                                * }
{ *   - ma_bpf requires an even order, exactly like upstream (odd orders are   * }
{ *     rejected with MA_INVALID_ARGS); upstream gives every section Q =        * }
{ *     0.707107 and leaves a "TODO: proper Butterworth" note, which this port * }
{ *     keeps rather than inventing different numbers.                        * }
{ *   - shelfSlope <= 0 would divide by zero; here it is treated as 1.         * }
{ ****************************************************************************** }

unit GW.MiniAudio.Filters;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Math,
  GW.MiniAudio.Types,
  GW.MiniAudio.NodeGraph;   { ma_biquad_config and the node base classes }

const
  { ma_bpf uses this Q for every section, as upstream does. }
  MA_FILTER_DEFAULT_Q = 0.707107;

type
  { ---------------------------------------------------------------------- }
  { Configs                                                                 }
  { ---------------------------------------------------------------------- }
  ma_lpf1_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    CutoffFrequency: Double;
  end;

  ma_hpf1_config = ma_lpf1_config;

function ma_lpf1_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency: Double): ma_lpf1_config;
function ma_hpf1_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency: Double): ma_hpf1_config;

type
  ma_lpf2_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    CutoffFrequency: Double;
    Q: Double;
  end;

  ma_hpf2_config = ma_lpf2_config;
  ma_bpf2_config = ma_lpf2_config;

function ma_lpf2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency, aQ: Double): ma_lpf2_config;
function ma_hpf2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency, aQ: Double): ma_hpf2_config;
function ma_bpf2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency, aQ: Double): ma_bpf2_config;

type
  ma_bpf_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    CutoffFrequency: Double;
    Order: ma_uint32;   { even; 0 is a passthrough }
  end;

function ma_bpf_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency: Double; aOrder: ma_uint32): ma_bpf_config;

type
  ma_notch2_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    Q: Double;
    Frequency: Double;
  end;

  ma_notch_config = ma_notch2_config;

function ma_notch2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aQ, aFrequency: Double): ma_notch2_config;

type
  ma_peak2_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    GainDB: Double;
    Q: Double;
    Frequency: Double;
  end;

  ma_peak_config = ma_peak2_config;

function ma_peak2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aGainDB, aQ, aFrequency: Double): ma_peak2_config;

type
  ma_loshelf2_config = record
    Format: ma_format;
    Channels: ma_uint32;
    SampleRate: ma_uint32;
    GainDB: Double;
    ShelfSlope: Double;
    Frequency: Double;
  end;

  ma_hishelf2_config = ma_loshelf2_config;
  ma_loshelf_config = ma_loshelf2_config;
  ma_hishelf_config = ma_loshelf2_config;

function ma_loshelf2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aGainDB, aShelfSlope, aFrequency: Double): ma_loshelf2_config;
function ma_hishelf2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aGainDB, aShelfSlope, aFrequency: Double): ma_hishelf2_config;

{ ---------------------------------------------------------------------- }
{ Coefficient builders (normalised biquad sections)                       }
{ ---------------------------------------------------------------------- }
function ma_lpf2_get_biquad_config (const aConfig: ma_lpf2_config): ma_biquad_config;
function ma_hpf2_get_biquad_config (const aConfig: ma_hpf2_config): ma_biquad_config;
function ma_bpf2_get_biquad_config (const aConfig: ma_bpf2_config): ma_biquad_config;
function ma_notch2_get_biquad_config (const aConfig: ma_notch2_config): ma_biquad_config;
function ma_peak2_get_biquad_config (const aConfig: ma_peak2_config): ma_biquad_config;
function ma_loshelf2_get_biquad_config (const aConfig: ma_loshelf2_config): ma_biquad_config;
function ma_hishelf2_get_biquad_config (const aConfig: ma_hishelf2_config): ma_biquad_config;

{ ---------------------------------------------------------------------- }
{ Stateful filters (f32, interleaved, in place allowed)                   }
{ ---------------------------------------------------------------------- }
type
  { One pole low pass: y[n] = x[n] + a * (r1 - x[n]). }
  TmaLpf1 = class
  private
    FConfig: ma_lpf1_config;
    FA: Single;
    FState: TArray<Single>;
  public
    constructor Create (const aConfig: ma_lpf1_config);
    procedure Reinit (const aConfig: ma_lpf1_config);
    procedure ClearCache;
    procedure Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
    property Config: ma_lpf1_config read FConfig;
    property A: Single read FA;
  end;

  { One pole high pass: y[n] = a * (x[n] + r1) - r1. }
  TmaHpf1 = class
  private
    FConfig: ma_hpf1_config;
    FA: Single;
    FState: TArray<Single>;
  public
    constructor Create (const aConfig: ma_hpf1_config);
    procedure Reinit (const aConfig: ma_hpf1_config);
    procedure ClearCache;
    procedure Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
    property Config: ma_hpf1_config read FConfig;
    property A: Single read FA;
  end;

  { A single second order section with per channel state, the ma_biquad core. }
  TmaBiquadSection = class
  private
    FConfig: ma_biquad_config;
    FChannels: Integer;
    FState: TArray<Single>;   { per channel: x1, x2, y1, y2 }
  public
    constructor Create (const aConfig: ma_biquad_config; aChannels: Integer);
    procedure SetConfig (const aConfig: ma_biquad_config);
    procedure Reset;
    procedure Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
    procedure ProcessFrame (aChannel: Integer; aIn: Single; out aOut: Single);
    property Config: ma_biquad_config read FConfig;
  end;

  { ma_lpf2 / ma_hpf2 / ma_bpf2 / ma_notch2 / ma_peak2 / ma_loshelf2 /
    ma_hishelf2 are all one biquad with a different coefficient recipe. }
  TmaBiquadFilter = class
  private
    FSection: TmaBiquadSection;
    FChannels: ma_uint32;
  public
    constructor Create (const aConfig: ma_biquad_config; aChannels: ma_uint32);
    destructor Destroy; override;
    procedure Reinit (const aConfig: ma_biquad_config);
    procedure Reset;
    procedure Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
    property Section: TmaBiquadSection read FSection;
    property Channels: ma_uint32 read FChannels;
  end;

  TmaLpf2 = class (TmaBiquadFilter)
  private
    FConfig: ma_lpf2_config;
  public
    constructor Create (const aConfig: ma_lpf2_config);
  end;

  TmaHpf2 = class (TmaBiquadFilter)
  private
    FConfig: ma_hpf2_config;
  public
    constructor Create (const aConfig: ma_hpf2_config);
  end;

  TmaBpf2 = class (TmaBiquadFilter)
  private
    FConfig: ma_bpf2_config;
  public
    constructor Create (const aConfig: ma_bpf2_config);
    procedure Reinit (const aConfig: ma_bpf2_config); overload;
    property Config: ma_bpf2_config read FConfig;
  end;

  TmaNotch2 = class (TmaBiquadFilter)
  private
    FConfig: ma_notch2_config;
  public
    constructor Create (const aConfig: ma_notch2_config);
    procedure Reinit (const aConfig: ma_notch2_config); overload;
    property Config: ma_notch2_config read FConfig;
  end;

  TmaPeak2 = class (TmaBiquadFilter)
  private
    FConfig: ma_peak2_config;
  public
    constructor Create (const aConfig: ma_peak2_config);
    procedure Reinit (const aConfig: ma_peak2_config); overload;
    property Config: ma_peak2_config read FConfig;
  end;

  TmaLowShelf2 = class (TmaBiquadFilter)
  private
    FConfig: ma_loshelf2_config;
  public
    constructor Create (const aConfig: ma_loshelf2_config);
    procedure Reinit (const aConfig: ma_loshelf2_config); overload;
    property Config: ma_loshelf2_config read FConfig;
  end;

  TmaHighShelf2 = class (TmaBiquadFilter)
  private
    FConfig: ma_hishelf2_config;
  public
    constructor Create (const aConfig: ma_hishelf2_config);
    procedure Reinit (const aConfig: ma_hishelf2_config); overload;
    property Config: ma_hishelf2_config read FConfig;
  end;

  { ma_bpf: order/2 identical bpf2 sections in series; order 0 copies. }
  TmaBpf = class
  private
    FConfig: ma_bpf_config;
    FSections: array of TmaBpf2;
  public
    constructor Create (const aConfig: ma_bpf_config);
    destructor Destroy; override;
    { Retunes the cascade in place, like ma_bpf_reinit: the section count follows
      the new order and every section takes the new cutoff. }
    procedure Reinit (const aConfig: ma_bpf_config);
    procedure Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
    procedure Reset;
    function SectionCount: Integer;
    property Config: ma_bpf_config read FConfig;
  end;

{ ---------------------------------------------------------------------- }
{ Nodes                                                                   }
{ ---------------------------------------------------------------------- }

type
  { Every filter node is one input bus and one output bus; the filter state
    lives in the node. Channels always follow the graph. }
  TmaLpf1Node = class (TmaNode)
  private
    FFilter: TmaLpf1;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_lpf1_config);
    destructor Destroy; override;
    property Filter: TmaLpf1 read FFilter;
  end;

  TmaHpf1Node = class (TmaNode)
  private
    FFilter: TmaHpf1;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_hpf1_config);
    destructor Destroy; override;
    property Filter: TmaHpf1 read FFilter;
  end;

  TmaBpfNode = class (TmaNode)
  private
    FFilter: TmaBpf;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_bpf_config);
    destructor Destroy; override;
    property Filter: TmaBpf read FFilter;
  end;

  TmaNotchNode = class (TmaNode)
  private
    FFilter: TmaNotch2;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_notch2_config);
    destructor Destroy; override;
    property Filter: TmaNotch2 read FFilter;
  end;

  TmaPeakNode = class (TmaNode)
  private
    FFilter: TmaPeak2;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_peak2_config);
    destructor Destroy; override;
    property Filter: TmaPeak2 read FFilter;
  end;

  TmaLowShelfNode = class (TmaNode)
  private
    FFilter: TmaLowShelf2;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_loshelf2_config);
    destructor Destroy; override;
    property Filter: TmaLowShelf2 read FFilter;
  end;

  TmaHighShelfNode = class (TmaNode)
  private
    FFilter: TmaHighShelf2;
  protected
    procedure Process (aFrames: Integer; aTime: ma_uint64); override;
  public
    constructor Create (aGraph: TmaNodeGraph; const aConfig: ma_hishelf2_config);
    destructor Destroy; override;
    property Filter: TmaHighShelf2 read FFilter;
  end;

implementation

{ ---------------------------------------------------------------------- }
{ Helpers                                                                 }
{ ---------------------------------------------------------------------- }

function Normalise (aB0, aB1, aB2, aA0, aA1, aA2: Double): ma_biquad_config;
var
  b0, b1, b2, na1, na2: Single;
begin
  { FPC 3.2.2 miscompiles Single(DoubleExpr) (see Z.MiniAudio.Mp3), so the
    division happens in Double and lands in Single locals. }
  b0 := aB0 / aA0;
  b1 := aB1 / aA0;
  b2 := aB2 / aA0;
  na1 := aA1 / aA0;
  na2 := aA2 / aA0;
  Result := ma_biquad_config_init(ma_format_f32, 0, b0, b1, b2, na1, na2);
end;

function SafeQ (aQ: Double): Double;
begin
  if aQ = 0 then
    Result := MA_FILTER_DEFAULT_Q
  else
    Result := aQ;
end;

function SafeSlope (aShelfSlope: Double): Double;
begin
  if aShelfSlope <= 0 then
    Result := 1
  else
    Result := aShelfSlope;
end;

{ ---------------------------------------------------------------------- }
{ Config inits                                                            }
{ ---------------------------------------------------------------------- }

function ma_lpf1_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency: Double): ma_lpf1_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.CutoffFrequency := aCutoffFrequency;
end;

function ma_hpf1_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency: Double): ma_hpf1_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.CutoffFrequency := aCutoffFrequency;
end;

function ma_lpf2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency, aQ: Double): ma_lpf2_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.CutoffFrequency := aCutoffFrequency;
  Result.Q := SafeQ(aQ);
end;

function ma_hpf2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency, aQ: Double): ma_hpf2_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.CutoffFrequency := aCutoffFrequency;
  Result.Q := SafeQ(aQ);
end;

function ma_bpf2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency, aQ: Double): ma_bpf2_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.CutoffFrequency := aCutoffFrequency;
  Result.Q := SafeQ(aQ);
end;

function ma_bpf_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aCutoffFrequency: Double; aOrder: ma_uint32): ma_bpf_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.CutoffFrequency := aCutoffFrequency;
  { MA_MAX_FILTER_ORDER is 8, same cap as ma_lpf. }
  if aOrder > 8 then
    Result.Order := 8
  else
    Result.Order := aOrder;
end;

function ma_notch2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aQ, aFrequency: Double): ma_notch2_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.Q := SafeQ(aQ);
  Result.Frequency := aFrequency;
end;

function ma_peak2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aGainDB, aQ, aFrequency: Double): ma_peak2_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.GainDB := aGainDB;
  Result.Q := SafeQ(aQ);
  Result.Frequency := aFrequency;
end;

function ma_loshelf2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aGainDB, aShelfSlope, aFrequency: Double): ma_loshelf2_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.GainDB := aGainDB;
  Result.ShelfSlope := aShelfSlope;
  Result.Frequency := aFrequency;
end;

function ma_hishelf2_config_init (aFormat: ma_format; aChannels, aSampleRate: ma_uint32;
  aGainDB, aShelfSlope, aFrequency: Double): ma_hishelf2_config;
begin
  Result.Format := aFormat;
  Result.Channels := aChannels;
  Result.SampleRate := aSampleRate;
  Result.GainDB := aGainDB;
  Result.ShelfSlope := aShelfSlope;
  Result.Frequency := aFrequency;
end;

{ ---------------------------------------------------------------------- }
{ Coefficient builders                                                    }
{ ---------------------------------------------------------------------- }

function ma_lpf2_get_biquad_config (const aConfig: ma_lpf2_config): ma_biquad_config;
var
  w, s, c, a, q: Double;
begin
  q := SafeQ(aConfig.Q);
  w := 2 * Pi * aConfig.CutoffFrequency / aConfig.SampleRate;
  s := Sin(w);
  c := Cos(w);
  a := s / (2 * q);
  Result := Normalise((1 - c) / 2, 1 - c, (1 - c) / 2, 1 + a, -2 * c, 1 - a);
end;

function ma_hpf2_get_biquad_config (const aConfig: ma_hpf2_config): ma_biquad_config;
var
  w, s, c, a, q: Double;
begin
  q := SafeQ(aConfig.Q);
  w := 2 * Pi * aConfig.CutoffFrequency / aConfig.SampleRate;
  s := Sin(w);
  c := Cos(w);
  a := s / (2 * q);
  Result := Normalise((1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + a, -2 * c, 1 - a);
end;

function ma_bpf2_get_biquad_config (const aConfig: ma_bpf2_config): ma_biquad_config;
var
  w, s, c, a, q: Double;
begin
  q := SafeQ(aConfig.Q);
  w := 2 * Pi * aConfig.CutoffFrequency / aConfig.SampleRate;
  s := Sin(w);
  c := Cos(w);
  a := s / (2 * q);
  Result := Normalise(q * a, 0, -q * a, 1 + a, -2 * c, 1 - a);
end;

function ma_notch2_get_biquad_config (const aConfig: ma_notch2_config): ma_biquad_config;
var
  w, s, c, a, q: Double;
begin
  q := SafeQ(aConfig.Q);
  w := 2 * Pi * aConfig.Frequency / aConfig.SampleRate;
  s := Sin(w);
  c := Cos(w);
  a := s / (2 * q);
  Result := Normalise(1, -2 * c, 1, 1 + a, -2 * c, 1 - a);
end;

function ma_peak2_get_biquad_config (const aConfig: ma_peak2_config): ma_biquad_config;
var
  w, s, c, a, q, amp: Double;
begin
  q := SafeQ(aConfig.Q);
  w := 2 * Pi * aConfig.Frequency / aConfig.SampleRate;
  s := Sin(w);
  c := Cos(w);
  a := s / (2 * q);
  amp := Power(10, aConfig.GainDB / 40);
  Result := Normalise(1 + a * amp, -2 * c, 1 - a * amp, 1 + a / amp, -2 * c, 1 - a / amp);
end;

function ma_loshelf2_get_biquad_config (const aConfig: ma_loshelf2_config): ma_biquad_config;
var
  w, s, c, amp, slope, a, sqrtA: Double;
begin
  w := 2 * Pi * aConfig.Frequency / aConfig.SampleRate;
  s := Sin(w);
  c := Cos(w);
  amp := Power(10, aConfig.GainDB / 40);
  slope := SafeSlope(aConfig.ShelfSlope);
  a := s / 2 * Sqrt((amp + 1 / amp) * (1 / slope - 1) + 2);
  sqrtA := 2 * Sqrt(amp) * a;
  Result := Normalise(
    amp * ((amp + 1) - (amp - 1) * c + sqrtA),
    2 * amp * ((amp - 1) - (amp + 1) * c),
    amp * ((amp + 1) - (amp - 1) * c - sqrtA),
    (amp + 1) + (amp - 1) * c + sqrtA,
    -2 * ((amp - 1) + (amp + 1) * c),
    (amp + 1) + (amp - 1) * c - sqrtA);
end;

function ma_hishelf2_get_biquad_config (const aConfig: ma_hishelf2_config): ma_biquad_config;
var
  w, s, c, amp, slope, a, sqrtA: Double;
begin
  w := 2 * Pi * aConfig.Frequency / aConfig.SampleRate;
  s := Sin(w);
  c := Cos(w);
  amp := Power(10, aConfig.GainDB / 40);
  slope := SafeSlope(aConfig.ShelfSlope);
  a := s / 2 * Sqrt((amp + 1 / amp) * (1 / slope - 1) + 2);
  sqrtA := 2 * Sqrt(amp) * a;
  Result := Normalise(
    amp * ((amp + 1) + (amp - 1) * c + sqrtA),
    -2 * amp * ((amp - 1) + (amp + 1) * c),
    amp * ((amp + 1) + (amp - 1) * c - sqrtA),
    (amp + 1) - (amp - 1) * c + sqrtA,
    2 * ((amp - 1) - (amp + 1) * c),
    (amp + 1) - (amp - 1) * c - sqrtA);
end;

{ ---------------------------------------------------------------------- }
{ One pole filters                                                        }
{ ---------------------------------------------------------------------- }

constructor TmaLpf1.Create (const aConfig: ma_lpf1_config);
begin
  inherited Create;
  FConfig := aConfig;
  SetLength(FState, aConfig.Channels);
  Reinit(aConfig);
end;

procedure TmaLpf1.Reinit (const aConfig: ma_lpf1_config);
var
  a: Double;
begin
  FConfig := aConfig;
  if Length(FState) <> Integer(aConfig.Channels) then
  begin
    SetLength(FState, aConfig.Channels);
    FillChar(FState[0], Length(FState) * SizeOf(Single), 0);
  end;
  a := Exp(-2 * Pi * aConfig.CutoffFrequency / aConfig.SampleRate);
  FA := a;
end;

procedure TmaLpf1.ClearCache;
begin
  if Length(FState) > 0 then
    FillChar(FState[0], Length(FState) * SizeOf(Single), 0);
end;

procedure TmaLpf1.Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
var
  i, c, channels: Integer;
  x, y: Single;
begin
  channels := Integer(FConfig.Channels);
  if channels = 0 then
    Exit;
  for i := 0 to Integer(aFrameCount) - 1 do
  begin
    for c := 0 to channels - 1 do
    begin
      x := aFramesIn[i * channels + c];
      y := x + FA * (FState[c] - x);
      aFramesOut[i * channels + c] := y;
      FState[c] := y;
    end;
  end;
end;

constructor TmaHpf1.Create (const aConfig: ma_hpf1_config);
begin
  inherited Create;
  FConfig := aConfig;
  SetLength(FState, aConfig.Channels);
  Reinit(aConfig);
end;

procedure TmaHpf1.Reinit (const aConfig: ma_hpf1_config);
begin
  FConfig := aConfig;
  if Length(FState) <> Integer(aConfig.Channels) then
  begin
    SetLength(FState, aConfig.Channels);
    FillChar(FState[0], Length(FState) * SizeOf(Single), 0);
  end;
  FA := Exp(-2 * Pi * aConfig.CutoffFrequency / aConfig.SampleRate);
end;

procedure TmaHpf1.ClearCache;
begin
  if Length(FState) > 0 then
    FillChar(FState[0], Length(FState) * SizeOf(Single), 0);
end;

procedure TmaHpf1.Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
var
  i, c, channels: Integer;
  x, y: Single;
begin
  channels := Integer(FConfig.Channels);
  if channels = 0 then
    Exit;
  for i := 0 to Integer(aFrameCount) - 1 do
  begin
    for c := 0 to channels - 1 do
    begin
      x := aFramesIn[i * channels + c];
      y := FA * (x + FState[c]) - FState[c];
      aFramesOut[i * channels + c] := y;
      FState[c] := y;
    end;
  end;
end;

{ ---------------------------------------------------------------------- }
{ Biquad core                                                             }
{ ---------------------------------------------------------------------- }

constructor TmaBiquadSection.Create (const aConfig: ma_biquad_config; aChannels: Integer);
begin
  inherited Create;
  FChannels := aChannels;
  SetLength(FState, aChannels * 4);
  FConfig := aConfig;
end;

procedure TmaBiquadSection.SetConfig (const aConfig: ma_biquad_config);
begin
  FConfig := aConfig;
end;

procedure TmaBiquadSection.Reset;
begin
  if Length(FState) > 0 then
    FillChar(FState[0], Length(FState) * SizeOf(Single), 0);
end;

procedure TmaBiquadSection.ProcessFrame (aChannel: Integer; aIn: Single; out aOut: Single);
var
  st: PSingle;
  x1, x2, y1, y2: Single;
begin
  st := @FState[aChannel * 4];
  x1 := st[0];
  x2 := st[1];
  y1 := st[2];
  y2 := st[3];
  aOut := FConfig.b0 * aIn + FConfig.b1 * x1 + FConfig.b2 * x2 -
    FConfig.a1 * y1 - FConfig.a2 * y2;
  st[0] := aIn;
  st[1] := x1;
  st[2] := aOut;
  st[3] := y1;
end;

procedure TmaBiquadSection.Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
var
  i, c: Integer;
  y: Single;
begin
  for i := 0 to Integer(aFrameCount) - 1 do
  begin
    for c := 0 to FChannels - 1 do
    begin
      ProcessFrame(c, aFramesIn[i * FChannels + c], y);
      aFramesOut[i * FChannels + c] := y;
    end;
  end;
end;

constructor TmaBiquadFilter.Create (const aConfig: ma_biquad_config; aChannels: ma_uint32);
begin
  inherited Create;
  FChannels := aChannels;
  FSection := TmaBiquadSection.Create(aConfig, Integer(aChannels));
end;

destructor TmaBiquadFilter.Destroy;
begin
  FSection.Free;
  inherited;
end;

procedure TmaBiquadFilter.Reinit (const aConfig: ma_biquad_config);
begin
  FSection.SetConfig(aConfig);
end;

procedure TmaBiquadFilter.Reset;
begin
  FSection.Reset;
end;

procedure TmaBiquadFilter.Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
begin
  FSection.Process(aFramesOut, aFramesIn, aFrameCount);
end;

constructor TmaLpf2.Create (const aConfig: ma_lpf2_config);
begin
  FConfig := aConfig;
  inherited Create(ma_lpf2_get_biquad_config(aConfig), aConfig.Channels);
end;

constructor TmaHpf2.Create (const aConfig: ma_hpf2_config);
begin
  FConfig := aConfig;
  inherited Create(ma_hpf2_get_biquad_config(aConfig), aConfig.Channels);
end;

constructor TmaBpf2.Create (const aConfig: ma_bpf2_config);
begin
  FConfig := aConfig;
  inherited Create(ma_bpf2_get_biquad_config(aConfig), aConfig.Channels);
end;

procedure TmaBpf2.Reinit (const aConfig: ma_bpf2_config);
begin
  FConfig := aConfig;
  inherited Reinit(ma_bpf2_get_biquad_config(aConfig));
end;

constructor TmaNotch2.Create (const aConfig: ma_notch2_config);
begin
  FConfig := aConfig;
  inherited Create(ma_notch2_get_biquad_config(aConfig), aConfig.Channels);
end;

procedure TmaNotch2.Reinit (const aConfig: ma_notch2_config);
begin
  FConfig := aConfig;
  inherited Reinit(ma_notch2_get_biquad_config(aConfig));
end;

constructor TmaPeak2.Create (const aConfig: ma_peak2_config);
begin
  FConfig := aConfig;
  inherited Create(ma_peak2_get_biquad_config(aConfig), aConfig.Channels);
end;

procedure TmaPeak2.Reinit (const aConfig: ma_peak2_config);
begin
  FConfig := aConfig;
  inherited Reinit(ma_peak2_get_biquad_config(aConfig));
end;

constructor TmaLowShelf2.Create (const aConfig: ma_loshelf2_config);
begin
  FConfig := aConfig;
  inherited Create(ma_loshelf2_get_biquad_config(aConfig), aConfig.Channels);
end;

procedure TmaLowShelf2.Reinit (const aConfig: ma_loshelf2_config);
begin
  FConfig := aConfig;
  inherited Reinit(ma_loshelf2_get_biquad_config(aConfig));
end;

constructor TmaHighShelf2.Create (const aConfig: ma_hishelf2_config);
begin
  FConfig := aConfig;
  inherited Create(ma_hishelf2_get_biquad_config(aConfig), aConfig.Channels);
end;

procedure TmaHighShelf2.Reinit (const aConfig: ma_hishelf2_config);
begin
  FConfig := aConfig;
  inherited Reinit(ma_hishelf2_get_biquad_config(aConfig));
end;

{ ---------------------------------------------------------------------- }
{ ma_bpf                                                                  }
{ ---------------------------------------------------------------------- }

constructor TmaBpf.Create (const aConfig: ma_bpf_config);
var
  i: Integer;
  cfg: ma_bpf2_config;
begin
  inherited Create;
  FConfig := aConfig;
  if aConfig.Order = 0 then
    Exit;
  if (aConfig.Order mod 2) <> 0 then
    Exit;   { upstream rejects odd orders; SectionCount stays 0 = passthrough }
  SetLength(FSections, aConfig.Order div 2);
  cfg := ma_bpf2_config_init(aConfig.Format, aConfig.Channels, aConfig.SampleRate,
    aConfig.CutoffFrequency, MA_FILTER_DEFAULT_Q);
  for i := 0 to High(FSections) do
    FSections[i] := TmaBpf2.Create(cfg);
end;

destructor TmaBpf.Destroy;
var
  i: Integer;
begin
  for i := 0 to High(FSections) do
    FSections[i].Free;
  inherited;
end;

procedure TmaBpf.Reinit (const aConfig: ma_bpf_config);
var
  i: Integer;
  cfg: ma_bpf2_config;
begin
  { Keep the sections alive when the order is unchanged so a sweep can retune
    every block without allocating; the section state is kept on purpose, which
    is what a swept filter wants. }
  if (aConfig.Order = FConfig.Order) and (Length(FSections) = aConfig.Order div 2) then
  begin
    FConfig := aConfig;
    cfg := ma_bpf2_config_init(aConfig.Format, aConfig.Channels, aConfig.SampleRate,
      aConfig.CutoffFrequency, MA_FILTER_DEFAULT_Q);
    for i := 0 to High(FSections) do
      FSections[i].Reinit(cfg);
    Exit;
  end;

  FConfig := aConfig;
  for i := 0 to High(FSections) do
    FSections[i].Free;
  FSections := nil;
  if (aConfig.Order = 0) or ((aConfig.Order mod 2) <> 0) then
    Exit;
  SetLength(FSections, aConfig.Order div 2);
  cfg := ma_bpf2_config_init(aConfig.Format, aConfig.Channels, aConfig.SampleRate,
    aConfig.CutoffFrequency, MA_FILTER_DEFAULT_Q);
  for i := 0 to High(FSections) do
    FSections[i] := TmaBpf2.Create(cfg);
end;

function TmaBpf.SectionCount: Integer;
begin
  Result := Length(FSections);
end;

procedure TmaBpf.Reset;
var
  i: Integer;
begin
  for i := 0 to High(FSections) do
    FSections[i].Reset;
end;

procedure TmaBpf.Process (aFramesOut, aFramesIn: PSingle; aFrameCount: ma_uint64);
var
  i: Integer;
  n: Integer;
begin
  if Length(FSections) = 0 then
  begin
    { Order 0 (or an odd order, which upstream rejects as well): a copy. }
    if aFramesOut <> aFramesIn then
    begin
      n := Integer(aFrameCount) * Integer(FConfig.Channels);
      Move(aFramesIn^, aFramesOut^, NativeUInt(n) * SizeOf(Single));
    end;
    Exit;
  end;

  { The first section reads the input; the rest run in place. }
  FSections[0].Process(aFramesOut, aFramesIn, aFrameCount);
  for i := 1 to High(FSections) do
    FSections[i].Process(aFramesOut, aFramesOut, aFrameCount);
end;

{ ---------------------------------------------------------------------- }
{ Nodes                                                                   }
{ ---------------------------------------------------------------------- }

constructor TmaLpf1Node.Create (aGraph: TmaNodeGraph; const aConfig: ma_lpf1_config);
var
  cfg: ma_lpf1_config;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'lpf1';
  cfg := aConfig;
  cfg.Format := ma_format_f32;
  if cfg.Channels = 0 then
    cfg.Channels := aGraph.Channels;
  FFilter := TmaLpf1.Create(cfg);
end;

destructor TmaLpf1Node.Destroy;
begin
  FFilter.Free;
  inherited;
end;

procedure TmaLpf1Node.Process (aFrames: Integer; aTime: ma_uint64);
begin
  FFilter.Process(OutputBuffer(0), MixedInput(0, aFrames), aFrames);
end;

constructor TmaHpf1Node.Create (aGraph: TmaNodeGraph; const aConfig: ma_hpf1_config);
var
  cfg: ma_hpf1_config;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'hpf1';
  cfg := aConfig;
  cfg.Format := ma_format_f32;
  if cfg.Channels = 0 then
    cfg.Channels := aGraph.Channels;
  FFilter := TmaHpf1.Create(cfg);
end;

destructor TmaHpf1Node.Destroy;
begin
  FFilter.Free;
  inherited;
end;

procedure TmaHpf1Node.Process (aFrames: Integer; aTime: ma_uint64);
begin
  FFilter.Process(OutputBuffer(0), MixedInput(0, aFrames), aFrames);
end;

constructor TmaBpfNode.Create (aGraph: TmaNodeGraph; const aConfig: ma_bpf_config);
var
  cfg: ma_bpf_config;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'bpf';
  cfg := aConfig;
  cfg.Format := ma_format_f32;
  if cfg.Channels = 0 then
    cfg.Channels := aGraph.Channels;
  FFilter := TmaBpf.Create(cfg);
end;

destructor TmaBpfNode.Destroy;
begin
  FFilter.Free;
  inherited;
end;

procedure TmaBpfNode.Process (aFrames: Integer; aTime: ma_uint64);
begin
  FFilter.Process(OutputBuffer(0), MixedInput(0, aFrames), aFrames);
end;

constructor TmaNotchNode.Create (aGraph: TmaNodeGraph; const aConfig: ma_notch2_config);
var
  cfg: ma_notch2_config;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'notch';
  cfg := aConfig;
  cfg.Format := ma_format_f32;
  if cfg.Channels = 0 then
    cfg.Channels := aGraph.Channels;
  FFilter := TmaNotch2.Create(cfg);
end;

destructor TmaNotchNode.Destroy;
begin
  FFilter.Free;
  inherited;
end;

procedure TmaNotchNode.Process (aFrames: Integer; aTime: ma_uint64);
begin
  FFilter.Process(OutputBuffer(0), MixedInput(0, aFrames), aFrames);
end;

constructor TmaPeakNode.Create (aGraph: TmaNodeGraph; const aConfig: ma_peak2_config);
var
  cfg: ma_peak2_config;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'peak';
  cfg := aConfig;
  cfg.Format := ma_format_f32;
  if cfg.Channels = 0 then
    cfg.Channels := aGraph.Channels;
  FFilter := TmaPeak2.Create(cfg);
end;

destructor TmaPeakNode.Destroy;
begin
  FFilter.Free;
  inherited;
end;

procedure TmaPeakNode.Process (aFrames: Integer; aTime: ma_uint64);
begin
  FFilter.Process(OutputBuffer(0), MixedInput(0, aFrames), aFrames);
end;

constructor TmaLowShelfNode.Create (aGraph: TmaNodeGraph; const aConfig: ma_loshelf2_config);
var
  cfg: ma_loshelf2_config;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'low shelf';
  cfg := aConfig;
  cfg.Format := ma_format_f32;
  if cfg.Channels = 0 then
    cfg.Channels := aGraph.Channels;
  FFilter := TmaLowShelf2.Create(cfg);
end;

destructor TmaLowShelfNode.Destroy;
begin
  FFilter.Free;
  inherited;
end;

procedure TmaLowShelfNode.Process (aFrames: Integer; aTime: ma_uint64);
begin
  FFilter.Process(OutputBuffer(0), MixedInput(0, aFrames), aFrames);
end;

constructor TmaHighShelfNode.Create (aGraph: TmaNodeGraph; const aConfig: ma_hishelf2_config);
var
  cfg: ma_hishelf2_config;
begin
  inherited Create(aGraph, 1, 1);
  Name := 'high shelf';
  cfg := aConfig;
  cfg.Format := ma_format_f32;
  if cfg.Channels = 0 then
    cfg.Channels := aGraph.Channels;
  FFilter := TmaHighShelf2.Create(cfg);
end;

destructor TmaHighShelfNode.Destroy;
begin
  FFilter.Free;
  inherited;
end;

procedure TmaHighShelfNode.Process (aFrames: Integer; aTime: ma_uint64);
begin
  FFilter.Process(OutputBuffer(0), MixedInput(0, aFrames), aFrames);
end;

end.
