# net                               show the interface
# net dhcp                          configure by DHCP and keep the lease renewed
# net set IP/PREFIX [GATEWAY [DNS]] configure by hand
# net down                          remove the address
.include "user.inc"

BSS nc, 32                              # current settings
BSS new, 32                             # settings being built
BSS pkt, 1024
BSS from, 16
BSS xid, 8
BSS server, 8                           # DHCP server identifier
BSS lease, 8
BSS sock, 8
BSS gen, 8                              # generation of the settings we made

FN main
    push %rbx
    push %r12
    push %r13
    mov %rdi, %r12
    mov %rsi, %rbx
    xor %edi, %edi
    lea nc(%rip), %rsi
    SYS NETCFG
    cmp $1, %r12
    jbe .Lshow
    mov 8(%rbx), %rdi
    STR %rsi, "show"
    call streq
    je .Lshow
    mov 8(%rbx), %rdi
    STR %rsi, "dhcp"
    call streq
    je .Ldhcp
    mov 8(%rbx), %rdi
    STR %rsi, "set"
    call streq
    je .Lset
    mov 8(%rbx), %rdi
    STR %rsi, "down"
    call streq
    je apply
.Lusage:
    DIE "usage: net [show] | dhcp | set IP/PREFIX [GATEWAY [DNS]] | down\n"
.Lout:
    xor %eax, %eax
    pop %r13
    pop %r12
    pop %rbx
    ret

.Lshow:
    cmpb $0, nc+NC_UP(%rip)
    jne 1f
    PRINT "eth0      no supported adapter\n"
    jmp 2f
1:  PRINT "eth0      Intel 82540EM, "
    movzbl nc+NC_MAC(%rip), %esi
    movzbl nc+NC_MAC+1(%rip), %edx
    movzbl nc+NC_MAC+2(%rip), %ecx
    PRINTF "%02x:%02x:%02x:"
    movzbl nc+NC_MAC+3(%rip), %esi
    movzbl nc+NC_MAC+4(%rip), %edx
    movzbl nc+NC_MAC+5(%rip), %ecx
    PRINTF "%02x:%02x:%02x\n"
2:  mov nc+NC_MASK(%rip), %edi
    call mask_prefix
    mov nc+NC_IP(%rip), %esi
    mov %eax, %edx
    PRINTF "address   %i/%u\n"
    mov nc+NC_GW(%rip), %esi
    PRINTF "gateway   %i\n"
    mov nc+NC_DNS(%rip), %esi
    PRINTF "dns       %i\n"
    mov nc+NC_RX(%rip), %esi
    mov nc+NC_TX(%rip), %edx
    PRINTF "packets   %u in, %u out\n"
    jmp .Lout

.Lset:
    mov 16(%rbx), %rdi
    test %rdi, %rdi
    jz .Lusage
    call parse_cidr
    jc .Lusage
    mov %eax, new+NC_IP(%rip)
    mov %edx, new+NC_MASK(%rip)
    mov 24(%rbx), %rdi
    test %rdi, %rdi
    jz apply
    call parse_ip
    jc .Lusage
    mov %eax, new+NC_GW(%rip)
    mov %eax, new+NC_DNS(%rip)
    mov 32(%rbx), %rdi
    test %rdi, %rdi
    jz apply
    call parse_ip
    jc .Lusage
    mov %eax, new+NC_DNS(%rip)
apply:
    call commit
    jmp .Lout
commit:                                 # install "new"
    mov $1, %edi
    lea new(%rip), %rsi
    SYS NETCFG
    test %rax, %rax
    js 1f
    ret
1:  STR %rdi, "net"
    mov %rax, %rsi
    call perr
    mov $1, %edi
    SYS EXIT

# In the foreground: replace a client that is running and wait for the result
# of the new one, which stays in the background to renew the lease.
.Ldhcp:
    mov 16(%rbx), %rdi
    test %rdi, %rdi
    jz 1f
    STR %rsi, "-k"
    call streq
    jne .Lusage
    jmp .Lclient
1:  cmpb $0, nc+NC_UP(%rip)
    jne 2f
    DIE "net: no supported adapter\n"
2:  mov nc(%rip), %rax                  # setting anything tells the old client
    mov %rax, new(%rip)                 # to leave
    mov nc+8(%rip), %rax
    mov %rax, new+8(%rip)
    call commit
    call refresh
    movzbl nc+NC_GEN(%rip), %r12d
    sub $32, %rsp
    STR %rdi, "/bin/net"
    STR %rax, "net"
    mov %rax, (%rsp)
    STR %rax, "dhcp"
    mov %rax, 8(%rsp)
    STR %rax, "-k"
    mov %rax, 16(%rsp)
    movq $0, 24(%rsp)
    mov %rsp, %rsi
    lea closed(%rip), %rdx
    mov $SP_BG, %r10d
    mov $CAP_ALL, %r8d
    SYS SPAWN
    add $32, %rsp
    test %rax, %rax
    js .Lnet_err
    mov $100, %r13d                     # ten seconds
