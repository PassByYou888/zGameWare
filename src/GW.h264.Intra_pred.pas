{ Intra prediction and mode search for luma and chroma.
  Implements all I4x4 modes, I16x16 DC/plane and chroma prediction, plus SAD/
  SATD based mode selection. Boundary flags control edge replication; the 4x4
  cache is indexed by block position and reused across candidate modes. }
unit GW.h264.Intra_pred;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$I GW.h264.Platform.inc}

interface

uses
  GW.h264.Types, GW.h264.Common, GW.h264.Util, GW.h264.Pixel_LIB, Z.Core;

type
  TIntraPredictor = class(TCore_Object_Intermediate)
  private
    mbcmp_16x16, mbcmp_8x8, mbcmp_4x4: mbcmp_func_t;
    pred4_cache: array [0 .. 8] of uint8_p; // cache for 4x4 predicted pixels
  public

    pixels, prediction: uint8_p;
    frame_stride: int32_t;

    pixels_c, prediction_c: array [0 .. 1] of uint8_p;
    stride_c: int32_t;
    pixel_cache: uint8_p;
    mb_width: int32_t;

    constructor Create;
    destructor Destroy; override;
    procedure UseSATDCompare;
    procedure Predict_4x4(Mode: int32_t; ref: uint8_p; mbx, mby, n: int32_t; const top_avail, left_avail: Boolean);
    { Same as Predict_4x4 but writes the prediction to Dst (stride 16) instead
      of prediction + block_offset4[n]. Used by the encoder's slice-boundary
      analysis where neighbour pixels outside the slice must read as 128. }
    procedure Predict_4x4_To(const Mode: int32_t; const ref: uint8_p; Dst: uint8_p;
      const mbx, mby, n: int32_t; const top_avail, left_avail: Boolean);
    procedure Predict_8x8_cr(Mode: int32_t; refU, refV: uint8_p; mbx, mby: int32_t; const top_avail, left_avail: Boolean);
    procedure Predict_16x16(Mode: int32_t; mbx, mby: int32_t; const top_avail, left_avail: Boolean);

    // Get best mode for i4x4 prediction. Also stores the predicted pixels.
    { top_avail = False means the MB row above belongs to another slice and
      must be treated as unavailable (decoder-identical prediction). }
    function Analyse_4x4(const ref: uint8_p; const mbx, mby, n: int32_t;
      const top_avail, left_avail: Boolean): int32_t;

    procedure Analyse_8x8_cr(refU, refV: uint8_p; mbx, mby: int32_t; out Mode: int32_t;
      const top_avail, left_avail: Boolean);
    procedure Analyse_16x16(mbx, mby: int32_t; out Mode: int32_t; out score: int32_t;
      const top_avail, left_avail: Boolean);
  end;

  TPredict4x4Func = procedure(Src, Dst: uint8_p; stride: int32_t);
  TPredict16x16Func = procedure(Src, Dst: uint8_p);

var
  predict_top16, predict_left16, predict_plane16: TPredict16x16Func;

procedure intra_pred_init;

implementation

uses Z.Status;

{$IF Defined(H264_X64_SIMD)}
{ Kernels resolved from the single h264_simd_x64.obj linked by Z.h264.Util. }
{$IFNDEF FPC}
{$L h264_simd_x64.obj}
{$ENDIF}
procedure h264_intra_top4_x64(Src, Dst: uint8_p; stride: int32_t); external name 'h264_intra_top4_x64';
procedure h264_intra_left4_x64(Src, Dst: uint8_p; stride: int32_t); external name 'h264_intra_left4_x64';
procedure h264_intra_dc4_x64(Src, Dst: uint8_p; stride, flags: int32_t); external name 'h264_intra_dc4_x64';
procedure h264_intra_ddl4_ssse3(Src, Dst: uint8_p; stride: int32_t); external name 'h264_intra_ddl4_ssse3';
procedure h264_intra_top8_x64(Src, Dst: uint8_p; stride: int32_t); external name 'h264_intra_top8_x64';
procedure h264_intra_left8_x64(Src, Dst: uint8_p; stride: int32_t); external name 'h264_intra_left8_x64';
{$IFEND}

const
  I4x4CACHE_STRIDE = 16;

procedure predict_top4(Src, Dst: uint8_p; sstride: int32_t);
var
  p: int32_t;
  i: int32_t;
begin
  dec(Src, sstride);
  p := int32_p(Src)^;
  for i := 0 to 3 do
    begin
      int32_p(Dst)^ := p;
      inc(Dst, I4x4CACHE_STRIDE);
    end;
end;

procedure predict_left4(Src, Dst: uint8_p; sstride: int32_t);
var
  i, p: int32_t;
begin
  dec(Src);
  for i := 0 to 3 do
    begin
      p := (Src^ shl 8) or Src^;
      int32_p(Dst)^ := (p shl 16) or p;
      inc(Src, sstride);
      inc(Dst, I4x4CACHE_STRIDE);
    end;
end;

