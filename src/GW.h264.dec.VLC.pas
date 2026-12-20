{ H.264 decoder CAVLC and CBP codebooks.
  Builds binary AVLC trees once in cavlc_dec_init, then decodes coeff_token,
  total_zeros, run_before and level suffixes. Trees and CBP maps are process
  globals; initialize before decoding and release with cavlc_dec_done. }
unit GW.h264.dec.VLC;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Z.Core, GW.h264.Types, GW.h264.Common, GW.h264.tables, GW.h264.Util, GW.h264.dec.BitStream;

type
  TH264AVLCNode = record
    child: array [0 .. 1] of Int32;
    value: Int32;
    leaf: Boolean;
  end;

  TH264AVLCTree = class(TCore_Object_Intermediate)
  private
    FNodes: array of TH264AVLCNode;
    FCount: Int32;
    FCapacity: Int32;
    procedure NewNode;
  public
    constructor Create;
    procedure Clear;
    function AddCode(const code, len, value: Int32): Boolean;
    function Decode(var br: TH264RBSPBitReader): Int32;
    function DecodeBits(var br: TH264RBSPBitReader; const max_bits: Int32; out bits_used: Int32): Int32;
    property Count: Int32 read FCount;
  end;

var
  coeff_token_tree: array [0 .. 4] of TH264AVLCTree;
  total_zeros_tree: array [1 .. 15] of TH264AVLCTree;
  total_zeros_dc_tree: array [1 .. 3] of TH264AVLCTree;
  run_before_tree: array [1 .. 7] of TH264AVLCTree;

  cbp_intra_from_code: array [0 .. 47] of uint8_t;
  cbp_inter_from_code: array [0 .. 47] of uint8_t;
  cbp_tables_valid: Boolean;
  cavlc_trees_valid: Boolean;
  cavlc_init_conflicts: Int32;

threadvar
  dec_vlc_error: string;

procedure cavlc_dec_init;
procedure cavlc_dec_done;

function dec_coeff_token(var br: TH264RBSPBitReader; const tree_idx: Int32; out total_coeff, trailing_ones: Int32): Boolean;
function dec_total_zeros(var br: TH264RBSPBitReader; const total_coeff, max_coeff: Int32; const chroma_dc: Boolean; out total_zeros: Int32): Boolean;
function dec_run_before(var br: TH264RBSPBitReader; const zeros_left: Int32; out run_before: Int32): Boolean;
function dec_level(var br: TH264RBSPBitReader; const suffix_len: Int32; out level: Int32): Boolean;
function dec_cavlc_block(var br: TH264RBSPBitReader; var blk: TBlock; const ncoef, tree_idx: Int32; const chroma_dc: Boolean; const dct: int16_p): Boolean;
function dec_nz_count_to_tab(const nc: Int32): Int32;
function dec_predict_nz_count_to_tab(const nz: array of uint8_t; const blk_idx: Int32; const chroma: Boolean): Int32;

const
  zz_scan16: array [0 .. 15] of uint8_t = (0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15);

implementation

constructor TH264AVLCTree.Create;
begin
  inherited Create;
  FNodes := nil;
  FCount := 0;
  FCapacity := 0;
  NewNode;
end;

procedure TH264AVLCTree.NewNode;
begin
  if FCount >= FCapacity then
    begin
      FCapacity := FCapacity + 256;
      SetLength(FNodes, FCapacity);
    end;
  FNodes[FCount].child[0] := -1;
  FNodes[FCount].child[1] := -1;
  FNodes[FCount].value := 0;
  FNodes[FCount].leaf := False;
  inc(FCount);
end;

procedure TH264AVLCTree.Clear;
begin
  FCount := 0;
  FCapacity := 0;
  FNodes := nil;
  NewNode;
end;

function TH264AVLCTree.AddCode(const code, len, value: Int32): Boolean;
var
  i, bit, n: Int32;
begin
  Result := False;
  if len <= 0 then
      Exit;
  n := 0;
  for i := len - 1 downto 0 do
    begin
      if FNodes[n].leaf then
          Exit;
      bit := (code shr i) and 1;
      if FNodes[n].child[bit] < 0 then
        begin
          NewNode;
          FNodes[n].child[bit] := FCount - 1;
        end;
      n := FNodes[n].child[bit];
    end;
  if FNodes[n].leaf then
      Exit;
  if (FNodes[n].child[0] >= 0) or (FNodes[n].child[1] >= 0) then
      Exit;
  FNodes[n].leaf := True;
  FNodes[n].value := value;
  Result := True;
