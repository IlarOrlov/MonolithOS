# dns NAME... - look up IPv4 addresses
.include "user.inc"
FN main
    push %rbx
    push %r12
    lea 8(%rsi), %rbx
    xor %r12d, %r12d
    cmpq $0, (%rbx)
    je 9f
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 3f
    call resolve_host
    jc 2f
    mov (%rbx), %rsi
    mov %eax, %edx
    PRINTF "%s  %i\n"
    jmp 21f
2:  mov %rax, %rdx
    mov (%rbx), %rsi
    STR %rcx, "no such name"
    cmp $-ENOENT, %rdx
    je 22f
    mov %edx, %edi
    push %rsi
    call errstr
    pop %rsi
    mov %rax, %rcx
22: mov %rcx, %rdx
    STR %rdi, "%s: %s\n"
    call eprintf
    mov $1, %r12d
21: add $8, %rbx
    jmp 1b
3:  mov %r12d, %eax
    pop %r12
    pop %rbx
    ret
9:  DIE "usage: dns NAME...\n"
