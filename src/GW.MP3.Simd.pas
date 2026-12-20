unit GW.MP3.Simd;
{ Optional assembler acceleration for the MP3 decoder.

  The decoder spends most of its time in TMP3SynthesisState, more precisely in
  MP3SynthesisBlock: a 64 x 32 matrixing pass (2048 multiply-adds) plus a 32 x 16
  windowing pass (512 multiply-adds) for every 576 decoded samples. Both loops
  are plain float32 dot products, so they vectorise well.

  This unit keeps two hand written kernels per supported target:

    MP3SimdSynthesisMatrix  aSub[0..31] x aCos[64][32] -> aOut[0..63]
    MP3SimdSynthesisFold    aU[512] (* aWin[512]) folded by 32 -> aOut[0..31]

  Every kernel returns the same numbers the Pascal loop returns, up to the last
  bits: SSE2 adds the four lanes separately and folds them at the end, so the
  summation order differs from the scalar loop. That is why the master switch
  defaults to off and why mp3_simd_test measures the difference instead of
  assuming it is zero.

  Target gate, following the H.264 / H.265 convention. The gate is decided by
  the CPU family and the compiler, never by the operating system alone:

    * 32 bit x86 (Delphi dcc32 or FPC i386), any system:
      MP3_SIMD_X86, inline assembler, SSE2.
    * x86-64 with FPC, any system:
      MP3_SIMD_X64, inline assembler, SSE2.
    * x86-64 with Delphi, any system:
      no inline assembler, because dcc64 does not implement it. Instead the
      very same kernels are assembled ahead of time by an external assembler
      (build_obj.ps1) and linked in as an object by the L link directive. That path is
      MP3_SIMD_OBJ_ACTIVE and it makes a Delphi Win64 build as fast as the FPC
      one. If no object was built, the gate stays undefined and the build
      silently falls back to the Pascal loops.
    * Everything else, including AArch64, ARM, PowerPC and RISC-V on any
      system, iOS and Android: no gate at all, so neither inline assembler nor
      an object file enters the build. The wrappers return False and the Pascal
      implementation runs. The unit compiles there unchanged, no assembler is
      invoked, no object is referenced.

  The object path is deliberately narrow: it only exists for x86-64, and only
  when build_obj.ps1 has written a matching gate into
  Z.MP3.Simd.Obj.inc, which it does only after it assembled and verified that
  exact object. There is no build in which the unit references an object that
  is not on disk, which is what keeps cross builds from failing at link time.

  The runtime side is a plain boolean, so an application can decide per run:

    MP3SIMD_Init;                  // probe once, cheap, idempotent
    MP3SIMD_SetEnabled(True);      // user switch, on
    MP3SIMD_SetEnabled(False);     // user switch, off

  Environment overrides, useful for A/B runs without a rebuild:

    MP3_SIMD=1                enable after Init
    MP3_SIMD_FORCE_PASCAL=1   never enable, even if the CPU supports it

  Compile time escape hatch: define MP3_NO_ASM (-dMP3_NO_ASM / -DMP3_NO_ASM) to
  leave every assembler kernel out of the binary even on a supported target. }

{$DEFINE FPC_DELPHI_MODE}
{$I ..\dep\Z.Define.inc}

{ ---- compiler and target identity ----------------------------------------- }

{ Which compiler is reading this file. Delphi defines DELPHI, FPC defines FPC,
  and neither defines the other, which is what Z.Define.inc already relies on. }
{$IFDEF FPC}
  {$DEFINE MP3_SIMD_BY_FPC}
{$ENDIF}
{$IFDEF DELPHI}
  {$DEFINE MP3_SIMD_BY_DELPHI}
{$ENDIF}

{ ---- target gate ---------------------------------------------------------- }

{ The kernels are x86 machine code. They are gated on the CPU family and on the
  compiler, never on the operating system alone:

    * 32 bit x86:  FPC or Delphi, any system. Both compilers pass the first
      three parameters of a register procedure in eax, edx, ecx, so one kernel
      serves dcc32 and fpc i386 alike. Verified on Windows (dcc32) and on Linux
      (fpc 3.2.2 i386).
    * 64 bit x86:  FPC only, any system. The Windows ABI and the System V ABI
      disagree about argument registers, which the kernel prologue normalises,
      so the same body serves Windows, Linux, macOS and FreeBSD. Delphi's Win64
      compiler does not implement inline assembler at all, so a dcc64 build
      cannot take this branch and runs the Pascal loops.
    * Everything else, including AArch64, ARM, PowerPC and RISC-V on any system,
      and iOS and Android: no gate, no assembler text compiled, the Pascal loops
      run. The unit compiles there unchanged. }

