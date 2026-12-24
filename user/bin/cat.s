# cat [FILE...] - copy files, or standard input, to standard output.
.include "user.inc"
BSS buf, 16384
FN main
    push %rbx
    push %r12
    push %r13
    lea 8(%rsi), %rbx
    xor %r13d, %r13d
    xor %r12d, %r12d
    cmpq $0, (%rbx)
    je 2f
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js 7f
    mov %eax, %r12d
2:  mov %r12d, %edi
    lea buf(%rip), %rsi
    mov $16384, %edx
    SYS READ
    test %rax, %rax
    js 7f
    jz 3f
    mov %rax, %rdx
    lea buf(%rip), %rsi
    call out
    jmp 2b
3:  test %r12d, %r12d
    jz 9f
    mov %r12d, %edi
    SYS CLOSE
4:  add $8, %rbx
    jmp 1b
7:  mov (%rbx), %rdi
    test %rdi, %rdi
    jnz 8f
    STR %rdi, "stdin"
8:  mov %rax, %rsi
    call perr
    mov %eax, %r13d
    cmpq $0, (%rbx)
    jne 4b
9:  mov %r13d, %eax
    pop %r13
    pop %r12
    pop %rbx
    ret
