{ Shared H.264 codec records, constants and block layout.
  Defines TFrame and TMacroblock plus slice/MB/intra/inter enum values shared by
  encoder and decoder. Pointer fields inside these records are non-owning; frame
  allocation and release stay in Z.h264.Frame. }
unit GW.h264.Common;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  GW.h264.Types, GW.h264.Stats, Z.FPC.GenericList, Z.Core, GW.MemoryRaster, Math;

const
  SLICE_P = 5;
  SLICE_I = 7;

  MB_I_4x4 = 0;
  MB_I_16x16 = 1;
  MB_P_16x16 = 2;
  MB_P_SKIP = 3;
  MB_I_PCM = 4;

  INTRA_PRED_TOP = 0;
  INTRA_PRED_LEFT = 1;
  INTRA_PRED_DC = 2;
  INTRA_PRED_PLANE = 3; // I16x16
  INTRA_PRED_DDL = 3;   // I4x4
  INTRA_PRED_DDR = 4;
  INTRA_PRED_VR = 5;
  INTRA_PRED_HD = 6;
  INTRA_PRED_VL = 7;
  INTRA_PRED_HU = 8;
  INTRA_PRED_NA = 255;

  INTRA_PRED_CHROMA_DC = 0;
  INTRA_PRED_CHROMA_LEFT = 1;
  INTRA_PRED_CHROMA_TOP = 2;
  INTRA_PRED_CHROMA_PLANE = 3;

  NZ_COEF_CNT_NA = 255;

  EG_MAX_ABS = 2047; // = 2^12 / 2 - 1 (abs.maximum for exp-golomb encoding)
  MB_SKIP_MAX = EG_MAX_ABS * 2;

  { ordering of 8x8 luma blocks
    1 | 2
    --+--
    3 | 4

    ordering of 4x4 luma blocks
    0 |  1 |  4 |  5
    ---+----+----+---
    2 |  3 |  6 |  7
    ---+----+----+---
    8 |  9 | 12 | 13
    ---+----+----+---
    10 | 11 | 14 | 15
  }
  block_offset4: array [0 .. 15] of uint8_t = (
    0, 4, 64, 68,
    8, 12, 72, 76,
    128, 132, 192, 196,
    136, 140, 200, 204
    );

  { ordering of 4x4 chroma blocks
    c0       c1
    0 | 1 |  | 0 | 1
    ---+--|  |-- +--
    2 | 3 |  | 2 | 3
  }
  block_offset_chroma: array [0 .. 3] of uint8_t = (
    0, 4,
    64, 68
    );

  block_dc_order: array [0 .. 15] of uint8_t = (0, 1, 4, 5, 2, 3, 6, 7, 8, 9, 12, 13, 10, 11, 14, 15);

function is_intra(const M: int32_t): Boolean;
function is_inter(const M: int32_t): Boolean;

type

  TMotionvec = packed record
    x, y: int16_t;

    class operator Equal(const a, b: TMotionvec): Boolean;
    class operator Add(const a, b: TMotionvec): TMotionvec;
    class operator Subtract(const a, b: TMotionvec): TMotionvec;
    class operator Multiply(const a: TMotionvec; multiplier: int32_t): TMotionvec;
    class operator Divide(const a: TMotionvec; Divisor: int32_t): TMotionvec;
  end;

  PMotionvec = ^TMotionvec;

  TMotionVectorList = TGenericsList<TMotionvec>;

function XYToMVec(const x: int32_t; const y: int32_t): TMotionvec;

const
  ZERO_MV: TMotionvec = (x: 0; y: 0);