3:  mov $100, %edi
    SYS SLEEP
    call refresh
    cmp nc+NC_GEN(%rip), %r12b
    jne 4f
    dec %r13d
    jnz 3b
    DIE "net: no answer from a DHCP server yet, still trying in the background\n"
4:  mov nc+NC_MASK(%rip), %edi
    call mask_prefix
    mov nc+NC_IP(%rip), %esi
    mov %eax, %edx
    mov nc+NC_GW(%rip), %ecx
    mov nc+NC_DNS(%rip), %r8d
    PRINTF "address %i/%u, gateway %i, dns %i\n"
    jmp .Lout

refresh:
    xor %edi, %edi
    lea nc(%rip), %rsi
    SYS NETCFG
    ret

# The client itself.  It leaves as soon as somebody else has changed the
# settings: the administrator always wins.
.Lclient:
    cmpb $0, nc+NC_UP(%rip)
    je .Lout
    mov nc+NC_GEN(%rip), %al
    mov %al, gen(%rip)
    mov $60, %r12d                      # the previous client needs a moment
1:  mov $68, %edi
    SYS UDP_OPEN
    test %rax, %rax
    jns 2f
    cmp $-EADDRINUSE, %rax
    jne .Lnet_err
    mov $100, %edi
    SYS SLEEP
    dec %r12d
    jnz 1b
    DIE "net: another DHCP client is running\n"
2:  mov %eax, sock(%rip)
3:  call acquire
    test %eax, %eax
    jz 4f
    mov $15, %edi                       # nobody answered, try again
    call rest
    jmp 3b
4:  call replaced
    call commit
    call refresh
    mov nc+NC_GEN(%rip), %al
    mov %al, gen(%rip)
    mov lease(%rip), %eax               # renew after half of the lease
    cmp $-1, %eax
    je .Lout                            # granted for ever
    shr $1, %eax
    cmp $30, %eax
    jae 5f
    mov $30, %eax
5:  cmp $86400, %eax
    jbe 6f
    mov $86400, %eax
6:  mov %eax, %edi
    call rest
    jmp 3b
.Lnet_err:
    STR %rdi, "net dhcp"
    mov %rax, %rsi
    call perr
    mov $1, %edi
    SYS EXIT

replaced:                               # leave if the settings are not ours
    call refresh
    mov gen(%rip), %al
    cmp nc+NC_GEN(%rip), %al
    jne 1f
    ret
1:  xor %edi, %edi
    SYS EXIT

rest:                                   # edi seconds, unless replaced
    push %rbx
    lea (%rdi,%rdi), %ebx
1:  mov $500, %edi
    SYS SLEEP
    call replaced
    dec %ebx
    jnz 1b
    pop %rbx
    ret

# acquire() -> eax 0 with "new" and "lease" filled in, 1 when nobody answered
acquire:
    push %rbx
    mov $5, %ebx                        # attempts
1:  call replaced
    xor %eax, %eax
    lea new(%rip), %rdi
    mov $4, %ecx
    rep stosq
    lea xid(%rip), %rdi
    mov $4, %esi
    SYS RANDOM
    mov $1, %edi                        # DISCOVER
    call transmit
    mov $2, %edi                        # OFFER
    call receive
    jc 3f
    call parse                          # take the offered address and server
    mov $3, %edi                        # REQUEST
    call transmit
    mov $5, %edi                        # ACK
    call receive
    jc 3f
    call parse
    call plausible
    jc 3f
    xor %eax, %eax
    pop %rbx
    ret
3:  dec %ebx
    jnz 1b
    mov $1, %eax
    pop %rbx
    ret

# plausible() -> CF when "new" cannot be the address of a machine
plausible:
    movzbl new+NC_IP(%rip), %eax        # first octet
    test %eax, %eax
    jz 8f
    cmp $127, %eax
    je 8f
    cmp $224, %eax
    jae 8f
    mov new+NC_MASK(%rip), %eax         # ones, then zeros
    bswap %eax
    test %eax, %eax
    jz 1f
    not %eax
    lea 1(%rax), %edx
    test %eax, %edx
    jz 2f
1:  movl $0x00ffffff, new+NC_MASK(%rip) # missing or nonsense: /24
2:  mov new+NC_GW(%rip), %eax
    cmpl $0, new+NC_DNS(%rip)
    jne 3f
    mov %eax, new+NC_DNS(%rip)
3:  clc
    ret
8:  stc
    ret

