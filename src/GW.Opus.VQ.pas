unit GW.Opus.VQ;

// Vector quantisation helpers: PVQ search, renormalisation, spreading
// rotation and collapse masks. Port of libopus celt/vq.c (float build).

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Opus.Types, GW.Opus.Cwrs, GW.Opus.EntCode;

procedure exp_rotation(var X: TSingleArray; base, len, dir, stride, K, spread: LongInt);
procedure renormalise_vector(var X: TSingleArray; base, N: LongInt; gain: Single);
function alg_unquant(var X: TSingleArray; base, N, K, spread, B: LongInt;
  var dec: TECDec; gain: Single): LongWord;
function alg_quant(var X: TSingleArray; base, N, K, spread, B: LongInt;
  var enc: TECEnc; gain: Single): LongWord;
function op_pvq_search(var X: TSingleArray; base: LongInt; var iy: TIntArray; K, N: LongInt): Single;
function stereo_itheta(const X: TSingleArray; baseX: LongInt;
  const Y: TSingleArray; baseY: LongInt; stereo, N: LongInt): Integer;
function extract_collapse_mask(const iy: TIntArray; N, B: LongInt): LongWord;

implementation

uses
  Math;

procedure exp_rotation1(var X: TSingleArray; base, len, stride: LongInt; c, s: Single);
var
  i, p: LongInt;
  x1, x2: Single;
begin
  p := base;
  for i := 0 to len - stride - 1 do
  begin
    x1 := X[p];
    x2 := X[p + stride];
    X[p + stride] := c * x2 + s * x1;
    X[p] := c * x1 - s * x2;
    Inc(p);
  end;
  p := base + len - 2 * stride - 1;
  for i := len - 2 * stride - 1 downto 0 do
  begin
    x1 := X[p];
    x2 := X[p + stride];
    X[p + stride] := c * x2 + s * x1;
    X[p] := c * x1 - s * x2;
    Dec(p);
  end;
end;

procedure exp_rotation(var X: TSingleArray; base, len, dir, stride, K, spread: LongInt);
const
  SPREAD_FACTOR: array[0..2] of LongInt = (15, 10, 5);
var
  i, stride2, factor: LongInt;
  gain, theta, c, s: Single;
begin
  if (2 * K >= len) or (spread = SPREAD_NONE) then Exit;
  factor := SPREAD_FACTOR[spread - 1];
  gain := len / (len + factor * K);
  theta := 0.5 * (gain * gain);
  c := celt_cos_norm(theta);
  s := celt_cos_norm(1.0 - theta);
  stride2 := 0;
  if len >= 8 * stride then
  begin
    stride2 := 1;
    while ((stride2 * stride2 + stride2) * stride + (stride shr 2)) < len do
      Inc(stride2);
  end;
  len := len div stride;
  for i := 0 to stride - 1 do
  begin
    if dir < 0 then
    begin
      if stride2 <> 0 then
        exp_rotation1(X, base + i * len, len, stride2, s, c);
      exp_rotation1(X, base + i * len, len, 1, c, s);
    end
    else
    begin
      exp_rotation1(X, base + i * len, len, 1, c, -s);
      if stride2 <> 0 then
        exp_rotation1(X, base + i * len, len, stride2, s, -c);
    end;
  end;
end;

procedure normalise_residual(const iy: TIntArray; var X: TSingleArray;
  base, N: LongInt; Ryy, gain: Single);
var
  i: LongInt;
  g: Single;
begin
  g := celt_rsqrt(Ryy) * gain;
  for i := 0 to N - 1 do
    X[base + i] := g * iy[i];
end;

function extract_collapse_mask(const iy: TIntArray; N, B: LongInt): LongWord;
var
  N0, i, j: LongInt;
  tmp: LongInt;
  mask: LongWord;
begin
  if B <= 1 then
  begin
    Result := 1;
    Exit;
  end;
  N0 := N div B;
  mask := 0;
  for i := 0 to B - 1 do
  begin
    tmp := 0;
    for j := 0 to N0 - 1 do
      tmp := tmp or iy[i * N0 + j];
    if tmp <> 0 then
      mask := mask or (LongWord(1) shl i);
  end;
  Result := mask;
end;

function op_pvq_search(var X: TSingleArray; base: LongInt; var iy: TIntArray; K, N: LongInt): Single;
var
  y: TSingleArray;
  signx: TIntArray;
  i, j, pulsesLeft, best_id: LongInt;
  sum, xy, yy, Rxy, Ryy, best_num, best_den, rcp, tmp: Single;
