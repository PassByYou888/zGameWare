{ H.264 decoder macroblock syntax.
  Parses MB type, reference index, motion vectors and CAVLC residual, then
  reconstructs prediction and coefficients. left_avail/top_avail/top_right_avail
  must describe the current slice, not only the picture; slice boundaries make
  neighbours unavailable for prediction. }
unit GW.h264.dec.Macroblock;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Z.Core, GW.h264.Types, GW.h264.Common, GW.h264.Util, GW.h264.tables, GW.h264.Frame,
  GW.h264.dec.BitStream, GW.h264.dec.VLC, GW.h264.dec.Params, GW.h264.dec.Recon;

threadvar
  dec_mb_error: string;

procedure dec_zero_block(var blk: TBlock; const ncoef: Int32; const dct: int16_p);
procedure dec_set_mb_qp(var mb: TMacroblock; const qp, chroma_offset: Int32);
function dec_predict_intra4x4_mode(const modes: uint8_p; const i: Int32): Int32;
function dec_parse_macroblock(var br: TH264RBSPBitReader; var mb: TMacroblock; const frame: TFrame;
  const sh: TH264SliceHeader; const pps: TH264PPS; const num_ref_frames: Int32; var cur_qp: Int32;
  const left_avail, top_avail, top_right_avail: Boolean): Boolean;
function dec_parse_residual(var br: TH264RBSPBitReader; var mb: TMacroblock): Boolean;

implementation

procedure dec_zero_block(var blk: TBlock; const ncoef: Int32; const dct: int16_p);
var
  i, count: Int32;
begin
  blk.ncoef := ncoef;
  blk.nlevel := 0;
  blk.t0 := 0;
  blk.t1 := 0;
  blk.t1_signs := 0;
  if ncoef = 4 then
      count := 4
  else
      count := 16;
  for i := 0 to count - 1 do
      dct[i] := 0;
end;

procedure dec_set_mb_qp(var mb: TMacroblock; const qp, chroma_offset: Int32);
var
  q: Int32;
begin
  mb.qp := uint8_t(qp);
  q := qp + chroma_offset;
  if q < 0 then
      q := 0
  else if q > 51 then
      q := 51;
  if q < 30 then
      mb.qpc := uint8_t(q)
  else
      mb.qpc := tab_qp_chroma[q];
end;

function dec_predict_intra4x4_mode(const modes: uint8_p; const i: Int32): Int32;
const
  idx: array [0 .. 15, 0 .. 1] of uint8_t = (
    (16, 20), (17, 0), (0, 21), (1, 2), (18, 1), (19, 4), (4, 3), (5, 6), (2, 22), (3, 8), (8, 23), (9, 10), (6, 9), (7, 12), (12, 11), (13, 14));
var
  a, b: Int32;
begin
  a := modes[idx[i, 0]];
  b := modes[idx[i, 1]];
  if a + b >= INTRA_PRED_NA then
      Result := INTRA_PRED_DC
  else if a < b then
      Result := a
  else
      Result := b;
end;

function dec_mb_type_intra(const t: Int32; var mb: TMacroblock): Boolean;
var
  n, luma_ac, chroma_cbp: Int32;
begin
  Result := True;
  if t = 0 then
    begin
      mb.mbtype := MB_I_4x4;
      Exit;
    end;
  if t = 25 then
    begin
      mb.mbtype := MB_I_PCM;
      Exit;
    end;
  if (t < 1) or (t > 24) then
    begin
      dec_mb_error := 'mb_type: invalid intra type';
      Result := False;
      Exit;
    end;
  n := t - 1;
  mb.mbtype := MB_I_16x16;
  mb.i16_pred_mode := n and 3;
  chroma_cbp := n shr 2;
  if chroma_cbp > 2 then
    begin
      chroma_cbp := chroma_cbp - 3;
      luma_ac := $F;
    end
  else
      luma_ac := 0;
  mb.cbp := (chroma_cbp shl 4) or luma_ac;
end;

function dec_parse_cbp(var br: TH264RBSPBitReader; const intra: Boolean): Int32;
var
  code: Int32;
begin
  Result := -1;
  code := br.ReadUE;
  if br.error then
      Exit;
  if (code < 0) or (code > 47) then
    begin
      br.error := True;
      Exit;
    end;
  if intra then
      Result := cbp_intra_from_code[code]
  else
      Result := cbp_inter_from_code[code];
end;

function dec_parse_macroblock(var br: TH264RBSPBitReader; var mb: TMacroblock; const frame: TFrame;
  const sh: TH264SliceHeader; const pps: TH264PPS; const num_ref_frames: Int32; var cur_qp: Int32;
  const left_avail, top_avail, top_right_avail: Boolean): Boolean;
var
  t, i, n, m, mode, pred, rem, delta, ref: Int32;
  prev_flag, is_intra_mb: Boolean;
