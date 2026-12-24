# ls [-l] [-a] [PATH...]
.include "user.inc"

.set MAXENT, 1024
BSS ents, 8                             # DE records
BSS order, MAXENT*8
BSS f_long, 8
BSS f_all, 8
BSS f_tty, 8
BSS one, DE_SIZEOF
BSS modes, 16
BSS when, 24

FN main
    ENTER
    lea 8(%rsi), %rbx
    mov $1, %edi
    call isatty
    mov %eax, f_tty(%rip)
1:  mov (%rbx), %rdi                    # options
    test %rdi, %rdi
    jz 3f
    cmpb $'-', (%rdi)
    jne 3f
2:  inc %rdi
    mov (%rdi), %al
    test %al, %al
    jz 21f
    cmp $'l', %al
    jne 22f
    movb $1, f_long(%rip)
    jmp 2b
22: cmp $'a', %al
    jne 8f
    movb $1, f_all(%rip)
    jmp 2b
21: add $8, %rbx
    jmp 1b
3:  mov $MAXENT*DE_SIZEOF, %edi
    SYS ALLOC
    test %rax, %rax
    js 9f
    mov %rax, ents(%rip)
    xor %r12d, %r12d                    # exit status
    mov (%rbx), %rdi
    test %rdi, %rdi
    jnz 4f
    STR %rdi, "."
    call list
    jmp 9f
4:  cmpq $0, 8(%rbx)                    # several arguments: print headings
    setne %r13b
5:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    call is_dir
    jne 6f
    test %r13b, %r13b
    jz 6f
    mov (%rbx), %rsi
    PRINTF "%s:\n"
6:  mov (%rbx), %rdi
    call list
    add $8, %rbx
    jmp 5b
8:  DIE "usage: ls [-l] [-a] [PATH...]\n"
9:  mov %r12d, %eax
    LEAVE
    ret

# list(rdi path): a directory's contents or a single file
list:
    push %rbx
    push %rbp
    push %r13
    push %r14
    push %r15
    mov %rdi, %rbp
    lea one(%rip), %rsi
    SYS STAT
    test %rax, %rax
    js 8f
    xor %r13d, %r13d                    # entries
    mov ents(%rip), %r14
    cmpw $T_DIR, one+DE_TYPE(%rip)
    je 1f
    lea one(%rip), %rsi
    mov %r14, %rdi
    mov $DE_SIZEOF, %ecx
    rep movsb
    lea DE_NAME(%r14), %rdi             # show the name as it was given
    mov %rbp, %rsi
    mov $60, %edx
    call strlcpy
    mov %r14, order(%rip)
    inc %r13d
    jmp 4f
1:  xor %r15d, %r15d
2:  mov %rbp, %rdi
    mov %r15, %rsi
    mov %r14, %rdx
    SYS READDIR
    test %rax, %rax
    js 8f
    jz 3f
    mov %rax, %r15
    cmpb $'.', DE_NAME(%r14)
    jne 21f
    cmpb $0, f_all(%rip)
    je 2b
21: lea order(%rip), %rdx
    mov %r14, (%rdx,%r13,8)
    add $DE_SIZEOF, %r14
    inc %r13d
    cmp $MAXENT, %r13d
    jb 2b
3:  call sort
4:  call show
    jmp 9f
8:  mov %rbp, %rdi
    mov %rax, %rsi
    call perr
    mov $1, %r12d
9:  pop %r15
    pop %r14
    pop %r13
    pop %rbp
    pop %rbx
    ret

sort:                                   # insertion sort by name, r13 entries
    push %r14
    push %r15
    lea order(%rip), %rbx
    mov $1, %r14d
1:  cmp %r13, %r14
    jae 4f
    mov %r14, %r15
2:  test %r15, %r15
    jz 3f
    mov -8(%rbx,%r15,8), %rdi
    mov (%rbx,%r15,8), %rsi
    add $DE_NAME, %rdi
    add $DE_NAME, %rsi
    call strcmp
    test %rax, %rax
    jle 3f
    mov -8(%rbx,%r15,8), %rax
    xchg %rax, (%rbx,%r15,8)
    mov %rax, -8(%rbx,%r15,8)
    dec %r15
    jmp 2b
3:  inc %r14
    jmp 1b
4:  pop %r15
    pop %r14
    ret

show:                                   # r13 entries
    push %r12
    push %r14
    push %r15
    lea order(%rip), %rbx
    xor %r15d, %r15d                    # widest name
    xor %r14d, %r14d
1:  cmp %r13, %r14
    jae 2f
    mov (%rbx,%r14,8), %rdi
    add $DE_NAME, %rdi
    call strlen
    cmp %r15, %rax
    cmova %rax, %r15
    inc %r14
    jmp 1b
2:  add $2, %r15
    mov $80, %eax
    xor %edx, %edx
    div %r15d
    test %eax, %eax
    jnz 21f
    inc %eax
21: mov %eax, %r12d                     # columns
    xor %r14d, %r14d
3:  cmp %r13, %r14
    jae 8f
    mov (%rbx,%r14,8), %rbp
    cmpb $0, f_long(%rip)
    je 5f
    lea modes(%rip), %rdi
    movzwl DE_TYPE(%rbp), %esi
    movzwl DE_MODE(%rbp), %edx
    call mode_str
    lea when(%rip), %rdi
    mov DE_MTIME(%rbp), %rsi
    call fmt_time
    movb $0, when+16(%rip)
    mov DE_UID(%rbp), %edi
    call user_by_uid
    lea modes(%rip), %rsi
    mov %rax, %rdx
    mov DE_SIZE(%rbp), %rcx
    lea when(%rip), %r8
    PRINTF "%s %-10s %9u  %s  "
5:  call name_out
    inc %r14
    cmpb $0, f_long(%rip)
    jne 6f
    cmpb $0, f_tty(%rip)
    je 6f
    mov %r14, %rax                      # end of a row?
    xor %edx, %edx
    div %r12
    test %edx, %edx
    jz 6f
    cmp %r13, %r14
    je 6f
    lea DE_NAME(%rbp), %rdi
    call strlen
    mov %r15, %rbp
    sub %rax, %rbp
7:  mov $' ', %edi
    call putc
    dec %rbp
    jnz 7b
    jmp 3b
6:  mov $10, %edi
    call putc
    jmp 3b
8:  pop %r15
    pop %r14
    pop %r12
    ret

name_out:                               # rbp entry, coloured on a terminal
    lea DE_NAME(%rbp), %rsi
    cmpb $0, f_tty(%rip)
    je 3f
    STR %rdi, "\033[1;34m%s\033[0m"
    cmpw $T_DIR, DE_TYPE(%rbp)
    je printf
    STR %rdi, "\033[1;31m%s\033[0m"
    testw $04000, DE_MODE(%rbp)
    jnz printf
    STR %rdi, "\033[1;32m%s\033[0m"
    testw $0111, DE_MODE(%rbp)
    jnz printf
3:  STR %rdi, "%s"
    jmp printf
