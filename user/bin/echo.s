# echo [-n] WORDS...
.include "user.inc"
FN main
    push %rbx
    push %r12
    lea 8(%rsi), %rbx
    xor %r12d, %r12d
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
    STR %rsi, "-n"
    call streq
    jne 1f
    inc %r12d
    add $8, %rbx
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
    call print
    add $8, %rbx
    cmpq $0, (%rbx)
    je 2f
    mov $' ', %edi
    call putc
    jmp 1b
2:  test %r12d, %r12d
    jnz 3f
    mov $10, %edi
    call putc
3:  xor %eax, %eax
    pop %r12
    pop %rbx
    ret