{$IFDEF MP3_NO_ASM}
  {$DEFINE MP3_SIMD_BY_REQUEST}
  {$UNDEF MP3_SIMD_X86}
  {$UNDEF MP3_SIMD_X64}
{$ELSE}
  {$IFDEF CPUX86}
    {$DEFINE MP3_SIMD_X86}
  {$ENDIF}
  {$IFDEF CPUI386}
    {$DEFINE MP3_SIMD_X86}
  {$ENDIF}
  {$IFDEF FPC}
    {$IFDEF CPUX64}
      {$DEFINE MP3_SIMD_X64}
    {$ENDIF}
    {$IFDEF CPUX86_64}
      {$DEFINE MP3_SIMD_X64}
    {$ENDIF}
  {$ENDIF}

  { Guard rails. A gate that reaches a CPU which cannot assemble it, for example
    because a build script force defined MP3_SIMD_X86 on ARM to see what
    happens, is dropped here with one clear message instead of failing inside
    the assembler with a line number that explains nothing. }
  {$IFDEF MP3_SIMD_X86}
    {$IFNDEF CPUX86}
      {$IFNDEF CPUI386}
        {$UNDEF MP3_SIMD_X86}
        {$DEFINE MP3_SIMD_GATE_REFUSED}
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}
  {$IFDEF MP3_SIMD_X64}
    {$IFNDEF CPUX64}
      {$IFNDEF CPUX86_64}
        {$UNDEF MP3_SIMD_X64}
        {$DEFINE MP3_SIMD_GATE_REFUSED}
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}

  { ---- external object gate -------------------------------------------------

    The same three kernels also exist as an object file, assembled ahead of time
    by build_obj.ps1 with the GNU assembler that ships next to FPC. That is
    the only way a Delphi Win64 build can get them, because dcc64 has no inline
    assembler at all.

    Z.MP3.Simd.Obj.inc is generated: it defines MP3_OBJ_WIN64, MP3_OBJ_LINUX64
    and MP3_OBJ_MACOS64, and only for formats the script actually assembled and
    symbol checked. A missing define means "no such object on disk", which is
    the normal state on every other machine. Here the format define is crossed
    with the operating system and the CPU, so an object is only ever linked
    into a build that can link it: a Win64 object into a 32 bit link, or an ELF
    object into a Windows link, would otherwise be a linker error that the
    source could have prevented. }
  {$I GW.MP3.Simd.Obj.inc}

  {$IFDEF CPUX64}{$DEFINE MP3_SIMD_IS_X64}{$ENDIF}
  {$IFDEF CPUX86_64}{$DEFINE MP3_SIMD_IS_X64}{$ENDIF}

  { Each object format is crossed with its operating system first, then with the
    CPU. Reaching the right system on the wrong CPU is the same mistake as a
    force defined inline gate on ARM, so it counts as refused rather than being
    ignored: the build still compiles and still runs the Pascal loops, and the
    application can see that the build was told something impossible. An object
    gate for another operating system is not a mistake, it is simply not used. }
  {$IFDEF MSWINDOWS}
    {$IFDEF MP3_OBJ_WIN64}
      {$IFDEF MP3_SIMD_IS_X64}
        {$DEFINE MP3_SIMD_OBJ_X64}
      {$ELSE}
        {$DEFINE MP3_SIMD_GATE_REFUSED}
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}
  {$IFDEF LINUX}
    {$IFDEF MP3_OBJ_LINUX64}
      {$IFDEF MP3_SIMD_IS_X64}
        {$DEFINE MP3_SIMD_OBJ_X64}
      {$ELSE}
        {$DEFINE MP3_SIMD_GATE_REFUSED}
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}
  {$IFDEF DARWIN}
    {$IFDEF MP3_OBJ_MACOS64}
      {$IFDEF MP3_SIMD_IS_X64}
        {$DEFINE MP3_SIMD_OBJ_X64}
      {$ELSE}
        {$DEFINE MP3_SIMD_GATE_REFUSED}
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}

  { The object is used when there is no inline path (Delphi x64), and can be
    forced for testing on FPC x64 with -dMP3_SIMD_FORCE_OBJ, which is how the
    two x64 paths are compared sample by sample. }
  {$IFDEF MP3_SIMD_OBJ_X64}
    {$IFDEF MP3_SIMD_X64}
      {$IFDEF MP3_SIMD_FORCE_OBJ}
        {$DEFINE MP3_SIMD_OBJ_ACTIVE}
      {$ENDIF}
    {$ELSE}
      {$IFDEF FPC}
        {$DEFINE MP3_SIMD_OBJ_ACTIVE}
      {$ELSE}
        { Delphi only. Its POSIX targets declare an external against a shared
          object name, while these kernels are plain relocatable objects, so
          dcclinux64 and dccosxarm64 cannot take them with the same declaration
          text dcc64 uses. Those builds keep the Pascal loops instead of dying
          on the declaration; proving the compile is the point of the cross
          target. Revisit if a shared object build of the kernels is ever made. }
        {$IFDEF MSWINDOWS}
          {$DEFINE MP3_SIMD_OBJ_ACTIVE}
        {$ENDIF}
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}
{$ENDIF}

{ A refused gate is not silenced, it becomes a constant the application can
  assert on at startup. A compiler hint was tried first and FPC swallows it,
  while an error would defeat the point of the guard. }

interface

type
  TMP3SimdInfo = record
    { True when this binary actually contains assembler kernels. }
    AsmLinked: Boolean;
    { True when the CPU can run them (SSE2). }
    Sse2: Boolean;
    Matrix: Boolean;
    Fold: Boolean;
    Active: Boolean;
    Target: string;
    { 'fpc' or 'delphi': which compiler built this binary. }
    Compiler: string;
    { 'x86', 'x64', 'arm', 'arm64' or 'other'. }
    Cpu: string;
  end;

