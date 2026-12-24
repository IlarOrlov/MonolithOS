# touch FILE... - create empty files; those that exist get the current time
.include "user.inc"
FN main
    push %rbx
    push %r12
    push %r13
    lea 8(%rsi), %rbx
    xor %r12d, %r12d                    # exit status
    cmpq $0, (%rbx)
    je 9f
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 4f
    mov $O_WRITE|O_CREATE, %esi
    SYS OPEN
    test %rax, %rax
    js 2f
    mov %eax, %r13d
    mov %eax, %edi
    lea (%rbx), %rsi
    xor %edx, %edx                      # writing nothing sets the time
    SYS WRITE
    push %rax
    mov %r13d, %edi
    SYS CLOSE
    pop %rax
    test %rax, %rax
    jns 3f
2:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %r12d
3:  add $8, %rbx
    jmp 1b
4:  mov %r12d, %eax
    pop %r13
    pop %r12
    pop %rbx
    ret
9:  DIE "usage: touch FILE...\n"
