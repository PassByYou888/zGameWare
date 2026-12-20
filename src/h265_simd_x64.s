# x64 kernels for the pure-Pascal H.265/HEVC codec.
#
# Calling convention: Win64 ABI. RCX, RDX, R8, R9 carry the first four
# arguments, further arguments arrive on the stack at [rsp+40], [rsp+48], ...
# Every routine reproduces the Pascal result bit for bit, because the encoder
# reconstructs exactly the residual path that the decoder later verifies.
#
# Build with the assembler shipped with FPC:
#   as.exe --64 -o h265_simd_x64.obj h265_simd_x64.s

.intel_syntax noprefix
.text

# -----------------------------------------------------------------------------
# CPU feature discovery.
# Returns a bit mask: bit 0 SSE2, bit 1 SSSE3, bit 2 SSE4.1, bit 3 AVX,
# bit 4 AVX2. AVX and AVX2 are reported only when the OS enabled the YMM state.
# -----------------------------------------------------------------------------
.globl h265_cpu_features
h265_cpu_features:
    push    rbx
    xor     r8d, r8d

    xor     eax, eax
    cpuid
    mov     r11d, eax
    cmp     r11d, 1
    jb      .Lcpu_done

    mov     eax, 1
    xor     ecx, ecx
    cpuid

    bt      edx, 26
    jnc     .Lcpu_no_sse2
    or      r8d, 1
.Lcpu_no_sse2:

    bt      ecx, 9
    jnc     .Lcpu_no_ssse3
    or      r8d, 2
.Lcpu_no_ssse3:

    bt      ecx, 19
    jnc     .Lcpu_no_sse41
    or      r8d, 4
.Lcpu_no_sse41:

    bt      ecx, 28
    jnc     .Lcpu_done
    bt      ecx, 27
    jnc     .Lcpu_done

    xor     ecx, ecx
    xgetbv
    and     eax, 6
    cmp     eax, 6
    jne     .Lcpu_done
    or      r8d, 8

    mov     eax, 7
    xor     ecx, ecx
    cpuid
    bt      ebx, 5
    jnc     .Lcpu_done
    or      r8d, 16

.Lcpu_done:
    mov     eax, r8d
    pop     rbx
    ret

# -----------------------------------------------------------------------------
# void h265_add_residual_x64(uint8_t *dst, int stride, int16_t *coeffs, int n)
#
# dst[y*stride+x] = clip_u8(dst[y*stride+x] + coeffs[y*n+x]) for an n x n block.
# PADDSW saturates to int16, PACKUSWB clamps to 0..255: same order as Pascal.
# -----------------------------------------------------------------------------
.globl h265_add_residual_x64
h265_add_residual_x64:
    pxor    xmm7, xmm7
    movsxd  rdx, edx
    cmp     r9d, 4
    je      .Lar_n4

    xor     r11d, r11d
.Lar_row:
    xor     r10d, r10d
.Lar_col:
    movq    xmm0, [rcx + r10]
    movdqu  xmm1, [r8 + r10*2]
    punpcklbw xmm0, xmm7
    paddsw  xmm0, xmm1
    packuswb xmm0, xmm0
    movq    [rcx + r10], xmm0
    add     r10d, 8
    cmp     r10d, r9d
    jb      .Lar_col
    add     rcx, rdx
    lea     r8, [r8 + r9*2]
    inc     r11d
    cmp     r11d, r9d
    jb      .Lar_row
    ret

.Lar_n4:
    xor     r11d, r11d
.Lar4_row:
    movd    xmm0, [rcx]
    movq    xmm1, [r8]
    punpcklbw xmm0, xmm7
    paddsw  xmm0, xmm1
    packuswb xmm0, xmm0
    movd    [rcx], xmm0
    add     rcx, rdx
    add     r8, 8
    inc     r11d
    cmp     r11d, 4
    jb      .Lar4_row
    ret

