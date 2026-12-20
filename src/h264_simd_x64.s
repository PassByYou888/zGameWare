# Unified x64 SIMD/scalar kernels for the pure-Pascal H.264 codec.
#
# Most routines follow the Win64 leaf ABI: RCX, RDX, R8, R9 are the first four
# arguments and only volatile registers are used. Two exceptions exist:
# the 4x4 SATD saves XMM6-XMM15 because Win64 treats them as nonvolatile, and
# the deblock helper preserves RBX/RBP/RDI/RSI/R12-R15 and uses a stack frame
# because it keeps the full p/q sample set in registers while filtering four
# samples.
# All integer widths and wrap-around points match the Pascal reference exactly;
# this is required because the encoder reconstructs the same residual path that
# the decoder later verifies.
#
# Build with the FPC-bundled GNU assembler:
#   as.exe --64 -o h264_simd_x64.obj h264_simd_x64.s

.intel_syntax noprefix
.text

# -----------------------------------------------------------------------------
# CPU feature discovery.
# Returns a bit mask:
#   bit 0 SSE2, bit 1 SSSE3, bit 2 SSE4.1, bit 3 AVX, bit 4 AVX2.
# AVX/AVX2 are reported only when the OS has enabled XMM+YMM state via XCR0.
# -----------------------------------------------------------------------------
.globl h264_cpu_features
h264_cpu_features:
    push    rbx
    xor     r8d, r8d

    xor     eax, eax
    cpuid
    mov     r11d, eax                 # highest basic CPUID leaf

    cmp     r11d, 1
    jb      .Lcpu_done

    mov     eax, 1
    xor     ecx, ecx
    cpuid

    bt      edx, 26                   # SSE2
    jnc     .Lcpu_no_sse2
    or      r8d, 1
.Lcpu_no_sse2:

    bt      ecx, 9                    # SSSE3
    jnc     .Lcpu_no_ssse3
    or      r8d, 2
.Lcpu_no_ssse3:

    bt      ecx, 19                   # SSE4.1
    jnc     .Lcpu_no_sse41
    or      r8d, 4
.Lcpu_no_sse41:

    # AVX requires both the CPU bit and OSXSAVE plus XCR0[2:1] = 11b.
    bt      ecx, 28
    jnc     .Lcpu_no_avx
    bt      ecx, 27
    jnc     .Lcpu_no_avx
    xor     ecx, ecx
    xgetbv
    and     eax, 6
    cmp     eax, 6
    jne     .Lcpu_no_avx
    or      r8d, 8

    cmp     r11d, 7
    jb      .Lcpu_no_avx
    mov     eax, 7
    xor     ecx, ecx
    cpuid
    bt      ebx, 5                    # AVX2
    jnc     .Lcpu_no_avx
    or      r8d, 16
.Lcpu_no_avx:

.Lcpu_done:
    mov     eax, r8d
    pop     rbx
    ret


# -----------------------------------------------------------------------------
# 4x4 integer transform primitives.
#
# Each 4x4 block is 16 int16 values in raster order. The Pascal implementation
# stores every intermediate back into int16, so paddw/psubw wrap-around is the
# exact equivalent of the reference assignments. Arithmetic right shifts use
# psraw, matching SAR16.
# -----------------------------------------------------------------------------

# Transpose the four low 4-word rows in xmm0..xmm3.
# xmm0..xmm3 are both input and output; xmm5 is scratch.
.macro TRANSPOSE4X4W
    punpcklwd   xmm0, xmm1            # a0 b0 a1 b1 a2 b2 a3 b3
    punpcklwd   xmm2, xmm3            # c0 d0 c1 d1 c2 d2 c3 d3
    movdqa      xmm5, xmm0
    punpckldq   xmm0, xmm2            # column 0 low, column 1 high
    punpckhdq   xmm5, xmm2            # column 2 low, column 3 high
    movdqa      xmm1, xmm0
    psrldq      xmm1, 8               # column 1
    movdqa      xmm3, xmm5
    psrldq      xmm3, 8               # column 3
    movq        xmm0, xmm0            # column 0, clear upper 64 bits
    movq        xmm2, xmm5            # column 2, clear upper 64 bits
.endm

# Forward 4-point butterfly across four registers (one 4-word vector per row).
# out0 = a + b + c + d
# out1 = 2a + b - c - 2d
# out2 = a - b - c + d
# out3 = a - 2b + 2c - d
# Inputs xmm0..xmm3, outputs xmm0..xmm3, scratch xmm4/xmm5.
.macro BUTTERFLY_FWD
    movdqa      xmm4, xmm0            # a
    paddw       xmm0, xmm3            # E = a + d
    psubw       xmm4, xmm3            # f = a - d
    movdqa      xmm5, xmm1            # b
    paddw       xmm1, xmm2            # g = b + c
    psubw       xmm5, xmm2            # h = b - c
    movdqa      xmm2, xmm0            # E
    paddw       xmm0, xmm1            # out0
    psubw       xmm2, xmm1            # out2
    movdqa      xmm3, xmm4            # f
    paddw       xmm3, xmm3            # 2f
    paddw       xmm3, xmm5            # out1
    psubw       xmm4, xmm5            # f - h
    psubw       xmm4, xmm5            # f - 2h
    movdqa      xmm1, xmm3            # out1
    movdqa      xmm3, xmm4            # out3
.endm

