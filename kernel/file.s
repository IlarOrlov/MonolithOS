# Open file objects, descriptors, pipes, and the system call dispatcher.
.include "defs.inc"

.set P_R, 0                             # pipe page: counters then 2 KiB ring
.set P_W, 8
.set P_READERS, 16
.set P_WRITERS, 24
.set P_DATA, 2048
.set P_SIZE, 2048

ZERO files, NFILE*F_SIZEOF

# file_new(edi type) -> rax object with zero references, 0 when exhausted
FN file_new
    lea files(%rip), %rax
    mov $NFILE, %ecx
    CUR %rdx
    cmpl $0, T_EUID(%rdx)
    je 1f
    add $ROOT_FILES*F_SIZEOF, %rax
    sub $ROOT_FILES, %ecx
1:  cmpl $0, F_TYPE(%rax)
    je 2f
    add $F_SIZEOF, %rax
    dec %ecx
    jnz 1b
    xor %eax, %eax
    ret
2:  mov %edi, %edx
    mov %rax, %rdi
    mov %rax, %rsi
    xor %eax, %eax
    mov $F_SIZEOF/8, %ecx
    rep stosq
    mov %rsi, %rax
    mov %edx, F_TYPE(%rax)
    ret

# file_put(rdi object): drop one reference
FN file_put
    decl F_REFS(%rdi)
    jg 9f
    push %rbx
    mov %rdi, %rbx
    mov F_TYPE(%rbx), %eax
    mov F_PTR(%rbx), %rdi
    cmp $FT_PIPER, %eax
    je 1f
    cmp $FT_PIPEW, %eax
    je 2f
    cmp $FT_SOCK, %eax
    jne 4f
    call sock_close
    jmp 4f
1:  decq P_READERS(%rdi)
    jmp 3f
2:  decq P_WRITERS(%rdi)
3:  push %rdi
    call wakeup
    pop %rdi
    mov P_READERS(%rdi), %rax
    or P_WRITERS(%rdi), %rax
    jnz 4f
    movabs $PHYSMAP, %rax
    sub %rax, %rdi
    call pfree
4:  movl $0, F_TYPE(%rbx)
    pop %rbx
9:  ret

# file_busy(edi ino) -> eax 1 when some descriptor refers to it
FN file_busy
    lea files(%rip), %rdx
    mov $NFILE, %ecx
1:  cmpl $FT_INODE, F_TYPE(%rdx)
    jne 2f
    cmp %edi, F_INO(%rdx)
    je 3f
2:  add $F_SIZEOF, %rdx
    dec %ecx
    jnz 1b
    xor %eax, %eax
    ret
3:  mov $1, %eax
    ret

# fd_get(edi fd) -> rax object or 0
FN fd_get
    xor %eax, %eax
    mov %edi, %edi
    cmp $NFD, %rdi
    jae 1f
    CUR %rax
    mov T_FDS(%rax,%rdi,8), %rax
1:  ret

# fd_install(rdi object) -> fd; drops the object when the table is full
FN fd_install
    CUR %rdx
    xor %eax, %eax
1:  cmpq $0, T_FDS(%rdx,%rax,8)
    je 2f
    inc %eax
    cmp $NFD, %eax
    jb 1b
    call file_put
    mov $-EMFILE, %rax
    ret
2:  mov %rdi, T_FDS(%rdx,%rax,8)
    incl F_REFS(%rdi)
    ret

FN sys_close
    push %rbx
    mov %edi, %ebx
    call fd_get
    test %rax, %rax
    jz 1f
    mov %rax, %rdi
    CUR %rdx
    movq $0, T_FDS(%rdx,%rbx,8)
    call file_put
    xor %eax, %eax
    pop %rbx
    ret
1:  mov $-EBADF, %rax
    pop %rbx
    ret

FN sys_seek
    call fd_get
    test %rax, %rax
    jz 1f
    mov F_TYPE(%rax), %ecx
    cmp $FT_INODE, %ecx
    je 2f
    cmp $FT_INITRD, %ecx
    je 2f
1:  mov $-EBADF, %rax
    ret
2:  mov $0x7fffffff, %ecx
    cmp %rcx, %rsi
    ja 3f
    mov %rsi, F_POS(%rax)
    xor %eax, %eax
    ret
3:  mov $-EINVAL, %rax
    ret

# Common prologue of read and write: rbx object, r12 buffer, r13 length
io_args:
    mov %rsi, %r12
    mov %rdx, %r13
    call fd_get
    mov %rax, %rbx
    test %rax, %rax
    jz 1f
    mov $1<<20, %eax
    cmp %rax, %r13
    cmova %rax, %r13
    mov %r12, %rdi
    mov %r13, %rdx
    call user_range                     # everything below relies on this
    jc 2f
    mov F_TYPE(%rbx), %eax
    ret
