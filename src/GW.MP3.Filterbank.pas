{ ****************************************************************************** }
{ * Z.MP3.Filterbank                                                          * }
{ * ------------------------------------------------------------------------ * }
{ * The analysis half of the Layer III codec: the polyphase filterbank       * }
{ * (ISO/IEC 11172-3 Table B.3 window plus the 32x64 matrixing) and the      * }
{ * 18-point long block MDCT.                                               * }
{ *                                                                          * }
{ * The inverse pair lives here as well. The encoder itself does not need    * }
{ * them, but they make the transform verifiable on its own: the round trip   * }
{ * test drives analysis -> MDCT -> IMDCT -> overlap add -> synthesis and     * }
{ * checks that a perfect reconstruction filterbank really is one. Without    * }
{ * that check a codec bug looks exactly like a transform bug.                * }
{ *                                                                          * }
{ * Sign and indexing conventions, all from the standard:                    * }
{ *   - the analysis history X[0] is the oldest of 512 samples,              * }
{ *   - C[i] is the 512 tap prototype, C[i] = -C[512-i] except every 64th,    * }
{ *   - the 36 sample MDCT window is sin(pi/36 * (n + 0.5)).                  * }
{ ****************************************************************************** }

unit GW.MP3.Filterbank;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{ Range and overflow checks: the DSP code narrows deliberately and is
  bit exact with them off, which is the FPC default. Delphi defaults to on. }
{$R-}{$Q-}  { Delphi does not index pointers implicitly. }

interface

uses
  SysUtils, Math, Z.Core, GW.MP3.Simd;

const
  MP3_FB_SUBBANDS     = 32;
  MP3_FB_GRANULE      = 18;   { subband samples (and MDCT lines) per granule }

type
  { 512 sample delay line of one channel. }
  TMP3AnalysisState = record
    X: array [0 .. 511] of Single;
  end;

  TMP3SynthesisState = record
    { 1024 sample V-vector history plus the persistent window buffer. }
    S: array [0 .. 1023] of Single;
  end;

{ Sets up the prototype window; safe to call repeatedly. }
procedure MP3FilterbankInit;

{ Window coefficient C[i], i in 0..511, already divided by 2^16. }
function MP3WindowTap(aIndex: Integer): Single;

{ One 32 sample PCM block -> 32 subband samples. aState must be zeroed once
  before the first call of a stream. }
procedure MP3AnalysisBlock(var aState: TMP3AnalysisState; aIn, aSub: PSingle);

{ 18 previous + 18 current subband samples -> 18 MDCT lines. }
procedure MP3MdctLong(aPrevSub, aCurSub, aOut: PSingle);

{ The same transform over an explicit 36 entry window, so the transition blocks
  can hand in their own shape. aWindow holds w(0)..w(35), the window to apply to
  the previous granule's 18 samples followed by this granule's. }
procedure MP3MdctLongWindowed(aPrevSub, aCurSub, aOut, aWindow: PSingle);

{ Short block analysis: 6 previous + 6 current subband samples -> 6 MDCT lines.
  This is the transform the decoder inverts with mp3_l3_imdct12, and the one a
  granule with a transient needs: 18 samples are coded as three windows of six,
  so the quantisation noise of a transient cannot smear across 26 ms. }
procedure MP3MdctShort(aPrev6, aCur6, aOut: PSingle);

{ Inverse of MP3MdctLong for one band: 18 lines plus 18 samples of overlap ->
  18 output samples, the new overlap is written back. }
procedure MP3ImdctLong(aIn, aOverlap, aOut: PSingle);