# Inverse 4-point butterfly, no final rounding.
# E = a + c, f = a - c, g = b + (d >> 1), h = (b >> 1) - d
# out0 = E + g, out1 = f + h, out2 = f - h, out3 = E - g
# Inputs xmm0..xmm3, outputs xmm0..xmm3, scratch xmm4/xmm5.
.macro BUTTERFLY_INV_RAW
    movdqa      xmm4, xmm0            # a
    paddw       xmm0, xmm2            # E = a + c
    psubw       xmm4, xmm2            # f = a - c
    movdqa      xmm5, xmm1            # b
    psraw       xmm5, 1               # b >> 1
    psubw       xmm5, xmm3            # h = (b >> 1) - d
    movdqa      xmm2, xmm3            # d
    psraw       xmm2, 1               # d >> 1
    paddw       xmm1, xmm2            # g = b + (d >> 1)
    movdqa      xmm3, xmm0            # E
    paddw       xmm0, xmm1            # out0
    psubw       xmm3, xmm1            # out3
    movdqa      xmm1, xmm4            # f
    paddw       xmm1, xmm5            # out1
    psubw       xmm4, xmm5            # out2
    movdqa      xmm2, xmm4            # out2
.endm

# Add the +32 rounding and >>6 rescale used by the inverse column pass.
# The reference passes (E + g + 32) through SmallInt before SAR16, therefore
# the 16-bit paddw wrap here is intentional and matches the Pascal code.
.macro IREScale
    movdqa      xmm4, XMMWORD PTR [rip + .Lvec_w32]
    paddw       xmm0, xmm4
    paddw       xmm1, xmm4
    paddw       xmm2, xmm4
    paddw       xmm3, xmm4
    psraw       xmm0, 6
    psraw       xmm1, 6
    psraw       xmm2, 6
    psraw       xmm3, 6
.endm

.globl h264_core_4x4_x64
h264_core_4x4_x64:
    movq        xmm0, QWORD PTR [rcx + 0]
    movq        xmm1, QWORD PTR [rcx + 8]
    movq        xmm2, QWORD PTR [rcx + 16]
    movq        xmm3, QWORD PTR [rcx + 24]

    BUTTERFLY_FWD                      # vertical pass
    TRANSPOSE4X4W
    BUTTERFLY_FWD                      # horizontal pass
    TRANSPOSE4X4W

    movq        QWORD PTR [rcx + 0], xmm0
    movq        QWORD PTR [rcx + 8], xmm1
    movq        QWORD PTR [rcx + 16], xmm2
    movq        QWORD PTR [rcx + 24], xmm3
    ret

.globl h264_icore_4x4_x64
h264_icore_4x4_x64:
    movq        xmm0, QWORD PTR [rcx + 0]
    movq        xmm1, QWORD PTR [rcx + 8]
    movq        xmm2, QWORD PTR [rcx + 16]
    movq        xmm3, QWORD PTR [rcx + 24]

    TRANSPOSE4X4W
    BUTTERFLY_INV_RAW                  # first (row) pass, no rescale
    TRANSPOSE4X4W
    BUTTERFLY_INV_RAW                  # second (column) pass
    IREScale

    movq        QWORD PTR [rcx + 0], xmm0
    movq        QWORD PTR [rcx + 8], xmm1
    movq        QWORD PTR [rcx + 16], xmm2
    movq        QWORD PTR [rcx + 24], xmm3
    ret


# -----------------------------------------------------------------------------
# Intra prediction primitives.
#
# Dst always uses the codec's fixed 16-byte prediction stride. Src points at
# the current block origin; the top row is at Src - stride and the left column
# at Src - 1, exactly as in Z.h264.Intra_pred.pas.
# -----------------------------------------------------------------------------

# procedure h264_intra_top4_x64(Src, Dst: pbyte; stride: int32)
.globl h264_intra_top4_x64
h264_intra_top4_x64:
    mov         r10, rcx
    sub         r10, r8
    mov         eax, DWORD PTR [r10]
    movd        xmm0, eax
    pshufd      xmm0, xmm0, 0
    movd        DWORD PTR [rdx + 0], xmm0
    movd        DWORD PTR [rdx + 16], xmm0
    movd        DWORD PTR [rdx + 32], xmm0
    movd        DWORD PTR [rdx + 48], xmm0
    ret

# procedure h264_intra_left4_x64(Src, Dst: pbyte; stride: int32)
.globl h264_intra_left4_x64
h264_intra_left4_x64:
    .rept 4
    movzx       eax, BYTE PTR [rcx - 1]
    imul        eax, eax, 0x01010101
    mov         DWORD PTR [rdx], eax
    add         rcx, r8
    add         rdx, 16
    .endr
    ret

# procedure h264_intra_dc4_x64(Src, Dst: pbyte; stride: int32; flags: int32)
# flags bit 0 = top available, bit 1 = left available.
.globl h264_intra_dc4_x64
h264_intra_dc4_x64:
    xor         r10d, r10d
    xor         r11d, r11d
    test        r9d, 1
    jz          .Ldc4_no_top
    mov         r10, rcx
    sub         r10, r8
    movd        xmm1, DWORD PTR [r10]
    pxor        xmm0, xmm0
    psadbw      xmm1, xmm0
    movd        r10d, xmm1
    mov         r11d, 2
