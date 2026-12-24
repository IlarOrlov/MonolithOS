# head [-n LINES | -c BYTES] [FILE] - the beginning, 10 lines by default
.include "user.inc"
BSS line, 4096
BSS f_bytes, 8
FN main
    push %rbx
    push %r12
    lea 8(%rsi), %rbx
    mov $10, %r12d
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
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
    test %rdi, %rdi
    jz 2f
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js 8f
    mov %eax, %edi
    jmp 3f
2:  xor %edi, %edi
3:  cmpb $0, f_bytes(%rip)
    jne 6f
    call rd_open
4:  test %r12, %r12
    jz 5f
    dec %r12
    lea line(%rip), %rdi
    mov $4095, %esi
    call getline
    test %rax, %rax
    js 5f
    lea line(%rip), %rsi
    movb $10, (%rsi,%rax)
    lea 1(%rax), %rdx
    call out
    jmp 4b
5:  xor %eax, %eax
    jmp 7f
6:  mov %edi, %ebx                      # bytes
61: test %r12, %r12
    jz 5b
    mov %ebx, %edi
    lea line(%rip), %rsi
    mov $4096, %edx
    cmp %r12, %rdx
    cmova %r12, %rdx
    SYS READ
    test %rax, %rax
    jle 5b
    sub %rax, %r12
    lea line(%rip), %rsi
    mov %rax, %rdx
    call out
    jmp 61b
8:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
7:  pop %r12
    pop %rbx
    ret
9:  DIE "usage: head [-n LINES | -c BYTES] [FILE]\n"
