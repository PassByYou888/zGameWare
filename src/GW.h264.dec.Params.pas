{ H.264 sequence, picture and slice parameter parsing.
  Converts SPS/PPS/slice_header syntax into decoder records, derives coded and
  cropped dimensions, frame_num limits and POC state. A record is usable only
  when its valid flag is set; parse failures report through dec_param_error. }
unit GW.h264.dec.Params;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  Z.Core, GW.h264.Types, GW.h264.Common, GW.h264.dec.BitStream;

type
  TH264SPS = record
    profile_idc: Int32;
    constraint_set0_flag: Boolean;
    constraint_set1_flag: Boolean;
    constraint_set2_flag: Boolean;
    constraint_set3_flag: Boolean;
    constraint_set4_flag: Boolean;
    constraint_set5_flag: Boolean;
    level_idc: Int32;
    sps_id: Int32;
    chroma_format_idc: Int32;
    separate_colour_plane_flag: Boolean;
    bit_depth_luma_minus8: Int32;
    bit_depth_chroma_minus8: Int32;
    qpprime_y_zero_transform_bypass_flag: Boolean;
    seq_scaling_matrix_present_flag: Boolean;
    log2_max_frame_num_minus4: Int32;
    pic_order_cnt_type: Int32;
    log2_max_pic_order_cnt_lsb_minus4: Int32;
    delta_pic_order_always_zero_flag: Boolean;
    offset_for_non_ref_pic: Int32;
    offset_for_top_to_bottom_field: Int32;
    num_ref_frames_in_pic_order_cnt_cycle: Int32;
    max_num_ref_frames: Int32;
    gaps_in_frame_num_value_allowed_flag: Boolean;
    pic_width_in_mbs_minus1: Int32;
    pic_height_in_map_units_minus1: Int32;
    frame_mbs_only_flag: Boolean;
    mb_adaptive_frame_field_flag: Boolean;
    direct_8x8_inference_flag: Boolean;
    frame_cropping_flag: Boolean;
    crop_left, crop_right, crop_top, crop_bottom: Int32;
    vui_parameters_present_flag: Boolean;
    vui_num_units_in_tick: Int32;
    vui_time_scale: Int32;
    vui_fixed_frame_rate_flag: Boolean;
    vui_valid: Boolean;
    mb_width, mb_height: Int32;
    coded_width, coded_height: Int32;
    display_width, display_height: Int32;
    max_frame_num: Int32;
    poc_lsb_bits: Int32;
    valid: Boolean;
  end;

  TH264PPS = record
    pps_id: Int32;
    sps_id: Int32;
    entropy_coding_mode_flag: Boolean;
    bottom_field_pic_order_in_frame_present_flag: Boolean;
    num_slice_groups_minus1: Int32;
    slice_group_map_type: Int32;
    num_ref_idx_l0_default_active_minus1: Int32;
    num_ref_idx_l1_default_active_minus1: Int32;
    weighted_pred_flag: Boolean;
    weighted_bipred_idc: Int32;
    pic_init_qp_minus26: Int32;
    pic_init_qs_minus26: Int32;
    chroma_qp_index_offset: Int32;
    deblocking_filter_control_present_flag: Boolean;
    constrained_intra_pred_flag: Boolean;
    redundant_pic_cnt_present_flag: Boolean;
    transform_8x8_mode_flag: Boolean;
    pic_scaling_matrix_present_flag: Boolean;
    second_chroma_qp_index_offset: Int32;
    valid: Boolean;
  end;

  TH264SliceHeader = record
    nal_ref_idc: Int32;
    nal_unit_type: Int32;
    first_mb_in_slice: Int32;
    slice_type: Int32;
    slice_type_raw: Int32;
    pps_id: Int32;
    colour_plane_id: Int32;
    frame_num: Int32;
    field_pic_flag: Boolean;
    bottom_field_flag: Boolean;
    idr_pic_id: Int32;
    pic_order_cnt_lsb: Int32;
    delta_pic_order_cnt_bottom: Int32;
    delta_pic_order_cnt_0: Int32;
    delta_pic_order_cnt_1: Int32;
    redundant_pic_cnt: Int32;
    direct_spatial_mv_pred_flag: Boolean;
    num_ref_idx_active_override_flag: Boolean;
    num_ref_idx_l0_active_minus1: Int32;
    num_ref_idx_l1_active_minus1: Int32;
    ref_pic_list_modification_flag_l0: Boolean;
    ref_pic_list_modification_flag_l1: Boolean;
    no_output_of_prior_pics_flag: Boolean;
    long_term_reference_flag: Boolean;
    adaptive_ref_pic_marking_mode_flag: Boolean;
    cabac_init_idc: Int32;
    slice_qp_delta: Int32;
    slice_qs_delta: Int32;
    disable_deblocking_filter_idc: Int32;
    slice_alpha_c0_offset_div2: Int32;
    slice_beta_offset_div2: Int32;
    slice_qp: Int32;
    is_idr: Boolean;
    is_i_slice: Boolean;
    is_p_slice: Boolean;
    is_b_slice: Boolean;
    valid: Boolean;
  end;

