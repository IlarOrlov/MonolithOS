# nc HOST PORT     connect standard input and output to a TCP port
# nc -l PORT       wait for one connection
.include "user.inc"
BSS buf, 16384
BSS peer, 16
FN main
    push %rbx
    push %r12
    push %r13
    mov %rsi, %rbx
    cmp $2, %rdi                        # "nc -s": helper started below, sends
    jne 1f                              # stdin down the connection
    mov 8(%rbx), %rdi
    STR %rsi, "-s"
    call streq
    jne 9f
11: xor %edi, %edi
    lea buf(%rip), %rsi
    mov $16384, %edx
    SYS READ
    test %rax, %rax
    jle 12f
    mov %rax, %rdx
    lea buf(%rip), %rsi
    call out
    jmp 11b
12: mov $1, %edi                        # end of input: tell the other side
    SYS SHUTDOWN
    xor %eax, %eax
    jmp 8f
1:  cmp $3, %rdi
    jne 9f
    mov 16(%rbx), %rdi
    call parse_port
    jc 9f
    mov %eax, %r12d
    mov 8(%rbx), %rdi
    STR %rsi, "-l"
    call streq
    jne 2f
    mov %r12d, %edi
    SYS LISTEN
    test %rax, %rax
    js 7f
    mov %eax, %r13d
    mov %r12d, %esi
    STR %rdi, "nc: listening on port %u\n"
    call eprintf
    mov %r13d, %edi
    lea peer(%rip), %rsi
    xor %edx, %edx
    SYS ACCEPT
    test %rax, %rax
    js 7f
    push %rax
    mov %r13d, %edi                     # one peer only
    SYS CLOSE
    pop %r12
    mov peer(%rip), %esi
    mov peer+4(%rip), %edx
    STR %rdi, "nc: connection from %i port %u\n"
    call eprintf
    jmp 3f
2:  mov 8(%rbx), %rdi
    call host_or_die
    mov %eax, %edi
    mov %r12d, %esi
    mov $10000, %edx
    SYS CONNECT
    test %rax, %rax
    js 7f
    mov %eax, %r12d
3:  STR %rax, "-s"                      # sender with no rights at all
    pushq $0
    push %rax
    STR %rax, "nc"
    push %rax
    mov %rsp, %rsi
    movl $0, peer(%rip)
    mov %r12d, peer+4(%rip)
    movl $2, peer+8(%rip)
    STR %rdi, "/bin/nc"
    lea peer(%rip), %rdx
    xor %r10d, %r10d
    xor %r8d, %r8d
    SYS SPAWN
    add $24, %rsp
    test %rax, %rax
    js 7f
    mov %eax, %r13d
4:  mov %r12d, %edi
    lea buf(%rip), %rsi
    mov $16384, %edx
    SYS READ
    test %rax, %rax
    jle 5f
    mov %rax, %rdx
    lea buf(%rip), %rsi
    mov $1, %edi
    call write_all
    test %rax, %rax
    jns 4b
5:  push %rax
    mov %r13d, %edi
    SYS KILL
    mov %r13d, %edi
    call wait_for
    pop %rax
    test %rax, %rax
    js 7f
    xor %eax, %eax
    jmp 8f
7:  mov 8(%rbx), %rdi
    cmpb $'-', (%rdi)
    jne 71f
    STR %rdi, "nc"
71: mov %rax, %rsi
    call perr
8:  pop %r13
    pop %r12
    pop %rbx
    ret
9:  DIE "usage: nc HOST PORT | nc -l PORT\n"
