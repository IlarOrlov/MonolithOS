# uptime - time since boot, processes and processor use
.include "user.inc"
BSS si, SI_SIZEOF
FN main
    push %rbx
    lea si(%rip), %rdi
    SYS SYSINFO
    mov si+SI_UPMS(%rip), %rbx
    mov %rbx, %rax
    xor %edx, %edx
    mov $1000, %ecx
    div %rcx
    xor %edx, %edx
    mov $60, %ecx
    div %rcx
    mov %rdx, %r8                       # seconds
    xor %edx, %edx
    div %rcx
    mov %rdx, %rcx                      # minutes
    xor %edx, %edx
    mov $24, %esi
    div %rsi
    mov %rax, %rsi
    mov si+SI_TASKS(%rip), %r9
    PRINTF "up %u days %02u:%02u:%02u, %u processes"
    mov si+SI_IDLE(%rip), %rax          # ticks of 10 ms
    imul $1000, %rax, %rax
    xor %edx, %edx
    or $1, %rbx
    div %rbx
    mov $100, %esi
    sub %rax, %rsi
    jns 1f
    xor %esi, %esi
1:  PRINTF ", processor %u%% busy since boot\n"
    xor %eax, %eax
    pop %rbx
    ret