const
  NAL_TYPE_SLICE = 1;
  NAL_TYPE_DPA = 2;
  NAL_TYPE_DPB = 3;
  NAL_TYPE_DPC = 4;
  NAL_TYPE_IDR = 5;
  NAL_TYPE_SEI = 6;
  NAL_TYPE_SPS = 7;
  NAL_TYPE_PPS = 8;
  NAL_TYPE_AUD = 9;
  NAL_TYPE_END_SEQ = 10;
  NAL_TYPE_END_STREAM = 11;
  NAL_TYPE_FILLER = 12;

threadvar
  dec_param_error: string;

procedure dec_sps_reset(var sps: TH264SPS);
procedure dec_pps_reset(var pps: TH264PPS);
procedure dec_slice_header_reset(var sh: TH264SliceHeader);
function dec_parse_sps(var br: TH264RBSPBitReader; var sps: TH264SPS): Boolean;
function dec_parse_pps(var br: TH264RBSPBitReader; var pps: TH264PPS): Boolean;
function dec_parse_slice_header(var br: TH264RBSPBitReader; const sps: TH264SPS; const pps: TH264PPS;
  const nal_ref_idc, nal_unit_type: Int32; var sh: TH264SliceHeader): Boolean;

implementation

procedure dec_sps_reset(var sps: TH264SPS);
begin
  FillChar(sps, SizeOf(sps), 0);
  sps.chroma_format_idc := 1;
  sps.valid := False;
end;

procedure dec_pps_reset(var pps: TH264PPS);
begin
  FillChar(pps, SizeOf(pps), 0);
  pps.valid := False;
end;

procedure dec_slice_header_reset(var sh: TH264SliceHeader);
begin
  FillChar(sh, SizeOf(sh), 0);
  sh.valid := False;
end;

function is_high_profile(const profile: Int32): Boolean;
begin
  case profile of
    100, 110, 122, 244, 44, 83, 86, 118, 128, 138, 139, 134, 135:
      Result := True;
    else
      Result := False;
  end;
end;

function skip_scaling_list(var br: TH264RBSPBitReader; const size: Int32): Boolean;
var
  j, delta_scale, next_scale: Int32;
begin
  Result := False;
  next_scale := 8;
  j := 0;
  while j < size do
    begin
      if next_scale <> 0 then
        begin
          delta_scale := br.ReadSE;
          if br.error then
              Exit;
          next_scale := (next_scale + delta_scale + 256) mod 256;
        end;
      inc(j);
    end;
  Result := True;
end;

function skip_hrd_parameters(var br: TH264RBSPBitReader; const cpb_cnt_minus1: Int32): Boolean;
var
  i: Int32;
begin
  Result := False;
  br.ReadBits(4);
  br.ReadBits(4);
  if br.error then
      Exit;
  for i := 0 to cpb_cnt_minus1 do
    begin
      br.ReadUE;
      br.ReadUE;
      br.ReadBit;
      if br.error then
          Exit;
    end;
  br.ReadBits(5);
  br.ReadBits(5);
  br.ReadBits(5);
  br.ReadBits(5);
  if br.error then
      Exit;
  Result := True;
end;

function rbsp_more_data(const br: TH264RBSPBitReader): Boolean;
var
  p: Int32;
begin
  p := br.total_bits - 1;
  while (p >= 0) and (((br.buf[p shr 3] shr (7 - (p and 7))) and 1) = 0) do
      dec(p);
  Result := br.bit_pos < p;
end;

function dec_parse_sps(var br: TH264RBSPBitReader; var sps: TH264SPS): Boolean;
var
  i, chroma, scaling_count, cpb_cnt_minus1, sar_w, sar_h, aspect_idc: Int32;
