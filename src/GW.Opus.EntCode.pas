unit GW.Opus.EntCode;

// Range encoder and decoder (port of libopus celt/entdec.c, entenc.c,
// entcode.c and mfrngcod.h). All operations are 32-bit modular arithmetic
// exactly as in the C reference implementation.

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

interface

uses
  Z.Core, GW.Opus.Types;

function ec_tell(_this: TECDec): LongInt; overload;
function ec_tell(_this: TECEnc): LongInt; overload;
function ec_tell_frac(var _this: TECDec): LongWord;
function ec_tell_frac_enc(var _this: TECEnc): LongWord;

procedure ec_dec_init(var _this: TECDec; _buf: PByte; _storage: LongWord);
function ec_decode(var _this: TECDec; _ft: LongWord): LongWord;
function ec_decode_bin(var _this: TECDec; _bits: LongWord): LongWord;
procedure ec_dec_update(var _this: TECDec; _fl, _fh, _ft: LongWord);
function ec_dec_bit_logp(var _this: TECDec; _logp: LongWord): LongInt;
function ec_dec_icdf(var _this: TECDec; _icdf: PByte; _ftb: LongWord): LongInt;
function ec_dec_uint(var _this: TECDec; _ft: LongWord): LongWord;
function ec_dec_bits(var _this: TECDec; _bits: LongWord): LongWord;

procedure ec_enc_init(var _this: TECEnc; _buf: PByte; _size: LongWord);
procedure ec_encode(var _this: TECEnc; _fl, _fh, _ft: LongWord);
procedure ec_encode_bin(var _this: TECEnc; _fl, _fh, _bits: LongWord);
procedure ec_enc_bit_logp(var _this: TECEnc; _val: LongInt; _logp: LongWord);
procedure ec_enc_icdf(var _this: TECEnc; _s: LongInt; _icdf: PByte; _ftb: LongWord);
procedure ec_enc_uint(var _this: TECEnc; _fl, _ft: LongWord);
procedure ec_enc_bits(var _this: TECEnc; _fl: LongWord; _bits: LongWord);
procedure ec_enc_patch_initial_bits(var _this: TECEnc; _val, _nbits: LongWord);
procedure ec_enc_shrink(var _this: TECEnc; _size: LongWord);
procedure ec_enc_done(var _this: TECEnc);

implementation

const
  CORRECTION_TBL: array[0..7] of LongWord =
    (35733, 38967, 42495, 46340, 50535, 55109, 60097, 65535);

function ec_tell(_this: TECDec): LongInt;
begin
  Result := _this.nbits_total - OPUS_ILOG(_this.rng);
end;

function ec_tell(_this: TECEnc): LongInt;
begin
  Result := _this.nbits_total - OPUS_ILOG(_this.rng);
end;

function ec_tell_frac(var _this: TECDec): LongWord;
var
  nbits, r: LongWord;
  l, b: LongInt;
begin
  nbits := LongWord(_this.nbits_total) shl BITRES;
  l := OPUS_ILOG(_this.rng);
  r := _this.rng shr (l - 16);
  b := LongInt(r shr 12) - 8;
  if r > CORRECTION_TBL[b] then Inc(b);
  l := (l shl 3) + b;
  Result := nbits - LongWord(l);
end;

function ec_tell_frac_enc(var _this: TECEnc): LongWord;
var
  nbits, r: LongWord;
  l, b: LongInt;
begin
  nbits := LongWord(_this.nbits_total) shl BITRES;
  l := OPUS_ILOG(_this.rng);
  r := _this.rng shr (l - 16);
  b := LongInt(r shr 12) - 8;
  if r > CORRECTION_TBL[b] then Inc(b);
  l := (l shl 3) + b;
  Result := nbits - LongWord(l);
end;

// ---------------- Decoder ----------------

function ec_read_byte(var _this: TECDec): LongInt; inline;
begin
  if _this.offs < _this.storage then
  begin
    Result := _this.buf[_this.offs];
    Inc(_this.offs);
  end
  else
    Result := 0;
end;

function ec_read_byte_from_end(var _this: TECDec): LongInt; inline;
begin
  if _this.end_offs < _this.storage then
  begin
    Inc(_this.end_offs);
    Result := _this.buf[_this.storage - _this.end_offs];
  end
  else
    Result := 0;
end;

procedure ec_dec_normalize(var _this: TECDec);
var
  sym: LongWord;
begin
  while _this.rng <= EC_CODE_BOT do
  begin
    Inc(_this.nbits_total, EC_SYM_BITS);
    _this.rng := LongWord(_this.rng shl EC_SYM_BITS);
    sym := LongWord(_this.rem);
    _this.rem := ec_read_byte(_this);
    sym := ((sym shl EC_SYM_BITS) or LongWord(_this.rem)) shr (EC_SYM_BITS - EC_CODE_EXTRA);
    _this.val := ((_this.val shl EC_SYM_BITS) + (EC_SYM_MAX and (not sym))) and (EC_CODE_TOP - 1);
  end;
