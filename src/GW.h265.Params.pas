unit GW.h265.Params;
{ H.265/HEVC parameter sets (VPS/SPS/PPS) and slice header: writing and parsing }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Math, Z.Core, GW.h265.Types, GW.h265.Tables, GW.h265.BitStream;

const
  NAL_TRAIL_N     = 0;
  NAL_TRAIL_R     = 1;
  NAL_TSA_N       = 2;
  NAL_TSA_R       = 3;
  NAL_STSA_N      = 4;
  NAL_STSA_R      = 5;
  NAL_RADL_N      = 6;
  NAL_RADL_R      = 7;
  NAL_RASL_N      = 8;
  NAL_RASL_R      = 9;
  NAL_BLA_W_LP    = 16;
  NAL_BLA_W_RADL  = 17;
  NAL_BLA_N_LP    = 18;
  NAL_IDR_W_RADL  = 19;
  NAL_IDR_N_LP    = 20;
  NAL_CRA_NUT     = 21;
  NAL_VPS         = 32;
  NAL_SPS         = 33;
  NAL_PPS         = 34;

  SLICE_B = 0;
  SLICE_P = 1;
  SLICE_I = 2;

type
  TRefPicSet = record
    InterRpsPrediction: Boolean;
    NumNegativePics: Integer;
    NumPositivePics: Integer;
    DeltaPocS0: array[0..15] of Integer;
    DeltaPocS1: array[0..15] of Integer;
    UsedS0: array[0..15] of Boolean;
    UsedS1: array[0..15] of Boolean;
    NumDeltaPocs: Integer;
  end;

  TSpsInfo = record
    Valid: Boolean;
    VpsId: Integer;
    MaxSubLayersMinus1: Integer;
    ChromaFormatIdc: Integer;
    SeparateColourPlane: Boolean;
    Width, Height: Integer;
    BitDepthLuma, BitDepthChroma: Integer;
    Log2MaxPocLsb: Integer;
    Log2MinCbSize: Integer;
    Log2DiffMaxMinCb: Integer;
    Log2CtbSize: Integer;
    Log2MinCuSize: Integer;
    Log2MaxCuSize: Integer;
    MaxCuDepth: Integer;
    Log2MinTbSize: Integer;
    Log2DiffMaxMinTb: Integer;
    Log2MaxTuSize: Integer;
    Log2MinTuSize: Integer;
    MaxTransformHierarchyDepthInter: Integer;
    MaxTransformHierarchyDepthIntra: Integer;
    ScalingListEnabled: Boolean;
    AmpEnabled: Boolean;
    SaoEnabled: Boolean;
    PcmEnabled: Boolean;
    NumShortTermRefPicSets: Integer;
    Rps: array[0..63] of TRefPicSet;
    LongTermRefPicsPresent: Boolean;
    TemporalMvpEnabled: Boolean;
    StrongIntraSmoothing: Boolean;
    { Minimal HEVC VUI: this subset writes and parses the timing block only.
      In HEVC the frame rate is vui_time_scale / vui_num_units_in_tick (unlike
      the H.264 field-tick doubling convention). }
    VuiTimingPresent: Boolean;
    NumUnitsInTick: Int64;
    TimeScale: Int64;
  end;

  TPpsInfo = record
    Valid: Boolean;
    PpsId: Integer;
    SpsId: Integer;
    DependentSliceSegmentsEnabled: Boolean;
    OutputFlagPresent: Boolean;
    NumExtraSliceHeaderBits: Integer;
    SignDataHidingEnabled: Boolean;
    CabacInitPresent: Boolean;
    NumRefIdxL0DefaultActive: Integer;
    NumRefIdxL1DefaultActive: Integer;
    InitQpMinus26: Integer;
    ConstrainedIntraPred: Boolean;
    TransformSkipEnabled: Boolean;
    CuQpDeltaEnabled: Boolean;
    DiffCuQpDeltaDepth: Integer;
    CbQpOffset: Integer;
    CrQpOffset: Integer;
    SliceChromaQpOffsetsPresent: Boolean;
    WeightedPred: Boolean;
    WeightedBipred: Boolean;
    TransquantBypassEnabled: Boolean;
    TilesEnabled: Boolean;
    EntropyCodingSyncEnabled: Boolean;
    LoopFilterAcrossSlicesEnabled: Boolean;
    DeblockingFilterControlPresent: Boolean;
    DeblockingFilterOverrideEnabled: Boolean;
    DeblockingFilterDisabled: Boolean;
    BetaOffsetDiv2: Integer;
    TcOffsetDiv2: Integer;
    ScalingListDataPresent: Boolean;
    ListsModificationPresent: Boolean;
    Log2ParallelMergeLevelMinus2: Integer;
    SliceSegmentHeaderExtensionPresent: Boolean;
  end;

  TSliceHeader = record
    FirstSliceInPic: Boolean;
    DependentSliceSegment: Boolean;
    NoOutputOfPriorPics: Boolean;
    PpsId: Integer;
    SliceAddress: Integer;
    SliceType: Integer;       // 0=B 1=P 2=I
    PicOrderCntLsb: Integer;
    ShortTermRefPicSetSpsFlag: Boolean;
    ShortTermRefPicSetIdx: Integer;
    NumRefIdxActiveOverrideFlag: Boolean;
    NumRefIdxL0Active: Integer;
    NumRefIdxL1Active: Integer;
    FiveMinusMaxNumMergeCand: Integer;
    MaxNumMergeCand: Integer;
    SliceQpDelta: Integer;
    SliceQp: Integer;
    SliceCbQpOffset: Integer;
    SliceCrQpOffset: Integer;
    PicOutputFlag: Boolean;
    SliceDeblockingDisabled: Boolean;
    SliceLoopFilterAcrossSlices: Boolean;
    NumEntryPointOffsets: Integer;
    BetaOffsetDiv2: Integer;
    TcOffsetDiv2: Integer;
    TemporalMvpEnabled: Boolean;
    SaoLuma: Boolean;
    SaoChroma: Boolean;
    CabacInitFlag: Boolean;
  end;

