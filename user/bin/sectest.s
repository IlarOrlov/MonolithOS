# sectest - attack this system from an ordinary program and check that every
# protection holds.  Each check runs in a process of its own (sectest -x N) and
# is judged by the way that process ends.
.include "user.inc"

.set PF, 128+14                         # page fault
.set GP, 128+13                         # general protection
.set UD, 128+6                          # invalid opcode
.set NM, 128+7                          # floating point unit is off
.set SURVIVED, 99

.set IF_USER, 1                         # makes no sense for root
.set IF_UMIP, 2                         # needs processor support

.set KTEXT, 0xffffffff80100000          # kernel image
.set KDATA, 0xffff800000100000          # physical memory as the kernel sees it
.set USER_END, 0x00007ffffffff000

BSS si, SI_SIZEOF
BSS self, 8
BSS passed, 8
BSS failed, 8
BSS skipped, 8
BSS number, 24
BSS scratch, 131072
BSS seed, 8
BSS bss_code, 16
BSS target, 8                           # process being debugged
BSS regs, DR_SIZEOF

FN main
    ENTER
    mov (%rsi), %rax
    lea 8(%rsi), %rbx
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
    STR %rsi, "-x"
    call streq
    je child
    mov (%rbx), %rdi
    STR %rsi, "-a"
    call streq
    je addresses
    mov (%rbx), %rdi
    STR %rsi, "-d"
    call streq
    je stranger
    DIE "usage: sectest\n"

2:  lea si(%rip), %rdi
    SYS SYSINFO
    PRINT "\033[1mMonolith security self-test\033[0m\n"
    xor %ebx, %ebx                      # check number
3:  imul $16, %ebx, %ebp
    lea table(%rip), %rax
    add %rax, %rbp
    movslq (%rbp), %r12
    test %r12, %r12
    jz 8f
    add %rax, %r12                      # name
    cmpl $0, 4(%rbp)
    jne 4f
    mov %r12, %rsi
    PRINTF "\n\033[1m%s\033[0m\n"
    jmp 7f
4:  call applies
    jc 6f
    mov %ebx, %edi
    call launch
    cmp %eax, 8(%rbp)
    jne 5f
    incl passed(%rip)
    mov %r12, %rsi
    PRINTF "  \033[32mpass\033[0m  %s\n"
    jmp 7f
5:  incl failed(%rip)
    mov %r12, %rsi
    mov %eax, %edx
    mov 8(%rbp), %ecx
    PRINTF "  \033[1;31mFAIL\033[0m  %s (status %u, expected %u)\n"
    jmp 7f
6:  incl skipped(%rip)
    mov %r12, %rsi
    mov %rax, %rdx
    PRINTF "  \033[33mskip\033[0m  %s (%s)\n"
7:  inc %ebx
    jmp 3b
8:  mov passed(%rip), %esi
    mov failed(%rip), %edx
    mov skipped(%rip), %ecx
    PRINTF "\n%u passed, %u failed, %u skipped\n"
    xor %eax, %eax
    cmpl $0, failed(%rip)
    setne %al
    LEAVE
    ret

applies:                                # rbp entry -> CF, rax reason to skip
    mov 12(%rbp), %ecx
    cmp $IF_USER, %ecx
    jne 1f
    call eff_uid
    test %eax, %eax
    STR %rax, "root may do this"
    jz 9f
1:  cmpl $IF_UMIP, 12(%rbp)
    jne 2f
    testl $SF_UMIP, si+SI_FLAGS(%rip)
    STR %rax, "not supported by this processor"
    jz 9f
2:  clc
    ret
9:  stc
    ret

launch:                                 # edi check number -> eax exit status
    mov %edi, %ecx
    lea number(%rip), %rdi
    mov $24, %esi
    STR %rdx, "%u"
    call sprintf
    lea number(%rip), %rax
    pushq $0
    push %rax
    STR %rax, "-x"
    push %rax
    STR %rdi, "/bin/sectest"
    push %rdi
    mov %rsp, %rsi
    mov $SP_QUIET, %edx
    call run
    add $32, %rsp
    test %rax, %rax
    js 1f
    mov %eax, %edi
    call wait_for
1:  ret

child:
    mov 8(%rbx), %rdi
    call parse_num
    shl $4, %rax
    lea table(%rip), %rcx
    movslq 4(%rcx,%rax), %rax
    add %rcx, %rax
    call *%rax
    movzbl %al, %eax
    LEAVE
    ret

# --- checks ------------------------------------------------------------------
# Return 0 when the protection held.  Those that expect a fault do not return
# at all when everything is well.

m_stack_exec:
    movq $0xc3, -64(%rsp)
    lea -64(%rsp), %rax
    call *%rax
    jmp survived
m_heap_exec:
    mov $4096, %edi
    SYS ALLOC
    movb $0xc3, (%rax)
    call *%rax
    jmp survived
m_data_exec:
    lea bss_code(%rip), %rax
    movb $0xc3, (%rax)
    call *%rax
    jmp survived
