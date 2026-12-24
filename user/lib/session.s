# Shared by login and su: become a user and run a shell for them.
.include "user.inc"

BSS se_home, 128
BSS se_msg, 128

# audit_user(rdi format with one %s, rsi name)
FN audit_user
    mov %rsi, %rcx
    mov %rdi, %rdx
    lea se_msg(%rip), %rdi
    mov $128, %esi
    call sprintf
    lea se_msg(%rip), %rdi
    jmp audit_event

# valid_name(rdi) -> CF unless it is 1..16 characters of [a-z0-9_-]
FN valid_name
    xor %ecx, %ecx
1:  movzbl (%rdi,%rcx), %eax
    test %al, %al
    jz 3f
    cmp $'_', %al
    je 2f
    cmp $'-', %al
    je 2f
    lea -'0'(%rax), %edx
    cmp $9, %edx
    jbe 2f
    lea -'a'(%rax), %edx
    cmp $25, %edx
    ja 4f
2:  inc %ecx
    cmp $16, %ecx
    jbe 1b
4:  stc
    ret
3:  cmp $1, %ecx                        # CF when empty
    ret

# session(rdi user name) -> eax shell exit status.  Permanently gives up the
# caller's identity before the shell starts.
FN session
    push %rbx
    push $0
    mov %rdi, %rbx
    lea se_home(%rip), %rsi
    mov $128, %edx
    call home_by_name
    mov %rbx, %rdi
    call user_by_name
    cmp $-1, %eax
    je 8f
    mov %eax, %edi
    SYS SETUID
    test %rax, %rax
    js 8f
    lea se_home(%rip), %rdi
    SYS CHDIR
    test %rax, %rax
    jns 1f
    STR %rdi, "/"
    SYS CHDIR
1:  STR %rax, "sh"
    push $0
    push %rax
    STR %rdi, "/bin/sh"
    mov %rsp, %rsi
    xor %edx, %edx
    call run
    add $16, %rsp
    test %rax, %rax
    js 8f
    mov %eax, %edi
    call wait_for
    jmp 9f
8:  mov $1, %eax
9:  pop %rcx
    pop %rbx
    ret