1:  mov $-EBADF, %rax
    ret
2:  mov $-EFAULT, %rax
    ret

FN sys_read
    push %rbx
    push %r12
    push %r13
    push %r14
    call io_args
    test %rax, %rax
    js 9f
    cmp $FT_INODE, %eax
    je 1f
    cmp $FT_TTY, %eax
    je 3f
    cmp $FT_PIPER, %eax
    je 4f
    cmp $FT_SOCK, %eax
    je 7f
    cmp $FT_INITRD, %eax
    je 8f
    cmp $FT_NULL, %eax
    mov $-EBADF, %rax
    jne 9f
    xor %eax, %eax
    jmp 9f
1:  lea fs_read(%rip), %rdi
    call in_pieces
    jmp 9f
2:  test %rax, %rax
    js 9f
    add %rax, F_POS(%rbx)
    jmp 9f
3:  mov %r12, %rdi
    mov %r13, %rsi
    call tty_read
    jmp 9f
4:  mov F_PTR(%rbx), %r14
41: mov P_W(%r14), %rax
    sub P_R(%r14), %rax
    jnz 5f
    cmpq $0, P_WRITERS(%r14)            # rax = 0: end of file
    je 9f
    mov %r14, %rdi
    xor %esi, %esi
    call sleep_on
    test %rax, %rax
    jz 41b
    jmp 9f
5:  cmp %r13, %rax                      # contiguous part of the ring
    cmova %r13, %rax
    mov P_R(%r14), %rsi
    and $P_SIZE-1, %esi
    mov $P_SIZE, %ecx
    sub %esi, %ecx
    cmp %rcx, %rax
    cmova %rcx, %rax
    mov %rax, %r13
    lea P_DATA(%r14,%rsi), %rsi
    mov %r12, %rdi
    mov %rax, %rdx
    call copy_to_user
    test %rax, %rax
    jnz 9f
    add %r13, P_R(%r14)
    mov %r14, %rdi
    call wakeup
    mov %r13, %rax
    jmp 9f
7:  mov F_PTR(%rbx), %rdi
    mov %r12, %rsi
    mov %r13, %rdx
    xor %ecx, %ecx
    call tcp_read
    jmp 9f
8:  mov F_SIZE(%rbx), %rdx
    sub F_POS(%rbx), %rdx
    jbe 81f
    cmp %r13, %rdx
    cmova %r13, %rdx
    mov %rdx, %r14
    mov F_PTR(%rbx), %rsi
    add F_POS(%rbx), %rsi
    mov %r12, %rdi
    call copy_to_user
    test %rax, %rax
    jnz 9f
    mov %r14, %rax
    jmp 2b
81: xor %eax, %eax
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.set PIECE, 262144                      # a few milliseconds of work

# in_pieces(rdi fs_read or fs_write, rbx object, r12 buffer, r13 length)
#   -> bytes or -errno.  Changes r12 and r13.
in_pieces:
    push %rbp
    push %r14
    mov %rdi, %rbp
    xor %r14d, %r14d
1:  testl $O_APPEND, F_FLAGS(%rbx)
    jz 2f
    lea fs_write(%rip), %rax
    cmp %rax, %rbp
    jne 2f
    mov F_INO(%rbx), %edi
    call fs_file_size
    test %rax, %rax
    js 3f
    mov %rax, F_POS(%rbx)
2:  mov F_INO(%rbx), %edi
    mov F_POS(%rbx), %rsi
    mov %r12, %rdx
    mov $PIECE, %ecx
    cmp %r13, %rcx
    cmova %r13, %rcx
    call *%rbp
    test %rax, %rax
    js 3f
    add %rax, F_POS(%rbx)
    add %rax, %r14
    add %rax, %r12
    sub %rax, %r13
    jz 4f
    cmp $PIECE, %rax                    # the end of the file, or a full disk
    jne 4f
    call breathe
    test %eax, %eax
    jz 1b
    jmp 4f
3:  test %r14, %r14                     # the error counts if nothing was done
    jz 5f
4:  mov %r14, %rax
5:  pop %r14
    pop %rbp
    ret

# file_write(rdi object, rsi buffer, rdx length): the kernel's own text
FN file_write
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $256, %rsp
    mov %rdi, %rbx
    mov %rsi, %r12
    mov %rdx, %r13
    mov F_TYPE(%rbx), %eax
    jmp write_object

FN sys_write
    push %rbx
    push %r12
    push %r13
    push %r14
    push %r15
    sub $256, %rsp
    call io_args
    test %rax, %rax
    js 9f