begin
  Result := False;
  dec_mb_error := '';
  is_intra_mb := False;

  t := br.ReadUE;
  if br.error then
    begin
      dec_mb_error := 'mb_type: read error';
      Exit;
    end;

  if sh.is_i_slice then
    begin
      if not dec_mb_type_intra(t, mb) then
          Exit;
      is_intra_mb := True;
    end
  else
    begin
      if t = 0 then
        begin
          mb.mbtype := MB_P_16x16;
          mb.cbp := 0;
        end
      else if t = 30 then
        begin
          mb.mbtype := MB_I_PCM;
          is_intra_mb := True;
        end
      else if t = 5 then
        begin
          mb.mbtype := MB_I_4x4;
          is_intra_mb := True;
        end
      else if (t >= 6) and (t <= 29) then
        begin
          if not dec_mb_type_intra(t - 5, mb) then
              Exit;
          is_intra_mb := True;
        end
      else
        begin
          dec_mb_error := 'mb_type: unsupported P partition type ' + IntToStr(t) + ' (8x8 or 8x16/16x8 not implemented)';
          Exit;
        end;
    end;

  if mb.mbtype = MB_I_PCM then
    begin
      br.ByteAlign;
      if br.error then
        begin
          dec_mb_error := 'i_pcm: alignment error';
          Exit;
        end;
      for i := 0 to 255 do
        begin
          mb.pixels[i] := uint8_t(br.ReadBits(8));
          if br.error then
            begin
              dec_mb_error := 'i_pcm: truncated luma samples';
              Exit;
            end;
        end;
      for n := 0 to 1 do
        for i := 0 to 7 do
          for m := 0 to 7 do
            begin
              mb.pixels_c[n][i * 16 + m] := uint8_t(br.ReadBits(8));
              if br.error then
                begin
                  dec_mb_error := 'i_pcm: truncated chroma samples';
                  Exit;
                end;
            end;
      mb.cbp := 0;
      mb.mv := ZERO_MV;
      mb.ref := 0;
      mb.qp := uint8_t(cur_qp);
      Result := True;
      Exit;
    end;

  if mb.mbtype = MB_I_4x4 then
    begin
      for i := 0 to 15 do
        begin
          prev_flag := br.ReadBit <> 0;
          if br.error then
            begin
              dec_mb_error := 'intra4x4 pred mode: read error';
              Exit;
            end;
          pred := dec_predict_intra4x4_mode(@mb.i4_pred_mode[0], i);
          if prev_flag then
              mode := pred
          else
            begin
              rem := br.ReadBits(3);
              if br.error then
                begin
                  dec_mb_error := 'intra4x4 rem mode: read error';
                  Exit;
                end;
              if rem < pred then
                  mode := rem
              else
                  mode := rem + 1;
            end;
          mb.i4_pred_mode[i] := uint8_t(mode);
        end;
    end;

  if is_intra_mb then
    begin
      mb.chroma_pred_mode := br.ReadUE;
      if br.error then
        begin
          dec_mb_error := 'intra_chroma_pred_mode: read error';
          Exit;
        end;
      if (mb.chroma_pred_mode < 0) or (mb.chroma_pred_mode > 3) then
        begin
          dec_mb_error := 'intra_chroma_pred_mode: invalid value';
          Exit;
        end;
    end
  else
    begin
      ref := 0;
      m := sh.num_ref_idx_l0_active_minus1 + 1;
      if m > 1 then
        begin
          if m = 2 then
            begin
              n := br.ReadBit;
              if br.error then
                begin
                  dec_mb_error := 'ref_idx: read error';
                  Exit;
                end;
              ref := 1 - n;
            end
          else
            begin
              ref := br.ReadUE;
              if br.error then
                begin
                  dec_mb_error := 'ref_idx: read error';
                  Exit;
                end;
              if (ref < 0) or (ref > m - 1) then
                begin
                  dec_mb_error := 'ref_idx: out of range';
                  Exit;
                end;
            end;
        end;
      mb.ref := ref;
      dec_mb_predict_mv(mb, frame, num_ref_frames, left_avail, top_avail, top_right_avail);
      n := br.ReadSE;
      if br.error then
        begin
          dec_mb_error := 'mvd x: read error';
          Exit;
        end;
      m := br.ReadSE;
      if br.error then
        begin
          dec_mb_error := 'mvd y: read error';
          Exit;
        end;
      if (n < -4096) or (n > 4095) or (m < -4096) or (m > 4095) then
        begin
          dec_mb_error := 'mvd: out of range';
          Exit;
        end;
      ref := mb.mvp.x + n;
      if (ref < -32768) or (ref > 32767) then
        begin
          dec_mb_error := 'mvd: mv x overflow';
          Exit;
        end;
      mb.mv.x := int16_t(ref);
      ref := mb.mvp.y + m;
      if (ref < -32768) or (ref > 32767) then
        begin
          dec_mb_error := 'mvd: mv y overflow';
          Exit;
        end;
      mb.mv.y := int16_t(ref);
    end;

  if mb.mbtype <> MB_I_16x16 then
    begin
      mb.cbp := dec_parse_cbp(br, is_intra_mb);
      if mb.cbp < 0 then
        begin
          dec_mb_error := 'coded_block_pattern: read error';
          Exit;
        end;
    end;

  if (mb.cbp > 0) or (mb.mbtype = MB_I_16x16) then
    begin
      delta := br.ReadSE;
      if br.error then
        begin
          dec_mb_error := 'mb_qp_delta: read error';
          Exit;
        end;
      inc(cur_qp, delta);
      if (cur_qp < 0) or (cur_qp > 51) then
        begin
          dec_mb_error := 'mb_qp_delta: qp out of range';
          Exit;
        end;
    end;

  mb.qp := uint8_t(cur_qp);
  Result := True;