# -----------------------------------------------------------------------------
# void h265_idct_x64(int16_t *src, int16_t *dst, int log2N, int8_t *mat)
#
# Bit exact HEVC inverse transform. mat is the 32x32 int8 basis with a row
# stride of 32 bytes; rows k*step are read with step = 32/n.
#
# Pass one walks each output row and produces four neighbouring columns:
#   tmp[out][i] = clip16((sum_k M[k][out]*src[k][i] + 64) >> 7)
# Pass two walks each tmp row and produces four output columns:
#   dst[i][j]   = clip16((sum_k M[k][j]*tmp[i][k] + 2048) >> 12)
# The int32 accumulators cannot overflow: |M| <= 90, |src| <= 32768, n <= 32.
# -----------------------------------------------------------------------------
.globl h265_idct_x64
h265_idct_x64:
    push    rbx
    push    rbp
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 2048

    mov     rsi, rcx                    # src
    mov     rdi, rdx                    # dst
    mov     r14, rsp                    # tmp[32][32] int16

    mov     eax, 1
    mov     ecx, r8d
    shl     eax, cl
    mov     r8d, eax                    # n
    mov     eax, 32
    shr     eax, cl
    mov     r10d, eax                   # step = 32 / n

    # ---- pass 1 ----
    xor     r11d, r11d                  # out row
.Lidct_out:
    mov     eax, r11d
    shl     eax, 6
    movsxd  rax, eax
    lea     rbp, [r14 + rax]            # tmp row out

    xor     ebx, ebx                    # i, four columns at a time
.Lidct_col:
    pxor    xmm0, xmm0
    xor     r12d, r12d                  # k
.Lidct_k1:
    mov     eax, r12d
    imul    eax, r10d
    shl     eax, 5
    movsxd  rax, eax
    lea     r13, [r9 + rax]
    movsx   eax, byte ptr [r13 + r11]   # M[k][out]
    movd    xmm1, eax
    pshufd  xmm1, xmm1, 0

    mov     eax, r12d
    imul    eax, r8d
    movsxd  rax, eax
    lea     r15, [rsi + rax*2]
    movq    xmm2, [r15 + rbx*2]         # src[k*n + i .. i+3]
    pmovsxwd xmm2, xmm2

    pmulld  xmm1, xmm2
    paddd   xmm0, xmm1
    inc     r12d
    cmp     r12d, r8d
    jb      .Lidct_k1

    paddd   xmm0, [rip + .Lidct_add1]
    psrad   xmm0, 7
    packssdw xmm0, xmm0
    movq    [rbp + rbx*2], xmm0         # tmp[out][i .. i+3]
    add     ebx, 4
    cmp     ebx, r8d
    jb      .Lidct_col

    inc     r11d
    cmp     r11d, r8d
    jb      .Lidct_out

    # ---- pass 2 ----
    xor     r11d, r11d                  # row i
.Lidct_row:
    mov     eax, r11d
    shl     eax, 6
    movsxd  rax, eax
    lea     r13, [r14 + rax]            # tmp row i

    xor     ebx, ebx                    # j, four columns at a time
.Lidct_x:
    pxor    xmm0, xmm0
    xor     r12d, r12d                  # k
.Lidct_k2:
    mov     eax, r12d
    imul    eax, r10d
    shl     eax, 5
    movsxd  rax, eax
    lea     r15, [r9 + rax]
    pmovsxbd xmm1, dword ptr [r15 + rbx]    # M[k][j .. j+3]

    movsx   eax, word ptr [r13 + r12*2]     # tmp[i][k]
    movd    xmm2, eax
    pshufd  xmm2, xmm2, 0

    pmulld  xmm1, xmm2
    paddd   xmm0, xmm1
    inc     r12d
    cmp     r12d, r8d
    jb      .Lidct_k2

    paddd   xmm0, [rip + .Lidct_add2]
    psrad   xmm0, 12
    packssdw xmm0, xmm0

    mov     eax, r11d
    imul    eax, r8d
    movsxd  rax, eax
    lea     r15, [rdi + rax*2]
    movq    [r15 + rbx*2], xmm0

    add     ebx, 4
    cmp     ebx, r8d
    jb      .Lidct_x

    inc     r11d
    cmp     r11d, r8d
    jb      .Lidct_row

    add     rsp, 2048
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbp
    pop     rbx
    ret

# -----------------------------------------------------------------------------
# void h265_fdct_x64(int16_t *src, int16_t *dst, int log2N, int stride,
#                    int16_t *mat)
#
# Forward transform of the Pascal reference: pass one shifts by log2N-1 and
# keeps the full int32 result, pass two shifts by log2N+6 and clamps to int16.
# The n x n corner of the matrix is transposed once into scratch memory so that
# pass one walks four outputs at a time over contiguous matrix words.
# -----------------------------------------------------------------------------
.globl h265_fdct_x64
h265_fdct_x64:
    push    rbx
    push    rbp
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r15
    sub     rsp, 6144                   # MT offset 0, tmp int32 offset 2048

    mov     rsi, rcx                    # src
    mov     rdi, rdx                    # dst
    mov     r14, qword ptr [rsp + 6144 + 56 + 40]   # matrix, 5th argument
    movsxd  r9, r9d                     # stride
    mov     r11d, r8d                   # log2N
    mov     eax, 1
    mov     ecx, r8d
    shl     eax, cl
    mov     r8d, eax                    # n

    mov     r15, rsp                    # MT
    lea     rbp, [rsp + 2048]           # tmp

    # ---- transpose the n x n top-left corner of the matrix ----
    xor     r12d, r12d                  # k
