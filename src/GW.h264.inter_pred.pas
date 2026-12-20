{ Encoder motion-vector prediction.
  Computes median MVP for the current macroblock and the separate P_SKIP
  predictor used by early/late skip decisions. Neighbour state is three-valued
  like the decoder: PART_NOT_AVAILABLE, LIST_NOT_USED (intra: zero MV but still
  in the median), or a real reference index. mv_skip is cleared for every MB so
  an early return cannot inherit a previous macroblock's prediction. }
unit GW.h264.inter_pred;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  Z.Core, GW.h264.Types, GW.h264.Common, GW.h264.Util;

{ Slice-aware MVP / P_SKIP prediction. The availability arguments mirror the
  decoder (Z.h264.dec.Recon.dec_mb_predict_mv): a neighbour outside the current
  slice is treated as PART_NOT_AVAILABLE. The 3-argument overload is the
  original frame-wide form (everything available). }
procedure mb_load_mvs(var mb: TMacroblock; const frame: TFrame; const num_ref_frames: int32_t); overload;
procedure mb_load_mvs(var mb: TMacroblock; const frame: TFrame; const num_ref_frames: int32_t;
  const left_avail, top_avail, top_right_avail: Boolean); overload;

implementation

(* ******************************************************************************
  calculate predicted mv, store some mvs as predictors for ME
  mb layout:
  D B C
  A X
*)
procedure mb_load_mvs(var mb: TMacroblock; const frame: TFrame; const num_ref_frames: int32_t);
begin
  mb_load_mvs(mb, frame, num_ref_frames, True, True, True);
end;

procedure mb_load_mvs(var mb: TMacroblock; const frame: TFrame; const num_ref_frames: int32_t;
  const left_avail, top_avail, top_right_avail: Boolean);

type
  mb_info = record
    avail: Boolean;
    mv: TMotionvec;
    refidx: int32_t;
  end;

const
  REF_PART_NOT_AVAILABLE = -2;
  REF_LIST_NOT_USED = -1;

var
  mbs: array [0 .. 2] of mb_info;
  t: PMacroblock;
  i: int32_t;
  match_count, skip_count: int32_t;

  procedure assign_mb(var M: mb_info);
  begin
    M.avail := True;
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

begin
  mb.mv := ZERO_MV;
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
      assign_mb(mbs[0]);
    end;

  if (mb.y > 0) and top_avail then
    begin
      t := @frame.mbs[(mb.y - 1) * frame.mbw + mb.x];
      assign_mb(mbs[1]);

      if (mb.x < frame.mbw - 1) and top_right_avail then
          t := @frame.mbs[(mb.y - 1) * frame.mbw + mb.x + 1]
      else if mb.x > 0 then
          t := @frame.mbs[(mb.y - 1) * frame.mbw + mb.x - 1]
      else
          t := nil;
      if t <> nil then
          assign_mb(mbs[2]);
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

end.
