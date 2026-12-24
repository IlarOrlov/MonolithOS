# sniff [-x] [-c COUNT] [tcp|udp|icmp|arp] [port N] [host IP] - show packets
.include "user.inc"

BSS buf, 2048
BSS f_hex, 8
BSS want_proto, 8                       # 0 all, 1 icmp, 6 tcp, 17 udp, 256 arp
BSS want_port, 8
BSS want_host, 8
BSS flags, 16
BSS row, 128

FN main
    ENTER
    lea 8(%rsi), %rbx
    mov $-1, %r12                       # packets to show
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 5f
    add $8, %rbx
    .macro ARG word, label
    mov -8(%rbx), %rdi
    STR %rsi, "\word"
    call streq
    je \label
    .endm
    ARG -x, .Lhex
    ARG -c, .Lcount
    ARG port, .Lport
    ARG host, .Lhost
    mov $6, %ebp
    ARG tcp, 2f
    mov $17, %ebp
    ARG udp, 2f
    mov $1, %ebp
    ARG icmp, 2f
    mov $256, %ebp
    ARG arp, 2f
.Lusage:
    DIE "usage: sniff [-x] [-c COUNT] [tcp|udp|icmp|arp] [port N] [host IP]\n"
2:  mov %ebp, want_proto(%rip)
    jmp 1b
.Lhex:
    movb $1, f_hex(%rip)
    jmp 1b
.Lcount:
    call 3f
    call parse_num
    jc .Lusage
    mov %rax, %r12
    jmp 1b
.Lport:
    call 3f
    call parse_port
    jc .Lusage
    mov %eax, want_port(%rip)
    jmp 1b
.Lhost:
    call 3f
    call host_or_die
    mov %eax, want_host(%rip)
    jmp 1b
3:  mov (%rbx), %rdi                    # value of an option
    test %rdi, %rdi
    jz .Lusage
    add $8, %rbx
    ret

5:  STR %rdi, "sniff: capturing, ^C stops\n"
    call eprintf
6:  test %r12, %r12
    jz 9f
    lea buf(%rip), %rdi
    mov $2048, %esi
    mov $1000, %edx
    SYS SNIFF
    cmp $-ETIMEDOUT, %rax
    je 6b
    test %rax, %rax
    js 8f
    mov %rax, %r13                      # frame length
    call decode
    test %eax, %eax
    jz 6b
    dec %r12
    cmpb $0, f_hex(%rip)
    je 6b
    call dump
    jmp 6b
8:  cmp $-EINTR, %rax
    je 9f
    STR %rdi, "sniff"
    mov %rax, %rsi
    call perr
    LEAVE
    ret
9:  xor %eax, %eax
    LEAVE
    ret

stamp:                                  # seconds since boot
    SYS UPTIME
    xor %edx, %edx
    mov $1000, %ecx
    div %rcx
    mov %rax, %rsi
    PRINTF "%5u.%03u  "
    ret

# decode(r13 length) -> eax 1 when the packet passed the filter
decode:
    push %rbx
    push %rbp
    push %r12
    push %r14
    push %r15
    movzwl buf+12(%rip), %eax
    rol $8, %ax
    mov %eax, %r12d
    cmp $0x0806, %eax
    je .Larp
    cmp $0x0800, %eax
    je .Lip
    cmpl $0, want_proto(%rip)
    jne .Lskip
    cmpl $0, want_port(%rip)
    jne .Lskip
    cmpl $0, want_host(%rip)
    jne .Lskip
    call stamp
    mov %r12d, %esi
    mov %r13d, %edx
    PRINTF "ethertype %04x, %u bytes\n"
    jmp .Lshown

.Larp:
    mov want_proto(%rip), %eax
    and $~256, %eax
    or want_port(%rip), %eax
    jnz .Lskip
    cmp $42, %r13d
    jb .Lskip
    mov buf+28(%rip), %edi              # sender, target
    mov buf+38(%rip), %esi
    call host_match
    jne .Lskip
    call stamp
    mov buf+38(%rip), %esi
    mov buf+28(%rip), %edx
    cmpb $1, buf+21(%rip)
    jne 1f
    PRINTF "ARP   who has %i? tell %i\n"
    jmp .Lshown
1:  mov %edx, %esi
    movzbl buf+22(%rip), %edx
    movzbl buf+23(%rip), %ecx
    movzbl buf+24(%rip), %r8d
    PRINTF "ARP   %i is at %02x:%02x:%02x:"
    movzbl buf+25(%rip), %esi
    movzbl buf+26(%rip), %edx
    movzbl buf+27(%rip), %ecx
    PRINTF "%02x:%02x:%02x\n"
    jmp .Lshown

.Lip:
    cmp $34, %r13d
    jb .Lskip
    movzbl buf+14(%rip), %ebp
    and $15, %ebp
    shl $2, %ebp                        # header length
    cmp $20, %ebp
    jb .Lskip
    movzbl buf+23(%rip), %r12d          # protocol
    mov want_proto(%rip), %eax
    test %eax, %eax
    jz 2f
    cmp %eax, %r12d
    jne .Lskip