procedure DefaultSPS(var sps: TSpsInfo; w, h: Integer);
procedure DefaultPPS(var pps: TPpsInfo);

procedure WriteVPS(w: TBitWriter; const sps: TSpsInfo);
procedure WriteSPS(w: TBitWriter; const sps: TSpsInfo);
procedure WritePPS(w: TBitWriter; const pps: TPpsInfo);
procedure WriteSliceHeader(w: TBitWriter; const sps: TSpsInfo; const pps: TPpsInfo;
  const sh: TSliceHeader; nalType: Integer);
procedure ByteAlignHeader(w: TBitWriter);

procedure ParseSPS(r: TBitReader; var sps: TSpsInfo);
procedure ParsePPS(r: TBitReader; var pps: TPpsInfo; const sps: TSpsInfo);
procedure ParseSliceHeader(r: TBitReader; const sps: TSpsInfo; const pps: TPpsInfo;
  nalType: Integer; var sh: TSliceHeader);

function QpToChromaQp(qp: Integer): Integer;

{ Length in bits of slice_segment_address: Ceil(Log2(PicSizeInCtbsY)). Fixed
  length (not ue(v)); FFmpeg's hevc decoder reads get_bits of this many bits
  for every slice segment that does not start the picture. }
function SliceAddressBits(const sps: TSpsInfo): Integer;

implementation

procedure WritePTL(w: TBitWriter);
var
  i: Integer;
begin
  w.WriteBits(0, 2);      // profile_space
  w.WriteBit(0);          // tier_flag
  w.WriteBits(1, 5);      // profile_idc = Main
  for i := 0 to 31 do
    if i = 1 then w.WriteBit(1) else w.WriteBit(0);   // compat: Main
  w.WriteBit(1);          // progressive_source
  w.WriteBit(0);          // interlaced_source
  w.WriteBit(0);          // non_packed_constraint
  w.WriteBit(1);          // frame_only_constraint
  for i := 0 to 42 do w.WriteBit(0);  // 43 bits constraint/reserved
  w.WriteBit(0);          // inbld_flag
  w.WriteBits(120, 8);    // level_idc = 4.0
end;

procedure DefaultSPS(var sps: TSpsInfo; w, h: Integer);
begin
  FillChar(sps, SizeOf(sps), 0);
  sps.Valid := True;
  sps.VpsId := 0;
  sps.MaxSubLayersMinus1 := 0;
  sps.ChromaFormatIdc := 1;
  sps.Width := w;
  sps.Height := h;
  sps.BitDepthLuma := 8;
  sps.BitDepthChroma := 8;
  sps.Log2MaxPocLsb := 8;
  sps.Log2MinCbSize := 3;
  sps.Log2DiffMaxMinCb := 1;
  sps.Log2CtbSize := 4;
  sps.Log2MinCuSize := 3;
  sps.Log2MaxCuSize := 4;
  sps.MaxCuDepth := 1;
  sps.Log2MinTbSize := 2;
  sps.Log2DiffMaxMinTb := 2;
  sps.Log2MaxTuSize := 4;
  sps.Log2MinTuSize := 2;
  sps.MaxTransformHierarchyDepthInter := 0;
  sps.MaxTransformHierarchyDepthIntra := 0;
  sps.AmpEnabled := False;
  sps.SaoEnabled := False;
  sps.PcmEnabled := False;
  sps.VuiTimingPresent := False;
  sps.NumUnitsInTick := 1;
  sps.TimeScale := 25;
  sps.NumShortTermRefPicSets := 1;
  sps.Rps[0].NumNegativePics := 1;
  sps.Rps[0].NumPositivePics := 0;
  sps.Rps[0].DeltaPocS0[0] := -1;
  sps.Rps[0].UsedS0[0] := True;
  sps.Rps[0].NumDeltaPocs := 1;
end;

