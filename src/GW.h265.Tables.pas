unit GW.h265.Tables;
{ H.265/HEVC constant tables: CABAC state machine, LPS table, context init values, scan orders, transform matrices }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  SysUtils, Classes, Z.Core, GW.h265.Types;

const
  { CABAC context offsets - same order as FFmpeg CABAC_ELEMS, 179 contexts in total }
  SAO_MERGE_OFS              = 0;
  SAO_TYPE_OFS               = 1;
  SPLIT_CU_OFS               = 2;    // 3 contexts
  TQ_BYPASS_OFS              = 5;
  SKIP_OFS                   = 6;    // 3 contexts
  DQP_OFS                    = 9;    // 3 contexts
  PRED_MODE_OFS              = 12;
  PART_MODE_OFS              = 13;   // 4 contexts
  PREV_INTRA_OFS             = 17;
  CHROMA_MODE_OFS            = 18;   // 2 contexts
  MERGE_FLAG_OFS             = 20;
  MERGE_IDX_OFS              = 21;
  INTER_DIR_OFS              = 22;   // 5 contexts
  REF_L0_OFS                 = 27;   // 2 contexts
  REF_L1_OFS                 = 29;   // 2 contexts
  MVD_G0_OFS                 = 31;   // 2 contexts
  MVD_G1_OFS                 = 33;   // 2 contexts
  MVP_OFS                    = 35;
  NO_RESIDUAL_OFS            = 36;
  SPLIT_TF_OFS               = 37;   // 3 contexts
  CBF_LUMA_OFS               = 40;   // 2 contexts
  CBF_CB_OFS                 = 42;   // 5 contexts
  TRANSFORM_SKIP_OFS         = 47;   // 2 contexts
  EX_RDPCM_OFS               = 49;   // 2 contexts
  EX_RDPCM_DIR_OFS           = 51;   // 2 contexts
  LAST_X_OFS                 = 53;   // 18 contexts
  LAST_Y_OFS                 = 71;   // 18 contexts
  SIG_CG_OFS                 = 89;   // 4 contexts
  SIG_OFS                    = 93;   // 44 contexts
  GT1_OFS                    = 137;  // 24 contexts
  GT2_OFS                    = 161;  // 6 contexts
  LOG2_RES_OFS               = 167;  // 8 contexts
  RES_SIGN_OFS               = 175;  // 2 contexts
  CU_CHROMA_QP_OFS           = 177;
  CU_CHROMA_QP_IDX_OFS       = 178;
  H265_NUM_CONTEXTS          = 179;

  H265_MAX_CU_DEPTH          = 3;

{$I GW.h265.Tables.Data.inc}
{$I GW.h265.Tables.Idct.inc}

type
  TScanInfo = class
  public
    Log2Size : Integer;
    Size     : Integer;
    NumCG    : Integer;
    X, Y     : array of Byte;    // scan position -> (x, y)
    CgX, CgY : array of Byte;    // coefficient group index -> (cgx, cgy)
    constructor Create(aLog2Size: Integer);
    function ScanIndexOf(ax, ay: Integer): Integer;
    function CgIndexOf(gx, gy: Integer): Integer;
  end;

var
  g_nextState: array[0..127] of array[0..1] of Byte;   // [pState<<1|mps][bin]
  g_InitDone : Boolean = False;

  { Quantisation / dequantisation scales }
  g_qScaleEnc: array[0..5] of Int32 = (26214, 23302, 20560, 18396, 16384, 14564);
  g_qScaleDec: array[0..5] of Int16 = (40, 45, 51, 57, 64, 72);
  g_chromaQp  : array[0..13] of Int16 =
    (29, 30, 31, 32, 33, 33, 34, 34, 35, 35, 36, 36, 37, 37);

  g_ScanCache: array[2..5] of TScanInfo;

function InitValue(initType, ctx: Integer): Int16; inline;
procedure InitTables;
function GetScanInfo(log2Size: Integer): TScanInfo;

implementation

function InitValue(initType, ctx: Integer): Int16;
begin
  if (initType < 0) or (initType > 2) then initType := 0;
  Result := g_initValues[initType][ctx];
end;

procedure BuildNextState;
var
  s, mps, bin, ns: Integer;
begin
  for s := 0 to 63 do
    for mps := 0 to 1 do
      for bin := 0 to 1 do
      begin
        if bin = mps then
        begin
          ns := g_transIdxMPS[s];
          g_nextState[(s shl 1) or mps][bin] := Byte((ns shl 1) or mps);
        end
        else
        begin
          ns := g_transIdxLPS[s];
          { H.264/HEVC clause 9.3.1.2: the MPS is inverted only when the
            *current* pStateIdx is 0. Inverting it for every LPS (as an
            earlier version did) desynchronises every context after the first
            LPS, so FFmpeg/x265 can no longer decode our streams. }
          if s = 0 then
            g_nextState[(s shl 1) or mps][bin] := Byte(mps xor 1)
          else
            g_nextState[(s shl 1) or mps][bin] := Byte((ns shl 1) or mps);
        end;
      end;
end;

procedure InitTables;
var
  i: Integer;
begin
  if g_InitDone then Exit;
  BuildNextState;
  for i := 2 to 5 do
    g_ScanCache[i] := nil;
  g_InitDone := True;
end;

{ TScanInfo }

constructor TScanInfo.Create(aLog2Size: Integer);
var
  n, sz, cg, numCg, i: Integer;
  gx, gy: Integer;
begin
  inherited Create;
  Log2Size := aLog2Size;
  sz := 1 shl aLog2Size;
  Size := sz;
  numCg := (sz div 4) * (sz div 4);
  NumCG := numCg;
  SetLength(X, sz * sz);
  SetLength(Y, sz * sz);
  SetLength(CgX, numCg);
  SetLength(CgY, numCg);

  // Coefficient group scan order: diagonal over the CG grid (d increases, x decreases)
  gx := sz div 4;
  gy := gx;
  cg := 0;
  for i := 0 to gx + gy - 2 do
  begin
    n := i;
    if n > gy - 1 then n := gy - 1;
    while (n >= 0) and (i - n <= gx - 1) do
    begin
      CgX[cg] := i - n;
      CgY[cg] := n;
      Inc(cg);
      Dec(n);
    end;
  end;

  // 4x4 diagonal scan inside each coefficient group
  for cg := 0 to numCg - 1 do
  begin
    for n := 0 to 15 do
    begin
      X[cg * 16 + n] := CgX[cg] * 4 + g_diagScan4x4X[n];
      Y[cg * 16 + n] := CgY[cg] * 4 + g_diagScan4x4Y[n];
    end;
  end;

end;

function TScanInfo.ScanIndexOf(ax, ay: Integer): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to Size * Size - 1 do
    if (X[i] = ax) and (Y[i] = ay) then
    begin
      Result := i;
      Exit;
    end;
end;

function TScanInfo.CgIndexOf(gx, gy: Integer): Integer;
var
  i: Integer;
begin
  Result := -1;
  for i := 0 to NumCG - 1 do
    if (CgX[i] = gx) and (CgY[i] = gy) then
    begin
      Result := i;
      Exit;
    end;
end;

function GetScanInfo(log2Size: Integer): TScanInfo;
begin
  if (log2Size < 2) or (log2Size > 5) then log2Size := 2;
  if g_ScanCache[log2Size] = nil then
    g_ScanCache[log2Size] := TScanInfo.Create(log2Size);
  Result := g_ScanCache[log2Size];
end;

initialization
  InitTables;

finalization
  ;
end.