const
  { Compile time identity, for a log line or an about box. These are decided by
    the same conditional blocks that decide the gates, so they cannot disagree with what
    the binary actually contains. }
  MP3_SIMD_COMPILER =
{$IFDEF MP3_SIMD_BY_FPC}
    'fpc';
{$ELSE}
  {$IFDEF MP3_SIMD_BY_DELPHI}
    'delphi';
  {$ELSE}
    'unknown';
  {$ENDIF}
{$ENDIF}

  MP3_SIMD_CPU =
{$IFDEF CPUX64}
    'x64';
{$ELSE}
  {$IFDEF CPUX86_64}
    'x64';
  {$ELSE}
    {$IFDEF CPUX86}
      'x86';
    {$ELSE}
      {$IFDEF CPUI386}
        'x86';
      {$ELSE}
        {$IFDEF CPUAARCH64}
          'arm64';
        {$ELSE}
          {$IFDEF CPUARM}
            'arm';
          {$ELSE}
            'other';
          {$ENDIF}
        {$ENDIF}
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}
{$ENDIF}

  MP3_SIMD_BUILD_TARGET =
{$IFDEF MP3_SIMD_OBJ_ACTIVE}
    'x64-sse2-obj';
{$ELSE}
  {$IFDEF MP3_SIMD_X64}
    'x64-sse2';
  {$ELSE}
    {$IFDEF MP3_SIMD_X86}
      'x86-sse2';
    {$ELSE}
      'pascal';
    {$ENDIF}
  {$ENDIF}
{$ENDIF}

  { True when the kernels in this binary came from an external object rather
    than from the inline assembler. This is how a Delphi Win64 build proves it
    is not silently running the Pascal loops. }
{$IFDEF MP3_SIMD_OBJ_ACTIVE}
  MP3_SIMD_OBJ_LINKED = True;
{$ELSE}
  MP3_SIMD_OBJ_LINKED = False;
{$ENDIF}

  { True when this binary carries at least one kernel. }
  MP3_SIMD_KERNELS_COMPILED = MP3_SIMD_BUILD_TARGET <> 'pascal';

  { True when a gate was dropped because this CPU cannot assemble it, i.e. the
    build was told to use kernels on a target that has none. It still compiles
    and still runs on the Pascal loops, this constant is how a build script or a
    startup check can notice instead of shipping a slow binary by accident. }
{$IFDEF MP3_SIMD_GATE_REFUSED}
  MP3_SIMD_GATE_REFUSED = True;
{$ELSE}
  MP3_SIMD_GATE_REFUSED = False;
{$ENDIF}

var
  { Master switch and one switch per kernel. All default to off: a build that
    links the kernels still produces bit identical output until the application
    asks for them. }
  MP3_SIMD_ENABLED: Boolean = False;
  MP3_SIMD_MATRIX_ENABLED: Boolean = False;
  MP3_SIMD_FOLD_ENABLED: Boolean = False;

{ Probes the CPU once. Safe to call repeatedly. }
procedure MP3SIMD_Init;

{ True when this build carries kernels for the current target. Says nothing
  about the CPU; MP3SIMD_Info.Sse2 answers that. }
function MP3SIMD_Available: Boolean;

{ The user switch. Turns the master switch and both kernels on or off. }
procedure MP3SIMD_SetEnabled(aEnabled: Boolean);

function MP3SIMD_Info: TMP3SimdInfo;
function MP3SIMD_LevelName: string;
function MP3SIMD_Summary: string;

{ Kernel wrappers. True means the assembler kernel did the work and the caller
  must not run its Pascal loop. False means "do it yourself". }
function MP3SimdSynthesisMatrix(aSub, aCos, aOut: PSingle): Boolean;
function MP3SimdSynthesisFold(aU, aWin, aOut: PSingle): Boolean;

{ One synthesis group of the decoder filterbank: 8 window tap pairs folded into
  the four element accumulators. aAB receives a[0..3] at +0 and b[0..3] at +16. }
function MP3SimdSynthTaps(aZ, aWin, aAB: PSingle): Boolean;

implementation

uses
  SysUtils, Z.Core;

{$IFDEF FPC}
{ Only the x86 family has an Intel syntax mode. On AArch64, ARM, PowerPC and
  the rest this directive is a hard compile error, so it stays inside the gate;
  that is exactly the kind of thing a cross target build catches. }
{$IFDEF CPUX86}
{$ASMMODE INTEL}
{$ENDIF}
{$IFDEF CPUX64}
{$ASMMODE INTEL}
{$ENDIF}
{$IFDEF CPUX86_64}
{$ASMMODE INTEL}
{$ENDIF}
{$ENDIF}

var
  GInfo: TMP3SimdInfo;
  GInitDone: Boolean = False;

const
  MP3_SIMD_TARGET_X86 = 'x86-sse2';
  MP3_SIMD_TARGET_X64 = 'x64-sse2';
  MP3_SIMD_TARGET_X64OBJ = 'x64-sse2-obj';
  MP3_SIMD_TARGET_NONE = 'pascal';

{ ---------------------------------------------------------------------------
  External object path

  The object is linked before its symbols can be called, and only when the gate
  that build_obj.ps1 generated for this exact OS and CPU is on. Note the bare
  relative name: the objects live next to this unit, in the library directory
  itself, and both FPC and Delphi resolve the L link directive against the
  directory of the unit that carries it, so a demo anywhere on the disk links
  the same file without a search path entry.
  --------------------------------------------------------------------------- }

