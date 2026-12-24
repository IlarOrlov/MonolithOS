# Debugging: a process that was started with SP_DEBUG stops before its first
# instruction, at every exception and at ^C.  Its parent looks at it, changes
# it and lets it go on.
.include "defs.inc"

.set FLAG_TF, 0x100                     # an exception after each instruction
.set USER_FLAGS, 0x240cd5               # CF PF AF ZF SF DF OF AC ID

# debug_stop(edi why): hold the current process until its debugger lets it go
# on.  Also returns when it has been killed.
FN debug_stop
    push %rbx
    CUR %rbx
    inc %edi
    mov %edi, T_DSTOP(%rbx)
    mov T_PPID(%rbx), %edi
    call find_task
    mov %rax, %rdi
    call wakeup
1:  lea T_DSTOP(%rbx), %rdi
    xor %esi, %esi
    call sleep_on
    test %rax, %rax
    jnz 2f
    cmpl $0, T_DSTOP(%rbx)
    jne 1b
2:  movl $0, T_DSTOP(%rbx)
    pop %rbx
    ret

# sys_debug(edi operation DB_*, esi pid, rdx address, rcx buffer, r8 length)
FN sys_debug
    ENTER
    sub $DR_SIZEOF, %rsp
    mov %edi, %ebp
    mov %rdx, %r12
    mov %rcx, %r13
    mov %r8, %r14
    mov %esi, %edi
    call find_task
    mov %rax, %rbx
    test %rbx, %rbx
    jz .Lsrch
    CUR %rdx                            # a child that was started for this
    mov T_PID(%rdx), %ecx
    cmp %ecx, T_PPID(%rbx)
    jne .Lperm
    testl $TFL_DEBUG, T_FLAGS(%rbx)
    jz .Lperm
    mov T_CAPS(%rdx), %ecx              # and that has no right the caller has
    not %ecx                            # given up in the meantime
    test %ecx, T_CAPS(%rbx)
    jnz .Lperm
    mov T_EUID(%rdx), %ecx
    test %ecx, %ecx
    jz 1f
    cmp %ecx, T_UID(%rbx)
    jne .Lperm
    cmp %ecx, T_EUID(%rbx)
    jne .Lperm
1:  cmpl $TS_ZOMBIE, T_STATE(%rbx)
    je .Lsrch
    mov T_DSTOP(%rbx), %eax
    test %ebp, %ebp
    jnz 2f
    test %eax, %eax                     # DB_WAIT
    lea -1(%rax), %eax
    jnz .Lout
    CUR %rdi
    xor %esi, %esi
    call sleep_on
    test %rax, %rax
    jz 1b
    jmp .Lout
2:  test %eax, %eax
    mov $-EBUSY, %rax
    jz .Lout
    mov T_KTOP(%rbx), %r15              # its registers in ring 3
    sub $TF_SIZEOF, %r15
    dec %ebp
    jz .Lgetregs
    dec %ebp
    jz .Lsetregs
    cmp $DB_WRITE-2, %ebp
    jbe .Lmemory
    cmp $DB_STEP-2, %ebp
    ja .Linval

    andq $~FLAG_TF, TF_FLAGS(%r15)      # DB_RUN, DB_STEP
    cmp $DB_STEP-2, %ebp
    jne 3f
    orq $FLAG_TF, TF_FLAGS(%r15)
3:  movl $0, T_DSTOP(%rbx)
    lea T_DSTOP(%rbx), %rdi
    call wakeup
    xor %eax, %eax
    jmp .Lout

.Lgetregs:
    mov %r15, %rsi
    mov %rsp, %rdi
    mov $15, %ecx                       # the general ones, in the same order
    rep movsq
    mov TF_RIP(%r15), %rax
    stosq
    mov TF_FLAGS(%r15), %rax
    and $~FLAG_TF, %rax
    stosq
    mov TF_RSP(%r15), %rax
    stosq
    mov T_DADDR(%rbx), %rax
    stosq
    mov %r13, %rdi
    mov %rsp, %rsi
    mov $DR_SIZEOF, %edx
    call copy_to_user
    jmp .Lout

.Lsetregs:
    mov %rsp, %rdi
    mov %r13, %rsi
    mov $DR_SIZEOF, %edx
    call copy_from_user
    test %rax, %rax
    jnz .Lout
    mov DR_RIP(%rsp), %rdi              # sysret to an address outside would
    mov $1, %edx                        # fault in ring 0, on the user's stack
    call user_range
    jc .Linval
    mov %rsp, %rsi
    mov %r15, %rdi
    mov $15, %ecx
    rep movsq
    mov DR_RIP(%rsp), %rax
    mov %rax, TF_RIP(%r15)
    mov DR_RSP(%rsp), %rax
    mov %rax, TF_RSP(%r15)
    mov DR_FLAGS(%rsp), %eax
    and $USER_FLAGS, %eax
    or $0x202, %eax                     # interrupts stay on
    mov %rax, TF_FLAGS(%r15)
    xor %eax, %eax
    jmp .Lout

# Its pages belong to it alone, so code can be changed as well: the way to set
# a breakpoint.  Goes as far as there is memory.
.Lmemory:
    xor %r15d, %r15d                    # bytes done
5:  test %r14, %r14
    jz 7f
    mov T_CR3(%rbx), %rdi
    mov %r12, %rsi
    call user_frame
    test %rax, %rax
    jz 7f
    mov %r12, %rcx                      # up to the end of the page
    or $-4096, %rcx
    neg %rcx
    cmp %r14, %rcx
    cmova %r14, %rcx
    push %rcx
    mov %rcx, %rdx
    cmp $DB_READ-2, %ebp
    jne 6f
    mov %r13, %rdi
    mov %rax, %rsi
    call copy_to_user
    jmp 61f
6:  mov %rax, %rdi
    mov %r13, %rsi
    call copy_from_user
61: pop %rcx
    test %rax, %rax
    jnz .Lout
    add %rcx, %r12
    add %rcx, %r13
    add %rcx, %r15
    sub %rcx, %r14
    jmp 5b
7:  mov %r15, %rax
    test %rax, %rax
    jnz .Lout
    mov $-EFAULT, %rax
    jmp .Lout
.Lsrch:
    mov $-ESRCH, %rax
    jmp .Lout
.Lperm:
    mov $-EPERM, %rax
    jmp .Lout
.Linval:
    mov $-EINVAL, %rax
.Lout:
    add $DR_SIZEOF, %rsp
    LEAVE
    ret
