unit _1260_Fabric_Inspect_Core;
{ Fabric defect detection, classical computer vision only.

  Ported from S:\ZDB2_Demo\_1260_Fabric_Inspect_Demo\FabricInspect.Core.pas.
  The unit name carries the demo number like every other file here, so two demos
  can never fight over one compiled unit.

  Why this unit exists
  --------------------
  A weaving mill inspects cloth on a light table. The three defects that cost the
  most money are the ones a human eye catches late:

    * broken warp (爆线) - one warp thread snaps: a narrow vertical strip where the
      weave stops repeating. It runs for metres, so it is found after the roll is
      already woven.
    * stain (污渍) - oil or dye drop: a low frequency dark blob that survives washing
      and fails the customer's inspection.
    * snag (抽根) - a thread pulled out of the weave: a thin bright streak with a
      direction, often the start of a run.

  None of these needs a trained network. Each one has a geometric signature that a
  row comparison, a background suppression and a connected component can find,
  which matters on a factory PC: no GPU, no model file, and every decision can be
  explained to the operator who has to cut the roll.

  The unit is free of LCL and of the database: it takes a grayscale buffer and
  returns boxes. That is what makes it testable without a screen, and the self test
  in this project does exactly that with synthetic cloth whose defects are known by
  construction.

  Port notes
  ----------
  * Delphi's `TArray<T>` generic alias does not exist in FPC 3.2.2 objective
    Pascal mode, and a generic alias in a parameter list is one of the shapes that
    has been unreliable in this port. The three element types are declared by name
    below instead.
  * `System.Types` is `Types` on this side.
  * The Z.Define.inc include is dropped: the unit uses nothing from it, and
    a path-less include would make the project depend on a search path.

  Conventions
  -----------
  * Gray image, one byte per pixel, row major, stride = Width (no padding).
  * A defect box is Left/Top/Right/Bottom inclusive, always clipped to the image.
  * Every decision is a mean over a rectangle, never a single pixel: one noisy
    pixel in a woven surface is not a defect.
  * Detectors never write at index 0 of the result array. Each one appends after
    the records already there, which is what lets three passes share one list.
  * Detectors do not judge the outermost border band, because a window that needs
    two sides cannot be evaluated there.
}

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes, Math, Types;

type
  { The three defects this detector reports. Kept as an enum rather than a string
    so a table column, a colour and a test assertion all switch exhaustively. }
  TFabricDefectKind = (fdBroken_Warp, fdStain, fdSnag);

  TFabricDefect = record
    Kind: TFabricDefectKind;
    Left, Top, Right, Bottom: Integer;
    { Score is the detector's own confidence, in [0, 1]. It is not a probability:
      it is the measured strength relative to the acceptance threshold, so an
      operator can see how far a roll was from being rejected. }
    Score: Double;
  end;

  TFabricDefects = array of TFabricDefect;

  TFabricImage = record
    Width, Height: Integer;
    Gray: TBytes;
  end;

  { Named so the component labeller can hand a growable list back to its caller:
    an open array parameter cannot be resized. }
  TBoxArray = array of TRect;

  { Element types that the Delphi original spelled `TArray<T>`. }
  TIntArray = array of Integer;
  TInt64Array = array of Int64;
  TBoolArray = array of Boolean;

  { Thresholds live in one record so a mill can tune a recipe per cloth and the
    demo can show every number it uses instead of hiding them in constants. }
  TFabricParams = record
    { Weave period in pixels: warp and weft repeat every Period px. A recipe for a
      coarser cloth only changes this and the thresholds below. }
    Period: Integer;
    { A warp pixel must be at least this much brighter than the mean of its two
      same-phase neighbours before it counts as "thread missing here". }
    Warp_Delta: Integer;
    { Shortest run of rows a warp column may be missing and still count as broken. }
    Warp_Min_Run: Integer;
    { Stain: difference against the local background, in gray levels, plus the
      smallest area worth reporting. }
    Stain_Delta: Integer;
    Stain_Min_Area: Integer;
    { Snag: brightness above the mean of its two sides, and minimum length. }
    Snag_Delta: Integer;
    Snag_Min_Length: Integer;
  end;