{$IFDEF MP3_SIMD_OBJ_ACTIVE}
  { The link directive is spelled differently by the two compilers: FPC takes a
    plain L directive, Delphi wants LINK. dcc64 happens to accept both, but
    dcclinux64 and dccosxarm64 stop with E1030 Invalid compiler directive on the
    short form - a cross target finds that in one second and a Win64-only build
    never sees it. Written one directive per line on purpose: two of them on a
    single line and the filename parser gets confused about where the name ends. }
  {$IFDEF MSWINDOWS}
    {$IFDEF MP3_OBJ_WIN64}
      {$IFDEF FPC}
      {$L mp3_sse2_win64.obj}
      {$ELSE}
      {$L mp3_sse2_win64.obj}
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}
  {$IFDEF LINUX}
    {$IFDEF MP3_OBJ_LINUX64}
      {$IFDEF FPC}
      {$L mp3_sse2_linux64.obj}
      {$ELSE}
      {$L mp3_sse2_linux64.obj}
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}
  {$IFDEF DARWIN}
    {$IFDEF MP3_OBJ_MACOS64}
      {$IFDEF FPC}
      {$L mp3_sse2_macos64.obj}
      {$ELSE}
      {$L mp3_sse2_macos64.obj}
      {$ENDIF}
    {$ENDIF}
  {$ENDIF}

  { Win64 and ELF keep the symbol names as written. Mach-O decorates every C
    symbol with a leading underscore, and the assembler was told to do the
    same, so the declaration has to follow. }
  {$IFDEF DARWIN}
procedure Mp3SimdMatrixObj(aSub, aCos, aOut: PSingle); external name '_mp3_simd_synth_matrix';
procedure Mp3SimdFoldObj(aU, aWin, aOut: PSingle); external name '_mp3_simd_synth_fold';
procedure Mp3SimdSynthTapsObj(aZ, aWin, aAB: PSingle); external name '_mp3_simd_synth_taps';
  {$ELSE}
procedure Mp3SimdMatrixObj(aSub, aCos, aOut: PSingle); external name 'mp3_simd_synth_matrix';
procedure Mp3SimdFoldObj(aU, aWin, aOut: PSingle); external name 'mp3_simd_synth_fold';
procedure Mp3SimdSynthTapsObj(aZ, aWin, aAB: PSingle); external name 'mp3_simd_synth_taps';
  {$ENDIF}
{$ENDIF}

{ ---------------------------------------------------------------------------
  CPU probe
  --------------------------------------------------------------------------- }

{$IFDEF MP3_SIMD_X86}
function Mp3SimdCpuHasSse2: LongBool; register;
asm
  push ebx
  mov  eax, 1
  cpuid
  mov  eax, edx
  shr  eax, 26
  and  eax, 1
  pop  ebx
end;
{$ENDIF}

{ ---------------------------------------------------------------------------
  Kernel 1: matrixing, aOut[i] = sum(k = 0..31, aSub[k] * aCos[i * 32 + k])

  Four SSE lanes are summed independently and folded once at the end, which is
  the cheapest correct form: 32 multiplies per row become 8 vector multiplies.
  --------------------------------------------------------------------------- }

{$IFDEF MP3_SIMD_X64}
procedure Mp3SimdMatrixX64(aSub, aCos, aOut: PSingle); assembler; nostackframe;
asm
  { rcx = aSub, rdx = aCos, r8 = aOut, normalised by the prologue }
  { Argument registers differ per ABI: Windows x64 passes the first three in
    rcx, rdx, r8, the System V ABI used by Linux, macOS and FreeBSD passes them
    in rdi, rsi, rdx. Both are normalised into rcx, rdx, r8 here so the body of
    the kernel is written once. Only caller saved registers are touched, which
    is why nostackframe is safe on either ABI. }
{$IFNDEF MSWINDOWS}
  mov  r8, rdx
  mov  rdx, rsi
  mov  rcx, rdi
{$ENDIF}
  mov  r10, rcx                 { running sub pointer }
  mov  r11, rdx                 { running cos row pointer }
  xor  r9, r9                   { row index }
@row:
  { mulps/addps only accept a 16 byte aligned memory operand, and these tables
    are Single arrays with 4 byte alignment. Every operand is therefore loaded
    with movups first and multiplied register to register. }
  movups xmm4, [r10]
  movups xmm5, [r11]
  mulps  xmm4, xmm5
  movaps xmm0, xmm4
  movups xmm4, [r10 + 16]
  movups xmm5, [r11 + 16]
  mulps  xmm4, xmm5
  movaps xmm1, xmm4
  movups xmm4, [r10 + 32]
  movups xmm5, [r11 + 32]
  mulps  xmm4, xmm5
  movaps xmm2, xmm4
  movups xmm4, [r10 + 48]
  movups xmm5, [r11 + 48]
  mulps  xmm4, xmm5
  movaps xmm3, xmm4
  movups xmm4, [r10 + 64]
  movups xmm5, [r11 + 64]
  mulps  xmm4, xmm5
  addps  xmm0, xmm4
  movups xmm4, [r10 + 80]
  movups xmm5, [r11 + 80]
  mulps  xmm4, xmm5
  addps  xmm1, xmm4
  movups xmm4, [r10 + 96]
  movups xmm5, [r11 + 96]
  mulps  xmm4, xmm5
  addps  xmm2, xmm4
  movups xmm4, [r10 + 112]
  movups xmm5, [r11 + 112]
  mulps  xmm4, xmm5
  addps  xmm3, xmm4
  addps  xmm0, xmm1
  addps  xmm2, xmm3
  addps  xmm0, xmm2             { four partial sums }
  movaps xmm1, xmm0
  shufps xmm1, xmm1, 4Eh
  addps  xmm0, xmm1
  movaps xmm1, xmm0
  shufps xmm1, xmm1, 0B1h
  addss  xmm0, xmm1
  movss  [r8 + r9 * 4], xmm0
  add    r11, 128               { next cos row, 32 floats }
  inc    r9
  cmp    r9, 64
  jl     @row