end;

function dec_parse_residual(var br: TH264RBSPBitReader; var mb: TMacroblock): Boolean;
var
  i, j, tree, cbp_chroma, cbp_luma: Int32;
begin
  Result := False;
  cbp_luma := mb.cbp and $F;
  cbp_chroma := mb.cbp shr 4;

  if mb.mbtype = MB_I_16x16 then
    begin
      tree := dec_predict_nz_count_to_tab(mb.nz_coef_cnt, 0, False);
      if not dec_cavlc_block(br, mb.Block[24], 16, tree, False, mb.dct[24]) then
        begin
          dec_mb_error := 'residual: luma dc block decode failed [' + dec_vlc_error + ']';
          Exit;
        end;
      mb.nz_coef_cnt_dc := mb.Block[24].nlevel;
      if cbp_luma > 0 then
        begin
          for i := 0 to 15 do
            begin
              tree := dec_predict_nz_count_to_tab(mb.nz_coef_cnt, i, False);
              if not dec_cavlc_block(br, mb.Block[i], 15, tree, False, mb.dct[i]) then
                begin
                  dec_mb_error := 'residual: luma ac block decode failed [' + dec_vlc_error + ']';
                  Exit;
                end;
              mb.nz_coef_cnt[i] := mb.Block[i].nlevel;
            end;
        end
      else
        begin
          for i := 0 to 15 do
            begin
              dec_zero_block(mb.Block[i], 15, mb.dct[i]);
              mb.nz_coef_cnt[i] := 0;
            end;
        end;
    end
  else
    begin
      for i := 0 to 15 do
        begin
          if (mb.cbp and (1 shl (i div 4))) > 0 then
            begin
              tree := dec_predict_nz_count_to_tab(mb.nz_coef_cnt, i, False);
              if not dec_cavlc_block(br, mb.Block[i], 16, tree, False, mb.dct[i]) then
                begin
                  dec_mb_error := 'residual: luma block decode failed [' + dec_vlc_error + ']';
                  Exit;
                end;
              mb.nz_coef_cnt[i] := mb.Block[i].nlevel;
            end
          else
            begin
              dec_zero_block(mb.Block[i], 16, mb.dct[i]);
              mb.nz_coef_cnt[i] := 0;
            end;
        end;
    end;

  if cbp_chroma > 0 then
    begin
      for j := 0 to 1 do
        begin
          tree := 4;
          if not dec_cavlc_block(br, mb.Block[25 + j], 4, tree, True, @mb.chroma_dc[j]) then
            begin
              dec_mb_error := 'residual: chroma dc block decode failed [' + dec_vlc_error + ']';
              Exit;
            end;
        end;
      if (mb.cbp shr 5) > 0 then
        begin
          for j := 0 to 1 do
            for i := 0 to 3 do
              begin
                tree := dec_predict_nz_count_to_tab(mb.nz_coef_cnt_chroma_ac[j], i, True);
                if not dec_cavlc_block(br, mb.Block[16 + i + j * 4], 15, tree, False, mb.dct[16 + i + j * 4]) then
                  begin
                    dec_mb_error := 'residual: chroma ac block decode failed [' + dec_vlc_error + ']';
                    Exit;
                  end;
                mb.nz_coef_cnt_chroma_ac[j, i] := mb.Block[16 + i + j * 4].nlevel;
              end;
        end
      else
        begin
          for j := 0 to 1 do
            for i := 0 to 3 do
              begin
                dec_zero_block(mb.Block[16 + i + j * 4], 15, mb.dct[16 + i + j * 4]);
                mb.nz_coef_cnt_chroma_ac[j, i] := 0;
              end;
        end;
    end
  else
    begin
      for j := 0 to 1 do
        begin
          for i := 0 to 3 do
            begin
              mb.chroma_dc[j, i] := 0;
              dec_zero_block(mb.Block[16 + i + j * 4], 15, mb.dct[16 + i + j * 4]);
              mb.nz_coef_cnt_chroma_ac[j, i] := 0;
            end;
        end;
    end;

  Result := True;
end;

end.
