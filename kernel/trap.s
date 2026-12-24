# Interrupts, exceptions, system call entry and user memory access.
.include "defs.inc"

ZERO kstack_cur, 8
ZERO user_rsp, 8
ZERO nic_irq, 8
ZERO syscall_count, 8

.section .text.isr_stubs,"ax",@progbits
.balign 16
.globl isr_stubs
isr_stubs:
.set vec, 0
.rept 48
    .balign 16
    .if !((vec == 8) || ((vec >= 10) && (vec <= 14)) || (vec == 17) || (vec == 21) || (vec == 29) || (vec == 30))
    pushq $0
    .endif
    pushq $vec
    jmp trap_common
    .set vec, vec+1
.endr

FN trap_common
    PUSH_REGS
    USER_CLOSE                                # ring 3 may have set AC
    cld
    mov %rsp, %rdi
    call trap_handler
.globl trap_return
trap_return:                            # rsp = trap frame
    testb $3, TF_CS(%rsp)
    jz 1f
    call user_return_work
1:  POP_REGS
    add $16, %rsp
    iretq

# syscall: rcx = user rip, r11 = user rflags, IF = 0.
# One CPU, interrupts masked: plain globals replace swapgs entirely.
FN syscall_entry
    mov %rsp, user_rsp(%rip)
    mov kstack_cur(%rip), %rsp
    pushq $SEL_UDATA
    pushq user_rsp(%rip)
    push %r11
    pushq $SEL_UCODE
    push %rcx
    pushq $0
    pushq $256
    PUSH_REGS
    mov %rsp, %rdi
    call syscall_dispatch
    call user_return_work
    POP_REGS
    mov 16(%rsp), %rcx
    mov 32(%rsp), %r11
    mov 40(%rsp), %rsp
    sysretq

# Anything a task must do before it runs in ring 3 again.
FN user_return_work
    call net_loopback
1:  CUR %rax
    cmpl $0, T_KILLED(%rax)
    jne 2f
    cmpb $0, need_resched(%rip)
    je 3f
    movb $0, need_resched(%rip)
    call schedule
    jmp 1b
2:  testl $TK_KILL, T_KILLED(%rax)
    jnz 4f
    movl $0, T_KILLED(%rax)
    mov $DB_BREAK, %edi
    call debug_stop
    jmp 1b
4:  mov $137, %edi
    jmp do_exit
3:  ret

# breathe() -> eax nonzero when the current task has been killed.  The kernel
# runs with interrupts off, so a system call that can take long calls this
# between two steps: interrupts get in and other programs have their turn.
FN breathe
    sti
    nop
    cli
    cmpb $0, need_resched(%rip)
    je 1f
    movb $0, need_resched(%rip)
    call schedule
1:  CUR %rax
    mov T_KILLED(%rax), %eax
    and $TK_KILL, %eax
    ret

FN trap_handler
    push %rbx
    push %r12
    mov %rdi, %rbx
    mov TF_VEC(%rbx), %eax
    cmp $32, %eax
    jb exception
    lea -32(%rax), %r12d
    cmp $7, %r12d                       # spurious IRQ 7 / 15?
    jne 1f
    mov $0x0b, %al
    out %al, $0x20
    in $0x20, %al
    test $0x80, %al
    jz 9f
1:  cmp $15, %r12d
    jne 2f
    mov $0x0b, %al
    out %al, $0xa0
    in $0xa0, %al
    test $0x80, %al
    jz 7f
2:  rdtsc
    mov %rax, %rdi
    call rng_stir
    cmp $0, %r12d
    jne 3f
    mov %rbx, %rdi
    call timer_tick
    jmp 6f
3:  cmp $1, %r12d
    jne 4f
    call kbd_irq
    jmp 6f
4:  cmp $4, %r12d
    jne 5f
    call serial_irq
    jmp 6f
5:  cmp nic_irq(%rip), %r12d
    jne 6f
    call nic_interrupt
6:  cmp $8, %r12d
    jb 8f
    mov $0x20, %al
    out %al, $0xa0
7:
8:  mov $0x20, %al
    out %al, $0x20
9:  pop %r12
    pop %rbx
    ret

exception:
    testb $3, TF_CS(%rbx)
    jnz user_fault
    # Kernel fault: only the user-copy routines are allowed to.
    mov TF_RIP(%rbx), %rax
    lea __extable(%rip), %rcx
    lea __extable_end(%rip), %rdx