procedure predict_dc4_flags(Src, Dst: uint8_p; sstride: int32_t; n: uint16_t; const has_top, has_left: Boolean);
var
  DC, i, Shift: int32_t;
begin
  DC := 0;
  Shift := 0;
  if has_top then
    begin
      for i := 0 to 3 do
          inc(DC, Src[i - sstride]);
      Shift := 2;
    end;
  if has_left then
    begin
      for i := 0 to 3 do
          inc(DC, Src[-1 + i * sstride]);
      inc(Shift, 2);
    end;

  if Shift = 4 then
      DC := (DC + 4) shr 3
  else if Shift = 2 then
      DC := (DC + 2) shr 2
  else
      DC := 128;
  DC := DC or (DC shl 8) or (DC shl 16) or (DC shl 24);

  for i := 0 to 3 do
    begin
      int32_p(Dst)^ := DC;
      inc(Dst, I4x4CACHE_STRIDE);
    end;
end;

procedure predict_dc4(Src, Dst: uint8_p; sstride: int32_t; mbx, mby, n: uint16_t);
begin
  predict_dc4_flags(Src, Dst, sstride, n,
    (mby > 0) or not(n in [0, 1, 4, 5]),
    (mbx > 0) or not(n in [0, 2, 8, 10]));
end;

{
  8.3.1.2.4  Specification of Intra_4x4_Diagonal_Down_Left prediction mode
  If x is equal to 3 and y is equal to 3,
  pred4x4L[x, y] = ( p[6, -1] + 3 * p[7, -1] + 2 ) >> 2
  Otherwise (x is not equal to 3 or y is not equal to 3),
  pred4x4L[x, y] = ( p[x + y, -1] + 2 * p[x + y + 1, -1] + p[x + y + 2, -1] + 2 ) >> 2
}
procedure predict_ddl4(Src, Dst: uint8_p; sstride: int32_t);
var
  x, y: int32_t;
begin
  Src := Src - sstride;
  for y := 0 to 3 do
    for x := 0 to 3 do
        Dst[y * I4x4CACHE_STRIDE + x] := (Src[x + y]
          + Src[x + y + 1] * 2
          + Src[x + y + 2] + 2) shr 2;
  Dst[3 * I4x4CACHE_STRIDE + 3] := (Src[6] + 3 * Src[7] + 2) shr 2
end;

{
  8.3.1.2.5  Specification of Intra_4x4_Diagonal_Down_Right prediction mode
  If x is greater than y,
  pred4x4L[x, y] = ( p[x - y - 2, -1]   + 2 * p[x - y - 1, -1]  + p[x - y, -1] + 2 ) >> 2
  Otherwise if x is less than y,
  pred4x4L[x, y] = ( p[-1, y - x - 2]   + 2 * p[-1, y - x - 1]  + p[-1, y - x] + 2 ) >> 2
  Otherwise (x is equal to y),
  pred4x4L[x, y] = ( p[0, -1] + 2 * p[-1, -1] + p[-1, 0] + 2 ) >> 2
}
procedure predict_ddr4(Src, Dst: uint8_p; sstride: int32_t);
var
  x, y: int32_t;
begin
  for y := 0 to 3 do
    for x := 0 to 3 do
      if x > y then
          Dst[y * I4x4CACHE_STRIDE + x] := (Src[x - y - 2 - sstride]
            + Src[x - y - 1 - sstride] * 2
            + Src[x - y - sstride] + 2) shr 2
      else if x < y then
          Dst[y * I4x4CACHE_STRIDE + x] := (Src[-1 + (y - x - 2) * sstride]
            + Src[-1 + (y - x - 1) * sstride] * 2
            + Src[-1 + (y - x) * sstride] + 2) shr 2
      else { x = y }
          Dst[y * I4x4CACHE_STRIDE + x] := (Src[-sstride]
            + Src[-1 - sstride] * 2
            + Src[-1] + 2) shr 2
end;

(* vertical right *)
procedure predict_vr4(Src, Dst: uint8_p; stride: int32_t);
var
  Z, x, y, i: int32_t;
begin
  for x := 0 to 3 do
    for y := 0 to 3 do
      begin
        Z := 2 * x - y;
        if Z >= 0 then
          begin
            i := x - (y div 2) - stride;
            if (Z and 1) = 0 then
                Dst[x + y * I4x4CACHE_STRIDE] := (Src[i - 1]
                  + Src[i] + 1) div 2
            else
                Dst[x + y * I4x4CACHE_STRIDE] := (Src[i - 2]
                  + Src[i - 1] * 2
                  + Src[i] + 2) div 4
          end
        else if Z = -1 then
            Dst[x + y * I4x4CACHE_STRIDE] := (Src[-1] + Src[-1 - stride] * 2 + Src[-stride] + 2) div 4
        else
            Dst[x + y * I4x4CACHE_STRIDE] := (Src[-1 + (y - x - 1) * stride]
              + Src[-1 + (y - x - 2) * stride] * 2
              + Src[-1 + (y - x - 3) * stride] + 2) div 4;
      end;
end;

procedure predict_vl4(Src, Dst: uint8_p; stride: int32_t);
var
  x, y: int32_t;
