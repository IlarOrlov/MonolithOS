# Processes: scheduler, sleep/wakeup, program loading, exit and wait.
.include "defs.inc"

ZERO tasks, NTASK*T_SIZEOF
ZERO current, 8
ZERO need_resched, 8
ZERO next_pid, 8
ZERO switches, 8
ZERO arg_buf, 4096                      # staging area for spawn arguments
ZERO arg_off, (ARG_MAX+1)*8
ZERO arg_count, 8
ZERO arg_used, 8
ZERO exec_hdr, 1024
ZERO exec_ptr, 8                        # initrd image, or 0
ZERO exec_ino, 8
ZERO exec_size, 8
ZERO spawn_path, 512

FN task_init
    lea tasks(%rip), %rax               # slot 0: the boot context, asleep
    mov %rax, current(%rip)
    movl $TS_SLEEP, T_STATE(%rax)
    mov kernel_pml4(%rip), %rcx
    mov %rcx, T_CR3(%rax)
    movl $CAP_ALL, T_CAPS(%rax)
    movb $'/', T_CWD(%rax)
    movl $0x656c6469, T_NAME(%rax)      # "idle"
    movq $1, next_pid(%rip)
    mov $1, %edi                        # force the kstack PML4 entry to exist
    jmp kstack_get

# kstack_get(edi slot) -> rax top of a guarded 16 KiB kernel stack, 0 on OOM
kstack_get:
    push %rbx
    push %r12
    movabs $KSTACKS+0x8000, %rbx
    mov %edi, %eax
    shl $15, %rax
    add %rax, %rbx
    mov $4, %r12d
1:  call palloc
    test %rax, %rax
    jz 3f
    movabs $PTE_NX|PTE_G|PTE_W|PTE_P, %rdx
    or %rax, %rdx
    push %rax
    mov %r12, %rsi
    shl $12, %rsi
    neg %rsi
    add %rbx, %rsi
    mov kernel_pml4(%rip), %rdi
    call map_page
    pop %rdi
    test %rax, %rax
    jz 2f
    call pfree                          # already mapped by an earlier task
2:  dec %r12d
    jnz 1b
    mov %rbx, %rax
3:  pop %r12
    pop %rbx
    ret

# schedule(): switch to the next runnable task, idling when there is none.
FN schedule
    ENTER
    mov current(%rip), %rbx
    mov %rsp, T_KRSP(%rbx)
1:  lea tasks(%rip), %rcx
    mov %rbx, %rax
    mov $NTASK, %edx
2:  add $T_SIZEOF, %rax
    lea NTASK*T_SIZEOF(%rcx), %rsi
    cmp %rsi, %rax
    cmovae %rcx, %rax
    cmpl $TS_RUN, T_STATE(%rax)
    je 3f
    dec %edx
    jnz 2b
    call net_loopback
    test %eax, %eax
    jnz 1b
    sti                                 # nothing to do: sleep until an IRQ
    hlt
    cli
    jmp 1b
3:  cmp %rbx, %rax
    je 4f
    incq switches(%rip)
    mov %rax, current(%rip)
    mov T_KTOP(%rax), %rcx
    mov %rcx, kstack_cur(%rip)
    mov %rcx, tss+4(%rip)
    mov T_CR3(%rax), %rcx
    mov %rcx, %cr3
    mov T_KRSP(%rax), %rsp
4:  LEAVE
    ret

# interrupted() -> rax current task, CF when it must not go on waiting: it was
# killed, or its debugger wants it.  A write is finished even then, because it
# could not be made again without sending something twice.
interrupted:
    CUR %rax
    cmpl $0, T_KILLED(%rax)             # clears CF
    je 1f
    testl $TK_KILL, T_KILLED(%rax)
    jnz 2f
    mov T_KTOP(%rax), %rcx
    cmpq $SYS_WRITE, TF_RAX-TF_SIZEOF(%rcx)
    je 1f
2:  stc
1:  ret

# sleep_on(rdi channel, rsi timeout in ticks or 0)
#   -> 0 woken, -ETIMEDOUT, -EINTR when interrupted
FN sleep_on
    call interrupted
    jc 2f
    mov %rdi, T_WCHAN(%rax)
    movl $0, T_TIMEDOUT(%rax)
    movq $0, T_WAKE(%rax)
    test %rsi, %rsi
    jz 1f
    add ticks(%rip), %rsi
    mov %rsi, T_WAKE(%rax)
1:  movl $TS_SLEEP, T_STATE(%rax)
    call schedule
    call interrupted
    jc 2f
    cmpl $0, T_TIMEDOUT(%rax)
    jne 3f
    xor %eax, %eax
    ret
