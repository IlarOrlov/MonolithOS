# date [-s] - current time (UTC); -s prints seconds since 1970
.include "user.inc"
BSS buf, 24
FN main
    SYS TIME
    mov %rax, %rsi
    cmp $1, %rdi
    ja 1f
    lea buf(%rip), %rdi
    call fmt_time
    lea buf(%rip), %rsi
    PRINTF "%s UTC\n"
    jmp 2f
1:  PRINTF "%u\n"
2:  xor %eax, %eax
    ret
