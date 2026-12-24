# Program start: the kernel enters with rdi = argc, rsi = argv.
.include "user.inc"
FN _start
    xor %ebp, %ebp
    call main
    mov %eax, %edi
    jmp exit
FN exit
    SYS EXIT