2:  mov $-EINTR, %rax
    ret
3:  mov $-ETIMEDOUT, %rax
    ret

# wakeup(rdi channel)
FN wakeup
    lea tasks(%rip), %rax
    mov $NTASK, %ecx
1:  cmpl $TS_SLEEP, T_STATE(%rax)
    jne 2f
    cmp %rdi, T_WCHAN(%rax)
    jne 2f
    test %rdi, %rdi
    jz 2f
    movl $TS_RUN, T_STATE(%rax)
    movb $1, need_resched(%rip)
2:  add $T_SIZEOF, %rax
    dec %ecx
    jnz 1b
    ret

FN wake_sleepers
    lea tasks(%rip), %rax
    mov $NTASK, %ecx
    mov ticks(%rip), %rdx
1:  cmpl $TS_SLEEP, T_STATE(%rax)
    jne 2f
    mov T_WAKE(%rax), %rsi
    test %rsi, %rsi
    jz 2f
    cmp %rdx, %rsi
    ja 2f
    movl $1, T_TIMEDOUT(%rax)
    movl $TS_RUN, T_STATE(%rax)
2:  add $T_SIZEOF, %rax
    dec %ecx
    jnz 1b
    ret

FN count_tasks
    lea tasks+T_SIZEOF(%rip), %rdx
    mov $NTASK-1, %ecx
    xor %eax, %eax
1:  cmpl $TS_FREE, T_STATE(%rdx)
    je 2f
    inc %eax
2:  add $T_SIZEOF, %rdx
    dec %ecx
    jnz 1b
    ret

# kill_task(rdi task): takes effect at its next return to ring 3
kill_task:
    mov $TK_KILL, %esi
signal_task:                            # esi TK_*
    or %esi, T_KILLED(%rdi)
    cmpl $TS_SLEEP, T_STATE(%rdi)
    jne 1f
    movl $TS_RUN, T_STATE(%rdi)
1:  ret

# foreground(rdi task) -> eax 1 when the terminal is its to use: it belongs to
# the present login, and neither it nor any of its ancestors has been put into
# the background or was left behind by its parent.
FN foreground
    mov tty_session(%rip), %eax
    cmp T_SESSION(%rdi), %eax
    jne 3f
1:  testl $TFL_BG, T_FLAGS(%rdi)
    jnz 3f
    mov T_PPID(%rdi), %edi
    cmp $1, %edi
    jbe 2f
    call find_task
    mov %rax, %rdi
    test %rax, %rax
    jnz 1b
2:  mov $1, %eax
    ret
3:  xor %eax, %eax
    ret

# ^C: end every foreground process that is not shielded; stop it when it has a
# debugger
FN kill_foreground
    push %rbx
    push %rbp
    lea tasks+T_SIZEOF(%rip), %rbx
    mov $NTASK-1, %ebp
.Leach:
    mov T_STATE(%rbx), %eax
    dec %eax
    cmp $1, %eax                        # running or sleeping
    ja 2f
    testl $TFL_SHIELD, T_FLAGS(%rbx)
    jnz 2f
    cmpl $1, T_PID(%rbx)
    je 2f
    mov %rbx, %rdi
    call foreground
    test %eax, %eax
    jz 2f
    mov %rbx, %rdi
    mov $TK_KILL, %esi
    testl $TFL_DEBUG, T_FLAGS(%rbx)
    jz 1f
    cmpl $0, T_DSTOP(%rbx)              # its debugger has it already
    jne 2f
    mov $TK_BREAK, %esi
1:  call signal_task
2:  add $T_SIZEOF, %rbx
    dec %ebp
    jnz .Leach
    pop %rbp
    pop %rbx
    ret

# find_task(edi pid) -> rax task or 0
FN find_task
    lea tasks+T_SIZEOF(%rip), %rax
    mov $NTASK-1, %ecx
1:  cmpl $TS_FREE, T_STATE(%rax)
    je 2f
    cmp %edi, T_PID(%rax)
    je 3f
2:  add $T_SIZEOF, %rax
    dec %ecx
    jnz 1b
    xor %eax, %eax
3:  ret

FN sys_kill
    push %rbx
    call find_task
    mov %rax, %rbx
    mov $-ESRCH, %rax
    test %rbx, %rbx
    jz 9f
    cmpl $1, T_PID(%rbx)                # init is untouchable
    je 8f
    CUR %rdx
    mov T_EUID(%rdx), %ecx
    test %ecx, %ecx
    jnz 1f
    testl $CAP_ADMIN, T_CAPS(%rdx)
    jnz 2f
1:  cmp T_UID(%rbx), %ecx
    jne 8f
    mov T_CAPS(%rbx), %esi              # a sandboxed task may not kill
    mov T_CAPS(%rdx), %ecx              # anything with more power than it has
    not %ecx
    test %ecx, %esi
    jnz 8f
2:  mov %rbx, %rdi
    call kill_task
    xor %eax, %eax
    jmp 9f
8:  mov $-EPERM, %rax
9:  pop %rbx
    ret

FN sys_getpid
    CUR %rax
    mov T_PID(%rax), %eax
    ret
FN sys_yield
    call schedule
    xor %eax, %eax
    ret
FN sys_sleep
    mov %rdi, %rax
    mov $360000000, %ecx
    cmp %rcx, %rax
    cmova %rcx, %rax
    add $1000/HZ-1, %rax
    xor %edx, %edx
    mov $1000/HZ, %ecx
    div %rcx
    mov %rax, %rsi
    test %rsi, %rsi
    jz sys_yield
    inc %rsi                            # the current tick is partly over
    CUR %rdi
    add $T_WAKE, %rdi                   # a channel nobody signals
    call sleep_on
    cmp $-ETIMEDOUT, %rax
    jne 1f
    xor %eax, %eax
1:  ret

FN sys_shield
    CUR %rax
    andl $~TFL_SHIELD, T_FLAGS(%rax)
    test %edi, %edi
    jz 1f
    orl $TFL_SHIELD, T_FLAGS(%rax)
1:  xor %eax, %eax
    ret

# sys_setuid(edi uid): root only, permanent.  Leaving root drops CAP_ADMIN
# and CAP_RAW as well.
FN sys_setuid
    CUR %rdx
    mov $-EPERM, %rax
    cmpl $0, T_EUID(%rdx)
    jne 1f
    mov %edi, T_UID(%rdx)
    mov %edi, T_EUID(%rdx)
    xor %eax, %eax
    test %edi, %edi
    jz 1f
    andl $~(CAP_ADMIN|CAP_RAW), T_CAPS(%rdx)
1:  ret

FN sys_getuid                           # uid | euid << 32
    CUR %rdx
    mov T_EUID(%rdx), %eax
    shl $32, %rax
    mov T_UID(%rdx), %ecx
    or %rcx, %rax
    ret

FN sys_pledge                           # keep only the given capabilities
    CUR %rdx
    and %edi, T_CAPS(%rdx)
    mov T_CAPS(%rdx), %eax
    ret

# sys_alloc(rdi bytes) -> zeroed RW memory, no-execute, guard gap after it
FN sys_alloc
    push %rbx
    push %r12
    push %r13
    push %r14
    CUR %rbx
    lea -1(%rdi), %rax
    cmp $MAX_USER_PAGES*4096, %rax
    jae 8f
    lea 4095(%rdi), %r12
    shr $12, %r12
    mov T_HEAP(%rbx), %r13
    mov %r13, %r14
1:  mov %rbx, %rdi
    mov %r14, %rsi
    movabs $PTE_NX|PTE_W, %rdx
    call user_page
    test %rax, %rax
    jz 7f
    add $4096, %r14
    dec %r12
    jnz 1b
    mov %r13, %rax
    jmp 6f
7:  mov $-ENOMEM, %rax
6:  add $4096, %r14
    mov %r14, T_HEAP(%rbx)
    jmp 9f
8:  mov $-EINVAL, %rax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

# --- program loading ---------------------------------------------------------

# exec_read(rdi offset, rsi kernel buf, rdx len) -> CF on short read
exec_read:
    lea (%rdi,%rdx), %rax
    cmp exec_size(%rip), %rax
    ja 2f
    mov exec_ptr(%rip), %rcx
    test %rcx, %rcx
    jz 1f
    xchg %rsi, %rdi
    add %rcx, %rsi
    mov %rdx, %rcx
    rep movsb
    clc
    ret
1:  push %rdx
    mov %rdx, %rcx                      # fs_read(ino, off, buf, len)
    mov %rsi, %rdx
    mov %rdi, %rsi
    mov exec_ino(%rip), %edi
    call fs_read
    pop %rdx
    cmp %rdx, %rax
    jne 2f
    clc
    ret
2:  stc
    ret

# load_elf(rdi task, rsi base) -> entry point or -errno
# Accepts static position-independent x86-64 images only and refuses any
# segment that is both writable and executable.
load_elf:
    ENTER
    sub $24, %rsp
    mov %rdi, %rbx
    mov %rsi, %rbp
    mov exec_size(%rip), %rdx
    cmp $64, %rdx
    jb .Lbad
    cmp $1024, %rdx
    jbe 1f
    mov $1024, %edx