begin
  for x := 0 to 3 do
    for y := 0 to 3 do
      if (y and 1) = 1 then
          Dst[x + y * I4x4CACHE_STRIDE] := (Src[x + (y div 2) - stride] + Src[x + (y div 2) + 1 - stride] * 2 + Src[x + (y div 2) + 2 - stride] + 2) div 4
      else
          Dst[x + y * I4x4CACHE_STRIDE] := (Src[x + (y div 2) - stride] + Src[x + (y div 2) + 1 - stride] + 1) div 2;
end;

procedure predict_hd4(Src, Dst: uint8_p; stride: int32_t);
var
  Z, x, y, i: int32_t;
begin
  for x := 0 to 3 do
    for y := 0 to 3 do
      begin
        Z := 2 * y - x;
        if Z >= 0 then
          begin
            i := y - (x div 2);
            if (Z and 1) = 0 then
                Dst[x + y * I4x4CACHE_STRIDE] := (Src[-1 + (i - 1) * stride] + Src[-1 + i * stride] + 1) div 2
            else
                Dst[x + y * I4x4CACHE_STRIDE] := (Src[-1 + (i - 2) * stride] + Src[-1 + (i - 1) * stride] * 2 + Src[-1 + i * stride] + 2) div 4
          end
        else if Z = -1 then
            Dst[x + y * I4x4CACHE_STRIDE] := (Src[-1] + Src[-1 - stride] * 2 + Src[-stride] + 2) div 4
        else
          begin
            i := x - y - 1 - stride;
            Dst[x + y * I4x4CACHE_STRIDE] := (Src[i] + Src[i - 1] * 2 + Src[i - 2] + 2) div 4;
          end;
      end;
end;

{
  8.3.1.2.9 Specification of Intra_4x4_Horizontal_Up prediction mode
  zHU be set equal to x + 2 * y.
  - If zHU is equal to 0, 2, or 4
  pred4x4L[ x, y ] = ( p[ -1, y + ( x >> 1 ) ] + p[ -1, y + ( x >> 1 ) + 1 ] + 1 ) >> 1
  - Otherwise, if zHU is equal to 1 or 3
  pred4x4L[ x, y ] = ( p[ -1, y + ( x >> 1 ) ] + 2 * p[ -1, y + ( x >> 1 ) + 1 ] + p[ -1, y + ( x >> 1 ) + 2 ] + 2 ) >> 2
  - Otherwise, if zHU is equal to 5,
  pred4x4L[ x, y ] = ( p[ -1, 2 ] + 3 * p[ -1, 3 ] + 2 ) >> 2
  - Otherwise (zHU is greater than 5),
  pred4x4L[ x, y ] = p[ -1, 3 ]
}
procedure predict_hu4(Src, Dst: uint8_p; stride: int32_t);
var
  Z, x, y, i: int32_t;
begin
  for x := 0 to 3 do
    for y := 0 to 3 do
      begin
        Z := x + 2 * y;
        if (Z >= 0) and (Z < 5) then
          begin
            i := y + (x div 2);
            if (Z and 1) = 0 then
                Dst[x + y * I4x4CACHE_STRIDE] := (Src[-1 + i * stride] + Src[-1 + (i + 1) * stride] + 1) shr 1
            else
                Dst[x + y * I4x4CACHE_STRIDE] := (Src[-1 + i * stride] + Src[-1 + (i + 1) * stride] * 2 + Src[-1 + (i + 2) * stride] + 2) shr 2
          end
        else if Z = 5 then
            Dst[x + y * I4x4CACHE_STRIDE] := (Src[-1 + 2 * stride] + Src[-1 + 3 * stride] * 3 + 2) shr 2
        else
            Dst[x + y * I4x4CACHE_STRIDE] := Src[-1 + 3 * stride];
      end;
end;

(* ******************************************************************************
  8.3.2 Intra_16x16 prediction process for luma samples
  ****************************************************************************** *)
procedure predict_top16_pas(Src, Dst: uint8_p);
var
  p1, p2: Int64_t;
  i: int32_t;
begin
  p1 := int64_p(Src + 1)^;
  p2 := int64_p(Src + 9)^;
  for i := 0 to 7 do
    begin
      int64_p(Dst)^ := p1;
      int64_p(Dst + 8)^ := p2;
      int64_p(Dst + 16)^ := p1;
      int64_p(Dst + 24)^ := p2;
      inc(Dst, 32);
    end;
end;

procedure predict_left16_pas(Src, Dst: uint8_p);
var
  i: int32_t;
  v: Int64_t;
begin
  inc(Src, 18);
  for i := 0 to 15 do
    begin
      v := (Src^ shl 24) or (Src^ shl 16) or (Src^ shl 8) or Src^;
      v := v or (v shl 32);
      int64_p(Dst)^ := v;
      int64_p(Dst + 8)^ := v;
      inc(Src);
      inc(Dst, 16);
    end;
end;

procedure predict_dc16(Src, Dst: uint8_p; const has_top, has_left: Boolean);
var
  DC, i, avail: int32_t;
