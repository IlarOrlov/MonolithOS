# Helpers for user programs.  Library calls follow the System V convention:
# arguments in rdi rsi rdx rcx r8 r9, rbx rbp r12-r15 preserved.
.include "macros.inc"
.include "abi.inc"

.macro SYS nr
    mov $SYS_\nr, %eax
    syscall
.endm
.macro BSS sym, bytes
    .section .bss.\sym,"aw",@nobits
    .balign 16
    .globl \sym
\sym: .skip \bytes
    .previous
.endm
# PRINT "text"          PRINTF "fmt", with arguments already in rsi, rdx, ...
.macro PRINT s:vararg
    STR %rdi, \s
    call print
.endm
.macro PRINTF s:vararg
    STR %rdi, \s
    call printf
.endm
# DIE "fmt": message on stderr, exit status 1
.macro DIE s:vararg
    STR %rdi, \s
    jmp die
.endm

# getkey() results above the plain characters
.set K_UP, 256
.set K_DOWN, 257
.set K_RIGHT, 258
.set K_LEFT, 259
.set K_HOME, 260
.set K_END, 261
.set K_PGUP, 262
.set K_PGDN, 263
.set K_DEL, 264
