unit GW.Opus.Mdct;

// CELT MDCT / IMDCT (port of libopus celt/mdct.c, float build).
// Uses the static 48 kHz twiddle tables (OPUS_MDCT_TWIDDLES960) and the
// FFT unit. Buffers follow the C layout: forward takes N2+overlap input
// samples, backward writes N+overlap samples at 'outp[outpBase]'.
// Base offsets are passed explicitly so no temporary slices are needed.

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Opus.Types, GW.Opus.Tables, GW.Opus.FFT;

// overlap must be mode->overlap (120), shift 0..3, stride = block count B.
procedure MdctForward(const inp: TSingleArray; inpBase: LongInt;
  var outp: TSingleArray; outpBase, overlap, shift, stride: LongInt);

procedure MdctBackward(const inp: TSingleArray; inpBase: LongInt;
  var outp: TSingleArray; outpBase, overlap, shift, stride: LongInt);

implementation

const
  MDCT_FFT_SCALE: array[0..3] of Single =
    (0.002083333, 0.004166667, 0.008333333, 0.016666667);
  MDCT_MAX_N = 1920;

function TrigOffset(shift: LongInt): LongInt; inline;
begin
  Result := MDCT_MAX_N - (MDCT_MAX_N shr shift);
end;

procedure MdctForward(const inp: TSingleArray; inpBase: LongInt;
  var outp: TSingleArray; outpBase, overlap, shift, stride: LongInt);
var
  N, N2, N4, ofs, i, p, iBase, iMid, iEnd: LongInt;
  f: TSingleArray;
  f2: TComplexArray;
  xp1, xp2, wp1, wp2: LongInt;
  w1, w2, re, im, yr, yi, t0, t1, scale: Single;
  yp1, yp2, rev: LongInt;
begin
  N := MDCT_MAX_N shr shift;
  N2 := N shr 1;
  N4 := N shr 2;
  ofs := TrigOffset(shift);

  SetLength(f, N2);
  SetLength(f2, N4);

  // Window, shuffle, fold: C version keeps pointer pairs moving inward.
  xp1 := inpBase + (overlap shr 1);
  xp2 := inpBase + N2 - 1 + (overlap shr 1);
  wp1 := (overlap shr 1);
  wp2 := (overlap shr 1) - 1;
  p := 0;
  // First loop
  iBase := (overlap + 3) shr 2;
  for i := 0 to iBase - 1 do
  begin
    w1 := OPUS_WINDOW120[wp1];
    w2 := OPUS_WINDOW120[wp2];
    f[p] := w2 * inp[xp1 + N2] + w1 * inp[xp2];
    f[p + 1] := w1 * inp[xp1] - w2 * inp[xp2 - N2];
    Inc(p, 2);
    Inc(xp1, 2);
    Dec(xp2, 2);
    Inc(wp1, 2);
    Dec(wp2, 2);
  end;
  // Middle loop
  iMid := N4 - ((overlap + 3) shr 2);
  for i := iBase to iMid - 1 do
  begin
    f[p] := inp[xp2];
    f[p + 1] := inp[xp1];
    Inc(p, 2);
    Inc(xp1, 2);
    Dec(xp2, 2);
  end;
  // Last loop
  wp1 := 0;
  wp2 := overlap - 1;
  iEnd := N4;
  for i := iMid to iEnd - 1 do
  begin
    w1 := OPUS_WINDOW120[wp1];
    w2 := OPUS_WINDOW120[wp2];
    f[p] := -w1 * inp[xp1 - N2] + w2 * inp[xp2];
    f[p + 1] := w2 * inp[xp1] + w1 * inp[xp2 + N2];
    Inc(p, 2);
    Inc(xp1, 2);
    Dec(xp2, 2);
    Inc(wp1, 2);
    Dec(wp2, 2);
  end;

  // Pre-rotation + scaling, placed in bit-reversed order
  scale := MDCT_FFT_SCALE[shift];
  for i := 0 to N4 - 1 do
  begin
    re := f[2 * i];
    im := f[2 * i + 1];
    t0 := OPUS_MDCT_TWIDDLES960[ofs + i];
    t1 := OPUS_MDCT_TWIDDLES960[ofs + N4 + i];
    yr := (re * t0 - im * t1) * scale;
    yi := (im * t0 + re * t1) * scale;
    case shift of
      0: rev := OPUS_FFT_BITREV480[i];
      1: rev := OPUS_FFT_BITREV240[i];
      2: rev := OPUS_FFT_BITREV120[i];
    else
      rev := OPUS_FFT_BITREV60[i];
    end;
    f2[rev].Re := yr;
    f2[rev].Im := yi;
  end;

  OpusFFTImpl(f2, shift);

  // Post-rotate
  yp1 := outpBase;
  yp2 := outpBase + stride * (N2 - 1);
  for i := 0 to N4 - 1 do
  begin
    t0 := OPUS_MDCT_TWIDDLES960[ofs + i];
    t1 := OPUS_MDCT_TWIDDLES960[ofs + N4 + i];
    yr := f2[i].Im * t1 - f2[i].Re * t0;
    yi := f2[i].Re * t1 + f2[i].Im * t0;
    outp[yp1] := yr;
    outp[yp2] := yi;
    Inc(yp1, 2 * stride);
    Dec(yp2, 2 * stride);
  end;
