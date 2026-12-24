# Conditions of the shell's "test" and "[ ... ]".
.include "user.inc"

BSS cond_st, DE_SIZEOF

# parse_int(rdi string) -> rax, CF when it is not a whole number
FN parse_int
    cmpb $'-', (%rdi)
    je 1f
    jmp parse_num
1:  inc %rdi
    call parse_num
    jc 2f
    neg %rax
    clc
2:  ret

# cond_eval(rdi words, esi count) -> eax 0 true, 1 false, 2 not understood
FN cond_eval
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $8, %rsp
    mov %rdi, %rbx
    mov %esi, %r12d
    xor %r13d, %r13d                    # "!" seen an odd number of times
1:  cmp $1, %r12d
    jb .Lcd_false
    je .Lcd_word
    mov (%rbx), %rdi
    STR %rsi, "!"
    call streq
    jne 2f
    xor $1, %r13d
    add $8, %rbx
    dec %r12d
    jmp 1b
2:  cmp $2, %r12d
    je .Lcd_unary
    cmp $3, %r12d
    jne .Lcd_bad

    lea ops(%rip), %r14                 # A op B
3:  cmpb $0, 4(%r14)
    je .Lcd_bad
    mov 8(%rbx), %rdi
    lea 4(%r14), %rsi
    call streq
    je 4f
    add $16, %r14
    jmp 3b
4:  movslq (%r14), %rax
    lea ops(%rip), %rcx
    lea (%rcx,%rax), %r14
    mov 8(%rbx), %rdi
    cmpb $'-', (%rdi)
    je 5f
    mov (%rbx), %rdi                    # text
    mov 16(%rbx), %rsi
    call streq
    jmp *%r14
5:  mov (%rbx), %rdi                    # numbers
    call parse_int
    jc .Lcd_bad
    mov %rax, (%rsp)
    mov 16(%rbx), %rdi
    call parse_int
    jc .Lcd_bad
    cmp %rax, (%rsp)
    jmp *%r14
.Lcd_eq:
    je .Lcd_true
    jmp .Lcd_false
.Lcd_ne:
    jne .Lcd_true
    jmp .Lcd_false
.Lcd_lt:
    jl .Lcd_true
    jmp .Lcd_false
.Lcd_le:
    jle .Lcd_true
    jmp .Lcd_false
.Lcd_gt:
    jg .Lcd_true
    jmp .Lcd_false
.Lcd_ge:
    jge .Lcd_true
    jmp .Lcd_false

.Lcd_word:                              # a word by itself: is it empty?
    mov (%rbx), %rdi
    cmpb $0, (%rdi)
    jne .Lcd_true
    jmp .Lcd_false
.Lcd_unary:
    mov (%rbx), %rax
    mov 8(%rbx), %rdi
    cmpb $'-', (%rax)
    jne .Lcd_bad
    cmpb $0, 1(%rax)
    je .Lcd_bad
    cmpb $0, 2(%rax)
    jne .Lcd_bad
    movzbl 1(%rax), %r14d
    cmp $'n', %r14d
    je .Lcd_word2
    cmp $'z', %r14d
    je .Lcd_empty
    cmp $'e', %r14d
    je 6f
    cmp $'f', %r14d
    je 6f
    cmp $'d', %r14d
    je 6f
    cmp $'s', %r14d
    jne .Lcd_bad
6:  lea cond_st(%rip), %rsi
    SYS STAT
    test %rax, %rax
    js .Lcd_false
    movzwl cond_st+DE_TYPE(%rip), %eax
    cmp $'f', %r14d
    jne 7f
    cmp $T_FILE, %eax
    je .Lcd_true
    jmp .Lcd_false
7:  cmp $'d', %r14d
    jne 8f
    cmp $T_DIR, %eax
    je .Lcd_true
    jmp .Lcd_false
8:  cmp $'s', %r14d
    jne .Lcd_true
    cmpq $0, cond_st+DE_SIZE(%rip)
    jne .Lcd_true
    jmp .Lcd_false
.Lcd_word2:
    cmpb $0, (%rdi)
    jne .Lcd_true
    jmp .Lcd_false
.Lcd_empty:
    cmpb $0, (%rdi)
    je .Lcd_true
.Lcd_false:
    mov $1, %eax
    xor %r13d, %eax
    jmp .Lcd_out
.Lcd_true:
    mov %r13d, %eax
    jmp .Lcd_out
.Lcd_bad:
    mov $2, %eax
.Lcd_out:
    add $8, %rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret

.section .rodata
.balign 16
ops:
    .macro OP label, name
    .long .Lcd_\label - ops
    .asciz "\name"
    .balign 16
    .endm
    OP eq, "="
    OP eq, "=="
    OP ne, "!="
    OP eq, "-eq"
    OP ne, "-ne"
    OP lt, "-lt"
    OP le, "-le"
    OP gt, "-gt"
    OP ge, "-ge"
    .quad 0, 0