.Ldc4_no_top:
    test        r9d, 2
    jz          .Ldc4_no_left
    mov         eax, 4
.Ldc4_left_loop:
    movzx       r9d, BYTE PTR [rcx - 1]
    add         r10d, r9d
    add         rcx, r8
    dec         eax
    jnz         .Ldc4_left_loop
    add         r11d, 2
.Ldc4_no_left:
    cmp         r11d, 4
    jne         .Ldc4_shift2
    add         r10d, 4
    shr         r10d, 3
    jmp         .Ldc4_write
.Ldc4_shift2:
    cmp         r11d, 2
    jne         .Ldc4_default
    add         r10d, 2
    shr         r10d, 2
    jmp         .Ldc4_write
.Ldc4_default:
    mov         r10d, 128
.Ldc4_write:
    imul        eax, r10d, 0x01010101
    mov         DWORD PTR [rdx + 0], eax
    mov         DWORD PTR [rdx + 16], eax
    mov         DWORD PTR [rdx + 32], eax
    mov         DWORD PTR [rdx + 48], eax
    ret

# procedure h264_intra_ddl4_ssse3(Src, Dst: pbyte; stride: int32)
# Implements Intra_4x4_Diagonal_Down_Left. The three-tap [1,2,1] convolution
# is evaluated four samples at a time with pshufb/pmaddubsw.
.globl h264_intra_ddl4_ssse3
h264_intra_ddl4_ssse3:
    mov         r10, rcx
    sub         r10, r8
    movq        xmm5, QWORD PTR [r10]   # p0..p7
    movdqa      xmm1, XMMWORD PTR [rip + .Lddl_pair_mask]
    movdqa      xmm2, XMMWORD PTR [rip + .Lddl_pair_coef]
    movdqa      xmm3, XMMWORD PTR [rip + .Lddl_third_mask]
    movdqa      xmm4, XMMWORD PTR [rip + .Lddl_one_coef]

    .irp row, 0, 1, 2, 3
    movdqa      xmm0, xmm5
    .if \row > 0
    psrldq      xmm0, \row
    .endif
    pshufb      xmm0, xmm1
    pmaddubsw   xmm0, xmm2
    movdqa      xmm1, xmm5
    .if \row > 0
    psrldq      xmm1, \row
    .endif
    pshufb      xmm1, xmm3
    pmaddubsw   xmm1, xmm4
    paddw       xmm0, xmm1
    movdqa      xmm1, XMMWORD PTR [rip + .Lvec_w2]
    paddw       xmm0, xmm1
    psrlw       xmm0, 2
    packuswb    xmm0, xmm0
    movd        DWORD PTR [rdx + \row * 16], xmm0
    movdqa      xmm1, XMMWORD PTR [rip + .Lddl_pair_mask]
    .endr

    # The bottom-right sample is specified separately: (p6 + 3*p7 + 2) >> 2.
    movzx       eax, BYTE PTR [r10 + 7]
    imul        eax, eax, 3
    movzx       r9d, BYTE PTR [r10 + 6]
    add         eax, r9d
    add         eax, 2
    shr         eax, 2
    mov         BYTE PTR [rdx + 51], al
    ret

# procedure h264_intra_top8_x64(Src, Dst: pbyte; stride: int32)
.globl h264_intra_top8_x64
h264_intra_top8_x64:
    mov         r10, rcx
    sub         r10, r8
    movq        xmm0, QWORD PTR [r10]
    .rept 8
    movq        QWORD PTR [rdx], xmm0
    add         rdx, 16
    .endr
    ret

# procedure h264_intra_left8_x64(Src, Dst: pbyte; stride: int32)
.globl h264_intra_left8_x64
h264_intra_left8_x64:
    .rept 8
    movzx       eax, BYTE PTR [rcx - 1]
    imul        eax, eax, 0x01010101
    movd        xmm0, eax
    punpckldq   xmm0, xmm0
    movq        QWORD PTR [rdx], xmm0
    add         rcx, r8
    add         rdx, 16
    .endr
    ret


# -----------------------------------------------------------------------------
# Pixel primitives.
# -----------------------------------------------------------------------------

# int32 h264_sad_4x4_sse2(pix1, pix2: pbyte; stride: int32)
# Both sources use their real image stride; only four bytes per row are read.
.globl h264_sad_4x4_sse2
h264_sad_4x4_sse2:
    pxor        xmm0, xmm0
    movd        xmm1, DWORD PTR [rcx]
    movd        xmm2, DWORD PTR [rdx]
    psadbw      xmm1, xmm2
    paddq       xmm0, xmm1
    movd        xmm1, DWORD PTR [rcx + r8]
    movd        xmm2, DWORD PTR [rdx + r8]
    psadbw      xmm1, xmm2
    paddq       xmm0, xmm1
    lea         r9, [rcx + r8 * 2]
    lea         r10, [rdx + r8 * 2]
    movd        xmm1, DWORD PTR [r9]
    movd        xmm2, DWORD PTR [r10]
    psadbw      xmm1, xmm2
    paddq       xmm0, xmm1
    movd        xmm1, DWORD PTR [r9 + r8]
    movd        xmm2, DWORD PTR [r10 + r8]
    psadbw      xmm1, xmm2
    paddq       xmm0, xmm1
    movd        eax, xmm0
    ret