end;

procedure MdctBackward(const inp: TSingleArray; inpBase: LongInt;
  var outp: TSingleArray; outpBase, overlap, shift, stride: LongInt);
var
  N, N2, N4, ofs, i, rev: LongInt;
  yc: TComplexArray;
  t0, t1, yr, yi, re, im, x1, x2, w1, w2: Single;
  yp0, yp1: LongInt;
  xpMir1, xpMir2, wp1, wp2: LongInt;
  xp1, xp2: LongInt;
begin
  N := MDCT_MAX_N shr shift;
  N2 := N shr 1;
  N4 := N shr 2;
  ofs := TrigOffset(shift);

  SetLength(yc, N4);

  // Pre-rotate; store directly in bit-reversed order.
  xp1 := inpBase;
  xp2 := inpBase + stride * (N2 - 1);
  for i := 0 to N4 - 1 do
  begin
    case shift of
      0: rev := OPUS_FFT_BITREV480[i];
      1: rev := OPUS_FFT_BITREV240[i];
      2: rev := OPUS_FFT_BITREV120[i];
    else
      rev := OPUS_FFT_BITREV60[i];
    end;
    t0 := OPUS_MDCT_TWIDDLES960[ofs + i];
    t1 := OPUS_MDCT_TWIDDLES960[ofs + N4 + i];
    yr := inp[xp2] * t0 + inp[xp1] * t1;
    yi := inp[xp1] * t0 - inp[xp2] * t1;
    // Swap real and imag because we use a forward FFT instead of an IFFT.
    yc[rev].Re := yi;
    yc[rev].Im := yr;
    Inc(xp1, 2 * stride);
    Dec(xp2, 2 * stride);
  end;

  OpusFFTImpl(yc, shift);

  // Store FFT result into the output region (out + overlap/2) as float pairs.
  // There are N4 complex values = N2 floats.
  for i := 0 to N4 - 1 do
  begin
    outp[outpBase + (overlap shr 1) + 2 * i] := yc[i].Re;
    outp[outpBase + (overlap shr 1) + 2 * i + 1] := yc[i].Im;
  end;

  // Post-rotate and de-shuffle from both ends.
  yp0 := outpBase + (overlap shr 1);
  yp1 := outpBase + (overlap shr 1) + N2 - 2;
  for i := 0 to ((N4 + 1) shr 1) - 1 do
  begin
    re := outp[yp0 + 1];
    im := outp[yp0];
    t0 := OPUS_MDCT_TWIDDLES960[ofs + i];
    t1 := OPUS_MDCT_TWIDDLES960[ofs + N4 + i];
    yr := re * t0 + im * t1;
    yi := re * t1 - im * t0;

    re := outp[yp1 + 1];
    im := outp[yp1];
    outp[yp0] := yr;
    outp[yp1 + 1] := yi;

    t0 := OPUS_MDCT_TWIDDLES960[ofs + (N4 - i - 1)];
    t1 := OPUS_MDCT_TWIDDLES960[ofs + (N2 - i - 1)];
    yr := re * t0 + im * t1;
    yi := re * t1 - im * t0;
    outp[yp1] := yr;
    outp[yp0 + 1] := yi;
    Inc(yp0, 2);
    Dec(yp1, 2);
  end;

  // Mirror on both sides for TDAC
  xpMir1 := outpBase + overlap - 1;
  xpMir2 := outpBase;
  wp1 := 0;
  wp2 := overlap - 1;
  for i := 0 to (overlap shr 1) - 1 do
  begin
    x1 := outp[xpMir1];
    x2 := outp[xpMir2];
    w1 := OPUS_WINDOW120[wp1];
    w2 := OPUS_WINDOW120[wp2];
    outp[xpMir2] := w2 * x2 - w1 * x1;
    outp[xpMir1] := w1 * x2 + w2 * x1;
    Inc(xpMir2);
    Dec(xpMir1);
    Inc(wp1);
    Dec(wp2);
  end;
end;

end.
