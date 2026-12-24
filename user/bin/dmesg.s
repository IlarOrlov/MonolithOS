# dmesg - kernel log
.include "user.inc"
FN main
    xor %edi, %edi
    call show_log
    ret
