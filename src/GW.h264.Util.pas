{ Shared numeric helpers and the DSP dispatch object.
  Provides Min/Max/clip3/Median and log2 helpers, pointer swaps, and the global
  DSP function table shared by encoder and decoder (including 4x4/8x8/16x16
  pixel movement). fev_malloc returns 64-byte aligned storage and must be
  released with fev_free; DSP is initialized by pixel_init/motion_compensate_init. }
unit GW.h264.Util;

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}
{$I GW.h264.Platform.inc}

interface

uses
  GW.h264.Types, Math, Z.Core;

function fev_malloc(Size: uint32_t): Pointer;
procedure fev_free(PTR: Pointer);

function Min(const a, b: int32_t): int32_t;
function Max(const a, b: int32_t): int32_t;
function clip3(const a, b, c: int32_t): int32_t; // lower bound, value, upper bound
function Median(const x, y, Z: int32_t): int16_t;
function num2log2(n: int32_t): uint8_t;
procedure swap_ptr(var a, b: Pointer); overload;
procedure swap_ptr(var a, b: uint8_p); overload;

type
  mbcmp_func_t = function(pix1, pix2: uint8_p; stride: int32_t): int32_t;
  mbstat_func_t = function(pix: uint8_p): UInt32;
  pixmove_func_t = procedure(pix1, pix2: uint8_p; stride: int32_t);
  pixoper_func_t = procedure(pix1, pix2: uint8_p; Diff: int16_p);
  pixavg_func_t = procedure(src1, src2, dest: uint8_p; stride: int32_t);
  mc_chroma_func_t = procedure(Src, Dst: uint8_p; const stride: int32_t; coef: uint8_p);

  { Runtime SIMD capability and coverage. The codec never assumes a feature is
    present just because the binary was compiled with H264_X64_SIMD: every
    accelerated path is gated by these flags and always retains a Pascal
    fallback. }
  TH264SimdInfo = record
    Features: UInt32;
    LevelName: string;
    Sse2: Boolean;
    Ssse3: Boolean;
    Sse41: Boolean;
    Avx: Boolean;
    Avx2: Boolean;
    Transform4x4: Boolean;
    PixelOps: Boolean;
    Sad: Boolean;
    Intra4x4: Boolean;
    Intra8x8: Boolean;
    Intra16: Boolean;
    Deblock: Boolean;
    { True only when this binary was compiled with the Win64 x86-64 kernels.
      False means the binary is a pure Pascal build, even if it runs on Win64. }
    X64Kernels: Boolean;
  end;

  TDSP = class(TCore_Object_Intermediate)
  public
    sad_16x16, sad_8x8, sad_4x4, ssd_16x16, ssd_8x8, satd_4x4, satd_8x8, satd_16x16: mbcmp_func_t;
    var_16x16: mbstat_func_t;
    pixel_load_16x16, pixel_load_8x8, pixel_save_16x16, pixel_save_8x8: pixmove_func_t;
    pixel_load_4x4, pixel_save_4x4: pixmove_func_t;
    pixel_add_4x4, pixel_sub_4x4: pixoper_func_t;
    pixel_avg_16x16: pixavg_func_t;
    pixel_avg_8x8: pixavg_func_t;
    pixel_loadu_16x16: pixmove_func_t;
    mc_chroma_8x8: mc_chroma_func_t;
    constructor Create;
  end;

var
  H264_SIMD_SSE2: Boolean = False;
  H264_SIMD_SSSE3: Boolean = False;
  H264_SIMD_SSE41: Boolean = False;
  H264_SIMD_AVX: Boolean = False;
  H264_SIMD_AVX2: Boolean = False;

  { Per-family dispatch switches. They follow CPU capability by default and
    allow a single binary to isolate one accelerated family during
    bit-exactness debugging (H264_SIMD_NO_TRANSFORM, _NO_PIXEL, _NO_INTRA,
    _NO_DEBLOCK). Production code leaves all of them enabled. }
  H264_SIMD_TRANSFORM_ENABLED: Boolean = False;
  H264_SIMD_PIXEL_ENABLED: Boolean = False;
  H264_SIMD_INTRA_ENABLED: Boolean = False;
  H264_SIMD_INTRA16_ENABLED: Boolean = False;
  H264_SIMD_DEBLOCK_ENABLED: Boolean = False;

function H264_SIMD_Features: UInt32;
function H264_SIMD_LevelName: string;
function H264_SIMD_HasX64Kernels: Boolean;
function H264_SIMD_Info: TH264SimdInfo;
function H264_SIMD_Summary: string;

var
  DSP: TDSP;

implementation

uses
  SysUtils, GW.h264.Pixel_LIB, GW.h264.Motion_comp;