# transmit(edi message type): broadcast a DHCP request
transmit:
    push %rbx
    mov %edi, %ebx
    lea pkt(%rip), %rdi
    xor %eax, %eax
    mov $1024/8, %ecx
    rep stosq
    movl $0x00060101, pkt(%rip)         # request, Ethernet, 6 byte address
    mov xid(%rip), %eax
    mov %eax, pkt+4(%rip)
    movw $0x0080, pkt+10(%rip)          # answer by broadcast
    mov nc+NC_MAC(%rip), %eax
    mov %eax, pkt+28(%rip)
    mov nc+NC_MAC+4(%rip), %ax
    mov %ax, pkt+32(%rip)
    movl $0x63538263, pkt+236(%rip)     # magic cookie
    lea pkt+240(%rip), %rdi
    movw $0x0135, (%rdi)                # option 53: message type
    mov %bl, 2(%rdi)
    add $3, %rdi
    cmp $3, %ebx
    jne 1f
    movw $0x0432, (%rdi)                # 50: requested address
    mov new+NC_IP(%rip), %eax
    mov %eax, 2(%rdi)
    movw $0x0436, 6(%rdi)               # 54: chosen server
    mov server(%rip), %eax
    mov %eax, 8(%rdi)
    add $12, %rdi
1:  movl $0x03010437, (%rdi)            # 55: want mask, router, dns, lease
    movw $0x3306, 4(%rdi)
    movb $0xff, 6(%rdi)
    mov sock(%rip), %edi
    lea pkt(%rip), %rsi
    mov $300, %edx
    mov $0xffffffff, %r10d
    mov $67, %r8d
    SYS SENDTO
    pop %rbx
    ret

# receive(edi wanted type) -> CF when it did not arrive in time
receive:
    push %rbx
    push %r12
    push %r13
    mov %edi, %ebx
    mov $8, %r12d                       # packets to look at
1:  dec %r12d
    js 8f
    mov sock(%rip), %edi
    lea pkt(%rip), %rsi
    mov $1023, %edx
    mov $1500, %r10d
    lea from(%rip), %r8
    SYS RECVFROM
    test %rax, %rax
    js 8f
    mov %rax, %r13
    cmp $241, %rax
    jb 1b
    cmpb $2, pkt(%rip)
    jne 1b
    mov xid(%rip), %eax
    cmp %eax, pkt+4(%rip)
    jne 1b
    cmpl $0x63538263, pkt+236(%rip)
    jne 1b
    lea pkt(%rip), %rsi                 # rsi..r13: options
    add %rsi, %r13
    add $240, %rsi
    mov %r13, pkt_end(%rip)
    mov $53, %edi
    call option
    test %rax, %rax
    jz 1b
    cmp %bl, (%rax)
    jne 1b
    clc
    jmp 9f
8:  stc
9:  pop %r13
    pop %r12
    pop %rbx
    ret
BSS pkt_end, 8

# option(edi code) -> rax data, ecx length; rax 0 when absent or damaged
option:
    lea pkt+240(%rip), %rax
    mov pkt_end(%rip), %rdx
1:  lea 2(%rax), %rsi
    cmp %rdx, %rsi
    ja 8f
    movzbl (%rax), %r8d
    cmp $0xff, %r8d
    je 8f
    test %r8d, %r8d
    jnz 2f
    inc %rax                            # padding
    jmp 1b
2:  movzbl 1(%rax), %ecx
    add $2, %rax
    lea (%rax,%rcx), %rsi
    cmp %rdx, %rsi
    ja 8f
    cmp %edi, %r8d
    je 9f
    mov %rsi, %rax
    jmp 1b
8:  xor %eax, %eax
9:  ret

parse:                                  # pkt -> new, server, lease
    mov pkt+16(%rip), %eax
    mov %eax, new+NC_IP(%rip)
    lea popts(%rip), %r9
1:  movzbl (%r9), %edi
    test %edi, %edi
    jz 2f
    call option
    test %rax, %rax
    jz 11f
    cmp $4, %ecx
    jb 11f
    mov (%rax), %eax
    movzbl 1(%r9), %ecx
    lea new(%rip), %rdx
    mov %eax, (%rdx,%rcx)
11: add $2, %r9
    jmp 1b
2:  mov new+NC_MAC(%rip), %eax          # scratch slots behind the settings
    mov %eax, server(%rip)
    mov new+NC_RX(%rip), %eax
    bswap %eax
    mov %eax, lease(%rip)
    ret
.section .rodata
.balign 4
closed: .long -1, -1, -1
popts:                                  # option, offset in "new"
    .byte 1, NC_MASK, 3, NC_GW, 6, NC_DNS, 54, NC_MAC, 51, NC_RX, 0
