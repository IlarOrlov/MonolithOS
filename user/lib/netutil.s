# Shared by the network tools.
.include "user.inc"

# parse_port(rdi string) -> eax 1..65535; CF otherwise
FN parse_port
    call parse_num
    jc 1f
    lea -1(%rax), %rcx
    cmp $65535, %rcx                    # CF set when in range
    cmc
1:  ret

# parse_cidr(rdi "a.b.c.d" or "a.b.c.d/len") -> eax address, edx mask, both in
# network order; CF on error.  Without a length the mask covers one host.
FN parse_cidr
    push %rbx
    push %r12
    sub $24, %rsp
    mov %rdi, %rbx
    mov $32, %r12d
    mov $'/', %esi
    call strchr
    test %rax, %rax
    jz 1f
    push %rax
    lea 1(%rax), %rdi
    call parse_num
    pop %rcx
    jc 9f
    cmp $32, %rax
    ja 8f
    mov %eax, %r12d
    mov %rcx, %rdx                      # copy the address part
    sub %rbx, %rdx
    cmp $16, %rdx
    jae 8f
    inc %rdx
    mov %rsp, %rdi
    mov %rbx, %rsi
    call strlcpy
    mov %rsp, %rbx
1:  mov %rbx, %rdi
    call parse_ip
    jc 9f
    mov %r12d, %edi
    push %rax
    call prefix_mask
    mov %eax, %edx
    pop %rax
    clc
    jmp 9f
8:  stc
9:  lea 24(%rsp), %rsp
    pop %r12
    pop %rbx
    ret

# prefix_mask(edi length) -> eax mask in network order
FN prefix_mask
    xor %eax, %eax
    test %edi, %edi
    jz 1f
    mov $32, %ecx
    sub %edi, %ecx
    mov $-1, %eax
    shl %cl, %eax
    bswap %eax
1:  ret

# mask_prefix(edi mask in network order) -> eax length
FN mask_prefix
    xor %eax, %eax
1:  test %edi, %edi
    jz 2f
    lea -1(%rdi), %ecx
    and %ecx, %edi
    inc %eax
    jmp 1b
2:  ret

# service_name(edi port) -> rax name, "" when unknown
FN service_name
    lea services(%rip), %rax
1:  movzwl (%rax), %ecx
    add $2, %rax
    test %ecx, %ecx
    jz 3f
    cmp %edi, %ecx
    je 3f
2:  cmpb $0, (%rax)
    lea 1(%rax), %rax
    jne 2b
    jmp 1b
3:  ret

# services: also the default port list of scan, in ascending order
.section .rodata
.globl services
services:
    .macro SV p, n
    .word \p
    .asciz "\n"
    .endm
    SV 21, "ftp"
    SV 22, "ssh"
    SV 23, "telnet"
    SV 25, "smtp"
    SV 53, "dns"
    SV 80, "http"
    SV 88, "kerberos"
    SV 110, "pop3"
    SV 111, "rpcbind"
    SV 135, "msrpc"
    SV 139, "netbios"
    SV 143, "imap"
    SV 389, "ldap"
    SV 443, "https"
    SV 445, "smb"
    SV 465, "smtps"
    SV 514, "syslog"
    SV 587, "submission"
    SV 631, "ipp"
    SV 636, "ldaps"
    SV 873, "rsync"
    SV 993, "imaps"
    SV 995, "pop3s"
    SV 1080, "socks"
    SV 1433, "mssql"
    SV 1521, "oracle"
    SV 1723, "pptp"
    SV 1883, "mqtt"
    SV 2049, "nfs"
    SV 2375, "docker"
    SV 3000, "dev-http"
    SV 3128, "squid"
    SV 3306, "mysql"
    SV 3389, "rdp"
    SV 5000, "dev-http"
    SV 5432, "postgresql"
    SV 5601, "kibana"
    SV 5672, "amqp"
    SV 5900, "vnc"
    SV 5985, "winrm"
    SV 6379, "redis"
    SV 6443, "kubernetes"
    SV 8000, "http-alt"
    SV 8080, "http-proxy"
    SV 8443, "https-alt"
    SV 8888, "http-alt"
    SV 9000, "http-alt"
    SV 9090, "prometheus"
    SV 9200, "elasticsearch"
    SV 11211, "memcached"
    SV 27017, "mongodb"
    .word 0
    .byte 0