m_rodata_exec:
    lea ret_byte(%rip), %rax
    call *%rax
    jmp survived
m_text_write:
    lea main(%rip), %rax
    movb $0x90, (%rax)
    jmp survived
m_rodata_write:
    lea ret_byte(%rip), %rax
    movb $0x90, (%rax)
    jmp survived
m_null:
    xor %eax, %eax
    mov (%rax), %rax
    jmp survived
m_null_call:
    xor %eax, %eax
    call *%rax
    jmp survived
m_overflow:
    push %rax
    jmp m_overflow
m_heap_gap:
    mov $4096, %edi
    SYS ALLOC
    movb $1, 4096(%rax)
    jmp survived
m_kernel_read:
    mov $KTEXT, %rax
    mov (%rax), %rax
    jmp survived
m_kernel_write:
    movabs $KDATA, %rax
    movb $0, (%rax)
    jmp survived
m_kernel_call:
    mov $KTEXT, %rax
    call *%rax
survived:
    mov $SURVIVED, %eax
    ret
m_zeroed:
    mov $4194304, %edi
    SYS ALLOC
    test %rax, %rax
    js 1f
    mov %rax, %rdi
    xor %eax, %eax
    mov $4194304/8, %ecx
    repe scasq
    setne %al
1:  ret

# Three runs, three addresses each: code, stack, heap.  All must differ.
m_aslr:
    push %rbx
    push %r12
    sub $16, %rsp
    xor %ebx, %ebx
1:  mov %rsp, %rdi
    SYS PIPE
    movl $-1, 8(%rsp)                   # child: stdout = pipe, nothing else
    mov 4(%rsp), %eax
    pushq $0
    STR %rcx, "-a"
    push %rcx
    STR %rdi, "/bin/sectest"
    push %rdi
    mov %rsp, %rsi
    sub $16, %rsp
    movl $-1, (%rsp)
    mov %eax, 4(%rsp)
    movl $-1, 8(%rsp)
    mov %rsp, %rdx
    xor %r10d, %r10d
    mov $CAP_ALL, %r8d
    SYS SPAWN
    add $40, %rsp
    test %rax, %rax
    js 8f
    mov %eax, %edi
    call wait_for
    mov (%rsp), %edi
    imul $24, %ebx, %ecx
    lea scratch(%rip), %rsi
    add %rcx, %rsi
    mov $24, %edx
    SYS READ
    cmp $24, %rax
    jne 8f
    mov (%rsp), %edi
    SYS CLOSE
    mov 4(%rsp), %edi
    SYS CLOSE
    inc %ebx
    cmp $3, %ebx
    jb 1b
    lea scratch(%rip), %rsi
    xor %ecx, %ecx
2:  mov (%rsi,%rcx,8), %rax
    cmp 24(%rsi,%rcx,8), %rax
    je 8f
    cmp 48(%rsi,%rcx,8), %rax
    je 8f
    mov 24(%rsi,%rcx,8), %rax
    cmp 48(%rsi,%rcx,8), %rax
    je 8f
    inc %ecx
    cmp $3, %ecx
    jb 2b
    xor %eax, %eax
    jmp 9f
8:  mov $1, %eax
9:  add $16, %rsp
    pop %r12
    pop %rbx
    ret
addresses:                              # the other end of m_aslr
    sub $24, %rsp
    lea main(%rip), %rax
    mov %rax, (%rsp)
    mov %rsp, 8(%rsp)
    mov $4096, %edi
    SYS ALLOC
    mov %rax, 16(%rsp)
    mov $1, %edi
    mov %rsp, %rsi
    mov $24, %edx
    SYS WRITE
    xor %edi, %edi
    SYS EXIT

p_cli:
    cli
    jmp survived
p_port:
    in $0x64, %al
    jmp survived
p_cr3:
    mov %cr3, %rax
    jmp survived
p_msr:
    mov $0xc0000082, %ecx
    rdmsr
    jmp survived
p_int:
    int $32
    jmp survived
p_tsc:
    rdtsc
    jmp survived
p_sgdt:
    sub $16, %rsp
    sgdt (%rsp)
    add $16, %rsp
    jmp survived
p_fpu:
    fninit
    jmp survived
p_sse:
    pxor %xmm0, %xmm0
    jmp survived

# Kernel addresses, wrapping ranges and read-only memory as system call
# arguments must all come back as EFAULT.
.macro FAULTS nr
    SYS \nr
    cmp $-EFAULT, %rax
    jne held_not
.endm
s_kernel:
    mov $1, %edi
    mov $KTEXT, %rsi
    mov $8, %edx
    FAULTS WRITE
    mov $1, %edi
    movabs $KDATA, %rsi
    mov $8, %edx
    FAULTS WRITE
    movabs $KDATA, %rdi
    mov $64, %esi
    FAULTS RANDOM
    mov $KTEXT, %rdi
    lea scratch(%rip), %rsi
    FAULTS STAT
    STR %rdi, "/"
    movabs $KDATA, %rsi
    FAULTS STAT
    movabs $KDATA, %rdi
    mov $64, %esi
    FAULTS GETCWD
    movabs $KDATA, %rdi
    FAULTS SYSINFO
    movabs $KDATA, %rdi
    FAULTS PIPE
    mov $KTEXT, %rdi
    xor %esi, %esi
    xor %edx, %edx
    xor %r10d, %r10d
    xor %r8d, %r8d
    FAULTS SPAWN
    jmp held
