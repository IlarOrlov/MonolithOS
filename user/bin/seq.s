# seq [FIRST [STEP]] LAST - count, one number per line
.include "user.inc"
FN main
    push %rbx
    push %r12
    push %r13
    lea -2(%rdi), %eax
    cmp $2, %eax
    ja .Lusage
    lea 8(%rsi), %rbx
    mov %edi, %r12d
    mov $1, %r13d
    push %r13                           # first
    push %r13                           # step
    cmp $2, %r12d
    je 2f
    mov (%rbx), %rdi
    call parse_int
    jc .Lusage
    mov %rax, 8(%rsp)
    add $8, %rbx
    cmp $3, %r12d
    je 2f
    mov (%rbx), %rdi
    call parse_int
    jc .Lusage
    test %rax, %rax
    jz .Lusage
    mov %rax, (%rsp)
    add $8, %rbx
2:  mov (%rbx), %rdi
    call parse_int
    jc .Lusage
    mov %rax, %r12                      # last
    pop %r13
    pop %rbx
3:  test %r13, %r13
    js 4f
    cmp %r12, %rbx
    jg 9f
    jmp 5f
4:  cmp %r12, %rbx
    jl 9f
5:  mov %rbx, %rsi
    PRINTF "%d\n"
    add %r13, %rbx
    jno 3b
9:  xor %eax, %eax
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lusage:
    DIE "usage: seq [FIRST [STEP]] LAST\n"