# int32 h264_sad_8x8_sse2(pix1, pix2: pbyte; stride: int32)
.globl h264_sad_8x8_sse2
h264_sad_8x8_sse2:
    pxor        xmm0, xmm0
    .rept 8
    movq        xmm1, QWORD PTR [rcx]
    movq        xmm2, QWORD PTR [rdx]
    psadbw      xmm1, xmm2
    paddq       xmm0, xmm1
    add         rcx, r8
    add         rdx, r8
    .endr
    movd        eax, xmm0
    ret

# procedure h264_pixel_sub_4x4_sse2(pix1, pix2: pbyte; diff: int16_p)
# pix1/pix2 are packed with stride 16; diff is four int16 words per row.
.globl h264_pixel_sub_4x4_sse2
h264_pixel_sub_4x4_sse2:
    pxor        xmm3, xmm3
    .rept 4
    movd        xmm0, DWORD PTR [rcx]
    movd        xmm1, DWORD PTR [rdx]
    punpcklbw   xmm0, xmm3
    punpcklbw   xmm1, xmm3
    psubw       xmm0, xmm1
    movq        QWORD PTR [r8], xmm0
    add         rcx, 16
    add         rdx, 16
    add         r8, 8
    .endr
    ret

# procedure h264_pixel_add_4x4_sse2(pix1, pix2: pbyte; diff: int16_p)
# packuswb implements the Pascal Clip(0..255) exactly.
.globl h264_pixel_add_4x4_sse2
h264_pixel_add_4x4_sse2:
    pxor        xmm3, xmm3
    .rept 4
    movd        xmm0, DWORD PTR [rdx]
    punpcklbw   xmm0, xmm3
    movq        xmm1, QWORD PTR [r8]
    paddw       xmm0, xmm1
    packuswb    xmm0, xmm3
    movd        DWORD PTR [rcx], xmm0
    add         rcx, 16
    add         rdx, 16
    add         r8, 8
    .endr
    ret

# procedure h264_pixel_avg_8x8_sse2(src1, src2, dest: pbyte; stride: int32)
# dest is packed with stride 16; sources use the supplied image stride.
.globl h264_pixel_avg_8x8_sse2
h264_pixel_avg_8x8_sse2:
    mov         r10d, 8
.Lavg8_loop:
    movq        xmm0, QWORD PTR [rcx]
    movq        xmm1, QWORD PTR [rdx]
    pavgb       xmm0, xmm1
    movq        QWORD PTR [r8], xmm0
    add         rcx, r9
    add         rdx, r9
    add         r8, 16
    dec         r10d
    jnz         .Lavg8_loop
    ret


# -----------------------------------------------------------------------------
# Scalar x64 H.264 luma deblock block filter (four samples per call).
#
# The Pascal reference filters one 4-pixel edge segment at a time. This routine
# replaces the four nested Pascal calls and their p[]/q[] array traffic with a
# single register-resident implementation for one block edge. It implements the
# exact 8.7.2.3 rules for bS < 4 and bS == 4, including the per-sample
# UseFilter() predicate. Samples that fail UseFilter() are left untouched.
#
# Arguments (Win64):
#   RCX = pix   pointer to the first q0 sample
#   RDX = step  sample-to-sample step (stride for vertical edges, 1 for horizontal)
#   R8  = unit  q0-to-q1 byte distance (1 for vertical edges, stride for horizontal)
#   R9D = strength  bS value (1..4)
#   [rsp+40] = alpha
#   [rsp+48] = beta
#   [rsp+56] = tc0 (TAB_TC0[strength,indexA], only used when strength < 4)
#
# The routine preserves all non-volatile GPRs and writes only p2..q2. For
# bS < 4 p2/q2 are left untouched, matching the Pascal reference which writes
# them back with their original values.
# -----------------------------------------------------------------------------
.globl h264_deblock_luma_block_x64
h264_deblock_luma_block_x64:
    push        rbx
    push        rbp
    push        rdi
    push        rsi
    push        r12
    push        r13
    push        r14
    push        r15
    sub         rsp, 64

    mov         r10, rcx                  # q0 of the first sample
    mov         r11, rdx                  # sample step
    mov         r15, r8                   # q0 -> q1 distance

    # Argument slots moved by 64 (pushes) + 64 (locals).
    mov         r12d, DWORD PTR [rsp+168] # alpha
    mov         eax, DWORD PTR [rsp+176]  # beta
    mov         DWORD PTR [rsp+4], eax
    mov         eax, DWORD PTR [rsp+184]  # tc0
    mov         DWORD PTR [rsp+8], eax
    mov         DWORD PTR [rsp+0], r9d    # strength (fourth register argument)
    mov         DWORD PTR [rsp+12], 4     # four samples per block