begin
  DC := 0;
  avail := 0;
  if has_top then
    begin
      for i := 1 to 16 do
          inc(DC, Src[i]);
      inc(avail);
    end;
  if has_left then
    begin
      for i := 18 to 33 do
          inc(DC, Src[i]);
      inc(avail);
    end;

  if avail = 2 then
      DC := (DC + 16) shr 5
  else if avail = 1 then
      DC := (DC + 8) shr 4
  else
      DC := 128;

  FillPtrByte(Dst, 256, uint8_t(DC));
end;

procedure predict_plane16_pas(Src, Dst: uint8_p);
var
  x, y: int32_t;
  a, b, c, d, h, v, i: int32_t;

begin
  h := 0;
  v := 0;
  inc(Src);

  for i := 0 to 7 do
    begin
      inc(h, (i + 1) * (Src[8 + i] - Src[6 - i]));
      inc(v, (i + 1) * (Src[17 + 8 + i] - Src[17 + 6 - i]));
    end;

  a := 16 * (Src[15 + 17] + Src[15]) + 16;
  b := SAR16(SmallInt(5 * h + 32), 6);
  c := SAR16(SmallInt(5 * v + 32), 6);

  for y := 0 to 15 do
    begin
      d := a + c * (y - 7);
      for x := 0 to 15 do
        begin
          i := b * (x - 7) + d;
          if i < 0 then
              Dst[x] := 0
          else
            begin
              i := i shr 5;
              if i > 255 then
                  i := 255;
              Dst[x] := uint8_t(i);
            end;
        end;
      inc(Dst, 16);
    end;
end;

(* ******************************************************************************
  8.3.3 Intra prediction process for chroma samples
  ****************************************************************************** *)
procedure predict_dc8(Src, Dst: uint8_p; sstride: int32_t; mbx, mby: uint16_t; const top_avail, left_avail: Boolean);
var
  has_top, has_left: Boolean;
  i, k: int32_t;
  DC, Shift: int32_t;
  dcf: array [0 .. 3] of uint8_t;

begin
  has_top := (mby > 0) and top_avail;
  has_left := (mbx > 0) and left_avail;

  DC := 0;
  Shift := 0;
  if has_top then
    begin
      for i := 0 to 3 do
          inc(DC, Src[i - sstride]);
      Shift := 2;
    end;
  if has_left then
    begin
      for i := 0 to 3 do
          inc(DC, Src[-1 + i * sstride]);
      inc(Shift, 2);
    end;
  if Shift = 4 then
      DC := (DC + 4) shr 3
  else if Shift = 2 then
      DC := (DC + 2) shr 2
  else
      DC := 128;
  dcf[0] := DC;

  DC := 0;
  if has_top then
    begin
      for i := 0 to 3 do
          inc(DC, Src[4 + i - sstride]);
      DC := (DC + 2) shr 2;
    end
  else if has_left then
    begin
      for i := 0 to 3 do
          inc(DC, Src[-1 + i * sstride]);
      DC := (DC + 2) shr 2;
    end
  else
      DC := 128;
  dcf[1] := DC;

  DC := 0;
  if has_left then
    begin
      for i := 0 to 3 do
          inc(DC, Src[-1 + (i + 4) * sstride]);
      DC := (DC + 2) shr 2;
    end
  else if has_top then
    begin
      for i := 0 to 3 do
          inc(DC, Src[i - sstride]);
      DC := (DC + 2) shr 2;
    end
  else
      DC := 128;
  dcf[2] := DC;

  DC := 0;
  Shift := 0;
  if has_top then
    begin
      for i := 0 to 3 do
          inc(DC, Src[4 + i - sstride]);
      Shift := 2;
    end;
  if has_left then
    begin
      for i := 0 to 3 do
          inc(DC, Src[-1 + (4 + i) * sstride]);
      inc(Shift, 2);
    end;
  if Shift = 4 then
      DC := (DC + 4) shr 3
  else if Shift = 2 then
      DC := (DC + 2) shr 2
  else
      DC := 128;
  dcf[3] := DC;

  for i := 0 to 3 do
    begin
      for k := 0 to 3 do
          Dst[k] := dcf[0];
      for k := 4 to 7 do
          Dst[k] := dcf[1];
      inc(Dst, 16);
    end;

  for i := 0 to 3 do
    begin
      for k := 0 to 3 do
          Dst[k] := dcf[2];
      for k := 4 to 7 do
          Dst[k] := dcf[3];
      inc(Dst, 16);
    end;
end;

procedure predict_top8(Src, Dst: uint8_p; sstride: int32_t);
var
  p: Int64_t;
  i: int32_t;
begin
  dec(Src, sstride);
  p := int64_p(Src)^;
  for i := 0 to 7 do
    begin
      int64_p(Dst)^ := p;
      inc(Dst, 16);
    end;
end;

procedure predict_left8(Src, Dst: uint8_p; sstride: int32_t);
var
  i, j: int32_t;