begin
  Result := False;
  dec_sps_reset(sps);

  sps.profile_idc := br.ReadBits(8);
  sps.constraint_set0_flag := br.ReadBit <> 0;
  sps.constraint_set1_flag := br.ReadBit <> 0;
  sps.constraint_set2_flag := br.ReadBit <> 0;
  sps.constraint_set3_flag := br.ReadBit <> 0;
  sps.constraint_set4_flag := br.ReadBit <> 0;
  sps.constraint_set5_flag := br.ReadBit <> 0;
  br.ReadBits(2);
  sps.level_idc := br.ReadBits(8);
  sps.sps_id := br.ReadUE;
  if br.error then
      Exit;

  if is_high_profile(sps.profile_idc) then
    begin
      chroma := br.ReadUE;
      if br.error then
          Exit;
      if (chroma < 0) or (chroma > 3) then
        begin
          br.error := True;
          Exit;
        end;
      sps.chroma_format_idc := chroma;
      if chroma = 3 then
          sps.separate_colour_plane_flag := br.ReadBit <> 0;
      sps.bit_depth_luma_minus8 := br.ReadUE;
      sps.bit_depth_chroma_minus8 := br.ReadUE;
      sps.qpprime_y_zero_transform_bypass_flag := br.ReadBit <> 0;
      sps.seq_scaling_matrix_present_flag := br.ReadBit <> 0;
      if br.error then
          Exit;
      if sps.seq_scaling_matrix_present_flag then
        begin
          if chroma = 3 then
              scaling_count := 12
          else
              scaling_count := 8;
          for i := 0 to scaling_count - 1 do
            begin
              if br.ReadBit <> 0 then
                begin
                  if i < 6 then
                    begin
                      if not skip_scaling_list(br, 16) then
                          Exit;
                    end
                  else if not skip_scaling_list(br, 64) then
                      Exit;
                end;
            end;
        end;
    end
  else
      sps.chroma_format_idc := 1;

  sps.log2_max_frame_num_minus4 := br.ReadUE;
  sps.pic_order_cnt_type := br.ReadUE;
  if br.error then
      Exit;
  if sps.pic_order_cnt_type = 0 then
    begin
      sps.log2_max_pic_order_cnt_lsb_minus4 := br.ReadUE;
      if br.error then
          Exit;
    end
  else if sps.pic_order_cnt_type = 1 then
    begin
      sps.delta_pic_order_always_zero_flag := br.ReadBit <> 0;
      sps.offset_for_non_ref_pic := br.ReadSE;
      sps.offset_for_top_to_bottom_field := br.ReadSE;
      sps.num_ref_frames_in_pic_order_cnt_cycle := br.ReadUE;
      if br.error then
          Exit;
      if (sps.num_ref_frames_in_pic_order_cnt_cycle < 0) or (sps.num_ref_frames_in_pic_order_cnt_cycle > 255) then
        begin
          br.error := True;
          Exit;
        end;
      for i := 0 to sps.num_ref_frames_in_pic_order_cnt_cycle - 1 do
        begin
          br.ReadSE;
          if br.error then
              Exit;
        end;
    end;

  sps.max_num_ref_frames := br.ReadUE;
  sps.gaps_in_frame_num_value_allowed_flag := br.ReadBit <> 0;
  sps.pic_width_in_mbs_minus1 := br.ReadUE;
  sps.pic_height_in_map_units_minus1 := br.ReadUE;
  sps.frame_mbs_only_flag := br.ReadBit <> 0;
  if br.error then
      Exit;
  if not sps.frame_mbs_only_flag then
      sps.mb_adaptive_frame_field_flag := br.ReadBit <> 0;
  sps.direct_8x8_inference_flag := br.ReadBit <> 0;
  sps.frame_cropping_flag := br.ReadBit <> 0;
  if sps.frame_cropping_flag then
    begin
      sps.crop_left := br.ReadUE;
      sps.crop_right := br.ReadUE;
      sps.crop_top := br.ReadUE;
      sps.crop_bottom := br.ReadUE;
      if br.error then
          Exit;
    end;
  sps.vui_parameters_present_flag := br.ReadBit <> 0;
  if br.error then
      Exit;
  if sps.vui_parameters_present_flag then
    begin
      if br.ReadBit <> 0 then
        begin
          aspect_idc := br.ReadBits(8);
          if aspect_idc = 255 then
            begin
              sar_w := br.ReadBits(16);
              sar_h := br.ReadBits(16);
            end;
        end;
      if br.ReadBit <> 0 then
          br.ReadBit;
      if br.ReadBit <> 0 then
        begin
          br.ReadBits(3);
          br.ReadBit;
          if br.ReadBit <> 0 then
              br.ReadBits(24);
        end;
      if br.ReadBit <> 0 then
        begin
          br.ReadUE;
          br.ReadUE;
        end;
      if br.error then
          Exit;
      if br.ReadBit <> 0 then
        begin
          sps.vui_num_units_in_tick := br.ReadBits(32);
          sps.vui_time_scale := br.ReadBits(32);
          sps.vui_fixed_frame_rate_flag := br.ReadBit <> 0;
          if br.error then
              Exit;
          sps.vui_valid := (sps.vui_num_units_in_tick > 0) and (sps.vui_time_scale > 0);
        end;
      if br.ReadBit <> 0 then
        begin
          cpb_cnt_minus1 := br.ReadUE;
          if br.error then
              Exit;
          if (cpb_cnt_minus1 < 0) or (cpb_cnt_minus1 > 31) then
            begin
              br.error := True;
              Exit;
            end;
          if not skip_hrd_parameters(br, cpb_cnt_minus1) then
              Exit;
        end;
      if br.ReadBit <> 0 then
        begin
          cpb_cnt_minus1 := br.ReadUE;
          if br.error then
              Exit;
          if (cpb_cnt_minus1 < 0) or (cpb_cnt_minus1 > 31) then
            begin
              br.error := True;
              Exit;
            end;
          if not skip_hrd_parameters(br, cpb_cnt_minus1) then
              Exit;
        end;
      if br.error then
          Exit;
    end;

  if (sps.chroma_format_idc <> 1) or sps.separate_colour_plane_flag then
    begin
      dec_param_error := 'sps: only 4:2:0 chroma format is supported';
      Exit;
    end;
  if (sps.bit_depth_luma_minus8 <> 0) or (sps.bit_depth_chroma_minus8 <> 0) then
    begin
      dec_param_error := 'sps: only 8 bit samples are supported';
      Exit;
    end;
  if sps.qpprime_y_zero_transform_bypass_flag then
    begin
      dec_param_error := 'sps: transform bypass is not supported';
      Exit;
    end;
  if not sps.frame_mbs_only_flag then
    begin
      dec_param_error := 'sps: interlaced streams are not supported';
      Exit;
    end;
  if (sps.log2_max_frame_num_minus4 < 0) or (sps.log2_max_frame_num_minus4 > 12) then
    begin
      dec_param_error := 'sps: invalid log2_max_frame_num_minus4';
      Exit;
    end;
  if (sps.pic_order_cnt_type < 0) or (sps.pic_order_cnt_type > 2) then
    begin
      dec_param_error := 'sps: invalid pic_order_cnt_type';
      Exit;
    end;
  if (sps.pic_width_in_mbs_minus1 < 0) or (sps.pic_height_in_map_units_minus1 < 0) then
    begin
      dec_param_error := 'sps: invalid picture size';
      Exit;
    end;
  if sps.max_num_ref_frames > 16 then
    begin
      dec_param_error := 'sps: invalid num_ref_frames';
      Exit;
    end;

  sps.mb_width := sps.pic_width_in_mbs_minus1 + 1;
  sps.mb_height := sps.pic_height_in_map_units_minus1 + 1;
  sps.coded_width := sps.mb_width * 16;
  sps.coded_height := sps.mb_height * 16;
  sps.max_frame_num := 1 shl (sps.log2_max_frame_num_minus4 + 4);
  sps.poc_lsb_bits := sps.log2_max_pic_order_cnt_lsb_minus4 + 4;

  sps.display_width := sps.coded_width - (sps.crop_left + sps.crop_right) * 2;
  sps.display_height := sps.coded_height - (sps.crop_top + sps.crop_bottom) * 2;
  if (sps.display_width <= 0) or (sps.display_height <= 0) then
    begin
      dec_param_error := 'sps: invalid cropping';
      Exit;
    end;

  sps.valid := True;
  Result := True;