.Ldb_row:
    # Load p3,p2,p1,p0,q0,q1,q2,q3 for the current sample.
    mov         r13, r15
    shl         r13, 2                    # 4*unit
    neg         r13
    movzx       eax, BYTE PTR [r10 + r13] # p3 (r13 = -4*unit)
    mov         r14, r15
    lea         r14, [r14 + r14*2]        # 3*unit
    neg         r14
    movzx       ebx, BYTE PTR [r10 + r14] # p2 (r14 = -3*unit)
    mov         r14, r15
    shl         r14, 1                    # 2*unit
    neg         r14
    movzx       ecx, BYTE PTR [r10 + r14] # p1 (r14 = -2*unit)
    mov         r13, r15
    neg         r13
    movzx       edx, BYTE PTR [r10 + r13] # p0 (r13 = -unit)
    movzx       esi, BYTE PTR [r10]       # q0
    mov         r13, r15
    movzx       edi, BYTE PTR [r10 + r13] # q1
    mov         r14, r15
    shl         r14, 1                    # 2*unit
    movzx       ebp, BYTE PTR [r10 + r14] # q2
    lea         r13, [r14 + r15]          # 3*unit
    movzx       r8d, BYTE PTR [r10 + r13] # q3
    mov         DWORD PTR [rsp+20], r8d   # q3 is needed again by the bS==4 q side

    # ap = |p2 - p0|
    mov         r9d, ebx
    sub         r9d, edx
    mov         r13d, r9d
    sar         r13d, 31
    xor         r9d, r13d
    sub         r9d, r13d

    # aq = |q2 - q0|
    mov         r14d, ebp
    sub         r14d, esi
    mov         r13d, r14d
    sar         r13d, 31
    xor         r14d, r13d
    sub         r14d, r13d

    # UseFilter(): |p0-q0| < alpha and |p1-p0| < beta and |q1-q0| < beta
    mov         r13d, edx
    sub         r13d, esi
    mov         r8d, r13d
    sar         r8d, 31
    xor         r13d, r8d
    sub         r13d, r8d
    cmp         r13d, r12d
    jge         .Ldb_next

    mov         r13d, ecx
    sub         r13d, edx
    mov         r8d, r13d
    sar         r8d, 31
    xor         r13d, r8d
    sub         r13d, r8d
    cmp         r13d, DWORD PTR [rsp+4]
    jge         .Ldb_next

    mov         r13d, edi
    sub         r13d, esi
    mov         r8d, r13d
    sar         r8d, 31
    xor         r13d, r8d
    sub         r13d, r8d
    cmp         r13d, DWORD PTR [rsp+4]
    jge         .Ldb_next

    cmp         DWORD PTR [rsp+0], 4
    je          .Ldb_bs4

    # ------------------------------------------------------------------
    # bS < 4 path.
    # tc = tc0 + (ap < beta) + (aq < beta)
    # ------------------------------------------------------------------
    mov         r13d, DWORD PTR [rsp+8]
    cmp         r9d, DWORD PTR [rsp+4]
    jge         .Ldb_tc_no_ap
    inc         r13d
.Ldb_tc_no_ap:
    cmp         r14d, DWORD PTR [rsp+4]
    jge         .Ldb_tc_no_aq
    inc         r13d
.Ldb_tc_no_aq:
    # delta = SAR32((q0-p0)<<2 + (p1-q1) + 4, 3), clipped to [-tc,tc]
    mov         eax, esi
    sub         eax, edx
    shl         eax, 2
    mov         r8d, ecx
    sub         r8d, edi
    add         eax, r8d
    add         eax, 4
    sar         eax, 3

    mov         r8d, r13d
    neg         r8d
    cmp         eax, r8d
    jge         .Ldb_delta_hi
    mov         eax, r8d
    jmp         .Ldb_delta_ok
.Ldb_delta_hi:
    cmp         eax, r13d
    jle         .Ldb_delta_ok
    mov         eax, r13d
.Ldb_delta_ok:
    mov         r8d, eax                  # preserve delta

    # p1 += clip3(-tc0, SAR32(p2 + ((p0+q0+1)>>1) - 2*p1, 1), tc0)
    cmp         r9d, DWORD PTR [rsp+4]
    jge         .Ldb_p1_done
    mov         eax, ebx
    mov         r13d, edx
    add         r13d, esi
    inc         r13d
    sar         r13d, 1
    add         eax, r13d
    mov         r13d, ecx
    shl         r13d, 1
    sub         eax, r13d
    sar         eax, 1
    mov         r13d, DWORD PTR [rsp+8]
    neg         r13d
    cmp         eax, r13d
    jge         .Ldb_p1_hi
    mov         eax, r13d
    jmp         .Ldb_p1_ok
.Ldb_p1_hi:
    cmp         eax, DWORD PTR [rsp+8]
    jle         .Ldb_p1_ok
    mov         eax, DWORD PTR [rsp+8]
.Ldb_p1_ok:
    add         ecx, eax
.Ldb_p1_done:

    # q1 += clip3(-tc0, SAR32(q2 + ((p0+q0+1)>>1) - 2*q1, 1), tc0)
    cmp         r14d, DWORD PTR [rsp+4]
    jge         .Ldb_q1_done
    mov         eax, ebp
    mov         r13d, edx
    add         r13d, esi
    inc         r13d
    sar         r13d, 1
    add         eax, r13d
    mov         r13d, edi
    shl         r13d, 1
    sub         eax, r13d
    sar         eax, 1
    mov         r13d, DWORD PTR [rsp+8]
    neg         r13d
    cmp         eax, r13d
    jge         .Ldb_q1_hi
    mov         eax, r13d
    jmp         .Ldb_q1_ok
.Ldb_q1_hi:
    cmp         eax, DWORD PTR [rsp+8]
    jle         .Ldb_q1_ok
    mov         eax, DWORD PTR [rsp+8]
.Ldb_q1_ok:
    add         edi, eax
.Ldb_q1_done:

    # p0 = clip(p0 + delta); q0 = clip(q0 - delta)
    mov         eax, edx
    add         eax, r8d
    cmp         eax, 255
    jle         .Ldb_p0_low_ok
    mov         eax, 255
