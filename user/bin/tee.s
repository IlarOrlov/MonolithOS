# tee [-a] FILE... - copy the input to the output and to files as well
.include "user.inc"
.set MAXFILE, 12
BSS buf, 16384
BSS fds, MAXFILE*4
FN main
    ENTER
    lea 8(%rsi), %rbx
    mov $O_WRITE|O_CREATE|O_TRUNC, %ebp
    xor %r12d, %r12d                    # open files
    xor %r13d, %r13d                    # exit status
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    STR %rsi, "-a"
    call streq
    jne 1f
    mov $O_WRITE|O_CREATE|O_APPEND, %ebp
    add $8, %rbx
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 3f
    cmp $MAXFILE, %r12d
    jae 8f
    mov %ebp, %esi
    SYS OPEN
    test %rax, %rax
    js 2f
    lea fds(%rip), %rcx
    mov %eax, (%rcx,%r12,4)
    inc %r12d
    add $8, %rbx
    jmp 1b
2:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %r13d
    add $8, %rbx
    jmp 1b
3:  xor %edi, %edi
    lea buf(%rip), %rsi
    mov $16384, %edx
    SYS READ
    test %rax, %rax
    js 7f
    jz 6f
    mov %rax, %r14
    xor %r15d, %r15d
4:  cmp %r12d, %r15d                    # the files first: the output may end
    jae 5f                              # this program
    lea fds(%rip), %rcx
    mov (%rcx,%r15,4), %edi
    lea buf(%rip), %rsi
    mov %r14, %rdx
    call write_all
    inc %r15d
    test %rax, %rax
    jns 4b
    STR %rdi, "tee"
    mov %rax, %rsi
    call perr
    mov %eax, %r13d
    jmp 4b
5:  lea buf(%rip), %rsi
    mov %r14, %rdx
    call out
    jmp 3b
7:  STR %rdi, "stdin"
    mov %rax, %rsi
    call perr
    mov %eax, %r13d
6:  mov %r13d, %eax
    LEAVE
    ret
8:  DIE "tee: no more than 12 files\n"
9:  DIE "usage: tee [-a] FILE...\n"
