# scan [-b] HOST [PORTS] - TCP connect scan
#   PORTS  like 22,80,8000-8100; without it, a list of common services
#   -b     ask every open port to identify itself
# Sixteen helper processes share the ports and report through a pipe.
.include "user.inc"

.set WORKERS, 16

BSS want, 65536                         # port is on the list
BSS state, 65536                        # 1 open, 2 closed, 3 filtered
BSS fds, 16
BSS spawnfds, 16
BSS recs, 4096
BSS argbuf, 128
BSS counts, 32
BSS target, 8
BSS f_banner, 8
BSS spec, 8
BSS self, 8
BSS t0, 8
BSS banner, 512

FN main
    ENTER
    mov %rsi, %rbx
    cmp $5, %rdi
    jne 1f
    mov 8(%rbx), %rdi
    STR %rsi, "-w"
    call streq
    je .Lworker
1:  add $8, %rbx
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    STR %rsi, "-b"
    call streq
    jne 2f
    movb $1, f_banner(%rip)
    add $8, %rbx
2:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    cmpb $'-', (%rdi)
    je 9f
    call host_or_die
    mov %eax, target(%rip)
    mov 8(%rbx), %rdi
    test %rdi, %rdi
    jnz 21f
    STR %rdi, "-"
    jmp 22f
21: cmpq $0, 16(%rbx)
    jne 9f
22: mov %rdi, spec(%rip)
    call select
    jc 9f
    mov %eax, %r12d                     # number of ports
    mov (%rbx), %rsi
    mov target(%rip), %edx
    mov %r12d, %ecx
    PRINTF "scanning %s (%i), %u ports\n"
    mov target(%rip), %edi              # derive the time limit from a ping
    mov $1000, %esi
    SYS PING
    mov $600, %ecx
    test %rax, %rax
    js 23f
    xor %edx, %edx
    mov $250, %ecx                      # four round trips and 200 ms
    div %rcx
    lea 200(%rax), %rcx
23: mov %rcx, %r13
    SYS UPTIME
    mov %rax, t0(%rip)

    lea fds(%rip), %rdi
    SYS PIPE
    test %rax, %rax
    js 8f
    xor %ebp, %ebp
3:  lea argbuf(%rip), %rdi              # "index", "address,timeout"
    mov $16, %esi
    STR %rdx, "%u"
    mov %ebp, %ecx
    call sprintf
    lea argbuf+16(%rip), %rdi
    mov $64, %esi
    STR %rdx, "%u"
    mov target(%rip), %ecx
    shl $32, %rcx
    or %r13, %rcx
    call sprintf
    pushq $0
    push spec(%rip)
    lea argbuf+16(%rip), %rax
    push %rax
    lea argbuf(%rip), %rax
    push %rax
    STR %rax, "-w"
    push %rax
    STR %rax, "scan"
    push %rax
    mov %rsp, %rsi
    movl $-1, spawnfds(%rip)
    mov fds+4(%rip), %eax
    mov %eax, spawnfds+4(%rip)
    movl $2, spawnfds+8(%rip)
    lea spawnfds(%rip), %rdx
    xor %r10d, %r10d
    mov $CAP_NET, %r8d
    STR %rdi, "/bin/scan"
    SYS SPAWN
    add $48, %rsp
    test %rax, %rax
    js 8f
    inc %ebp
    cmp $WORKERS, %ebp
    jb 3b
    mov fds+4(%rip), %edi
    SYS CLOSE

    xor %r14d, %r14d                    # collect {port u16, state u16}
4:  mov fds(%rip), %edi
    lea recs(%rip), %rsi
    add %r14, %rsi
    mov $4096, %edx
    sub %r14, %rdx
    SYS READ
    test %rax, %rax
    js 8f
    jz 5f
    add %rax, %r14
    lea recs(%rip), %rsi
    xor %ecx, %ecx
41: lea 4(%rcx), %rax
    cmp %r14, %rax
    ja 42f
    movzwl (%rsi,%rcx), %edx
    movzwl 2(%rsi,%rcx), %edi
    and $3, %edi
    lea state(%rip), %r8
    mov %dil, (%r8,%rdx)
    lea counts(%rip), %r8
    incl (%r8,%rdi,4)
    mov %rax, %rcx
    jmp 41b
42: mov %r14, %rdx                      # keep a split record
    sub %rcx, %rdx
    lea recs(%rip), %rdi
    add %rcx, %rsi
    mov %rdx, %r14
    mov %rdx, %rcx
    rep movsb
    jmp 4b

5:  SYS UPTIME
    sub t0(%rip), %rax
    mov %rax, %r13
    cmpl $0, counts+4(%rip)
    je 7f
    PRINT "PORT   SERVICE\n"
    xor %ebp, %ebp
6:  lea state(%rip), %rax
    cmpb $1, (%rax,%rbp)
    jne 62f
    mov %ebp, %edi
    call service_name
    mov %ebp, %esi
    mov %rax, %rdx
    cmpb $0, f_banner(%rip)
    jne 61f
    PRINTF "%-5u  %s\n"
    jmp 62f
61: PRINTF "%-5u  %-14s "
    mov %ebp, %edi
    call identify
62: inc %ebp
    cmp $65536, %ebp
    jb 6b