procedure DefaultPPS(var pps: TPpsInfo);
begin
  FillChar(pps, SizeOf(pps), 0);
  pps.Valid := True;
  pps.PpsId := 0;
  pps.SpsId := 0;
  pps.NumRefIdxL0DefaultActive := 1;
  pps.NumRefIdxL1DefaultActive := 1;
  pps.LoopFilterAcrossSlicesEnabled := True;
  pps.DeblockingFilterControlPresent := True;
  pps.DeblockingFilterDisabled := True;
end;

procedure WriteVPS(w: TBitWriter; const sps: TSpsInfo);
begin
  w.WriteBits(0, 4);
  w.WriteBit(1);
  w.WriteBit(1);
  w.WriteBits(0, 6);
  w.WriteBits(sps.MaxSubLayersMinus1, 3);
  w.WriteBit(1);
  w.WriteBits($FFFF, 16);
  WritePTL(w);
  w.WriteBit(1);
  w.WriteUE(1);
  w.WriteUE(0);
  w.WriteUE(0);
  w.WriteBits(0, 6);
  w.WriteUE(0);
  w.WriteBit(0);
  w.WriteBit(0);
end;

procedure WriteSPS(w: TBitWriter; const sps: TSpsInfo);
begin
  w.WriteBits(sps.VpsId, 4);
  w.WriteBits(sps.MaxSubLayersMinus1, 3);
  w.WriteBit(1);
  WritePTL(w);
  w.WriteUE(0);
  w.WriteUE(sps.ChromaFormatIdc);
  if sps.ChromaFormatIdc = 3 then w.WriteBit(0);
  w.WriteUE(sps.Width);
  w.WriteUE(sps.Height);
  w.WriteBit(0);
  w.WriteUE(sps.BitDepthLuma - 8);
  w.WriteUE(sps.BitDepthChroma - 8);
  w.WriteUE(sps.Log2MaxPocLsb - 4);
  w.WriteBit(1);
  w.WriteUE(1);
  w.WriteUE(0);
  w.WriteUE(0);
  w.WriteUE(sps.Log2MinCbSize - 3);
  w.WriteUE(sps.Log2DiffMaxMinCb);
  w.WriteUE(sps.Log2MinTbSize - 2);
  w.WriteUE(sps.Log2DiffMaxMinTb);
  w.WriteUE(sps.MaxTransformHierarchyDepthInter);
  w.WriteUE(sps.MaxTransformHierarchyDepthIntra);
  w.WriteBit(0);   // scaling_list_enabled
  w.WriteBit(Ord(sps.AmpEnabled));
  w.WriteBit(Ord(sps.SaoEnabled));
  w.WriteBit(0);   // pcm_enabled (outside this encoder subset)
  w.WriteUE(sps.NumShortTermRefPicSets);
  if sps.NumShortTermRefPicSets > 0 then
  begin
    w.WriteUE(sps.Rps[0].NumNegativePics);
    w.WriteUE(sps.Rps[0].NumPositivePics);
    if sps.Rps[0].NumNegativePics > 0 then
    begin
      w.WriteUE(-sps.Rps[0].DeltaPocS0[0] - 1);
      w.WriteBit(1);
    end;
  end;
  w.WriteBit(0);   // long_term_ref_pics_present
  w.WriteBit(Ord(sps.TemporalMvpEnabled));
  w.WriteBit(Ord(sps.StrongIntraSmoothing));
  { Minimal HEVC VUI. Only the timing info block is emitted; all optional
    display/colour/HRD blocks stay off so the parser stays small while the SPS
    still carries a proper time_scale / num_units_in_tick frame rate. }
  w.WriteBit(Ord(sps.VuiTimingPresent));  // vui_parameters_present_flag
  if sps.VuiTimingPresent then
  begin
    w.WriteBit(0);   // aspect_ratio_info_present_flag
    w.WriteBit(0);   // overscan_info_present_flag
    w.WriteBit(0);   // video_signal_type_present_flag
    w.WriteBit(0);   // chroma_loc_info_present_flag
    w.WriteBit(0);   // neutral_chroma_indication_flag
    w.WriteBit(0);   // field_seq_flag
    w.WriteBit(0);   // frame_field_info_present_flag
    w.WriteBit(0);   // default_display_window_flag
    w.WriteBit(1);   // vui_timing_info_present_flag
    w.WriteBits64(sps.NumUnitsInTick, 32);
    w.WriteBits64(sps.TimeScale, 32);
    w.WriteBit(0);   // vui_poc_proportional_to_timing_flag
    w.WriteBit(0);   // vui_hrd_parameters_present_flag
    w.WriteBit(0);   // bitstream_restriction_flag
  end;
  w.WriteBit(0);   // sps_extension_present
end;