.Lfdct_mt_k:
    xor     r13d, r13d                  # x
.Lfdct_mt_x:
    mov     eax, r12d
    shl     eax, 6
    movsxd  rax, eax
    lea     rcx, [r14 + rax]
    movsx   eax, word ptr [rcx + r13*2]

    mov     ecx, r13d
    imul    ecx, r8d
    add     ecx, r12d
    movsxd  rcx, ecx
    mov     word ptr [r15 + rcx*2], ax

    inc     r13d
    cmp     r13d, r8d
    jb      .Lfdct_mt_x
    inc     r12d
    cmp     r12d, r8d
    jb      .Lfdct_mt_k

    # ---- pass 1: each source row against the transposed matrix ----
    mov     eax, r11d
    dec     eax
    mov     r10d, eax                   # s1 = log2N - 1

    xor     r12d, r12d                  # y
.Lfdct_row:
    mov     eax, r12d
    imul    eax, r9d
    movsxd  rax, eax
    lea     r13, [rsi + rax*2]          # src row y

    xor     ebx, ebx                    # k
.Lfdct_k1:
    pxor    xmm0, xmm0
    xor     edx, edx                    # x
.Lfdct_x1:
    movsx   eax, word ptr [r13 + rdx*2]
    movd    xmm2, eax
    pshufd  xmm2, xmm2, 0

    mov     eax, edx
    imul    eax, r8d
    add     eax, ebx
    movsxd  rax, eax
    movq    xmm1, [r15 + rax*2]
    pmovsxwd xmm1, xmm1
    pmulld  xmm1, xmm2
    paddd   xmm0, xmm1

    inc     edx
    cmp     edx, r8d
    jb      .Lfdct_x1

    movd    xmm3, r10d
    psrad   xmm0, xmm3

    mov     eax, r12d
    shl     eax, 5
    add     eax, ebx
    movsxd  rax, eax
    movdqu  [rbp + rax*4], xmm0

    add     ebx, 4
    cmp     ebx, r8d
    jb      .Lfdct_k1
    inc     r12d
    cmp     r12d, r8d
    jb      .Lfdct_row

    # ---- pass 2: tmp rows against the matrix rows ----
    lea     r10d, [r11d + 6]            # s2 = log2N + 6

    xor     r12d, r12d                  # y
.Lfdct_row2:
    xor     ebx, ebx                    # x
.Lfdct_x2:
    pxor    xmm0, xmm0
    xor     edx, edx                    # k
.Lfdct_k2:
    mov     eax, edx
    shl     eax, 5
    add     eax, ebx
    movsxd  rax, eax
    movdqu  xmm1, [rbp + rax*4]

    mov     eax, r12d
    shl     eax, 5
    add     eax, edx
    movsxd  rax, eax
    movsx   ecx, word ptr [r14 + rax*2]
    movd    xmm2, ecx
    pshufd  xmm2, xmm2, 0

    pmulld  xmm1, xmm2
    paddd   xmm0, xmm1
    inc     edx
    cmp     edx, r8d
    jb      .Lfdct_k2

    movd    xmm3, r10d
    psrad   xmm0, xmm3
    packssdw xmm0, xmm0

    mov     eax, r12d
    imul    eax, r8d
    add     eax, ebx
    movsxd  rax, eax
    movq    [rdi + rax*2], xmm0

    add     ebx, 4
    cmp     ebx, r8d
    jb      .Lfdct_x2
    inc     r12d
    cmp     r12d, r8d
    jb      .Lfdct_row2

    add     rsp, 6144
    pop     r15
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbp
    pop     rbx
    ret