end;

procedure ec_dec_init(var _this: TECDec; _buf: PByte; _storage: LongWord);
begin
  _this.buf := _buf;
  _this.storage := _storage;
  _this.end_offs := 0;
  _this.end_window := 0;
  _this.nend_bits := 0;
  _this.nbits_total := EC_CODE_BITS + 1 -
    ((EC_CODE_BITS - EC_CODE_EXTRA) div EC_SYM_BITS) * EC_SYM_BITS;
  _this.offs := 0;
  _this.rng := LongWord(1) shl EC_CODE_EXTRA;
  _this.rem := ec_read_byte(_this);
  _this.val := _this.rng - 1 - (LongWord(_this.rem) shr (EC_SYM_BITS - EC_CODE_EXTRA));
  _this.error := 0;
  ec_dec_normalize(_this);
end;

function ec_decode(var _this: TECDec; _ft: LongWord): LongWord;
var
  s: LongWord;
begin
  _this.ext := celt_udiv(_this.rng, _ft);
  s := _this.val div _this.ext;
  Inc(s);
  if s > _ft then s := _ft;
  Result := _ft - s;
end;

function ec_decode_bin(var _this: TECDec; _bits: LongWord): LongWord;
var
  s: LongWord;
begin
  _this.ext := _this.rng shr _bits;
  s := _this.val div _this.ext;
  if s > ((LongWord(1) shl _bits) - 1) then
    s := (LongWord(1) shl _bits) - 1;
  // The decoder counts down from the top of the range, exactly as ec_decode.
  Result := ((LongWord(1) shl _bits) - 1) - s;
end;

procedure ec_dec_update(var _this: TECDec; _fl, _fh, _ft: LongWord);
var
  s: LongWord;
begin
  s := IMUL32(_this.ext, _ft - _fh);
  Dec(_this.val, s);
  if _fl > 0 then
    _this.rng := IMUL32(_this.ext, _fh - _fl)
  else
    _this.rng := _this.rng - s;
  ec_dec_normalize(_this);
end;

function ec_dec_bit_logp(var _this: TECDec; _logp: LongWord): LongInt;
var
  r, d, s: LongWord;
  ret: Boolean;
begin
  r := _this.rng;
  d := _this.val;
  s := r shr _logp;
  ret := d < s;
  if not ret then _this.val := d - s;
  if ret then _this.rng := s else _this.rng := r - s;
  ec_dec_normalize(_this);
  if ret then Result := 1 else Result := 0;
end;

function ec_dec_icdf(var _this: TECDec; _icdf: PByte; _ftb: LongWord): LongInt;
var
  r, d, s, t: LongWord;
  ret: LongInt;
begin
  s := _this.rng;
  d := _this.val;
  r := s shr _ftb;
  ret := -1;
  repeat
    t := s;
    Inc(ret);
    s := IMUL32(r, _icdf[ret]);
  until d >= s;
  _this.val := d - s;
  _this.rng := t - s;
  ec_dec_normalize(_this);
  Result := ret;
end;

function ec_dec_uint(var _this: TECDec; _ft: LongWord): LongWord;
var
  ft, s, t: LongWord;
  ftb: LongInt;
begin
  Dec(_ft);
  ftb := OPUS_ILOG(_ft);
  if ftb > EC_UINT_BITS then
  begin
    Dec(ftb, EC_UINT_BITS);
    ft := (_ft shr ftb) + 1;
    s := ec_decode(_this, ft);
    ec_dec_update(_this, s, s + 1, ft);
    t := (s shl ftb) or ec_dec_bits(_this, LongWord(ftb));
    if t <= _ft then
      Result := t
    else
    begin
      _this.error := 1;
      Result := _ft;
    end;
  end
  else
  begin
    Inc(_ft);
    s := ec_decode(_this, _ft);
    ec_dec_update(_this, s, s + 1, _ft);
    Result := s;
  end;
end;

function ec_dec_bits(var _this: TECDec; _bits: LongWord): LongWord;
var
  window: LongWord;
  available: LongInt;
  ret: LongWord;
begin
  window := _this.end_window;
  available := _this.nend_bits;
  if LongWord(available) < _bits then
  begin
    repeat
      window := window or (LongWord(ec_read_byte_from_end(_this)) shl available);
      Inc(available, EC_SYM_BITS);
    until available > EC_WINDOW_SIZE - EC_SYM_BITS;
  end;
  ret := window and ((LongWord(1) shl _bits) - 1);
  window := window shr _bits;
  Dec(available, LongInt(_bits));
  _this.end_window := window;
  _this.nend_bits := available;
  Inc(_this.nbits_total, LongInt(_bits));
  Result := ret;