begin
  dec(Src);
  for i := 0 to 7 do
    begin
      for j := 0 to 7 do
          Dst[j] := Src^;
      inc(Src, sstride);
      inc(Dst, 16);
    end;
end;

procedure predict_plane8(Src, Dst: uint8_p; stride: int32_t);
var
  x, y: int32_t;
  a, b, c, d, h, v, i: int32_t;

begin
  h := 0;
  v := 0;

  for x := 0 to 3 do
      inc(h, (x + 1) * (Src[-stride + 4 + x] - Src[-stride + 2 - x]));
  for y := 0 to 3 do
      inc(v, (y + 1) * (Src[(4 + y) * stride - 1] - Src[(2 - y) * stride - 1]));

  a := 16 * (Src[7 * stride - 1] + Src[-stride + 7]) + 16;
  b := SAR16(17 * h + 16, 5);
  c := SAR16(17 * v + 16, 5);

  for y := 0 to 7 do
    begin
      d := a + c * (y - 3);
      for x := 0 to 7 do
        begin
          i := b * (x - 3) + d;
          if i < 0 then
              Dst[x] := 0
          else
            begin
              i := i shr 5;
              if i > 255 then
                  i := 255;
              Dst[x] := uint8_t(i);
            end;
        end;
      inc(Dst, 16);
    end;
end;

const
  Predict4x4Funcs: array [INTRA_PRED_TOP .. INTRA_PRED_HU] of TPredict4x4Func = (
{$IFDEF FPC}@{$ENDIF FPC}predict_top4,
{$IFDEF FPC}@{$ENDIF FPC}predict_left4,
    nil, // INTRA_PRED_DC is different
{$IFDEF FPC}@{$ENDIF FPC}predict_ddl4,
{$IFDEF FPC}@{$ENDIF FPC}predict_ddr4,
{$IFDEF FPC}@{$ENDIF FPC}predict_vr4,
{$IFDEF FPC}@{$ENDIF FPC}predict_hd4,
{$IFDEF FPC}@{$ENDIF FPC}predict_vl4,
{$IFDEF FPC}@{$ENDIF FPC}predict_hu4);

constructor TIntraPredictor.Create;
var
  i: int32_t;
begin
  inherited Create;
  mbcmp_16x16 := DSP.sad_16x16;
  mbcmp_8x8 := DSP.sad_8x8;
  mbcmp_4x4 := DSP.sad_4x4;
  pred4_cache[0] := fev_malloc(9 * 4 * I4x4CACHE_STRIDE);
  for i := 1 to 8 do
      pred4_cache[i] := pred4_cache[i - 1] + 4 * I4x4CACHE_STRIDE;
end;

destructor TIntraPredictor.Destroy;
begin
  fev_free(pred4_cache[0]);
  inherited Destroy;
end;

procedure TIntraPredictor.UseSATDCompare;
begin
  mbcmp_16x16 := DSP.satd_16x16;
  mbcmp_8x8 := DSP.satd_8x8;
  mbcmp_4x4 := DSP.satd_4x4;
end;

procedure TIntraPredictor.Predict_4x4(Mode: int32_t; ref: uint8_p; mbx, mby, n: int32_t;
  const top_avail, left_avail: Boolean);
begin
  Predict_4x4_To(Mode, ref, prediction + block_offset4[n], mbx, mby, n, top_avail, left_avail);
end;

procedure TIntraPredictor.Predict_4x4_To(const Mode: int32_t; const ref: uint8_p; Dst: uint8_p;
  const mbx, mby, n: int32_t; const top_avail, left_avail: Boolean);
const
  bx_tab: array [0 .. 15] of uint8_t = (0, 4, 0, 4, 8, 12, 8, 12, 0, 4, 0, 4, 8, 12, 8, 12);
  by_tab: array [0 .. 15] of uint8_t = (0, 0, 4, 4, 0, 0, 4, 4, 8, 8, 12, 12, 8, 8, 12, 12);
var
  refbuf: array [0 .. 5 * I4x4CACHE_STRIDE - 1] of uint8_t;
  p: uint8_p;
  i, bx, by: Int32;
  top_right_unavailable: Boolean;
  has_top, has_left: Boolean;