1:  mov %rdx, 16(%rsp)
    xor %edi, %edi
    lea exec_hdr(%rip), %rsi
    call exec_read
    jc .Lbad
    lea exec_hdr(%rip), %r12
    cmpl $0x464c457f, (%r12)
    jne .Lbad
    cmpw $0x0102, 4(%r12)               # 64-bit, little endian
    jne .Lbad
    cmpl $0x003e0003, 16(%r12)          # ET_DYN, x86-64
    jne .Lbad
    cmpw $56, 54(%r12)
    jne .Lbad
    movzwl 56(%r12), %r13d              # program headers
    cmp $12, %r13d
    ja .Lbad
    mov 32(%r12), %rax
    cmp $1024, %rax
    ja .Lbad
    imul $56, %r13d, %ecx
    add %rax, %rcx
    cmp 16(%rsp), %rcx
    ja .Lbad
    add %rax, %r12
.Lphdr:
    test %r13d, %r13d
    jz .Lloaded
    cmpl $1, (%r12)
    jne .Lnextph
    mov 4(%r12), %ecx
    and $3, %ecx
    cmp $3, %ecx                        # W+X
    je .Lbad
    mov 16(%r12), %r14                  # vaddr
    mov 40(%r12), %rax                  # memsz
    mov $0x4000000, %ecx
    cmp %rcx, %r14
    ja .Lbad
    cmp %rcx, %rax
    ja .Lbad
    cmp %rax, 32(%r12)                  # filesz <= memsz
    ja .Lbad
    cmpq $0, 32(%r12)                   # nothing to read: any offset will do
    je 11f
    mov exec_size(%rip), %rcx
    cmp %rcx, 8(%r12)
    ja .Lbad
11: test %rax, %rax
    jz .Lnextph
    add %r14, %rax
    mov %rax, (%rsp)                    # end of segment
    mov %r14, %r15
    and $~4095, %r15                    # page cursor
.Lpage:
    cmp (%rsp), %r15
    jae .Lnextph
    xor %edx, %edx
    testl $1, 4(%r12)
    jnz 2f
    bts $63, %rdx
2:  testl $2, 4(%r12)
    jz 3f
    or $PTE_W, %rdx
3:  mov %rbx, %rdi
    lea (%r15,%rbp), %rsi
    call user_page
    test %rax, %rax
    jz .Lnomem
    movabs $PHYSMAP, %rcx
    add %rcx, %rax
    mov %rax, 8(%rsp)
    # file bytes covering [max(page, vaddr), min(page+4096, vaddr+filesz))
    mov %r15, %rcx
    cmp %r14, %rcx
    cmovb %r14, %rcx
    lea 4096(%r15), %rdx
    mov 32(%r12), %rax
    add %r14, %rax
    cmp %rax, %rdx
    cmova %rax, %rdx
    sub %rcx, %rdx
    jbe 4f
    mov %rcx, %rdi
    sub %r14, %rdi
    add 8(%r12), %rdi
    mov %rcx, %rsi
    and $4095, %esi
    add 8(%rsp), %rsi
    call exec_read
    jc .Lbad
4:  add $4096, %r15
    jmp .Lpage
.Lnextph:
    add $56, %r12
    dec %r13d
    jmp .Lphdr
.Lloaded:
    mov exec_hdr+24(%rip), %rax
    cmp $0x4000000, %rax
    ja .Lbad
    add %rbp, %rax
    jmp .Lelf_out
.Lnomem:
    mov $-ENOMEM, %rax
    jmp .Lelf_out
.Lbad:
    mov $-ENOEXEC, %rax
.Lelf_out:
    add $24, %rsp
    LEAVE
    ret

# rand_page() -> rax random page-aligned offset below 2^40
rand_page:
    call rng_u64
    shr $36, %rax
    shl $12, %rax
    ret

# find_program(r12d spawn flags): spawn_path -> exec_*; rax 0/-errno, edx set-uid
# flag
find_program:
    movq $0, exec_ptr(%rip)
    lea spawn_path(%rip), %rdi
    call initrd_find
    test %rax, %rax
    jz 1f
    mov IR_PTR(%rax), %rcx
    mov %rcx, exec_ptr(%rip)
    mov IR_SIZE(%rax), %rcx
    mov %rcx, exec_size(%rip)
    mov IR_FLAGS(%rax), %edx
    and $1, %edx
    xor %eax, %eax
    ret
1:  lea spawn_path(%rip), %rdi
    call fs_lookup
    test %rax, %rax
    js 3f
    mov %rax, exec_ino(%rip)
    mov %eax, %edi
    mov $1, %esi                        # execute permission
    test $SP_DEBUG, %r12d
    jz 2f
    mov $5, %esi                        # a debugger shows what is in the file
