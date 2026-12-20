# AVX2 transform kernels for the pure-Pascal H.265/HEVC codec.
#
# Win64 ABI: RCX, RDX, R8, R9 carry the first four arguments, the fifth one
# arrives at [rsp+40]. YMM0-YMM5 are scratch, YMM6-YMM15 keep their lower
# halves untouched, VZEROUPPER runs before every return.
#
# Both kernels are bit exact with the Pascal reference in Z.h265.Transform.pas:
#   * every accumulator is int32; the worst-case bounds computed from the
#     shipped matrices fit (FDCT pass 2 <= 1.97e9 for n=16, IDCT <= 4.7e7),
#   * shifts are arithmetic (PSRAD == Sar64 for negative values),
#   * saturation is PACKSSDW (== Clip3 to int16).
#
# The coefficient tables are built once by Z.h265.Simd.H265_SIMD_Init:
#   TH265XformTables = record            offset
#     FdctP1: array[0..15, 0..15] Int32;    0    pair packed words [T[k][2p], T[k][2p+1]]
#     FdctP2: array[0..15, 0..15] Int32; 1024    T[y][k]
#     IdctP1: array[0..15, 0..15] Int32; 2048    g_idct32[k*step][out]
#     IdctM8: array[0..31, 0..31] Int8;  3072    copy of g_idct32 (row stride 32 bytes)
#   end;

.intel_syntax noprefix
.text

# -----------------------------------------------------------------------------
# void h265_idct_avx2(int16_t *src, int16_t *dst, int log2N, void *tbl)
#   log2N = 3 (8x8) or 4 (16x16); other sizes stay on h265_idct_x64.
# -----------------------------------------------------------------------------
.globl h265_idct_avx2
h265_idct_avx2:
    push    rbx
    push    rbp
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 1032                   # tmp[16][16] int32, 16-aligned

    mov     rsi, rcx                    # src
    mov     rdi, rdx                    # dst
    mov     rbp, r9                     # tables
    mov     r14d, 1
    mov     ecx, r8d
    shl     r14d, cl                    # n
    lea     r15, [rsp]                  # tmp, row stride 64 bytes
    lea     rdx, [r14*2]                # src row stride in bytes

    # ---- pass 1: tmp[out][i8..i8+7] = clip16((sum_k A[out][k]*src[k*n+i] + 64) >> 7)
    xor     r8d, r8d                    # out
.Lid1_out:
    mov     rax, r8
    shl     rax, 6
    lea     r9, [rbp + rax + 2048]      # A row (IdctP1 + out*64)
    xor     r10d, r10d                  # i8 = 0, step 8
.Lid1_i8:
    vpxor   ymm0, ymm0, ymm0
    lea     rcx, [rsi + r10*2]          # src column i8, row k=0
    mov     rbx, r9                     # A[out][k]
    mov     r11d, r14d                  # k count
.Lid1_k:
    vpbroadcastd ymm1, dword ptr [rbx]
    vpmovsxwd ymm2, xmmword ptr [rcx]
    add     rcx, rdx
    add     rbx, 4
    vpmulld ymm2, ymm2, ymm1
    vpaddd  ymm0, ymm0, ymm2
    dec     r11d
    jnz     .Lid1_k
    vpaddd  ymm0, ymm0, ymmword ptr [rip + .Lc64]
    vpsrad  ymm0, ymm0, 7
    vpmaxsd ymm0, ymm0, ymmword ptr [rip + .Lmin16]
    vpminsd ymm0, ymm0, ymmword ptr [rip + .Lmax16]
    lea     rcx, [r15 + rax]
    vmovdqu ymmword ptr [rcx + r10*4], ymm0
    add     r10d, 8
    cmp     r10d, r14d
    jb      .Lid1_i8
    inc     r8d
    cmp     r8d, r14d
    jb      .Lid1_out

    # ---- pass 2: dst[r][g*8..g*8+7] = clip16((sum_k M[k*step][g*8+o]*tmp[r][k] + 2048) >> 12)
    mov     eax, 1024
    xor     edx, edx
    div     r14d                        # 1024/n = bytes between matrix rows k and k+1
    mov     r12d, eax
    xor     r8d, r8d                    # r
.Lid2_row:
    mov     rax, r8
    shl     rax, 6
    lea     r13, [r15 + rax]            # tmp row r
    mov     rax, r8
    imul    rax, r14
    lea     rbx, [rdi + rax*2]          # dst row r
    xor     r10d, r10d                  # g = 0, step 8
.Lid2_g:
    vpxor   ymm0, ymm0, ymm0
    lea     r9, [rbp + 3072 + r10]      # IdctM8 row 0, column g
    xor     r11d, r11d                  # k
