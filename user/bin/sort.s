# sort [-r] [-n] [-u] [FILE] - order lines; -n by leading number
.include "user.inc"
BSS f_rev, 8
BSS f_num, 8
BSS f_uniq, 8
FN main
    ENTER
    lea 8(%rsi), %rbx
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 3f
    cmpb $'-', (%rdi)
    jne 3f
2:  inc %rdi
    mov (%rdi), %al
    test %al, %al
    jz 23f
    cmp $'r', %al
    jne 21f
    movb $1, f_rev(%rip)
    jmp 2b
21: cmp $'n', %al
    jne 22f
    movb $1, f_num(%rip)
    jmp 2b
22: cmp $'u', %al
    jne 9f
    movb $1, f_uniq(%rip)
    jmp 2b
23: add $8, %rbx
    jmp 1b
3:  mov (%rbx), %rdi
    call slurp
    test %rax, %rax
    js 8f
    mov %rax, %r12                      # text
    lea (%rax,%rdx), %r13
    xor %ecx, %ecx                      # count lines, then build pointers
    mov %r12, %rsi
4:  cmp %r13, %rsi
    jae 5f
    cmpb $10, (%rsi)
    lea 1(%rsi), %rsi
    jne 4b
    inc %rcx
    jmp 4b
5:  lea 16(,%rcx,8), %rdi
    SYS ALLOC
    test %rax, %rax
    js 8f
    mov %rax, %rbp                      # pointers
    xor %r14d, %r14d                    # lines
6:  cmp %r13, %r12
    jae 7f
    mov %r12, (%rbp,%r14,8)
    inc %r14
61: cmp %r13, %r12
    jae 7f
    cmpb $10, (%r12)
    lea 1(%r12), %r12
    jne 61b
    movb $0, -1(%r12)
    jmp 6b
7:  call heapsort
    xor %ebx, %ebx
71: cmp %r14, %rbx
    jae 74f
    cmpb $0, f_uniq(%rip)
    je 73f
    test %rbx, %rbx
    jz 73f
    mov (%rbp,%rbx,8), %rdi
    mov -8(%rbp,%rbx,8), %rsi
    call strcmp
    test %rax, %rax
    jz 72f
73: mov (%rbp,%rbx,8), %rdi
    call print
    mov $10, %edi
    call putc
72: inc %rbx
    jmp 71b
74: xor %eax, %eax
    LEAVE
    ret
8:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    LEAVE
    ret
9:  DIE "usage: sort [-r] [-n] [-u] [FILE]\n"

# order(rdi, rsi lines) -> signed rax
order:
    cmpb $0, f_num(%rip)
    jne 1f
    call strcmp
    jmp 3f
1:  push %rsi
    push %rdi
    call number
    mov %rax, %r9
    mov 8(%rsp), %rdi
    call number
    mov %rax, %rcx
    pop %rdi
    pop %rsi
    xor %eax, %eax
    cmp %rcx, %r9
    je 2f
    mov $1, %eax
    jg 3f
    neg %rax
    jmp 3f
2:  call strcmp
3:  cmpb $0, f_rev(%rip)
    je 4f
    neg %rax
4:  ret
number:                                 # rdi text -> signed value, 0 if none
1:  cmpb $' ', (%rdi)
    jne 2f
    inc %rdi
    jmp 1b
2:  cmpb $'-', (%rdi)
    je 4f
    call scan_num
    jnc 3f
    xor %eax, %eax
3:  ret
4:  inc %rdi
    call scan_num
    jnc 5f
    xor %eax, %eax
5:  neg %rax
    ret

heapsort:                               # rbp array, r14 count
    push %rbx
    push %r12
    mov %r14, %r12
    shr $1, %r12
1:  test %r12, %r12                     # build
    jz 2f
    dec %r12
    mov %r12, %rdi
    mov %r14, %rsi
    call sift
    jmp 1b
2:  mov %r14, %rbx
3:  cmp $1, %rbx                        # extract
    jbe 4f
    dec %rbx
    mov (%rbp), %rax
    xchg %rax, (%rbp,%rbx,8)
    mov %rax, (%rbp)
    xor %edi, %edi
    mov %rbx, %rsi
    call sift
    jmp 3b
4:  pop %r12
    pop %rbx
    ret
sift:                                   # rdi root, rsi heap size
    push %rbx
    push %r12
    push %r13
    mov %rdi, %rbx
    mov %rsi, %r12
1:  lea 1(%rbx,%rbx), %r13
    cmp %r12, %r13
    jae 4f
    lea 1(%r13), %rax
    cmp %r12, %rax
    jae 2f
    mov (%rbp,%r13,8), %rdi
    mov 8(%rbp,%r13,8), %rsi
    call order
    test %rax, %rax
    jns 2f
    inc %r13
2:  mov (%rbp,%rbx,8), %rdi
    mov (%rbp,%r13,8), %rsi
    call order
    test %rax, %rax
    jns 4f
    mov (%rbp,%rbx,8), %rax
    xchg %rax, (%rbp,%r13,8)
    mov %rax, (%rbp,%rbx,8)
    mov %r13, %rbx
    jmp 1b
4:  pop %r13
    pop %r12
    pop %rbx
    ret
