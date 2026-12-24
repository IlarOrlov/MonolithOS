# cp SOURCE DEST
.include "user.inc"
BSS buf, 32768
BSS dst, 512
BSS info, DE_SIZEOF
FN main
    push %rbx
    push %r12
    push %r13
    cmp $3, %rdi
    jne 9f
    mov 8(%rsi), %rbx
    mov 16(%rsi), %r12
    mov %rbx, %rdi
    lea info(%rip), %rsi
    SYS STAT
    test %rax, %rax
    js 7f
    mov %r12, %rdi
    call is_dir
    jne 1f
    mov %rbx, %rdi                      # into a directory: keep the name
    call basename
    mov %rax, %rdx
    lea dst(%rip), %rdi
    mov %r12, %rsi
    call path_join
    mov %rax, %r12
1:  mov %rbx, %rdi
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js 7f
    mov %eax, %r13d
    mov %r12, %rdi
    mov $O_WRITE|O_CREATE, %esi         # not truncated yet: it may be the
    SYS OPEN                            # same file
    test %rax, %rax
    js 8f
    push %rax
    lea buf(%rip), %rsi
    push %rsi
    mov %r12, %rdi
    sub $DE_SIZEOF, %rsp
    mov %rsp, %rsi
    SYS STAT
    mov DE_INO(%rsp), %eax
    add $DE_SIZEOF, %rsp
    cmp info+DE_INO(%rip), %eax
    jne 2f
    DIE "cp: source and destination are the same file\n"
2:  mov %r12, %rdi
    mov $O_WRITE|O_TRUNC, %esi
    SYS OPEN
    test %rax, %rax
    js 8f
    pop %rcx
    pop %rdi
    push %rax
    SYS CLOSE
    pop %rbx
3:  mov %r13d, %edi
    lea buf(%rip), %rsi
    mov $32768, %edx
    SYS READ
    test %rax, %rax
    js 8f
    jz 4f
    mov %ebx, %edi
    lea buf(%rip), %rsi
    mov %rax, %rdx
    call write_all
    test %rax, %rax
    js 8f
    jmp 3b
4:  movzwl info+DE_MODE(%rip), %esi
    and $0777, %esi
    mov %r12, %rdi
    SYS CHMOD
    xor %eax, %eax
    pop %r13
    pop %r12
    pop %rbx
    ret
7:  mov %rbx, %r12
8:  mov %r12, %rdi
    mov %rax, %rsi
    call perr
    mov $1, %edi
    SYS EXIT
9:  DIE "usage: cp SOURCE DEST\n"
