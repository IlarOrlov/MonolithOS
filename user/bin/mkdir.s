# mkdir [-p] DIR... ; -p creates missing parents and accepts existing ones
.include "user.inc"
BSS path, 512
FN main
    push %rbx
    push %r12
    push %r13
    push %r14
    lea 8(%rsi), %rbx
    xor %r12d, %r12d
    xor %r13d, %r13d
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    STR %rsi, "-p"
    call streq
    jne 1f
    inc %r12d
    add $8, %rbx
1:  mov (%rbx), %rsi
    test %rsi, %rsi
    jz 8f
    lea path(%rip), %rdi
    mov $256, %edx
    call strlcpy
    test %r12d, %r12d
    jz 4f
    lea path+1(%rip), %r14
2:  mov (%r14), %al
    test %al, %al
    jz 4f
    cmp $'/', %al
    jne 3f
    movb $0, (%r14)
    lea path(%rip), %rdi
    SYS MKDIR
    movb $'/', (%r14)
3:  inc %r14
    jmp 2b
4:  lea path(%rip), %rdi
    SYS MKDIR
    test %rax, %rax
    jns 5f
    cmp $-EEXIST, %rax
    jne 41f
    test %r12d, %r12d
    jnz 5f
41: mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %r13d
5:  add $8, %rbx
    jmp 1b
8:  mov %r13d, %eax
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
9:  DIE "usage: mkdir [-p] DIR...\n"
