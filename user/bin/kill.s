# kill PID...       kill -u USER
.include "user.inc"
BSS rec, PI_SIZEOF

FN main
    ENTER
    sub $8, %rsp
    lea 8(%rsi), %rbx
    xor %r12d, %r12d                    # exit status
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    STR %rsi, "-u"
    call streq
    je everything
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 3f
    call parse_num
    jc 9f
    mov %eax, %edi
    SYS KILL
    test %rax, %rax
    jns 2f
    mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %r12d
2:  add $8, %rbx
    jmp 1b
3:  mov %r12d, %eax
    add $8, %rsp
    LEAVE
    ret
9:  DIE "usage: kill PID...\n       kill -u USER\n"

# All processes of a user, again and again until there are none: they may be
# busy starting new ones.
everything:
    mov 8(%rbx), %rdi
    test %rdi, %rdi
    jz 9b
    cmpq $0, 16(%rbx)
    jne 9b
    call user_by_name
    cmp $-1, %eax
    je 8f
    mov %eax, %ebp
    call eff_uid
    mov $-EPERM, %r12
    test %eax, %eax
    jz 1f
    cmp %ebp, %eax
    jne 6f
1:  SYS GETPID
    mov %eax, %r13d
1:  xor %r12d, %r12d                    # why something could not be stopped
    xor %r14d, %r14d                    # position in the process list
    xor %r15d, %r15d                    # how many this time
2:  mov %r14, %rdi
    lea rec(%rip), %rsi
    SYS PROCLIST
    test %rax, %rax
    jle 5f
    mov %rax, %r14
    cmp %ebp, rec+PI_UID(%rip)
    jne 2b
    cmpl $3, rec+PI_STATE(%rip)         # dead already
    je 2b
    mov rec+PI_PID(%rip), %edi
    cmp $1, %edi
    je 2b
    cmp %r13d, %edi
    je 2b
    SYS KILL
    test %rax, %rax
    js 7f
    inc %r15d
    jmp 2b
5:  test %r15d, %r15d
    jz 6f
    mov $10, %edi
    SYS SLEEP
    jmp 1b
6:  test %r12, %r12
    jz 3b
    mov 8(%rbx), %rdi
    mov %r12, %rsi
    call perr
    mov %eax, %r12d
    jmp 3b
7:  cmp $-ESRCH, %rax                   # gone in the meantime
    je 2b
    mov %rax, %r12                      # go on with the others
    jmp 2b
8:  mov 8(%rbx), %rsi
    DIE "kill: unknown user %s\n"
