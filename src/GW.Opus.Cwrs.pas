unit GW.Opus.Cwrs;

// PVQ combinatorial index (CWRS) encoding/decoding.
// Port of libopus celt/cwrs.c (table based, non SMALL_FOOTPRINT build).

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Opus.Types, GW.Opus.Tables, GW.Opus.EntCode;

function PVQ_U(n, k: LongInt): LongWord; inline;
function PVQ_V(n, k: LongInt): LongWord; inline;
function log2_frac(val: LongWord; frac: LongInt): LongInt;
procedure get_required_bits(bits: TIntArray; n, maxk, frac: LongInt);
procedure encode_pulses(const _y: TIntArray; n, k: LongInt; var enc: TECEnc);
function decode_pulses(var _y: TIntArray; n, k: LongInt; var dec: TECDec): Single;

implementation

function PVQ_U(n, k: LongInt): LongWord; inline;
var
  a, b: LongInt;
begin
  if n < k then
  begin
    a := n; b := k;
  end
  else
  begin
    a := k; b := n;
  end;
  Result := OPUS_CELT_PVQ_U_DATA[OPUS_CELT_PVQ_U_ROW[a] + b];
end;

function PVQ_V(n, k: LongInt): LongWord; inline;
begin
  Result := PVQ_U(n, k) + PVQ_U(n, k + 1);
end;

function log2_frac(val: LongWord; frac: LongInt): LongInt;
var
  l, f: LongInt;
  b: LongInt;
begin
  l := OPUS_ILOG(val);
  if (val and (val - 1)) <> 0 then
  begin
    if l > 16 then
      val := ((val - 1) shr (l - 16)) + 1
    else
      val := val shl (16 - l);
    l := (l - 1) shl frac;
    f := frac;
    repeat
      b := LongInt(val shr 16);
      Inc(l, b shl f);
      val := (val + LongWord(b)) shr b;
      val := (LongWord(UInt64(val) * UInt64(val)) + $7FFF) shr 15;
      Dec(f);
    until f < 0;
    if val > $8000 then Inc(l);
    Result := l;
  end
  else
    Result := (l - 1) shl frac;
end;

procedure get_required_bits(bits: TIntArray; n, maxk, frac: LongInt);
var
  k: LongInt;
begin
  if maxk > 0 then
  begin
    bits[0] := 0;
    for k := 1 to maxk do
      bits[k] := log2_frac(PVQ_V(n, k), frac);
  end;
end;

function icwrs(_n: LongInt; const _y: TIntArray): LongWord;
var
  i: LongWord;
  j, k: LongInt;
begin
  j := _n - 1;
  if _y[j] < 0 then i := 1 else i := 0;
  k := Abs(_y[j]);
  repeat
    Dec(j);
    Inc(i, PVQ_U(_n - j, k));
    Inc(k, Abs(_y[j]));
    if _y[j] < 0 then Inc(i, PVQ_U(_n - j, k + 1));
  until j = 0;
  Result := i;
end;

procedure encode_pulses(const _y: TIntArray; n, k: LongInt; var enc: TECEnc);
begin
  ec_enc_uint(enc, icwrs(n, _y), PVQ_V(n, k));
end;

function cwrsi(_n, _k: LongInt; _i: LongWord; var _y: TIntArray): Single;
var
  p, q: LongWord;
  s, k0, val, ypos: LongInt;
  yy: Single;
begin
  yy := 0;
  ypos := 0;
  while _n > 2 do
  begin
    if _k >= _n then
    begin
      // Lots of pulses case
      p := PVQ_U(_n, _k + 1);
      if _i >= p then begin s := -1; Dec(_i, p); end else s := 0;
      k0 := _k;
      q := PVQ_U(_n, _n);
      if q > _i then
      begin
        _k := _n;
        repeat
          Dec(_k);
          p := PVQ_U(_k, _n);
        until p <= _i;
      end
      else
      begin
        p := PVQ_U(_n, _k);
        while p > _i do
        begin
          Dec(_k);
          p := PVQ_U(_n, _k);
        end;
      end;
      Dec(_i, p);
      val := ((k0 - _k + s) xor s);
      _y[ypos] := val;
      Inc(ypos);
      yy := yy + val * val;
    end
    else
    begin
      // Lots of dimensions case
      p := PVQ_U(_k, _n);
      q := PVQ_U(_k + 1, _n);
      if (p <= _i) and (_i < q) then
      begin
        Dec(_i, p);
        _y[ypos] := 0;
        Inc(ypos);
      end
      else
      begin
        if _i >= q then begin s := -1; Dec(_i, q); end else s := 0;
        k0 := _k;
        repeat
          Dec(_k);
          p := PVQ_U(_k, _n);
        until p <= _i;
        Dec(_i, p);
        val := ((k0 - _k + s) xor s);
        _y[ypos] := val;
        Inc(ypos);
        yy := yy + val * val;
      end;
    end;
    Dec(_n);
  end;
  // _n == 2
  p := LongWord(2 * _k + 1);
  if _i >= p then begin s := -1; Dec(_i, p); end else s := 0;
  k0 := _k;
  _k := LongInt((_i + 1) shr 1);
  if _k <> 0 then Dec(_i, LongWord(2 * _k - 1));
  val := ((k0 - _k + s) xor s);
  _y[ypos] := val;
  Inc(ypos);
  yy := yy + val * val;
  // _n == 1
  if _i <> 0 then s := -1 else s := 0;
  val := ((_k + s) xor s);
  _y[ypos] := val;
  yy := yy + val * val;
  Result := yy;
end;

function decode_pulses(var _y: TIntArray; n, k: LongInt; var dec: TECDec): Single;
begin
  Result := cwrsi(n, k, ec_dec_uint(dec, PVQ_V(n, k)), _y);
end;

end.