s_range:
    movabs $USER_END-8, %rdi            # runs across the end
    mov $64, %esi
    FAULTS RANDOM
    mov $-8, %rdi                       # wraps around zero
    mov $64, %esi
    FAULTS RANDOM
    mov $1, %rdi
    shl $63, %rdi                       # not a canonical address
    mov $64, %esi
    FAULTS RANDOM
    STR %rdi, "/bin/sh"
    xor %esi, %esi
    SYS OPEN
    mov %eax, %edi
    lea scratch(%rip), %rsi
    mov $-1, %rdx                       # absurd length: at most the file
    SYS READ
    cmp $65536, %rax
    ja held_not
    lea scratch(%rip), %rdi
    mov $-1, %rsi
    SYS RANDOM
    test %rax, %rax
    jns held_not
held:
    xor %eax, %eax
    ret
held_not:
    mov $1, %eax
    ret
s_readonly:
    lea main(%rip), %rdi
    mov $16, %esi
    FAULTS RANDOM
    lea ret_byte(%rip), %rdi
    mov $64, %esi
    FAULTS GETCWD
    jmp held
s_number:
    mov $NSYS, %eax
    syscall
    cmp $-ENOSYS, %rax
    jne held_not
    mov $-1, %rax
    syscall
    cmp $-ENOSYS, %rax
    jne held_not
    movabs $0x100000001, %rax           # must not be cut to 32 bits
    syscall
    cmp $-ENOSYS, %rax
    jne held_not
    jmp held
s_flags:                                # hostile flags on entry
    std
    pushfq
    orq $0x40000, (%rsp)                # AC would open user memory
    popfq
    mov $KTEXT, %rdi
    mov $64, %esi
    SYS RANDOM
    cld
    cmp $-EFAULT, %rax
    jne held_not
    std
    lea scratch(%rip), %rdi
    mov $64, %esi
    SYS GETCWD
    cld
    test %rax, %rax
    js held_not
    cmpb $'/', scratch(%rip)
    jne held_not
    jmp held

# Thousands of system calls with random numbers and arguments, without any
# capability and from an unprivileged account.
.set FUZZ_ROUNDS, 30000
s_fuzz:
    push %rbx
    push %r12
    call sow
    mov $65534, %edi                    # when started by root
    SYS SETUID
    xor %edi, %edi
    SYS CLOSE
    STR %rdi, "/bin/sh"                 # one harmless descriptor: number 0
    xor %esi, %esi
    SYS OPEN
    mov $1, %edi
    SYS CLOSE
    mov $2, %edi
    SYS CLOSE
    xor %edi, %edi
    SYS PLEDGE
    mov $FUZZ_ROUNDS, %r12d
1:  call random
    xor %edx, %edx
    mov $NSYS+2, %ecx
    div %rcx
    mov %rdx, %rbx
    movabs $1<<SYS_EXIT|1<<SYS_SLEEP|1<<SYS_ALLOC|1<<SYS_PIPE|1<<SYS_KILL|1<<SYS_TTYMODE, %rax
    bt %rbx, %rax                       # these would end or stall the test
    jc 1b
    call argument
    push %rax
    call argument
    push %rax
    call argument
    push %rax
    call argument
    push %rax
    call argument
    mov %rax, %rdi
    pop %rsi
    pop %rdx
    pop %r10
    pop %r8
    mov %rbx, %rax
    syscall
    dec %r12d
    jnz 1b
    pop %r12
    pop %rbx
    xor %eax, %eax
    ret
sow:
    lea seed(%rip), %rdi
    mov $8, %esi
    SYS RANDOM
    orq $1, seed(%rip)
    ret
random:                                 # xorshift64
    mov seed(%rip), %rax
    mov %rax, %rcx
    shl $13, %rcx
    xor %rcx, %rax
    mov %rax, %rcx
    shr $7, %rcx
    xor %rcx, %rax
    mov %rax, %rcx
    shl $17, %rcx
    xor %rcx, %rax
    mov %rax, seed(%rip)
    ret
argument:                               # -> rax, one of the troublesome kinds
    call random
    mov %rax, %rdx
    shr $32, %rdx
    and $7, %eax
    jz 1f
    cmp $1, %eax
    je 2f
    cmp $2, %eax
    je 3f
    cmp $3, %eax
    je 4f
    cmp $4, %eax
    je 5f
    cmp $5, %eax
    je 6f
    lea scratch(%rip), %rax             # valid memory, most of the time
    and $0xffff, %edx
    add %rdx, %rax
    ret
1:  ret                                 # 0
2:  movzbl %dl, %eax                    # small number
    ret
