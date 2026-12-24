# rm [-r] PATH... - delete files, or whole directories with -r
.include "user.inc"
BSS f_rec, 8
BSS failed, 8
FN main
    push %rbx
    lea 8(%rsi), %rbx
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    STR %rsi, "-r"
    call streq
    jne 1f
    movb $1, f_rec(%rip)
    add $8, %rbx
    cmpq $0, (%rbx)
    je 9f
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
    xor %esi, %esi
    call remove
    add $8, %rbx
    jmp 1b
2:  mov failed(%rip), %eax
    pop %rbx
    ret
9:  DIE "usage: rm [-r] PATH...\n"

# remove(rdi path, esi depth) -> rax 0 / -errno
remove:
    push %rbx
    push %r12
    push %r13
    push %r14
    sub $512+DE_SIZEOF, %rsp
    mov %rdi, %rbx
    mov %esi, %r13d
    SYS UNLINK
    cmp $-ENOTEMPTY, %rax
    jne 5f
    cmpb $0, f_rec(%rip)
    je 5f
    mov $-EINVAL, %rax
    cmp $32, %r13d
    ja 5f
    xor %r12d, %r12d                    # slots do not move on deletion
1:  mov %rbx, %rdi
    mov %r12, %rsi
    lea 512(%rsp), %rdx
    SYS READDIR
    test %rax, %rax
    js 5f
    jz 2f
    mov %rax, %r12
    mov %rsp, %rdi
    mov %rbx, %rsi
    lea 512+DE_NAME(%rsp), %rdx
    call path_join
    mov %rax, %rdi
    lea 1(%r13), %esi
    call remove
    test %rax, %rax
    jns 1b
    jmp 6f                              # already reported
2:  mov %rbx, %rdi
    SYS UNLINK
5:  test %rax, %rax
    jns 6f
    push %rax
    mov %rbx, %rdi
    mov %rax, %rsi
    call perr
    movl $1, failed(%rip)
    pop %rax
6:  add $512+DE_SIZEOF, %rsp
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
