# ChaCha20 block function (RFC 8439).  Used by the kernel CSPRNG and vault.
.include "macros.inc"

.macro QR a b c d
    mov 4*\a(%rsp), %eax
    mov 4*\b(%rsp), %ebx
    mov 4*\c(%rsp), %ecx
    mov 4*\d(%rsp), %edx
    add %ebx, %eax
    xor %eax, %edx
    rol $16, %edx
    add %edx, %ecx
    xor %ecx, %ebx
    rol $12, %ebx
    add %ebx, %eax
    xor %eax, %edx
    rol $8, %edx
    add %edx, %ecx
    xor %ecx, %ebx
    rol $7, %ebx
    mov %eax, 4*\a(%rsp)
    mov %ebx, 4*\b(%rsp)
    mov %ecx, 4*\c(%rsp)
    mov %edx, 4*\d(%rsp)
.endm

# chacha20_block(rdi state[16 u32], rsi out64) - does not advance the counter
FN chacha20_block
    push %rbx
    sub $64, %rsp
    xor %ecx, %ecx
1:  mov (%rdi,%rcx,8), %rax
    mov %rax, (%rsp,%rcx,8)
    inc %ecx
    cmp $8, %ecx
    jb 1b
    mov $10, %r8d
2:  QR 0 4 8 12
    QR 1 5 9 13
    QR 2 6 10 14
    QR 3 7 11 15
    QR 0 5 10 15
    QR 1 6 11 12
    QR 2 7 8 13
    QR 3 4 9 14
    dec %r8d
    jnz 2b
    xor %ecx, %ecx
3:  mov (%rsp,%rcx,4), %eax
    add (%rdi,%rcx,4), %eax
    mov %eax, (%rsi,%rcx,4)
    movl $0, (%rsp,%rcx,4)      # leave no keystream behind
    inc %ecx
    cmp $16, %ecx
    jb 3b
    add $64, %rsp
    pop %rbx
    ret

# chacha20_init(rdi state, rsi key32, rdx nonce12) - counter = 0
FN chacha20_init
    movl $0x61707865, 0(%rdi)
    movl $0x3320646e, 4(%rdi)
    movl $0x79622d32, 8(%rdi)
    movl $0x6b206574, 12(%rdi)
    lea 16(%rdi), %rdi
    mov $8, %ecx
    rep movsl
    movl $0, (%rdi)
    mov (%rdx), %rax
    mov %rax, 4(%rdi)
    mov 8(%rdx), %eax
    mov %eax, 12(%rdi)
    ret