end;

// ---------------- Encoder ----------------

function ec_write_byte(var _this: TECEnc; _value: LongWord): LongInt;
begin
  if _this.offs + _this.end_offs >= _this.storage then
  begin
    Result := -1;
    Exit;
  end;
  _this.buf[_this.offs] := Byte(_value);
  Inc(_this.offs);
  Result := 0;
end;

function ec_write_byte_at_end(var _this: TECEnc; _value: LongWord): LongInt;
begin
  if _this.offs + _this.end_offs >= _this.storage then
  begin
    Result := -1;
    Exit;
  end;
  Inc(_this.end_offs);
  _this.buf[_this.storage - _this.end_offs] := Byte(_value);
  Result := 0;
end;

procedure ec_enc_carry_out(var _this: TECEnc; _c: LongInt);
var
  carry: LongInt;
  sym: LongWord;
begin
  if _c <> EC_SYM_MAX then
  begin
    carry := _c shr EC_SYM_BITS;
    if _this.rem >= 0 then
      _this.error := _this.error or ec_write_byte(_this, LongWord(_this.rem + carry));
    if _this.ext > 0 then
    begin
      sym := LongWord(EC_SYM_MAX + carry) and EC_SYM_MAX;
      repeat
        _this.error := _this.error or ec_write_byte(_this, sym);
        Dec(_this.ext);
      until _this.ext = 0;
    end;
    _this.rem := _c and EC_SYM_MAX;
  end
  else
    Inc(_this.ext);
end;

procedure ec_enc_normalize(var _this: TECEnc);
begin
  while _this.rng <= EC_CODE_BOT do
  begin
    ec_enc_carry_out(_this, LongInt(_this.val shr EC_CODE_SHIFT));
    _this.val := (_this.val shl EC_SYM_BITS) and (EC_CODE_TOP - 1);
    _this.rng := LongWord(_this.rng shl EC_SYM_BITS);
    Inc(_this.nbits_total, EC_SYM_BITS);
  end;
end;

procedure ec_enc_init(var _this: TECEnc; _buf: PByte; _size: LongWord);
begin
  _this.buf := _buf;
  _this.end_offs := 0;
  _this.end_window := 0;
  _this.nend_bits := 0;
  _this.nbits_total := EC_CODE_BITS + 1;
  _this.offs := 0;
  _this.rng := EC_CODE_TOP;
  _this.rem := -1;
  _this.val := 0;
  _this.ext := 0;
  _this.storage := _size;
  _this.error := 0;
end;

procedure ec_encode(var _this: TECEnc; _fl, _fh, _ft: LongWord);
var
  r: LongWord;
begin
  r := celt_udiv(_this.rng, _ft);
  if _fl > 0 then
  begin
    Inc(_this.val, _this.rng - IMUL32(r, _ft - _fl));
    _this.rng := IMUL32(r, _fh - _fl);
  end
  else
    Dec(_this.rng, IMUL32(r, _ft - _fh));
  ec_enc_normalize(_this);
end;

procedure ec_encode_bin(var _this: TECEnc; _fl, _fh, _bits: LongWord);
var
  r: LongWord;
begin
  r := _this.rng shr _bits;
  if _fl > 0 then
  begin
    Inc(_this.val, _this.rng - IMUL32(r, (LongWord(1) shl _bits) - _fl));
    _this.rng := IMUL32(r, _fh - _fl);
  end
  else
    Dec(_this.rng, IMUL32(r, (LongWord(1) shl _bits) - _fh));
  ec_enc_normalize(_this);
end;

procedure ec_enc_bit_logp(var _this: TECEnc; _val: LongInt; _logp: LongWord);
var
  r, s, l: LongWord;
begin
  r := _this.rng;
  l := _this.val;
  s := r shr _logp;
  Dec(r, s);
  if _val <> 0 then _this.val := l + r;
  if _val <> 0 then _this.rng := s else _this.rng := r;
  ec_enc_normalize(_this);
end;

procedure ec_enc_icdf(var _this: TECEnc; _s: LongInt; _icdf: PByte; _ftb: LongWord);
var
  r: LongWord;
begin
  r := _this.rng shr _ftb;
  if _s > 0 then
  begin
    Inc(_this.val, _this.rng - IMUL32(r, _icdf[_s - 1]));
    _this.rng := IMUL32(r, LongWord(_icdf[_s - 1]) - LongWord(_icdf[_s]));
  end
  else
    Dec(_this.rng, IMUL32(r, _icdf[0]));
  ec_enc_normalize(_this);
end;

