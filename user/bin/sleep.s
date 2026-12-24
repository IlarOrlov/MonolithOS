# sleep SECONDS
.include "user.inc"
FN main
    cmp $2, %rdi
    jne 9f
    mov 8(%rsi), %rdi
    call parse_num
    jc 9f
    cmp $360000, %rax
    ja 9f
    imul $1000, %rax, %rdi
    SYS SLEEP
    xor %eax, %eax
    ret
9:  DIE "usage: sleep SECONDS\n"