const
  { A recipe that matches the synthetic cloth of the self test and, in practice,
    plain cotton under diffuse light. }
  Fabric_Default_Params: TFabricParams = (
    Period: 6;
    Warp_Delta: 30;
    Warp_Min_Run: 18;
    Stain_Delta: 16;
    Stain_Min_Area: 220;
    Snag_Delta: 30;
    Snag_Min_Length: 22);

  { Border band the detectors refuse to judge. }
  Fabric_Border = 8;

function Fabric_Kind_Text(Kind_: TFabricDefectKind): string;
function Fabric_Image_Alloc(W_, H_: Integer): TFabricImage;
procedure Fabric_Image_Free(var Img_: TFabricImage);

{ Synthetic cloth with a known weave and, when asked, a known defect. The seed
  decides the noise, so a test can reproduce a failure pixel for pixel. }
procedure Fabric_Generate(out Img_: TFabricImage; W_, H_: Integer; Seed_: Integer;
  Kind_: TFabricDefectKind; Has_Defect_: Boolean; out Truth_: TFabricDefect);

{ Full inspection. Records append in the order warps, stains, snags. }
function Fabric_Detect(const Img_: TFabricImage; const P_: TFabricParams;
  out Found_: TFabricDefects): Integer;

{ Overlap test used by the self test: a detection matches the truth when its box
  covers the centre of the true defect, within a small margin. Centre coverage
  rather than IoU, because the true extent of a snag or a broken thread is a
  judgement call while its centre is not. }
function Fabric_Hit(const Found_: TFabricDefect; const Truth_: TFabricDefect): Boolean;

implementation

const
  { A detection may be off by this many pixels and still match: the box of a thin
    streak is decided by a threshold, its centre by the cloth. }
  HIT_MARGIN = 4;

function Fabric_Kind_Text(Kind_: TFabricDefectKind): string;
begin
  case Kind_ of
    fdBroken_Warp: Result := 'broken warp';
    fdStain: Result := 'stain';
    fdSnag: Result := 'snag';
  else
    Result := 'unknown';
  end;
end;

function Fabric_Image_Alloc(W_, H_: Integer): TFabricImage;
begin
  Result.Width := W_;
  Result.Height := H_;
  SetLength(Result.Gray, W_ * H_);
end;

procedure Fabric_Image_Free(var Img_: TFabricImage);
begin
  SetLength(Img_.Gray, 0);
  Img_.Width := 0;
  Img_.Height := 0;
end;

{ A tiny deterministic noise source: the self test must not depend on Random,
  because a test that fails once a week is worse than no test. }
function Hash_Noise(X_, Y_, Seed_: Integer): Integer;
var
  v: Cardinal;
begin
  { The Delphi original multiplied Integers and let the wrap happen; the same
    arithmetic is spelled in Cardinal here so no compiler picks an overflow trap
    for it on the way. }
  v := (Cardinal(X_) * 73856093) xor (Cardinal(Y_) * 19349663) xor
    (Cardinal(Seed_) * 83492791);
  v := v xor (v shr 13);
  v := v * 1274126177;
  Result := Integer((v shr 16) and $FF);
end;

procedure Fabric_Generate(out Img_: TFabricImage; W_, H_: Integer; Seed_: Integer;
  Kind_: TFabricDefectKind; Has_Defect_: Boolean; out Truth_: TFabricDefect);
var
  x, y, period, base, n, cx, cy, r: Integer;
