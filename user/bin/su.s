# su [NAME] - open a shell as another user (root by default).
# Runs set-uid root; the target's password is required unless the caller is
# root already.
.include "user.inc"
BSS pass, 128
FN main
    push %rbx
    push %r12
    STR %rbx, "root"
    cmp $2, %rdi
    jb 1f
    mov 8(%rsi), %rbx
1:  call eff_uid
    test %eax, %eax
    jnz 8f
    mov %rbx, %rdi
    call valid_name
    jc 7f
    call real_uid
    test %eax, %eax
    jz 3f
    STR %rdi, "Password: "
    lea pass(%rip), %rsi
    mov $128, %edx
    call getpass
    test %rax, %rax
    js 7f
    mov %rbx, %rdi
    lea pass(%rip), %rsi
    call auth_check
    mov %eax, %r12d
    lea pass(%rip), %rdi
    xor %eax, %eax
    mov $16, %ecx
    rep stosq
    test %r12d, %r12d
    jz 3f
    STR %rdi, "su: failed for %s"
    mov %rbx, %rsi
    call audit_user
    mov $2000, %edi
    SYS SLEEP
7:  DIE "su: authentication failed\n"
8:  DIE "su: does not work in a sandbox or under trace or dbg\n"
3:  mov %rbx, %rdi
    call user_by_name
    cmp $-1, %eax
    je 7b
    STR %rdi, "su: now %s"
    mov %rbx, %rsi
    call audit_user
    mov %rbx, %rdi
    call session
    pop %r12
    pop %rbx
    ret