begin
  p := @refbuf[I4x4CACHE_STRIDE + 1];
  bx := bx_tab[n];
  by := by_tab[n];
  if by = 0 then
    begin
      p[-1 - I4x4CACHE_STRIDE] := pixel_cache[bx];
      for i := 0 to 3 do
          p[-I4x4CACHE_STRIDE + i] := pixel_cache[1 + bx + i];
      for i := 4 to 7 do
        begin
          if bx + i < 16 then
              p[-I4x4CACHE_STRIDE + i] := pixel_cache[1 + bx + i]
          else if top_avail and (mbx < mb_width - 1) then
              p[-I4x4CACHE_STRIDE + i] := ref[-frame_stride + i]
          else
              p[-I4x4CACHE_STRIDE + i] := p[-I4x4CACHE_STRIDE + 3];
        end;
    end
  else
    begin
      if (bx = 0) and left_avail then
          p[-1 - I4x4CACHE_STRIDE] := pixel_cache[18 + by - 1]
      else
          p[-1 - I4x4CACHE_STRIDE] := ref[-1 - frame_stride];
      for i := 0 to 3 do
          p[-I4x4CACHE_STRIDE + i] := ref[-frame_stride + i];
      top_right_unavailable := (n in [3, 7, 11, 13, 15]) or ((mbx >= mb_width - 1) and (n = 5));
      for i := 4 to 7 do
        if top_right_unavailable then
            p[-I4x4CACHE_STRIDE + i] := p[-I4x4CACHE_STRIDE + 3]
        else
            p[-I4x4CACHE_STRIDE + i] := ref[-frame_stride + i];
    end;
  if bx = 0 then
    begin
      if left_avail then
        begin
          for i := 0 to 3 do
              p[-1 + i * I4x4CACHE_STRIDE] := pixel_cache[18 + by + i];
        end
      else
        begin
          for i := 0 to 3 do
              p[-1 + i * I4x4CACHE_STRIDE] := 128;
        end;
    end
  else
    begin
      for i := 0 to 3 do
          p[-1 + i * I4x4CACHE_STRIDE] := ref[-1 + i * frame_stride];
    end;
  if (by > 0) and (bx = 0) and not left_avail then
      p[-1 - I4x4CACHE_STRIDE] := 128;
  if Mode = INTRA_PRED_DC then
    begin
      has_top := ((mby > 0) and top_avail) or not(n in [0, 1, 4, 5]);
      has_left := ((mbx > 0) and left_avail) or not(n in [0, 2, 8, 10]);
{$IF Defined(H264_X64_SIMD)}
      if H264_SIMD_INTRA_ENABLED then
        begin
          h264_intra_dc4_x64(p, Dst, I4x4CACHE_STRIDE,
            Ord(has_top) or (Ord(has_left) shl 1));
          Exit;
        end;
{$IFEND}
      predict_dc4_flags(p, Dst, I4x4CACHE_STRIDE, n,
        has_top, has_left);
    end
  else
    begin
{$IF Defined(H264_X64_SIMD)}
      if H264_SIMD_INTRA_ENABLED then
        case Mode of
          INTRA_PRED_TOP:
            begin
              h264_intra_top4_x64(p, Dst, I4x4CACHE_STRIDE);
              Exit;
            end;
          INTRA_PRED_LEFT:
            begin
              h264_intra_left4_x64(p, Dst, I4x4CACHE_STRIDE);
              Exit;
            end;
          INTRA_PRED_DDL:
            if H264_SIMD_INTRA_ENABLED and H264_SIMD_SSSE3 then
              begin
                h264_intra_ddl4_ssse3(p, Dst, I4x4CACHE_STRIDE);
                Exit;
              end;
        end;
{$IFEND}
      Predict4x4Funcs[Mode](p, Dst, I4x4CACHE_STRIDE);
    end;
end;

procedure TIntraPredictor.Predict_8x8_cr(Mode: int32_t; refU, refV: uint8_p; mbx, mby: int32_t;
  const top_avail, left_avail: Boolean);
const
  CS = 16;
var
  bufu, bufv: array [0 .. 9 * CS - 1] of uint8_t;
  pu, pv: uint8_p;
  i: Int32;
begin
  pu := @bufu[CS + 1];
  pv := @bufv[CS + 1];
  for i := 0 to 7 do
    begin
      if top_avail then
        begin
          pu[-CS + i] := refU[-stride_c + i];
          pv[-CS + i] := refV[-stride_c + i];
        end
      else
        begin
          pu[-CS + i] := 128;
          pv[-CS + i] := 128;
        end;
      if left_avail then
        begin
          pu[-1 + i * CS] := refU[-1 + i * stride_c];
          pv[-1 + i * CS] := refV[-1 + i * stride_c];
        end
      else
        begin
          pu[-1 + i * CS] := 128;
          pv[-1 + i * CS] := 128;
        end;
    end;
  if top_avail and left_avail then
    begin
      pu[-1 - CS] := refU[-1 - stride_c];
      pv[-1 - CS] := refV[-1 - stride_c];
    end
  else
    begin
      pu[-1 - CS] := 128;
      pv[-1 - CS] := 128;
    end;
  case Mode of
    INTRA_PRED_CHROMA_DC:
      begin
        predict_dc8(pu, prediction_c[0], CS, mbx, mby, top_avail, left_avail);
        predict_dc8(pv, prediction_c[1], CS, mbx, mby, top_avail, left_avail);
      end;
    INTRA_PRED_CHROMA_TOP:
      begin
{$IF Defined(H264_X64_SIMD)}
        if H264_SIMD_INTRA_ENABLED then
          begin
            h264_intra_top8_x64(pu, prediction_c[0], CS);
            h264_intra_top8_x64(pv, prediction_c[1], CS);
            Exit;
          end;
{$IFEND}
        predict_top8(pu, prediction_c[0], CS);
        predict_top8(pv, prediction_c[1], CS);
      end;
    INTRA_PRED_CHROMA_LEFT:
      begin
{$IF Defined(H264_X64_SIMD)}
        if H264_SIMD_INTRA_ENABLED then
          begin
            h264_intra_left8_x64(pu, prediction_c[0], CS);
            h264_intra_left8_x64(pv, prediction_c[1], CS);
            Exit;
          end;
{$IFEND}
        predict_left8(pu, prediction_c[0], CS);
        predict_left8(pv, prediction_c[1], CS);
      end;
    INTRA_PRED_CHROMA_PLANE:
      begin
        predict_plane8(pu, prediction_c[0], CS);
        predict_plane8(pv, prediction_c[1], CS);
      end
    else
      DoStatus('mb_intra_pred_chroma error: unknown predict mode');
  end;
