# x64 deblocking kernels for the pure-Pascal H.265/HEVC codec.
#
# These are scalar transliterations of Z.h265.Deblock.pas, not vector code:
# the two halves of an edge segment read and write overlapping samples, so the
# visiting order has to stay exactly the same as in the Pascal reference. What
# the assembler buys here is the removal of range checks and the Int64 helpers
# that the Pascal filter carries on every sample access.
#
# Win64 ABI, arguments in RCX, RDX, R8, R9, further arguments on the stack.

.intel_syntax noprefix
.text

# Build-time ABI switch. The kernels are written for Win64; defining
# H265_ABI_SYSV (as --defsym H265_ABI_SYSV=1) prepends a thin trampoline that
# maps the SysV x86-64 argument registers onto the Win64 ones, so the very same
# kernel body can be differentially tested against the Pascal reference on a
# Linux host without keeping a second copy of the filter code.

# Clamp EAX to 0..255 and store it at [RBP + offset].
.macro STOREB off
    mov     rdx, [rsp + \off]
    test    eax, eax
    jns     1f
    xor     eax, eax
    jmp     2f
1:  cmp     eax, 255
    jle     2f
    mov     eax, 255
2:  mov     byte ptr [rbp + rdx], al
.endm

# Same as STOREB, but the value arrives in R13D. The strong luma filter needs
# all eight source samples alive while it writes results back, so it cannot
# route the value through EAX the way the two-sample paths do.
.macro STOREB13 off
    mov     rdx, [rsp + \off]
    test    r13d, r13d
    jns     1f
    xor     r13d, r13d
    jmp     2f
1:  cmp     r13d, 255
    jle     2f
    mov     r13d, 255
2:  mov     byte ptr [rbp + rdx], r13b
.endm

# |reg| computed into reg, using tmp as scratch.
.macro ABSR reg, tmp
    mov     \tmp, \reg
    sar     \tmp, 31
    xor     \reg, \tmp
    sub     \reg, \tmp
.endm

# Clamp reg into [-mem, mem] where mem is the dword at [rsp+off].
.macro CLIPV reg, off, tmp
    mov     \tmp, dword ptr [rsp + \off]
    cmp     \reg, \tmp
    jle     1f
    mov     \reg, \tmp
    jmp     2f
1:  neg     \tmp
    cmp     \reg, \tmp
    jge     2f
    mov     \reg, \tmp
2:
.endm

# Load one sample at [RBX + off[k]] into reg.
.macro PIX0 reg, off
    mov     rdx, [rsp + \off]
    movzx   \reg, byte ptr [rbp + rdx]
.endm

# Same, but from the row three lines along the edge.
.macro PIX3 reg, off
    mov     rdx, [rsp + \off]
    add     rdx, [rsp + 144]
    movzx   \reg, byte ptr [rbp + rdx]
.endm

# -----------------------------------------------------------------------------
# void h265_deblock_chroma_x64(uint8_t *pix, int xStride, int yStride,
#                              int tc0, int tc1)
#
# delta0 = clip(+-tc, ((q0-p0)*4 + p1 - q1 + 4) >> 3)
# p0 += delta0, q0 -= delta0, for four lines in each of the two halves.
# -----------------------------------------------------------------------------
.globl h265_deblock_chroma_x64
h265_deblock_chroma_x64:
.ifdef H265_ABI_SYSV
    # SysV entry: rdi=pix, esi=xStride, edx=yStride, ecx=tc0, r8d=tc1.
    # The body reads its arguments the way a Win64 callee would: four integer
    # registers (so tc0 lands in r9d) and the fifth argument on the stack. The
    # call below pushes one more qword, which is why tc1 is parked eight bytes
    # lower than the body will look for it. R12 carries the return address,
    # which the body preserves as a callee-saved register.
    pop     r12
    sub     rsp, 64
    mov     dword ptr [rsp + 32], r8d
    mov     r9d, ecx
    mov     r10d, edx
    mov     rcx, rdi
    mov     edx, esi
    mov     r8d, r10d
    call    .Lchroma_body
    add     rsp, 64
    jmp     r12
