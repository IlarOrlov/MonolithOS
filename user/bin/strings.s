# strings [-n MIN] [FILE] - printable runs of at least MIN (4) characters
.include "user.inc"
FN main
    ENTER
    lea 8(%rsi), %rbx
    mov $4, %r12d
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 1f
    STR %rsi, "-n"
    call streq
    jne 1f
    mov 8(%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    call parse_num
    jc 9f
    mov %rax, %r12
    add $16, %rbx
1:  mov (%rbx), %rdi
    call slurp
    test %rax, %rax
    js 8f
    mov %rax, %r13
    lea (%rax,%rdx), %r14
2:  mov %r13, %rsi                      # start of a run
3:  cmp %r14, %r13
    jae 4f
    mov (%r13), %al
    sub $32, %al
    cmp $94, %al
    ja 4f
    inc %r13
    jmp 3b
4:  mov %r13, %rdx
    sub %rsi, %rdx
    cmp %r12, %rdx
    jb 5f
    call out
    mov $10, %edi
    call putc
5:  inc %r13
    cmp %r14, %r13
    jb 2b
    xor %eax, %eax
    LEAVE
    ret
8:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    LEAVE
    ret
9:  DIE "usage: strings [-n MIN] [FILE]\n"
