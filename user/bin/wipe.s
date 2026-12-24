# wipe FILE... - overwrite files with random data, then delete them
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
    call wipe_file
    test %rax, %rax
    jns 2f
    mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %r12d
2:  add $8, %rbx
    jmp 1b
3:  mov %r12d, %eax
    pop %r12
    pop %rbx
    ret
9:  DIE "usage: wipe FILE...\n"