end;

function dec_parse_pps(var br: TH264RBSPBitReader; var pps: TH264PPS): Boolean;
var
  i, num_slice_groups: Int32;
  more: Boolean;
begin
  Result := False;
  dec_pps_reset(pps);

  pps.pps_id := br.ReadUE;
  pps.sps_id := br.ReadUE;
  pps.entropy_coding_mode_flag := br.ReadBit <> 0;
  pps.bottom_field_pic_order_in_frame_present_flag := br.ReadBit <> 0;
  num_slice_groups := br.ReadUE;
  if br.error then
      Exit;
  pps.num_slice_groups_minus1 := num_slice_groups;
  if num_slice_groups > 0 then
    begin
      dec_param_error := 'pps: slice groups are not supported';
      Exit;
    end;
  pps.num_ref_idx_l0_default_active_minus1 := br.ReadUE;
  pps.num_ref_idx_l1_default_active_minus1 := br.ReadUE;
  pps.weighted_pred_flag := br.ReadBit <> 0;
  pps.weighted_bipred_idc := br.ReadBits(2);
  pps.pic_init_qp_minus26 := br.ReadSE;
  pps.pic_init_qs_minus26 := br.ReadSE;
  pps.chroma_qp_index_offset := br.ReadSE;
  pps.deblocking_filter_control_present_flag := br.ReadBit <> 0;
  pps.constrained_intra_pred_flag := br.ReadBit <> 0;
  pps.redundant_pic_cnt_present_flag := br.ReadBit <> 0;
  if br.error then
      Exit;

  more := rbsp_more_data(br);
  if more then
    begin
      pps.transform_8x8_mode_flag := br.ReadBit <> 0;
      pps.pic_scaling_matrix_present_flag := br.ReadBit <> 0;
      if br.error then
          Exit;
      if pps.pic_scaling_matrix_present_flag then
        begin
          for i := 0 to 5 do
            begin
              if br.ReadBit <> 0 then
                begin
                  if not skip_scaling_list(br, 16) then
                      Exit;
                end;
            end;
          if pps.transform_8x8_mode_flag then
            for i := 0 to 1 do
              begin
                if br.ReadBit <> 0 then
                  begin
                    if not skip_scaling_list(br, 64) then
                        Exit;
                  end;
              end;
        end;
      pps.second_chroma_qp_index_offset := br.ReadSE;
      if br.error then
          Exit;
    end
  else
      pps.second_chroma_qp_index_offset := pps.chroma_qp_index_offset;

  if pps.entropy_coding_mode_flag then
    begin
      dec_param_error := 'pps: CABAC is not supported';
      Exit;
    end;
  if pps.num_ref_idx_l0_default_active_minus1 < 0 then
    begin
      dec_param_error := 'pps: invalid num_ref_idx_l0_default_active_minus1';
      Exit;
    end;
  if pps.num_ref_idx_l0_default_active_minus1 > 15 then
    begin
      dec_param_error := 'pps: invalid num_ref_idx_l0_default_active_minus1';
      Exit;
    end;
  if pps.weighted_pred_flag or (pps.weighted_bipred_idc <> 0) then
    begin
      dec_param_error := 'pps: weighted prediction is not supported';
      Exit;
    end;
  if pps.transform_8x8_mode_flag then
    begin
      dec_param_error := 'pps: 8x8 transform is not supported';
      Exit;
    end;
  pps.valid := True;
  Result := True;
