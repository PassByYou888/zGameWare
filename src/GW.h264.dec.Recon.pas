{ H.264 decoder reconstruction and motion-vector prediction.
  Implements intra 4x4/16x16/chroma prediction, inter compensation, P_SKIP and
  median MVP. Neighbour state is three-valued: PART_NOT_AVAILABLE (outside the
  slice/picture), LIST_NOT_USED (intra neighbour: zero MV, still in median), or
  a real reference index. The availability arguments carry slice boundaries. }
unit GW.h264.dec.Recon;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  Z.Core, GW.h264.Types, GW.h264.Common, GW.h264.Util, GW.h264.Pixel_LIB, GW.h264.Intra_pred,
  GW.h264.Transquant, GW.h264.Macroblock, GW.h264.Motion_comp, GW.h264.Frame;

type
  TDecMbInfo = record
    avail: Boolean;
    mv: TMotionvec;
    refidx: Int32;
  end;

procedure dec_mb_predict_mv(var mb: TMacroblock; const frame: TFrame; const num_ref_frames: Int32;
  const left_avail, top_avail, top_right_avail: Boolean);
procedure dec_mb_intra_i4(var mb: TMacroblock; const frame: TFrame; const intrapred: TIntraPredictor; const top_avail, left_avail: Boolean);
procedure dec_mb_intra_i16_pred(var mb: TMacroblock; const intrapred: TIntraPredictor; const top_avail, left_avail: Boolean);
procedure dec_mb_chroma_pred(var mb: TMacroblock; const intrapred: TIntraPredictor; const top_avail, left_avail: Boolean);
procedure dec_mb_inter(var mb: TMacroblock; const mc: TMotionCompensation);
procedure dec_mb_inter_pskip(var mb: TMacroblock; const mc: TMotionCompensation);

implementation

procedure dec_mb_predict_mv(var mb: TMacroblock; const frame: TFrame; const num_ref_frames: Int32;
  const left_avail, top_avail, top_right_avail: Boolean);
const
  REF_PART_NOT_AVAILABLE = -2;
  REF_LIST_NOT_USED = -1;
var
  mbs: array [0 .. 2] of TDecMbInfo;
  t: PMacroblock;
  i, match_count, skip_count: Int32;

  procedure assign_mb(var M: TDecMbInfo; const exists: Boolean);
  begin
    M.avail := exists;
    if exists then
      begin
        if t^.mbtype in [MB_I_4x4, MB_I_16x16, MB_I_PCM] then
          begin
            M.mv := ZERO_MV;
            M.refidx := REF_LIST_NOT_USED;
          end
        else
          begin
            M.mv := t^.mv;
            M.refidx := t^.ref;
          end;
      end;
  end;