1:  cmp %rdx, %rcx
    jae kernel_panic
    cmp %rax, (%rcx)
    je 2f
    add $16, %rcx
    jmp 1b
2:  mov 8(%rcx), %rax
    mov %rax, TF_RIP(%rbx)
    pop %r12
    pop %rbx
    ret

user_fault:
    mov %cr2, %r9
    CUR %rax
    mov TF_VEC(%rbx), %rcx
    cmp $14, %rcx                       # only page faults have an address
    je 1f
    xor %r9d, %r9d
1:  testl $TFL_DEBUG, T_FLAGS(%rax)
    jz 1f
    mov %r9, T_DADDR(%rax)
    mov %ecx, %edi
    call debug_stop
    pop %r12
    pop %rbx
    ret
1:  mov %rcx, %r12
    mov TF_RIP(%rbx), %r8
    mov T_PID(%rax), %esi
    lea T_NAME(%rax), %rdx
    push %rsi
    push %rdx
    push %rcx
    push %r8
    push %r9
    AUDIT "fault: pid %u (%s) killed by exception %u at 0x%x, addr 0x%x\n"
    pop %r9
    pop %r8
    pop %rcx
    pop %rdx
    pop %rsi
    CUR %rax
    testl $TFL_QUIET, T_FLAGS(%rax)
    jnz 1f
    STR %rdi, "\n[monolith] pid %u (%s): exception %u at 0x%x, addr 0x%x - killed\n"
    call cprintf
1:  lea 128(%r12), %edi
    jmp do_exit

kernel_panic:
    movb $1, cons_boot(%rip)
    mov TF_VEC(%rbx), %rsi
    mov TF_ERR(%rbx), %rdx
    mov TF_RIP(%rbx), %rcx
    mov %cr2, %r8
    mov TF_RSP(%rbx), %r9
    KLOG "\nKERNEL PANIC: exception %u err 0x%x rip 0x%x cr2 0x%x rsp 0x%x\n"
    mov TF_RAX(%rbx), %rsi
    mov TF_RDI(%rbx), %rdx
    mov TF_RSI(%rbx), %rcx
    mov TF_RBX(%rbx), %r8
    mov TF_RSP(%rbx), %r9
    mov (%r9), %r9
    KLOG "rax 0x%x rdi 0x%x rsi 0x%x rbx 0x%x (rsp) 0x%x\n"
    jmp halt_forever
FN halt_forever
    cli
1:  hlt
    jmp 1b

# panic(rdi message)
FN panic
    mov %rdi, %rsi
    movb $1, cons_boot(%rip)
    KLOG "\nKERNEL PANIC: %s\n"
    jmp halt_forever

# --- user memory access ------------------------------------------------------

# user_range(rdi addr, rdx len): CF set when any byte is outside user space.
FN user_range
    push %rax
    mov %rdi, %rax
    add %rdx, %rax
    jc 1f
    push %rcx
    movabs $USER_TOP, %rcx
    cmp %rax, %rcx                      # CF when end > USER_TOP
    pop %rcx
1:  pop %rax
    ret

# copy_to_user(rdi user, rsi kernel, rdx n) -> 0 / -EFAULT
FN copy_to_user
    call user_range
    jc copy_fault
    mov %rdx, %rcx
    USER_OPEN
1:  rep movsb
    USER_CLOSE
    xor %eax, %eax
    ret
    EXTABLE 1b, copy_fault

# copy_from_user(rdi kernel, rsi user, rdx n) -> 0 / -EFAULT
FN copy_from_user
    xchg %rdi, %rsi
    call user_range
    xchg %rdi, %rsi
    jc copy_fault
    mov %rdx, %rcx
    USER_OPEN
1:  rep movsb
    USER_CLOSE
    xor %eax, %eax
    ret
    EXTABLE 1b, copy_fault

# str_from_user(rdi kernel, rsi user, rdx size) -> length / -EFAULT / -E2BIG
FN str_from_user
    xor %eax, %eax
    movabs $USER_TOP, %r8
    USER_OPEN
1:  cmp %rdx, %rax
    jae 3f
    lea (%rsi,%rax), %r9
    cmp %r8, %r9
    jae copy_fault
2:  movzbl (%r9), %ecx
    mov %cl, (%rdi,%rax)
    test %cl, %cl
    jz 4f
    inc %rax
    jmp 1b
3:  mov $-E2BIG, %rax
4:  USER_CLOSE
    ret
    EXTABLE 2b, copy_fault

FN copy_fault
    USER_CLOSE
    mov $-EFAULT, %rax
    ret
