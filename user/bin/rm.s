# rm [-r] PATH... - delete files, or whole directories with -r
.include "user.inc"
BSS f_rec, 8
BSS failed, 8
BSS home, 256
BSS entry, DE_SIZEOF
BSS inner, DE_SIZEOF
BSS below, 512
BSS spare, 32
BSS nspare, 8
BSS shown, 512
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
    jz 4f
    SYS UNLINK
    cmp $-ENOTEMPTY, %rax
    jne 2f
    cmpb $0, f_rec(%rip)
    je 2f
    mov (%rbx), %rdi
    call empty
    test %rax, %rax
    js 3f
    mov (%rbx), %rdi
    SYS UNLINK
2:  test %rax, %rax
    jns 3f
    mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    movl $1, failed(%rip)
3:  add $8, %rbx
    jmp 1b
4:  mov failed(%rip), %eax
    pop %rbx
    ret
9:  DIE "usage: rm [-r] PATH...\n"

# empty(rdi directory) -> rax 0, or negative after a message.  What is further
# down is first moved up into this directory, so it does not matter how deep the
# tree is and how long its paths are.
empty:
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    mov %rdi, %rbx
    lea home(%rip), %rdi
    mov $256, %esi
    SYS GETCWD
    mov %rbx, %rdi
    SYS CHDIR
    STR %rbp, "."
    test %rax, %rax
    js 8f
1:  xor %r12d, %r12d                    # from the first entry
    xor %r14d, %r14d                    # nothing new in here
2:  STR %rbp, "."
    mov %rbp, %rdi
    mov %r12, %rsi
    lea entry(%rip), %rdx
    SYS READDIR
    test %rax, %rax
    js 8f
    jz 6f
    mov %rax, %r12
    lea entry+DE_NAME(%rip), %rbp
    mov %rbp, %rdi
    SYS UNLINK
    test %rax, %rax
    jns 2b
    cmp $-ENOTEMPTY, %rax
    jne 8f
3:  xor %r13d, %r13d
4:  lea entry+DE_NAME(%rip), %rbp
    mov %rbp, %rdi
    mov %r13, %rsi
    lea inner(%rip), %rdx
    SYS READDIR
    test %rax, %rax
    js 8f
    jz 5f
    mov %rax, %r13
    lea below(%rip), %rdi
    mov %rbp, %rsi
    lea inner+DE_NAME(%rip), %rdx
    call path_join
    mov %rax, %rbp
    mov %rbp, %rdi
    SYS UNLINK
    test %rax, %rax
    jns 4b
    cmp $-ENOTEMPTY, %rax
    jne 8f
    mov $1, %r14d
41: lea spare(%rip), %rdi               # what has this name already goes, too
    mov $32, %esi
    STR %rdx, ".rm%u"
    mov nspare(%rip), %rcx
    incq nspare(%rip)
    call sprintf
    mov %rbp, %rdi
    lea spare(%rip), %rsi
    SYS RENAME
    test %rax, %rax
    jns 4b
    cmp $-ENOTEMPTY, %rax
    je 41b
    jmp 8f
5:  mov %rbp, %rdi
    SYS UNLINK
    test %rax, %rax
    jns 2b
    cmp $-ENOTEMPTY, %rax               # somebody is still writing there
    je 3b
    jmp 8f
6:  test %r14d, %r14d
    jnz 1b
    xor %ebx, %ebx
    jmp 9f
8:  mov %rax, %r12                      # rbp in rbx could not be deleted
    movl $1, failed(%rip)
    lea shown(%rip), %rdi
    mov %rbx, %rsi
    mov %rbp, %rdx
    call path_join
    mov %rax, %rdi
    mov %r12, %rsi
    call perr
    mov $-1, %rbx
9:  lea home(%rip), %rdi
    SYS CHDIR
    mov %rbx, %rax
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret
