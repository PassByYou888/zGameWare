unit GW.h265.Deblock;
{ HEVC deblocking filter for the profile this codec covers: 8-bit 4:2:0,
  intra-only pictures, no PCM blocks and no transquant bypass, so every edge
  that carries a boundary strength of two is filtered with the intra
  parameters.

  The traversal and the filter kernels follow FFmpeg's hevc filter code step by
  step, because the order in which edges are visited matters: a strong luma
  filter reads four samples on each side, so edges that share samples must be
  processed in exactly the same sequence to end up with identical pixels. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$POINTERMATH ON}

interface

uses
  Z.Core, GW.h265.Types;

{ Filters the reconstructed picture in place. ctbLog2 is the coding tree block
  size in log2, qpY the slice luma QP, the two offsets are the effective chroma
  QP offsets (PPS + slice) used by the chroma filter parameter derivation, and
  betaOffsetDiv2 / tcOffsetDiv2 are the HEVC deblocking threshold offsets. }
procedure DeblockPicture(const img: TPlanarImage; ctbLog2, qpY,
  cbQpOffset, crQpOffset, betaOffsetDiv2, tcOffsetDiv2: Integer);

{ Same filter with the picture split into tasks along coding-tree-block rows,
  each run on its own thread (persistent pool, no thread is created per
  picture). The output is bit identical to DeblockPicture: see the two-phase
  schedule described next to TDeblockCtx below. nTasks <= 1 simply runs the
  serial routine. }
procedure DeblockPictureMT(const img: TPlanarImage; ctbLog2, qpY,
  cbQpOffset, crQpOffset, betaOffsetDiv2, tcOffsetDiv2, nTasks: Integer);

implementation

uses
  SysUtils, Classes, SyncObjs, GW.h265.Simd;

var
  { Cached filter-trace switch: the per-edge environment query this replaces
    made deblocking noticeably slower under FPC. }
  g_DbfTrace: Boolean;

const
  { Threshold table for tc, indexed by QP (0..53). }
  TcTable: array[0..53] of Integer = (
     0, 0, 0, 0, 0, 0, 0,  0,  0,  0,  0,  0,  0,  0,  0,  0, 0, 0, 1,
     1, 1, 1, 1, 1, 1, 1,  1,  2,  2,  2,  2,  3,  3,  3,  3, 4, 4, 4,
     5, 5, 6, 6, 7, 8, 9, 10, 11, 13, 14, 16, 18, 20, 22, 24);

  { Threshold table for beta, indexed by QP (0..51). }
  BetaTable: array[0..51] of Integer = (
     0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  0,  6,  7,  8,
     9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 20, 22, 24, 26, 28, 30, 32, 34, 36,
    38, 40, 42, 44, 46, 48, 50, 52, 54, 56, 58, 60, 62, 64);

  { QP mapping for 4:2:0 chroma when the luma QP lies between 30 and 43. }
  QpChroma: array[0..13] of Integer = (
    29, 30, 31, 32, 33, 33, 34, 34, 35, 35, 36, 36, 37, 37);

  DefaultIntraTcOffset = 2;

function Clip3I(lo, hi, v: Integer): Integer; inline;
begin
  if v < lo then Result := lo
  else if v > hi then Result := hi
  else Result := v;
end;