.Ldb_p0_low_ok:
    test        eax, eax
    jns         .Ldb_p0_ok
    xor         eax, eax
.Ldb_p0_ok:
    mov         edx, eax

    mov         eax, esi
    sub         eax, r8d
    cmp         eax, 255
    jle         .Ldb_q0_low_ok
    mov         eax, 255
.Ldb_q0_low_ok:
    test        eax, eax
    jns         .Ldb_q0_ok
    xor         eax, eax
.Ldb_q0_ok:
    mov         esi, eax

    # bS < 4 never changes p2/q2: store only the four filtered samples.
    mov         r13, r15
    shl         r13, 1                    # 2*unit
    neg         r13
    mov         BYTE PTR [r10 + r13], cl  # p1
    mov         r13, r15
    neg         r13
    mov         BYTE PTR [r10 + r13], dl  # p0
    mov         BYTE PTR [r10], sil       # q0
    mov         BYTE PTR [r10 + r15], dil # q1
    jmp         .Ldb_next

    # ------------------------------------------------------------------
    # bS == 4 path. p and q sides are computed independently and blended
    # with the exact strong/weak predicate from the Pascal code.
    # ------------------------------------------------------------------
.Ldb_bs4:
    # alpha_limit = (alpha >> 2) + 2
    mov         eax, r12d
    shr         eax, 2
    add         eax, 2
    mov         DWORD PTR [rsp+16], eax

    # p side predicate: ap < beta and |p0-q0| < alpha_limit
    cmp         r9d, DWORD PTR [rsp+4]
    jge         .Ldb_p_weak
    mov         r13d, edx
    sub         r13d, esi
    mov         r8d, r13d
    sar         r8d, 31
    xor         r13d, r8d
    sub         r13d, r8d
    cmp         r13d, DWORD PTR [rsp+16]
    jge         .Ldb_p_weak

    # strong p: pf0=(p2+2p1+2p0+2q0+q1+4)>>3
    mov         eax, ebx
    mov         r13d, ecx
    shl         r13d, 1
    add         eax, r13d
    mov         r13d, edx
    shl         r13d, 1
    add         eax, r13d
    mov         r13d, esi
    shl         r13d, 1
    add         eax, r13d
    add         eax, edi
    add         eax, 4
    sar         eax, 3
    mov         DWORD PTR [rsp+24], eax

    # pf1=(p2+p1+p0+q0+2)>>2
    mov         eax, ebx
    add         eax, ecx
    add         eax, edx
    add         eax, esi
    add         eax, 2
    sar         eax, 2
    mov         DWORD PTR [rsp+28], eax

    # pf2=(2p3+3p2+p1+p0+q0+4)>>3
    mov         eax, ecx
    add         eax, edx
    add         eax, esi                       # p1+p0+q0
    mov         r13d, ebx
    lea         r13d, [r13d + r13d*2]          # 3*p2
    add         eax, r13d
    mov         r13d, eax
    # 2*p3 lives in the saved p3 byte loaded at row start but eax was reused;
    # reload p3 (it is immutable and still in memory).
    mov         r13, r15
    shl         r13, 2
    neg         r13
    movzx       r8d, BYTE PTR [r10 + r13]
    shl         r8d, 1
    add         eax, r8d
    add         eax, 4
    sar         eax, 3
    mov         DWORD PTR [rsp+32], eax
    jmp         .Ldb_p_done

.Ldb_p_weak:
    # pf0=(2p1+p0+q1+2)>>2
    mov         eax, ecx
    shl         eax, 1
    add         eax, edx
    add         eax, edi
    add         eax, 2
    sar         eax, 2
    mov         DWORD PTR [rsp+24], eax
    mov         DWORD PTR [rsp+28], ecx         # pf1=p1
    mov         DWORD PTR [rsp+32], ebx         # pf2=p2
.Ldb_p_done:

    # q side predicate: aq < beta and |p0-q0| < alpha_limit
    cmp         r14d, DWORD PTR [rsp+4]
    jge         .Ldb_q_weak
    mov         r13d, edx
    sub         r13d, esi
    mov         r8d, r13d
    sar         r8d, 31
    xor         r13d, r8d
    sub         r13d, r8d
    cmp         r13d, DWORD PTR [rsp+16]
    jge         .Ldb_q_weak

    # strong q: qf0=(q2+2q1+2q0+2p0+p1+4)>>3
    mov         eax, ebp
    mov         r13d, edi
    shl         r13d, 1
    add         eax, r13d
    mov         r13d, esi
    shl         r13d, 1
    add         eax, r13d
    mov         r13d, edx
    shl         r13d, 1
    add         eax, r13d
    add         eax, ecx
    add         eax, 4
    sar         eax, 3
    mov         DWORD PTR [rsp+36], eax

    # qf1=(q2+q1+q0+p0+2)>>2
    mov         eax, ebp
    add         eax, edi
    add         eax, esi
    add         eax, edx
    add         eax, 2
    sar         eax, 2
    mov         DWORD PTR [rsp+40], eax

    # qf2=(2q3+3q2+q1+q0+p0+4)>>3
    mov         eax, edi
    add         eax, esi
    add         eax, edx                       # q1+q0+p0
    mov         r13d, ebp
    lea         r13d, [r13d + r13d*2]          # 3*q2
    add         eax, r13d
    mov         r8d, DWORD PTR [rsp+20]        # restore q3 clobbered by p-side temps
    mov         r13d, r8d
    shl         r13d, 1                        # 2*q3
    add         eax, r13d
    add         eax, 4
    sar         eax, 3
    mov         DWORD PTR [rsp+44], eax
    jmp         .Ldb_q_done

