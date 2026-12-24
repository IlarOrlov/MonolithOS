# chmod MODE PATH... - octal; owner and other digits count, group is ignored
.include "user.inc"
FN main
    push %rbx
    push %r12
    push %r13
    cmp $3, %rdi
    jb 9f
    lea 16(%rsi), %rbx
    mov 8(%rsi), %rdi
    xor %r12d, %r12d
    xor %r13d, %r13d
1:  movzbl (%rdi), %eax
    test %al, %al
    jz 2f
    sub $'0', %eax
    cmp $7, %eax
    ja 9f
    lea (%rax,%r12,8), %r12d
    inc %rdi
    cmp $0777, %r12d
    ja 9f
    jmp 1b
2:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 3f
    mov %r12d, %esi
    SYS CHMOD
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
9:  DIE "usage: chmod OCTAL-MODE PATH...\n"
