# tail [-n LINES | -c BYTES] [FILE] - the end, 10 lines by default
.include "user.inc"
BSS f_bytes, 8
FN main
    push %rbx
    push %r12
    push %r13
    lea 8(%rsi), %rbx
    mov $10, %r12d
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 1f
    STR %rsi, "-n"
    call streq
    je 11f
    mov (%rbx), %rdi
    STR %rsi, "-c"
    call streq
    jne 1f
    movb $1, f_bytes(%rip)
11: mov 8(%rbx), %rdi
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
    test %rdx, %rdx
    jz 5f
    test %r12, %r12
    jz 5f
    lea (%rax,%rdx), %rcx               # walk back over the newlines
    mov %rcx, %rsi
    cmpb $0, f_bytes(%rip)
    je 12f
    cmp %rdx, %r12
    cmova %rdx, %r12
    sub %r12, %rsi
    jmp 4f
12:
    dec %rsi                            # a final newline ends the last line
2:  cmp %r13, %rsi
    jbe 4f
    cmpb $10, -1(%rsi)
    jne 3f
    dec %r12
    jz 4f
3:  dec %rsi
    jmp 2b
4:  mov %rcx, %rdx
    sub %rsi, %rdx
    call out
5:  xor %eax, %eax
    jmp 7f
8:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
7:  pop %r13
    pop %r12
    pop %rbx
    ret
9:  DIE "usage: tail [-n LINES | -c BYTES] [FILE]\n"