7:  mov %r13, %rax
    xor %edx, %edx
    mov $1000, %ecx
    div %rcx
    mov counts+4(%rip), %esi
    mov %rdx, %r9
    mov counts+8(%rip), %edx
    mov counts+12(%rip), %ecx
    mov %rax, %r8
    PRINTF "%u open, %u closed, %u filtered in %u.%03u s\n"
    xor %eax, %eax
    LEAVE
    ret
8:  STR %rdi, "scan"
    mov %rax, %rsi
    call perr
    LEAVE
    ret
9:  DIE "usage: scan [-b] HOST [PORTS]   (PORTS like 22,80,8000-8100)\n"

# select(rdi specification) -> eax ports marked in "want"; CF on a bad one
select:
    push %rbx
    push %r12
    lea want(%rip), %rbx
    xor %r12d, %r12d
    cmpw $'-', (%rdi)                   # "-": the built-in list
    jne 2f
    lea services(%rip), %rdi
1:  movzwl (%rdi), %eax
    add $2, %rdi
    test %eax, %eax
    jz 7f
    movb $1, (%rbx,%rax)
    inc %r12d
11: cmpb $0, (%rdi)
    lea 1(%rdi), %rdi
    jne 11b
    jmp 1b
2:  call 5f                             # first[-last][,...]
    jc 8f
    mov %eax, %r9d
    cmpb $'-', (%rdi)
    jne 3f
    inc %rdi
    push %r9
    call 5f
    pop %r9
    jc 8f
3:  cmp %r9d, %eax
    jb 8f
4:  cmpb $0, (%rbx,%r9)
    jne 41f
    movb $1, (%rbx,%r9)
    inc %r12d
41: inc %r9d
    cmp %eax, %r9d
    jbe 4b
    cmpb $0, (%rdi)
    je 7f
    cmpb $',', (%rdi)
    jne 8f
    inc %rdi
    jmp 2b
5:  call scan_num                       # one port number
    jc 6f
    lea -1(%rax), %rcx
    cmp $65535, %rcx
    cmc
6:  ret
7:  mov %r12d, %eax
    clc
    jmp 9f
8:  stc
9:  pop %r12
    pop %rbx
    ret

# scan -w INDEX ADDRESS<<32|TIMEOUT PORTS: every 16th port of the list
.Lworker:
    mov 16(%rbx), %rdi
    call parse_num
    jc 9b
    mov %eax, %r12d                     # ports to skip before the next one
    mov 24(%rbx), %rdi
    call parse_num
    jc 9b
    mov %eax, %r13d                     # time limit
    shr $32, %rax
    mov %eax, target(%rip)
    mov 32(%rbx), %rdi
    call select
    jc 9b
    xor %ebp, %ebp
1:  lea want(%rip), %rax
    cmpb $0, (%rax,%rbp)
    je 5f
    dec %r12d
    jns 5f
    mov $WORKERS-1, %r12d
2:  mov target(%rip), %edi
    mov %ebp, %esi
    mov %r13d, %edx
    SYS CONNECT
    test %rax, %rax
    js 3f
    mov %eax, %edi
    SYS CLOSE
    mov $1, %r14d
    jmp 4f
3:  mov $2, %r14d
    cmp $-ECONNREFUSED, %rax
    je 4f
    mov $3, %r14d
    cmp $-EMFILE, %rax                  # all sockets busy: wait a moment
    jne 4f
    mov $50, %edi
    SYS SLEEP
    jmp 2b
4:  mov %r14d, %eax
    shl $16, %eax
    or %ebp, %eax
    mov %eax, recs(%rip)
    lea recs(%rip), %rsi
    mov $4, %edx
    call out
5:  inc %ebp
    cmp $65536, %ebp
    jb 1b
    xor %eax, %eax
    LEAVE
    ret

# identify(edi port): print the first line the service sends, asking web
# style when it stays silent
identify:
    push %rbx
    push %r12
    mov %edi, %esi
    mov target(%rip), %edi
    mov $2000, %edx
    SYS CONNECT
    test %rax, %rax
    js 7f
    mov %eax, %ebx
    call 8f
    jnz 2f
    mov %ebx, %edi
    STR %rsi, "HEAD / HTTP/1.0\r\n\r\n"
    mov $19, %edx
    call write_all
    call 8f
2:  mov %ebx, %edi
    SYS CLOSE
    lea banner(%rip), %rdi              # one line, printable characters only
    xor %ecx, %ecx
3:  mov (%rdi,%rcx), %al
    cmp $32, %al
    jb 5f
    cmp $126, %al
    jbe 4f
    movb $'.', (%rdi,%rcx)
4:  inc %ecx
    cmp $56, %ecx
    jb 3b
5:  movb $0, (%rdi,%rcx)
    mov %rdi, %rsi
    PRINTF "%s"
7:  mov $10, %edi
    call putc
    pop %r12
    pop %rbx
    ret
8:  mov %ebx, %edi                      # -> ZF when nothing arrived
    lea banner(%rip), %rsi
    mov $500, %edx
    mov $700, %r10d
    xor %r8d, %r8d
    SYS RECVFROM
    xor %ecx, %ecx
    test %rax, %rax
    cmovs %rcx, %rax
    lea banner(%rip), %rcx
    movb $0, (%rcx,%rax)
    test %rax, %rax
    ret
