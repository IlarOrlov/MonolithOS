# mv SOURCE DEST - rename, replacing an existing file
.include "user.inc"
BSS dst, 512
FN main
    push %rbx
    cmp $3, %rdi
    jne 9f
    mov 8(%rsi), %rbx
    push 16(%rsi)
    mov 16(%rsi), %rdi
    call is_dir
    pop %rsi
    jne 1f
    push %rsi
    mov %rbx, %rdi
    call basename
    mov %rax, %rdx
    pop %rsi
    lea dst(%rip), %rdi
    call path_join
    mov %rax, %rsi
1:  push %rsi
    mov %rbx, %rdi
    SYS RENAME
    pop %rsi
    test %rax, %rax
    jns 2f
    push %rax
    push %rsi
    mov %rbx, %rsi                      # either name may be the problem
    STR %rdi, "%s -> "
    call eprintf
    pop %rdi
    pop %rsi
    call perr
2:  pop %rbx
    ret
9:  DIE "usage: mv SOURCE DEST\n"
