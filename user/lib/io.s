# Output, error reporting, whole-file and line input.
.include "user.inc"

# Where print and eprintf write.  The shell points them elsewhere while it runs
# a built-in command.
.data
.globl out_fd, err_fd
.balign 4
out_fd: .long 1
err_fd: .long 2

BSS rd_buf, 4096
BSS rd_pos, 8
BSS rd_len, 8
BSS rd_fd, 8

# write_all(edi fd, rsi buf, rdx len) -> 0 / -errno
FN write_all
    push %rbx
    push %r12
    push %r13
    mov %edi, %ebx
    mov %rsi, %r12
    mov %rdx, %r13
1:  xor %eax, %eax
    test %r13, %r13
    jz 2f
    mov %ebx, %edi
    mov %r12, %rsi
    mov %r13, %rdx
    SYS WRITE
    test %rax, %rax
    js 2f
    add %rax, %r12
    sub %rax, %r13
    jmp 1b
2:  pop %r13
    pop %r12
    pop %rbx
    ret

# out(rsi buf, rdx len): stdout; a closed pipe ends the program.
# What goes to a file or a pipe is collected, and written when the buffer is
# full or before a system call that may wait or that others can notice.  So
# many small pieces cost one write, and everything still happens in order.
.set OUT_SIZE, 8192
BSS out_buf, OUT_SIZE
BSS out_len, 8
BSS out_how, 8                          # 0 not known yet, 1 collect, 2 at once
FN out
    cmpl $1, out_fd(%rip)
    jne write_out
    cmpb $1, out_how(%rip)
    jb 3f
    ja write_out
1:  mov out_len(%rip), %rcx
    lea (%rcx,%rdx), %rax
    cmp $OUT_SIZE, %rax
    ja 2f
    mov %rax, out_len(%rip)
    push %rsi
    lea out_buf(%rip), %rdi
    add %rcx, %rdi
    mov %rdx, %rcx
    rep movsb
    pop %rsi
    mov $1, %edi                        # the registers as after a write
    xor %eax, %eax
    ret
2:  call flush_out
    cmp $OUT_SIZE, %rdx
    jbe 1b
    jmp write_out
3:  push %rsi
    push %rdx
    mov $1, %edi
    call isatty
    inc %eax
    mov %al, out_how(%rip)
    pop %rdx
    pop %rsi
    jmp out

# flush_out(): write what is collected; keeps all registers but rax, rcx, r11
FN flush_out
    cmpq $0, out_len(%rip)
    jne 1f
    ret
1:  push %rdi
    push %rsi
    push %rdx
    push %r8
    push %r9
    push %r10
    lea out_buf(%rip), %rsi
    mov out_len(%rip), %rdx
    movq $0, out_len(%rip)
    mov $1, %edi
    call write_to
    pop %r10
    pop %r9
    pop %r8
    pop %rdx
    pop %rsi
    pop %rdi
    ret

FN write_out                            # rsi, rdx: at once
    mov out_fd(%rip), %edi
    jmp write_to
FN write_to                             # edi descriptor
    push %rdi
    call write_all
    pop %rdi
    test %rax, %rax
    js 1f
    ret
1:  push %rdi
    cmp $-EPIPE, %rax
    je 2f
    cmp $-EBADF, %rax
    je 2f
    STR %rdi, "output"                  # a full disk must not go unnoticed
    mov %rax, %rsi
    call perr
2:  pop %rcx
    mov $1, %edi
    cmp %edi, %ecx
    jne 3f                              # not our own output: go on
    SYS EXIT
3:  ret

# print(rdi string)
FN print
    push %rdi
    call strlen
    pop %rsi
    mov %rax, %rdx
    jmp out

# putc(dil)
FN putc
    push %rdi
    mov %rsp, %rsi
    mov $1, %edx
    call out
    pop %rdi
    ret

# printf / eprintf(rdi fmt, rsi rdx rcx r8 r9): up to five values, output
# limited to 1023 bytes per call
FN eprintf
    mov $1, %eax
    jmp formatted
FN printf
    xor %eax, %eax
    jmp formatted
formatted:                              # eax: 0 output, 1 errors
    push %r9
    push %r8
    push %rcx
    push %rdx
    push %rsi
    mov %rsp, %rcx
    push %rax
    sub $1024, %rsp
    mov %rdi, %rdx
    mov %rsp, %rdi
    mov $1024, %esi
    call vfmt
    mov %rsp, %rsi
    mov %rax, %rdx
    cmpq $0, 1024(%rsp)
    jne 1f
    call out
    jmp 2f
1:  mov err_fd(%rip), %edi
    call write_all
2:  add $1024+48, %rsp
    ret

# sprintf(rdi buf, rsi size, rdx fmt, rcx r8 r9 values) -> length
FN sprintf
    push %r9
    push %r8
    push %rcx
    mov %rsp, %rcx
    call vfmt
    add $24, %rsp
    ret

# die(rdi fmt, values...): message on stderr, exit 1
FN die
    call eprintf
    mov $1, %edi
    SYS EXIT

.section .rodata
errtab:
.macro ERR n, s
    .byte \n
    .asciz "\s"
.endm
    ERR EPERM, "operation not permitted"
    ERR ENOENT, "no such file or directory"
    ERR ESRCH, "no such process"
    ERR EINTR, "interrupted"
    ERR EIO, "input/output error"
    ERR E2BIG, "argument list too long"
    ERR ENOEXEC, "not a Monolith program"
    ERR EBADF, "bad descriptor"
    ERR ECHILD, "no child processes"
    ERR EAGAIN, "too many processes"
    ERR ENOMEM, "out of memory"
    ERR EACCES, "permission denied"
    ERR EFAULT, "bad address"
    ERR EBUSY, "file is in use"
    ERR EEXIST, "already exists"
    ERR ENOTDIR, "not a directory"
    ERR EISDIR, "is a directory"
    ERR EINVAL, "invalid argument"
    ERR EMFILE, "too many open files"
    ERR ENOSPC, "no space left"
    ERR ENAMETOOLONG, "name is too long"
    ERR EPIPE, "broken pipe"
    ERR ENOSYS, "not implemented"
    ERR ENOTEMPTY, "directory not empty"
    ERR EADDRINUSE, "port already in use"
    ERR ENETDOWN, "network is down"
    ERR ECONNRESET, "connection reset by peer"
    ERR ETIMEDOUT, "timed out"
    ERR ECONNREFUSED, "connection refused"
    ERR EHOSTUNREACH, "host unreachable"
    .byte 0
    .asciz "unknown error"

# errstr(edi errno, either sign) -> rax text
FN errstr
    mov %edi, %ecx
    neg %ecx
    cmovns %ecx, %edi
    lea errtab(%rip), %rax
1:  movzbl (%rax), %ecx
    inc %rax
    test %ecx, %ecx
    jz 3f
    cmp %edi, %ecx
    je 3f
2:  cmpb $0, (%rax)
    lea 1(%rax), %rax
    jne 2b
    jmp 1b
3:  ret

# perr(rdi subject, rsi -errno) -> 1, so callers can return it as status
FN perr
    push %rdi
    mov %esi, %edi
    call errstr
    mov %rax, %rdx
    pop %rsi
    STR %rdi, "%s: %s\n"
    call eprintf
    mov $1, %eax
    ret

# isatty(edi fd) -> eax 1 / 0
FN isatty
    mov %edi, %esi
    mov $2, %edi
    SYS TTYMODE
    ret

# slurp(rdi path, or 0 for stdin) -> rax buffer / -errno, rdx length
# The data is followed by a NUL byte.
FN slurp
    ENTER
    xor %ebx, %ebx
    test %rdi, %rdi
    jz 1f
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js 9f
    mov %eax, %ebx