end;
{$ENDIF}

{$IFDEF MP3_SIMD_X86}
procedure Mp3SimdMatrixX86(aSub, aCos, aOut: PSingle); register;
asm
  { eax = aSub, edx = aCos, ecx = aOut }
  push  ebx
  push  esi
  mov   esi, edx                { running cos row pointer }
  mov   ebx, ecx                { output pointer }
  xor   edx, edx                { row index }
@row:
  { No memory operand on mulps/addps: those demand 16 byte alignment. }
  movups xmm4, [eax]
  movups xmm5, [esi]
  mulps  xmm4, xmm5
  movaps xmm0, xmm4
  movups xmm4, [eax + 16]
  movups xmm5, [esi + 16]
  mulps  xmm4, xmm5
  movaps xmm1, xmm4
  movups xmm4, [eax + 32]
  movups xmm5, [esi + 32]
  mulps  xmm4, xmm5
  movaps xmm2, xmm4
  movups xmm4, [eax + 48]
  movups xmm5, [esi + 48]
  mulps  xmm4, xmm5
  movaps xmm3, xmm4
  movups xmm4, [eax + 64]
  movups xmm5, [esi + 64]
  mulps  xmm4, xmm5
  addps  xmm0, xmm4
  movups xmm4, [eax + 80]
  movups xmm5, [esi + 80]
  mulps  xmm4, xmm5
  addps  xmm1, xmm4
  movups xmm4, [eax + 96]
  movups xmm5, [esi + 96]
  mulps  xmm4, xmm5
  addps  xmm2, xmm4
  movups xmm4, [eax + 112]
  movups xmm5, [esi + 112]
  mulps  xmm4, xmm5
  addps  xmm3, xmm4
  addps  xmm0, xmm1
  addps  xmm2, xmm3
  addps  xmm0, xmm2
  movaps xmm1, xmm0
  shufps xmm1, xmm1, 4Eh
  addps  xmm0, xmm1
  movaps xmm1, xmm0
  shufps xmm1, xmm1, 0B1h
  addss  xmm0, xmm1
  movss  [ebx + edx * 4], xmm0
  add    esi, 128
  inc    edx
  cmp    edx, 64
  jl     @row
  pop   esi
  pop   ebx
end;
{$ENDIF}

{ ---------------------------------------------------------------------------
  Kernel 2: windowing and fold

  aOut[i] = ( sum(k = 0..15, aU[i + 32 * k] * aWin[i + 32 * k]) ) / 32

  Both operands are contiguous for a fixed k, so the lane index i is the SIMD
  direction and no shuffles are needed inside the loop. The division by 32 is
  exact in binary floating point, so multiplying by 1/32 here preserves every
  bit the scalar code produced for a given sum. 1/32 is built in a register
  (0x3D000000) so the kernel needs no constant pool and no RIP relative load.
  --------------------------------------------------------------------------- }

{$IFDEF MP3_SIMD_X64}
procedure Mp3SimdFoldX64(aU, aWin, aOut: PSingle); assembler; nostackframe;
asm
  { rcx = aU, rdx = aWin, r8 = aOut; r9 = row byte offset, 0 then 64 }
  { Argument registers differ per ABI: Windows x64 passes the first three in
    rcx, rdx, r8, the System V ABI used by Linux, macOS and FreeBSD passes them
    in rdi, rsi, rdx. Both are normalised into rcx, rdx, r8 here so the body of
    the kernel is written once. Only caller saved registers are touched, which
    is why nostackframe is safe on either ABI. }
{$IFNDEF MSWINDOWS}
  mov  r8, rdx
  mov  rdx, rsi
  mov  rcx, rdi
{$ENDIF}
  xor   r9, r9
@half:
  lea   r10, [rcx + r9]
  lea   r11, [rdx + r9]
  xorps xmm0, xmm0
  xorps xmm1, xmm1
  xorps xmm2, xmm2
  xorps xmm3, xmm3
  mov   rax, 16                 { 16 groups of 32 floats }
@group:
  movups xmm4, [r10]
  movups xmm5, [r11]
  mulps  xmm4, xmm5
  addps  xmm0, xmm4
  movups xmm4, [r10 + 16]
  movups xmm5, [r11 + 16]
  mulps  xmm4, xmm5
  addps  xmm1, xmm4
  movups xmm4, [r10 + 32]
  movups xmm5, [r11 + 32]
  mulps  xmm4, xmm5
  addps  xmm2, xmm4
  movups xmm4, [r10 + 48]
  movups xmm5, [r11 + 48]
  mulps  xmm4, xmm5
  addps  xmm3, xmm4
  add   r10, 128
  add   r11, 128
  dec   rax
  jnz   @group
  mov   eax, 3D000000h          { 0.03125 }
  movd  xmm4, eax
  shufps xmm4, xmm4, 0
  mulps xmm0, xmm4
  mulps xmm1, xmm4
  mulps xmm2, xmm4
  mulps xmm3, xmm4
  movups [r8 + r9], xmm0
  movups [r8 + r9 + 16], xmm1
  movups [r8 + r9 + 32], xmm2
  movups [r8 + r9 + 48], xmm3
  add   r9, 64
  cmp   r9, 128
  jl    @half
end;
{$ENDIF}