# -----------------------------------------------------------------------------
# void h265_intra_planar_x64(int *top, int *left, uint8_t *dst, int stride,
#                            int size)
#
# Planar prediction with the Pascal expression evaluated eight pixels at a time:
#   ((size-1-x)*left[y] + (x+1)*top[size] +
#    (size-1-y)*top[x] + (y+1)*left[size] + size) >> (log2(size)+1)
# All four terms and the rounding constant stay inside int16 for size <= 32.
# -----------------------------------------------------------------------------
.globl h265_intra_planar_x64
h265_intra_planar_x64:
    mov     r10d, dword ptr [rsp + 40]  # size, read before the frame moves
    push    rbx
    push    rbp
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r15
    sub     rsp, 256

    mov     rsi, rcx                    # top
    mov     rdi, rdx                    # left
    mov     rbx, r8                     # dst
    movsxd  r11, r9d                    # stride
    mov     r12d, r10d                  # n

    # A[x] = size-1-x at [rsp+0], B[x] = x+1 at [rsp+128], both int16 lanes.
    xor     ecx, ecx
.Lplanar_prep:
    mov     eax, r12d
    dec     eax
    sub     eax, ecx
    mov     word ptr [rsp + rcx*2], ax
    lea     edx, [rcx + 1]
    mov     word ptr [rsp + 128 + rcx*2], dx
    inc     ecx
    cmp     ecx, r12d
    jb      .Lplanar_prep

    # shift = log2(size)+1, broadcast into all eight word lanes
    bsr     eax, r12d
    inc     eax
    mov     r13d, eax
    movd    xmm7, eax
    pshuflw xmm7, xmm7, 0
    punpcklqdq xmm7, xmm7

    xor     r15d, r15d                  # y
.Lplanar_row:
    mov     eax, dword ptr [rdi + r15*4]        # left[y]
    movd    xmm4, eax
    pshuflw xmm4, xmm4, 0
    punpcklqdq xmm4, xmm4

    mov     eax, dword ptr [rsi + r12*4]        # top[size]
    movd    xmm5, eax
    pshuflw xmm5, xmm5, 0
    punpcklqdq xmm5, xmm5

    mov     eax, dword ptr [rdi + r12*4]        # left[size]
    movd    xmm6, eax
    pshuflw xmm6, xmm6, 0
    punpcklqdq xmm6, xmm6

    xor     ecx, ecx                    # x
.Lplanar_col:
    movdqu  xmm1, [rsi + rcx*4]                 # top[x..x+3]
    movdqu  xmm2, [rsi + rcx*4 + 16]            # top[x+4..x+7]
    packssdw xmm1, xmm2

    movdqu  xmm0, [rsp + rcx*2]
    pmullw  xmm0, xmm4                          # (size-1-x)*left[y]

    movdqu  xmm2, [rsp + 128 + rcx*2]
    pmullw  xmm2, xmm5                          # (x+1)*top[size]
    paddw   xmm0, xmm2

    mov     eax, r12d
    dec     eax
    sub     eax, r15d
    movd    xmm3, eax
    pshuflw xmm3, xmm3, 0
    punpcklqdq xmm3, xmm3
    pmullw  xmm1, xmm3                          # (size-1-y)*top[x]
    paddw   xmm0, xmm1

    lea     eax, [r15 + 1]
    movd    xmm3, eax
    pshuflw xmm3, xmm3, 0
    punpcklqdq xmm3, xmm3
    pmullw  xmm3, xmm6                          # (y+1)*left[size]
    paddw   xmm0, xmm3

    movd    xmm3, r12d
    pshuflw xmm3, xmm3, 0
    punpcklqdq xmm3, xmm3
    paddw   xmm0, xmm3                          # + size

    cmp     r12d, 4
    je      .Lplanar_sh3
    cmp     r12d, 8
    je      .Lplanar_sh4
    cmp     r12d, 16
    je      .Lplanar_sh5
    psraw   xmm0, 6
    jmp     .Lplanar_pack
.Lplanar_sh5:
    psraw   xmm0, 5
    jmp     .Lplanar_pack
.Lplanar_sh4:
    psraw   xmm0, 4
    jmp     .Lplanar_pack
.Lplanar_sh3:
    psraw   xmm0, 3
.Lplanar_pack:
    packuswb xmm0, xmm0
    cmp     r12d, 4
    je      .Lplanar_store4
    movq    [rbx + rcx], xmm0
    jmp     .Lplanar_next
.Lplanar_store4:
    movd    [rbx + rcx], xmm0
.Lplanar_next:
    add     ecx, 8
    cmp     ecx, r12d
    jb      .Lplanar_col

    add     rbx, r11
    inc     r15d
    cmp     r15d, r12d
    jb      .Lplanar_row

    add     rsp, 256
    pop     r15
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbp
    pop     rbx
    ret

.section .rodata
.align 16
.Lidct_add1:
    .long 64, 64, 64, 64
.Lidct_add2:
    .long 2048, 2048, 2048, 2048
