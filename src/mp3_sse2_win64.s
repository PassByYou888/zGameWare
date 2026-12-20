/* ---------------------------------------------------------------------------
   mp3_sse2_x64.s.in - SSE2 kernels of the MPEG-1 Layer III library, in
   external object form.

   This is a template. build_obj.ps1 substitutes three placeholder tokens (the
   section name, the symbol prefix and the ABI prologue) and writes one .s per
   object format, because the assemblers disagree about section names, symbol
   decoration and which ABI is in force:

     section token   .text for COFF and ELF, __TEXT,__text for Mach-O
     symbol token    empty for COFF and ELF, a leading underscore for Mach-O
     ABI token       the three instruction prologue that normalises the System V
                     argument registers into the Windows ones, empty on Win64

   The instruction stream is the same in all three objects and is a direct
   port of the inline assembler bodies in Z.MP3.Simd.pas, which is why the two
   paths are bit identical and the test program asserts it.

   Rules that the port must keep, all inherited from the inline version:
     * mulps and addps accept a memory operand only when it is 16 byte
       aligned, and the tables are 4 byte aligned Single arrays. Every table
       operand is therefore loaded with movups into a register first.
     * Only caller saved registers are touched, so no frame is needed and the
       callee never has to restore anything.
     * The 1/32 constant of the fold kernel is built in a register so the
       object needs no constant pool and no relocation.
   --------------------------------------------------------------------------- */

.intel_syntax noprefix

.text

.p2align 4
.globl mp3_simd_synth_matrix
mp3_simd_synth_matrix:
/* void mp3_simd_synth_matrix(const Single *aSub, const Single *aCos,
                              Single *aOut)
   aOut[i] = sum(k = 0..31, aSub[k] * aCos[i * 32 + k]), i = 0..63 */

  mov  r10, rcx                 /* running sub pointer */
  mov  r11, rdx                 /* running cos row pointer */
  xor  r9, r9                   /* row index */
.Lmatrix_row:
  movups xmm4, XMMWORD PTR [r10]
  movups xmm5, XMMWORD PTR [r11]
  mulps  xmm4, xmm5
  movaps xmm0, xmm4
  movups xmm4, XMMWORD PTR [r10 + 16]
  movups xmm5, XMMWORD PTR [r11 + 16]
  mulps  xmm4, xmm5
  movaps xmm1, xmm4
  movups xmm4, XMMWORD PTR [r10 + 32]
  movups xmm5, XMMWORD PTR [r11 + 32]
  mulps  xmm4, xmm5
  movaps xmm2, xmm4
  movups xmm4, XMMWORD PTR [r10 + 48]
  movups xmm5, XMMWORD PTR [r11 + 48]
  mulps  xmm4, xmm5
  movaps xmm3, xmm4
  movups xmm4, XMMWORD PTR [r10 + 64]
  movups xmm5, XMMWORD PTR [r11 + 64]
  mulps  xmm4, xmm5
  addps  xmm0, xmm4
  movups xmm4, XMMWORD PTR [r10 + 80]
  movups xmm5, XMMWORD PTR [r11 + 80]
  mulps  xmm4, xmm5
  addps  xmm1, xmm4
  movups xmm4, XMMWORD PTR [r10 + 96]
  movups xmm5, XMMWORD PTR [r11 + 96]
  mulps  xmm4, xmm5
  addps  xmm2, xmm4
  movups xmm4, XMMWORD PTR [r10 + 112]
  movups xmm5, XMMWORD PTR [r11 + 112]
  mulps  xmm4, xmm5
  addps  xmm3, xmm4
  addps  xmm0, xmm1
  addps  xmm2, xmm3
  addps  xmm0, xmm2             /* four partial sums */
  movaps xmm1, xmm0
  shufps xmm1, xmm1, 0x4E
  addps  xmm0, xmm1
  movaps xmm1, xmm0
  shufps xmm1, xmm1, 0xB1
  addss  xmm0, xmm1
  movss  DWORD PTR [r8 + r9 * 4], xmm0
  add    r11, 128               /* next cos row, 32 floats */
  inc    r9
  cmp    r9, 64
  jl     .Lmatrix_row
  ret

.p2align 4
.globl mp3_simd_synth_fold
mp3_simd_synth_fold:
/* void mp3_simd_synth_fold(const Single *aU, const Single *aWin,
                            Single *aOut)
   aOut[i] = ( sum(k = 0..15, aU[i + 32k] * aWin[i + 32k]) ) / 32 */

  xor   r9, r9                  /* row byte offset, 0 then 64 */
.Lfold_half:
  lea   r10, [rcx + r9]
  lea   r11, [rdx + r9]
  xorps xmm0, xmm0
  xorps xmm1, xmm1
  xorps xmm2, xmm2
  xorps xmm3, xmm3
  mov   rax, 16                 /* 16 groups of 32 floats */
.Lfold_group:
  movups xmm4, XMMWORD PTR [r10]
  movups xmm5, XMMWORD PTR [r11]
  mulps  xmm4, xmm5
  addps  xmm0, xmm4
  movups xmm4, XMMWORD PTR [r10 + 16]
  movups xmm5, XMMWORD PTR [r11 + 16]
  mulps  xmm4, xmm5
  addps  xmm1, xmm4
  movups xmm4, XMMWORD PTR [r10 + 32]
  movups xmm5, XMMWORD PTR [r11 + 32]
  mulps  xmm4, xmm5
  addps  xmm2, xmm4
  movups xmm4, XMMWORD PTR [r10 + 48]
  movups xmm5, XMMWORD PTR [r11 + 48]
  mulps  xmm4, xmm5
  addps  xmm3, xmm4
  add   r10, 128
  add   r11, 128
  dec   rax
  jnz   .Lfold_group
  mov   eax, 0x3D000000         /* 0.03125 */
  movd  xmm4, eax
  shufps xmm4, xmm4, 0
  mulps xmm0, xmm4
  mulps xmm1, xmm4
  mulps xmm2, xmm4
  mulps xmm3, xmm4
  movups XMMWORD PTR [r8 + r9], xmm0
  movups XMMWORD PTR [r8 + r9 + 16], xmm1
  movups XMMWORD PTR [r8 + r9 + 32], xmm2
  movups XMMWORD PTR [r8 + r9 + 48], xmm3
  add   r9, 64
  cmp   r9, 128
  jl    .Lfold_half
  ret

