# dis FILE [START [END]] - disassemble x86-64 machine code to AT&T syntax
#
# ELF programs: every executable segment.  Anything else is taken as raw code
# at address 0.  Labels come from the symbol table; without one, call targets
# get a heading.  Jump targets have a mark; text that an instruction points to
# and the names of system calls are shown beside it.
.include "user.inc"

BSS marks, 8
BSS first, 8                            # range to show
BSS last, 8
BSS file, 8
BSS fsize, 8
BSS is_elf, 8
BSS entry, 8
BSS obuf, 32768
BSS olen, 8
BSS eax_prev, 8                         # what the instruction before put there

FN main
    ENTER
    lea 8(%rsi), %rbx
    movq $-1, last(%rip)
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz .Lusage
    mov 8(%rbx), %rdi
    test %rdi, %rdi
    jz 1f
    call parse_num
    jc .Lusage
    mov %rax, first(%rip)
    mov 16(%rbx), %rdi
    test %rdi, %rdi
    jz 1f
    call parse_num
    jc .Lusage
    mov %rax, last(%rip)
    cmpq $0, 24(%rbx)
    jne .Lusage
1:  mov (%rbx), %rdi
    call slurp
    test %rax, %rax
    js 9f
    mov %rax, file(%rip)
    mov %rdx, fsize(%rip)
    mov %rax, %rbp
    cmp $64, %rdx
    jb 7f
    cmpl $0x464c457f, (%rax)
    jne 7f
    cmpw $0x0102, 4(%rax)
    jne 7f
    movb $1, is_elf(%rip)
    mov %rax, %rdi
    mov %rdx, %rsi
    call sym_load
    mov file(%rip), %rax
    mov fsize(%rip), %rdx
    mov 24(%rax), %rcx
    mov %rcx, entry(%rip)
    movzwl 56(%rax), %r12d              # program headers
    mov 32(%rax), %r13
    imul $56, %r12, %rcx
    add %r13, %rcx
    jc 8f
    cmp %rdx, %rcx
    ja 8f
    add %rbp, %r13
2:  test %r12d, %r12d
    jz 5f
    cmpl $1, (%r13)                     # loadable and executable
    jne 4f
    testb $1, 4(%r13)
    jz 4f
    mov 8(%r13), %rax
    mov 32(%r13), %rcx
    cmp fsize(%rip), %rax
    ja 8f
    mov fsize(%rip), %rdx
    sub %rax, %rdx
    cmp %rdx, %rcx
    ja 8f
    xor %edx, %edx
    test %rax, %rax                     # the header is not code
    jnz 3f
    movzwl 56(%rbp), %edx
    imul $56, %rdx, %rdx
    add 32(%rbp), %rdx
    cmp %rcx, %rdx
    jbe 3f
    xor %edx, %edx
3:  add %rdx, %rax
    sub %rdx, %rcx
    add %rbp, %rax
    mov %rax, code(%rip)
    mov %rcx, csize(%rip)
    add 16(%r13), %rdx
    mov %rdx, cbase(%rip)
    call segment
4:  add $56, %r13
    dec %r12d
    jmp 2b
5:  call flush
    xor %eax, %eax
    LEAVE
    ret
7:  mov %rbp, code(%rip)                # raw machine code
    mov %rdx, csize(%rip)
    movq $-1, entry(%rip)
    call segment
    jmp 5b
8:  DIE "dis: damaged ELF file\n"
9:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    LEAVE
    ret
.Lusage:
    DIE "usage: dis FILE [START [END]]\n"

flush:
    lea obuf(%rip), %rsi
    mov olen(%rip), %rdx
    movq $0, olen(%rip)
    jmp out

# segment(): first find the targets, then print
segment:
    ENTER
    mov csize(%rip), %rdi
    inc %rdi
    SYS ALLOC
    test %rax, %rax
    js 9f
    mov %rax, marks(%rip)
    mov entry(%rip), %rcx
    sub cbase(%rip), %rcx
    cmp csize(%rip), %rcx
    jae 1f
    movb $2, (%rax,%rcx)
1:  xor %r14d, %r14d                    # offset
2:  cmp csize(%rip), %r14
    jae 4f
    mov %r14, %rdi
    call decode
    add %rax, %r14
    mov kind(%rip), %ecx
    test %ecx, %ecx
    jz 2b
    mov target(%rip), %rax
    sub cbase(%rip), %rax
    cmp csize(%rip), %rax
    jae 2b
    mov marks(%rip), %rdx
    or %cl, (%rdx,%rax)
    jmp 2b
4:  xor %ebx, %ebx                      # labels
41: mov %ebx, %edi
    call sym_get
    jc 43f
    inc %ebx
    sub cbase(%rip), %rax
    cmp csize(%rip), %rax
    jae 41b
    add marks(%rip), %rax
    orb $4, (%rax)
    jmp 41b
43: xor %r14d, %r14d
    movq $-1, eax_prev(%rip)
5:  cmp csize(%rip), %r14
    jae 8f
    mov %r14, %rdi
    call decode
    mov %rax, %r15
    mov cbase(%rip), %rbp
    add %r14, %rbp                      # address
    cmp last(%rip), %rbp
    jae 8f
    cmp first(%rip), %rbp
    jb 6f
    call show