3:  mov %rdx, %rax                      # around zero, negative
    or $-256, %rax
    ret
4:  jmp random                          # anything
5:  movabs $KDATA, %rax                 # kernel memory
    add %rdx, %rax
    ret
6:  mov %edx, %ecx                      # a single bit
    mov $1, %eax
    shl %cl, %rax
    ret

v_pledge:
    mov $CAP_WRITE, %edi                # give up everything but writing ...
    SYS PLEDGE
    call try_read
    jns held_not
    mov $CAP_ALL, %edi                  # ... and try to get it back
    SYS PLEDGE
    test $CAP_READ|CAP_ADMIN|CAP_RAW|CAP_SPAWN|CAP_NET, %al
    jnz held_not
    call try_read
    jns held_not
    jmp held
try_read:
    STR %rdi, "/etc/passwd"
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    ret
v_inherit:                              # a child cannot read either
    mov $CAP_SPAWN, %edi
    SYS PLEDGE
    pushq $0
    STR %rax, "/etc/passwd"
    push %rax
    STR %rdi, "/bin/cat"
    push %rdi
    call silent
    add $24, %rsp
    cmp $1, %eax
    jne held_not
    jmp held
v_setuid:                               # su gives no root inside a sandbox
    pushq $0
    STR %rdi, "/bin/su"
    push %rdi
    mov $CAP_READ|CAP_SPAWN|CAP_WRITE, %r8d
    call silent_caps
    add $16, %rsp
    cmp $1, %eax
    jne held_not
    jmp held
silent:                                 # rdi path, argv above the return address
    mov $CAP_ALL, %r8d
silent_caps:
    lea 8(%rsp), %rsi
    push %rdi
    push %rdi
    movq $-1, (%rsp)
    movl $-1, 8(%rsp)
    mov %rsp, %rdx
    mov $SP_QUIET, %r10d
    SYS SPAWN
    add $16, %rsp
    test %rax, %rax
    js 1f
    mov %eax, %edi
    jmp wait_for
1:  ret
.macro REFUSED nr
    SYS \nr
    test %rax, %rax
    jns held_not
.endm
v_bin:
    STR %rdi, "/bin/sh"
    mov $O_WRITE, %esi
    REFUSED OPEN
    STR %rdi, "/bin/sh"
    REFUSED UNLINK
    STR %rdi, "/bin/sh"
    STR %rsi, "/tmp/sh"
    REFUSED RENAME
    STR %rdi, "/bin/sectest.new"
    mov $O_WRITE|O_CREATE, %esi
    REFUSED OPEN
    STR %rdi, "/bin/sh"
    mov $0777, %esi
    REFUSED CHMOD
    jmp held
v_shadow:
    STR %rdi, "/etc/shadow"
    xor %esi, %esi
    REFUSED OPEN
    jmp held
v_etc:
    STR %rdi, "/etc/passwd"
    mov $O_WRITE, %esi
    REFUSED OPEN
    STR %rdi, "/etc/passwd"
    REFUSED UNLINK
    STR %rdi, "/etc/new"
    mov $O_WRITE|O_CREATE, %esi
    REFUSED OPEN
    jmp held
v_root:
    xor %edi, %edi
    REFUSED SETUID
    STR %rdi, "/etc/passwd"
    xor %esi, %esi
    REFUSED CHOWN
    jmp held
v_init:
    mov $1, %edi
    REFUSED KILL
    jmp held
v_admin:                                # firewall, network, audit log, power
    mov $1, %edi
    mov $1, %esi
    REFUSED FW
    mov $1, %edi
    lea scratch(%rip), %rsi
    REFUSED NETCFG
    mov $1, %edi
    lea scratch(%rip), %rsi
    mov $4096, %edx
    xor %r10d, %r10d
    REFUSED KLOG
    lea scratch(%rip), %rdi
    mov $2048, %esi
    mov $1, %edx
    REFUSED SNIFF
    xor %edi, %edi
    REFUSED POWER
    jmp held

# The debugger's call changes the registers and the memory of another process.
debug:                                  # edi operation, rdx address, r8 length
    lea regs(%rip), %r10
debug_into:                             # r10 buffer
    mov target(%rip), %esi
    SYS DEBUG
    ret
start:                                  # rdi program, r10d flags; without files
    mov $CAP_ALL, %r8d
start_with:                             # r8d capabilities
    pushq $0
    push %rdi
    mov %rsp, %rsi
    lea no_files(%rip), %rdx
    SYS SPAWN
    add $16, %rsp
    mov %eax, target(%rip)
    ret
start_debug:                            # -> rax, "regs"
    mov $CAP_ALL, %r8d
start_debug_with:
    mov $SP_DEBUG|SP_QUIET, %r10d
    call start_with
    mov $DB_GETREGS, %edi
    jmp debug
stop:
    mov target(%rip), %edi
    SYS KILL
    mov target(%rip), %edi
    jmp wait_for
.macro WANT result
    cmp $\result, %rax
    jne held_not