{ 32 subband samples -> 32 PCM samples. aState must be zeroed once per stream.
  The scaling matches the decoder's synthesis (1/32 of the ISO matrix). }
procedure MP3SynthesisBlock(var aState: TMP3SynthesisState; aSub, aOut: PSingle);

implementation

const
  { ISO/IEC 11172-3 Table B.3, 257 coefficients in integer form. }
  ENWINDOW: array [0 .. 256] of LongInt = (
    0,    -1,    -1,    -1,    -1,    -1,    -1,    -2,
    -2,    -2,    -2,    -3,    -3,    -4,    -4,    -5,
    -5,    -6,    -7,    -7,    -8,    -9,   -10,   -11,
    -13,   -14,   -16,   -17,   -19,   -21,   -24,   -26,
    -29,   -31,   -35,   -38,   -41,   -45,   -49,   -53,
    -58,   -63,   -68,   -73,   -79,   -85,   -91,   -97,
    -104,  -111,  -117,  -125,  -132,  -139,  -147,  -154,
    -161,  -169,  -176,  -183,  -190,  -196,  -202,  -208,
    213,   218,   222,   225,   227,   228,   228,   227,
    224,   221,   215,   208,   200,   189,   177,   163,
    146,   127,   106,    83,    57,    29,    -2,   -36,
    -72,  -111,  -153,  -197,  -244,  -294,  -347,  -401,
    -459,  -519,  -581,  -645,  -711,  -779,  -848,  -919,
    -991, -1064, -1137, -1210, -1283, -1356, -1428, -1498,
    -1567, -1634, -1698, -1759, -1817, -1870, -1919, -1962,
    -2001, -2032, -2057, -2075, -2085, -2087, -2080, -2063,
    2037,  2000,  1952,  1893,  1822,  1739,  1644,  1535,
    1414,  1280,  1131,   970,   794,   605,   402,   185,
    -45,  -288,  -545,  -814, -1095, -1388, -1692, -2006,
    -2330, -2663, -3004, -3351, -3705, -4063, -4425, -4788,
    -5153, -5517, -5879, -6237, -6589, -6935, -7271, -7597,
    -7910, -8209, -8491, -8755, -8998, -9219, -9416, -9585,
    -9727, -9838, -9916, -9959, -9966, -9935, -9863, -9750,
    -9592, -9389, -9139, -8840, -8492, -8092, -7640, -7134,
    6574,  5959,  5288,  4561,  3776,  2935,  2037,  1082,
    70,  -998, -2122, -3300, -4533, -5818, -7154, -8540,
    -9975,-11455,-12980,-14548,-16155,-17799,-19478,-21189,
    -22929,-24694,-26482,-28289,-30112,-31947,-33791,-35640,
    -37489,-39336,-41176,-43006,-44821,-46617,-48390,-50137,
    -51853,-53534,-55178,-56778,-58333,-59838,-61289,-62684,
    -64019,-65290,-66494,-67629,-68692,-69679,-70590,-71420,
    -72169,-72835,-73415,-73908,-74313,-74630,-74856,-74992,
    75038
  );

{ The four trig tables, frozen. Computing them here with Cos and Sin made the
  encoded bytes depend on which RTL built the library: the analysis and the
  synthesis matrix differ in the last bit between FPC and Delphi (measured in
  temp\det\det_probe), that difference reaches the MDCT, and a coefficient
  sitting on a rounding boundary then quantises to a different level. Frozen
  bit patterns remove the dependency once and for all. }
{$I GW.MP3.Filterbank.Tables.inc}

{ Bit pattern to value. Move through a local because neither compiler lets an
  untyped var parameter bind to a function result. }
function MP3FBBitsToSingle(aBits: LongWord): Single;
var
  v: Single;
begin
  CopyPtr(@aBits, @v, SizeOf(v));
  Result := v;
end;

var
  GWindow: array [0 .. 511] of Single;
  GCosM: array [0 .. 31, 0 .. 63] of Single;
  GMdctCos: array [0 .. 17, 0 .. 35] of Single;
  GMdctWin: array [0 .. 35] of Single;
  { Short block tables. A six point transform is 72 multipliers, so computing
    the cosine once at init costs nothing next to the tables above and keeps a
    second bit pattern out of the includes. }
  GShortCos: array [0 .. 5, 0 .. 11] of Single;
  GShortWin: array [0 .. 11] of Single;
  GSynthesisCos: array [0 .. 63, 0 .. 31] of Single;
  GReady: Boolean = False;

procedure MP3FilterbankInit;
var
  i, k, n: Integer;
begin
  if GReady then
    Exit;
  GReady := True;

  for i := 0 to 256 do
    GWindow[i] := ENWINDOW[i] / 65536.0;
  { Upper half: mirrored with the sign flipped except on every 64th tap. }
  for i := 1 to 255 do
    if (i and 63) <> 0 then
      GWindow[512 - i] := -GWindow[i]
    else
      GWindow[512 - i] := GWindow[i];

  for i := 0 to 31 do
    for k := 0 to 63 do
      { Angle (k + 16), not (k - 16): the matrix must be the transpose of the
        decoder's synthesis matrixing cos((16 + n)(2k + 1)pi/64). Using the
        textbook (k - 16) form still reproduces a single tone, which is why the
        mistake hides in ear tests, but it scrambles the phase relationship
        between adjacent bands and destroys broadband material. Verified
        numerically against the decoder's own synthesis bank
        (test\codec\mp3_synth_probe, corr = 1.0 after the fix). }
      GCosM[i, k] := MP3FBBitsToSingle(MP3FB_COS_ANALYSIS[i, k]);
  { ISO/IEC 11172-3 synthesis matrix, N[i][k] = cos((16 + i)(2k + 1) pi/64).
    It has to be this exact form, not a (k - 16) variant: the analysis matrix
    above transposes into it, and any other angle scrambles the phase between
    neighbouring bands even though a single tone still looks plausible. }
  for i := 0 to 63 do
    for k := 0 to 31 do
      GSynthesisCos[i, k] := MP3FBBitsToSingle(MP3FB_COS_SYNTHESIS[i, k]);
  for k := 0 to 17 do
    for i := 0 to 35 do
      GMdctCos[k, i] := MP3FBBitsToSingle(MP3FB_COS_MDCT[k, i]);
  for i := 0 to 35 do
    GMdctWin[i] := MP3FBBitsToSingle(MP3FB_WIN_MDCT[i]);

  { Short block pair: window sin(pi (n + 1/2) / 12), cosine
    cos(pi/6 (n + 1/2 + 3)(k + 1/2)), and the 2/N pairing factor of the
    MDCT/IMDCT couple folded in - the same recipe as the 18 point transform
    above, where the factor is applied by the caller. Folding it into the table
    is possible here because only this routine uses it. }
  for n := 0 to 11 do
    GShortWin[n] := Sin(Pi * (n + 0.5) / 12.0);
  for k := 0 to 5 do
    for n := 0 to 11 do
      GShortCos[k, n] := (2.0 / 6.0) * Cos(Pi / 6.0 * (n + 0.5 + 3.0) * (k + 0.5));
end;

function MP3WindowTap(aIndex: Integer): Single;
begin
  { A tap index is documented as 0..511; anything else is a caller bug and
    used to read past the table (or fault). }
  if (aIndex < 0) or (aIndex > 511) then
    Exit(0);
  MP3FilterbankInit;
  Result := GWindow[aIndex];
end;

procedure MP3AnalysisBlock(var aState: TMP3AnalysisState; aIn, aSub: PSingle);
var
  i, k: Integer;
  z: array [0 .. 63] of Single;
  s: Single;
begin
  MP3FilterbankInit;
  { Every public block function is reachable from host code, so a nil buffer
    is rejected here instead of faulting inside the sample loop. }
  if (aIn = nil) or (aSub = nil) then
    Exit;
  { X[0] is the oldest of the 512 samples, matching the standard: the newest
    block is appended at the end and the window index grows with sample age. }
  for i := 0 to 479 do
    aState.X[i] := aState.X[i + 32];
  for i := 0 to 31 do
    aState.X[480 + i] := aIn[i];

  for i := 0 to 63 do
  begin
    s := 0;
    for k := 0 to 7 do
      s := s + GWindow[i + 64 * k] * aState.X[i + 64 * k];
    z[i] := s;
  end;
  for i := 0 to 31 do
  begin
    s := 0;
    for k := 0 to 63 do
      s := s + z[k] * GCosM[i, k];
    aSub[i] := s;
  end;
end;

procedure MP3MdctLong(aPrevSub, aCurSub, aOut: PSingle);
begin
  MP3FilterbankInit;
  MP3MdctLongWindowed(aPrevSub, aCurSub, aOut, @GMdctWin[0]);
end;

procedure MP3MdctLongWindowed(aPrevSub, aCurSub, aOut, aWindow: PSingle);
var
  k, n: Integer;
  win: array [0 .. 35] of Single;
  s: Single;
begin
  MP3FilterbankInit;
  if (aPrevSub = nil) or (aCurSub = nil) or (aOut = nil) or (aWindow = nil) then
    Exit;
  for n := 0 to 17 do
    win[n] := aPrevSub[n] * aWindow[n];
  for n := 0 to 17 do
    win[18 + n] := aCurSub[n] * aWindow[18 + n];
  for k := 0 to 17 do
  begin
    s := 0;
    for n := 0 to 35 do
      s := s + win[n] * GMdctCos[k, n];
    aOut[k] := s;
  end;
end;

procedure MP3MdctShort(aPrev6, aCur6, aOut: PSingle);
var
  k, n: Integer;
  win: array [0 .. 11] of Single;
  s: Single;
begin
  MP3FilterbankInit;
  if (aPrev6 = nil) or (aCur6 = nil) or (aOut = nil) then
    Exit;
  for n := 0 to 5 do
  begin
    win[n] := aPrev6[n] * GShortWin[n];
    win[6 + n] := aCur6[n] * GShortWin[6 + n];
  end;
  for k := 0 to 5 do
  begin
    s := 0;
    for n := 0 to 11 do
      s := s + win[n] * GShortCos[k, n];
    aOut[k] := s;
  end;
end;

procedure MP3ImdctLong(aIn, aOverlap, aOut: PSingle);
var
  k, n: Integer;
  y: array [0 .. 35] of Single;
  w: Single;
begin
  MP3FilterbankInit;
  if (aIn = nil) or (aOverlap = nil) or (aOut = nil) then
    Exit;
  for n := 0 to 35 do
  begin
    w := 0;
    for k := 0 to 17 do
      w := w + aIn[k] * GMdctCos[k, n];
    { 2/N with N = 18 is the pairing factor of the MDCT/IMDCT couple; without
      it the round trip returns the signal nine times too loud. }
    y[n] := w * (2.0 / MP3_FB_GRANULE) * GMdctWin[n];
  end;
  { 50 percent overlap add: first half adds the previous tail, second half is
    stored as the tail for the next granule. }
  for n := 0 to 17 do
  begin
    aOut[n] := aOverlap[n] + y[n];
    aOverlap[n] := y[18 + n];
  end;
end;

procedure MP3SynthesisBlock(var aState: TMP3SynthesisState; aSub, aOut: PSingle);
var
  i, k: Integer;
  v: array [0 .. 63] of Single;
  u: array [0 .. 1023] of Single;
  s: Single;
begin
  MP3FilterbankInit;
  if (aSub = nil) or (aOut = nil) then
    Exit;
  { Matrixing to the 64 sample V vector. The assembler kernel, when the build
    has one and the caller switched it on, fills v with the same numbers; the
    scalar path stays as the reference and as the only path on targets without
    assembler support. }
  if not MP3SimdSynthesisMatrix(aSub, @GSynthesisCos[0, 0], @v[0]) then
  begin
    for i := 0 to 63 do
    begin
      s := 0;
      for k := 0 to 31 do
        s := s + aSub[k] * GSynthesisCos[i, k];
      v[i] := s;
    end;
  end;
  { Shift the 1024 sample history and prepend the new V vector. }
  for i := 1023 downto 64 do
    aState.S[i] := aState.S[i - 64];
  for i := 0 to 63 do
    aState.S[i] := v[i];
  { The standard builds U out of the history with a 64 sample stride inside
    the 512 sample fold window; the window is applied to the 512 values and
    every 32nd of the 16 groups is summed into one output sample. }
  for i := 0 to 7 do
    for k := 0 to 31 do
    begin
      u[64 * i + k] := aState.S[128 * i + k];
      u[64 * i + 32 + k] := aState.S[128 * i + 96 + k];
    end;
  if not MP3SimdSynthesisFold(@u[0], @GWindow[0], aOut) then
  begin
    for i := 0 to 31 do
    begin
      s := 0;
      for k := 0 to 15 do
        s := s + u[i + 32 * k] * GWindow[i + 32 * k];
      { The decoder's own synthesis divides by 32 as part of the matrixing; ours
        keeps the raw matrix so callers see the ISO scale. }
      aOut[i] := s / 32;
    end;
  end;
end;

end.