.Ldb_q_weak:
    # qf0=(2q1+q0+p1+2)>>2, qf1=q1, qf2=q2
    mov         eax, edi
    shl         eax, 1
    add         eax, esi
    add         eax, ecx
    add         eax, 2
    sar         eax, 2
    mov         DWORD PTR [rsp+36], eax
    mov         DWORD PTR [rsp+40], edi
    mov         DWORD PTR [rsp+44], ebp
.Ldb_q_done:

    # Store p2,p1,p0,q0,q1,q2 from the computed fields.
    mov         r13, r15
    lea         r13, [r13 + r13*2]        # 3*unit
    neg         r13
    mov         eax, DWORD PTR [rsp+32]
    mov         BYTE PTR [r10 + r13], al  # p2
    mov         r13, r15
    shl         r13, 1                    # 2*unit
    neg         r13
    mov         eax, DWORD PTR [rsp+28]
    mov         BYTE PTR [r10 + r13], al  # p1
    mov         r13, r15
    neg         r13
    mov         eax, DWORD PTR [rsp+24]
    mov         BYTE PTR [r10 + r13], al  # p0
    mov         eax, DWORD PTR [rsp+36]
    mov         BYTE PTR [r10], al        # q0
    mov         eax, DWORD PTR [rsp+40]
    mov         BYTE PTR [r10 + r15], al  # q1
    mov         r13, r15
    shl         r13, 1                    # 2*unit
    mov         eax, DWORD PTR [rsp+44]
    mov         BYTE PTR [r10 + r13], al  # q2

.Ldb_next:
    add         r10, r11
    dec         DWORD PTR [rsp+12]
    jnz         .Ldb_row

    add         rsp, 64
    pop         r15
    pop         r14
    pop         r13
    pop         r12
    pop         rsi
    pop         rdi
    pop         rbp
    pop         rbx
    ret


# -----------------------------------------------------------------------------
# 4x4 SATD (Sum of Absolute Transformed Differences), SSE2.
#
# This replaces the legacy MMX SATD used by pixel_init. The transform is the
# separable 4-point Hadamard butterfly. Row/column output order may differ from
# the Pascal matrix, but every valid Hadamard ordering is a permutation/sign
# change of the same coefficients, so the L1 norm is identical.
#
# Arguments: pix1=RCX, pix2=RDX, stride=R8 (pix1 always advances 16 bytes,
# matching satd_4x4_pas). Returns EAX. XMM6-XMM15 are nonvolatile on Win64,
# so the function saves them in a 168-byte aligned frame and restores them
# before returning.
# -----------------------------------------------------------------------------

# Transform four int16 lanes in XMM0. Clobbers XMM1-XMM4.
.macro H264_SATD4_ROW
    movdqa      xmm1, xmm0
    pshuflw     xmm1, xmm0, 0xB1       # [b,a,d,c]
    movdqa      xmm2, xmm0
    paddw       xmm2, xmm1             # s = [a+b,b+a,c+d,d+c]
    psubw       xmm0, xmm1             # d = [a-b,b-a,c-d,d-c]
    movdqa      xmm1, xmm2
    pshufd      xmm1, xmm2, 0xB1       # swap the low two dwords: [c+d,c+d,a+b,a+b]
    movdqa      xmm3, xmm2
    paddw       xmm3, xmm1             # o0 = a+b+c+d
    psubw       xmm2, xmm1             # o1 = a+b-c-d
    movdqa      xmm1, xmm0
    pshufd      xmm1, xmm0, 0xB1       # swap the low two dwords: [c-d,d-c,a-b,b-a]
    movdqa      xmm4, xmm0
    paddw       xmm4, xmm1             # o2 = a-b+c-d
    psubw       xmm0, xmm1             # o3 = a-b-c+d
    punpcklwd   xmm3, xmm2             # [o0,o1,o0,o1,...]
    punpcklwd   xmm4, xmm0             # [o2,o3,o2,o3,...]
    punpckldq   xmm3, xmm4             # [o0,o1,o2,o3,...]
    movdqa      xmm0, xmm3
.endm