end;

function dec_parse_slice_header(var br: TH264RBSPBitReader; const sps: TH264SPS; const pps: TH264PPS;
  const nal_ref_idc, nal_unit_type: Int32; var sh: TH264SliceHeader): Boolean;
var
  st: Int32;
begin
  Result := False;
  dec_slice_header_reset(sh);
  sh.nal_ref_idc := nal_ref_idc;
  sh.nal_unit_type := nal_unit_type;
  sh.is_idr := nal_unit_type = NAL_TYPE_IDR;

  sh.first_mb_in_slice := br.ReadUE;
  st := br.ReadUE;
  sh.slice_type_raw := st;
  if br.error then
      Exit;
  if (st < 0) or (st > 9) then
    begin
      dec_param_error := 'slice: invalid slice_type';
      Exit;
    end;
  if st > 4 then
      st := st - 5;
  sh.slice_type := st;
  sh.is_i_slice := st = 2;
  sh.is_p_slice := st = 0;
  sh.is_b_slice := st = 1;

  sh.pps_id := br.ReadUE;
  if br.error then
      Exit;
  sh.frame_num := br.ReadBits(sps.log2_max_frame_num_minus4 + 4);
  if not sps.frame_mbs_only_flag then
    begin
      sh.field_pic_flag := br.ReadBit <> 0;
      if sh.field_pic_flag then
          sh.bottom_field_flag := br.ReadBit <> 0;
    end;
  if sh.is_idr then
      sh.idr_pic_id := br.ReadUE;
  if sps.pic_order_cnt_type = 0 then
    begin
      sh.pic_order_cnt_lsb := br.ReadBits(sps.poc_lsb_bits);
      if pps.bottom_field_pic_order_in_frame_present_flag and not sh.field_pic_flag then
          sh.delta_pic_order_cnt_bottom := br.ReadSE;
    end
  else if sps.pic_order_cnt_type = 1 then
    begin
      if not sps.delta_pic_order_always_zero_flag then
        begin
          sh.delta_pic_order_cnt_0 := br.ReadSE;
          if pps.bottom_field_pic_order_in_frame_present_flag and not sh.field_pic_flag then
              sh.delta_pic_order_cnt_1 := br.ReadSE;
        end;
    end;
  if pps.redundant_pic_cnt_present_flag then
      sh.redundant_pic_cnt := br.ReadUE;
  if sh.is_b_slice then
      sh.direct_spatial_mv_pred_flag := br.ReadBit <> 0;
  if sh.is_p_slice or sh.is_b_slice then
    begin
      sh.num_ref_idx_active_override_flag := br.ReadBit <> 0;
      if sh.num_ref_idx_active_override_flag then
        begin
          sh.num_ref_idx_l0_active_minus1 := br.ReadUE;
          if sh.is_b_slice then
              sh.num_ref_idx_l1_active_minus1 := br.ReadUE;
        end
      else
        begin
          sh.num_ref_idx_l0_active_minus1 := pps.num_ref_idx_l0_default_active_minus1;
          sh.num_ref_idx_l1_active_minus1 := pps.num_ref_idx_l1_default_active_minus1;
        end;
    end;
  if br.error then
      Exit;

  if not sh.is_i_slice then
    begin
      sh.ref_pic_list_modification_flag_l0 := br.ReadBit <> 0;
      if sh.ref_pic_list_modification_flag_l0 then
        begin
          dec_param_error := 'slice: ref_pic_list_modification is not supported';
          Exit;
        end;
      if sh.is_b_slice then
        begin
          sh.ref_pic_list_modification_flag_l1 := br.ReadBit <> 0;
          if sh.ref_pic_list_modification_flag_l1 then
            begin
              dec_param_error := 'slice: ref_pic_list_modification is not supported';
              Exit;
            end;
        end;
    end;

  if nal_ref_idc <> 0 then
    begin
      if sh.is_idr then
        begin
          sh.no_output_of_prior_pics_flag := br.ReadBit <> 0;
          sh.long_term_reference_flag := br.ReadBit <> 0;
          if sh.long_term_reference_flag then
            begin
              dec_param_error := 'slice: long term reference is not supported';
              Exit;
            end;
        end
      else
        begin
          sh.adaptive_ref_pic_marking_mode_flag := br.ReadBit <> 0;
          if sh.adaptive_ref_pic_marking_mode_flag then
            begin
              dec_param_error := 'slice: adaptive ref pic marking (MMCO) is not supported';
              Exit;
            end;
        end;
    end;

  if pps.entropy_coding_mode_flag and not sh.is_i_slice then
      sh.cabac_init_idc := br.ReadUE;

  sh.slice_qp_delta := br.ReadSE;
  if sh.slice_type = 3 then
      sh.slice_qs_delta := br.ReadSE;
  if br.error then
      Exit;

  if pps.deblocking_filter_control_present_flag then
    begin
      sh.disable_deblocking_filter_idc := br.ReadUE;
      if br.error then
          Exit;
      if (sh.disable_deblocking_filter_idc < 0) or (sh.disable_deblocking_filter_idc > 2) then
        begin
          dec_param_error := 'slice: invalid disable_deblocking_filter_idc';
          Exit;
        end;
      if sh.disable_deblocking_filter_idc <> 1 then
        begin
          sh.slice_alpha_c0_offset_div2 := br.ReadSE;
          sh.slice_beta_offset_div2 := br.ReadSE;
          if br.error then
              Exit;
        end;
    end
  else
      sh.disable_deblocking_filter_idc := 0;

  sh.slice_qp := 26 + pps.pic_init_qp_minus26 + sh.slice_qp_delta;
  if (sh.slice_qp < 0) or (sh.slice_qp > 51) then
    begin
      dec_param_error := 'slice: slice_qp out of range';
      Exit;
    end;

  if pps.num_slice_groups_minus1 <> 0 then
    begin
      dec_param_error := 'slice: slice groups are not supported';
      Exit;
    end;

  sh.valid := True;
  Result := True;
end;

end.