function Asr(v, n: Integer): Integer; inline;
{ Arithmetic right shift; the deblocking deltas are signed and C's >> floors
  them, while Pascal's shr on a signed value does not. }
begin
  if v >= 0 then
    Result := v shr n
  else
    Result := -(((-v) + (1 shl n) - 1) shr n);
end;

function PixelAt(p: PByte; k: Integer): Integer; inline;
begin
  Result := p[k];
end;

procedure StorePixel(p: PByte; k, v: Integer); inline;
begin
  if v < 0 then v := 0 else if v > 255 then v := 255;
  p[k] := Byte(v);
end;

{ One luma edge segment: four lines on each of the two halves, with the filter
  window centred on the boundary. xStride walks across the edge (1 for a
  vertical edge, the frame stride for a horizontal one) and yStride walks along
  the edge. }
procedure FilterLuma(pix: PByte; xStride, yStride, beta, tc0, tc1: Integer);
var
  j, d, dp0, dq0, dp3, dq3, d0, d3, tc, beta3, beta2, tc25, tc2, tc_2: Integer;
  nd_p, nd_q, delta0, deltap1, deltaq1: Integer;
  p0, p1, p2, p3, q0, q1, q2, q3: Integer;
  tp0, tp1, tp2, tp3, tq0, tq1, tq2, tq3: Integer;
  base: PByte;
begin
  if SimdDeblockLuma(pix, xStride, yStride, beta, tc0, tc1) then Exit;

  for j := 0 to 1 do
  begin
    base := pix + j * 4 * yStride;
    dp0 := Abs(PixelAt(base, -3 * xStride) - 2 * PixelAt(base, -2 * xStride) + PixelAt(base, -1 * xStride));
    dq0 := Abs(PixelAt(base, 2 * xStride) - 2 * PixelAt(base, 1 * xStride) + PixelAt(base, 0 * xStride));
    dp3 := Abs(PixelAt(base, -3 * xStride + 3 * yStride) - 2 * PixelAt(base, -2 * xStride + 3 * yStride) + PixelAt(base, -1 * xStride + 3 * yStride));
    dq3 := Abs(PixelAt(base, 2 * xStride + 3 * yStride) - 2 * PixelAt(base, 1 * xStride + 3 * yStride) + PixelAt(base, 0 * xStride + 3 * yStride));
    d0 := dp0 + dq0;
    d3 := dp3 + dq3;
    if j = 0 then tc := tc0 else tc := tc1;

    if g_DbfTrace then
      WriteLn('EDGE xs=', xStride, ' j=', j, ' d0=', d0, ' d3=', d3, ' beta=', beta, ' tc=', tc);
    if d0 + d3 >= beta then
      Continue;

    beta3 := beta shr 3;
    beta2 := beta shr 2;
    tc25 := (tc * 5 + 1) shr 1;

    if (Abs(PixelAt(base, -4 * xStride) - PixelAt(base, -1 * xStride)) +
        Abs(PixelAt(base, 3 * xStride) - PixelAt(base, 0 * xStride)) < beta3) and
       (Abs(PixelAt(base, -1 * xStride) - PixelAt(base, 0 * xStride)) < tc25) and
       (Abs(PixelAt(base, -4 * xStride + 3 * yStride) - PixelAt(base, -1 * xStride + 3 * yStride)) +
        Abs(PixelAt(base, 3 * xStride + 3 * yStride) - PixelAt(base, 0 * xStride + 3 * yStride)) < beta3) and
       (Abs(PixelAt(base, -1 * xStride + 3 * yStride) - PixelAt(base, 0 * xStride + 3 * yStride)) < tc25) and
       ((d0 shl 1) < beta2) and ((d3 shl 1) < beta2) then
    begin
      { Strong filter: three samples on each side, clamped to twice tc. }
      tc2 := tc shl 1;
      for d := 0 to 3 do
      begin
        base := pix + j * 4 * yStride + d * yStride;
        p3 := PixelAt(base, -4 * xStride);
        p2 := PixelAt(base, -3 * xStride);
        p1 := PixelAt(base, -2 * xStride);
        p0 := PixelAt(base, -1 * xStride);
        q0 := PixelAt(base, 0 * xStride);
        q1 := PixelAt(base, 1 * xStride);
        q2 := PixelAt(base, 2 * xStride);
        q3 := PixelAt(base, 3 * xStride);

        StorePixel(base, -1 * xStride, p0 + Clip3I(-tc2, tc2,
          Asr(p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + 4, 3) - p0));
        StorePixel(base, -2 * xStride, p1 + Clip3I(-tc2, tc2,
          Asr(p2 + p1 + p0 + q0 + 2, 2) - p1));
        StorePixel(base, -3 * xStride, p2 + Clip3I(-tc2, tc2,
          Asr(2 * p3 + 3 * p2 + p1 + p0 + q0 + 4, 3) - p2));
        StorePixel(base, 0 * xStride, q0 + Clip3I(-tc2, tc2,
          Asr(p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + 4, 3) - q0));
        StorePixel(base, 1 * xStride, q1 + Clip3I(-tc2, tc2,
          Asr(p0 + q0 + q1 + q2 + 2, 2) - q1));
        StorePixel(base, 2 * xStride, q2 + Clip3I(-tc2, tc2,
          Asr(2 * q3 + 3 * q2 + q1 + q0 + p0 + 4, 3) - q2));
      end;
    end
    else
    begin
      { Normal filter: one sample each side, optionally a second one when the
        ramp on that side is flat enough. }
      nd_p := 1;
      nd_q := 1;
      tc_2 := tc shr 1;
      if dp0 + dp3 < ((beta + (beta shr 1)) shr 3) then nd_p := 2;
      if dq0 + dq3 < ((beta + (beta shr 1)) shr 3) then nd_q := 2;

      for d := 0 to 3 do
      begin
        base := pix + j * 4 * yStride + d * yStride;
        p2 := PixelAt(base, -3 * xStride);
        p1 := PixelAt(base, -2 * xStride);
        p0 := PixelAt(base, -1 * xStride);
        q0 := PixelAt(base, 0 * xStride);
        q1 := PixelAt(base, 1 * xStride);
        q2 := PixelAt(base, 2 * xStride);

        delta0 := Asr(9 * (q0 - p0) - 3 * (q1 - p1) + 8, 4);
        if Abs(delta0) < 10 * tc then
        begin
          delta0 := Clip3I(-tc, tc, delta0);
          StorePixel(base, -1 * xStride, p0 + delta0);
          StorePixel(base, 0 * xStride, q0 - delta0);
          if nd_p > 1 then
          begin
            deltap1 := Clip3I(-tc_2, tc_2,
              Asr(Asr(p2 + p0 + 1, 1) - p1 + delta0, 1));
            StorePixel(base, -2 * xStride, p1 + deltap1);
          end;
          if nd_q > 1 then
          begin
            deltaq1 := Clip3I(-tc_2, tc_2,
              Asr(Asr(q2 + q0 + 1, 1) - q1 - delta0, 1));
            StorePixel(base, 1 * xStride, q1 + deltaq1);
          end;
        end;
      end;
    end;
  end;
end;

procedure FilterChroma(pix: PByte; xStride, yStride, tc0, tc1: Integer);
var
  j, d, tc, delta0, p0, p1, q0, q1: Integer;
  base: PByte;
begin
  if SimdDeblockChroma(pix, xStride, yStride, tc0, tc1) then Exit;
  for j := 0 to 1 do
  begin
    if j = 0 then tc := tc0 else tc := tc1;
    if tc <= 0 then
      Continue;
    for d := 0 to 3 do
    begin
      base := pix + j * 4 * yStride + d * yStride;
      p1 := PixelAt(base, -2 * xStride);
      p0 := PixelAt(base, -1 * xStride);
      q0 := PixelAt(base, 0 * xStride);
      q1 := PixelAt(base, 1 * xStride);
      delta0 := Clip3I(-tc, tc, Asr(((q0 - p0) * 4) + p1 - q1 + 4, 3));
      StorePixel(base, -1 * xStride, p0 + delta0);
      StorePixel(base, 0 * xStride, q0 - delta0);
    end;
  end;
end;

function LumaTc(qpY, tcOffsetDiv2: Integer): Integer;
begin
  { Boundary strength is two for every edge here, which adds one
    DEFAULT_INTRA_TC_OFFSET step to the index. HEVC scales tc_offset_div2 by 2. }
  Result := TcTable[Clip3I(0, 53, qpY + DefaultIntraTcOffset + tcOffsetDiv2 * 2)];
end;

function ChromaTc(qpY, qpOffset, tcOffsetDiv2: Integer): Integer;
var
  qp, qpI: Integer;
begin
  qpI := Clip3I(0, 57, qpY + qpOffset);
  if qpI < 30 then qp := qpI
  else if qpI > 43 then qp := qpI - 6
  else qp := QpChroma[qpI - 30];
  Result := TcTable[Clip3I(0, 53, qp + DefaultIntraTcOffset + tcOffsetDiv2 * 2)];
end;

procedure DeblockPicture(const img: TPlanarImage; ctbLog2, qpY,
  cbQpOffset, crQpOffset, betaOffsetDiv2, tcOffsetDiv2: Integer);
var
  ctbSize, x0, y0, xEnd, yEnd, xEnd2, x, y, h, v: Integer;
  beta, tc, tcCb, tcCr: Integer;
  strideY, strideU, strideV: Integer;
  pY, pU, pV: PByte;
  segW, segH, tuSize: Integer;
  doneHL, doneVL, doneHC, doneVC: array of Byte;

  { Delphi refuses to inline a nested routine that reads an outer local, so this one stays a plain nested function. }
  function SegIndex(ax, ay: Integer): Integer;
  begin
    Result := (ay div 8) * segW + (ax div 8);
  end;
begin
  ctbSize := 1 shl ctbLog2;
  strideY := img.Y.Stride;
  strideU := img.U.Stride;
  strideV := img.V.Stride;
  pY := img.Y.Data;
  pU := img.U.Data;
  pV := img.V.Data;

  { Only edges that coincide with transform block boundaries carry a non-zero
    boundary strength. Block-internal 8-sample grid lines are not filtered at
    all, which is why the reference decoder fills its boundary strength array
    from the transform block corners only. }
  tuSize := 1 shl ctbLog2;

  tc := LumaTc(qpY, tcOffsetDiv2);
  tcCb := ChromaTc(qpY, cbQpOffset, tcOffsetDiv2);
  tcCr := ChromaTc(qpY, crQpOffset, tcOffsetDiv2);
  beta := BetaTable[Clip3I(0, 51, qpY + betaOffsetDiv2 * 2)];

  { A segment that straddles two coding tree blocks is visited from both of
    them in the reference traversal; the consumed boundary strength entries are
    cleared there, which is equivalent to filtering each segment only on its
    first visit. Without this every such segment would be filtered twice. }
  segW := (img.Width + 7) div 8;
  segH := (img.Height + 7) div 8;
  SetLength(doneHL, segW * segH); FillChar(doneHL[0], Length(doneHL), 0);
  SetLength(doneVL, segW * segH); FillChar(doneVL[0], Length(doneVL), 0);
  SetLength(doneHC, segW * segH); FillChar(doneHC[0], Length(doneHC), 0);
  SetLength(doneVC, segW * segH); FillChar(doneVC[0], Length(doneVC), 0);

  y0 := 0;
  while y0 < img.Height do
  begin
    x0 := 0;
    while x0 < img.Width do
    begin
      xEnd := x0 + ctbSize;
      if xEnd > img.Width then xEnd := img.Width;
      yEnd := y0 + ctbSize;
      if yEnd > img.Height then yEnd := img.Height;
      xEnd2 := xEnd;
      if xEnd2 <> img.Width then Dec(xEnd2, 8);

      { Luma, band by band: every vertical edge inside the band first, then
        the horizontal edge on top of it. }
      y := y0;
      while y < yEnd do
      begin
        if x0 > 0 then x := x0 else x := 8;
        while x < xEnd do
        begin
          if ((x mod tuSize) = 0) and (doneVL[SegIndex(x, y)] = 0) then
          begin
            FilterLuma(pY + y * strideY + x, 1, strideY, beta, tc, tc);
            doneVL[SegIndex(x, y)] := 1;
          end;
          Inc(x, 8);
        end;

        if y <> 0 then
        begin
          if x0 > 0 then x := x0 - 8 else x := 0;
          while x < xEnd2 do
          begin
            if ((y mod tuSize) = 0) and (doneHL[SegIndex(x, y)] = 0) then
            begin
              if g_DbfTrace then
                WriteLn('HLUMA x=', x, ' y=', y);
              FilterLuma(pY + y * strideY + x, strideY, 1, beta, tc, tc);
              doneHL[SegIndex(x, y)] := 1;
            end;
            Inc(x, 8);
          end;
        end;

        Inc(y, 8);
      end;

      { Chroma: one edge every eight luma samples equals four chroma samples. }
      h := 2; v := 2;
      y := y0;
      while y < yEnd do
      begin
        if x0 > 0 then x := x0 else x := 8 * h;
        while x < xEnd do
        begin
          if ((x mod tuSize) = 0) and (doneVC[SegIndex(x, y)] = 0) then
          begin
            FilterChroma(pU + (y div v) * strideU + (x div h), 1, strideU, tcCb, tcCb);
            FilterChroma(pV + (y div v) * strideV + (x div h), 1, strideV, tcCr, tcCr);
            doneVC[SegIndex(x, y)] := 1;
          end;
          Inc(x, 8 * h);
        end;

        if y <> 0 then
        begin
          if x0 > 0 then x := x0 - 8 * h else x := 0;
          xEnd2 := xEnd;
          if xEnd <> img.Width then Dec(xEnd2, 8 * h);
          while x < xEnd2 do
          begin
            if ((y mod tuSize) = 0) and (doneHC[SegIndex(x, y)] = 0) then
            begin
              FilterChroma(pU + (y div v) * strideU + (x div h), strideU, 1, tcCb, tcCb);
              FilterChroma(pV + (y div v) * strideV + (x div h), strideV, 1, tcCr, tcCr);
              doneHC[SegIndex(x, y)] := 1;
            end;
            Inc(x, 8 * h);
          end;
        end;

        Inc(y, 8 * v);
      end;

      Inc(x0, ctbSize);
    end;
    Inc(y0, ctbSize);
  end;
end;

{ ---------------------------------------------------------------------------
  Parallel deblocking
  ---------------------------------------------------------------------------
  Serial traversal, per CTB row y0: for every CTB x0 the vertical luma edges of
  that CTB row are filtered first, then its horizontal luma edges at row y0,
  then chroma. Working out which filter windows overlap gives:

    * all vertical luma edges are independent of each other (disjoint 8-column
      windows, CTBs are 16 wide); the same holds for vertical chroma edges;
    * horizontal segments in one row touch disjoint 8-pixel columns, and rows
      are 16 apart while a horizontal window is 8 rows tall, so all horizontal
      edges are independent of each other as well;
    * a vertical edge of CTB row y0 writes rows y0..y0+15 of its 8 columns,
      which overlaps exactly the horizontal edges at y0 and at y0+16.

  So a task owning a band of CTB rows reproduces the serial order for every
  row it owns, except that horizontal edges of its FIRST row may not run until
  the vertical edges of the previous band's LAST row are done. The task
  therefore runs Phase A (everything except the horizontal edges of its first
  row), waits at a barrier, then runs Phase B (those horizontal edges). Both
  phases are bit identical to the serial sequence, because every dependency
  between the two phases is ordered vertical-then-horizontal as in the reference
  traversal. }

const
  MAX_DEBLOCK_TASKS = 32;

type
  TDeblockCtx = class
  public
    W, H, ctbSize, tuSize : Integer;
    strideY, strideU, strideV : Integer;
    pY, pU, pV : PByte;
    beta, tc, tcCb, tcCr : Integer;
    segW : Integer;
    doneHL, doneVL, doneHC, doneVC : PByte;
    TopRow, BotRow : array[0..MAX_DEBLOCK_TASKS - 1] of Integer;
    function SegIndex(ax, ay: Integer): Integer; inline;
    procedure RunBand(y0: Integer; doVert, doHorz: Boolean);
    procedure RunPhaseA(t: Integer);
    procedure RunPhaseB(t: Integer);
  end;

function TDeblockCtx.SegIndex(ax, ay: Integer): Integer;
begin
  Result := (ay div 8) * segW + (ax div 8);
end;

procedure TDeblockCtx.RunBand(y0: Integer; doVert, doHorz: Boolean);
var
  x0, xEnd, yEnd, xEnd2, x, y, chH, chV: Integer;
begin
  { Note: the local chroma step names must not be plain h/v, they would shadow
    the W/H fields (Pascal identifiers are case-insensitive). }
  chH := 2; chV := 2;
  yEnd := y0 + ctbSize;
  if yEnd > H then yEnd := H;
  x0 := 0;
  while x0 < W do
  begin
    xEnd := x0 + ctbSize;
    if xEnd > W then xEnd := W;
    xEnd2 := xEnd;
    if xEnd2 <> W then Dec(xEnd2, 8);

    { Luma band }
    y := y0;
    while y < yEnd do
    begin
      if doVert then
      begin
        if x0 > 0 then x := x0 else x := 8;
        while x < xEnd do
        begin
          if ((x mod tuSize) = 0) and (doneVL[SegIndex(x, y)] = 0) then
          begin
            FilterLuma(pY + y * strideY + x, 1, strideY, beta, tc, tc);
            doneVL[SegIndex(x, y)] := 1;
          end;
          Inc(x, 8);
        end;
      end;

      if doHorz and (y <> 0) then
      begin
        if x0 > 0 then x := x0 - 8 else x := 0;
        while x < xEnd2 do
        begin
          if ((y mod tuSize) = 0) and (doneHL[SegIndex(x, y)] = 0) then
          begin
            if g_DbfTrace then
              WriteLn('HLUMA x=', x, ' y=', y);
            FilterLuma(pY + y * strideY + x, strideY, 1, beta, tc, tc);
            doneHL[SegIndex(x, y)] := 1;
          end;
          Inc(x, 8);
        end;
      end;

      Inc(y, 8);
    end;

    { Chroma }
    if doVert then
    begin
      y := y0;
      while y < yEnd do
      begin
        if x0 > 0 then x := x0 else x := 8 * chH;
        while x < xEnd do
        begin
          if ((x mod tuSize) = 0) and (doneVC[SegIndex(x, y)] = 0) then
          begin
            FilterChroma(pU + (y div chV) * strideU + (x div chH), 1, strideU, tcCb, tcCb);
            FilterChroma(pV + (y div chV) * strideV + (x div chH), 1, strideV, tcCr, tcCr);
            doneVC[SegIndex(x, y)] := 1;
          end;
          Inc(x, 8 * chH);
        end;
        Inc(y, 8 * chV);
      end;
    end;

    if doHorz then
    begin
      y := y0;
      while y < yEnd do
      begin
        if y <> 0 then
        begin
          if x0 > 0 then x := x0 - 8 * chH else x := 0;
          xEnd2 := xEnd;
          if xEnd <> W then Dec(xEnd2, 8 * chH);
          while x < xEnd2 do
          begin
            if ((y mod tuSize) = 0) and (doneHC[SegIndex(x, y)] = 0) then
            begin
              FilterChroma(pU + (y div chV) * strideU + (x div chH), strideU, 1, tcCb, tcCb);
              FilterChroma(pV + (y div chV) * strideV + (x div chH), strideV, 1, tcCr, tcCr);
              doneHC[SegIndex(x, y)] := 1;
            end;
            Inc(x, 8 * chH);
          end;
        end;
        Inc(y, 8 * chV);
      end;
    end;

    Inc(x0, ctbSize);
  end;
end;

procedure TDeblockCtx.RunPhaseA(t: Integer);
var
  r: Integer;
begin
  for r := TopRow[t] to BotRow[t] do
  begin
    if (r = TopRow[t]) and (r > 0) then
      RunBand(r * ctbSize, True, False)    { first row: horizontals wait for phase B }
    else if r * ctbSize < H then
      RunBand(r * ctbSize, True, True);
  end;
end;

procedure TDeblockCtx.RunPhaseB(t: Integer);
begin
  if (TopRow[t] > 0) and (TopRow[t] <= BotRow[t]) and (TopRow[t] * ctbSize < H) then
    RunBand(TopRow[t] * ctbSize, False, True);
end;

type
  TDeblockWorker = class(TThread)
  public
    Index : Integer;
    Ctx : TDeblockCtx;
    StartEvent : TSimpleEvent;
    DoneEvent : TSimpleEvent;
    GoBEvent : TSimpleEvent;
    FStop : Boolean;
    constructor Create(AIndex: Integer);
    destructor Destroy; override;
    procedure Execute; override;
    procedure StopAndWait;
  end;

constructor TDeblockWorker.Create(AIndex: Integer);
begin
  inherited Create(True);
  Index := AIndex;
  FStop := False;
  StartEvent := TSimpleEvent.Create;
  DoneEvent := TSimpleEvent.Create;
  GoBEvent := TSimpleEvent.Create;
end;

destructor TDeblockWorker.Destroy;
begin
  StartEvent.Free;
  DoneEvent.Free;
  GoBEvent.Free;
  inherited Destroy;
end;

procedure TDeblockWorker.Execute;
begin
  while True do
  begin
    StartEvent.WaitFor(Infinite);
    StartEvent.ResetEvent;
    if FStop then Break;
    Ctx.RunPhaseA(Index);
    DoneEvent.SetEvent;
    GoBEvent.WaitFor(Infinite);
    GoBEvent.ResetEvent;
    if FStop then Break;
    Ctx.RunPhaseB(Index);
    DoneEvent.SetEvent;
  end;
end;

procedure TDeblockWorker.StopAndWait;
begin
  FStop := True;
  StartEvent.SetEvent;
  GoBEvent.SetEvent;
  WaitFor;
end;

type
  TDeblockPool = class
  public
    FWorkers : array of TDeblockWorker;
    destructor Destroy; override;
    procedure EnsureWorkers(k: Integer);
    procedure Run(ACtx: TDeblockCtx; nTasks: Integer);
  end;

destructor TDeblockPool.Destroy;
var
  i: Integer;
begin
  for i := 0 to Length(FWorkers) - 1 do
    if FWorkers[i] <> nil then
      FWorkers[i].StopAndWait;
  for i := 0 to Length(FWorkers) - 1 do
  begin
    FWorkers[i].Free;
    FWorkers[i] := nil;
  end;
  inherited Destroy;
end;

procedure TDeblockPool.EnsureWorkers(k: Integer);
var
  old, i: Integer;
begin
  old := Length(FWorkers);
  if k <= old then Exit;
  SetLength(FWorkers, k);
  for i := old to k - 1 do
  begin
    FWorkers[i] := TDeblockWorker.Create(i + 1);   { worker i runs task i+1, task 0 stays on the caller thread }
    FWorkers[i].Start;
  end;
end;

procedure TDeblockPool.Run(ACtx: TDeblockCtx; nTasks: Integer);
var
  i: Integer;
begin
  if nTasks < 1 then nTasks := 1;
  EnsureWorkers(nTasks - 1);
  for i := 0 to nTasks - 2 do
    FWorkers[i].Ctx := ACtx;
  for i := 0 to nTasks - 2 do
    FWorkers[i].StartEvent.SetEvent;
  ACtx.RunPhaseA(0);
  for i := 0 to nTasks - 2 do
  begin
    FWorkers[i].DoneEvent.WaitFor(Infinite);
    FWorkers[i].DoneEvent.ResetEvent;
  end;
  for i := 0 to nTasks - 2 do
    FWorkers[i].GoBEvent.SetEvent;
  for i := 0 to nTasks - 2 do
  begin
    FWorkers[i].DoneEvent.WaitFor(Infinite);
    FWorkers[i].DoneEvent.ResetEvent;
  end;
end;

var
  GDeblockPool : TDeblockPool = nil;
  { The task pool is shared by every encoder/decoder in the process, so a
    second picture must not start reusing its workers while the first one is
    still being filtered. This lock serialises only the pool usage; the
    workers inside one call still run in parallel. }
  GDeblockPoolLock : TCriticalSection = nil;

procedure DeblockPictureMT(const img: TPlanarImage; ctbLog2, qpY,
  cbQpOffset, crQpOffset, betaOffsetDiv2, tcOffsetDiv2, nTasks: Integer);
var
  ctx: TDeblockCtx;
  ctbSize, ctbCols, ctbRows, base, extra, row, i: Integer;
  doneHL, doneVL, doneHC, doneVC: array of Byte;
  segW, segH: Integer;
begin
  ctbSize := 1 shl ctbLog2;
  ctbCols := (img.Width + ctbSize - 1) div ctbSize;
  ctbRows := (img.Height + ctbSize - 1) div ctbSize;
  if nTasks > ctbRows then nTasks := ctbRows;
  if nTasks > MAX_DEBLOCK_TASKS then nTasks := MAX_DEBLOCK_TASKS;
  if nTasks <= 1 then
  begin
    DeblockPicture(img, ctbLog2, qpY, cbQpOffset, crQpOffset, betaOffsetDiv2, tcOffsetDiv2);
    Exit;
  end;

  ctx := TDeblockCtx.Create;
  try
    ctx.W := img.Width;
    ctx.H := img.Height;
    ctx.ctbSize := ctbSize;
    ctx.tuSize := 1 shl ctbLog2;
    ctx.strideY := img.Y.Stride;
    ctx.strideU := img.U.Stride;
    ctx.strideV := img.V.Stride;
    ctx.pY := img.Y.Data;
    ctx.pU := img.U.Data;
    ctx.pV := img.V.Data;
    ctx.beta := BetaTable[Clip3I(0, 51, qpY + betaOffsetDiv2 * 2)];
    ctx.tc := LumaTc(qpY, tcOffsetDiv2);
    ctx.tcCb := ChromaTc(qpY, cbQpOffset, tcOffsetDiv2);
    ctx.tcCr := ChromaTc(qpY, crQpOffset, tcOffsetDiv2);
    segW := (img.Width + 7) div 8;
    segH := (img.Height + 7) div 8;
    ctx.segW := segW;
    SetLength(doneHL, segW * segH); FillChar(doneHL[0], Length(doneHL), 0);
    SetLength(doneVL, segW * segH); FillChar(doneVL[0], Length(doneVL), 0);
    SetLength(doneHC, segW * segH); FillChar(doneHC[0], Length(doneHC), 0);
    SetLength(doneVC, segW * segH); FillChar(doneVC[0], Length(doneVC), 0);
    ctx.doneHL := @doneHL[0];
    ctx.doneVL := @doneVL[0];
    ctx.doneHC := @doneHC[0];
    ctx.doneVC := @doneVC[0];

    { Spread CTB rows over the tasks; an empty range (TopRow > BotRow) is fine. }
    base := ctbRows div nTasks;
    extra := ctbRows mod nTasks;
    row := 0;
    for i := 0 to nTasks - 1 do
    begin
      ctx.TopRow[i] := row;
      if i < extra then
        ctx.BotRow[i] := row + base
      else
        ctx.BotRow[i] := row + base - 1;
      Inc(row, base);
      if i < extra then Inc(row);
    end;

    GDeblockPoolLock.Enter;
    try
      if GDeblockPool = nil then
        GDeblockPool := TDeblockPool.Create;
      GDeblockPool.Run(ctx, nTasks);
    finally
      GDeblockPoolLock.Leave;
    end;
  finally
    ctx.Free;
  end;
end;

initialization
  g_DbfTrace := GetEnvironmentVariable('H265_DBF_TRACE') <> '';
  GDeblockPoolLock := TCriticalSection.Create;

finalization
  FreeAndNil(GDeblockPool);
  FreeAndNil(GDeblockPoolLock);

end.
