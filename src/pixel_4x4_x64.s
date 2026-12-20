# x64 4x4 luma copy helpers for the H.264 encoder/decoder.
# GNU as, Intel syntax. Build:
#   as --64 -o pixel_4x4_x64.obj pixel_4x4_x64.s
#
# Win64 ABI: RCX = dest/src, RDX = src/dest, R8 = image stride.
# The packed 4x4 block always has a row stride of 16; only the image side
# uses the supplied stride.

.intel_syntax noprefix
.text

.globl pixel_load_4x4_x64
pixel_load_4x4_x64:
    mov     eax, DWORD PTR [rdx]
    mov     DWORD PTR [rcx], eax
    mov     eax, DWORD PTR [rdx + r8]
    mov     DWORD PTR [rcx + 16], eax
    lea     r9, [rdx + r8 * 2]
    mov     eax, DWORD PTR [r9]
    mov     DWORD PTR [rcx + 32], eax
    mov     eax, DWORD PTR [r9 + r8]
    mov     DWORD PTR [rcx + 48], eax
    ret

.globl pixel_save_4x4_x64
pixel_save_4x4_x64:
    mov     eax, DWORD PTR [rcx]
    mov     DWORD PTR [rdx], eax
    mov     eax, DWORD PTR [rcx + 16]
    mov     DWORD PTR [rdx + r8], eax
    mov     eax, DWORD PTR [rcx + 32]
    lea     r9, [rdx + r8 * 2]
    mov     DWORD PTR [r9], eax
    mov     eax, DWORD PTR [rcx + 48]
    mov     DWORD PTR [r9 + r8], eax
    ret