end;

procedure TIntraPredictor.Predict_16x16(Mode: int32_t; mbx, mby: int32_t; const top_avail, left_avail: Boolean);
begin
  case Mode of
    INTRA_PRED_DC: predict_dc16(pixel_cache, prediction, (mbx >= 0) and (mby > 0) and top_avail, (mbx > 0) and left_avail);
    INTRA_PRED_TOP: predict_top16(pixel_cache, prediction);
    INTRA_PRED_LEFT: predict_left16(pixel_cache, prediction);
    INTRA_PRED_PLANE: predict_plane16(pixel_cache, prediction);
    else
      DoStatus('mb_intra_pred_16 error: unknown predict mode');
  end;
end;

function TIntraPredictor.Analyse_4x4(const ref: uint8_p; const mbx, mby, n: int32_t;
  const top_avail, left_avail: Boolean): int32_t;
const
  TopMask = 65484; { !(n in [0, 1, 4, 5]) }
  LeftMask = 64250; { !(n in [0, 2, 8, 10]) }
  TopLeftMask = 64200; { n in [3, 6, 7, 9, 11, 12, 13, 14, 15] }
  InsideTTRMask = 22340; { top/topright,      n in [2, 6, 8, 9, 10, 12, 14] }
  InsideLTTRMask = 21056; { left/top/topright, n in [6, 9, 12, 14] }
  OutsideTTRMask = 22391; { top/topright,      !(n in [3, 7, 11, 13, 15]) }
var
  pix: uint8_p;
  modes, Mode: int32_t;
  score, min_score: int32_t;
  Mask: int32_t;
  has_top, has_left, has_tl, has_inside_ttr, has_inside_lttr, has_outside_ttr: Boolean;
  ext_top, ext_left: Boolean;   // MB-level availability after slice clipping
begin
  pix := pixels + block_offset4[n];

  // MB-level availability (slice boundary aware; equals mby>0 / mbx>0 when
  // top_avail / left_avail are True, i.e. the frame-wide default path).
  ext_top := (mby > 0) and top_avail;
  ext_left := (mbx > 0) and left_avail;

  // always run dc
  predict_dc4_flags(ref, pred4_cache[INTRA_PRED_DC], frame_stride, n,
    ext_top or not(n in [0, 1, 4, 5]),
    ext_left or not(n in [0, 2, 8, 10]));
  min_score := mbcmp_4x4(pix, pred4_cache[INTRA_PRED_DC], I4x4CACHE_STRIDE);
  Result := INTRA_PRED_DC;
  modes := 0;

  // rules based on the 4x4 block position inside 16x16 macroblock
  Mask := 1 shl n;
  has_top := (TopMask and Mask) > 0;
  has_left := (LeftMask and Mask) > 0;
  has_tl := (TopLeftMask and Mask) > 0;
  has_inside_ttr := (InsideTTRMask and Mask) > 0;
  has_inside_lttr := (InsideLTTRMask and Mask) > 0;
  has_outside_ttr := (OutsideTTRMask and Mask) > 0;

  // enable modes that need:
  // top pixels
  if ext_top or has_top then
      modes := modes or (1 shl INTRA_PRED_TOP);
  // left pixels
  if ext_left or has_left then
      modes := modes or (1 shl INTRA_PRED_LEFT) or (1 shl INTRA_PRED_HU);
  // top & left pixels
  if (ext_left and ext_top) or has_tl then
      modes := modes or (1 shl INTRA_PRED_DDR) or (1 shl INTRA_PRED_VR) or (1 shl INTRA_PRED_HD);
  // top & top-right pixels
  if (ext_top and (mbx < mb_width - 1) and has_outside_ttr) or has_inside_ttr then
      modes := modes or (1 shl INTRA_PRED_DDL);
  // left, top & top-right pixels
  if (ext_top and ext_left and (mbx < mb_width - 1) and has_outside_ttr) or has_inside_lttr then
      modes := modes or (1 shl INTRA_PRED_VL);

  // run all enabled modes
  for Mode := 0 to 8 do
    begin
      if ((1 shl Mode) and modes) > 0 then
        begin
          if top_avail and left_avail then
              // frame-wide path: kernels read neighbour pixels straight from the
              // frame buffer, exactly as before slice support was added
              Predict4x4Funcs[Mode](ref, pred4_cache[Mode], frame_stride)
          else
              // slice boundary: build the reference samples the way the decoder
              // does (unavailable side = 128) and predict from that buffer
              Predict_4x4_To(Mode, ref, pred4_cache[Mode], mbx, mby, n, top_avail, left_avail);
          score := mbcmp_4x4(pix, pred4_cache[Mode], I4x4CACHE_STRIDE);
          if score < min_score then
            begin
              min_score := score;
              Result := Mode;
            end;
        end;
    end;

  // restore best mode's prediction from cache
  DSP.pixel_load_4x4(prediction + block_offset4[n], pred4_cache[Result], I4x4CACHE_STRIDE);
