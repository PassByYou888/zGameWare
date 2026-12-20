{ Central H.264 target selection.

  H264_X64_SIMD is the single compile-time switch that enables the x86-64
  assembler kernels. It is defined only when both conditions are true:
    1. the target OS is Win64 (the kernels are Win64 COFF objects that use
       the Microsoft x64 calling convention);
    2. the target CPU is x86-64 (AMD64 / Intel 64), reported by CPUX64.
  Any other combination (Win32, Win64 on a non-x64 CPU, Android32, Android64,
  Linux32/64, macOS x64/ARM64, iOS, and every ARM target) compiles the pure
  Pascal implementation and must not link those objects or reference their
  external symbols.

  H264_PURE_PASCAL can be defined on the command line (for example
  -dH264_PURE_PASCAL) to force the pure Pascal path on an x64 Win64 build as
  well. This makes SIMD/Pascal parity testing possible on one machine.

  Keep this file included before the first platform-dependent declaration
  in each H.264 unit. Z.Define.inc intentionally stays free of H.264
  specific switches. }

{$IFDEF H264_PURE_PASCAL}
  {$UNDEF H264_X64_SIMD}
{$ELSE}
  {$IFDEF WIN64}
    {$IFDEF CPUX64}
      {$DEFINE H264_X64_SIMD}
    {$ELSE}
      {$UNDEF H264_X64_SIMD}
    {$ENDIF}
  {$ELSE}
    {$UNDEF H264_X64_SIMD}
  {$ENDIF}
{$ENDIF}