.endif
.Lchroma_body:
    mov     r10d, r9d                       # tc0
    mov     r11d, dword ptr [rsp + 40]      # tc1
    push    rbx
    push    rbp
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 128

    mov     rsi, rcx                        # pix
    movsxd  r14, edx                        # xStride
    movsxd  r15, r8d                        # yStride
    mov     [rsp + 8], r10d
    mov     [rsp + 12], r11d

    mov     rax, r14
    imul    rax, rax, -2
    mov     [rsp + 32], rax                 # -2x
    mov     rax, r14
    neg     rax
    mov     [rsp + 40], rax                 # -1x
    mov     qword ptr [rsp + 48], 0         # 0
    mov     [rsp + 56], r14                 # +1x

    mov     dword ptr [rsp + 0], 0
.Lchroma_j:
    mov     eax, dword ptr [rsp + 8]
    cmp     dword ptr [rsp + 0], 0
    je      1f
    mov     eax, dword ptr [rsp + 12]
1:  mov     dword ptr [rsp + 4], eax
    test    eax, eax
    jle     .Lchroma_nextj

    movsxd  rax, dword ptr [rsp + 0]
    imul    rax, r15
    shl     rax, 2
    lea     rbx, [rsi + rax]
    mov     rbp, rbx

    mov     dword ptr [rsp + 24], 0
.Lchroma_d:
    movsxd  rax, dword ptr [rsp + 24]
    imul    rax, r15
    lea     rbp, [rbx + rax]

    PIX0    eax, 32                         # p1
    PIX0    r10d, 40                        # p0
    PIX0    r11d, 48                        # q0
    PIX0    r9d, 56                         # q1

    mov     edx, r11d
    sub     edx, r10d
    shl     edx, 2
    add     edx, eax
    sub     edx, r9d
    add     edx, 4
    sar     edx, 3
    CLIPV   edx, 4, ecx
    mov     r13d, edx                       # STOREB reuses RDX as an address

    lea     eax, [r10 + rdx]
    STOREB  40
    mov     eax, r11d
    sub     eax, r13d
    STOREB  48

    inc     dword ptr [rsp + 24]
    cmp     dword ptr [rsp + 24], 4
    jl      .Lchroma_d

.Lchroma_nextj:
    inc     dword ptr [rsp + 0]
    cmp     dword ptr [rsp + 0], 2
    jl      .Lchroma_j

    add     rsp, 128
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
# void h265_deblock_luma_x64(uint8_t *pix, int xStride, int yStride, int beta,
#                            int tc0, int tc1)
#
# Mirrors FilterLuma: same skip test (d0 + d3 >= beta), same strong filter
# condition, same normal filter with its two-tap second sample. Deltas are
# arithmetic shifts, which is exactly the Asr() helper of the Pascal unit.
# -----------------------------------------------------------------------------
.globl h265_deblock_luma_x64
h265_deblock_luma_x64:
.ifdef H265_ABI_SYSV
    # SysV entry: rdi=pix, esi=xStride, edx=yStride, ecx=beta, r8d=tc0, r9d=tc1.
    pop     r12
    sub     rsp, 64
    mov     dword ptr [rsp + 32], r8d
    mov     dword ptr [rsp + 40], r9d
    mov     r10d, ecx
    mov     r11d, edx
    mov     rcx, rdi
    mov     edx, esi
    mov     r8d, r11d
    mov     r9d, r10d
    call    .Lluma_body
    add     rsp, 64
    jmp     r12
