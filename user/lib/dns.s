# Stub resolver: A records over UDP with a random id and source port.
.include "user.inc"

BSS dns_q, 304
BSS dns_pkt, 512
BSS dns_cfg, 32
BSS dns_from, 16

# resolve_host(rdi name or dotted quad) -> eax address (network order);
# CF on failure with rax = -errno
FN resolve_host
    ENTER
    sub $8, %rsp
    mov %rdi, %rbx
    call parse_ip
    jnc .Ldns_ok
    mov %rbx, %rdi
    STR %rsi, "localhost"
    call streq
    mov $0x0100007f, %eax
    je .Ldns_ok
    xor %edi, %edi
    lea dns_cfg(%rip), %rsi
    SYS NETCFG
    mov $-ENETDOWN, %rax
    cmpl $0, dns_cfg+NC_DNS(%rip)
    je .Ldns_err
    lea dns_q(%rip), %rdi               # query: random id, RD, one question
    mov $2, %esi
    SYS RANDOM
    movl $0x01000001, dns_q+2(%rip)
    movq $0, dns_q+6(%rip)              # answer, authority, extra counts
    lea dns_q+12(%rip), %rdi
    mov %rbx, %rsi
1:  mov %rdi, %rdx                      # length byte
    inc %rdi
    xor %ecx, %ecx
2:  mov (%rsi), %al
    test %al, %al
    jz 3f
    inc %rsi
    cmp $'.', %al
    je 3f
    mov %al, (%rdi)
    inc %rdi
    inc %ecx
    cmp $63, %ecx
    ja .Ldns_inval
    lea dns_q+260(%rip), %r8
    cmp %r8, %rdi
    jae .Ldns_inval
    jmp 2b
3:  test %ecx, %ecx
    jz 4f
    mov %cl, (%rdx)
    test %al, %al
    jnz 1b
    movb $0, (%rdi)
    inc %rdi
    jmp 5f
4:  cmp %rbx, %rsi                      # empty label: only as trailing dot
    je .Ldns_inval
    test %al, %al
    jnz .Ldns_inval
    movb $0, (%rdx)
    lea 1(%rdx), %rdi
5:  movl $0x01000100, (%rdi)            # type A, class IN
    add $4, %rdi
    lea dns_q(%rip), %rax
    sub %rax, %rdi
    mov %rdi, %r12                      # query length
    xor %edi, %edi
    SYS UDP_OPEN
    test %rax, %rax
    js .Ldns_err
    mov %eax, %ebp
    mov $3, %r13d                       # attempts
6:  mov %ebp, %edi
    lea dns_q(%rip), %rsi
    mov %r12, %rdx
    mov dns_cfg+NC_DNS(%rip), %r10d
    mov $53, %r8d
    SYS SENDTO
    test %rax, %rax
    js 8f
7:  mov %ebp, %edi
    lea dns_pkt(%rip), %rsi
    mov $512, %edx
    mov $1500, %r10d
    lea dns_from(%rip), %r8
    SYS RECVFROM
    test %rax, %rax
    js 71f
    cmp %r12, %rax                      # must repeat our id and question
    jb 7b
    mov dns_q(%rip), %cx
    cmp dns_pkt(%rip), %cx
    jne 7b
    testb $0x80, dns_pkt+2(%rip)
    jz 7b
    push %rax
    lea dns_q+12(%rip), %rdi
    lea dns_pkt+12(%rip), %rsi
    lea -12(%r12), %rdx
    call memcmp_ct
    mov %eax, %ecx
    pop %rax
    test %ecx, %ecx
    jnz 7b
    jmp 9f
71: cmp $-EINTR, %rax
    je 8f
    dec %r13d
    jnz 6b
8:  push %rax
    mov %ebp, %edi
    SYS CLOSE
    pop %rax
    jmp .Ldns_err
9:  mov %rax, %r14                      # reply length
    mov %ebp, %edi
    SYS CLOSE
    mov $-ENOENT, %rax
    testb $0x0f, dns_pkt+3(%rip)        # response code
    jnz .Ldns_err
    movzwl dns_pkt+6(%rip), %r13d       # answers
    rol $8, %r13w
    lea dns_pkt(%rip), %rsi
    lea (%rsi,%r14), %r14               # end
    add %r12, %rsi                      # answers follow the question
11: test %r13d, %r13d
    jz .Ldns_err
    dec %r13d
12: cmp %r14, %rsi                      # skip the owner name
    jae .Ldns_err
    movzbl (%rsi), %ecx
    inc %rsi
    test %ecx, %ecx
    jz 14f
    cmp $0xc0, %ecx
    jae 13f
    add %rcx, %rsi
    jmp 12b
13: inc %rsi
14: lea 10(%rsi), %rdx
    cmp %r14, %rdx
    ja .Ldns_err
    movzwl 8(%rsi), %ecx
    rol $8, %cx                         # data length
    lea (%rdx,%rcx), %rdi
    cmp %r14, %rdi
    ja .Ldns_err
    cmpl $0x01000100, (%rsi)
    jne 15f
    cmp $4, %ecx
    jne 15f
    mov (%rdx), %eax
    jmp .Ldns_ok
15: mov %rdi, %rsi
    jmp 11b
.Ldns_inval:
    mov $-EINVAL, %rax
.Ldns_err:
    stc
    jmp 16f
.Ldns_ok:
    clc
16: lea 8(%rsp), %rsp
    LEAVE
    ret

# host_or_die(rdi name) -> eax address, or a message and exit
FN host_or_die
    push %rdi
    call resolve_host
    pop %rdi
    jc 1f
    ret
1:  mov %rax, %rsi
    call perr
    mov $1, %edi
    SYS EXIT