2:  call fs_access
    test %rax, %rax
    js 3f
    mov exec_ino(%rip), %edi
    call fs_file_size
    test %rax, %rax
    js 3f
    mov %rax, exec_size(%rip)
    xor %eax, %eax
    xor %edx, %edx
3:  ret

# do_spawn(edi flags, esi capability mask, rdx -> 3 file object pointers)
# Program and arguments are staged in spawn_path / arg_*.  -> pid or -errno
do_spawn:
    ENTER
    sub $24, %rsp
    mov %edi, %r12d
    mov %esi, %r13d
    mov %rdx, %r14
    call find_program
    test %rax, %rax
    js .Lsp_out
    mov %edx, 8(%rsp)

    lea tasks+T_SIZEOF(%rip), %rbx      # free slot; keep four for root
    mov $1, %ebp
1:  cmpl $TS_FREE, T_STATE(%rbx)
    je 2f
    add $T_SIZEOF, %rbx
    inc %ebp
    cmp $NTASK, %ebp
    jb 1b
.Lagain:
    mov $-EAGAIN, %rax
    jmp .Lsp_out
2:  mov current(%rip), %r15
    cmpl $0, T_EUID(%r15)
    je 3f
    call count_tasks
    cmp $NTASK-5, %eax
    jae .Lagain
3:  mov %rbx, %rdi
    xor %eax, %eax
    mov $T_SIZEOF/8, %ecx
    rep stosq
    mov %ebp, %edi
    call kstack_get
    test %rax, %rax
    jz .Lsp_nomem
    mov %rax, T_KTOP(%rbx)
    call vm_new
    test %rax, %rax
    jz .Lsp_nomem
    mov %rax, T_CR3(%rbx)

    call rand_page                      # ASLR: image, heap, stack
    movabs $0x550000000000, %rsi
    add %rax, %rsi
    mov %rbx, %rdi
    call load_elf
    test %rax, %rax
    js .Lsp_fail
    mov %rax, (%rsp)                    # entry
    call rand_page
    movabs $0x200000000000, %rcx
    add %rcx, %rax
    mov %rax, T_HEAP(%rbx)
    call rand_page
    movabs $0x7ff000000000, %rbp
    shr $4, %rax
    and $~4095, %rax
    sub %rax, %rbp                      # stack top
    mov $1, %r8d
4:  push %r8
    mov %r8, %rsi
    shl $12, %rsi
    neg %rsi
    add %rbp, %rsi
    mov %rbx, %rdi
    movabs $PTE_NX|PTE_W, %rdx
    call user_page
    pop %r8
    test %rax, %rax
    jz .Lsp_nomem2
    cmp $2, %r8d                        # arguments go in the top two pages
    ja 5f
    push %rax
5:  inc %r8d
    cmp $USTACK_PAGES, %r8d
    jbe 4b
    pop %r10                            # page 2 (vector)
    pop %r11                            # page 1 (strings)
    movabs $PHYSMAP, %rax
    add %rax, %r10
    add %rax, %r11
    lea arg_buf(%rip), %rsi
    mov %r11, %rdi
    mov arg_used(%rip), %rcx
    rep movsb
    lea arg_off(%rip), %rsi
    mov arg_count(%rip), %rcx
    lea 2048(%r10), %rdi
    lea -4096(%rbp), %rdx               # user address of the strings
6:  test %rcx, %rcx
    jz 7f
    lodsq
    add %rdx, %rax
    stosq
    dec %rcx
    jmp 6b
7:
    mov T_KTOP(%rbx), %rdi              # initial trap frame
    sub $TF_SIZEOF, %rdi
    mov %rdi, %rdx
    xor %eax, %eax
    mov $TF_SIZEOF/8, %ecx
    rep stosq
    mov (%rsp), %rax
    mov %rax, TF_RIP(%rdx)
    movq $SEL_UCODE, TF_CS(%rdx)
    movq $SEL_UDATA, TF_SS(%rdx)
    movq $0x202, TF_FLAGS(%rdx)
    lea -4096-2048(%rbp), %rax
    mov %rax, TF_RSP(%rdx)
    mov %rax, TF_RSI(%rdx)
    mov arg_count(%rip), %rax
    mov %rax, TF_RDI(%rdx)
    lea trap_return(%rip), %rax
    mov %rax, -8(%rdx)
    movq $0, -16(%rdx)
    lea -56(%rdx), %rax
    mov %rax, T_KRSP(%rbx)

    mov next_pid(%rip), %rax
    incq next_pid(%rip)
    mov %eax, T_PID(%rbx)
    mov T_PID(%r15), %eax
    mov %eax, T_PPID(%rbx)
    mov T_SESSION(%r15), %eax
    mov %eax, T_SESSION(%rbx)
    mov T_CAPS(%r15), %ecx
    mov T_UID(%r15), %eax
    mov %eax, T_UID(%rbx)
    mov T_EUID(%r15), %edx
    cmpl $0, 8(%rsp)                    # set-uid program?
    je 9f
    mov %ecx, %esi
    and $CAP_ALL&~(CAP_ADMIN|CAP_RAW), %esi
    cmp $CAP_ALL&~(CAP_ADMIN|CAP_RAW), %esi
    jne 9f                              # never elevate out of a sandbox
    testl $TFL_TRACE, T_FLAGS(%r15)
    jnz 9f
    test $SP_TRACE|SP_DEBUG, %r12d
    jnz 9f
    cmp $CAP_ALL, %r13d
    jne 9f
    xor %edx, %edx
    mov $CAP_ALL, %ecx