1:  mov $65536, %r12d                   # capacity
    mov %r12, %rdi
    SYS ALLOC
    test %rax, %rax
    js 8f
    mov %rax, %r13                      # buffer
    xor %r14d, %r14d                    # length
2:  mov %ebx, %edi
    lea (%r13,%r14), %rsi
    lea -1(%r12), %rdx
    sub %r14, %rdx
    jz 3f
    SYS READ
    test %rax, %rax
    js 8f
    jz 4f
    add %rax, %r14
    jmp 2b
3:  lea (%r12,%r12), %rdi               # full: double it
    SYS ALLOC
    test %rax, %rax
    js 8f
    mov %rax, %rdi
    mov %r13, %rsi
    mov %r14, %rcx
    mov %rax, %r13
    rep movsb
    add %r12, %r12
    jmp 2b
4:  movb $0, (%r13,%r14)
    mov %r13, %rax
8:  test %ebx, %ebx
    jz 9f
    push %rax
    mov %ebx, %edi
    SYS CLOSE
    pop %rax
9:  mov %r14, %rdx
    LEAVE
    ret

# rd_open(edi fd): point the line reader at a descriptor
FN rd_open
    mov %edi, rd_fd(%rip)
    movq $0, rd_pos(%rip)
    movq $0, rd_len(%rip)
    ret

# getline(rdi buf, rsi size) -> length without the newline, -1 at the end.
# Longer lines are cut.
FN getline
    push %rbx
    push %r12
    push %r13
    mov %rdi, %r12
    lea -1(%rsi), %r13
    xor %ebx, %ebx
1:  mov rd_pos(%rip), %rax
    cmp rd_len(%rip), %rax
    jb 2f
    mov rd_fd(%rip), %edi
    lea rd_buf(%rip), %rsi
    mov $4096, %edx
    SYS READ
    test %rax, %rax
    jle 4f
    mov %rax, rd_len(%rip)
    movq $0, rd_pos(%rip)
    jmp 1b
2:  lea rd_buf(%rip), %rcx
    movzbl (%rcx,%rax), %edx
    incq rd_pos(%rip)
    cmp $10, %dl
    je 5f
    cmp %r13, %rbx
    jae 1b
    mov %dl, (%r12,%rbx)
    inc %rbx
    jmp 1b
4:  test %rbx, %rbx
    jnz 5f
    mov $-1, %rbx
    jmp 6f
5:  movb $0, (%r12,%rbx)
6:  mov %rbx, %rax
    pop %r13
    pop %r12
    pop %rbx
    ret

# getpass(rdi prompt, rsi buf, edx size) -> length, -1 on ^C or end of input
FN getpass
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi, %rbx
    mov %rsi, %r12
    lea -1(%rdx), %r13d
    xor %edi, %edi
    call isatty
    mov %eax, %r14d
    test %eax, %eax
    jz 11f
    mov $1, %edi                        # before the prompt: from then on nothing
    SYS TTYMODE                         # that is typed may show
11: mov %rbx, %rdi
    call print
1:  xor %ebx, %ebx
2:  sub $8, %rsp
    xor %edi, %edi
    mov %rsp, %rsi
    mov $1, %edx
    SYS READ
    pop %rcx
    cmp $1, %rax
    jne 6f
    cmp $10, %cl
    je 7f
    cmp $3, %cl
    je 6f
    cmp $8, %cl
    je 4f
    cmp $21, %cl                        # ^U
    je 1b
    cmp $32, %cl
    jb 2b
    cmp %r13d, %ebx
    jae 2b
    mov %cl, (%r12,%rbx)
    inc %ebx
    jmp 2b
4:  test %ebx, %ebx
    jz 2b
    dec %ebx
    jmp 2b
6:  mov $-1, %rbx
    jmp 8f
7:  movb $0, (%r12,%rbx)
8:  test %r14d, %r14d
    jz 9f
    xor %edi, %edi
    SYS TTYMODE
    mov $10, %edi
    call putc
9:  mov %rbx, %rax
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