{$IF Defined(H264_X64_SIMD)}
{ The unified SIMD object is linked exactly once, here, and shared by all
  H.264 units. Keeping one object avoids duplicate symbol definitions when the
  decoder, encoder and FMX demo are linked into the same executable. }
{$L h264_simd_x64.obj}
function h264_cpu_features: UInt32; external name 'h264_cpu_features';
{$IFEND}

var
  g_simd_features: UInt32 = 0;

procedure H264_SIMD_Init;
var
  force_pascal: string;
begin
  { Diagnostic A/B switch: H264_SIMD_FORCE_PASCAL=1 keeps the binary identical
    but disables every accelerated path, which lets the same test program
    compare SIMD and Pascal throughput without rebuilding. }
  force_pascal := GetEnvironmentVariable('H264_SIMD_FORCE_PASCAL');
  if force_pascal <> '' then
      g_simd_features := 0
  else
    begin
{$IF Defined(H264_X64_SIMD)}
      g_simd_features := h264_cpu_features;
{$ELSE}
      g_simd_features := 0;
{$IFEND}
    end;
  H264_SIMD_SSE2 := (g_simd_features and 1) <> 0;
  H264_SIMD_SSSE3 := (g_simd_features and 2) <> 0;
  H264_SIMD_SSE41 := (g_simd_features and 4) <> 0;
  H264_SIMD_AVX := (g_simd_features and 8) <> 0;
  H264_SIMD_AVX2 := (g_simd_features and 16) <> 0;

  H264_SIMD_TRANSFORM_ENABLED := H264_SIMD_SSE2;
  H264_SIMD_PIXEL_ENABLED := H264_SIMD_SSE2;
  H264_SIMD_INTRA_ENABLED := H264_SIMD_SSE2;
  H264_SIMD_INTRA16_ENABLED := H264_SIMD_INTRA_ENABLED;
  H264_SIMD_DEBLOCK_ENABLED := H264_SIMD_SSE2;
  if GetEnvironmentVariable('H264_SIMD_NO_TRANSFORM') = '1' then
      H264_SIMD_TRANSFORM_ENABLED := False;
  if GetEnvironmentVariable('H264_SIMD_NO_PIXEL') = '1' then
      H264_SIMD_PIXEL_ENABLED := False;
  if GetEnvironmentVariable('H264_SIMD_NO_INTRA') = '1' then
      H264_SIMD_INTRA_ENABLED := False;
  if GetEnvironmentVariable('H264_SIMD_NO_INTRA16') = '1' then
      H264_SIMD_INTRA16_ENABLED := False;
  if GetEnvironmentVariable('H264_SIMD_NO_DEBLOCK') = '1' then
      H264_SIMD_DEBLOCK_ENABLED := False;
end;

function H264_SIMD_Features: UInt32;
begin
  Result := g_simd_features;
end;

function H264_SIMD_LevelName: string;
begin
  if H264_SIMD_AVX2 then
      Result := 'AVX2'
  else if H264_SIMD_AVX then
      Result := 'AVX'
  else if H264_SIMD_SSE41 then
      Result := 'SSE4.1'
  else if H264_SIMD_SSSE3 then
      Result := 'SSSE3'
  else if H264_SIMD_SSE2 then
      Result := 'SSE2'
  else
      Result := 'Pascal';
end;

function H264_SIMD_HasX64Kernels: Boolean;
begin
{$IF Defined(H264_X64_SIMD)}
  Result := True;
{$ELSE}
  Result := False;
{$IFEND}
end;

function H264_SIMD_Info: TH264SimdInfo;
begin
  Result.Features := g_simd_features;
  Result.LevelName := H264_SIMD_LevelName;
  Result.X64Kernels := H264_SIMD_HasX64Kernels;
  Result.Sse2 := H264_SIMD_SSE2;
  Result.Ssse3 := H264_SIMD_SSSE3;
  Result.Sse41 := H264_SIMD_SSE41;
  Result.Avx := H264_SIMD_AVX;
  Result.Avx2 := H264_SIMD_AVX2;
  Result.Transform4x4 := H264_SIMD_TRANSFORM_ENABLED;
  Result.PixelOps := H264_SIMD_PIXEL_ENABLED;
  Result.Sad := H264_SIMD_PIXEL_ENABLED;
  Result.Intra4x4 := H264_SIMD_INTRA_ENABLED and H264_SIMD_SSSE3; // TOP/LEFT/DC/DDL
  Result.Intra8x8 := H264_SIMD_INTRA_ENABLED;                    // chroma TOP/LEFT
  Result.Intra16 := H264_SIMD_INTRA16_ENABLED;                   // luma TOP/LEFT/PLANE
  Result.Deblock := H264_SIMD_DEBLOCK_ENABLED;          // scalar x64 luma edge blocks
end;