begin
  Img_ := Fabric_Image_Alloc(W_, H_);
  Truth_.Kind := Kind_;
  Truth_.Score := 1;
  Truth_.Left := 0;
  Truth_.Top := 0;
  Truth_.Right := -1;
  Truth_.Bottom := -1;

  { Plain weave: warp every 6 px (dark), weft every 6 px (light), plus noise. A
    real cloth is not this clean, but the detector must not need it to be. }
  period := 6;
  for y := 0 to H_ - 1 do
    for x := 0 to W_ - 1 do
      begin
        base := 150;
        if (x mod period) = 0 then
            Dec(base, 55);      { warp thread, darker }
        if (y mod period) = 0 then
            Inc(base, 25);      { weft thread, lighter }
        n := Hash_Noise(x, y, Seed_) mod 13 - 6;
        Img_.Gray[y * W_ + x] := Byte(Max(0, Min(255, base + n)));
      end;

  if not Has_Defect_ then
      exit;

  case Kind_ of
    fdBroken_Warp:
      begin
        { One warp column stops being dark for a stretch of rows: narrow (one
          thread) and long. Kept inside the frame so the border band does not hide
          it. }
        cx := W_ div 2;
        cx := cx - (cx mod period);
        Truth_.Left := cx - 1;
        Truth_.Right := cx + 1;
        Truth_.Top := H_ div 5;
        Truth_.Bottom := Truth_.Top + (H_ div 2);
        for y := Truth_.Top to Truth_.Bottom do
          for x := Truth_.Left to Truth_.Right do
              Img_.Gray[y * W_ + x] := Byte(150 + Hash_Noise(x, y, Seed_ + 7) mod 9);
      end;
    fdStain:
      begin
        { A dark blob with soft edges: darkness grows towards the centre, which is
          how a drop of oil looks under diffuse light. }
        cx := W_ div 2 + 20;
        cy := H_ div 2 - 15;
        r := 26;
        Truth_.Left := Max(0, cx - r);
        Truth_.Right := Min(W_ - 1, cx + r);
        Truth_.Top := Max(0, cy - r);
        Truth_.Bottom := Min(H_ - 1, cy + r);
        for y := Truth_.Top to Truth_.Bottom do
          for x := Truth_.Left to Truth_.Right do
            begin
              n := Trunc(60 * (1 - Sqrt(Sqr(x - cx) + Sqr(y - cy)) / r));
              if n > 0 then
                  Img_.Gray[y * W_ + x] :=
                    Byte(Max(0, Integer(Img_.Gray[y * W_ + x]) - n));
            end;
      end;
    fdSnag:
      begin
        { A bright thread pulled out of the weave: thin, nearly straight, slightly
          angled, brighter than the cloth around it. }
        cx := W_ div 2 - 40;
        cy := H_ div 3;
        Truth_.Left := cx - 6;
        Truth_.Right := cx + 6;
        Truth_.Top := cy;
        Truth_.Bottom := cy + 46;
        for y := Truth_.Top to Truth_.Bottom do
          begin
            x := cx + ((y - cy) div 9);
            if (x >= 0) and (x < W_) then
                Img_.Gray[y * W_ + x] := Byte(238);
            if (x + 1 < W_) then
                Img_.Gray[y * W_ + x + 1] := Byte(200);
          end;
      end;
  end;
end;

{ ---------------------------------------------------------------- primitives }

{ Box mean over a window, through an integral image: cost independent of the
  window size. Bounds are clamped to the image, because a window at the frame edge
  is normal and must not read past the integral image. }
procedure Integral_Image(const Img_: TFabricImage; out Sum_: TInt64Array);
var
  x, y, w: Integer;
  row: Int64;
begin
  w := Img_.Width + 1;
  SetLength(Sum_, w * (Img_.Height + 1));
  for y := 1 to Img_.Height do
    begin
      row := 0;
      for x := 1 to Img_.Width do
        begin
          Inc(row, Img_.Gray[(y - 1) * Img_.Width + (x - 1)]);
          Sum_[y * w + x] := Sum_[(y - 1) * w + x] + row;
        end;
    end;
end;

function Box_Mean_Rect(const Sum_: TInt64Array; W_, H_: Integer;
  L_, T_, R_, B_: Integer): Double;
var
  w, x0, y0, x1, y1: Integer;
  total: Int64;
begin
  w := W_ + 1;
  x0 := Max(0, L_);
  y0 := Max(0, T_);
  x1 := Min(W_ - 1, R_);
  y1 := Min(H_ - 1, B_);
  if (x1 < x0) or (y1 < y0) then
      exit(0);
  total := Sum_[(y1 + 1) * w + (x1 + 1)] - Sum_[y0 * w + (x1 + 1)] -
    Sum_[(y1 + 1) * w + x0] + Sum_[y0 * w + x0];
  Result := total / ((x1 - x0 + 1) * (y1 - y0 + 1));
end;