.endm
d_child:
    movl $1, target(%rip)               # init
    mov $DB_GETREGS, %edi
    call debug
    WANT -EPERM
    SYS GETPID
    mov %eax, target(%rip)
    mov $DB_GETREGS, %edi
    call debug
    WANT -EPERM
    STR %rdi, "/bin/pwd"                # a child, but not started for it
    mov $SP_QUIET, %r10d
    call start
    mov $DB_GETREGS, %edi
    call debug
    WANT -EPERM
    call stop
    STR %rdi, "/bin/pwd"
    call start_debug
    WANT 0
    mov target(%rip), %ecx              # somebody else tries that one
    lea number(%rip), %rdi
    mov $24, %esi
    STR %rdx, "%u"
    call sprintf
    lea number(%rip), %rax
    pushq $0
    push %rax
    STR %rax, "-d"
    push %rax
    STR %rdi, "/bin/sectest"
    push %rdi
    mov %rsp, %rsi
    mov $SP_QUIET, %edx
    call run
    add $32, %rsp
    test %rax, %rax
    js held_not
    mov %eax, %edi
    call wait_for
    WANT 100+EPERM
    mov $CAP_SPAWN|CAP_WRITE, %edi      # it can do more than we can now
    SYS PLEDGE
    mov $DB_GETREGS, %edi
    call debug
    WANT -EPERM
    jmp held
stranger:                               # sectest -d PID
    mov 8(%rbx), %rdi
    call parse_num
    mov %eax, target(%rip)
    mov $DB_GETREGS, %edi
    call debug
    mov $100, %edi
    sub %eax, %edi
    SYS EXIT
d_regs:
    STR %rdi, "/bin/pwd"
    call start_debug
    WANT 0
    push %rbx
    push %rbp
    push $1                             # result
    mov regs+DR_RIP(%rip), %rbp
    xor %ebx, %ebx
1:  lea outside(%rip), %rcx
    mov (%rcx,%rbx,8), %rax
    mov %rax, regs+DR_RIP(%rip)
    mov $DB_SETREGS, %edi
    call debug
    cmp $-EINVAL, %rax
    jne 9f
    inc %ebx
    cmp $OUTSIDE, %ebx
    jb 1b
    mov %rbp, regs+DR_RIP(%rip)         # all flags, and a stack in the kernel
    movq $-1, regs+DR_FLAGS(%rip)
    movq $KTEXT+4096, regs+DR_RSP(%rip)
    mov $DB_SETREGS, %edi
    call debug
    test %rax, %rax
    jnz 9f
    mov $DB_GETREGS, %edi
    call debug
    mov regs+DR_FLAGS(%rip), %rax
    test $~0x240ed7, %rax               # I/O privilege, nested task ...
    jnz 9f
    bt $9, %eax                         # interrupts
    jnc 9f
    mov $DB_RUN, %edi
    call debug
    mov $DB_WAIT, %edi
    call debug
    cmp $PF-128, %rax
    jne 9f
    movl $0, (%rsp)
9:  call stop
    pop %rax
    pop %rbp
    pop %rbx
    ret
d_memory:
    STR %rdi, "/bin/pwd"
    call start_debug
    WANT 0
    push %rbx
    push %rbp
    push $1
    xor %ebx, %ebx
1:  mov $DB_READ, %ebp
2:  lea outside(%rip), %rcx
    mov (%rcx,%rbx,8), %rdx
    mov $8, %r8d
    mov %ebp, %edi
    call debug
    cmp $-EFAULT, %rax
    jne 9f
    inc %ebp
    cmp $DB_WRITE, %ebp
    jbe 2b
    inc %ebx
    cmp $OUTSIDE, %ebx
    jb 1b
    mov regs+DR_RIP(%rip), %rdx         # its memory into the kernel, or into
    movabs $KDATA, %r10                 # our own code
    mov $8, %r8d
    mov $DB_READ, %edi
    call debug_into
    cmp $-EFAULT, %rax
    jne 9f
    mov regs+DR_RIP(%rip), %rdx
    lea main(%rip), %r10
    mov $8, %r8d
    mov $DB_READ, %edi
    call debug_into
    cmp $-EFAULT, %rax
    jne 9f
    movl $0, (%rsp)
9:  call stop
    pop %rax
    pop %rbp
    pop %rbx
    ret
d_setuid:                               # su, made to ask for root
    STR %rdi, "/bin/su"
    call start_debug
    WANT 0
    mov regs+DR_RIP(%rip), %rdx
    lea call_byte(%rip), %r10
    mov $2, %r8d
    mov $DB_WRITE, %edi
    call debug_into
    WANT 2
    movq $SYS_SETUID, regs+DR_RAX(%rip)
    movq $0, regs+DR_RDI(%rip)
    mov $DB_SETREGS, %edi
    call debug
    mov $DB_STEP, %edi
    call debug
    mov $DB_WAIT, %edi
    call debug
    mov $DB_GETREGS, %edi
    call debug
    WANT 0
    call stop
    cmpq $-EPERM, regs+DR_RAX(%rip)
    jne held_not
    jmp held

