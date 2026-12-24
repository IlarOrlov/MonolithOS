# login - authenticate on the console and start the user's shell.
.include "user.inc"

BSS name, 64
BSS pass, 128

FN main
    push %rbx
    mov $1, %edi
    SYS SHIELD
    mov $5, %edi                        # the terminal now belongs to this login
    SYS TTYMODE
    xor %ebx, %ebx                      # failures in this process
1:  PRINT "\033[0m\nmonolith login: "
    xor %edi, %edi
    call rd_open
    lea name(%rip), %rdi
    mov $64, %esi
    call getline
    test %rax, %rax
    jz 1b
    jns 11f
    xor %edi, %edi                      # ^D: stay, a new process would forget
    call isatty                         # the failures and the delay they cost
    test %eax, %eax
    jz 9f
    jmp 1b
11:
    STR %rdi, "Password: "
    lea pass(%rip), %rsi
    mov $128, %edx
    call getpass
    test %rax, %rax
    js 1b
    lea name(%rip), %rdi
    call valid_name
    jnc 2f
    movw $'?', name(%rip)               # never store what was typed: it is
2:  lea name(%rip), %rdi                # often a misplaced password
    lea pass(%rip), %rsi
    call auth_check
    mov %eax, %r8d
    lea pass(%rip), %rdi
    xor %eax, %eax
    mov $16, %ecx
    rep stosq
    test %r8d, %r8d
    jz 5f
    STR %rdi, "login: failed for %s"
    lea name(%rip), %rsi
    call audit_user
    inc %ebx
    mov %ebx, %edi                      # slow down guessing: 1, 2, 4 ... s
    cmp $5, %edi
    jbe 3f
    mov $5, %edi
3:  mov %edi, %ecx
    mov $500, %edi
    shl %cl, %edi
    SYS SLEEP
    PRINT "Login incorrect\n"
    jmp 1b
5:  STR %rdi, "login: %s logged in"
    lea name(%rip), %rsi
    call audit_user
    PRINT "\nWelcome to Monolith. Type \"help\" for the command list.\n\n"
    lea name(%rip), %rdi
    call session
9:  pop %rbx
    ret