end;

function TH264AVLCTree.Decode(var br: TH264RBSPBitReader): Int32;
var
  bit, n: Int32;
begin
  Result := -1;
  n := 0;
  repeat
    bit := br.ReadBit;
    if br.error then
        Exit;
    n := FNodes[n].child[bit];
    if n < 0 then
        Exit;
    if FNodes[n].leaf then
        Exit(FNodes[n].value);
  until False;
end;

function TH264AVLCTree.DecodeBits(var br: TH264RBSPBitReader; const max_bits: Int32; out bits_used: Int32): Int32;
var
  bit, n: Int32;
begin
  Result := -1;
  bits_used := 0;
  n := 0;
  repeat
    if bits_used >= max_bits then
        Exit;
    bit := br.ReadBit;
    if br.error then
        Exit;
    inc(bits_used);
    n := FNodes[n].child[bit];
    if n < 0 then
        Exit;
    if FNodes[n].leaf then
        Exit(FNodes[n].value);
  until False;
end;

procedure cavlc_dec_init;
var
  t, nz, t1, tc, tz, zl, r, cbp: Int32;
  seen: array [0 .. 47] of Boolean;
begin
  for t := 0 to 4 do
      coeff_token_tree[t] := TH264AVLCTree.Create;
  for tc := 1 to 15 do
      total_zeros_tree[tc] := TH264AVLCTree.Create;
  for tc := 1 to 3 do
      total_zeros_dc_tree[tc] := TH264AVLCTree.Create;
  for zl := 1 to 7 do
      run_before_tree[zl] := TH264AVLCTree.Create;

  cavlc_trees_valid := True;
  cavlc_init_conflicts := 0;
  for t := 0 to 3 do
    for nz := 0 to 16 do
      for t1 := 0 to 3 do
        if (t1 <= nz) and (tab_coef_num[t, nz, t1][1] > 0) then
          if not coeff_token_tree[t].AddCode(tab_coef_num[t, nz, t1][0], tab_coef_num[t, nz, t1][1], (nz shl 2) or t1) then
              inc(cavlc_init_conflicts);

  for nz := 0 to 4 do
    for t1 := 0 to 3 do
      if (t1 <= nz) and (tab_coef_num_chroma_dc[nz, t1][1] > 0) then
        if not coeff_token_tree[4].AddCode(tab_coef_num_chroma_dc[nz, t1][0], tab_coef_num_chroma_dc[nz, t1][1], (nz shl 2) or t1) then
            inc(cavlc_init_conflicts);

  for tc := 1 to 7 do
    for tz := 0 to 15 do
      if (tz <= 16 - tc) and (tab_total_zeros0[tc, tz][1] > 0) then
        if not total_zeros_tree[tc].AddCode(tab_total_zeros0[tc, tz][0], tab_total_zeros0[tc, tz][1], tz) then
            inc(cavlc_init_conflicts);

  for tc := 8 to 15 do
    for tz := 0 to 8 do
      if (tz <= 16 - tc) and (tab_total_zeros1[tc, tz][1] > 0) then
        if not total_zeros_tree[tc].AddCode(tab_total_zeros1[tc, tz][0], tab_total_zeros1[tc, tz][1], tz) then
            inc(cavlc_init_conflicts);

  for tc := 1 to 3 do
    for tz := 0 to 3 do
      if (tz <= 4 - tc) and (tab_total_zeros_chroma_dc[tc, tz][1] > 0) then
        if not total_zeros_dc_tree[tc].AddCode(tab_total_zeros_chroma_dc[tc, tz][0], tab_total_zeros_chroma_dc[tc, tz][1], tz) then
            inc(cavlc_init_conflicts);

  for zl := 1 to 7 do
    for r := 0 to 6 do
      if (r <= zl) and (tab_run_before[zl, r][1] > 0) then
        if not run_before_tree[zl].AddCode(tab_run_before[zl, r][0], tab_run_before[zl, r][1], r) then
            inc(cavlc_init_conflicts);

  for cbp := 0 to 47 do
    begin
      cbp_intra_from_code[cbp] := 0;
      cbp_inter_from_code[cbp] := 0;
    end;
  for cbp := 0 to 47 do
    begin
      cbp_intra_from_code[tab_cbp_intra_4x4_to_codenum[cbp]] := cbp;
      cbp_inter_from_code[tab_cbp_inter_4x4_to_codenum[cbp]] := cbp;
    end;
  cbp_tables_valid := True;
  FillChar(seen, SizeOf(seen), 0);
  for cbp := 0 to 47 do
    begin
      if seen[tab_cbp_intra_4x4_to_codenum[cbp]] then
          cbp_tables_valid := False;
      seen[tab_cbp_intra_4x4_to_codenum[cbp]] := True;
    end;
  FillChar(seen, SizeOf(seen), 0);
  for cbp := 0 to 47 do
    begin
      if seen[tab_cbp_inter_4x4_to_codenum[cbp]] then
          cbp_tables_valid := False;
      seen[tab_cbp_inter_4x4_to_codenum[cbp]] := True;
    end;
