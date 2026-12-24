# elf FILE... - what is inside an ELF program and how well it is protected
.include "user.inc"

.set E_TYPE, 16
.set E_MACHINE, 18
.set E_ENTRY, 24
.set E_PHOFF, 32
.set E_SHOFF, 40
.set E_PHENTSIZE, 54
.set E_PHNUM, 56
.set E_SHENTSIZE, 58
.set E_SHNUM, 60
.set SHT_SYMTAB, 2
.set P_TYPE, 0
.set P_FLAGS, 4
.set P_OFFSET, 8
.set P_VADDR, 16
.set P_FILESZ, 32
.set P_MEMSZ, 40
.set PT_LOAD, 1
.set PT_DYNAMIC, 2
.set PT_INTERP, 3
.set PT_NOTE, 4
.set PT_PHDR, 6
.set PT_TLS, 7
.set PT_GNU_STACK, 0x6474e551
.set PT_GNU_RELRO, 0x6474e552

# findings, r12
.set F_WX, 1
.set F_INTERP, 2
.set F_STACK_NX, 4
.set F_STACK_X, 8
.set F_DYNAMIC, 16
.set F_SYMBOLS, 32

BSS perms, 8

FN main
    ENTER
    lea 8(%rsi), %rbx
    xor %r15d, %r15d
    cmpq $0, (%rbx)
    je 9f
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 8f
    call slurp
    test %rax, %rax
    js 2f
    mov %rax, %rbp
    mov %rdx, %r13
    call inspect
    jnc 3f
    mov (%rbx), %rsi
    STR %rdi, "%s: not a 64-bit ELF file\n"
    call eprintf
    mov $1, %r15d
    jmp 3f
2:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %r15d
3:  add $8, %rbx
    jmp 1b
8:  mov %r15d, %eax
    LEAVE
    ret
9:  DIE "usage: elf FILE...\n"

# inspect(): rbp file, r13 size, rbx -> name; CF when it is no ELF64 file
inspect:
    cmp $64, %r13
    jb 9f
    cmpl $0x464c457f, (%rbp)
    jne 9f
    cmpw $0x0102, 4(%rbp)               # 64 bit, little endian
    jne 9f
    mov (%rbx), %rsi
    mov %r13, %rdx
    PRINTF "%s: ELF64, %u bytes\n"
    movzwl E_TYPE(%rbp), %eax
    STR %rsi, "relocatable object"
    cmp $1, %eax
    je 1f
    STR %rsi, "program at a fixed address"
    cmp $2, %eax
    je 1f
    STR %rsi, "position independent"
    cmp $3, %eax
    je 1f
    STR %rsi, "core dump"
    cmp $4, %eax
    je 1f
    STR %rsi, "unknown type"
1:  STR %rdx, "x86-64"
    cmpw $62, E_MACHINE(%rbp)
    je 2f
    STR %rdx, "another processor"
2:  mov E_ENTRY(%rbp), %rcx
    PRINTF "  kind      %s, for %s, entry 0x%x\n"
    xor %r12d, %r12d
    movzwl E_PHNUM(%rbp), %r14d
    test %r14d, %r14d
    jz 7f
    mov E_PHOFF(%rbp), %rax             # the table must lie inside the file
    cmp %r13, %rax
    ja 8f
    cmpw $56, E_PHENTSIZE(%rbp)
    jne 8f
    mov %r14, %rcx
    imul $56, %rcx, %rcx
    add %rax, %rcx
    cmp %r13, %rcx
    ja 8f
    PRINT "  segment   offset      address        in file  in memory  access\n"
    push %rbx
    mov E_PHOFF(%rbp), %rbx
    add %rbp, %rbx
3:  call segment
    add $56, %rbx
    dec %r14d
    jnz 3b
    pop %rbx
7:  mov E_SHOFF(%rbp), %rax             # look for a symbol table
    movzwl E_SHNUM(%rbp), %ecx
    cmp %r13, %rax
    ja 72f
    cmpw $64, E_SHENTSIZE(%rbp)
    jne 72f
