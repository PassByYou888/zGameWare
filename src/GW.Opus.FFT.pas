unit GW.Opus.FFT;

// Radix-2/3/4/5 mixed-radix complex FFT used by the CELT MDCT.
// Port of libopus celt/kiss_fft.c (opus_fft_impl and butterflies) using the
// static 48 kHz twiddle/bit-reversal tables from celt/static_modes_float.h.

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Opus.Types, GW.Opus.Tables;

// In-place FFT on fout[0..nfft-1] already in bit-reversed order.
// StateIndex: 0 -> nfft 480, 1 -> nfft 240, 2 -> nfft 120, 3 -> nfft 60.
procedure OpusFFTImpl(var fout: TComplexArray; StateIndex: LongInt);

implementation

procedure Bfly2(var Fout: TComplexArray; m, N, startOff: LongInt);
var
  i: LongInt;
  p: LongInt;
  t: TComplex;
  tw: Single;
begin
  tw := 0.7071067812;
  p := startOff;
  for i := 0 to N - 1 do
  begin
    t := Fout[p + 4];
    Fout[p + 4].Re := Fout[p].Re - t.Re;
    Fout[p + 4].Im := Fout[p].Im - t.Im;
    Fout[p].Re := Fout[p].Re + t.Re;
    Fout[p].Im := Fout[p].Im + t.Im;

    t.Re := (Fout[p + 5].Re + Fout[p + 5].Im) * tw;
    t.Im := (Fout[p + 5].Im - Fout[p + 5].Re) * tw;
    Fout[p + 5].Re := Fout[p + 1].Re - t.Re;
    Fout[p + 5].Im := Fout[p + 1].Im - t.Im;
    Fout[p + 1].Re := Fout[p + 1].Re + t.Re;
    Fout[p + 1].Im := Fout[p + 1].Im + t.Im;

    t.Re := Fout[p + 6].Im;
    t.Im := -Fout[p + 6].Re;
    Fout[p + 6].Re := Fout[p + 2].Re - t.Re;
    Fout[p + 6].Im := Fout[p + 2].Im - t.Im;
    Fout[p + 2].Re := Fout[p + 2].Re + t.Re;
    Fout[p + 2].Im := Fout[p + 2].Im + t.Im;

    t.Re := (Fout[p + 7].Im - Fout[p + 7].Re) * tw;
    t.Im := -(Fout[p + 7].Im + Fout[p + 7].Re) * tw;
    Fout[p + 7].Re := Fout[p + 3].Re - t.Re;
    Fout[p + 7].Im := Fout[p + 3].Im - t.Im;
    Fout[p + 3].Re := Fout[p + 3].Re + t.Re;
    Fout[p + 3].Im := Fout[p + 3].Im + t.Im;

    Inc(p, 8);
  end;
end;

procedure Bfly4(var Fout: TComplexArray; fstride: LongInt; m, N, mm, startOff: LongInt);
var
  i, j, p: LongInt;
  scratch0, scratch1, s0, s1, s2, s3, tmp: TComplex;
  tw1, tw2, tw3: LongInt;
  m2, m3: LongInt;
begin
  if m = 1 then
  begin
    p := startOff;
    for i := 0 to N - 1 do
    begin
      scratch0.Re := Fout[p].Re - Fout[p + 2].Re;
      scratch0.Im := Fout[p].Im - Fout[p + 2].Im;
      Fout[p].Re := Fout[p].Re + Fout[p + 2].Re;
      Fout[p].Im := Fout[p].Im + Fout[p + 2].Im;
      scratch1.Re := Fout[p + 1].Re + Fout[p + 3].Re;
      scratch1.Im := Fout[p + 1].Im + Fout[p + 3].Im;
      Fout[p + 2].Re := Fout[p].Re - scratch1.Re;
      Fout[p + 2].Im := Fout[p].Im - scratch1.Im;
      Fout[p].Re := Fout[p].Re + scratch1.Re;
      Fout[p].Im := Fout[p].Im + scratch1.Im;
      scratch1.Re := Fout[p + 1].Re - Fout[p + 3].Re;
      scratch1.Im := Fout[p + 1].Im - Fout[p + 3].Im;

      Fout[p + 1].Re := scratch0.Re + scratch1.Im;
      Fout[p + 1].Im := scratch0.Im - scratch1.Re;
      Fout[p + 3].Re := scratch0.Re - scratch1.Im;
      Fout[p + 3].Im := scratch0.Im + scratch1.Re;
      Inc(p, 4);
    end;
  end
  else
  begin
    m2 := 2 * m;
    m3 := 3 * m;
    for i := 0 to N - 1 do
    begin
      p := startOff + i * mm;
      tw1 := 0;
      tw2 := 0;
      tw3 := 0;
      for j := 0 to m - 1 do
      begin
        // C_MUL(scratch[0], Fout[m], *tw1)
        s0.Re := Fout[p + m].Re * OPUS_FFT_TWIDDLE_RE[tw1] - Fout[p + m].Im * OPUS_FFT_TWIDDLE_IM[tw1];
        s0.Im := Fout[p + m].Re * OPUS_FFT_TWIDDLE_IM[tw1] + Fout[p + m].Im * OPUS_FFT_TWIDDLE_RE[tw1];
        // C_MUL(scratch[1], Fout[m2], *tw2)
        s1.Re := Fout[p + m2].Re * OPUS_FFT_TWIDDLE_RE[tw2] - Fout[p + m2].Im * OPUS_FFT_TWIDDLE_IM[tw2];
        s1.Im := Fout[p + m2].Re * OPUS_FFT_TWIDDLE_IM[tw2] + Fout[p + m2].Im * OPUS_FFT_TWIDDLE_RE[tw2];
        // C_MUL(scratch[2], Fout[m3], *tw3)
        s2.Re := Fout[p + m3].Re * OPUS_FFT_TWIDDLE_RE[tw3] - Fout[p + m3].Im * OPUS_FFT_TWIDDLE_IM[tw3];
        s2.Im := Fout[p + m3].Re * OPUS_FFT_TWIDDLE_IM[tw3] + Fout[p + m3].Im * OPUS_FFT_TWIDDLE_RE[tw3];

        // C_SUB(scratch[5], *Fout, scratch[1]); C_ADDTO(*Fout, scratch[1]);
        tmp.Re := Fout[p].Re - s1.Re;
        tmp.Im := Fout[p].Im - s1.Im;
        Fout[p].Re := Fout[p].Re + s1.Re;
        Fout[p].Im := Fout[p].Im + s1.Im;
        // C_ADD(scratch[3], scratch[0], scratch[2]); C_SUB(scratch[4], scratch[0], scratch[2]);
        s3.Re := s0.Re + s2.Re;
        s3.Im := s0.Im + s2.Im;
        s2.Re := s0.Re - s2.Re;
        s2.Im := s0.Im - s2.Im;
        // C_SUB(Fout[m2], *Fout, scratch[3]);
        Fout[p + m2].Re := Fout[p].Re - s3.Re;
        Fout[p + m2].Im := Fout[p].Im - s3.Im;
        tw1 := tw1 + fstride;
        tw2 := tw2 + fstride * 2;
        tw3 := tw3 + fstride * 3;
        // C_ADDTO(*Fout, scratch[3]);
        Fout[p].Re := Fout[p].Re + s3.Re;
        Fout[p].Im := Fout[p].Im + s3.Im;

        Fout[p + m].Re := tmp.Re + s2.Im;
        Fout[p + m].Im := tmp.Im - s2.Re;
        Fout[p + m3].Re := tmp.Re - s2.Im;
        Fout[p + m3].Im := tmp.Im + s2.Re;
        Inc(p);
      end;
    end;
  end;
end;

procedure Bfly3(var Fout: TComplexArray; fstride: LongInt; m, N, mm, startOff: LongInt);
var
  i, k, p: LongInt;
  m2: LongInt;
  tw1, tw2: LongInt;
  s0, s1, s2, s3: TComplex;
  epi3i: Single;
begin
  m2 := 2 * m;
  epi3i := OPUS_FFT_TWIDDLE_IM[fstride * m];
  for i := 0 to N - 1 do
  begin
    p := startOff + i * mm;
    tw1 := 0;
    tw2 := 0;
    k := m;
    repeat
      s1.Re := Fout[p + m].Re * OPUS_FFT_TWIDDLE_RE[tw1] - Fout[p + m].Im * OPUS_FFT_TWIDDLE_IM[tw1];
      s1.Im := Fout[p + m].Re * OPUS_FFT_TWIDDLE_IM[tw1] + Fout[p + m].Im * OPUS_FFT_TWIDDLE_RE[tw1];
      s2.Re := Fout[p + m2].Re * OPUS_FFT_TWIDDLE_RE[tw2] - Fout[p + m2].Im * OPUS_FFT_TWIDDLE_IM[tw2];
      s2.Im := Fout[p + m2].Re * OPUS_FFT_TWIDDLE_IM[tw2] + Fout[p + m2].Im * OPUS_FFT_TWIDDLE_RE[tw2];

      s3.Re := s1.Re + s2.Re;
      s3.Im := s1.Im + s2.Im;
      s0.Re := s1.Re - s2.Re;
      s0.Im := s1.Im - s2.Im;
      tw1 := tw1 + fstride;
      tw2 := tw2 + fstride * 2;

      Fout[p + m].Re := Fout[p].Re - 0.5 * s3.Re;
      Fout[p + m].Im := Fout[p].Im - 0.5 * s3.Im;

      s0.Re := s0.Re * epi3i;
      s0.Im := s0.Im * epi3i;

      Fout[p].Re := Fout[p].Re + s3.Re;
      Fout[p].Im := Fout[p].Im + s3.Im;

      Fout[p + m2].Re := Fout[p + m].Re + s0.Im;
      Fout[p + m2].Im := Fout[p + m].Im - s0.Re;

      Fout[p + m].Re := Fout[p + m].Re - s0.Im;
      Fout[p + m].Im := Fout[p + m].Im + s0.Re;

      Inc(p);
      Dec(k);
    until k = 0;
  end;
end;

procedure Bfly5(var Fout: TComplexArray; fstride: LongInt; m, N, mm, startOff: LongInt);
var
  i, u, p, p0, p1, p2, p3, p4: LongInt;
  s: array[0..12] of TComplex;
  yaRe, yaIm, ybRe, ybIm: Single;
  tw: LongInt;
  idx: LongInt;