type
  PFrame = ^TFrame;
  TBlock = record
    t0, t1, t1_signs: uint8_t;
    ncoef, nlevel: uint8_t;
    run_before: array [0 .. 15] of uint8_t;
    level: array [0 .. 15] of int16_t;
  end;
  TBSarray = array [0 .. 3, 0 .. 3] of uint8_t;
  PMacroblock = ^TMacroblock;

  TMacroblock = record
    x, y: int32_t;
    mbtype: int32_t;
    qp, qpc: uint8_t;
    chroma_qp_offset: int8_t;

    i4_pred_mode: array [0 .. 23] of uint8_t;
    { intra prediction mode for luma 4x4 blocks
      0..15  - blocks from current mb
      16..19 - top mb bottom row
      20..23 - left mb right column
    }
    i16_pred_mode: int32_t;
    chroma_pred_mode: int32_t;

    mvp, mv_skip, mv: TMotionvec; // mvs: predicted, skip, coded
    fref: PFrame;                 // reference frame selected for inter prediction
    ref: int32_t;
    cbp: int32_t;                 // cpb bitmask: 0..3 luma, 4..5 chroma u/v
    pfenc, pfdec, pfpred: uint8_p;
    pixels: uint8_p;     // original pixels
    pred: uint8_p;       // predicted pixels
    mcomp: uint8_p;      // motion-compensated pixels (maps to pred!)
    pixels_dec: uint8_p; // decoded pixels
    pfenc_c, pfdec_c, pfpred_c: array [0 .. 1] of uint8_p;
    pixels_c, pred_c, mcomp_c, pixels_dec_c: array [0 .. 1] of uint8_p;
    dct: array [0 .. 24] of int16_p; // 0-15 - luma, 16-23 chroma, 24 - luma DC
    chroma_dc: array [0 .. 1, 0 .. 3] of int16_t;
    Block: array [0 .. 26] of TBlock; // 0-24 as in dct, 25/26 chroma_dc u/v

    // cache for speeding up the prediction process
    intra_pixel_cache: array [0 .. 33] of uint8_t;
    { 0,17 - top left pixel
      1..16 - pixels from top row
      18..33 - pixels from left column
    }

    // non-zero coef count of surrounding blocks for I4x4/I16x16/chroma ac blocks
    nz_coef_cnt: array [0 .. 23] of uint8_t;
    nz_coef_cnt_chroma_ac: array [0 .. 1, 0 .. 7] of uint8_t;
    nz_coef_cnt_dc: uint8_t;
    L0_mvp: array [0 .. 15] of TMotionvec; // predicted mv for L0 refs
    score_skip, score_skip_uv: int32_t;
    residual_bits: int32_t;
    mba, mbb: PMacroblock;
    bS_vertical, bS_horizontal: TBSarray;
    bitcost: int32_t;
  end;
  TFrame = record
    ftype: int32_t; // slice type

    qp: int32_t;
    Num: int32_t;
    mbs: PMacroblock;
    num_ref_frames: int32_t; // L0 reference picture count
    w, h: int32_t;
    w_cr, h_cr: int32_t;
    pw, ph: int32_t;
    mbw, mbh: int32_t;
    mem: array [0 .. 5] of uint8_p;
    plane: array [0 .. 2] of uint8_p;
    luma_mc: array [0 .. 3] of uint8_p;             // luma planes for hpel interpolated samples (none, h, v, h+v)
    luma_mc_qpel: array [0 .. 7] of uint8_p;        // plane pointers for qpel mc
    plane_dec: array [0 .. 2] of uint8_p;
    stride, stride_c: int32_t;                      // luma stride, chroma stride
    frame_mem_offset, frame_mem_offset_cr: int32_t; // padding to image offset in bytes
    blk_offset: array [0 .. 15] of int32_t;
    blk_chroma_offset: array [0 .. 3] of int32_t;
    filter_hv_temp: int16_p;                        // temp storage for fir filter
    refs: array [0 .. 15] of PFrame;
    aq_table: uint8_p;
    qp_avg: Single;
    bs_buf: uint8_p;
    Stats: TFrameStats;
    estimated_framebits: int32_t;
    qp_adj: int32_t;
  end;

  IInterPredCostEvaluator = class(TCore_Object_Intermediate)
    procedure SetQP(qp: int32_t); virtual; abstract;
    procedure SetMVPredAndRefIdx(const mvp: TMotionvec; const idx: int32_t); virtual; abstract;
    function bitcost(const mv: TMotionvec): int32_t; virtual; abstract;
  end;

implementation

class operator TMotionvec.Equal(const a, b: TMotionvec): Boolean;
begin
  Result := (a.x = b.x) and (a.y = b.y);
end;

class operator TMotionvec.Add(const a, b: TMotionvec): TMotionvec;
begin
  Result.x := a.x + b.x;
  Result.y := a.y + b.y;
end;

class operator TMotionvec.Subtract(const a, b: TMotionvec): TMotionvec;
begin
  Result.x := a.x - b.x;
  Result.y := a.y - b.y;
end;

class operator TMotionvec.Multiply(const a: TMotionvec; multiplier: int32_t): TMotionvec;
begin
  Result.x := a.x * multiplier;
  Result.y := a.y * multiplier;
end;

class operator TMotionvec.Divide(const a: TMotionvec; Divisor: int32_t): TMotionvec;
begin
  Result.x := a.x div Divisor;
  Result.y := a.y div Divisor;
end;

function XYToMVec(const x: int32_t; const y: int32_t): TMotionvec;
begin
  Result.x := x;
  Result.y := y;
end;

function is_intra(const M: int32_t): Boolean;
begin
  Result := M in [MB_I_4x4, MB_I_16x16, MB_I_PCM];
end;

function is_inter(const M: int32_t): Boolean;
begin
  Result := M in [MB_P_16x16, MB_P_SKIP];
end;

end.