.globl h264_satd_4x4_sse2
h264_satd_4x4_sse2:
    sub         rsp, 168               # 160 bytes XMM save area + 8 align pad
    movdqa      XMMWORD PTR [rsp + 0], xmm6
    movdqa      XMMWORD PTR [rsp + 16], xmm7
    movdqa      XMMWORD PTR [rsp + 32], xmm8
    movdqa      XMMWORD PTR [rsp + 48], xmm9
    movdqa      XMMWORD PTR [rsp + 64], xmm10
    movdqa      XMMWORD PTR [rsp + 80], xmm11
    movdqa      XMMWORD PTR [rsp + 96], xmm12
    movdqa      XMMWORD PTR [rsp + 112], xmm13
    movdqa      XMMWORD PTR [rsp + 128], xmm14
    movdqa      XMMWORD PTR [rsp + 144], xmm15
    pxor        xmm7, xmm7

    pxor        xmm0, xmm0
    movd        xmm0, DWORD PTR [rcx]
    punpcklbw   xmm0, xmm7
    pxor        xmm1, xmm1
    movd        xmm1, DWORD PTR [rdx]
    punpcklbw   xmm1, xmm7
    psubw       xmm0, xmm1
    H264_SATD4_ROW
    movdqa      xmm8, xmm0
    add         rcx, 16
    add         rdx, r8

    pxor        xmm0, xmm0
    movd        xmm0, DWORD PTR [rcx]
    punpcklbw   xmm0, xmm7
    pxor        xmm1, xmm1
    movd        xmm1, DWORD PTR [rdx]
    punpcklbw   xmm1, xmm7
    psubw       xmm0, xmm1
    H264_SATD4_ROW
    movdqa      xmm9, xmm0
    add         rcx, 16
    add         rdx, r8

    pxor        xmm0, xmm0
    movd        xmm0, DWORD PTR [rcx]
    punpcklbw   xmm0, xmm7
    pxor        xmm1, xmm1
    movd        xmm1, DWORD PTR [rdx]
    punpcklbw   xmm1, xmm7
    psubw       xmm0, xmm1
    H264_SATD4_ROW
    movdqa      xmm10, xmm0
    add         rcx, 16
    add         rdx, r8

    pxor        xmm0, xmm0
    movd        xmm0, DWORD PTR [rcx]
    punpcklbw   xmm0, xmm7
    pxor        xmm1, xmm1
    movd        xmm1, DWORD PTR [rdx]
    punpcklbw   xmm1, xmm7
    psubw       xmm0, xmm1
    H264_SATD4_ROW
    movdqa      xmm11, xmm0

    # Transpose the four transformed rows into four columns. Each row holds
    # [o0,o1,o2,o3] in its low four int16 lanes.
    movdqa      xmm12, xmm8
    punpcklwd   xmm8, xmm9             # r0/r1 interleave
    movdqa      xmm13, xmm10
    punpcklwd   xmm10, xmm11           # r2/r3 interleave
    movdqa      xmm12, xmm8            # preserve the low-column pair
    punpckldq   xmm8, xmm10            # col0 (low), col1 (high)
    punpckhdq   xmm12, xmm10           # col2 (low), col3 (high)

    movdqa      xmm0, xmm8
    H264_SATD4_ROW
    movdqa      xmm13, xmm0            # column 0 coefficients
    psrldq      xmm8, 8
    movdqa      xmm0, xmm8
    H264_SATD4_ROW
    movdqa      xmm14, xmm0            # column 1 coefficients

    movdqa      xmm0, xmm12
    H264_SATD4_ROW
    movdqa      xmm15, xmm0            # column 2 coefficients
    psrldq      xmm12, 8
    movdqa      xmm0, xmm12
    H264_SATD4_ROW
    movdqa      xmm5, xmm0             # column 3 coefficients

    pabsw       xmm13, xmm13
    pabsw       xmm14, xmm14
    pabsw       xmm15, xmm15
    pabsw       xmm5, xmm5
    pmaddwd     xmm13, XMMWORD PTR [rip + .Lsatd_ones]
    pmaddwd     xmm14, XMMWORD PTR [rip + .Lsatd_ones]
    pmaddwd     xmm15, XMMWORD PTR [rip + .Lsatd_ones]
    pmaddwd     xmm5, XMMWORD PTR [rip + .Lsatd_ones]
    paddd       xmm13, xmm14
    paddd       xmm15, xmm5
    paddd       xmm13, xmm15

    movdqa      xmm1, xmm13
    pshufd      xmm1, xmm1, 0x4E
    paddd       xmm13, xmm1
    movdqa      xmm1, xmm13
    pshufd      xmm1, xmm1, 0xB1
    paddd       xmm13, xmm1
    movd        eax, xmm13

    movdqa      xmm6, XMMWORD PTR [rsp + 0]
    movdqa      xmm7, XMMWORD PTR [rsp + 16]
    movdqa      xmm8, XMMWORD PTR [rsp + 32]
    movdqa      xmm9, XMMWORD PTR [rsp + 48]
    movdqa      xmm10, XMMWORD PTR [rsp + 64]
    movdqa      xmm11, XMMWORD PTR [rsp + 80]
    movdqa      xmm12, XMMWORD PTR [rsp + 96]
    movdqa      xmm13, XMMWORD PTR [rsp + 112]
    movdqa      xmm14, XMMWORD PTR [rsp + 128]
    movdqa      xmm15, XMMWORD PTR [rsp + 144]
    add         rsp, 168
    ret


.section .rodata
.align 16
.Lvec_w32:
    .word 32, 32, 32, 32, 32, 32, 32, 32
.Lvec_w2:
    .word 2, 2, 2, 2, 2, 2, 2, 2
.Lddl_pair_mask:
    .byte 0, 1, 1, 2, 2, 3, 3, 4, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80
.Lddl_pair_coef:
    .byte 1, 2, 1, 2, 1, 2, 1, 2, 0, 0, 0, 0, 0, 0, 0, 0
.Lddl_third_mask:
    .byte 2, 0x80, 3, 0x80, 4, 0x80, 5, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80
.Lddl_one_coef:
    .byte 1, 0, 1, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0
.Lsatd_ones:
    .word 1, 1, 1, 1, 0, 0, 0, 0

