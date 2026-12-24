# ping [-c COUNT] HOST
.include "user.inc"
FN main
    ENTER
    sub $8, %rsp
    lea 8(%rsi), %rbx
    mov $4, %r12d                       # to send
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    STR %rsi, "-c"
    call streq
    jne 1f
    mov 8(%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    call parse_num
    jc 9f
    test %rax, %rax
    jz 9f
    mov %rax, %r12
    add $16, %rbx
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    call host_or_die
    mov %eax, %ebp
    xor %r13d, %r13d                    # sent
    xor %r14d, %r14d                    # received
    xor %r15d, %r15d                    # total time
    movq $0, (%rsp)                     # longest
2:  mov %ebp, %edi
    mov $2000, %esi
    SYS PING
    inc %r13
    test %rax, %rax
    js 3f
    inc %r14
    add %rax, %r15
    cmp (%rsp), %rax
    jbe 21f
    mov %rax, (%rsp)
21: xor %edx, %edx
    mov $1000, %ecx
    div %rcx
    mov %rdx, %r8
    mov %rax, %rcx
    mov %ebp, %esi
    mov %r13, %rdx
    PRINTF "reply from %i: seq %u, time %u.%03u ms\n"
    jmp 4f
3:  cmp $-EINTR, %rax
    je 6f
    mov %rax, %rdi
    call errstr
    mov %ebp, %esi
    mov %rax, %rcx
    mov %r13, %rdx
    PRINTF "no reply from %i: seq %u, %s\n"
4:  cmp %r12, %r13
    jae 6f
    mov $1000, %edi
    SYS SLEEP
    jmp 2b
6:  mov %r13, %rax
    sub %r14, %rax
    imul $100, %rax, %rax
    xor %edx, %edx
    div %r13
    mov %rax, %rcx
    mov %r13, %rsi
    mov %r14, %rdx
    PRINTF "%u sent, %u received, %u%% lost"
    test %r14, %r14
    jz 7f
    mov %r15, %rax
    xor %edx, %edx
    div %r14
    mov %rax, %rsi
    mov (%rsp), %rdx
    PRINTF ", average %u us, longest %u us"
7:  mov $10, %edi
    call putc
    xor %eax, %eax
    test %r14, %r14
    sete %al
    add $8, %rsp
    LEAVE
    ret
9:  DIE "usage: ping [-c COUNT] HOST\n"