9:  mov %edx, T_EUID(%rbx)
    and %r13d, %ecx
    mov %ecx, T_CAPS(%rbx)
    and $SP_BG|SP_TRACE|SP_QUIET|SP_DEBUG, %r12d    # equal to the TFL_ bits
    mov T_FLAGS(%r15), %eax
    and $TFL_BG|TFL_TRACE, %eax
    or %r12d, %eax
    mov %eax, T_FLAGS(%rbx)
    mov T_TRACE(%r15), %rax             # descendants are traced as well
    test $SP_TRACE, %r12d
    jz 13f
    mov T_FDS+16(%r15), %rax            # the tracer's error output
13: mov %rax, T_TRACE(%rbx)
    test %rax, %rax
    jz 14f
    incl F_REFS(%rax)
14: lea T_CWD(%r15), %rsi
    lea T_CWD(%rbx), %rdi
    mov $CWD_MAX/8, %ecx
    rep movsq

    xor %ecx, %ecx                      # inherit exactly three descriptors
10: mov (%r14,%rcx,8), %rax
    mov %rax, T_FDS(%rbx,%rcx,8)
    test %rax, %rax
    jz 11f
    incl F_REFS(%rax)
11: inc %ecx
    cmp $3, %ecx
    jb 10b

    lea spawn_path(%rip), %rsi          # name = last path component
    mov %rsi, %rax
12: movzbl (%rax), %ecx
    inc %rax
    cmp $'/', %cl
    cmove %rax, %rsi
    test %cl, %cl
    jnz 12b
    lea T_NAME(%rbx), %rdi
    mov $32, %edx
    call strlcpy
    movl $TS_RUN, T_STATE(%rbx)
    test $SP_DEBUG, %r12d
    jz 15f
    movl $TS_SLEEP, T_STATE(%rbx)       # as if after a single step
    movl $1+1, T_DSTOP(%rbx)
    lea T_DSTOP(%rbx), %rax
    mov %rax, T_WCHAN(%rbx)
15: mov T_PID(%rbx), %eax
    jmp .Lsp_out
.Lsp_nomem2:
    cmp $3, %r8d                        # drop saved argument pages
    jb 13f
    add $16, %rsp
    jmp .Lsp_nomem
13: cmp $2, %r8d
    jne .Lsp_nomem
    add $8, %rsp
.Lsp_nomem:
    mov $-ENOMEM, %rax
.Lsp_fail:
    push %rax
    mov T_CR3(%rbx), %rdi
    test %rdi, %rdi
    jz 14f
    call vm_free
14: movl $TS_FREE, T_STATE(%rbx)
    pop %rax
.Lsp_out:
    add $24, %rsp
    LEAVE
    ret

FN start_init
    sub $24, %rsp
    lea spawn_path(%rip), %rdi
    STR %rsi, "/bin/init"
    mov $64, %edx
    call strlcpy
    movl $0x74696e69, arg_buf(%rip)
    movb $0, arg_buf+4(%rip)
    movq $0, arg_off(%rip)
    movq $1, arg_count(%rip)
    movq $5, arg_used(%rip)
    mov $FT_TTY, %edi
    call file_new
    mov %rax, (%rsp)
    mov %rax, 8(%rsp)
    mov %rax, 16(%rsp)
    xor %edi, %edi
    mov $CAP_ALL, %esi
    mov %rsp, %rdx
    call do_spawn
    add $24, %rsp
    test %rax, %rax
    js 1f
    ret
1:  STR %rdi, "cannot start /bin/init"
    call panic