procedure WritePPS(w: TBitWriter; const pps: TPpsInfo);
begin
  w.WriteUE(pps.PpsId);
  w.WriteUE(pps.SpsId);
  w.WriteBit(0);
  w.WriteBit(0);
  w.WriteBits(0, 3);
  w.WriteBit(0);
  w.WriteBit(0);
  w.WriteUE(pps.NumRefIdxL0DefaultActive - 1);
  w.WriteUE(pps.NumRefIdxL1DefaultActive - 1);
  w.WriteSE(pps.InitQpMinus26);
  w.WriteBit(0);
  w.WriteBit(0);
  w.WriteBit(0);
  w.WriteSE(pps.CbQpOffset);
  w.WriteSE(pps.CrQpOffset);
  w.WriteBit(0);
  w.WriteBit(0);
  w.WriteBit(0);
  w.WriteBit(0);
  w.WriteBit(0);
  w.WriteBit(0);
  w.WriteBit(Ord(pps.LoopFilterAcrossSlicesEnabled));
  w.WriteBit(Ord(pps.DeblockingFilterControlPresent));
  if pps.DeblockingFilterControlPresent then
  begin
    w.WriteBit(Ord(pps.DeblockingFilterOverrideEnabled));
    w.WriteBit(Ord(pps.DeblockingFilterDisabled));
    { pps_beta_offset_div2 and pps_tc_offset_div2 exist only when the filter is
      enabled; writing them unconditionally shifts every following field. }
    if not pps.DeblockingFilterDisabled then
    begin
      w.WriteSE(pps.BetaOffsetDiv2);
      w.WriteSE(pps.TcOffsetDiv2);
    end;
  end;
  w.WriteBit(Ord(pps.ScalingListDataPresent));
  w.WriteBit(Ord(pps.ListsModificationPresent));
  w.WriteUE(pps.Log2ParallelMergeLevelMinus2);
  w.WriteBit(Ord(pps.SliceSegmentHeaderExtensionPresent));
  w.WriteBit(0);   // pps_extension_present_flag
end;

function SliceAddressBits(const sps: TSpsInfo): Integer;
var
  ctbSize, cols, rows, n: Integer;
begin
  ctbSize := 1 shl sps.Log2CtbSize;
  cols := (sps.Width + ctbSize - 1) div ctbSize;
  rows := (sps.Height + ctbSize - 1) div ctbSize;
  n := cols * rows;
  Result := 0;
  while (1 shl Result) < n do Inc(Result);
end;

procedure WriteSliceHeader(w: TBitWriter; const sps: TSpsInfo; const pps: TPpsInfo;
  const sh: TSliceHeader; nalType: Integer);
var
  qp: Integer;
begin
  w.WriteBit(Ord(sh.FirstSliceInPic));   // first_slice_segment_in_pic_flag
  if (nalType >= NAL_BLA_W_LP) and (nalType <= NAL_CRA_NUT) then
    w.WriteBit(Ord(sh.NoOutputOfPriorPics)); // no_output_of_prior_pics_flag
  { The reference decoder reads these as ue(v) (get_ue_golomb_long in
    hls_slice_header), so the exponential Golomb form is what it expects even
    though the specification words them as fixed length fields. }
  w.WriteUE(sh.PpsId);      // slice_pic_parameter_set_id
  { Slice segments of the same picture: optional dependent flag, then the
    fixed length slice_segment_address (CTB raster order). }
  if not sh.FirstSliceInPic then
  begin
    if pps.DependentSliceSegmentsEnabled then
      w.WriteBit(Ord(sh.DependentSliceSegment));
    w.WriteBits(sh.SliceAddress, SliceAddressBits(sps));
  end;
  w.WriteUE(sh.SliceType);  // slice_type
  if (nalType <> NAL_IDR_W_RADL) and (nalType <> NAL_IDR_N_LP) then
  begin
    w.WriteBits(sh.PicOrderCntLsb, sps.Log2MaxPocLsb);
    w.WriteBit(1);   // short_term_ref_pic_set_sps_flag
    if sps.NumShortTermRefPicSets > 1 then
      w.WriteBits(sh.ShortTermRefPicSetIdx, Ceil(Log2(sps.NumShortTermRefPicSets)));
    if sps.TemporalMvpEnabled then
      w.WriteBit(0);
    if sps.SaoEnabled then
    begin
      w.WriteBit(0);
      w.WriteBit(0);
    end;
  end;
  if sh.SliceType <> SLICE_I then
  begin
    w.WriteBit(0);  // num_ref_idx_active_override_flag
    w.WriteUE(sh.FiveMinusMaxNumMergeCand);
  end;
  qp := sh.SliceQp - 26 - pps.InitQpMinus26;
  w.WriteSE(qp);
  if pps.SliceChromaQpOffsetsPresent then
  begin
    w.WriteSE(sh.SliceCbQpOffset);
    w.WriteSE(sh.SliceCrQpOffset);
  end;
  if pps.DeblockingFilterControlPresent and pps.DeblockingFilterOverrideEnabled then
    w.WriteBit(0);   // deblocking_filter_override_flag stays off
  { FFmpeg reads this bit only when the sequence enables the loop filter and
    either SAO is active or deblocking is enabled for the slice. Writing it
    unconditionally would add a stray header bit. }
  if pps.LoopFilterAcrossSlicesEnabled and
     (sh.SaoLuma or sh.SaoChroma or (not pps.DeblockingFilterDisabled)) then
    w.WriteBit(Ord(sh.SliceLoopFilterAcrossSlices));
end;

