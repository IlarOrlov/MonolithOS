# hexdump [-s OFFSET] [-n LENGTH] [FILE]
.include "user.inc"
BSS row, 128
FN main
    ENTER
    lea 8(%rsi), %rbx
    xor %r12d, %r12d                    # offset
    mov $-1, %r13                       # length
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 3f
    cmpb $'-', (%rdi)
    jne 3f
    movzbl 1(%rdi), %ebp
    mov 8(%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    call parse_num
    jc 9f
    add $16, %rbx
    cmp $'s', %ebp
    jne 2f
    mov %rax, %r12
    jmp 1b
2:  cmp $'n', %ebp
    jne 9f
    mov %rax, %r13
    jmp 1b
3:  mov (%rbx), %rdi
    call slurp
    test %rax, %rax
    js 8f
    cmp %rdx, %r12
    cmova %rdx, %r12
    lea (%rax,%r12), %r14               # cursor
    sub %r12, %rdx
    cmp %rdx, %r13
    cmova %rdx, %r13                    # bytes left
4:  test %r13, %r13
    jz 7f
    mov $16, %ebp
    cmp %rbp, %r13
    cmovb %r13, %rbp                    # bytes in this row
    lea row(%rip), %rdi
    mov $128, %esi
    STR %rdx, "%08x  "
    mov %r12, %rcx
    call sprintf
    lea row(%rip), %rdi
    add %rax, %rdi
    xor %r15d, %r15d
5:  movw $0x2020, (%rdi)
    cmp %rbp, %r15
    jae 51f
    lea (%r14,%r15), %rsi
    mov $1, %edx
    call hex_encode                     # leaves rdi after the digits
    jmp 52f
51: add $2, %rdi
52: movb $' ', (%rdi)
    inc %rdi
    inc %r15d
    cmp $8, %r15d
    jne 53f
    movb $' ', (%rdi)
    inc %rdi
53: cmp $16, %r15d
    jb 5b
    movw $0x7c20, (%rdi)                # " |"
    add $2, %rdi
    xor %ecx, %ecx
6:  mov (%r14,%rcx), %al
    lea -32(%rax), %edx
    cmp $94, %dl
    jbe 61f
    mov $'.', %al
61: mov %al, (%rdi)
    inc %rdi
    inc %ecx
    cmp %ebp, %ecx
    jb 6b
    movw $0x0a7c, (%rdi)                # "|\n"
    add $2, %rdi
    lea row(%rip), %rsi
    mov %rdi, %rdx
    sub %rsi, %rdx
    call out
    add %rbp, %r12
    add %rbp, %r14
    sub %rbp, %r13
    jmp 4b
7:  xor %eax, %eax
    LEAVE
    ret
8:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    LEAVE
    ret
9:  DIE "usage: hexdump [-s OFFSET] [-n LENGTH] [FILE]\n"