begin
  SetLength(y, N);
  SetLength(signx, N);
  sum := 0;
  for j := 0 to N - 1 do
  begin
    if X[base + j] < 0 then signx[j] := 1 else signx[j] := 0;
    X[base + j] := Abs(X[base + j]);
    iy[j] := 0;
    y[j] := 0;
  end;
  xy := 0;
  yy := 0;
  pulsesLeft := K;
  if K > (N shr 1) then
  begin
    for j := 0 to N - 1 do
      sum := sum + X[base + j];
    if not ((sum > EPSILON_F) and (sum < 64.0)) then
    begin
      X[base] := 1.0;
      for j := 1 to N - 1 do X[base + j] := 0;
      sum := 1.0;
    end;
    rcp := (K + 0.8) * (1.0 / sum);
    for j := 0 to N - 1 do
    begin
      iy[j] := Floor(rcp * X[base + j]);
      y[j] := iy[j];
      yy := yy + y[j] * y[j];
      xy := xy + X[base + j] * y[j];
      y[j] := y[j] * 2.0;
      Dec(pulsesLeft, iy[j]);
    end;
  end;
  if pulsesLeft > N + 3 then
  begin
    tmp := pulsesLeft;
    yy := yy + tmp * tmp;
    yy := yy + tmp * y[0];
    Inc(iy[0], pulsesLeft);
    pulsesLeft := 0;
  end;
  for i := 0 to pulsesLeft - 1 do
  begin
    best_id := 0;
    yy := yy + 1.0;
    Rxy := xy + X[base];
    Ryy := yy + y[0];
    Rxy := Rxy * Rxy;
    best_den := Ryy;
    best_num := Rxy;
    for j := 1 to N - 1 do
    begin
      Rxy := xy + X[base + j];
      Ryy := yy + y[j];
      Rxy := Rxy * Rxy;
      if best_den * Rxy > Ryy * best_num then
      begin
        best_den := Ryy;
        best_num := Rxy;
        best_id := j;
      end;
    end;
    xy := xy + X[base + best_id];
    yy := yy + y[best_id];
    y[best_id] := y[best_id] + 2.0;
    Inc(iy[best_id]);
  end;
  for j := 0 to N - 1 do
    if signx[j] <> 0 then iy[j] := -iy[j];
  Result := yy;
end;

function alg_unquant(var X: TSingleArray; base, N, K, spread, B: LongInt;
  var dec: TECDec; gain: Single): LongWord;
var
  iy: TIntArray;
  Ryy: Single;
begin
  SetLength(iy, N);
  Ryy := decode_pulses(iy, N, K, dec);
  normalise_residual(iy, X, base, N, Ryy, gain);
  exp_rotation(X, base, N, -1, B, K, spread);
  Result := extract_collapse_mask(iy, N, B);
end;

function alg_quant(var X: TSingleArray; base, N, K, spread, B: LongInt;
  var enc: TECEnc; gain: Single): LongWord;
var
  iy: TIntArray;
  yy: Single;
begin
  SetLength(iy, N + 3);
  exp_rotation(X, base, N, 1, B, K, spread);
  yy := op_pvq_search(X, base, iy, K, N);
  encode_pulses(iy, N, K, enc);
  normalise_residual(iy, X, base, N, yy, gain);
  exp_rotation(X, base, N, -1, B, K, spread);
  Result := extract_collapse_mask(iy, N, B);
end;

procedure renormalise_vector(var X: TSingleArray; base, N: LongInt; gain: Single);
var
  i: LongInt;
  E, g: Single;
begin
  E := EPSILON_F;
  for i := 0 to N - 1 do
    E := E + X[base + i] * X[base + i];
  g := celt_rsqrt(E) * gain;
  for i := 0 to N - 1 do
    X[base + i] := g * X[base + i];
end;

function stereo_itheta(const X: TSingleArray; baseX: LongInt;
  const Y: TSingleArray; baseY: LongInt; stereo, N: LongInt): Integer;
var
  i: LongInt;
  m, s: Single;
  Emid, Eside: Single;
begin
  Emid := EPSILON_F;
  Eside := EPSILON_F;
  if stereo <> 0 then
  begin
    for i := 0 to N - 1 do
    begin
      m := 0.5 * (X[baseX + i] + Y[baseY + i]);
      s := 0.5 * (X[baseX + i] - Y[baseY + i]);
      Emid := Emid + m * m;
      Eside := Eside + s * s;
    end;
  end
  else
  begin
    for i := 0 to N - 1 do
    begin
      Emid := Emid + X[baseX + i] * X[baseX + i];
      Eside := Eside + Y[baseY + i] * Y[baseY + i];
    end;
  end;
  // libopus uses fast_atan2f here; standard atan2 yields the same angle
  // and only affects encoder-side theta selection, which is transmitted.
  Result := Floor(0.5 + 16384.0 * 0.63662 * ArcTan2(celt_sqrt(Eside), celt_sqrt(Emid)));
end;

end.