procedure ByteAlignHeader(w: TBitWriter);
begin
  w.WriteBit(1);
  while (w.BitsWritten and 7) <> 0 do w.WriteBit(0);
end;

{ ---------- Parsing ---------- }

procedure ParsePTL(r: TBitReader);
var
  profileIdc, i: Integer;
  compat: array[0..31] of Boolean;
  need34, need33, need35, need43: Boolean;
begin
  r.ReadBits(2);
  r.ReadBit;
  profileIdc := r.ReadBits(5);
  for i := 0 to 31 do
    compat[i] := r.ReadBit <> 0;
  r.ReadBit; r.ReadBit; r.ReadBit; r.ReadBit;

  for i := 0 to 31 do
    if compat[i] then
    begin
      if (i = 4) or (i = 5) or (i = 6) or (i = 7) or (i = 8) or (i = 9) or (i = 10) then
      begin
      end;
    end;

  need33 := (profileIdc = 4) or (profileIdc = 5) or (profileIdc = 9) or (profileIdc = 10);
  need34 := (profileIdc = 4) or (profileIdc = 5) or (profileIdc = 6) or (profileIdc = 7) or
            (profileIdc = 8) or (profileIdc = 9) or (profileIdc = 10);
  need35 := profileIdc = 2;
  need43 := not need34 and not need35;

  { Every profile branch consumes exactly 43 constraint/reserved bits before
    general_inbld_flag: 10 + 33 for the extended profiles (4..10), 8 + 35 for
    Main 10 (profile 2) and a flat 43 for Main. The previous code used
    10 + 1 + 33 = 44 in the extended branch, i.e. one bit too many, which
    shifted every following SPS field: pic_height_in_luma_samples decoded as 2
    instead of 32 and log2_ctb_size as 5 instead of 4. }
  if need34 then
  begin
    r.ReadBits(10);
    r.ReadBits(33);
  end
  else if need35 then
  begin
    r.ReadBits(8);
    r.ReadBits(35);
  end
  else
    r.ReadBits(43);

  r.ReadBit; // inbld
  r.ReadBits(8); // level_idc
  if GetEnvironmentVariable('H265_PS_TRACE') <> '' then
    WriteLn('PTLEND pos=', r.Position, ' idc=', profileIdc, ' n34=', need34, ' n33=', need33);
end;

procedure ParseSPS(r: TBitReader; var sps: TSpsInfo);
var
  i, j, numNeg, numPos, v: Integer;
  flag: Boolean;