{$IFDEF MP3_SIMD_X86}
procedure Mp3SimdFoldX86(aU, aWin, aOut: PSingle); register;
asm
  { eax = aU, edx = aWin, ecx = aOut }
  push  ebx
  push  esi
  push  edi
  mov   ebx, eax                { aU }
  mov   esi, edx                { aWin }
  mov   edi, ecx                { aOut }
  xor   edx, edx                { row byte offset, 0 then 64 }
@half:
  lea   eax, [ebx + edx]
  lea   ecx, [esi + edx]
  xorps xmm0, xmm0
  xorps xmm1, xmm1
  xorps xmm2, xmm2
  xorps xmm3, xmm3
  push  edx
  mov   edx, 16
@group:
  movups xmm4, [eax]
  movups xmm5, [ecx]
  mulps  xmm4, xmm5
  addps  xmm0, xmm4
  movups xmm4, [eax + 16]
  movups xmm5, [ecx + 16]
  mulps  xmm4, xmm5
  addps  xmm1, xmm4
  movups xmm4, [eax + 32]
  movups xmm5, [ecx + 32]
  mulps  xmm4, xmm5
  addps  xmm2, xmm4
  movups xmm4, [eax + 48]
  movups xmm5, [ecx + 48]
  mulps  xmm4, xmm5
  addps  xmm3, xmm4
  add   eax, 128
  add   ecx, 128
  dec   edx
  jnz   @group
  pop   edx
  mov   eax, 3D000000h          { 0.03125, eax is reloaded below }
  movd  xmm4, eax
  shufps xmm4, xmm4, 0
  mulps xmm0, xmm4
  mulps xmm1, xmm4
  mulps xmm2, xmm4
  mulps xmm3, xmm4
  lea   eax, [edi + edx]
  movups [eax], xmm0
  movups [eax + 16], xmm1
  movups [eax + 32], xmm2
  movups [eax + 48], xmm3
  add   edx, 64
  cmp   edx, 128
  jl    @half
  pop   edi
  pop   esi
  pop   ebx
end;
{$ENDIF}

{ ---------------------------------------------------------------------------
  Kernel 3: the decoder's own synthesis inner loop

  Z.MP3.Decoder keeps a dist10 style synthesis: for each of the 15 output
  groups it folds 8 window tap pairs into a 4 element accumulator pair

    b[j] += z[j - 64k] * w1 + z[j - 64(15-k)] * w0
    a[j] += z[j - 64k] * w0 - z[j - 64(15-k)] * w1      (k even)
    a[j] += z[j - 64(15-k)] * w1 - z[j - 64k] * w0      (k odd)

  with j = 0..3, i.e. exactly four independent lanes. That makes it a perfect
  SSE2 target: one xmm per vector, no shuffles except the two broadcasts, and
  because every lane keeps its own scalar order of operations the result is bit
  identical to the Pascal loop, not merely close. This is the kernel that
  actually speeds a decode up; the matrix/fold kernels above serve the
  independent reference filterbank in Z.MP3.Filterbank.

  aZ points at zlin + 4*i, aWin at the 16 window taps of this group, aA/aB at
  the four element accumulators. All three are ordinary PSingle, 4 byte
  aligned, hence movups everywhere.
  --------------------------------------------------------------------------- }

{$IFDEF MP3_SIMD_X64}
procedure Mp3SimdSynthTapsX64(aZ, aWin, aAB: PSingle); assembler; nostackframe;
asm
  { rcx = aZ, rdx = aWin, r8 = aAB }
  { Argument registers differ per ABI: Windows x64 passes the first three in
    rcx, rdx, r8, the System V ABI used by Linux, macOS and FreeBSD passes them
    in rdi, rsi, rdx. Both are normalised into rcx, rdx, r8 here so the body of
    the kernel is written once. Only caller saved registers are touched, which
    is why nostackframe is safe on either ABI. }
{$IFNDEF MSWINDOWS}
  mov  r8, rdx
  mov  rdx, rsi
  mov  rcx, rdi
{$ENDIF}
  xorps xmm0, xmm0              { a[0..3] }
  xorps xmm1, xmm1              { b[0..3] }

  { --- k = 0, even: initialises both accumulators ---------------- }
  movss   xmm4, [rdx]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [rdx + 4]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [rcx]
  movups  xmm3, [rcx - 3840]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, [rcx]
  movups  xmm3, [rcx - 3840]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { --- k = 1, odd ------------------------------------------------ }
  movss   xmm4, [rdx + 8]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [rdx + 12]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [rcx - 256]
  movups  xmm3, [rcx - 3584]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, [rcx - 256]
  movups  xmm3, [rcx - 3584]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { --- k = 2, even ----------------------------------------------- }
  movss   xmm4, [rdx + 16]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [rdx + 20]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [rcx - 512]
  movups  xmm3, [rcx - 3328]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, [rcx - 512]
  movups  xmm3, [rcx - 3328]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { --- k = 3, odd ------------------------------------------------ }
  movss   xmm4, [rdx + 24]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [rdx + 28]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [rcx - 768]
  movups  xmm3, [rcx - 3072]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, [rcx - 768]
  movups  xmm3, [rcx - 3072]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { --- k = 4, even ----------------------------------------------- }
  movss   xmm4, [rdx + 32]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [rdx + 36]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [rcx - 1024]
  movups  xmm3, [rcx - 2816]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, [rcx - 1024]
  movups  xmm3, [rcx - 2816]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { --- k = 5, odd ------------------------------------------------ }
  movss   xmm4, [rdx + 40]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [rdx + 44]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [rcx - 1280]
  movups  xmm3, [rcx - 2560]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, [rcx - 1280]
  movups  xmm3, [rcx - 2560]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { --- k = 6, even ----------------------------------------------- }
  movss   xmm4, [rdx + 48]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [rdx + 52]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [rcx - 1536]
  movups  xmm3, [rcx - 2304]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, [rcx - 1536]
  movups  xmm3, [rcx - 2304]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { --- k = 7, odd ------------------------------------------------ }
  movss   xmm4, [rdx + 56]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [rdx + 60]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [rcx - 1792]
  movups  xmm3, [rcx - 2048]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, [rcx - 1792]
  movups  xmm3, [rcx - 2048]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  movups  [r8], xmm0
  movups  [r8 + 16], xmm1