# sys_spawn(rdi path, rsi argv, rdx int fds[3] or 0, ecx flags, r8d caps)
FN sys_spawn
    ENTER
    sub $40, %rsp
    mov %rsi, %rbx
    mov %rdx, %rbp
    mov %ecx, %r12d
    mov %r8d, %r13d
    lea spawn_path(%rip), %rsi
    call user_path
    test %rax, %rax
    js 9f
    xor %r14d, %r14d                    # argc
    xor %r15d, %r15d                    # bytes used
    test %rbx, %rbx
    jz 3f
1:  mov %rsp, %rdi
    lea (%rbx,%r14,8), %rsi
    mov $8, %edx
    call copy_from_user
    test %rax, %rax
    js 9f
    mov (%rsp), %rsi
    test %rsi, %rsi
    jz 3f
    cmp $ARG_MAX, %r14d
    jae 8f
    lea arg_off(%rip), %rax
    mov %r15, (%rax,%r14,8)
    lea arg_buf(%rip), %rdi
    add %r15, %rdi
    mov $4096, %edx
    sub %r15, %rdx
    jz 8f
    call str_from_user
    test %rax, %rax
    js 9f
    lea 1(%r15,%rax), %r15
    inc %r14d
    jmp 1b
3:  mov %r14, arg_count(%rip)
    mov %r15, arg_used(%rip)
    movabs $0x0000000100000000, %rax    # default fds 0, 1, 2
    mov %rax, (%rsp)
    movl $2, 8(%rsp)
    test %rbp, %rbp
    jz 4f
    mov %rsp, %rdi
    mov %rbp, %rsi
    mov $12, %edx
    call copy_from_user
    test %rax, %rax
    js 9f
4:  xor %ebx, %ebx
5:  mov (%rsp,%rbx,4), %edi
    xor %eax, %eax
    cmp $-1, %edi                       # -1: leave closed
    je 6f
    call fd_get
    test %rax, %rax
    jnz 6f
    cmp %ebx, (%rsp,%rbx,4)             # what is closed here stays closed in
    jne 7f                              # the child
6:  mov %rax, 16(%rsp,%rbx,8)
    inc %ebx
    cmp $3, %ebx
    jb 5b
    mov %r12d, %edi
    mov %r13d, %esi
    lea 16(%rsp), %rdx
    call do_spawn
    jmp 9f
7:  mov $-EBADF, %rax
    jmp 9f
8:  mov $-E2BIG, %rax
9:  add $40, %rsp
    LEAVE
    ret

# --- exit and wait -----------------------------------------------------------

FN sys_exit
    and $0xff, %edi
    jmp do_exit
FN do_exit
    mov current(%rip), %rbx
    mov %edi, T_EXIT(%rbx)
    cmpl $1, T_PID(%rbx)
    jne 1f
    STR %rdi, "init exited"
    call panic
1:  xor %ebp, %ebp
2:  mov T_FDS(%rbx,%rbp,8), %rdi
    test %rdi, %rdi
    jz 3f
    movq $0, T_FDS(%rbx,%rbp,8)
    call file_put
3:  inc %ebp
    cmp $NFD, %ebp
    jb 2b
    mov T_TRACE(%rbx), %rdi
    test %rdi, %rdi
    jz 4f
    movq $0, T_TRACE(%rbx)
    call file_put
4:  mov T_CR3(%rbx), %rdi
    mov kernel_pml4(%rip), %rax
    mov %rax, T_CR3(%rbx)
    mov %rax, %cr3
    call vm_free
    movl $0, T_PAGES(%rbx)

    lea tasks+T_SIZEOF(%rip), %rax      # hand children to init, and the
                                        # terminal back to whoever waits for us
    mov $NTASK-1, %ecx
    mov T_PID(%rbx), %edx
4:  cmpl $TS_FREE, T_STATE(%rax)
    je 5f
    cmp %edx, T_PPID(%rax)
    jne 5f
    movl $1, T_PPID(%rax)
    orl $TFL_BG, T_FLAGS(%rax)
    testl $TFL_DEBUG, T_FLAGS(%rax)     # nobody could let it go on
    jz 5f
    mov %rax, %rdi
    call kill_task
5:  add $T_SIZEOF, %rax
    dec %ecx
    jnz 4b
    movl $TS_ZOMBIE, T_STATE(%rbx)
    mov T_PPID(%rbx), %edi
    call find_task
    mov %rax, %rdi
    call wakeup
    mov $1, %edi                        # init may have inherited zombies
    call find_task
    mov %rax, %rdi
    call wakeup
    jmp schedule                        # this stack is never resumed

# sys_wait(rdi pid or -1, rsi user status or 0, edx nohang) -> pid
FN sys_wait
    ENTER
    mov %rdi, %rbp
    mov %rsi, %r12
    mov %edx, %r13d