{ A 5x5 box blur. The weave is a 6 px pattern, so a cloth pixel can sit 55 gray
  levels below the mean of a large window; comparing raw pixels with a large
  background would mark the whole cloth as a stain. Blurring removes the weave and
  keeps the blob. }
function Blur_5x5(const Img_: TFabricImage): TIntArray;
var
  x, y, i, j, sx, sy, sum, n: Integer;
begin
  { An explicit nil first: without it the compiler warns that a managed function
    result is not initialised, and the warning is right about the intent even
    though SetLength would have handled it. }
  Result := nil;
  SetLength(Result, Img_.Width * Img_.Height);
  for y := 0 to Img_.Height - 1 do
    for x := 0 to Img_.Width - 1 do
      begin
        sum := 0;
        n := 0;
        for j := -2 to 2 do
          begin
            sy := y + j;
            if (sy < 0) or (sy >= Img_.Height) then
                continue;
            for i := -2 to 2 do
              begin
                sx := x + i;
                if (sx < 0) or (sx >= Img_.Width) then
                    continue;
                Inc(sum, Img_.Gray[sy * Img_.Width + sx]);
                Inc(n);
              end;
          end;
        Result[y * Img_.Width + x] := sum div Max(1, n);
      end;
end;

{ Connected components over a boolean mask, 4-connected, iterative flood fill:
  recursion on a 1000x1000 mask would overflow the stack. }
procedure Components(var Mask_: TBoolArray; W_, H_: Integer;
  out Boxes_: TBoxArray; out Count_: Integer);
var
  stack: TIntArray;
  sp, idx, x, y, nx, ny, l, t, r, b: Integer;
begin
  Count_ := 0;
  SetLength(Boxes_, 0);
  SetLength(stack, W_ * H_);
  for y := 0 to H_ - 1 do
    for x := 0 to W_ - 1 do
      begin
        idx := y * W_ + x;
        if not Mask_[idx] then
            continue;
        sp := 0;
        stack[sp] := idx;
        Mask_[idx] := False;
        l := x; r := x; t := y; b := y;
        while sp >= 0 do
          begin
            idx := stack[sp];
            Dec(sp);
            nx := idx mod W_;
            ny := idx div W_;
            if nx < l then l := nx;
            if nx > r then r := nx;
            if ny < t then t := ny;
            if ny > b then b := ny;
            if (nx > 0) and Mask_[idx - 1] then
              begin
                Mask_[idx - 1] := False;
                Inc(sp);
                stack[sp] := idx - 1;
              end;
            if (nx < W_ - 1) and Mask_[idx + 1] then
              begin
                Mask_[idx + 1] := False;
                Inc(sp);
                stack[sp] := idx + 1;
              end;
            if (ny > 0) and Mask_[idx - W_] then
              begin
                Mask_[idx - W_] := False;
                Inc(sp);
                stack[sp] := idx - W_;
              end;
            if (ny < H_ - 1) and Mask_[idx + W_] then
              begin
                Mask_[idx + W_] := False;
                Inc(sp);
                stack[sp] := idx + W_;
              end;
          end;
        SetLength(Boxes_, Count_ + 1);
        Boxes_[Count_] := Rect(l, t, r, b);
        Inc(Count_);
      end;
end;

{ ---------------------------------------------------------------- detectors }

{ Broken warp.

  Evidence is per row, not per column: a warp pixel must be brighter than the mean
  of the two same-phase pixels beside it in the same row. That keeps both sides in
  the same lighting, which a column mean cannot promise across a long roll. The
  longest vertical run of such rows is the defect. }
function Detect_Broken_Warp(const Img_: TFabricImage; const P_: TFabricParams;
  var Out_: TFabricDefects): Integer;
const
  { A snapped thread exposes the cloth underneath; it does not turn white. A very
    bright run is a pulled thread and belongs to the snag detector: the two may not
    claim the same evidence. }
  MAX_MISSING_LEVEL = 210;
var
  x, y, period, ref, run, run_top, best_run, best_x, best_top, val: Integer;
  gap: Integer;
  missing: Boolean;