.endif
.Lluma_body:
    mov     r10d, dword ptr [rsp + 40]      # tc0
    mov     r11d, dword ptr [rsp + 48]      # tc1
    push    rbx
    push    rbp
    push    rsi
    push    rdi
    push    r12
    push    r13
    push    r14
    push    r15
    sub     rsp, 192

    mov     rsi, rcx                        # pix
    movsxd  r14, edx                        # xStride
    movsxd  r15, r8d                        # yStride
    mov     edi, r9d                        # beta
    mov     dword ptr [rsp + 72], edi       # the strong filter reuses EDI
    mov     dword ptr [rsp + 8], r10d       # tc0
    mov     dword ptr [rsp + 12], r11d      # tc1

    mov     eax, edi
    sar     eax, 3
    mov     dword ptr [rsp + 16], eax       # beta3
    mov     eax, edi
    sar     eax, 2
    mov     dword ptr [rsp + 20], eax       # beta2

    mov     rax, r14
    imul    rax, rax, -4
    mov     [rsp + 80], rax
    mov     rax, r14
    imul    rax, rax, -3
    mov     [rsp + 88], rax
    mov     rax, r14
    imul    rax, rax, -2
    mov     [rsp + 96], rax
    mov     rax, r14
    neg     rax
    mov     [rsp + 104], rax
    mov     qword ptr [rsp + 112], 0
    mov     [rsp + 120], r14
    mov     rax, r14
    add     rax, r14
    mov     [rsp + 128], rax
    mov     rax, r14
    imul    rax, rax, 3
    mov     [rsp + 136], rax
    mov     rax, r15
    imul    rax, rax, 3
    mov     [rsp + 144], rax

    mov     dword ptr [rsp + 0], 0
.Lluma_j:
    movsxd  rax, dword ptr [rsp + 0]
    imul    rax, r15
    shl     rax, 2
    lea     rbx, [rsi + rax]
    mov     [rsp + 152], rbx
    mov     rbp, rbx                        # sample window follows the row pointer
    mov     edi, dword ptr [rsp + 72]       # beta again, the previous half may have used EDI

    mov     eax, dword ptr [rsp + 8]
    cmp     dword ptr [rsp + 0], 0
    je      1f
    mov     eax, dword ptr [rsp + 12]
1:  mov     dword ptr [rsp + 4], eax        # tc

    lea     eax, [rax + rax*4]
    inc     eax
    sar     eax, 1
    mov     dword ptr [rsp + 24], eax       # tc25
    mov     eax, dword ptr [rsp + 4]
    add     eax, eax
    mov     dword ptr [rsp + 28], eax       # tc2
    mov     eax, dword ptr [rsp + 4]
    sar     eax, 1
    mov     dword ptr [rsp + 32], eax       # tc/2

    # ---- dp0, dq0, dp3, dq3 ----
    PIX0    eax, 96
    add     eax, eax
    PIX0    r8d, 88
    PIX0    r9d, 104
    add     r8d, r9d
    sub     r8d, eax
    ABSR    r8d, edx
    mov     dword ptr [rsp + 44], r8d

    PIX0    eax, 120
    add     eax, eax
    PIX0    r8d, 128
    PIX0    r9d, 112
    add     r8d, r9d
    sub     r8d, eax
    ABSR    r8d, edx
    mov     dword ptr [rsp + 48], r8d

    PIX3    eax, 96
    add     eax, eax
    PIX3    r8d, 88
    PIX3    r9d, 104
    add     r8d, r9d
    sub     r8d, eax
    ABSR    r8d, edx
    mov     dword ptr [rsp + 52], r8d

    PIX3    eax, 120
    add     eax, eax
    PIX3    r8d, 128
    PIX3    r9d, 112
    add     r8d, r9d
    sub     r8d, eax
    ABSR    r8d, edx
    mov     dword ptr [rsp + 56], r8d

    mov     eax, dword ptr [rsp + 44]
    add     eax, dword ptr [rsp + 48]
    mov     dword ptr [rsp + 60], eax       # d0
    mov     eax, dword ptr [rsp + 52]
    add     eax, dword ptr [rsp + 56]
    mov     dword ptr [rsp + 64], eax       # d3
    add     eax, dword ptr [rsp + 60]
    cmp     eax, edi
    jge     .Lluma_nextj

    # ---- strong filter condition ----
    PIX0    r8d, 80
    PIX0    r9d, 104
    sub     r8d, r9d
    ABSR    r8d, edx
    PIX0    r9d, 136
    PIX0    r10d, 112
    sub     r9d, r10d
    ABSR    r9d, edx
    add     r8d, r9d
    cmp     r8d, dword ptr [rsp + 16]
    jge     .Lluma_normal

    PIX0    r8d, 104
    PIX0    r9d, 112
    sub     r8d, r9d
    ABSR    r8d, edx
    cmp     r8d, dword ptr [rsp + 24]
    jge     .Lluma_normal

    PIX3    r8d, 80
    PIX3    r9d, 104
    sub     r8d, r9d
    ABSR    r8d, edx
    PIX3    r9d, 136
    PIX3    r10d, 112
    sub     r9d, r10d
    ABSR    r9d, edx
    add     r8d, r9d
    cmp     r8d, dword ptr [rsp + 16]
    jge     .Lluma_normal

    PIX3    r8d, 104
    PIX3    r9d, 112
    sub     r8d, r9d
    ABSR    r8d, edx
    cmp     r8d, dword ptr [rsp + 24]
    jge     .Lluma_normal

    mov     eax, dword ptr [rsp + 60]
    add     eax, eax
    cmp     eax, dword ptr [rsp + 20]
    jge     .Lluma_normal
    mov     eax, dword ptr [rsp + 64]
    add     eax, eax
    cmp     eax, dword ptr [rsp + 20]
    jge     .Lluma_normal

    # ---- strong filter, four lines ----
    mov     dword ptr [rsp + 68], 0
