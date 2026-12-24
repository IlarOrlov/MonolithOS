# mono - system overview
.include "user.inc"
BSS si, SI_SIZEOF
BSS nc, 32
FN main
    push %rbx
    push %r12
    lea si(%rip), %rdi
    SYS SYSINFO
    xor %edi, %edi
    lea nc(%rip), %rsi
    SYS NETCFG
    PRINT "\033[1;36m   ________\n  |        |     \033[0mMonolith 1.0 x86_64\n"
    lea si+SI_CPU(%rip), %rsi
1:  cmpb $' ', (%rsi)                   # some CPUs pad the brand string
    jne 2f
    inc %rsi
    jmp 1b
2:  PRINTF "\033[1;36m  |  MONO  |\033[0m     cpu       %s\n"
    mov si+SI_UPMS(%rip), %rax
    xor %edx, %edx
    mov $1000, %ecx
    div %rcx
    xor %edx, %edx
    mov $60, %ecx
    div %rcx
    mov %rdx, %r8
    xor %edx, %edx
    div %rcx
    mov %rdx, %rcx
    xor %edx, %edx
    mov $24, %esi
    div %rsi
    mov %rax, %rsi
    PRINTF "\033[1;36m  |        |\033[0m     uptime    %u days %02u:%02u:%02u\n"
    mov si+SI_MEMTOTAL(%rip), %rdx
    mov %rdx, %rsi
    sub si+SI_MEMFREE(%rip), %rsi
    shl $2, %rsi
    shr $8, %rdx
    PRINTF "\033[1;36m  |        |\033[0m     memory    %u KiB of %u MiB used\n"
    mov si+SI_FSTOTAL(%rip), %rdx
    mov %rdx, %rsi
    sub si+SI_FSFREE(%rip), %rsi
    shl $2, %rsi
    shl $2, %rdx
    STR %rcx, "MonoFS on disk"
    testl $SF_DISK, si+SI_FLAGS(%rip)
    jnz 3f
    STR %rcx, "RAM disk, not saved"
3:  PRINTF "\033[1;36m  |        |\033[0m     storage   %u of %u KiB used (%s)\n"
    mov si+SI_TASKS(%rip), %rsi
    mov si+SI_SWITCHES(%rip), %rdx
    mov si+SI_SYSCALLS(%rip), %rcx
    PRINTF "\033[1;36m  |        |\033[0m     activity  %u tasks, %u switches, %u syscalls\n"
    cmpb $0, nc+NC_UP(%rip)
    jne 4f
    PRINT "\033[1;36m  |        |\033[0m     network   no adapter\n"
    jmp 5f
4:  mov nc+NC_IP(%rip), %esi
    mov nc+NC_RX(%rip), %edx
    mov nc+NC_TX(%rip), %ecx
    PRINTF "\033[1;36m  |        |\033[0m     network   %i, %u packets in, %u out\n"
5:  PRINT "\033[1;36m  |________|\033[0m     security  W^X ASLR caps firewall"
    mov si+SI_FLAGS(%rip), %ebx
    lea feats(%rip), %r12
6:  mov (%r12), %al
    test %al, %al
    jz 8f
    test %al, %bl
    jz 7f
    lea 1(%r12), %rsi
    PRINTF " %s"
7:  add $8, %r12
    jmp 6b
8:  PRINT "\n\n"
    xor %eax, %eax
    pop %r12
    pop %rbx
    ret
.section .rodata
feats:
    .byte SF_NX
    .ascii "NX\0\0\0\0\0"
    .byte SF_SMEP
    .ascii "SMEP\0\0\0"
    .byte SF_SMAP
    .ascii "SMAP\0\0\0"
    .byte SF_UMIP
    .ascii "UMIP\0\0\0"
    .byte SF_RDRAND
    .ascii "RDRAND\0"
    .byte 0