begin
  FillChar(sps, SizeOf(sps), 0);
  sps.VpsId := r.ReadBits(4);
  sps.MaxSubLayersMinus1 := r.ReadBits(3);
  r.ReadBit;
  ParsePTL(r);
  r.ReadUE; // sps id
  if GetEnvironmentVariable('H265_PS_TRACE') <> '' then
    WriteLn('SPSIDEND pos=', r.Position);
  sps.ChromaFormatIdc := r.ReadUE;
  if GetEnvironmentVariable('H265_PS_TRACE') <> '' then
    WriteLn('SPSF pos=', r.Position, ' chroma=', sps.ChromaFormatIdc);
  if sps.ChromaFormatIdc = 3 then sps.SeparateColourPlane := r.ReadBit <> 0;
  sps.Width := r.ReadUE;
  sps.Height := r.ReadUE;
  if GetEnvironmentVariable('H265_PS_TRACE') <> '' then
    WriteLn('SPSF pos=', r.Position, ' w=', sps.Width, ' h=', sps.Height);
  if r.ReadBit <> 0 then
  begin
    r.ReadUE; r.ReadUE; r.ReadUE; r.ReadUE;
  end;
  sps.BitDepthLuma := r.ReadUE + 8;
  sps.BitDepthChroma := r.ReadUE + 8;
  sps.Log2MaxPocLsb := r.ReadUE + 4;
  flag := r.ReadBit <> 0;
  if flag then
  begin
    // sub_layer_ordering_info_present: parse only up to MaxSubLayersMinus1 entries
    for i := 0 to sps.MaxSubLayersMinus1 do
    begin
      r.ReadUE; r.ReadUE; r.ReadUE;
    end;
  end
  else
  begin
    r.ReadUE; r.ReadUE; r.ReadUE;
  end;
  sps.Log2MinCbSize := r.ReadUE + 3;
  sps.Log2DiffMaxMinCb := r.ReadUE;
  sps.Log2CtbSize := sps.Log2MinCbSize + sps.Log2DiffMaxMinCb;
  if GetEnvironmentVariable('H265_PS_TRACE') <> '' then
    WriteLn('SPSF pos=', r.Position, ' mincb=', sps.Log2MinCbSize, ' diffcb=', sps.Log2DiffMaxMinCb);
  sps.Log2MinCuSize := sps.Log2MinCbSize;
  sps.Log2MaxCuSize := sps.Log2CtbSize;
  sps.MaxCuDepth := sps.Log2DiffMaxMinCb;
  sps.Log2MinTbSize := r.ReadUE + 2;
  sps.Log2DiffMaxMinTb := r.ReadUE;
  sps.Log2MaxTuSize := sps.Log2MinTbSize + sps.Log2DiffMaxMinTb;
  sps.MaxTransformHierarchyDepthInter := r.ReadUE;
  sps.MaxTransformHierarchyDepthIntra := r.ReadUE;
  sps.ScalingListEnabled := r.ReadBit <> 0;
  if sps.ScalingListEnabled and (r.ReadBit <> 0) then
  begin
    // scaling_list_data: not supported
    sps.Valid := False;
    Exit;
  end;
  sps.AmpEnabled := r.ReadBit <> 0;
  sps.SaoEnabled := r.ReadBit <> 0;
  sps.PcmEnabled := r.ReadBit <> 0;
  if sps.PcmEnabled then
  begin
    r.ReadBits(4); r.ReadBits(4);
    r.ReadUE; r.ReadUE;
    r.ReadBit;
  end;
  sps.NumShortTermRefPicSets := r.ReadUE;
  if sps.NumShortTermRefPicSets > 64 then
  begin
    sps.Valid := False;
    Exit;
  end;
  for i := 0 to sps.NumShortTermRefPicSets - 1 do
  begin
    if i > 0 then
    begin
      sps.Rps[i].InterRpsPrediction := r.ReadBit <> 0;
      if sps.Rps[i].InterRpsPrediction then
      begin
        // simple profile: inter-RPS prediction is not supported
        sps.Valid := False;
        Exit;
      end;
    end;
    numNeg := r.ReadUE;
    numPos := r.ReadUE;
    if (numNeg > 16) or (numPos > 16) then
    begin
      sps.Valid := False;
      Exit;
    end;
    sps.Rps[i].NumNegativePics := numNeg;
    sps.Rps[i].NumPositivePics := numPos;
    v := 0;
    for j := 0 to numNeg - 1 do
    begin
      v := v - (r.ReadUE + 1);
      sps.Rps[i].DeltaPocS0[j] := v;
      sps.Rps[i].UsedS0[j] := r.ReadBit <> 0;
    end;
    v := 0;
    for j := 0 to numPos - 1 do
    begin
      v := v + (r.ReadUE + 1);
      sps.Rps[i].DeltaPocS1[j] := v;
      sps.Rps[i].UsedS1[j] := r.ReadBit <> 0;
    end;
    sps.Rps[i].NumDeltaPocs := numNeg + numPos;
  end;
  sps.LongTermRefPicsPresent := r.ReadBit <> 0;
  if sps.LongTermRefPicsPresent then
  begin
    v := r.ReadUE;
    for i := 0 to v - 1 do
    begin
      r.ReadBits(sps.Log2MaxPocLsb);
      r.ReadBit;
    end;
    v := r.ReadUE;
    for i := 0 to v - 1 do
    begin
      r.ReadBits(sps.Log2MaxPocLsb);
      r.ReadBit;
      r.ReadUE;
    end;
  end;
  sps.TemporalMvpEnabled := r.ReadBit <> 0;
  sps.StrongIntraSmoothing := r.ReadBit <> 0;
  if r.ReadBit <> 0 then
  begin
    { Parse the optional VUI enough to reach vui_timing_info, which carries
      the HEVC frame rate. Unsupported VUI blocks (HRD, bitstream restriction)
      reject the stream instead of silently losing sync. }
    if r.ReadBit <> 0 then
    begin
      v := r.ReadBits(8);  // aspect_ratio_idc
      if v = 255 then
      begin
        r.ReadBits(16);    // sar_width
        r.ReadBits(16);    // sar_height
      end;
    end;
    if r.ReadBit <> 0 then r.ReadBit;  // overscan_info_present + overscan_appropriate
    if r.ReadBit <> 0 then
    begin
      r.ReadBits(3);       // video_format
      r.ReadBit;           // video_full_range_flag
      if r.ReadBit <> 0 then
      begin
        r.ReadBits(8);     // colour_primaries
        r.ReadBits(8);     // transfer_characteristics
        r.ReadBits(8);     // matrix_coeffs
      end;
    end;
    if r.ReadBit <> 0 then
    begin
      r.ReadUE;            // chroma_sample_loc_type_top_field
      r.ReadUE;            // chroma_sample_loc_type_bottom_field
    end;
    r.ReadBit;             // neutral_chroma_indication_flag
    r.ReadBit;             // field_seq_flag
    r.ReadBit;             // frame_field_info_present_flag
    if r.ReadBit <> 0 then
    begin
      r.ReadUE; r.ReadUE; r.ReadUE; r.ReadUE;  // default display window
    end;
    if r.ReadBit <> 0 then
    begin
      sps.NumUnitsInTick := r.ReadBits64(32);
      sps.TimeScale := r.ReadBits64(32);
      sps.VuiTimingPresent := (sps.NumUnitsInTick > 0) and (sps.TimeScale > 0);
      if r.ReadBit <> 0 then r.ReadUE;  // vui_poc_proportional_to_timing_flag
      if r.ReadBit <> 0 then
      begin
        sps.Valid := False;  // HRD parameters are not supported
        Exit;
      end;
    end;
    if r.ReadBit <> 0 then
    begin
      sps.Valid := False;    // bitstream restriction parameters are not supported
      Exit;
    end;
  end;
  if r.ReadBit <> 0 then
  begin
    sps.Valid := False;
    Exit;
  end;
  sps.Valid := True;