begin
  Result := 0;
  period := Max(2, P_.Period);
  best_run := 0;
  best_x := -1;
  best_top := 0;
  for x := period to Img_.Width - 1 - period do
    begin
      run := 0;
      gap := 0;
      run_top := 0;
      for y := 0 to Img_.Height - 1 do
        begin
          ref := (Integer(Img_.Gray[y * Img_.Width + (x - period)]) +
            Integer(Img_.Gray[y * Img_.Width + (x + period)])) div 2;
          val := Img_.Gray[y * Img_.Width + x];
          missing := ((val - ref) > P_.Warp_Delta) and (val <= MAX_MISSING_LEVEL);
          if missing then
            begin
              { A break tolerates the rows where the weft makes both neighbours
                brighter than the exposed cloth; without the tolerance a real break
                is reported as a string of five row fragments. }
              if run = 0 then
                  run_top := Max(0, y - gap);
              Inc(run, gap + 1);
              gap := 0;
              if run > best_run then
                begin
                  best_run := run;
                  best_x := x;
                  best_top := run_top;
                end;
            end
          else if run > 0 then
            begin
              Inc(gap);
              if gap >= period then
                begin
                  run := 0;
                  gap := 0;
                end;
            end;
        end;
    end;

  { Threads are two or three pixels wide, so the columns next to a broken one pass
    the same test; the accepted answer is one box per group. }
  if (best_x >= 0) and (best_run >= P_.Warp_Min_Run) then
    begin
      SetLength(Out_, Length(Out_) + 1);
      Out_[High(Out_)].Kind := fdBroken_Warp;
      Out_[High(Out_)].Left := Max(0, best_x - 2);
      Out_[High(Out_)].Right := Min(Img_.Width - 1, best_x + period - 1);
      Out_[High(Out_)].Top := best_top;
      Out_[High(Out_)].Bottom := Min(Img_.Height - 1, best_top + best_run - 1);
      Out_[High(Out_)].Score := Min(1.0, best_run / Max(1.0, P_.Warp_Min_Run * 2.0));
      Inc(Result);
    end;
end;

{ Stains.

  The background is a large box mean of the blurred cloth: bigger than any stain,
  smaller than the lighting gradient across the roll. A pixel far below its own
  background is stain evidence; components large enough, and not the frame itself,
  are reported. }
function Detect_Stains(const Img_: TFabricImage; const P_: TFabricParams;
  var Out_: TFabricDefects): Integer;
const
  HALF = 32;
var
  blur: TIntArray;
  pre: TFabricImage;
  sum: TInt64Array;
  mask: TBoolArray;
  boxes: TBoxArray;
  n, i, x, y, area, l, r, t, b: Integer;
  bg, diff: Double;
begin
  Result := 0;
  blur := Blur_5x5(Img_);
  pre := Fabric_Image_Alloc(Img_.Width, Img_.Height);
  for i := 0 to (Img_.Width * Img_.Height) - 1 do
      pre.Gray[i] := Byte(blur[i]);
  Integral_Image(pre, sum);
  Fabric_Image_Free(pre);

  SetLength(mask, Img_.Width * Img_.Height);
  for y := 0 to Img_.Height - 1 do
    begin
      t := Max(0, y - HALF);
      b := Min(Img_.Height - 1, y + HALF);
      for x := 0 to Img_.Width - 1 do
        begin
          l := Max(0, x - HALF);
          r := Min(Img_.Width - 1, x + HALF);
          bg := Box_Mean_Rect(sum, Img_.Width, Img_.Height, l, t, r, b);
          diff := bg - blur[y * Img_.Width + x];
          mask[y * Img_.Width + x] := diff > P_.Stain_Delta;
        end;
    end;
  Components(mask, Img_.Width, Img_.Height, boxes, n);
  for i := 0 to n - 1 do
    begin
      area := (boxes[i].Right - boxes[i].Left + 1) * (boxes[i].Bottom - boxes[i].Top + 1);
      if area < P_.Stain_Min_Area then
          continue;
      { A component that reaches the frame edge is the frame, not a stain. }
      if (boxes[i].Left = 0) or (boxes[i].Top = 0) or
        (boxes[i].Right = Img_.Width - 1) or (boxes[i].Bottom = Img_.Height - 1) then
          continue;
      SetLength(Out_, Length(Out_) + 1);
      Out_[High(Out_)].Kind := fdStain;
      Out_[High(Out_)].Left := boxes[i].Left;
      Out_[High(Out_)].Top := boxes[i].Top;
      Out_[High(Out_)].Right := boxes[i].Right;
      Out_[High(Out_)].Bottom := boxes[i].Bottom;
      Out_[High(Out_)].Score := Min(1.0, area / (P_.Stain_Min_Area * 3.0));
      Inc(Result);
    end;
