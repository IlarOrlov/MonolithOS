# clear
.include "user.inc"
FN main
    PRINT "\033[2J\033[H"
    xor %eax, %eax
    ret
