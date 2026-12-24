# power off | reboot
.include "user.inc"
FN main
    cmp $2, %rdi
    jne 8f
    mov 8(%rsi), %rdi
    push %rdi
    STR %rsi, "off"
    call streq
    pop %rdi
    mov $0, %r8d
    je 1f
    STR %rsi, "reboot"
    call streq
    jne 8f
    mov $1, %r8d
1:  mov %r8d, %edi
    SYS POWER
    STR %rdi, "power"
    mov %rax, %rsi
    jmp perr
8:  DIE "usage: power off | reboot\n"