71: add $64, %rax
    dec %ecx
    js 72f
    cmp %r13, %rax
    ja 72f
    cmpl $SHT_SYMTAB, 4-64(%rbp,%rax)
    jne 71b
    or $F_SYMBOLS, %r12d
72: call verdict
    clc
    ret
8:  PRINT "  damaged: the segment table lies outside the file\n"
    clc
    ret
9:  stc
    ret

segment:                                # rbx program header
    mov P_FLAGS(%rbx), %eax
    movl $0x2d2d2d, perms(%rip)
    test $4, %al
    jz 1f
    movb $'r', perms(%rip)
1:  test $2, %al
    jz 2f
    movb $'w', perms+1(%rip)
2:  test $1, %al
    jz 3f
    movb $'x', perms+2(%rip)
3:  mov P_TYPE(%rbx), %ecx
    STR %rsi, "LOAD"
    cmp $PT_LOAD, %ecx
    jne 4f
    not %eax                            # writable and executable?
    test $3, %al
    jnz 5f
    or $F_WX, %r12d
    jmp 5f
4:  STR %rsi, "INTERP"
    cmp $PT_INTERP, %ecx
    jne 41f
    or $F_INTERP, %r12d
    jmp 5f
41: STR %rsi, "DYNAMIC"
    cmp $PT_DYNAMIC, %ecx
    jne 42f
    or $F_DYNAMIC, %r12d
    jmp 5f
42: STR %rsi, "STACK"
    cmp $PT_GNU_STACK, %ecx
    jne 44f
    or $F_STACK_X, %r12d
    test $1, %al
    jnz 5f
    xor $F_STACK_X|F_STACK_NX, %r12d
    jmp 5f
44: STR %rsi, "RELRO"
    cmp $PT_GNU_RELRO, %ecx
    je 5f
    STR %rsi, "PHDR"
    cmp $PT_PHDR, %ecx
    je 5f
    STR %rsi, "NOTE"
    cmp $PT_NOTE, %ecx
    je 5f
    STR %rsi, "TLS"
    cmp $PT_TLS, %ecx
    je 5f
    STR %rsi, "other"
5:  mov P_OFFSET(%rbx), %rdx
    mov P_VADDR(%rbx), %rcx
    mov P_FILESZ(%rbx), %r8
    mov P_MEMSZ(%rbx), %r9
    PRINTF "  %-8s  0x%06x  0x%08x  %9u  %9u"
    lea perms(%rip), %rsi
    PRINTF "  %s\n"
    ret

.macro ROW name
    STR %rsi, "\name"
    call row
.endm
row:                                    # rsi name, ZF set: "yes" is good
    STR %rdx, "\033[32myes\033[0m"
    je 1f
    STR %rdx, "\033[31mno\033[0m"
1:  PRINTF "  %-36s %s\n"
    ret

verdict:
    cmpw $3, E_TYPE(%rbp)
    ROW "position independent (ASLR)"
    test $F_WX, %r12d
    ROW "no writable code (W^X)"
    test $F_STACK_X, %r12d
    ROW "no executable stack requested"
    test $F_INTERP|F_DYNAMIC, %r12d
    ROW "static, no loader or libraries"
    test $F_SYMBOLS, %r12d
    ROW "no symbol names left inside"
    STR %rsi, "no: it is not position independent"
    cmpw $3, E_TYPE(%rbp)
    jne 1f
    STR %rsi, "no: it was built for another processor"
    cmpw $62, E_MACHINE(%rbp)
    jne 1f
    STR %rsi, "no: it has writable code"
    test $F_WX, %r12d
    jnz 1f
    STR %rsi, "no: it needs a dynamic loader"
    test $F_INTERP|F_DYNAMIC, %r12d
    jnz 1f
    STR %rsi, "no: it has too many segments"
    cmpw $12, E_PHNUM(%rbp)
    ja 1f
    STR %rsi, "yes, if it uses Monolith system calls"
1:  PRINTF "  runs on Monolith                     %s\n"
    ret