.p2align 4
.globl mp3_simd_synth_taps
mp3_simd_synth_taps:
/* void mp3_simd_synth_taps(const Single *aZ, const Single *aWin,
                            Single *aAB)
   Eight window tap pairs folded into the four element accumulators:
   aAB[0..3] = a, aAB[4..7] = b. aZ points at the centre of the 512 tap
   window, aWin at 8 pairs of cosine values. */

  xorps xmm0, xmm0              /* a[0..3] */
  xorps xmm1, xmm1              /* b[0..3] */

  /* k = 0, even: initialises both accumulators */
  movss   xmm4, DWORD PTR [rdx]
  shufps  xmm4, xmm4, 0
  movss   xmm5, DWORD PTR [rdx + 4]
  shufps  xmm5, xmm5, 0
  movups  xmm2, XMMWORD PTR [rcx]
  movups  xmm3, XMMWORD PTR [rcx - 3840]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, XMMWORD PTR [rcx]
  movups  xmm3, XMMWORD PTR [rcx - 3840]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  /* k = 1, odd */
  movss   xmm4, DWORD PTR [rdx + 8]
  shufps  xmm4, xmm4, 0
  movss   xmm5, DWORD PTR [rdx + 12]
  shufps  xmm5, xmm5, 0
  movups  xmm2, XMMWORD PTR [rcx - 256]
  movups  xmm3, XMMWORD PTR [rcx - 3584]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, XMMWORD PTR [rcx - 256]
  movups  xmm3, XMMWORD PTR [rcx - 3584]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  /* k = 2, even */
  movss   xmm4, DWORD PTR [rdx + 16]
  shufps  xmm4, xmm4, 0
  movss   xmm5, DWORD PTR [rdx + 20]
  shufps  xmm5, xmm5, 0
  movups  xmm2, XMMWORD PTR [rcx - 512]
  movups  xmm3, XMMWORD PTR [rcx - 3328]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, XMMWORD PTR [rcx - 512]
  movups  xmm3, XMMWORD PTR [rcx - 3328]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  /* k = 3, odd */
  movss   xmm4, DWORD PTR [rdx + 24]
  shufps  xmm4, xmm4, 0
  movss   xmm5, DWORD PTR [rdx + 28]
  shufps  xmm5, xmm5, 0
  movups  xmm2, XMMWORD PTR [rcx - 768]
  movups  xmm3, XMMWORD PTR [rcx - 3072]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, XMMWORD PTR [rcx - 768]
  movups  xmm3, XMMWORD PTR [rcx - 3072]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  /* k = 4, even */
  movss   xmm4, DWORD PTR [rdx + 32]
  shufps  xmm4, xmm4, 0
  movss   xmm5, DWORD PTR [rdx + 36]
  shufps  xmm5, xmm5, 0
  movups  xmm2, XMMWORD PTR [rcx - 1024]
  movups  xmm3, XMMWORD PTR [rcx - 2816]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, XMMWORD PTR [rcx - 1024]
  movups  xmm3, XMMWORD PTR [rcx - 2816]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  /* k = 5, odd */
  movss   xmm4, DWORD PTR [rdx + 40]
  shufps  xmm4, xmm4, 0
  movss   xmm5, DWORD PTR [rdx + 44]
  shufps  xmm5, xmm5, 0
  movups  xmm2, XMMWORD PTR [rcx - 1280]
  movups  xmm3, XMMWORD PTR [rcx - 2560]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, XMMWORD PTR [rcx - 1280]
  movups  xmm3, XMMWORD PTR [rcx - 2560]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  /* k = 6, even */
  movss   xmm4, DWORD PTR [rdx + 48]
  shufps  xmm4, xmm4, 0
  movss   xmm5, DWORD PTR [rdx + 52]
  shufps  xmm5, xmm5, 0
  movups  xmm2, XMMWORD PTR [rcx - 1536]
  movups  xmm3, XMMWORD PTR [rcx - 2304]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm2, xmm3
  addps   xmm0, xmm2
  movups  xmm2, XMMWORD PTR [rcx - 1536]
  movups  xmm3, XMMWORD PTR [rcx - 2304]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  /* k = 7, odd */
  movss   xmm4, DWORD PTR [rdx + 56]
  shufps  xmm4, xmm4, 0
  movss   xmm5, DWORD PTR [rdx + 60]
  shufps  xmm5, xmm5, 0
  movups  xmm2, XMMWORD PTR [rcx - 1792]
  movups  xmm3, XMMWORD PTR [rcx - 2048]
  mulps   xmm2, xmm4
  mulps   xmm3, xmm5
  subps   xmm3, xmm2
  addps   xmm0, xmm3
  movups  xmm2, XMMWORD PTR [rcx - 1792]
  movups  xmm3, XMMWORD PTR [rcx - 2048]
  mulps   xmm2, xmm5
  mulps   xmm3, xmm4
  addps   xmm2, xmm3
  addps   xmm1, xmm2

  movups  XMMWORD PTR [r8], xmm0
  movups  XMMWORD PTR [r8 + 16], xmm1
  ret