1:  lea tasks+T_SIZEOF(%rip), %rbx
    mov $NTASK-1, %ecx
    xor %r14d, %r14d
    CUR %rax
    mov T_PID(%rax), %r15d
2:  cmpl $TS_FREE, T_STATE(%rbx)
    je 3f
    cmp %r15d, T_PPID(%rbx)
    jne 3f
    cmp $-1, %rbp
    je 21f
    cmp %ebp, T_PID(%rbx)
    jne 3f
21: inc %r14d
    cmpl $TS_ZOMBIE, T_STATE(%rbx)
    je 5f
3:  add $T_SIZEOF, %rbx
    dec %ecx
    jnz 2b
    mov $-ECHILD, %rax
    test %r14d, %r14d
    jz 9f
    xor %eax, %eax
    test %r13d, %r13d
    jnz 9f
    CUR %rdi
    xor %esi, %esi
    call sleep_on
    test %rax, %rax
    jz 1b
    jmp 9f
5:  movl $TS_FREE, T_STATE(%rbx)
    mov T_PID(%rbx), %eax
    test %r12, %r12
    jz 9f
    mov %r12, %rdi
    lea T_EXIT(%rbx), %rsi
    mov $4, %edx
    call copy_to_user
    test %rax, %rax
    jnz 9f
    mov T_PID(%rbx), %eax
9:  LEAVE
    ret

# sys_proclist(rdi slot index, rsi user buf) -> next index, 0 at end
FN sys_proclist
    push %rbx
    push %r12
    sub $PI_SIZEOF, %rsp
    mov %rsi, %r12
    lea 1(%rdi), %rax
    cmp $NTASK, %rax
    ja 8f
    mov %edi, %ebx
1:  inc %ebx
    cmp $NTASK, %ebx
    jae 8f
    mov %ebx, %eax
    shl $T_SHIFT, %rax
    lea tasks(%rip), %rdx
    add %rax, %rdx
    cmpl $TS_FREE, T_STATE(%rdx)
    je 1b
    mov T_PID(%rdx), %eax
    mov %eax, PI_PID(%rsp)
    mov T_PPID(%rdx), %eax
    mov %eax, PI_PPID(%rsp)
    mov T_UID(%rdx), %eax
    mov %eax, PI_UID(%rsp)
    mov T_STATE(%rdx), %eax
    mov %eax, PI_STATE(%rsp)
    mov T_CAPS(%rdx), %eax
    mov %eax, PI_CAPS(%rsp)
    mov T_PAGES(%rdx), %eax
    mov %eax, PI_PAGES(%rsp)
    mov T_TICKS(%rdx), %rax
    mov %rax, PI_TICKS(%rsp)
    lea T_NAME(%rdx), %rsi
    lea PI_NAME(%rsp), %rdi
    mov $4, %ecx
    rep movsq
    movq $0, PI_NAME+32(%rsp)
    mov %r12, %rdi
    mov %rsp, %rsi
    mov $PI_SIZEOF, %edx
    call copy_to_user
    test %rax, %rax
    jnz 9f
    mov %ebx, %eax
    jmp 9f
8:  xor %eax, %eax
9:  add $PI_SIZEOF, %rsp
    pop %r12
    pop %rbx
    ret

FN sys_sysinfo
    push %rbx
    sub $SI_SIZEOF, %rsp
    mov %rdi, %rbx
    mov mem_total(%rip), %rax
    mov %rax, SI_MEMTOTAL(%rsp)
    mov mem_free(%rip), %rax
    mov %rax, SI_MEMFREE(%rsp)
    call count_tasks
    mov %rax, SI_TASKS(%rsp)
    call sys_uptime
    mov %rax, SI_UPMS(%rsp)
    mov idle_ticks(%rip), %rax
    mov %rax, SI_IDLE(%rsp)
    mov fs_blocks(%rip), %rax
    mov %rax, SI_FSTOTAL(%rsp)
    mov fs_free(%rip), %rax
    mov %rax, SI_FSFREE(%rsp)
    mov cpu_flags(%rip), %rax
    mov %rax, SI_FLAGS(%rsp)
    lea cpu_brand(%rip), %rsi
    lea SI_CPU(%rsp), %rdi
    mov $6, %ecx
    rep movsq
    mov switches(%rip), %rax
    mov %rax, SI_SWITCHES(%rsp)
    mov syscall_count(%rip), %rax
    mov %rax, SI_SYSCALLS(%rsp)
    mov %rbx, %rdi
    mov %rsp, %rsi
    mov $SI_SIZEOF, %edx
    call copy_to_user
    add $SI_SIZEOF, %rsp
    pop %rbx
    ret