begin
  mb.mvp := ZERO_MV;
  mb.mv_skip := ZERO_MV;
  if frame.ftype = SLICE_I then
      Exit;

  match_count := 0;
  for i := 0 to 2 do
    begin
      mbs[i].avail := False;
      mbs[i].mv := ZERO_MV;
      mbs[i].refidx := REF_PART_NOT_AVAILABLE;
    end;

  if (mb.x > 0) and left_avail then
    begin
      t := @frame.mbs[mb.y * frame.mbw + mb.x - 1];
      assign_mb(mbs[0], True);
    end;

  if (mb.y > 0) and top_avail then
    begin
      t := @frame.mbs[(mb.y - 1) * frame.mbw + mb.x];
      assign_mb(mbs[1], True);

      if (mb.x < frame.mbw - 1) and top_right_avail then
          t := @frame.mbs[(mb.y - 1) * frame.mbw + mb.x + 1]
      else if mb.x > 0 then
          t := @frame.mbs[(mb.y - 1) * frame.mbw + mb.x - 1]
      else
          t := nil;
      if t <> nil then
          assign_mb(mbs[2], True);
    end;

  for i := 0 to 2 do
    if mbs[i].avail and (mbs[i].refidx = mb.ref) then
        inc(match_count);

  if match_count > 1 then
    begin
      mb.mvp.x := Median(mbs[0].mv.x, mbs[1].mv.x, mbs[2].mv.x);
      mb.mvp.y := Median(mbs[0].mv.y, mbs[1].mv.y, mbs[2].mv.y);
    end
  else if match_count = 1 then
    begin
      if mbs[0].avail and (mbs[0].refidx = mb.ref) then
          mb.mvp := mbs[0].mv
      else if mbs[1].avail and (mbs[1].refidx = mb.ref) then
          mb.mvp := mbs[1].mv
      else
          mb.mvp := mbs[2].mv;
    end
  else
    begin
      if (mbs[1].refidx = REF_PART_NOT_AVAILABLE) and
         (mbs[2].refidx = REF_PART_NOT_AVAILABLE) and
         (mbs[0].refidx <> REF_PART_NOT_AVAILABLE) then
          mb.mvp := mbs[0].mv
      else
        begin
          mb.mvp.x := Median(mbs[0].mv.x, mbs[1].mv.x, mbs[2].mv.x);
          mb.mvp.y := Median(mbs[0].mv.y, mbs[1].mv.y, mbs[2].mv.y);
        end;
    end;

  if (mbs[0].refidx = REF_PART_NOT_AVAILABLE) or (mbs[1].refidx = REF_PART_NOT_AVAILABLE) then
      Exit;
  if ((mbs[0].refidx = 0) and (mbs[0].mv = ZERO_MV)) or
     ((mbs[1].refidx = 0) and (mbs[1].mv = ZERO_MV)) then
      Exit;

  skip_count := 0;
  for i := 0 to 2 do
    if mbs[i].refidx = 0 then
        inc(skip_count);
  if skip_count > 1 then
    begin
      mb.mv_skip.x := Median(mbs[0].mv.x, mbs[1].mv.x, mbs[2].mv.x);
      mb.mv_skip.y := Median(mbs[0].mv.y, mbs[1].mv.y, mbs[2].mv.y);
    end
  else if skip_count = 1 then
    begin
      if mbs[0].refidx = 0 then
          mb.mv_skip := mbs[0].mv
      else if mbs[1].refidx = 0 then
          mb.mv_skip := mbs[1].mv
      else
          mb.mv_skip := mbs[2].mv;
    end
  else
    begin
      mb.mv_skip.x := Median(mbs[0].mv.x, mbs[1].mv.x, mbs[2].mv.x);
      mb.mv_skip.y := Median(mbs[0].mv.y, mbs[1].mv.y, mbs[2].mv.y);
    end;
end;

procedure dec_mb_intra_i4(var mb: TMacroblock; const frame: TFrame; const intrapred: TIntraPredictor; const top_avail, left_avail: Boolean);
var
  i: Int32;
  Block: int16_p;
begin
  for i := 0 to 15 do
    begin
      Block := mb.dct[i];

      intrapred.Predict_4x4(mb.i4_pred_mode[i], mb.pfdec + frame.blk_offset[i], mb.x, mb.y, i, top_avail, left_avail);

      if mb.nz_coef_cnt[i] > 0 then
        begin
          itransqt(Block, mb.qp);
          DSP.pixel_add_4x4(mb.pixels_dec + block_offset4[i], mb.pred + block_offset4[i], Block);
        end
      else
          DSP.pixel_load_4x4(mb.pixels_dec + block_offset4[i], mb.pred + block_offset4[i], 16);

      DSP.pixel_save_4x4(mb.pixels_dec + block_offset4[i], mb.pfdec + frame.blk_offset[i], frame.stride);
    end;
end;

procedure dec_mb_intra_i16_pred(var mb: TMacroblock; const intrapred: TIntraPredictor; const top_avail, left_avail: Boolean);
begin
  intrapred.Predict_16x16(mb.i16_pred_mode, mb.x, mb.y, top_avail, left_avail);
end;

procedure dec_mb_chroma_pred(var mb: TMacroblock; const intrapred: TIntraPredictor; const top_avail, left_avail: Boolean);
begin
  intrapred.Predict_8x8_cr(mb.chroma_pred_mode, mb.pfdec_c[0], mb.pfdec_c[1], mb.x, mb.y, top_avail, left_avail);
end;

procedure dec_mb_inter(var mb: TMacroblock; const mc: TMotionCompensation);
begin
  mc.Compensate(mb.fref, mb.mv, mb.x, mb.y, mb.mcomp);
  mc.CompensateChroma(mb.fref, mb.mv, mb.x, mb.y, mb.mcomp_c[0], mb.mcomp_c[1]);
  decode_mb_inter(mb);
  decode_mb_chroma(mb, False);
end;

procedure dec_mb_inter_pskip(var mb: TMacroblock; const mc: TMotionCompensation);
begin
  mc.Compensate(mb.fref, mb.mv, mb.x, mb.y, mb.mcomp);
  mc.CompensateChroma(mb.fref, mb.mv, mb.x, mb.y, mb.mcomp_c[0], mb.mcomp_c[1]);
  decode_mb_inter_pskip(mb);
  decode_mb_chroma(mb, False);
end;

end.