end;

procedure ParsePPS(r: TBitReader; var pps: TPpsInfo; const sps: TSpsInfo);
var
  i, v: Integer;
begin
  FillChar(pps, SizeOf(pps), 0);
  pps.PpsId := r.ReadUE;
  pps.SpsId := r.ReadUE;
  pps.DependentSliceSegmentsEnabled := r.ReadBit <> 0;
  pps.OutputFlagPresent := r.ReadBit <> 0;
  pps.NumExtraSliceHeaderBits := r.ReadBits(3);
  pps.SignDataHidingEnabled := r.ReadBit <> 0;
  pps.CabacInitPresent := r.ReadBit <> 0;
  pps.NumRefIdxL0DefaultActive := r.ReadUE + 1;
  pps.NumRefIdxL1DefaultActive := r.ReadUE + 1;
  pps.InitQpMinus26 := r.ReadSE;
  pps.ConstrainedIntraPred := r.ReadBit <> 0;
  pps.TransformSkipEnabled := r.ReadBit <> 0;
  pps.CuQpDeltaEnabled := r.ReadBit <> 0;
  if pps.CuQpDeltaEnabled then pps.DiffCuQpDeltaDepth := r.ReadUE;
  pps.CbQpOffset := r.ReadSE;
  pps.CrQpOffset := r.ReadSE;
  pps.SliceChromaQpOffsetsPresent := r.ReadBit <> 0;
  pps.WeightedPred := r.ReadBit <> 0;
  pps.WeightedBipred := r.ReadBit <> 0;
  pps.TransquantBypassEnabled := r.ReadBit <> 0;
  pps.TilesEnabled := r.ReadBit <> 0;
  pps.EntropyCodingSyncEnabled := r.ReadBit <> 0;
  if pps.TilesEnabled then
  begin
    v := r.ReadUE;  // num_tile_columns_minus1
    r.ReadUE;       // num_tile_rows_minus1
    r.ReadBit;      // uniform_spacing_flag
    for i := 0 to v - 1 do r.ReadUE;
    // tiles: not supported, the row count is left unparsed
    pps.Valid := False;
    Exit;
  end;
  pps.LoopFilterAcrossSlicesEnabled := r.ReadBit <> 0;
  pps.DeblockingFilterControlPresent := r.ReadBit <> 0;
  if pps.DeblockingFilterControlPresent then
  begin
    pps.DeblockingFilterOverrideEnabled := r.ReadBit <> 0;
    pps.DeblockingFilterDisabled := r.ReadBit <> 0;
    if not pps.DeblockingFilterDisabled then
    begin
      pps.BetaOffsetDiv2 := r.ReadSE;
      pps.TcOffsetDiv2 := r.ReadSE;
    end;
  end;
  pps.ScalingListDataPresent := r.ReadBit <> 0;
  if pps.ScalingListDataPresent then
  begin
    pps.Valid := False;
    Exit;
  end;
  pps.ListsModificationPresent := r.ReadBit <> 0;
  pps.Log2ParallelMergeLevelMinus2 := r.ReadUE;
  pps.SliceSegmentHeaderExtensionPresent := r.ReadBit <> 0;
  if r.ReadBit <> 0 then
  begin
    pps.Valid := False;
    Exit;
  end;
  pps.Valid := True;
end;

procedure ParseSliceHeader(r: TBitReader; const sps: TSpsInfo; const pps: TPpsInfo;
  nalType: Integer; var sh: TSliceHeader);
var
  i, numEntry, offsetLen, extLen: Integer;
  isIdr, overrideFlag: Boolean;
