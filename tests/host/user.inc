# Test builds only: user programs and libraries on the Linux host.  System
# calls go through host_sys in shim.s instead of the Monolith kernel.
.include "macros.inc"
.include "abi.inc"

.macro SYS nr
    mov $SYS_\nr, %eax
    call host_sys
.endm
.macro BSS sym, bytes
    .section .bss.\sym,"aw",@nobits
    .balign 16
    .globl \sym
\sym: .skip \bytes
    .previous
.endm
.macro PRINT s:vararg
    STR %rdi, \s
    call print
.endm
.macro PRINTF s:vararg
    STR %rdi, \s
    call printf
.endm
.macro DIE s:vararg
    STR %rdi, \s
    jmp die
.endm