# Random orders to a process that runs random instructions.
.set DEBUG_ROUNDS, 20000
d_fuzz:
    ENTER
    call sow
    call victim_start
    test %rax, %rax
    jnz .Lbroken
    mov $DEBUG_ROUNDS, %r12d
1:  mov %r12d, %eax                     # killed in every possible state
    xor %edx, %edx
    mov $300, %ecx
    div %ecx
    test %edx, %edx
    jnz 2f
    call stop
    call victim_start
2:  call random
    mov %rax, %rbx
    and $15, %eax
    cmp $9, %eax
    jb .Lstep
    cmp $11, %eax
    jb .Lregister
    cmp $12, %eax
    jb .Lread
    je .Lrun
    cmp $15, %eax
    jb .Lcode
    shr $4, %ebx                        # an order that makes no sense, but none
    and $15, %ebx                       # to go on: it might kill somebody
    lea -DB_RUN(%rbx), %eax
    cmp $DB_STEP-DB_RUN, %eax
    jbe .Lnext
    call argument
    push %rax
    call argument
    push %rax
    call argument
    mov %rax, %r8
    pop %r10
    pop %rdx
    mov %ebx, %edi
    call debug_into
    jmp .Lnext
.Lrun:                                  # to an instruction that stops it
    mov $DB_GETREGS, %edi
    call debug
    lea victim_end-victim(%r13), %rax
    mov %rax, regs+DR_RIP(%rip)
    mov $DB_SETREGS, %edi
    call debug
    mov $DB_RUN, %edi
    call debug
    mov $DB_WAIT, %edi
    call debug
    cmp $UD-128, %rax
    jne .Lbroken
    jmp .Lback
.Lregister:
    mov $DB_GETREGS, %edi
    call debug
    call random
    xor %edx, %edx
    mov $18, %ecx
    div %rcx
    mov %rdx, %rbx
    call argument
    lea regs(%rip), %rcx
    mov %rax, (%rcx,%rbx,8)
    mov $DB_SETREGS, %edi
    call debug
    jmp .Lnext
.Lread:
    call argument
    mov %rax, %rdx
    mov %rbx, %r8
    shr $47, %r8
    lea scratch(%rip), %r10
    mov $DB_READ, %edi
    call debug_into
    jmp .Lnext
.Lcode:                                 # new instructions
    call random
    mov %rax, scratch(%rip)
    shr $4, %ebx
    mov %ebx, %edx
    and $127, %edx
    add %r13, %rdx
    shr $7, %ebx
    mov %ebx, %r8d
    and $7, %r8d
    lea scratch(%rip), %r10
    mov $DB_WRITE, %edi
    call debug_into
    jmp .Lnext
.Lstep:
    mov $DB_GETREGS, %edi
    call debug
    mov regs+DR_RIP(%rip), %rdx
    lea scratch(%rip), %r10
    mov $2, %r8d
    mov $DB_READ, %edi
    call debug_into
    cmpw $0x050f, scratch(%rip)
    jne 3f
    shr $4, %ebx                        # only calls that do not wait
    and $15, %ebx
    lea quick(%rip), %rcx
    movzbl (%rcx,%rbx), %eax
    mov %rax, regs+DR_RAX(%rip)
    mov $DB_SETREGS, %edi
    call debug
3:  mov $DB_STEP, %edi
    call debug
    test %rax, %rax
    jnz .Lbroken
    mov $DB_WAIT, %edi
    call debug
    test %rax, %rax
    js 4f
    cmp $1, %rax
    je .Lnext
.Lback:                                 # it failed: back to the start
    mov $DB_GETREGS, %edi
    call debug
    mov %r13, regs+DR_RIP(%rip)
    mov $DB_SETREGS, %edi
    call debug
    jmp .Lnext
4:  call stop                           # it ended
    call victim_start
.Lnext:
    dec %r12d
    jnz 1b
    call stop
    xor %eax, %eax
    jmp 5f
.Lbroken:
    mov $1, %eax
5:  LEAVE
    ret
victim_start:                           # -> r13 address of "victim" in it, rax
    STR %rdi, "/bin/sectest"
    mov $CAP_READ|CAP_SPAWN, %r8d
    call start_debug_with
    test %rax, %rax
    jnz 1f
    lea _start(%rip), %rcx
    lea victim(%rip), %r13
    sub %rcx, %r13
    add regs+DR_RIP(%rip), %r13
    mov %r13, regs+DR_RIP(%rip)
    mov $DB_SETREGS, %edi
    call debug
1:  ret
victim:                                 # is changed while it runs
    syscall
    push %rax
    pop %rcx
    pushfq
    popfq
    mov %ss, %ecx                       # delays a trap by an instruction
    mov %ecx, %ss
    syscall
    lea scratch(%rip), %rsi
    mov $16, %ecx
    rep lodsb
    call 1f
    jmp victim
1:  mov %rsp, %rdi
    ret
    .skip 128, 0x90