.Lluma_sd:
    movsxd  rax, dword ptr [rsp + 68]
    imul    rax, r15
    add     rax, [rsp + 152]
    mov     rbp, rax

    PIX0    r8d, 80                         # p3
    PIX0    r9d, 88                         # p2
    PIX0    r10d, 96                        # p1
    PIX0    r11d, 104                       # p0
    PIX0    eax, 112                        # q0
    PIX0    ecx, 120                        # q1
    PIX0    edi, 128                        # q2

    # p0 + clip(tc2, (p2 + 2p1 + 2p0 + 2q0 + q1 + 4) >> 3 - p0)
    mov     edx, r9d
    mov     r12d, r10d
    add     r12d, r12d
    add     edx, r12d
    mov     r12d, r11d
    add     r12d, r12d
    add     edx, r12d
    mov     r12d, eax
    add     r12d, r12d
    add     edx, r12d
    add     edx, ecx
    add     edx, 4
    sar     edx, 3
    sub     edx, r11d
    CLIPV   edx, 28, r12d
    mov     r13d, r11d
    add     r13d, edx
    STOREB13 104

    # p1 + clip(tc2, (p2 + p1 + p0 + q0 + 2) >> 2 - p1)
    mov     edx, r9d
    add     edx, r10d
    add     edx, r11d
    add     edx, eax
    add     edx, 2
    sar     edx, 2
    sub     edx, r10d
    CLIPV   edx, 28, r12d
    mov     r13d, r10d
    add     r13d, edx
    STOREB13 96

    # p2 + clip(tc2, (2p3 + 3p2 + p1 + p0 + q0 + 4) >> 3 - p2)
    mov     edx, r8d
    add     edx, edx
    mov     r12d, r9d
    add     r12d, r9d
    add     r12d, r9d
    add     edx, r12d
    add     edx, r10d
    add     edx, r11d
    add     edx, eax
    add     edx, 4
    sar     edx, 3
    sub     edx, r9d
    CLIPV   edx, 28, r12d
    mov     r13d, r9d
    add     r13d, edx
    STOREB13 88

    # q0 + clip(tc2, (p1 + 2p0 + 2q0 + 2q1 + q2 + 4) >> 3 - q0)
    mov     edx, r10d
    mov     r12d, r11d
    add     r12d, r12d
    add     edx, r12d
    mov     r12d, eax
    add     r12d, eax                       # 2q0 (eax still q0)
    add     edx, r12d
    mov     r12d, ecx
    add     r12d, r12d
    add     edx, r12d
    add     edx, edi
    add     edx, 4
    sar     edx, 3
    sub     edx, eax
    CLIPV   edx, 28, r12d
    mov     r13d, eax
    add     r13d, edx
    STOREB13 112

    # q1 + clip(tc2, (p0 + q0 + q1 + q2 + 2) >> 2 - q1)
    mov     edx, r11d
    add     edx, eax
    add     edx, ecx
    add     edx, edi
    add     edx, 2
    sar     edx, 2
    sub     edx, ecx
    CLIPV   edx, 28, r12d
    mov     r13d, ecx
    add     r13d, edx
    STOREB13 120

    # q2 + clip(tc2, (2q3 + 3q2 + q1 + q0 + p0 + 4) >> 3 - q2)
    PIX0    r13d, 136                       # q3
    mov     edx, r13d
    add     edx, edx
    mov     r12d, edi
    add     r12d, edi
    add     r12d, edi
    add     edx, r12d
    add     edx, ecx                        # q1
    add     edx, eax                        # q0
    add     edx, r11d                       # p0
    add     edx, 4
    sar     edx, 3
    sub     edx, edi
    CLIPV   edx, 28, r13d
    mov     r13d, edi
    add     r13d, edx
    STOREB13 128

    inc     dword ptr [rsp + 68]
    cmp     dword ptr [rsp + 68], 4
    jl      .Lluma_sd
    jmp     .Lluma_nextj

    # ---- normal filter ----
