# trace COMMAND [ARGS...] - run a program and show every system call it makes,
# on the error output
.include "user.inc"
BSS path, 512
FN main
    push %rbx
    lea 8(%rsi), %rbx
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    lea path(%rip), %rsi
    call find_prog
    mov %rax, %rdi
    mov %rbx, %rsi
    mov $SP_TRACE, %edx
    call run
    test %rax, %rax
    js 8f
    mov %eax, %edi
    call wait_for
    mov %eax, %ebx
    mov %eax, %esi
    cmp $137, %eax
    je 2f
    cmp $128, %eax
    jae 1f
    STR %rdi, "[trace] exit status %u\n"
    call eprintf
    jmp 3f
1:  sub $128, %esi
    STR %rdi, "[trace] stopped by processor exception %u\n"
    call eprintf
    jmp 3f
2:  STR %rdi, "[trace] killed\n"
    call eprintf
3:  mov %ebx, %eax
    pop %rbx
    ret
8:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    pop %rbx
    ret
9:  DIE "usage: trace COMMAND [ARGS...]\n"