begin
  FillChar(sh, SizeOf(sh), 0);
  isIdr := (nalType = NAL_IDR_W_RADL) or (nalType = NAL_IDR_N_LP);
  sh.FirstSliceInPic := r.ReadBit <> 0;
  if (nalType >= NAL_BLA_W_LP) and (nalType <= NAL_CRA_NUT) then
    sh.NoOutputOfPriorPics := r.ReadBit <> 0;
  sh.PpsId := r.ReadUE;
  if not sh.FirstSliceInPic then
  begin
    if pps.DependentSliceSegmentsEnabled then
    begin
      sh.DependentSliceSegment := r.ReadBit <> 0;
      if sh.DependentSliceSegment then
        raise Core_Exception.Create('decoder: dependent slice segments are outside this subset');
    end;
    sh.SliceAddress := r.ReadBits(SliceAddressBits(sps));
  end;
  { slice_reserved_undetermined_flag[]: one bit per extra slice header bit
    declared by the PPS. }
  for i := 0 to pps.NumExtraSliceHeaderBits - 1 do
    r.ReadBit;
  sh.SliceType := r.ReadUE;
  sh.PicOutputFlag := True;
  if pps.OutputFlagPresent then
    sh.PicOutputFlag := r.ReadBit <> 0;
  if not isIdr then
  begin
    sh.PicOrderCntLsb := r.ReadBits(sps.Log2MaxPocLsb);
    sh.ShortTermRefPicSetSpsFlag := r.ReadBit <> 0;
    sh.ShortTermRefPicSetIdx := 0;
    if sh.ShortTermRefPicSetSpsFlag and (sps.NumShortTermRefPicSets > 1) then
      sh.ShortTermRefPicSetIdx := r.ReadBits(Ceil(Log2(sps.NumShortTermRefPicSets)));
    if sps.TemporalMvpEnabled then
      sh.TemporalMvpEnabled := r.ReadBit <> 0;
  end;
  { sample_adaptive_offset_enabled_flag is signalled for every slice type,
    IDR included, so the two bins belong outside the POC branch. }
  if sps.SaoEnabled then
  begin
    sh.SaoLuma := r.ReadBit <> 0;
    if sps.ChromaFormatIdc <> 0 then
      sh.SaoChroma := r.ReadBit <> 0;
  end;
  if pps.CabacInitPresent and (sh.SliceType <> SLICE_I) then
    sh.CabacInitFlag := r.ReadBit <> 0;
  if sh.SliceType <> SLICE_I then
  begin
    sh.NumRefIdxActiveOverrideFlag := r.ReadBit <> 0;
    if sh.NumRefIdxActiveOverrideFlag then
    begin
      sh.NumRefIdxL0Active := r.ReadUE + 1;
      if sh.SliceType = SLICE_B then sh.NumRefIdxL1Active := r.ReadUE + 1;
    end
    else
    begin
      sh.NumRefIdxL0Active := pps.NumRefIdxL0DefaultActive;
      sh.NumRefIdxL1Active := pps.NumRefIdxL1DefaultActive;
    end;
    sh.FiveMinusMaxNumMergeCand := r.ReadUE;
    sh.MaxNumMergeCand := 5 - sh.FiveMinusMaxNumMergeCand;
  end
  else
  begin
    sh.NumRefIdxL0Active := 0;
    sh.MaxNumMergeCand := 0;
  end;
  sh.SliceQpDelta := r.ReadSE;
  sh.SliceQp := 26 + pps.InitQpMinus26 + sh.SliceQpDelta;
  if pps.SliceChromaQpOffsetsPresent then
  begin
    sh.SliceCbQpOffset := r.ReadSE;
    sh.SliceCrQpOffset := r.ReadSE;
  end;
  if pps.DeblockingFilterControlPresent then
  begin
    overrideFlag := False;
    if pps.DeblockingFilterOverrideEnabled then
      overrideFlag := r.ReadBit <> 0;
    if overrideFlag then
    begin
      sh.SliceDeblockingDisabled := r.ReadBit <> 0;
      if not sh.SliceDeblockingDisabled then
      begin
        sh.BetaOffsetDiv2 := r.ReadSE;
        sh.TcOffsetDiv2 := r.ReadSE;
      end;
    end
    else
    begin
      sh.SliceDeblockingDisabled := pps.DeblockingFilterDisabled;
      sh.BetaOffsetDiv2 := pps.BetaOffsetDiv2;
      sh.TcOffsetDiv2 := pps.TcOffsetDiv2;
    end;
  end
  else
  begin
    sh.SliceDeblockingDisabled := False;
    sh.BetaOffsetDiv2 := 0;
    sh.TcOffsetDiv2 := 0;
  end;
  if pps.LoopFilterAcrossSlicesEnabled and
     (sh.SaoLuma or sh.SaoChroma or (not sh.SliceDeblockingDisabled)) then
    sh.SliceLoopFilterAcrossSlices := r.ReadBit <> 0;

  { Entry point offsets are only present with tiles or wavefront parallelism.
    Both modes restart the arithmetic decoder mid-picture, which this subset
    does not implement, so a stream using them is rejected instead of being
    decoded from a wrong byte position. }
  sh.NumEntryPointOffsets := 0;
  if pps.TilesEnabled or pps.EntropyCodingSyncEnabled then
  begin
    numEntry := r.ReadUE;
    sh.NumEntryPointOffsets := numEntry;
    if numEntry > 0 then
    begin
      offsetLen := r.ReadUE + 1;
      for i := 0 to numEntry - 1 do
        r.ReadBits(offsetLen);
      raise Core_Exception.Create('decoder: WPP/tile entry points are outside this subset');
    end;
  end;
  if pps.SliceSegmentHeaderExtensionPresent then
  begin
    extLen := r.ReadUE;
    for i := 0 to extLen - 1 do
      r.ReadBits(8);
  end;
end;

function QpToChromaQp(qp: Integer): Integer;
var
  qpI: Integer;
begin
  qpI := qp;
  if qpI < 30 then Result := qpI
  else if qpI > 43 then Result := qpI - 6
  else Result := g_chromaQp[qpI - 30];
end;

end.
