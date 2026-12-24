# chown USER PATH... (root)
.include "user.inc"
FN main
    push %rbx
    push %r12
    push %r13
    cmp $3, %rdi
    jb 9f
    lea 16(%rsi), %rbx
    mov 8(%rsi), %rdi
    mov %rdi, %r12
    call user_by_name
    cmp $-1, %eax
    jne 1f
    mov %r12, %rdi
    call parse_num
    jnc 1f
    mov %r12, %rsi
    DIE "chown: unknown user %s\n"
1:  mov %eax, %r12d
    xor %r13d, %r13d
2:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 3f
    mov %r12d, %esi
    SYS CHOWN
    test %rax, %rax
    jns 21f
    mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %r13d
21: add $8, %rbx
    jmp 2b
3:  mov %r13d, %eax
    pop %r13
    pop %r12
    pop %rbx
    ret
9:  DIE "usage: chown USER PATH...\n"
