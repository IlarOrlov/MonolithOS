# calc [EXPRESSION] - 64-bit programmer's calculator
#   + - * / %   << >> & | ^ ~   ( )   0x1f 0b101 'c' 4K 2M 1G   _ is the last
#   result.  >> fills with zeros.  Without an expression it reads lines.
.include "user.inc"

.set MAXDEPTH, 200

BSS cur, 8                              # next character
BSS ans, 8
BSS why, 8                              # what went wrong
BSS depth, 8
BSS text, 4200
BSS bits, 96

FN main
    push %rbx
    push %r12
    lea 8(%rsi), %rbx
    cmpq $0, (%rbx)
    je 3f
    lea text(%rip), %r12                # join the arguments
1:  mov (%rbx), %rsi
    test %rsi, %rsi
    jz 2f
    mov %r12, %rdi
    lea text+4198(%rip), %rdx
    sub %rdi, %rdx
    call strlcpy
    add %rax, %r12
    movw $' ', (%r12)                   # and a terminating zero
    inc %r12
    add $8, %rbx
    jmp 1b
2:  movb $0, -1(%r12)                   # not the last blank
    call evaluate
    jmp 9f
3:  xor %edi, %edi
    call isatty
    mov %eax, %r12d
4:  test %r12d, %r12d
    jz 5f
    STR %rdi, "calc> "
    mov $6, %esi
    lea text(%rip), %rdx
    mov $1024, %ecx
    call readline
    cmp $-2, %rax
    je 4b
    jmp 6f
5:  lea text(%rip), %rdi
    mov $1024, %esi
    call getline
6:  test %rax, %rax
    js 7f
    jz 4b
    call evaluate
    jmp 4b
7:  test %r12d, %r12d
    jz 8f
    mov $10, %edi
    call putc
8:  xor %eax, %eax
9:  pop %r12
    pop %rbx
    ret

# evaluate(): "text" -> prints the result; eax exit status
evaluate:
    lea text(%rip), %rax
    mov %rax, cur(%rip)
    movq $0, depth(%rip)
    xor %edi, %edi
    call expr
    jc 1f
    push %rax
    call blanks
    pop %rcx
    STR %rdx, "unexpected"
    mov %rdx, why(%rip)
    test %al, %al
    jnz 1f
    mov %rcx, ans(%rip)
    mov %rcx, %rax
    call show
    xor %eax, %eax
    ret
1:  mov why(%rip), %rsi
    mov cur(%rip), %rdx
    STR %rdi, "calc: %s: %s\n"
    cmpb $0, (%rdx)
    jne 2f
    STR %rdi, "calc: %s\n"
2:  call eprintf
    mov $1, %eax
    ret

blanks:                                 # -> al next character
    mov cur(%rip), %rcx
1:  mov (%rcx), %al
    inc %rcx
    cmp $' ', %al
    je 1b
    cmp $9, %al
    je 1b
    dec %rcx
    mov %rcx, cur(%rip)
    ret

# expr(edi lowest precedence to accept) -> rax; CF on error
expr:
    push %rbx
    push %r12
    push %r13
    mov %edi, %r12d
    call unary
    jc 9f
    mov %rax, %rbx
1:  call blanks
    lea ops(%rip), %r13                 # find the operator
2:  movzbl (%r13), %edx
    test %edx, %edx
    jz 8f
    cmp %dl, %al
    jne 3f
    cmpb $0, 1(%r13)                    # << and >>
    je 4f
    cmp 1(%rcx), %al
    je 4f
3:  add $8, %r13
    jmp 2b
4:  movzbl 2(%r13), %edi
    cmp %r12d, %edi
    jb 8f
    movzbl 1(%r13), %eax
    lea 1(%rcx,%rax), %rcx
    mov %rcx, cur(%rip)
    inc %edi
    call expr
    jc 9f
    mov %rax, %rcx
    mov %rbx, %rax
    movslq 4(%r13), %rdx
    lea ops(%rip), %rsi
    add %rsi, %rdx
    call *%rdx
    jc 9f
    mov %rax, %rbx
    jmp 1b
8:  mov %rbx, %rax
    clc
9:  pop %r13
    pop %r12
    pop %rbx
    ret

o_or:
    or %rcx, %rax
    ret
o_xor:
    xor %rcx, %rax
    ret
o_and:
    and %rcx, %rax
    ret
o_add:
    add %rcx, %rax
    clc
    ret
o_sub:
    sub %rcx, %rax
    clc
    ret
o_mul:
    imul %rcx, %rax
    clc
    ret
o_shl:
    cmp $64, %rcx
    jae 1f
    shl %cl, %rax
    clc
    ret
o_shr:
    cmp $64, %rcx
    jae 1f
    shr %cl, %rax
    clc
    ret
1:  xor %eax, %eax
    ret
o_div:
    call divide
    ret
o_mod:
    call divide
    mov %rdx, %rax
    ret
divide:                                 # rax / rcx -> rax, rdx; CF by zero
    test %rcx, %rcx
    jz 2f
    cmp $-1, %rcx                       # the lowest number / -1 would trap
    je 1f
    cqto
    idiv %rcx
    clc
    ret
1:  neg %rax
    xor %edx, %edx
    ret
2:  STR %rax, "division by zero"
    mov %rax, why(%rip)
    lea text(%rip), %rcx                # nothing useful to point at
    mov %rcx, cur(%rip)
    movb $0, (%rcx)
    stc
    ret