write_object:
    mov %r13, %r15
    cmp $FT_INODE, %eax
    je 1f
    cmp $FT_TTY, %eax
    je 3f
    cmp $FT_PIPEW, %eax
    je 4f
    cmp $FT_SOCK, %eax
    je 7f
    cmp $FT_NULL, %eax
    mov %r13, %rax
    je 9f
0:  mov $-EBADF, %rax
    jmp 9f
1:  testl $O_WRITE, F_FLAGS(%rbx)
    jz 0b
    lea fs_write(%rip), %rdi
    call in_pieces
    jmp 9f
2:  call breathe
    test %eax, %eax
    jnz 8f
3:  CUR %rax                            # terminal, via a bounce buffer
    mov T_SESSION(%rax), %eax           # what is left of an earlier login does
    cmp tty_session(%rip), %eax         # not show up on the present one
    jne 8f
    mov $256, %edx
    cmp %r13, %rdx
    cmova %r13, %rdx
    mov %rdx, %r14
    mov %rsp, %rdi
    mov %r12, %rsi
    call copy_in
    test %rax, %rax
    jnz 9f
    mov %rsp, %rdi
    mov %r14, %rsi
    call cons_write
    add %r14, %r12
    sub %r14, %r13
    jnz 2b
    jmp 8f
4:  mov F_PTR(%rbx), %rbx
41: test %r13, %r13
    jz 8f
    mov $-EPIPE, %rax
    cmpq $0, P_READERS(%rbx)
    je 9f
    mov P_W(%rbx), %rdi
    mov P_R(%rbx), %rdx
    add $P_SIZE, %rdx
    sub %rdi, %rdx                      # free space
    jnz 5f
    mov %rbx, %rdi
    xor %esi, %esi
    call sleep_on
    test %rax, %rax
    jz 41b
    jmp 9f
5:  cmp %r13, %rdx
    cmova %r13, %rdx
    and $P_SIZE-1, %edi
    mov $P_SIZE, %ecx
    sub %edi, %ecx
    cmp %rcx, %rdx
    cmova %rcx, %rdx
    mov %rdx, %r14
    lea P_DATA(%rbx,%rdi), %rdi
    mov %r12, %rsi
    call copy_in
    test %rax, %rax
    jnz 9f
    add %r14, P_W(%rbx)
    add %r14, %r12
    sub %r14, %r13
    mov %rbx, %rdi
    call wakeup
    jmp 41b
7:  mov F_PTR(%rbx), %rdi
    mov %r12, %rsi
    mov %r13, %rdx
    call tcp_write
    jmp 9f
8:  mov %r15, %rax
9:  add $256, %rsp
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

copy_in:                                # copy_from_user, or a plain copy of the
    test %rsi, %rsi                     # kernel's own data: programs cannot pass
    jns copy_from_user                  # such an address, see io_args
    mov %rdx, %rcx
    rep movsb
    xor %eax, %eax
    ret

# sys_pipe(rdi user int[2]) -> 0; [0] read end, [1] write end
FN sys_pipe
    push %rbx
    push %r12
    push %r13
    sub $16, %rsp
    mov %rdi, %rbx
    call palloc
    test %rax, %rax
    jz 7f
    movabs $PHYSMAP, %r12
    add %rax, %r12
    movq $1, P_READERS(%r12)
    movq $1, P_WRITERS(%r12)
    mov $FT_PIPER, %edi
    call file_new
    test %rax, %rax
    jz 6f
    mov %rax, %r13
    mov %r12, F_PTR(%rax)
    mov $FT_PIPEW, %edi
    call file_new
    test %rax, %rax
    jz 5f
    mov %r12, F_PTR(%rax)
    mov %rax, 8(%rsp)
    mov %r13, %rdi
    call fd_install
    mov %eax, (%rsp)
    mov 8(%rsp), %rdi
    mov %rax, %r13
    call fd_install
    mov %eax, 4(%rsp)
    test %r13, %r13
    js 3f
    test %rax, %rax
    js 4f
    mov %rbx, %rdi
    mov %rsp, %rsi
    mov $8, %edx
    call copy_to_user
    jmp 9f
3:  test %rax, %rax                     # no room for both: close what opened
    js 8f
    mov %eax, %edi
    call sys_close
    jmp 8f
4:  mov %r13d, %edi
    call sys_close
    jmp 8f
5:  movl $0, F_TYPE(%r13)
6:  mov %r12, %rdi
    movabs $PHYSMAP, %rax
    sub %rax, %rdi
    call pfree
7:  mov $-ENOMEM, %rax
    jmp 9f