end;

procedure cavlc_dec_done;
var
  t, tc, zl: Int32;
begin
  for t := 0 to 4 do
      coeff_token_tree[t].Free;
  for tc := 1 to 15 do
      total_zeros_tree[tc].Free;
  for tc := 1 to 3 do
      total_zeros_dc_tree[tc].Free;
  for zl := 1 to 7 do
      run_before_tree[zl].Free;
end;

function dec_coeff_token(var br: TH264RBSPBitReader; const tree_idx: Int32; out total_coeff, trailing_ones: Int32): Boolean;
var
  v: Int32;
begin
  Result := False;
  total_coeff := 0;
  trailing_ones := 0;
  if (tree_idx < 0) or (tree_idx > 4) then
    begin
      dec_vlc_error := Format('coeff_token: bad tree index %d', [tree_idx]);
      br.error := True;
      Exit;
    end;
  v := coeff_token_tree[tree_idx].Decode(br);
  if (v < 0) or br.error then
    begin
      dec_vlc_error := Format('coeff_token: no code in tree %d (bit %d)', [tree_idx, br.bit_pos]);
      Exit;
    end;
  total_coeff := v shr 2;
  trailing_ones := v and 3;
  if trailing_ones > total_coeff then
    begin
      dec_vlc_error := Format('coeff_token: trailing ones %d > coeffs %d', [trailing_ones, total_coeff]);
      br.error := True;
      Exit;
    end;
  Result := True;
end;

function dec_total_zeros(var br: TH264RBSPBitReader; const total_coeff, max_coeff: Int32; const chroma_dc: Boolean; out total_zeros: Int32): Boolean;
var
  v: Int32;
begin
  Result := True;
  total_zeros := 0;
  if total_coeff >= max_coeff then
      Exit;
  if total_coeff <= 0 then
    begin
      br.error := True;
      Result := False;
      Exit;
    end;
  if chroma_dc then
    begin
      if total_coeff > 3 then
        begin
          dec_vlc_error := Format('total_zeros: chroma dc coeffs %d', [total_coeff]);
          br.error := True;
          Result := False;
          Exit;
        end;
      v := total_zeros_dc_tree[total_coeff].Decode(br);
    end
  else
    begin
      if total_coeff > 15 then
        begin
          dec_vlc_error := Format('total_zeros: coeffs %d', [total_coeff]);
          br.error := True;
          Result := False;
          Exit;
        end;
      v := total_zeros_tree[total_coeff].Decode(br);
    end;
  if (v < 0) or br.error then
    begin
      dec_vlc_error := Format('total_zeros: no code for %d coeffs', [total_coeff]);
      br.error := True;
      Result := False;
      Exit;
    end;
  if v > max_coeff - total_coeff then
    begin
      dec_vlc_error := Format('total_zeros: %d > %d for %d coeffs', [v, max_coeff - total_coeff, total_coeff]);
      br.error := True;
      Result := False;
      Exit;
    end;
  total_zeros := v;
end;

function dec_run_before(var br: TH264RBSPBitReader; const zeros_left: Int32; out run_before: Int32): Boolean;
var
  v, extra, b: Int32;
