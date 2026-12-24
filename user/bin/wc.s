# wc [-lwc] [FILE...] - lines, words and bytes, with a total for several files
.include "user.inc"
.set BUFSZ, 32768
BSS buf, BUFSZ
BSS counts, 24                          # this file: lines, words, bytes
BSS totals, 24
BSS want, 8                             # a bit for each column
BSS failed, 8

FN main
    push %rbx
    push %r12
    push %r13
    lea 8(%rsi), %rbx
    xor %r12d, %r12d
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 4f
    cmpb $'-', (%rdi)
    jne 4f
    cmpb $0, 1(%rdi)
    je 4f
    add $8, %rbx
2:  inc %rdi
    mov (%rdi), %al
    test %al, %al
    jz 1b
    mov $1, %ecx
    cmp $'l', %al
    je 3f
    mov $2, %ecx
    cmp $'w', %al
    je 3f
    mov $4, %ecx
    cmp $'c', %al
    je 3f
    DIE "usage: wc [-lwc] [FILE...]\n"
3:  or %ecx, %r12d
    jmp 2b
4:  test %r12d, %r12d
    jnz 5f
    mov $7, %r12d
5:  mov %r12d, want(%rip)
    xor %r13d, %r13d                    # files counted
    cmpq $0, (%rbx)
    jne 6f
    xor %edi, %edi
    call count
    jmp 9f
6:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 8f
    call count
    inc %r13d
    add $8, %rbx
    jmp 6b
8:  cmp $2, %r13d
    jb 9f
    STR %rdi, "total"
    lea totals(%rip), %rsi
    call report
9:  mov failed(%rip), %eax
    pop %r13
    pop %r12
    pop %rbx
    ret

count:                                  # rdi path or 0 for standard input
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    mov %rdi, %rbp
    xor %ebx, %ebx
    test %rdi, %rdi
    jz 1f
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js 8f
    mov %eax, %ebx
1:  xor %r12d, %r12d                    # lines
    xor %r13d, %r13d                    # words
    xor %r14d, %r14d                    # was the last byte part of a word?
    movq $0, counts+16(%rip)
2:  mov %ebx, %edi
    lea buf(%rip), %rsi
    mov $BUFSZ, %edx
    SYS READ
    test %rax, %rax
    js 7f
    jz 5f
    add %rax, counts+16(%rip)
    lea buf(%rip), %rsi
    lea (%rsi,%rax), %rdi
3:  movzbl (%rsi), %eax
    xor %ecx, %ecx
    cmp $10, %al
    sete %cl
    add %rcx, %r12
    xor %ecx, %ecx
    cmp $32, %al
    seta %cl
    mov %ecx, %edx
    xor $1, %r14d
    and %r14d, %edx                     # a word starts here
    add %rdx, %r13
    mov %ecx, %r14d
    inc %rsi
    cmp %rdi, %rsi
    jb 3b
    jmp 2b
5:  mov %r12, counts(%rip)
    mov %r13, counts+8(%rip)
    add %r12, totals(%rip)
    add %r13, totals+8(%rip)
    mov counts+16(%rip), %rax
    add %rax, totals+16(%rip)
    test %ebx, %ebx
    jz 6f
    mov %ebx, %edi
    SYS CLOSE
6:  mov %rbp, %rdi
    lea counts(%rip), %rsi
    call report
    jmp 9f
7:  mov %rax, %r12
    mov %ebx, %edi
    SYS CLOSE
    mov %r12, %rax
8:  mov %rbp, %rdi
    test %rdi, %rdi
    jnz 81f
    STR %rdi, "wc"
81: mov %rax, %rsi
    call perr
    movl $1, failed(%rip)
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

report:                                 # rdi name or 0, rsi counts
    push %rbx
    push %rbp
    push %r12
    mov %rdi, %rbp
    mov %rsi, %rbx
    xor %r12d, %r12d
1:  mov want(%rip), %eax
    bt %r12d, %eax
    jnc 3f
    mov (%rbx,%r12,8), %rsi
    lea -1(%rax), %ecx                  # a single column needs no padding
    test %eax, %ecx
    jz 2f
    PRINTF "%8u"
    jmp 3f
2:  PRINTF "%u"
3:  inc %r12d
    cmp $3, %r12d
    jb 1b
    test %rbp, %rbp
    jz 4f
    mov %rbp, %rsi
    PRINTF " %s"
4:  mov $10, %edi
    call putc
    pop %r12
    pop %rbp
    pop %rbx
    ret
