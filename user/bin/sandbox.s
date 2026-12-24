# sandbox [-c CAPS] COMMAND [ARGS...] - run a program with fewer rights
#   CAPS  comma separated: read write net spawn admin raw, or none.
#         The default is "read".  Children inherit the limits, nothing can lift
#         them again, and set-uid programs do not gain root inside.
.include "user.inc"
BSS path, 512
FN main
    push %rbx
    push %r12
    lea 8(%rsi), %rbx
    mov $CAP_READ, %r12d
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    STR %rsi, "-c"
    call streq
    jne 1f
    mov 8(%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    call caps
    jc 7f
    mov %eax, %r12d
    add $16, %rbx
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
1:  cmpb $'-', (%rdi)
    je 9f
    lea path(%rip), %rsi
    call find_prog
    mov %rax, %rdi
    mov %rbx, %rsi
    xor %edx, %edx
    xor %r10d, %r10d
    mov %r12d, %r8d
    SYS SPAWN
    test %rax, %rax
    js 8f
    mov %eax, %edi
    call wait_for
    pop %r12
    pop %rbx
    ret
7:  DIE "sandbox: capabilities are read write net spawn admin raw none\n"
8:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    pop %r12
    pop %rbx
    ret
9:  DIE "usage: sandbox [-c read,write,net,spawn,admin,raw|none] COMMAND [ARGS...]\n"

caps:                                   # rdi list -> eax mask; CF when unknown
    xor %eax, %eax
1:  lea names(%rip), %rsi
2:  mov (%rsi), %cl                     # mask, name
    test %cl, %cl
    jz 8f
    xor %edx, %edx
3:  mov 1(%rsi,%rdx), %r8b
    mov (%rdi,%rdx), %r9b
    test %r8b, %r8b
    jz 4f
    inc %edx
    cmp %r8b, %r9b
    je 3b
5:  add $8, %rsi
    jmp 2b
4:  test %r9b, %r9b
    jz 6f
    cmp $',', %r9b
    jne 5b
6:  and $CAP_ALL, %ecx                  # "none" has a bit of its own
    or %ecx, %eax
    lea 1(%rdi,%rdx), %rdi
    test %r9b, %r9b
    jnz 1b
    clc
    ret
8:  stc
    ret
.section .rodata
names:
    .macro CAP bit, name
98: .byte \bit
    .ascii "\name"
    .org 98b+8, 0
    .endm
    CAP CAP_READ, read
    CAP CAP_WRITE, write
    CAP CAP_NET, net
    CAP CAP_SPAWN, spawn
    CAP CAP_ADMIN, admin
    CAP CAP_RAW, raw
    CAP 64, none
    .byte 0