begin
  Result := False;
  run_before := 0;
  if zeros_left <= 0 then
    begin
      Result := True;
      Exit;
    end;
  if zeros_left > 6 then
    begin
      v := br.ReadBits(3);
      if br.error then
          Exit;
      if v <> 0 then
          run_before := 7 - v
      else
        begin
          extra := 0;
          repeat
            b := br.ReadBit;
            if br.error then
              begin
                dec_vlc_error := 'run_before: truncated long run';
                Exit;
              end;
            if b = 0 then
              begin
                inc(extra);
                if extra > 15 then
                  begin
                    dec_vlc_error := 'run_before: long run overflow';
                    br.error := True;
                    Exit;
                  end;
              end
            else
                Break;
          until False;
          run_before := 7 + extra;
        end;
    end
  else
    begin
      run_before := run_before_tree[zeros_left].Decode(br);
      if (run_before < 0) or br.error then
        begin
          dec_vlc_error := Format('run_before: no code for zeros_left %d', [zeros_left]);
          br.error := True;
          Result := False;
          Exit;
        end;
    end;
  if run_before > zeros_left then
    begin
      dec_vlc_error := Format('run_before: run %d > zeros_left %d', [run_before, zeros_left]);
      br.error := True;
      Result := False;
      Exit;
    end;
  Result := True;
end;

function dec_level(var br: TH264RBSPBitReader; const suffix_len: Int32; out level: Int32): Boolean;
var
  zeros, prefix, v, levabs, sign_bit, escape: Int32;
begin
  Result := False;
  level := 0;
  zeros := 0;
  repeat
    v := br.ReadBit;
    if br.error then
      begin
        dec_vlc_error := 'level: truncated prefix';
        Exit;
      end;
    if v = 0 then
      begin
        inc(zeros);
        if zeros > 15 then
          begin
            dec_vlc_error := 'level: prefix overflow';
            br.error := True;
            Exit;
          end;
      end
    else
        Break;
  until False;
  prefix := zeros;

  if suffix_len = 0 then
    begin
      if prefix < 14 then
        begin
          levabs := (prefix shr 1) + 1;
          sign_bit := prefix and 1;
        end
      else if prefix = 14 then
        begin
          v := br.ReadBits(4);
          if br.error then
              Exit;
          v := 14 + v;
          levabs := (v shr 1) + 1;
          sign_bit := v and 1;
        end
      else
        begin
          v := br.ReadBits(12);
          if br.error then
              Exit;
          v := 30 + v;
          levabs := (v shr 1) + 1;
          sign_bit := v and 1;
        end;
    end
  else
    begin
      if suffix_len > 6 then
        begin
          br.error := True;
          Exit;
        end;
      escape := (15 shl (suffix_len - 1)) + 1;
      if prefix < 15 then
        begin
          v := br.ReadBits(suffix_len);
          if br.error then
              Exit;
          levabs := prefix * (1 shl (suffix_len - 1)) + (v shr 1) + 1;
          sign_bit := v and 1;
        end
      else
        begin
          v := br.ReadBits(12);
          if br.error then
              Exit;
          levabs := escape + (v shr 1);
          sign_bit := v and 1;
        end;
    end;

  if sign_bit <> 0 then
      level := -levabs
  else
      level := levabs;
  if (levabs <= 0) or (levabs > 32767) then
    begin
      dec_vlc_error := Format('level: magnitude %d out of range', [levabs]);
      br.error := True;
      Exit;
    end;
  Result := True;
end;

function dec_cavlc_block(var br: TH264RBSPBitReader; var blk: TBlock; const ncoef, tree_idx: Int32; const chroma_dc: Boolean; const dct: int16_p): Boolean;
var
  i, total_coeff, t1, suffix_len, total_zeros, zeros_left, run, lev, levabs, sign_bit, pos, idx, t0_value: Int32;
  levels: array [0 .. 15] of Int32;
  runs: array [0 .. 15] of Int32;
  scan_pos: array [0 .. 15] of Int32;
  level_seq: array [0 .. 15] of Int32;