end;

procedure TIntraPredictor.Analyse_8x8_cr(refU, refV: uint8_p; mbx, mby: int32_t; out Mode: int32_t;
  const top_avail, left_avail: Boolean);
var
  mscore, cscore: int32_t;
  cmp: mbcmp_func_t;
  ext_top, ext_left: Boolean;

  procedure ipmode(M: uint8_t);
  begin
    cscore := cmp(pixels_c[0], prediction_c[0], 16);
    inc(cscore, cmp(pixels_c[1], prediction_c[1], 16));
    if cscore < mscore then
      begin
        Mode := M;
        mscore := cscore;
      end;
  end;

begin
  mscore := MaxInt;
  cmp := mbcmp_8x8;
  ext_top := (mby > 0) and top_avail;
  ext_left := (mbx > 0) and left_avail;

  predict_dc8(refU, prediction_c[0], stride_c, mbx, mby, ext_top, ext_left);
  predict_dc8(refV, prediction_c[1], stride_c, mbx, mby, ext_top, ext_left);
  ipmode(INTRA_PRED_CHROMA_DC);

  // top - vertical
  if ext_top then
    begin
      predict_top8(refU, prediction_c[0], stride_c);
      predict_top8(refV, prediction_c[1], stride_c);
      ipmode(INTRA_PRED_CHROMA_TOP);
    end;

  // left - horizontal
  if ext_left then
    begin
      predict_left8(refU, prediction_c[0], stride_c);
      predict_left8(refV, prediction_c[1], stride_c);
      ipmode(INTRA_PRED_CHROMA_LEFT);
    end;

  if ext_left and ext_top then
    begin
      predict_plane8(refU, prediction_c[0], stride_c);
      predict_plane8(refV, prediction_c[1], stride_c);
      ipmode(INTRA_PRED_CHROMA_PLANE);
    end;

  // restore best mode
  Predict_8x8_cr(Mode, refU, refV, mbx, mby, ext_top, ext_left);
end;

procedure TIntraPredictor.Analyse_16x16(mbx, mby: int32_t; out Mode: int32_t; out score: int32_t;
  const top_avail, left_avail: Boolean);
var
  mscore, cscore: int32_t;
  cmp: mbcmp_func_t;
  ext_top, ext_left: Boolean;

  procedure ipmode(M: uint8_t);
  begin
    cscore := cmp(pixels, prediction, 16);
    if cscore < mscore then
      begin
        Mode := M;
        mscore := cscore;
      end;
  end;

begin
  mscore := MaxInt;
  cmp := mbcmp_16x16;
  ext_top := (mby > 0) and top_avail;
  ext_left := (mbx > 0) and left_avail;

  predict_dc16(pixel_cache, prediction, ext_top, ext_left);
  ipmode(INTRA_PRED_DC);

  if ext_top then
    begin
      predict_top16(pixel_cache, prediction);
      ipmode(INTRA_PRED_TOP);
    end;

  if ext_left then
    begin
      predict_left16(pixel_cache, prediction);
      ipmode(INTRA_PRED_LEFT);
    end;

  if ext_left and ext_top then
    begin
      predict_plane16(pixel_cache, prediction);
      ipmode(INTRA_PRED_PLANE);
    end;

  score := mscore;
end;

{$IF Defined(H264_X64_SIMD)}
{$L intra_pred_x64.obj}
procedure predict_top16_sse2(Src, Dst: uint8_p); external name 'predict_top16_sse2';
procedure predict_left16_ssse3(Src, Dst: uint8_p); external name 'predict_left16_ssse3';
procedure predict_plane16_sse2(Src, Dst: uint8_p); external name 'predict_plane16_sse2';
{$IFEND}

procedure intra_pred_init;
begin
  predict_top16 := @predict_top16_pas;
  predict_left16 := @predict_left16_pas;
  predict_plane16 := @predict_plane16_pas;

{$IF Defined(H264_X64_SIMD)}
  { The 16x16 plane/top kernels use SSE2; the left kernel uses SSSE3.
    Keep the Pascal pointers when the diagnostic force-Pascal switch is set. }
  if H264_SIMD_INTRA16_ENABLED then
    begin
      predict_top16 := @predict_top16_sse2;
      predict_plane16 := @predict_plane16_sse2;
    end;
  if H264_SIMD_INTRA16_ENABLED and H264_SIMD_SSSE3 then
      predict_left16 := @predict_left16_ssse3;
{$IFEND}
end;

initialization

intra_pred_init;

end.
