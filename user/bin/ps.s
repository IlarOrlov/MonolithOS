# ps - process list with owner, capabilities, memory and CPU time
.include "user.inc"
BSS rec, PI_SIZEOF
BSS caps, 8
FN main
    push %rbx
    push %r12
    PRINT "  PID  PPID USER       STATE CAPS     MEM   CPU  NAME\n"
    xor %ebx, %ebx
1:  mov %rbx, %rdi
    lea rec(%rip), %rsi
    SYS PROCLIST
    test %rax, %rax
    jle 9f
    mov %rax, %rbx
    mov rec+PI_CAPS(%rip), %ecx         # r w n s a x, "-" when missing
    lea capl(%rip), %rsi
    lea caps(%rip), %rdi
    mov $6, %edx
2:  mov (%rsi), %al
    shr $1, %ecx
    jc 3f
    mov $'-', %al
3:  mov %al, (%rdi)
    inc %rsi
    inc %rdi
    dec %edx
    jnz 2b
    mov rec+PI_UID(%rip), %edi
    call user_by_uid
    mov %rax, %rcx
    mov rec+PI_PID(%rip), %esi
    mov rec+PI_PPID(%rip), %edx
    mov rec+PI_STATE(%rip), %eax
    lea states(%rip), %r8
    lea (%r8,%rax,8), %r8
    PRINTF "%5u %5u %-10s %-5s "
    lea caps(%rip), %rsi
    mov rec+PI_PAGES(%rip), %edx
    shl $2, %edx
    PRINTF "%s %5uK "
    mov rec+PI_TICKS(%rip), %rax
    xor %edx, %edx
    mov $100, %ecx
    div %rcx
    mov %rax, %rsi
    lea rec+PI_NAME(%rip), %rcx
    PRINTF "%3u.%02u  %s\n"
    jmp 1b
9:  xor %eax, %eax
    pop %r12
    pop %rbx
    ret
.section .rodata
capl: .ascii "rwnsax"
.balign 8
states:
    .ascii "?\0\0\0\0\0\0\0run\0\0\0\0\0sleep\0\0\0done\0\0\0\0"