function H264_SIMD_Summary: string;
var
  s: string;
begin
  if H264_SIMD_HasX64Kernels then
      s := 'x64 cpu ' + H264_SIMD_LevelName + ' |'
  else
      s := 'pure pascal |';
  if H264_SIMD_Info.Transform4x4 then s := s + ' transform4x4';
  if H264_SIMD_Info.PixelOps then s := s + ' pixel';
  if H264_SIMD_Info.Sad then s := s + ' sad satd';
  if H264_SIMD_Info.Intra4x4 then s := s + ' intra4x4';
  if H264_SIMD_Info.Intra8x8 then s := s + ' intra8x8';
  if H264_SIMD_Info.Intra16 then s := s + ' intra16';
  if H264_SIMD_Info.Deblock then s := s + ' deblock';
  Result := s;
end;

(* ******************************************************************************
  evx_malloc, evx_mfree
  memory allocation with address aligned to 16-uint8_t boundaries
  ****************************************************************************** *)
function fev_malloc(Size: uint32_t): Pointer;
const
  alignment = 64;
var
  PTR: Pointer;
begin
  PTR := GetMemory(Size + alignment);
  Result := MemoryAlign(PTR, alignment);
  if Result = PTR then
      inc(uint8_p(Result), alignment);
  (uint8_p(Result) - 1)^ := nativeUInt(Result) - nativeUInt(PTR);
end;

procedure fev_free(PTR: Pointer);
begin
  if PTR = nil then
      Exit;
  dec(uint8_p(PTR), uint8_p(nativeUInt(PTR) - 1)^);
  FreeMemory(PTR);
  PTR := nil;
end;

function Min(const a, b: int32_t): int32_t;
begin
  if a < b then
      Result := a
  else
      Result := b;
end;

function Max(const a, b: int32_t): int32_t;
begin
  if a >= b then
      Result := a
  else
      Result := b;
end;

function clip3(const a, b, c: int32_t): int32_t;
begin
  if b < a then
      Result := a
  else if b > c then
      Result := c
  else
      Result := b;
end;

function Median(const x, y, Z: int32_t): int16_t;
begin
  Result := x + y + Z - Min(x, Min(y, Z)) - Max(x, Max(y, Z));
end;

function num2log2(n: int32_t): uint8_t;
begin
  Result := Ceil(Log2(n));
end;

procedure swap_ptr(var a, b: Pointer);
var
  t: Pointer;
begin
  t := a;
  a := b;
  b := t;
end;

procedure swap_ptr(var a, b: uint8_p);
var
  t: uint8_p;
begin
  t := a;
  a := b;
  b := t;
end;

constructor TDSP.Create;
begin
  pixel_init;
  motion_compensate_init;

  sad_16x16 := GW.h264.Pixel_LIB.sad_16x16;
  sad_8x8 := GW.h264.Pixel_LIB.sad_8x8;
  sad_4x4 := GW.h264.Pixel_LIB.sad_4x4;
  satd_16x16 := GW.h264.Pixel_LIB.satd_16x16;
  satd_8x8 := GW.h264.Pixel_LIB.satd_8x8;
  satd_4x4 := GW.h264.Pixel_LIB.satd_4x4;
  ssd_16x16 := GW.h264.Pixel_LIB.ssd_16x16;
  ssd_8x8 := GW.h264.Pixel_LIB.ssd_8x8;
  var_16x16 := GW.h264.Pixel_LIB.var_16x16;

  pixel_loadu_16x16 := GW.h264.Pixel_LIB.pixel_loadu_16x16;
  pixel_load_16x16 := GW.h264.Pixel_LIB.pixel_load_16x16;
  pixel_load_8x8 := GW.h264.Pixel_LIB.pixel_load_8x8;
  pixel_save_16x16 := GW.h264.Pixel_LIB.pixel_save_16x16;
  pixel_save_8x8 := GW.h264.Pixel_LIB.pixel_save_8x8;
  pixel_load_4x4 := GW.h264.Pixel_LIB.pixel_load_4x4;
  pixel_save_4x4 := GW.h264.Pixel_LIB.pixel_save_4x4;
  pixel_add_4x4 := GW.h264.Pixel_LIB.pixel_add_4x4;
  pixel_sub_4x4 := GW.h264.Pixel_LIB.pixel_sub_4x4;
  pixel_avg_16x16 := GW.h264.Pixel_LIB.pixel_avg_16x16;
  pixel_avg_8x8 := GW.h264.Pixel_LIB.pixel_avg_8x8;

  mc_chroma_8x8 := GW.h264.Motion_comp.mc_chroma_8x8;
end;

initialization

H264_SIMD_Init;
if DSP = nil then
    DSP := TDSP.Create;

finalization

DisposeObject(DSP);
DSP := nil;

end.