end;

{ Snags.

  A thin bright line cannot be found against a square window, because the window
  contains the line and averages it away. Comparing with the mean of the two sides
  removes the cloth and keeps the thread. Pixels whose side window is empty - the
  border band - are not judged at all. }
function Detect_Snags(const Img_: TFabricImage; const P_: TFabricParams;
  var Out_: TFabricDefects): Integer;
const
  HALF = 3;
var
  sum: TInt64Array;
  mask: TBoolArray;
  boxes: TBoxArray;
  n, i, x, y, longest: Integer;
  side_a, side_b: Double;
begin
  Result := 0;
  Integral_Image(Img_, sum);
  SetLength(mask, Img_.Width * Img_.Height);
  for y := HALF to Img_.Height - 1 - HALF do
    for x := HALF to Img_.Width - 1 - HALF do
      begin
        side_a := Box_Mean_Rect(sum, Img_.Width, Img_.Height, x - HALF, y - HALF, x - 1, y + HALF);
        side_b := Box_Mean_Rect(sum, Img_.Width, Img_.Height, x + 1, y - HALF, x + HALF, y + HALF);
        mask[y * Img_.Width + x] :=
          (((side_a + side_b) / 2) - Img_.Gray[y * Img_.Width + x]) < -P_.Snag_Delta;
      end;
  Components(mask, Img_.Width, Img_.Height, boxes, n);
  for i := 0 to n - 1 do
    begin
      longest := Max(boxes[i].Bottom - boxes[i].Top + 1, boxes[i].Right - boxes[i].Left + 1);
      if longest < P_.Snag_Min_Length then
          continue;
      { As with stains: a component touching the frame is the frame. }
      if (boxes[i].Left = 0) or (boxes[i].Top = 0) or
        (boxes[i].Right = Img_.Width - 1) or (boxes[i].Bottom = Img_.Height - 1) then
          continue;
      SetLength(Out_, Length(Out_) + 1);
      Out_[High(Out_)].Kind := fdSnag;
      Out_[High(Out_)].Left := boxes[i].Left;
      Out_[High(Out_)].Top := boxes[i].Top;
      Out_[High(Out_)].Right := boxes[i].Right;
      Out_[High(Out_)].Bottom := boxes[i].Bottom;
      Out_[High(Out_)].Score := Min(1.0, longest / (P_.Snag_Min_Length * 2.0));
      Inc(Result);
    end;
end;

function Fabric_Detect(const Img_: TFabricImage; const P_: TFabricParams;
  out Found_: TFabricDefects): Integer;
begin
  Found_ := nil;
  if (Img_.Width < 4 * P_.Period) or (Img_.Height < 4 * P_.Period) or
    (Length(Img_.Gray) < Img_.Width * Img_.Height) then
      exit(0);
  Result := 0;
  Inc(Result, Detect_Broken_Warp(Img_, P_, Found_));
  Inc(Result, Detect_Stains(Img_, P_, Found_));
  Inc(Result, Detect_Snags(Img_, P_, Found_));
end;

function Fabric_Hit(const Found_: TFabricDefect; const Truth_: TFabricDefect): Boolean;
var
  cx, cy: Integer;
begin
  if (Truth_.Right < Truth_.Left) or (Truth_.Bottom < Truth_.Top) then
      exit(False);
  if Found_.Kind <> Truth_.Kind then
      exit(False);
  cx := (Truth_.Left + Truth_.Right) div 2;
  cy := (Truth_.Top + Truth_.Bottom) div 2;
  Result := (cx >= Found_.Left - HIT_MARGIN) and (cx <= Found_.Right + HIT_MARGIN) and
    (cy >= Found_.Top - HIT_MARGIN) and (cy <= Found_.Bottom + HIT_MARGIN);
end;

end.