.Lluma_normal:
    mov     dword ptr [rsp + 36], 1         # nd_p
    mov     dword ptr [rsp + 40], 1         # nd_q
    mov     eax, edi
    mov     ecx, edi
    sar     ecx, 1
    add     eax, ecx
    sar     eax, 3

    mov     r8d, dword ptr [rsp + 44]
    add     r8d, dword ptr [rsp + 52]
    cmp     r8d, eax
    jge     1f
    mov     dword ptr [rsp + 36], 2
1:  mov     r8d, dword ptr [rsp + 48]
    add     r8d, dword ptr [rsp + 56]
    cmp     r8d, eax
    jge     2f
    mov     dword ptr [rsp + 40], 2
2:
    mov     dword ptr [rsp + 68], 0
.Lluma_nd:
    movsxd  rax, dword ptr [rsp + 68]
    imul    rax, r15
    add     rax, [rsp + 152]
    mov     rbp, rax

    PIX0    r8d, 88                         # p2
    PIX0    r9d, 96                         # p1
    PIX0    r10d, 104                       # p0
    PIX0    r11d, 112                       # q0
    PIX0    ecx, 120                        # q1

    # delta0 = (9*(q0-p0) - 3*(q1-p1) + 8) >> 4
    mov     edx, r11d
    sub     edx, r10d
    imul    edx, edx, 9
    mov     eax, ecx
    sub     eax, r9d
    imul    eax, eax, 3
    sub     edx, eax
    add     edx, 8
    sar     edx, 4

    mov     eax, dword ptr [rsp + 4]
    imul    eax, eax, 10
    mov     r12d, edx                       # keep delta0 for the stores
    mov     r13d, edx
    ABSR    r13d, edx                       # EDX is free, R12D holds the value
    cmp     r13d, eax
    jge     .Lluma_nd_next

    mov     edx, r12d
    CLIPV   edx, 4, r13d
    mov     r12d, edx                       # clamped delta, survives the stores

    lea     eax, [r10 + rdx]
    STOREB  104
    mov     eax, r11d
    sub     eax, r12d
    STOREB  112

    cmp     dword ptr [rsp + 36], 1
    jle     3f
    # deltap1 = clip(tc/2, (((p2 + p0 + 1) >> 1) - p1 + delta0) >> 1)
    mov     eax, r8d
    add     eax, r10d
    inc     eax
    sar     eax, 1
    sub     eax, r9d
    add     eax, r12d
    sar     eax, 1
    CLIPV   eax, 32, r13d
    add     eax, r9d
    STOREB  96
3:
    cmp     dword ptr [rsp + 40], 1
    jle     4f
    # deltaq1 = clip(tc/2, (((q2 + q0 + 1) >> 1) - q1 - delta0) >> 1)
    PIX0    eax, 128                        # q2
    add     eax, r11d
    inc     eax
    sar     eax, 1
    sub     eax, ecx
    sub     eax, r12d
    sar     eax, 1
    CLIPV   eax, 32, r13d
    add     eax, ecx
    STOREB  120
4:
.Lluma_nd_next:
    inc     dword ptr [rsp + 68]
    cmp     dword ptr [rsp + 68], 4
    jl      .Lluma_nd

.Lluma_nextj:
    inc     dword ptr [rsp + 0]
    cmp     dword ptr [rsp + 0], 2
    jl      .Lluma_j

    add     rsp, 192
    pop     r15
    pop     r14
    pop     r13
    pop     r12
    pop     rdi
    pop     rsi
    pop     rbp
    pop     rbx
    ret