begin
  yaRe := OPUS_FFT_TWIDDLE_RE[fstride * m];
  yaIm := OPUS_FFT_TWIDDLE_IM[fstride * m];
  ybRe := OPUS_FFT_TWIDDLE_RE[fstride * 2 * m];
  ybIm := OPUS_FFT_TWIDDLE_IM[fstride * 2 * m];
  for i := 0 to N - 1 do
  begin
    p0 := startOff + i * mm;
    p1 := p0 + m;
    p2 := p0 + 2 * m;
    p3 := p0 + 3 * m;
    p4 := p0 + 4 * m;
    for u := 0 to m - 1 do
    begin
      s[0] := Fout[p0];
      idx := u * fstride;
      s[1].Re := Fout[p1].Re * OPUS_FFT_TWIDDLE_RE[idx] - Fout[p1].Im * OPUS_FFT_TWIDDLE_IM[idx];
      s[1].Im := Fout[p1].Re * OPUS_FFT_TWIDDLE_IM[idx] + Fout[p1].Im * OPUS_FFT_TWIDDLE_RE[idx];
      idx := 2 * u * fstride;
      s[2].Re := Fout[p2].Re * OPUS_FFT_TWIDDLE_RE[idx] - Fout[p2].Im * OPUS_FFT_TWIDDLE_IM[idx];
      s[2].Im := Fout[p2].Re * OPUS_FFT_TWIDDLE_IM[idx] + Fout[p2].Im * OPUS_FFT_TWIDDLE_RE[idx];
      idx := 3 * u * fstride;
      s[3].Re := Fout[p3].Re * OPUS_FFT_TWIDDLE_RE[idx] - Fout[p3].Im * OPUS_FFT_TWIDDLE_IM[idx];
      s[3].Im := Fout[p3].Re * OPUS_FFT_TWIDDLE_IM[idx] + Fout[p3].Im * OPUS_FFT_TWIDDLE_RE[idx];
      idx := 4 * u * fstride;
      s[4].Re := Fout[p4].Re * OPUS_FFT_TWIDDLE_RE[idx] - Fout[p4].Im * OPUS_FFT_TWIDDLE_IM[idx];
      s[4].Im := Fout[p4].Re * OPUS_FFT_TWIDDLE_IM[idx] + Fout[p4].Im * OPUS_FFT_TWIDDLE_RE[idx];

      s[7].Re := s[1].Re + s[4].Re;
      s[7].Im := s[1].Im + s[4].Im;
      s[10].Re := s[1].Re - s[4].Re;
      s[10].Im := s[1].Im - s[4].Im;
      s[8].Re := s[2].Re + s[3].Re;
      s[8].Im := s[2].Im + s[3].Im;
      s[9].Re := s[2].Re - s[3].Re;
      s[9].Im := s[2].Im - s[3].Im;

      Fout[p0].Re := Fout[p0].Re + (s[7].Re + s[8].Re);
      Fout[p0].Im := Fout[p0].Im + (s[7].Im + s[8].Im);

      s[5].Re := s[0].Re + (s[7].Re * yaRe + s[8].Re * ybRe);
      s[5].Im := s[0].Im + (s[7].Im * yaRe + s[8].Im * ybRe);

      s[6].Re := s[10].Im * yaIm + s[9].Im * ybIm;
      s[6].Im := -(s[10].Re * yaIm + s[9].Re * ybIm);

      Fout[p1].Re := s[5].Re - s[6].Re;
      Fout[p1].Im := s[5].Im - s[6].Im;
      Fout[p4].Re := s[5].Re + s[6].Re;
      Fout[p4].Im := s[5].Im + s[6].Im;

      s[11].Re := s[0].Re + (s[7].Re * ybRe + s[8].Re * yaRe);
      s[11].Im := s[0].Im + (s[7].Im * ybRe + s[8].Im * yaRe);
      s[12].Re := s[9].Im * yaIm - s[10].Im * ybIm;
      s[12].Im := s[10].Re * ybIm - s[9].Re * yaIm;

      Fout[p2].Re := s[11].Re + s[12].Re;
      Fout[p2].Im := s[11].Im + s[12].Im;
      Fout[p3].Re := s[11].Re - s[12].Re;
      Fout[p3].Im := s[11].Im - s[12].Im;

      Inc(p0); Inc(p1); Inc(p2); Inc(p3); Inc(p4);
    end;
  end;
  tw := 0;
  if tw <> 0 then p := 0; // keep compiler quiet about unused tw
end;

procedure OpusFFTImpl(var fout: TComplexArray; StateIndex: LongInt);
var
  factors: array[0..15] of SmallInt;
  nf: Integer;
  m2, m, p, L, i, shift: LongInt;
  fstride: array[0..8] of LongInt;
  v: LongInt;
begin
  case StateIndex of
    0: begin nf := 480; shift := 0; for i := 0 to 15 do factors[i] := OPUS_FFT_FACTORS0[i]; end;
    1: begin nf := 240; shift := 1; for i := 0 to 15 do factors[i] := OPUS_FFT_FACTORS1[i]; end;
    2: begin nf := 120; shift := 2; for i := 0 to 15 do factors[i] := OPUS_FFT_FACTORS2[i]; end;
  else
    begin nf := 60; shift := 3; for i := 0 to 15 do factors[i] := OPUS_FFT_FACTORS3[i]; end;
  end;

  fstride[0] := 1;
  L := 0;
  repeat
    p := factors[2 * L];
    m := factors[2 * L + 1];
    fstride[L + 1] := fstride[L] * p;
    Inc(L);
  until m = 1;
  m := factors[2 * L - 1];
  i := L - 1;
  while i >= 0 do
  begin
    if i <> 0 then
      m2 := factors[2 * i - 1]
    else
      m2 := 1;
    case factors[2 * i] of
      2: Bfly2(fout, m, fstride[i], 0);
      4: Bfly4(fout, fstride[i] shl shift, m, fstride[i], m2, 0);
      3: Bfly3(fout, fstride[i] shl shift, m, fstride[i], m2, 0);
      5: Bfly5(fout, fstride[i] shl shift, m, fstride[i], m2, 0);
    end;
    m := m2;
    Dec(i);
  end;
  if nf = 0 then v := 0;
end;

end.