8:  mov $-EMFILE, %rax
9:  add $16, %rsp
    pop %r13
    pop %r12
    pop %rbx
    ret

# --- system call dispatcher --------------------------------------------------

.macro SC name, cap=0
    .quad sys_\name
    .byte \cap
98: .ascii "\name"
    .org 98b+15, 0
.endm
.section .rodata
.balign 8
.globl sys_table
sys_table:                              # 24 bytes: handler, capability, name
    SC exit
    SC read
    SC write
    SC open, CAP_READ
    SC close
    SC spawn, CAP_SPAWN
    SC wait
    SC getpid
    SC yield
    SC sleep
    SC alloc
    SC random
    SC time
    SC uptime
    SC readdir, CAP_READ
    SC stat, CAP_READ
    SC unlink, CAP_WRITE
    SC mkdir, CAP_WRITE
    SC rename, CAP_WRITE
    SC chdir, CAP_READ
    SC getcwd
    SC pipe
    SC kill
    SC ttymode
    SC setuid
    SC getuid
    SC pledge
    SC proclist
    SC sysinfo
    SC klog
    SC power, CAP_ADMIN
    SC pciinfo
    SC chmod, CAP_WRITE
    SC chown, CAP_WRITE
    SC seek
    SC shield
    SC udp_open, CAP_NET
    SC sendto, CAP_NET
    SC recvfrom, CAP_NET
    SC connect, CAP_NET
    SC listen, CAP_NET
    SC accept, CAP_NET
    SC ping, CAP_NET
    SC netcfg
    SC fw, CAP_ADMIN
    SC sniff, CAP_RAW
    SC shutdown
    SC debug, CAP_SPAWN|CAP_WRITE       # who may write could write a program
.globl sys_table_end, abi_nsys
.set abi_nsys, NSYS
sys_table_end:

# syscall_dispatch(rdi trap frame)
FN syscall_dispatch
    push %rbx
    push %r12
    mov %rdi, %rbx
    incq syscall_count(%rip)
    mov TF_RAX(%rbx), %rax
    cmp $NSYS, %rax
    sbb %rcx, %rcx                      # all ones only when in range, so a
    and %rcx, %rax                      # mispredicted branch reads entry 0
    test %rcx, %rcx
    jz 7f
    lea (%rax,%rax,2), %rax
    lea sys_table(%rip), %r12
    lea (%r12,%rax,8), %r12
    CUR %rdx
    mov T_CAPS(%rdx), %ecx
    not %ecx
    test 8(%r12), %cl
    jnz 8f
    mov TF_RDI(%rbx), %rdi
    mov TF_RSI(%rbx), %rsi
    mov TF_RDX(%rbx), %rdx
    mov TF_R10(%rbx), %rcx
    mov TF_R8(%rbx), %r8
    call *(%r12)
    cmp $-EINTR, %rax
    je 4f
1:  mov %rax, TF_RAX(%rbx)
    CUR %rdx
    testl $TFL_TRACE, T_FLAGS(%rdx)
    jnz 3f
2:  pop %r12
    pop %rbx
    ret
3:  cmpq $0, T_TRACE(%rdx)
    je 2b
    sub $160, %rsp
    push %rax                           # the values, last one first
    push TF_RDX(%rbx)
    push TF_RSI(%rbx)
    push TF_RDI(%rbx)
    lea 9(%r12), %rax
    push %rax
    mov T_PID(%rdx), %eax
    push %rax
    lea 48(%rsp), %rdi
    mov $160, %esi
    STR %rdx, "[trace %u] %s(0x%x, 0x%x, 0x%x) = %d\n"
    mov %rsp, %rcx
    call vfmt
    CUR %rdi
    mov T_TRACE(%rdi), %rdi
    lea 48(%rsp), %rsi
    mov %rax, %rdx
    call file_write
    add $160+48, %rsp
    jmp 2b
4:  CUR %rdx                            # interrupted for a debugger: make the
    testl $TK_KILL, T_KILLED(%rdx)      # same call again when it goes on
    jnz 1b
    subq $2, TF_RIP(%rbx)
    jmp 2b
7:  mov $-ENOSYS, %rax
    mov %rax, TF_RAX(%rbx)
    jmp 2b
8:  mov $-EPERM, %rax
    cmpl $MAX_DENIALS, T_DENIALS(%rdx)
    jae 1b
    incl T_DENIALS(%rdx)
    mov T_PID(%rdx), %esi
    lea 9(%r12), %rcx
    lea T_NAME(%rdx), %rdx
    AUDIT "denied: pid %u (%s) lacks the capability for %s\n"
    mov $-EPERM, %rax
    jmp 1b
