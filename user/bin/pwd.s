# pwd
.include "user.inc"
BSS buf, 256
FN main
    lea buf(%rip), %rdi
    mov $256, %esi
    SYS GETCWD
    lea buf(%rip), %rsi
    PRINTF "%s\n"
    xor %eax, %eax
    ret