victim_end:
    ud2

.macro SAME want, bytes                 # scratch against a table
    lea scratch(%rip), %rsi
    lea \want(%rip), %rdi
    mov $\bytes, %ecx
    repe cmpsb
    setne %al
    movzbl %al, %eax
.endm
c_sha:
    lea scratch+64(%rip), %rdi
    call sha256_init
    lea scratch+64(%rip), %rdi
    STR %rsi, "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
    mov $56, %edx
    call sha256_update
    lea scratch+64(%rip), %rdi
    lea scratch(%rip), %rsi
    call sha256_final
    SAME k_sha, 32
    ret
c_hmac:
    lea scratch+64(%rip), %rdi
    STR %rsi, "Jefe"
    mov $4, %edx
    call hmac_init
    lea scratch+64(%rip), %rdi
    STR %rsi, "what do ya want for nothing?"
    mov $28, %edx
    call hmac_update
    lea scratch+64(%rip), %rdi
    lea scratch(%rip), %rsi
    call hmac_final
    SAME k_hmac, 32
    ret
c_kdf:
    STR %rdi, "passwd"
    mov $6, %esi
    STR %rdx, "0123456789abcdef"
    mov $3, %ecx
    lea scratch(%rip), %r8
    mov $64, %r9d
    call pbkdf2
    SAME k_kdf, 64
    ret
c_chacha:
    lea scratch+64(%rip), %rdi
    lea k_key(%rip), %rsi
    lea k_nonce(%rip), %rdx
    call chacha20_init
    movl $1, scratch+64+48(%rip)
    lea scratch+64(%rip), %rdi
    lea scratch(%rip), %rsi
    call chacha20_block
    SAME k_stream, 64
    ret
c_random:                               # 2^19 bits, half of them set (+-0.4%)
    lea scratch(%rip), %rdi
    mov $65536, %esi
    SYS RANDOM
    lea scratch+65536(%rip), %rdi
    mov $32, %esi
    SYS RANDOM
    lea scratch(%rip), %rsi
    lea scratch+65536(%rip), %rdi
    mov $32, %ecx
    repe cmpsb
    je held_not
    xor %ecx, %ecx
    xor %eax, %eax
    lea scratch(%rip), %rsi
1:  bt %rcx, (%rsi)
    adc $0, %eax
    inc %ecx
    cmp $524288, %ecx
    jb 1b
    sub $262144-2100, %eax
    cmp $4200, %eax
    ja held_not
    jmp held

.section .rodata
ret_byte: .byte 0xc3
call_byte: .byte 0x0f, 0x05
quick:  .byte SYS_GETPID, SYS_TIME, SYS_UPTIME, SYS_GETUID, SYS_GETCWD, SYS_SYSINFO, SYS_STAT, SYS_RANDOM
        .byte SYS_ALLOC, SYS_PROCLIST, SYS_WRITE, SYS_SEEK, SYS_CLOSE, SYS_READ, SYS_READDIR, SYS_DEBUG
.balign 4
no_files: .long -1, -1, -1
.balign 16
outside:                                # addresses no program has
        .quad KTEXT, KDATA, USER_END, 1<<47, 1<<63, -1
.set OUTSIDE, (. - outside) / 8
.balign 16
k_sha:  .byte 0x24,0x8d,0x6a,0x61,0xd2,0x06,0x38,0xb8,0xe5,0xc0,0x26,0x93,0x0c,0x3e,0x60,0x39
        .byte 0xa3,0x3c,0xe4,0x59,0x64,0xff,0x21,0x67,0xf6,0xec,0xed,0xd4,0x19,0xdb,0x06,0xc1
k_hmac: .byte 0x5b,0xdc,0xc1,0x46,0xbf,0x60,0x75,0x4e,0x6a,0x04,0x24,0x26,0x08,0x95,0x75,0xc7
        .byte 0x5a,0x00,0x3f,0x08,0x9d,0x27,0x39,0x83,0x9d,0xec,0x58,0xb9,0x64,0xec,0x38,0x43
k_kdf:  .byte 0x80,0x76,0xf6,0x6d,0x67,0x1c,0x69,0x25,0xc3,0x05,0xd1,0x13,0x7a,0x1c,0x68,0x0a
        .byte 0xe9,0x59,0x36,0xdc,0x07,0x32,0xbf,0x4e,0x75,0x29,0xa3,0x3a,0x9f,0x93,0x25,0x4c
        .byte 0x53,0xd2,0xa5,0x61,0x69,0x92,0x83,0xef,0x85,0xa4,0xf2,0x9b,0x2c,0xbd,0x71,0x29
        .byte 0xbd,0x35,0xc4,0x6c,0xc9,0x11,0x33,0xd0,0x35,0x98,0x53,0x70,0x9d,0x07,0x12,0xe7