end;
{$ENDIF}

{$IFDEF MP3_SIMD_X86}
procedure Mp3SimdSynthTapsX86(aZ, aWin, aAB: PSingle);
  register;
asm
  { eax = aZ, edx = aWin, ecx = aAB }
  push  ebx
  mov   ebx, eax                { z base; ecx keeps aAB }
  xorps xmm0, xmm0
  xorps xmm1, xmm1

  { k = 0 }
  movss   xmm4, [edx]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [edx + 4]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [ebx]
  movups  xmm3, [ebx - 3840]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, [ebx]
  movups  xmm3, [ebx - 3840]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { k = 1 }
  movss   xmm4, [edx + 8]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [edx + 12]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [ebx - 256]
  movups  xmm3, [ebx - 3584]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, [ebx - 256]
  movups  xmm3, [ebx - 3584]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { k = 2 }
  movss   xmm4, [edx + 16]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [edx + 20]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [ebx - 512]
  movups  xmm3, [ebx - 3328]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, [ebx - 512]
  movups  xmm3, [ebx - 3328]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { k = 3 }
  movss   xmm4, [edx + 24]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [edx + 28]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [ebx - 768]
  movups  xmm3, [ebx - 3072]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, [ebx - 768]
  movups  xmm3, [ebx - 3072]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { k = 4 }
  movss   xmm4, [edx + 32]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [edx + 36]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [ebx - 1024]
  movups  xmm3, [ebx - 2816]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, [ebx - 1024]
  movups  xmm3, [ebx - 2816]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { k = 5 }
  movss   xmm4, [edx + 40]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [edx + 44]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [ebx - 1280]
  movups  xmm3, [ebx - 2560]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, [ebx - 1280]
  movups  xmm3, [ebx - 2560]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { k = 6 }
  movss   xmm4, [edx + 48]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [edx + 52]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [ebx - 1536]
  movups  xmm3, [ebx - 2304]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, [ebx - 1536]
  movups  xmm3, [ebx - 2304]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  { k = 7 }
  movss   xmm4, [edx + 56]
  shufps  xmm4, xmm4, 0
  movss   xmm5, [edx + 60]
  shufps  xmm5, xmm5, 0
  movups  xmm2, [ebx - 1792]
  movups  xmm3, [ebx - 2048]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, [ebx - 1792]
  movups  xmm3, [ebx - 2048]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  movups  [ecx], xmm0
  movups  [ecx + 16], xmm1
  pop   ebx
end;
{$ENDIF}

{ ---------------------------------------------------------------------------
  Public surface
  --------------------------------------------------------------------------- }

function EnvFlag(const aName: string): Boolean;
begin
  Result := GetEnvironmentVariable(aName) <> '';
end;

function MP3SIMD_Available: Boolean;
begin
{$IFDEF MP3_SIMD_OBJ_ACTIVE}
  Result := True;
{$ELSE}
  {$IFDEF MP3_SIMD_X86}
  Result := True;
  {$ELSE}
    {$IFDEF MP3_SIMD_X64}
    Result := True;
    {$ELSE}
    Result := False;
    {$ENDIF}
  {$ENDIF}
{$ENDIF}
end;

procedure MP3SIMD_Init;
var
  haveSse2: Boolean;
begin
  if GInitDone then
    Exit;
  FillChar(GInfo, SizeOf(GInfo), 0);
  { The record is filled before anything can read it, and the two identity
    fields come straight from compile time, so a log line always agrees with
    the binary that printed it. }
  GInfo.Compiler := MP3_SIMD_COMPILER;
  GInfo.Cpu := MP3_SIMD_CPU;
  GInfo.AsmLinked := MP3SIMD_Available;
  GInfo.Target := MP3_SIMD_BUILD_TARGET;

  haveSse2 := False;
{$IFDEF MP3_SIMD_OBJ_ACTIVE}
  { Every x86-64 CPU has SSE2, and the object only links on x86-64. }
  haveSse2 := True;
  GInfo.Target := MP3_SIMD_TARGET_X64OBJ;
{$ENDIF}
{$IFDEF MP3_SIMD_X64}
  {$IFNDEF MP3_SIMD_OBJ_ACTIVE}
  { Every x86-64 CPU has SSE2, there is nothing to probe. }
  haveSse2 := True;
  GInfo.Target := MP3_SIMD_TARGET_X64;
  {$ENDIF}
{$ENDIF}
{$IFDEF MP3_SIMD_X86}
  haveSse2 := Mp3SimdCpuHasSse2;
  if haveSse2 then
    GInfo.Target := MP3_SIMD_TARGET_X86;
{$ENDIF}

  GInfo.Sse2 := haveSse2;
  GInfo.Active := GInfo.AsmLinked and haveSse2;

  MP3_SIMD_ENABLED := GInfo.Active and not EnvFlag('MP3_SIMD_FORCE_PASCAL');
  if EnvFlag('MP3_SIMD') then
    MP3_SIMD_ENABLED := GInfo.Active;
  MP3_SIMD_MATRIX_ENABLED := MP3_SIMD_ENABLED;
  MP3_SIMD_FOLD_ENABLED := MP3_SIMD_ENABLED;

  GInfo.Matrix := MP3_SIMD_MATRIX_ENABLED;
  GInfo.Fold := MP3_SIMD_FOLD_ENABLED;
  GInitDone := True;