begin
  Result := False;
  blk.ncoef := ncoef;
  blk.nlevel := 0;
  blk.t0 := 0;
  blk.t1 := 0;
  blk.t1_signs := 0;

  if ncoef = 4 then
    begin
      for i := 0 to 3 do
          dct[i] := 0;
    end
  else if ncoef = 15 then
    begin
      for i := 1 to 15 do
          dct[i] := 0;
    end
  else
    begin
      for i := 0 to 15 do
          dct[i] := 0;
    end;

  if not dec_coeff_token(br, tree_idx, total_coeff, t1) then
      Exit;
  if total_coeff > ncoef then
    begin
      dec_vlc_error := Format('block: coeffs %d > ncoef %d', [total_coeff, ncoef]);
      br.error := True;
      Exit;
    end;
  blk.t1 := t1;
  blk.nlevel := total_coeff;
  if total_coeff = 0 then
    begin
      Result := True;
      Exit;
    end;

  for i := 0 to t1 - 1 do
    begin
      sign_bit := br.ReadBit;
      if br.error then
          Exit;
      if sign_bit <> 0 then
          level_seq[i] := -1
      else
          level_seq[i] := 1;
      blk.level[i] := int16_t(level_seq[i]);
    end;

  if (total_coeff > 10) and (t1 < 3) then
      suffix_len := 1
  else
      suffix_len := 0;

  for i := t1 to total_coeff - 1 do
    begin
      if not dec_level(br, suffix_len, lev) then
          Exit;
      levabs := lev;
      if levabs < 0 then
          levabs := -levabs;
      if (i = t1) and (t1 < 3) then
        begin
          if lev < 0 then
              lev := lev - 1
          else
              lev := lev + 1;
          levabs := levabs + 1;
        end;
      if (lev < -32768) or (lev > 32767) then
        begin
          br.error := True;
          Exit;
        end;
      level_seq[i] := lev;
      blk.level[i] := int16_t(lev);

      if suffix_len = 0 then
          suffix_len := 1;
      if (levabs > (3 shl (suffix_len - 1))) and (suffix_len < 6) then
          inc(suffix_len);
    end;

  if not dec_total_zeros(br, total_coeff, ncoef, chroma_dc, total_zeros) then
      Exit;
  t0_value := ncoef - total_coeff - total_zeros;
  if t0_value < 0 then
    begin
      br.error := True;
      Exit;
    end;
  blk.t0 := uint8_t(t0_value);

  for i := 0 to 15 do
      runs[i] := 0;
  zeros_left := total_zeros;
  for i := 0 to total_coeff - 2 do
    begin
      if zeros_left <= 0 then
          Break;
      if not dec_run_before(br, zeros_left, run) then
          Exit;
      runs[i] := run;
      dec(zeros_left, run);
    end;

  scan_pos[total_coeff - 1] := zeros_left;
  i := total_coeff - 1;
  while i > 0 do
    begin
      scan_pos[i - 1] := scan_pos[i] + runs[i - 1] + 1;
      dec(i);
    end;

  for i := 0 to total_coeff - 1 do
    begin
      pos := scan_pos[i];
      if (pos < 0) or (pos >= ncoef) then
        begin
          br.error := True;
          Exit;
        end;
      if ncoef = 4 then
          idx := pos
      else if ncoef = 16 then
          idx := zz_scan16[pos]
      else
          idx := zz_scan16[pos + 1];
      dct[idx] := int16_t(level_seq[i]);
    end;

  Result := True;
end;

function dec_nz_count_to_tab(const nc: Int32): Int32;
const
  nz2tab: array [0 .. 16] of uint8_t = (0, 0, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 3, 3, 3, 3, 3);
var
  n: Int32;
begin
  n := nc;
  if n < 0 then
      n := 0;
  if n > 16 then
      n := 16;
  Result := nz2tab[n];
end;

function dec_predict_nz_count_to_tab(const nz: array of uint8_t; const blk_idx: Int32; const chroma: Boolean): Int32;
const
  idx_luma: array [0 .. 15, 0 .. 1] of uint8_t = (
    (16, 20), (17, 0), (0, 21), (1, 2), (18, 1), (19, 4), (4, 3), (5, 6), (2, 22), (3, 8), (8, 23), (9, 10), (6, 9), (7, 12), (12, 11), (13, 14));
  idx_chroma: array [0 .. 3, 0 .. 1] of uint8_t = ((4, 6), (5, 0), (0, 7), (1, 2));
var
  a, b, nc: Int32;
begin
  Result := 0;
  if blk_idx < 0 then
      Exit;
  if chroma then
    begin
      if blk_idx > 3 then
          Exit;
      a := nz[idx_chroma[blk_idx, 0]];
      b := nz[idx_chroma[blk_idx, 1]];
    end
  else
    begin
      if blk_idx > 15 then
          Exit;
      a := nz[idx_luma[blk_idx, 0]];
      b := nz[idx_luma[blk_idx, 1]];
    end;
  if (a = NZ_COEF_CNT_NA) and (b = NZ_COEF_CNT_NA) then
      nc := 0
  else if a = NZ_COEF_CNT_NA then
      nc := b
  else if b = NZ_COEF_CNT_NA then
      nc := a
  else
      nc := (a + b + 1) shr 1;
  Result := dec_nz_count_to_tab(nc);
end;

initialization

cavlc_dec_init;

finalization

cavlc_dec_done;

end.