2:  mov buf+26(%rip), %edi
    mov buf+30(%rip), %esi
    call host_match
    jne .Lskip
    lea buf+14(%rip), %rbx              # transport header
    add %rbp, %rbx
    movzwl buf+16(%rip), %r14d          # payload length
    rol $8, %r14w
    sub %ebp, %r14d
    js .Lskip
    lea 14(%rbp,%r14), %eax
    cmp %r13d, %eax
    ja .Lskip
    cmp $8, %r14d
    jb .Lother
    cmp $1, %r12d
    je .Licmp
    cmp $17, %r12d
    je 3f
    cmp $6, %r12d
    jne .Lother
    cmp $20, %r14d
    jb .Lother
3:  movzwl (%rbx), %r15d                # ports
    rol $8, %r15w
    movzwl 2(%rbx), %ebp
    rol $8, %bp
    mov want_port(%rip), %eax
    test %eax, %eax
    jz 4f
    cmp %eax, %r15d
    je 4f
    cmp %eax, %ebp
    jne .Lskip
4:  call stamp
    STR %rsi, "UDP "
    cmp $17, %r12d
    je 5f
    STR %rsi, "TCP "
5:  mov buf+26(%rip), %edx
    mov %r15d, %ecx
    mov buf+30(%rip), %r8d
    mov %ebp, %r9d
    PRINTF "%s  %i:%u > %i:%u"
    cmp $17, %r12d
    jne 6f
    lea -8(%r14), %esi
    PRINTF "  %u bytes\n"
    jmp .Lshown
6:  movzbl 13(%rbx), %eax               # flags
    lea flags(%rip), %rdi
    lea letters(%rip), %rsi
    mov $6, %ecx
7:  shr $1, %eax
    jnc 71f
    mov (%rsi), %dl
    mov %dl, (%rdi)
    inc %rdi
71: inc %rsi
    dec %ecx
    jnz 7b
    movb $0, (%rdi)
    movzbl 12(%rbx), %eax
    shr $4, %eax
    shl $2, %eax
    mov %r14d, %r9d
    sub %eax, %r9d
    lea flags(%rip), %rsi
    mov 4(%rbx), %edx
    bswap %edx
    mov 8(%rbx), %ecx
    bswap %ecx
    movzwl 14(%rbx), %r8d
    rol $8, %r8w
    PRINTF "  [%s] seq %u ack %u win %u, %u bytes\n"
    jmp .Lshown

.Licmp:
    cmpl $0, want_port(%rip)
    jne .Lskip
    call stamp
    STR %rcx, "echo reply"
    movzbl (%rbx), %eax
    test %eax, %eax
    jz 8f
    STR %rcx, "echo request"
    cmp $8, %eax
    je 8f
    STR %rcx, "unreachable"
    cmp $3, %eax
    je 8f
    STR %rcx, "time exceeded"
    cmp $11, %eax
    je 8f
    STR %rcx, "message"
8:  mov buf+26(%rip), %esi
    mov buf+30(%rip), %edx
    lea -8(%r14), %r8d
    PRINTF "ICMP  %i > %i  %s, %u bytes\n"
    jmp .Lshown

.Lother:
    cmpl $0, want_port(%rip)
    jne .Lskip
    call stamp
    mov %r12d, %esi
    mov buf+26(%rip), %edx
    mov buf+30(%rip), %ecx
    mov %r14d, %r8d
    PRINTF "IP    protocol %u  %i > %i, %u bytes\n"
.Lshown:
    mov $1, %eax
    jmp 9f
.Lskip:
    xor %eax, %eax
9:  pop %r15
    pop %r14
    pop %r12
    pop %rbp
    pop %rbx
    ret

host_match:                             # edi, esi addresses -> ZF
    mov want_host(%rip), %eax
    test %eax, %eax
    jz 1f
    cmp %eax, %edi
    je 1f
    cmp %eax, %esi
1:  ret

dump:                                   # the whole frame, 16 bytes per line
    push %rbx
    push %rbp
    push %r12
    xor %ebx, %ebx
1:  cmp %r13d, %ebx
    jae 9f
    mov %ebx, %esi
    PRINTF "      %04x  "
    lea row(%rip), %r12
    mov $16, %ebp
2:  cmp %r13d, %ebx
    jae 3f
    lea buf(%rip), %rsi
    add %rbx, %rsi
    mov %r12, %rdi
    mov $1, %edx
    call hex_encode
    movb $' ', (%rdi)
    lea 1(%rdi), %r12
    inc %ebx
    dec %ebp
    jnz 2b
3:  movb $10, (%r12)
    lea row(%rip), %rsi
    lea 1(%r12), %rdx
    sub %rsi, %rdx
    call out
    jmp 1b
9:  pop %r12
    pop %rbp
    pop %rbx
    ret
.section .rodata
letters: .ascii "FSRPAU"