procedure ec_enc_uint(var _this: TECEnc; _fl, _ft: LongWord);
var
  ft, fl: LongWord;
  ftb: LongInt;
  tmp: LongWord;
begin
  Dec(_ft);
  ftb := OPUS_ILOG(_ft);
  if ftb > EC_UINT_BITS then
  begin
    Dec(ftb, EC_UINT_BITS);
    ft := (_ft shr ftb) + 1;
    fl := _fl shr ftb;
    ec_encode(_this, fl, fl + 1, ft);
    tmp := LongWord(1) shl ftb;
    ec_enc_bits(_this, _fl and (tmp - 1), LongWord(ftb));
  end
  else
    ec_encode(_this, _fl, _fl + 1, _ft + 1);
end;

procedure ec_enc_bits(var _this: TECEnc; _fl: LongWord; _bits: LongWord);
var
  window: LongWord;
  used: LongInt;
begin
  window := _this.end_window;
  used := _this.nend_bits;
  if LongWord(used) + _bits > EC_WINDOW_SIZE then
  begin
    repeat
      _this.error := _this.error or ec_write_byte_at_end(_this, window and EC_SYM_MAX);
      window := window shr EC_SYM_BITS;
      Dec(used, EC_SYM_BITS);
    until used < EC_SYM_BITS;
  end;
  window := window or (_fl shl used);
  Inc(used, LongInt(_bits));
  _this.end_window := window;
  _this.nend_bits := used;
  Inc(_this.nbits_total, LongInt(_bits));
end;

procedure ec_enc_patch_initial_bits(var _this: TECEnc; _val, _nbits: LongWord);
var
  shift: LongInt;
  mask, tmp: LongWord;
begin
  shift := EC_SYM_BITS - LongInt(_nbits);
  mask := ((LongWord(1) shl _nbits) - 1) shl shift;
  if _this.offs > 0 then
    _this.buf[0] := Byte((_this.buf[0] and (not mask)) or (_val shl shift))
  else if _this.rem >= 0 then
    _this.rem := LongInt((LongWord(_this.rem) and (not mask)) or (_val shl shift))
  else if _this.rng <= (EC_CODE_TOP shr _nbits) then
  begin
    tmp := not (mask shl EC_CODE_SHIFT);
    _this.val := (_this.val and tmp) or (_val shl (EC_CODE_SHIFT + shift));
  end
  else
    _this.error := -1;
end;

procedure ec_enc_shrink(var _this: TECEnc; _size: LongWord);
var
  i: LongWord;
begin
  for i := 0 to _this.end_offs - 1 do
    _this.buf[_size - _this.end_offs + i] := _this.buf[_this.storage - _this.end_offs + i];
  _this.storage := _size;
end;

procedure ec_enc_done(var _this: TECEnc);
var
  window: LongWord;
  used, l: LongInt;
  msk, endv: LongWord;
begin
  l := EC_CODE_BITS - OPUS_ILOG(_this.rng);
  msk := (EC_CODE_TOP - 1) shr l;
  endv := (_this.val + msk) and (not msk);
  if (endv or msk) >= _this.val + _this.rng then
  begin
    Inc(l);
    msk := msk shr 1;
    endv := (_this.val + msk) and (not msk);
  end;
  while l > 0 do
  begin
    ec_enc_carry_out(_this, LongInt(endv shr EC_CODE_SHIFT));
    endv := (endv shl EC_SYM_BITS) and (EC_CODE_TOP - 1);
    Dec(l, EC_SYM_BITS);
  end;
  if (_this.rem >= 0) or (_this.ext > 0) then
    ec_enc_carry_out(_this, 0);
  window := _this.end_window;
  used := _this.nend_bits;
  while used >= EC_SYM_BITS do
  begin
    _this.error := _this.error or ec_write_byte_at_end(_this, window and EC_SYM_MAX);
    window := window shr EC_SYM_BITS;
    Dec(used, EC_SYM_BITS);
  end;
  if _this.error = 0 then
  begin
    if _this.offs + _this.end_offs <= _this.storage then
    begin
      if _this.offs < _this.storage - _this.end_offs then
        FillChar(_this.buf[_this.offs], _this.storage - _this.offs - _this.end_offs, 0);
    end;
    if used > 0 then
    begin
      if _this.end_offs >= _this.storage then
        _this.error := -1
      else
      begin
        l := -l;
        if (_this.offs + _this.end_offs >= _this.storage) and (l < used) then
        begin
          window := window and ((LongWord(1) shl l) - 1);
          _this.error := -1;
        end;
        _this.buf[_this.storage - _this.end_offs - 1] :=
          _this.buf[_this.storage - _this.end_offs - 1] or Byte(window);
      end;
    end;
  end;
end;

end.