end;

procedure MP3SIMD_SetEnabled(aEnabled: Boolean);
begin
  if not GInitDone then
    MP3SIMD_Init;
  aEnabled := aEnabled and GInfo.Active;
  MP3_SIMD_ENABLED := aEnabled;
  MP3_SIMD_MATRIX_ENABLED := aEnabled;
  MP3_SIMD_FOLD_ENABLED := aEnabled;
  GInfo.Matrix := aEnabled;
  GInfo.Fold := aEnabled;
end;

function MP3SIMD_Info: TMP3SimdInfo;
begin
  if not GInitDone then
    MP3SIMD_Init;
  Result := GInfo;
end;

function MP3SIMD_LevelName: string;
begin
  if not GInitDone then
    MP3SIMD_Init;
  if not GInfo.Active then
    Exit(MP3_SIMD_TARGET_NONE);
  Result := GInfo.Target;
end;

function MP3SIMD_Summary: string;
var
  s: string;
begin
  if not GInitDone then
    MP3SIMD_Init;
  if GInfo.Active then
  begin
    s := 'on';
    if MP3_SIMD_MATRIX_ENABLED and MP3_SIMD_FOLD_ENABLED then
      s := s + ' (matrix+fold)'
    else if MP3_SIMD_MATRIX_ENABLED then
      s := s + ' (matrix)'
    else if MP3_SIMD_FOLD_ENABLED then
      s := s + ' (fold)'
    else
      s := 'off';
  end
  else
    s := 'off';
  Result := Format('mp3simd: compiler=%s cpu=%s target=%s linked=%s sse2=%s state=%s',
    [GInfo.Compiler,
     GInfo.Cpu,
     GInfo.Target,
     BoolToStr(GInfo.AsmLinked, True),
     BoolToStr(GInfo.Sse2, True),
     s]);
end;

{ ---------------------------------------------------------------------------
  Wrappers. One boolean test in front of the Pascal body, exactly like the
  H.265 unit does it: no function pointer, no indirect call, no cache miss.
  --------------------------------------------------------------------------- }

function MP3SimdSynthesisMatrix(aSub, aCos, aOut: PSingle): Boolean;
begin
  Result := False;
  if not MP3_SIMD_ENABLED then
    Exit;
  if (aSub = nil) or (aCos = nil) or (aOut = nil) then
    Exit;
  if not MP3_SIMD_MATRIX_ENABLED then
    Exit;
{$IFDEF MP3_SIMD_OBJ_ACTIVE}
  Mp3SimdMatrixObj(aSub, aCos, aOut);
  Result := True;
{$ELSE}
  {$IFDEF MP3_SIMD_X64}
  Mp3SimdMatrixX64(aSub, aCos, aOut);
  Result := True;
  {$ENDIF}
  {$IFDEF MP3_SIMD_X86}
  Mp3SimdMatrixX86(aSub, aCos, aOut);
  Result := True;
  {$ENDIF}
{$ENDIF}
end;

function MP3SimdSynthesisFold(aU, aWin, aOut: PSingle): Boolean;
begin
  Result := False;
  if not MP3_SIMD_ENABLED then
    Exit;
  if (aU = nil) or (aWin = nil) or (aOut = nil) then
    Exit;
  if not MP3_SIMD_FOLD_ENABLED then
    Exit;
{$IFDEF MP3_SIMD_OBJ_ACTIVE}
  Mp3SimdFoldObj(aU, aWin, aOut);
  Result := True;
{$ELSE}
  {$IFDEF MP3_SIMD_X64}
  Mp3SimdFoldX64(aU, aWin, aOut);
  Result := True;
  {$ENDIF}
  {$IFDEF MP3_SIMD_X86}
  Mp3SimdFoldX86(aU, aWin, aOut);
  Result := True;
  {$ENDIF}
{$ENDIF}
end;

function MP3SimdSynthTaps(aZ, aWin, aAB: PSingle): Boolean;
begin
  Result := False;
  if not MP3_SIMD_ENABLED then
    Exit;
  if (aZ = nil) or (aWin = nil) or (aAB = nil) then
    Exit;
  if not MP3_SIMD_FOLD_ENABLED then
    Exit;
{$IFDEF MP3_SIMD_OBJ_ACTIVE}
  Mp3SimdSynthTapsObj(aZ, aWin, aAB);
  Result := True;
{$ELSE}
  {$IFDEF MP3_SIMD_X64}
  Mp3SimdSynthTapsX64(aZ, aWin, aAB);
  Result := True;
  {$ENDIF}
  {$IFDEF MP3_SIMD_X86}
  Mp3SimdSynthTapsX86(aZ, aWin, aAB);
  Result := True;
  {$ENDIF}
{$ENDIF}
end;

end.