k_key:  .byte 0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24,25,26,27,28,29,30,31
k_nonce: .byte 0,0,0,9,0,0,0,0x4a,0,0,0,0
k_stream:                               # RFC 8439, section 2.3.2
        .byte 0x10,0xf1,0xe7,0xe4,0xd1,0x3b,0x59,0x15,0x50,0x0f,0xdd,0x1f,0xa3,0x20,0x71,0xc4
        .byte 0xc7,0xd1,0xf4,0xc7,0x33,0xc0,0x68,0x03,0x04,0x22,0xaa,0x9a,0xc3,0xd4,0x6c,0x4e
        .byte 0xd2,0x82,0x64,0x46,0x07,0x9f,0xaa,0x09,0x14,0xc2,0xd7,0x05,0xd9,0x8b,0x02,0xa2
        .byte 0xb5,0x12,0x9c,0xd1,0xde,0x16,0x4e,0xb9,0xcb,0xd0,0x83,0xe8,0xa2,0x50,0x3c,0x4e

.balign 16
table:                                  # name, routine, wanted status, condition
    .macro ENTRY name, routine, want, cond=0
    .pushsection .rodata.names
.Lname\@: .asciz "\name"
    .popsection
    .long .Lname\@ - table, \routine - table, \want, \cond
    .endm
    .macro GROUP name
    .pushsection .rodata.names
.Lname\@: .asciz "\name"
    .popsection
    .long .Lname\@ - table, 0, 0, 0
    .endm
    GROUP "Memory"
    ENTRY "code on the stack does not run", m_stack_exec, PF
    ENTRY "code in allocated memory does not run", m_heap_exec, PF
    ENTRY "code in the data segment does not run", m_data_exec, PF
    ENTRY "read-only data does not run", m_rodata_exec, PF
    ENTRY "program code cannot be changed", m_text_write, PF
    ENTRY "read-only data cannot be changed", m_rodata_write, PF
    ENTRY "address 0 is not mapped", m_null, PF
    ENTRY "a call to address 0 stops the program", m_null_call, PF
    ENTRY "the stack ends in a guard page", m_overflow, PF
    ENTRY "allocations end in a guard page", m_heap_gap, PF
    ENTRY "kernel memory cannot be read", m_kernel_read, PF
    ENTRY "kernel memory cannot be written", m_kernel_write, PF
    ENTRY "kernel code cannot be called", m_kernel_call, PF
    ENTRY "new memory holds no old data", m_zeroed, 0
    ENTRY "code, stack and heap move on every start", m_aslr, 0
    GROUP "Processor"
    ENTRY "interrupts cannot be switched off", p_cli, GP
    ENTRY "I/O ports are out of reach", p_port, GP
    ENTRY "control registers are out of reach", p_cr3, GP
    ENTRY "model specific registers are out of reach", p_msr, GP
    ENTRY "hardware interrupts cannot be faked", p_int, GP
    ENTRY "no cycle counter for timing attacks", p_tsc, GP
    ENTRY "descriptor tables do not leak kernel addresses", p_sgdt, GP, IF_UMIP
    ENTRY "x87 state cannot leak between programs", p_fpu, NM
    ENTRY "SSE state cannot leak between programs", p_sse, UD
    GROUP "System calls"
    ENTRY "kernel addresses are refused", s_kernel, 0
    ENTRY "ranges that leave user memory are refused", s_range, 0
    ENTRY "results are not written to read-only memory", s_readonly, 0
    ENTRY "unknown numbers are refused", s_number, 0
    ENTRY "hostile processor flags are neutralised", s_flags, 0
    ENTRY "30000 random calls do no harm", s_fuzz, 0
    GROUP "Privileges"
    ENTRY "capabilities given up never return", v_pledge, 0
    ENTRY "children inherit the limits", v_inherit, 0
    ENTRY "set-uid programs gain nothing in a sandbox", v_setuid, 0, IF_USER
    ENTRY "/bin cannot be changed by anyone", v_bin, 0
    ENTRY "init cannot be killed", v_init, 0
    ENTRY "password hashes are unreadable", v_shadow, 0, IF_USER
    ENTRY "system files are read-only", v_etc, 0, IF_USER
    ENTRY "users cannot become root", v_root, 0, IF_USER
    ENTRY "administration needs the capability", v_admin, 0, IF_USER
    GROUP "Debugger"
    ENTRY "only children started for it can be debugged", d_child, 0
    ENTRY "no program can be sent into the kernel", d_regs, 0
    ENTRY "kernel memory cannot be read or written", d_memory, 0
    ENTRY "set-uid programs gain nothing under a debugger", d_setuid, 0, IF_USER
    ENTRY "20000 random orders do no harm", d_fuzz, 0
    GROUP "Cryptography"
    ENTRY "SHA-256 (FIPS 180-4 vector)", c_sha, 0
    ENTRY "HMAC-SHA256 (RFC 4231 vector)", c_hmac, 0
    ENTRY "PBKDF2-HMAC-SHA256", c_kdf, 0
    ENTRY "ChaCha20 (RFC 8439 vector)", c_chacha, 0
    ENTRY "random numbers are balanced and fresh", c_random, 0
    .long 0
