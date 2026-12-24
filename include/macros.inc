# Shared assembler macros (AT&T, x86-64).

# FN name - open a global function in its own section so the linker can
# discard whatever a program does not use.
.macro FN name
    .section .text.\name,"ax",@progbits
    .balign 16
    .globl \name
    .type \name,@function
\name:
.endm

# STR reg, "text" - load the address of a read-only string literal.
.macro STR reg, s:vararg
    .pushsection .rodata
.Lstr\@:
    .asciz \s
    .popsection
    lea .Lstr\@(%rip), \reg
.endm

# Save / restore every callee-saved register.
.macro ENTER
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
.endm
.macro LEAVE
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
.endm