.Lid2_k:
    vpbroadcastd ymm1, dword ptr [r13 + r11*4]
    vpmovsxbd ymm2, qword ptr [r9]
    add     r9, r12
    vpmulld ymm2, ymm2, ymm1
    vpaddd  ymm0, ymm0, ymm2
    inc     r11d
    cmp     r11d, r14d
    jb      .Lid2_k
    vpaddd  ymm0, ymm0, ymmword ptr [rip + .Lc2048]
    vpsrad  ymm0, ymm0, 12
    vextracti128 xmm2, ymm0, 1
    vpackssdw xmm0, xmm0, xmm2
    lea     rcx, [r10*2]
    vmovdqu xmmword ptr [rbx + rcx], xmm0
    add     r10d, 8
    cmp     r10d, r14d
    jb      .Lid2_g
    inc     r8d
    cmp     r8d, r14d
    jb      .Lid2_row

    vzeroupper
    add     rsp, 1032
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
# void h265_fdct_avx2(int16_t *src, int16_t *dst, int log2N, int stride, void *tbl)
#   log2N = 3 (8x8) or 4 (16x16); other sizes stay on h265_fdct_x64.
# -----------------------------------------------------------------------------
.globl h265_fdct_avx2
h265_fdct_avx2:
    push    rbx
    push    rbp
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 1032                   # tmp[16][16] int32, row stride 64 bytes

    mov     rsi, rcx                    # src
    mov     rdi, rdx                    # dst
    mov     rbp, qword ptr [rsp + 1136] # tables, 5th argument
    movsxd  r12, r9d
    add     r12, r12                    # stride in bytes
    mov     r14d, 1
    mov     ecx, r8d
    shl     r14d, cl                    # n
    lea     r15, [rsp]                  # tmp
    mov     r11d, r8d
    dec     r11d                        # s1 = log2N - 1
    mov     r13d, r8d
    add     r13d, 6                     # s2 = log2N + 6
    xor     r8d, r8d                    # y

    # ---- pass 1: tmp[y][k] = (sum_x T[k][x]*src[y][x]) >> (log2N-1)
.Lfd1_row:
    mov     rax, r8
    imul    rax, r12
    lea     rbx, [rsi + rax]            # src row y
    vpxor   ymm0, ymm0, ymm0            # k 0..7
    vpxor   ymm4, ymm4, ymm4            # k 8..15 (ignored for n=8)
    xor     ecx, ecx                    # src pair offset 4*p
    mov     rdx, rbp                    # FdctP1 row p
    mov     r10d, r14d
    shr     r10d, 1                     # n/2 pairs
.Lfd1_p:
    vpbroadcastd ymm1, dword ptr [rbx + rcx]
    vpmaddwd ymm2, ymm1, ymmword ptr [rdx]
    vpaddd  ymm0, ymm0, ymm2
    vpmaddwd ymm2, ymm1, ymmword ptr [rdx + 32]
    vpaddd  ymm4, ymm4, ymm2
    add     rcx, 4
    add     rdx, 64
    dec     r10d
    jnz     .Lfd1_p
    movd    xmm5, r11d
    vpsrad  ymm0, ymm0, xmm5
    vpsrad  ymm4, ymm4, xmm5
    mov     rax, r8
    shl     rax, 6
    vmovdqu ymmword ptr [r15 + rax], ymm0
    cmp     r14d, 16
    jne     .Lfd1_nostore2
    vmovdqu ymmword ptr [r15 + rax + 32], ymm4
.Lfd1_nostore2:
    inc     r8d
    cmp     r8d, r14d
    jb      .Lfd1_row

    # ---- pass 2: dst[y][x] = clip16((sum_k tmp[k][x]*T[y][k]) >> (log2N+6))
    xor     r8d, r8d                    # y
.Lfd2_row:
    vpxor   ymm0, ymm0, ymm0            # x 0..7
    vpxor   ymm4, ymm4, ymm4            # x 8..15
    mov     rax, r8
    shl     rax, 6
    lea     rbx, [rbp + 1024 + rax]     # FdctP2 row y (T[y][k])
    xor     ecx, ecx                    # tmp row offset k*64
    mov     r10d, r14d
.Lfd2_k:
    vpbroadcastd ymm1, dword ptr [rbx]
    vpmulld ymm2, ymm1, ymmword ptr [r15 + rcx]
    vpaddd  ymm0, ymm0, ymm2
    vpmulld ymm2, ymm1, ymmword ptr [r15 + rcx + 32]
    vpaddd  ymm4, ymm4, ymm2
    add     rbx, 4
    add     rcx, 64
    dec     r10d
    jnz     .Lfd2_k
    movd    xmm5, r13d
    vpsrad  ymm0, ymm0, xmm5
    vpsrad  ymm4, ymm4, xmm5
    mov     rax, r8
    imul    rax, r14
    lea     rdx, [rdi + rax*2]          # dst row y
    vextracti128 xmm2, ymm0, 1
    vpackssdw xmm0, xmm0, xmm2
    vmovdqu xmmword ptr [rdx], xmm0
    cmp     r14d, 16
    jne     .Lfd2_nostore2
    vextracti128 xmm2, ymm4, 1
    vpackssdw xmm4, xmm4, xmm2
    vmovdqu xmmword ptr [rdx + 16], xmm4
.Lfd2_nostore2:
    inc     r8d
    cmp     r8d, r14d
    jb      .Lfd2_row

    vzeroupper
    add     rsp, 1032
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbp
    pop     rbx
    ret

.section .rodata
.align 32
.Lc64:
    .long 64, 64, 64, 64, 64, 64, 64, 64
.Lc2048:
    .long 2048, 2048, 2048, 2048, 2048, 2048, 2048, 2048
.Lmin16:
    .long -32768, -32768, -32768, -32768, -32768, -32768, -32768, -32768
.Lmax16:
    .long 32767, 32767, 32767, 32767, 32767, 32767, 32767, 32767