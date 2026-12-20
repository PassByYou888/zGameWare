unit GW.h265.Simd;
{ x64 SIMD acceleration for the H.265 codec.

  The assembler kernels live in h265_simd_x64.s and are linked in as one COFF
  object, exactly like the H.264 side does it. Each entry point keeps the
  Pascal result bit for bit: transforms use the same shifts and int16 clips,
  the residual adder clips in the same order, planar prediction evaluates the
  same integer expression. That is what allows the encoder and the decoder to
  share one switch and still produce byte identical streams.

  Platform policy - why the gate is "Windows x64", not just "x64":

  * the .s sources are Microsoft x64 assembler: arguments arrive in rcx, rdx,
    r8, r9, xmm6..xmm15 are non-volatile, and the output is a COFF object.
  * FPC x86_64-win64 and Delphi Win64 both use exactly that ABI, so both link
    the object file and both get the accelerated kernels.
  * Linux64 and macOS also define CPUX64, but their ABI is SysV (different
    argument registers, no shadow space) and their objects are ELF/Mach-O.
    Attempting to link the COFF file there fails outright ("Invalid compiler
    directive: '$L'"). They must stay on Pascal.
  * Win32, Android32 (ARM) and Android64 (ARM64) never define CPUX64, so they
    fall through to Pascal as well.

  Consequently H265_X64_ASM is defined only for MSWINDOWS + CPUX64. Every
  other target compiles the very same source, the wrappers below simply return
  False, and the codec uses its Pascal kernels - identical output, lower speed.

  Dispatch is a plain boolean test in front of the Pascal body, so setting
  H265_SIMD_FORCE_PASCAL=1 (or one of the per-family NO_ variables) gives an
  A/B run without recompiling. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{ Target gate: linker-compatible assembler kernels are available.
  The two conditions are independent and both are required:
    1. CPU must be AMD64 / Intel 64 (Delphi: CPUX64, FPC: CPUX86_64 or CPUX64).
    2. Target must be Windows, because the .obj files are COFF and the code
       follows the Microsoft x64 ABI.
  Anything else - Win32/i386, ARM32, ARM64, Linux64, macOS, iOS - keeps
  H265_X64_ASM undefined and runs the Pascal kernels. }
{$IFDEF MSWINDOWS}
  {$IFDEF CPUX64}
    {$DEFINE H265_X64_ASM}
  {$ENDIF}
  {$IFDEF CPUX86_64}   { FPC spelling, harmless duplicate for Delphi }
    {$DEFINE H265_X64_ASM}
  {$ENDIF}
{$ENDIF}

{ Compile-time escape hatch. Define H265_NO_ASM (Delphi: -DH265_NO_ASM,
  FPC: -dH265_NO_ASM) to drop the assembler kernels even on Win64, e.g. to
  validate the Pascal path on a machine whose CPU flags look suspicious. The
  runtime switches (H265_SIMD_FORCE_PASCAL and the per-family NO_ variables)
  remain the faster way to do the same A/B without a rebuild. }
{$IFDEF H265_NO_ASM}
  {$UNDEF H265_X64_ASM}
{$ENDIF}

interface

uses
  SysUtils, Z.Core, GW.h265.Types;

type
  TH265SimdInfo = record
    Features : LongWord;
    Sse2     : Boolean;
    Ssse3    : Boolean;
    Sse41    : Boolean;
    Avx      : Boolean;
    Avx2     : Boolean;
    Transform: Boolean;
    Residual : Boolean;
    Intra    : Boolean;
    Deblock  : Boolean;
    Active   : Boolean;
    { True when this build actually contains the Windows x64 object files.
      Active can still be False if the CPU lacks SSE2 or a NO_ switch is set. }
    AsmLinked: Boolean;
  end;

var
  { Master switch, plus one switch per kernel family. All of them default to
    off until H265_SIMD_Init runs, so a build without the object file simply
    keeps using Pascal. }
  H265_SIMD_ENABLED           : Boolean = False;
  H265_SIMD_TRANSFORM_ENABLED : Boolean = False;
  H265_SIMD_RESIDUAL_ENABLED  : Boolean = False;
  H265_SIMD_INTRA_ENABLED     : Boolean = False;
  H265_SIMD_DEBLOCK_ENABLED   : Boolean = False;

function  H265_SIMD_Info: TH265SimdInfo;
function  H265_SIMD_LevelName: string;
function  H265_SIMD_Summary: string;
procedure H265_SIMD_Init;

{ Each wrapper returns True when the assembler kernel handled the call. False
  means the caller must run its own Pascal implementation. }
function SimdAddResidual(dst: PByte; dstStride: Integer; coeffs: PInt16;
  log2N: Integer): Boolean;
function SimdIDCT(src: PInt16; dst: PInt16; log2N: Integer): Boolean;
function SimdFDCT(src: PInt16; dst: PInt16; log2N, stride: Integer): Boolean;
function SimdIntraPlanar(top, left: PInteger; dst: PByte; dstStride,
  size: Integer): Boolean;
function SimdDeblockLuma(pix: PByte; xStride, yStride, beta, tc0,
  tc1: Integer): Boolean;
function SimdDeblockChroma(pix: PByte; xStride, yStride, tc0,
  tc1: Integer): Boolean;

implementation

uses
  GW.h265.Tables;

{$IFDEF H265_X64_ASM}
{$L h265_simd_x64.obj}

function h265_cpu_features: LongWord; external name 'h265_cpu_features';
procedure h265_add_residual_x64(dst: PByte; stride: Integer; coeffs: PInt16;
  n: Integer); external name 'h265_add_residual_x64';
procedure h265_idct_x64(src: PInt16; dst: PInt16; log2N: Integer;
  mat: Pointer); external name 'h265_idct_x64';
procedure h265_fdct_x64(src: PInt16; dst: PInt16; log2N, stride: Integer;
  mat: Pointer); external name 'h265_fdct_x64';
procedure h265_intra_planar_x64(top, left: PInteger; dst: PByte;
  stride, size: Integer); external name 'h265_intra_planar_x64';
{$L h265_xform_avx2.obj}

procedure h265_idct_avx2(src: PInt16; dst: PInt16; log2N: Integer;
  tbl: Pointer); external name 'h265_idct_avx2';
procedure h265_fdct_avx2(src: PInt16; dst: PInt16; log2N, stride: Integer;
  tbl: Pointer); external name 'h265_fdct_avx2';
{$L h265_deblock_x64.obj}

procedure h265_deblock_luma_x64(pix: PByte; xStride, yStride, beta, tc0,
  tc1: Integer); external name 'h265_deblock_luma_x64';
procedure h265_deblock_chroma_x64(pix: PByte; xStride, yStride, tc0,
  tc1: Integer); external name 'h265_deblock_chroma_x64';
{$ENDIF}

type
  { Coefficient tables for the AVX2 transform kernels (h265_xform_avx2.s).
    The record layout is mirrored by fixed offsets in the assembler source;
    do not reorder the fields. }
  TH265XformTables = record
    FdctP1: array[0..15, 0..15] of Int32;   // pair packed words [T[k][2p], T[k][2p+1]]
    FdctP2: array[0..15, 0..15] of Int32;   // T[y][k]
    IdctP1: array[0..15, 0..15] of Int32;   // g_idct32[k*step][out]
    IdctM8: array[0..31, 0..31] of ShortInt; // copy of g_idct32, row stride 32 bytes
  end;
  TFlatMat16 = array[0..31, 0..31] of Int16;
  PFlatMat16 = ^TFlatMat16;

var
  GInfo: TH265SimdInfo;
  GInitDone: Boolean = False;
  GXformAvx2: Boolean = False;
  GXformTab: array[2..5] of TH265XformTables;

const
  SIMD_SSE2   = 1;
  SIMD_SSSE3  = 2;
  SIMD_SSE41  = 4;
  SIMD_AVX    = 8;
  SIMD_AVX2   = 16;

{ Delphi's BoolToStr has no user-supplied strings overload, so the summary line
  uses these two helpers instead. }
function OnOff(v: Boolean): string;
begin
  if v then
    Result := 'on'
  else
    Result := 'off';
end;

function AsmOrPascal(v: Boolean): string;
begin
  if v then
    Result := 'asm-x64'
  else
    Result := 'pascal';
end;

function EnvFlag(const name: string): Boolean;
begin
  Result := GetEnvironmentVariable(name) <> '';
end;

function FDCTMatrix(log2N: Integer): Pointer;
begin
  case log2N of
    2: Result := @g_t4;
    3: Result := @g_t8;
    4: Result := @g_t16;
  else
    Result := @g_t32;
  end;
end;

procedure BuildXformTables;
var
  T: PFlatMat16;
  n, log2N, step, k, p, y, ox: Integer;
  tab: ^TH265XformTables;
begin
  { Only n = 4, 8, 16: the AVX2 kernels are used for log2N 3 and 4, the
    16x16 fields cannot hold the 32x32 tables (log2N 5 keeps the old kernel). }
  for log2N := 2 to 4 do
  begin
    case log2N of
      2: T := PFlatMat16(@g_t4);
      3: T := PFlatMat16(@g_t8);
    else
      T := PFlatMat16(@g_t16);
    end;
    n := 1 shl log2N;
    step := 32 div n;
    tab := @GXformTab[log2N];
    FillChar(tab^, SizeOf(tab^), 0);
    for y := 0 to n - 1 do
      for k := 0 to n - 1 do
        tab^.FdctP2[y, k] := T^[y, k];
    for p := 0 to (n div 2) - 1 do
      for k := 0 to n - 1 do
        tab^.FdctP1[p, k] := (Int32(T^[k, 2 * p]) and $FFFF) or
          (Int32(T^[k, 2 * p + 1]) shl 16);
    for ox := 0 to n - 1 do
      for k := 0 to n - 1 do
        tab^.IdctP1[ox, k] := g_idct32[k * step, ox];
    CopyPtr(@g_idct32[0][0], @tab^.IdctM8[0, 0], SizeOf(tab^.IdctM8));
  end;
end;

procedure H265_SIMD_Init;
var
  f: LongWord;
begin
  FillChar(GInfo, SizeOf(GInfo), 0);
  f := 0;
{$IFDEF H265_X64_ASM}
  { Only a Windows x64 build carries the object files, so only there can the
    CPU be probed for SSE2/SSE4.1. Other targets keep Features = 0, which
    makes every family switch False and forces the Pascal path. }
  f := h265_cpu_features;
  GInfo.AsmLinked := True;
{$ENDIF}

  GInfo.Features := f;
  GInfo.Sse2  := (f and SIMD_SSE2) <> 0;
  GInfo.Ssse3 := (f and SIMD_SSSE3) <> 0;
  GInfo.Sse41 := (f and SIMD_SSE41) <> 0;
  GInfo.Avx   := (f and SIMD_AVX) <> 0;
  GInfo.Avx2  := (f and SIMD_AVX2) <> 0;

  { The residual adder and planar prediction only need SSE2; the transforms use
    PMOVSXBD / PMULLD, which is SSE4.1. }
  GInfo.Active := GInfo.Sse2 and not EnvFlag('H265_SIMD_FORCE_PASCAL');
  GInfo.Transform := GInfo.Active and GInfo.Sse41 and
    not EnvFlag('H265_SIMD_NO_TRANSFORM');
  GInfo.Residual := GInfo.Active and not EnvFlag('H265_SIMD_NO_RESIDUAL');
  GInfo.Intra := GInfo.Active and not EnvFlag('H265_SIMD_NO_INTRA');
  GInfo.Deblock := GInfo.Active and not EnvFlag('H265_SIMD_NO_DEBLOCK');

  H265_SIMD_ENABLED := GInfo.Active;
  H265_SIMD_TRANSFORM_ENABLED := GInfo.Transform;
  H265_SIMD_RESIDUAL_ENABLED := GInfo.Residual;
  H265_SIMD_INTRA_ENABLED := GInfo.Intra;
  H265_SIMD_DEBLOCK_ENABLED := GInfo.Deblock;
  GXformAvx2 := GInfo.Transform and GInfo.Avx2 and
    not EnvFlag('H265_SIMD_NO_AVX2');
  BuildXformTables;
  GInitDone := True;
end;

function H265_SIMD_Info: TH265SimdInfo;
begin
  if not GInitDone then H265_SIMD_Init;
  Result := GInfo;
end;

function H265_SIMD_LevelName: string;
begin
  if not GInitDone then H265_SIMD_Init;
  if not GInfo.Active then Exit('pascal');
  if GInfo.Sse41 then Exit('sse4.1');
  Result := 'sse2';
end;

function H265_SIMD_Summary: string;
var
  feats: string;
begin
  if not GInitDone then H265_SIMD_Init;
  feats := '';
  if GInfo.Sse2 then feats := feats + 'SSE2';
  if GInfo.Ssse3 then feats := feats + ',SSSE3';
  if GInfo.Sse41 then feats := feats + ',SSE4.1';
  if GInfo.Avx then feats := feats + ',AVX';
  if GInfo.Avx2 then feats := feats + ',AVX2';
  if feats = '' then feats := 'none';
  Result := Format('h265simd: level=%s features=%s transform=%s residual=%s ' +
    'intra=%s deblock=%s source=%s compiled=%s',
    [H265_SIMD_LevelName, feats,
     OnOff(GInfo.Transform),
     OnOff(GInfo.Residual),
     OnOff(GInfo.Intra),
     OnOff(GInfo.Deblock),
     AsmOrPascal(GInfo.Active),
     AsmOrPascal(GInfo.AsmLinked)]);
end;

{ ---------------------------------------------------------------------------
  Kernel wrappers
  --------------------------------------------------------------------------- }
function SimdAddResidual(dst: PByte; dstStride: Integer; coeffs: PInt16;
  log2N: Integer): Boolean;
begin
  Result := False;
{$IFDEF H265_X64_ASM}
  if H265_SIMD_RESIDUAL_ENABLED and (log2N >= 2) and (log2N <= 5) then
  begin
    h265_add_residual_x64(dst, dstStride, coeffs, 1 shl log2N);
    Result := True;
  end;
{$ENDIF}
end;

function SimdIDCT(src: PInt16; dst: PInt16; log2N: Integer): Boolean;
begin
  Result := False;
{$IFDEF H265_X64_ASM}
  if H265_SIMD_TRANSFORM_ENABLED and (log2N >= 2) and (log2N <= 5) then
  begin
    if GXformAvx2 and ((log2N = 3) or (log2N = 4)) then
      h265_idct_avx2(src, dst, log2N, @GXformTab[log2N])
    else
      h265_idct_x64(src, dst, log2N, @g_idct32);
    Result := True;
  end;
{$ENDIF}
end;

function SimdFDCT(src: PInt16; dst: PInt16; log2N, stride: Integer): Boolean;
begin
  Result := False;
{$IFDEF H265_X64_ASM}
  if H265_SIMD_TRANSFORM_ENABLED and (log2N >= 2) and (log2N <= 5) then
  begin
    if GXformAvx2 and (log2N >= 3) and (log2N <= 4) then
      h265_fdct_avx2(src, dst, log2N, stride, @GXformTab[log2N])
    else
      h265_fdct_x64(src, dst, log2N, stride, FDCTMatrix(log2N));
    Result := True;
  end;
{$ENDIF}
end;

function SimdIntraPlanar(top, left: PInteger; dst: PByte; dstStride,
  size: Integer): Boolean;
begin
  Result := False;
{$IFDEF H265_X64_ASM}
  if H265_SIMD_INTRA_ENABLED and ((size = 4) or (size = 8) or (size = 16) or
    (size = 32)) then
  begin
    h265_intra_planar_x64(top, left, dst, dstStride, size);
    Result := True;
  end;
{$ENDIF}
end;

{ The deblocking kernels take the threshold values straight from the caller, so
  an edge that is skipped (beta <= d0 + d3, or tc <= 0) costs one call and no
  work. Both filters are also used by the encoder, which deblocks its own
  reconstruction before it becomes a reference picture. }
function SimdDeblockLuma(pix: PByte; xStride, yStride, beta, tc0,
  tc1: Integer): Boolean;
begin
  Result := False;
{$IFDEF H265_X64_ASM}
  if H265_SIMD_DEBLOCK_ENABLED then
  begin
    h265_deblock_luma_x64(pix, xStride, yStride, beta, tc0, tc1);
    Result := True;
  end;
{$ENDIF}
end;

function SimdDeblockChroma(pix: PByte; xStride, yStride, tc0,
  tc1: Integer): Boolean;
begin
  Result := False;
{$IFDEF H265_X64_ASM}
  if H265_SIMD_DEBLOCK_ENABLED then
  begin
    h265_deblock_chroma_x64(pix, xStride, yStride, tc0, tc1);
    Result := True;
  end;
{$ENDIF}
end;

initialization
  H265_SIMD_Init;

end.