unary:
    incq depth(%rip)
    cmpq $MAXDEPTH, depth(%rip)
    ja 9f
    call 1f
    decq depth(%rip)                    # keeps CF
    ret
1:  call blanks
    incq cur(%rip)
    cmp $'-', %al
    je 2f
    cmp $'~', %al
    je 3f
    cmp $'+', %al
    je unary
    cmp $'(', %al
    je 4f
    cmp $'\'', %al
    je 5f
    cmp $'_', %al
    je 6f
    decq cur(%rip)
    jmp number
2:  call unary
    jc 8f
    neg %rax
    clc
    ret
3:  call unary
    jc 8f
    not %rax
    ret
4:  xor %edi, %edi
    call expr
    jc 8f
    push %rax
    call blanks
    mov %eax, %edx
    pop %rax
    STR %rcx, "missing )"
    cmp $')', %dl
    jne 7f
    incq cur(%rip)
    clc
    ret
5:  mov cur(%rip), %rcx
    movzbl (%rcx), %eax
    test %eax, %eax
    jz 51f
    cmpb $'\'', 1(%rcx)
    jne 51f
    addq $2, cur(%rip)
    clc
    ret
51: STR %rcx, "a character looks like 'a'"
    jmp 7f
6:  mov ans(%rip), %rax
    clc
    ret
7:  mov %rcx, why(%rip)
    stc
8:  ret
9:  STR %rcx, "too many nested operations"
    jmp 7b

number:                                 # -> rax; CF on error
    mov cur(%rip), %rdi
    STR %rcx, "a number is missing"
    cmpb $0, (%rdi)
    je 7b
    cmpb $'0', (%rdi)
    jne 2f
    mov 1(%rdi), %al
    or $0x20, %al
    cmp $'b', %al
    jne 2f
    add $2, %rdi                        # binary
    xor %eax, %eax
    xor %edx, %edx
1:  movzbl (%rdi), %ecx
    cmp $'_', %ecx                      # digit groups as printed below
    je 11f
    sub $'0', %ecx
    cmp $1, %ecx
    ja 12f
    test %rax, %rax
    js 8f
    lea (%rcx,%rax,2), %rax
    inc %edx
11: inc %rdi
    jmp 1b
12: test %edx, %edx
    jz 8f
    jmp 6f
2:  mov %rdi, %r9
    call scan_num
    jc 8f
    cmpb $'0', (%r9)
    je 6f
    mov (%rdi), %dl                     # 4K 2M 1G
    or $0x20, %dl
    mov $10, %ecx
    cmp $'k', %dl
    je 3f
    mov $20, %ecx
    cmp $'m', %dl
    je 3f
    mov $30, %ecx
    cmp $'g', %dl
    jne 6f
3:  shl %cl, %rax
    inc %rdi
6:  mov (%rdi), %dl                     # "12ab" is a typing error
    or $0x20, %dl
    sub $'a', %dl
    cmp $26, %dl
    jb 8f
    mov %rdi, cur(%rip)
    clc
    ret
8:  STR %rcx, "not a number"
    jmp 7b

# show(rax): decimal, hexadecimal, binary, character; decimal alone for pipes
# and scripts
show:
    push %rbx
    mov %rax, %rbx
    mov $1, %edi
    call isatty
    test %eax, %eax
    jnz 1f
    mov %rbx, %rsi
    PRINTF "%d\n"
    pop %rbx
    ret
1:  mov %rbx, %rax
    mov %rax, %rsi
    mov %rax, %rdx
    PRINTF "%d  0x%x"
    test %rbx, %rbx
    jns 1f
    mov %rbx, %rsi
    PRINTF "  unsigned %u"
1:  mov %rbx, %rax
    shr $32, %rax
    jnz 5f
    lea bits+95(%rip), %rdi             # groups of four, from the right
    movb $0, (%rdi)
    mov %ebx, %edx
    xor %ecx, %ecx
2:  test %ecx, %ecx
    jz 3f
    test $3, %ecx
    jnz 3f
    test %edx, %edx
    jz 4f
    dec %rdi
    movb $'_', (%rdi)
3:  mov %edx, %eax
    and $1, %eax
    add $'0', %eax
    dec %rdi
    mov %al, (%rdi)
    shr $1, %edx
    inc %ecx
    cmp $32, %ecx
    jb 2b
4:  mov %rdi, %rsi
    PRINTF "  0b%s"
5:  lea -32(%rbx), %rax
    cmp $94, %rax
    ja 6f
    mov %ebx, %esi
    PRINTF "  '%c'"
6:  mov $10, %edi
    call putc
    pop %rbx
    ret

.section .rodata
.balign 4
ops:                                    # character, doubled?, level, handler
    .macro OP ch, two, level, fn
    .byte \ch, \two, \level, 0
    .long \fn - ops
    .endm
    OP '|', 0, 1, o_or
    OP '^', 0, 2, o_xor
    OP '&', 0, 3, o_and
    OP '<', 1, 4, o_shl
    OP '>', 1, 4, o_shr
    OP '+', 0, 5, o_add
    OP '-', 0, 5, o_sub
    OP '*', 0, 6, o_mul
    OP '/', 0, 6, o_div
    OP '%', 0, 6, o_mod
    .quad 0