6:  mov eax_now(%rip), %rax
    mov %rax, eax_prev(%rip)
    add %r15, %r14
    jmp 5b
8:  LEAVE
    ret
9:  DIE "dis: out of memory\n"

# show(): r14 offset, r15 length, rbp address, text in "ins"
show:
    push %rbx
    push %r12
    push %r13
    cmpq $30000, olen(%rip)
    jb 1f
    call flush
1:  mov marks(%rip), %rax
    movzbl (%rax,%r14), %r12d
    test $4, %r12d
    jz 12f
    mov %rbp, %rdi
    call sym_at
    mov %rax, %rcx
    STR %rdx, "\n%s:\n"
    jmp 13f
12: test $2, %r12d
    jz 2f
    STR %rdx, "\nfn_%x:\n"
    cmp entry(%rip), %rbp
    jne 11f
    STR %rdx, "\nstart_%x:\n"
11: mov %rbp, %rcx
13: call emit
2:  STR %rdx, "%8x%s  "                 # address, mark
    mov %rbp, %rcx
    STR %r8, " "
    test $1, %r12d
    jz 21f
    STR %r8, ">"
21: call emit
    xor %r13d, %r13d                    # bytes
3:  cmp $8, %r13d
    jae 5f
    cmp %r15, %r13
    jae 4f
    mov code(%rip), %rax
    add %r14, %rax
    movzbl (%rax,%r13), %ecx
    STR %rdx, "%02x "
    call emit
    inc %r13d
    jmp 3b
4:  STR %rdx, "   "
    call emit
    inc %r13d
    jmp 3b
5:  STR %rdx, "%s%s"
    STR %rcx, " "
    cmp $8, %r15
    jbe 51f
    STR %rcx, "+"
51: lea ins(%rip), %r8
    call emit
    cmpb $0, has_rip(%rip)
    je 6f
    mov ripdisp(%rip), %rcx             # where does it point?
    add %rbp, %rcx
    add %r15, %rcx
    mov %rcx, %rbx
    mov %rcx, %rdi
    call sym_at                         # its label, or else the address
    jc 51f
    test %rdx, %rdx
    jnz 51f
    mov %rax, %rcx
    STR %rdx, "    # %s"
    jmp 52f
51: mov %rbx, %rcx
    STR %rdx, "    # 0x%x"
52: call emit
    mov %rbx, %rdi
    call text_at
    jc 8f
    mov %rax, %rcx
    STR %rdx, " %s"
    call emit
    jmp 8f
6:  cmpb $0, kind(%rip)
    je 61f
    mov target(%rip), %rdi
    call sym_at
    jc 8f
    test %rdx, %rdx
    jnz 8f
    jmp 62f
61: mov code(%rip), %rax
    cmpw $0x050f, (%rax,%r14)           # syscall
    jne 8f
    mov eax_prev(%rip), %rdi
    call syscall_name
    jc 8f
62: mov %rax, %rcx
    STR %rdx, "    # %s"
    call emit
8:  STR %rdx, "\n"
    call emit
    pop %r13
    pop %r12
    pop %rbx
    ret

emit:                                   # rdx format, rcx r8 r9 values
    lea obuf(%rip), %rdi
    mov olen(%rip), %rax
    add %rax, %rdi
    mov $32768, %esi
    sub %rax, %rsi
    call sprintf
    add %rax, olen(%rip)
    ret

# text_at(rdi address) -> rax quoted, shortened string; CF when there is none
BSS quoted, 64
text_at:
    cmpb $0, is_elf(%rip)
    je 8f
    mov file(%rip), %rsi
    movzwl 56(%rsi), %ecx
    mov 32(%rsi), %rdx
    add %rsi, %rdx
1:  test %ecx, %ecx
    jz 8f
    cmpl $1, (%rdx)
    jne 2f
    mov %rdi, %rax
    sub 16(%rdx), %rax
    jb 2f
    cmp 32(%rdx), %rax
    jb 3f
2:  add $56, %rdx
    dec %ecx
    jmp 1b
3:  add 8(%rdx), %rax                   # file offset
    mov fsize(%rip), %rcx
    cmp %rcx, %rax
    jae 8f
    sub %rax, %rcx                      # bytes left
    add %rax, %rsi
    lea quoted(%rip), %rdi
    movb $'"', (%rdi)
    xor %edx, %edx                      # characters read
    mov $1, %r8d                        # written
4:  cmp %rcx, %rdx
    jae 8f
    mov (%rsi,%rdx), %al
    test %al, %al
    jz 6f
    inc %edx
    cmp $10, %al
    jne 41f
    movw $0x6e5c, (%rdi,%r8)            # \n
    add $2, %r8d
    jmp 42f
41: cmp $32, %al
    jb 8f
    cmp $126, %al
    ja 8f
    mov %al, (%rdi,%r8)
    inc %r8d
42: cmp $40, %r8d
    jb 4b
    movl $0x2e2e2e, (%rdi,%r8)          # "..."
    lea quoted(%rip), %rax
    clc
    ret
6:  cmp $2, %edx                        # one letter is more likely data
    jb 8f
    movw $'"', (%rdi,%r8)
    lea quoted(%rip), %rax
    clc
    ret
8:  stc
    ret
