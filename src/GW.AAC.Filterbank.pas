{ ****************************************************************************** }
{ * Z.AAC.Filterbank                                                         * }
{ * ------------------------------------------------------------------------ * }
{ * AAC MDCT / IMDCT filterbank (ISO/IEC 14496-3 4.6.11).                    * }
{ *                                                                          * }
{ *   long  block: 2048 time samples <-> 1024 spectral lines                 * }
{ *   short block:  256 time samples <->  128 spectral lines                 * }
{ *                                                                          * }
{ * The transform is expressed as a length-M DCT-IV, which is evaluated with  * }
{ * a length-2M complex FFT. All twiddles are bit-frozen single precision    * }
{ * constants (Z.AAC.Tables.inc) so every target computes the same numbers.  * }
{ * The inverse includes the 2/M scaling of the AAC specification, which     * }
{ * makes the pair satisfy TDAC perfect reconstruction with a sine window.   * }
{ ****************************************************************************** }

unit GW.AAC.Filterbank;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}
{$R-}{$Q-}

interface

uses
  SysUtils, Z.Core, GW.AAC.Types, GW.AAC.Tables;

type
  TAACFilterbank = record
    { Forward MDCT of a windowed 2048 sample block. }
    procedure MDCTLong(aWindowed, aOut: PSingle);
    { Inverse MDCT producing 2048 unwindowed time samples. }
    procedure IMDCTLong(aIn, aOut: PSingle);
    { Short variants used by EIGHT_SHORT_SEQUENCE. }
    procedure MDCTShort(aWindowed, aOut: PSingle);
    procedure IMDCTShort(aIn, aOut: PSingle);
  end;

implementation

procedure FFTForward(aRe, aIm: PSingle; aN: Integer; aTwRe, aTwIm: PSingle);
var
  i, j, bit, length, half, start, k, step: Integer;
  tr, ti, ur, ui, vr, vi, wr, wi: Single;
begin
  { Bit reversal permutation. }
  j := 0;
  for i := 1 to aN - 1 do
  begin
    bit := aN shr 1;
    while (j and bit) <> 0 do
    begin
      j := j xor bit;
      bit := bit shr 1;
    end;
    j := j xor bit;
    if i < j then
    begin
      tr := aRe[i]; aRe[i] := aRe[j]; aRe[j] := tr;
      ti := aIm[i]; aIm[i] := aIm[j]; aIm[j] := ti;
    end;
  end;
  length := 2;
  while length <= aN do
  begin
    half := length shr 1;
    step := aN div length;
    start := 0;
    while start < aN do
    begin
      for k := 0 to half - 1 do
      begin
        wr := aTwRe[k * step];
        wi := aTwIm[k * step];
        ur := aRe[start + k];
        ui := aIm[start + k];
        vr := aRe[start + k + half] * wr - aIm[start + k + half] * wi;
        vi := aRe[start + k + half] * wi + aIm[start + k + half] * wr;
        aRe[start + k] := ur + vr;
        aIm[start + k] := ui + vi;
        aRe[start + k + half] := ur - vr;
        aIm[start + k + half] := ui - vi;
      end;
      Inc(start, length);
    end;
    length := length shl 1;
  end;
end;

procedure DCT4Long(aIn, aOut: PSingle);
var
  re, im: array [0 .. 2047] of Single;
  i: Integer;
begin
  { Pre-twiddle and zero pad to 2M = 2048. }
  for i := 0 to 1023 do
  begin
    re[i] := aIn[i] * AAC_DCT1024_PRE_RE[i];
    im[i] := aIn[i] * AAC_DCT1024_PRE_IM[i];
  end;
  for i := 1024 to 2047 do
  begin
    re[i] := 0;
    im[i] := 0;
  end;
  FFTForward(@re[0], @im[0], 2048, @AAC_FFT2048_RE[0], @AAC_FFT2048_IM[0]);
  { Post-twiddle: real part of A[k] * post[k]. }
  for i := 0 to 1023 do
    aOut[i] := re[i] * AAC_DCT1024_POST_RE[i] - im[i] * AAC_DCT1024_POST_IM[i];
end;

procedure DCT4Short(aIn, aOut: PSingle);
var
  re, im: array [0 .. 255] of Single;
  i: Integer;
begin
  for i := 0 to 127 do
  begin
    re[i] := aIn[i] * AAC_DCT128_PRE_RE[i];
    im[i] := aIn[i] * AAC_DCT128_PRE_IM[i];
  end;
  for i := 128 to 255 do
  begin
    re[i] := 0;
    im[i] := 0;
  end;
  FFTForward(@re[0], @im[0], 256, @AAC_FFT256_RE[0], @AAC_FFT256_IM[0]);
  for i := 0 to 127 do
    aOut[i] := re[i] * AAC_DCT128_POST_RE[i] - im[i] * AAC_DCT128_POST_IM[i];
end;

procedure TAACFilterbank.MDCTLong(aWindowed, aOut: PSingle);
var
  z, tmp: array [0 .. 1023] of Single;
  m: Integer;
begin
  { Fold the 2048 samples into the 1024 point DCT-IV input. }
  for m := 0 to 511 do
    z[m] := -aWindowed[m + 1536] - aWindowed[1535 - m];
  for m := 0 to 511 do
    z[512 + m] := aWindowed[m] - aWindowed[1023 - m];
  DCT4Long(@z[0], @tmp[0]);
  for m := 0 to 1023 do
    aOut[m] := tmp[m];
end;

procedure TAACFilterbank.IMDCTLong(aIn, aOut: PSingle);
const
  SCALE = 2.0 / 1024.0;
var
  z: array [0 .. 1023] of Single;
  n: Integer;
begin
  DCT4Long(aIn, @z[0]);
  for n := 0 to 511 do
    aOut[n] := SCALE * z[n + 512];
  for n := 512 to 1023 do
    aOut[n] := -SCALE * z[1535 - n];
  for n := 1024 to 1535 do
    aOut[n] := -SCALE * z[1535 - n];
  for n := 1536 to 2047 do
    aOut[n] := -SCALE * z[n - 1536];
end;

procedure TAACFilterbank.MDCTShort(aWindowed, aOut: PSingle);
var
  z, tmp: array [0 .. 127] of Single;
  m: Integer;
begin
  for m := 0 to 63 do
    z[m] := -aWindowed[m + 192] - aWindowed[191 - m];
  for m := 0 to 63 do
    z[64 + m] := aWindowed[m] - aWindowed[127 - m];
  DCT4Short(@z[0], @tmp[0]);
  for m := 0 to 127 do
    aOut[m] := tmp[m];
end;

procedure TAACFilterbank.IMDCTShort(aIn, aOut: PSingle);
const
  SCALE = 2.0 / 128.0;
var
  z: array [0 .. 127] of Single;
  n: Integer;
begin
  DCT4Short(aIn, @z[0]);
  for n := 0 to 63 do
    aOut[n] := SCALE * z[n + 64];
  for n := 64 to 127 do
    aOut[n] := -SCALE * z[191 - n];
  for n := 128 to 191 do
    aOut[n] := -SCALE * z[191 - n];
  for n := 192 to 255 do
    aOut[n] := -SCALE * z[n - 192];
end;

end.
