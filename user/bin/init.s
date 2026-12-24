# init - process 1: bring the system up, then keep a login prompt running.
.include "user.inc"

BSS st, DE_SIZEOF

FN main
    push %rbx
    mov $1, %edi
    SYS SHIELD
    PRINT "\033[1;36m\n  __  __                   _ _ _   _     \n |  \\/  | ___  _ __   ___ | (_) |_| |__  \n | |\\/| |/ _ \\| '_ \\ / _ \\| | | __| '_ \\ \n | |  | | (_) | | | | (_) | | | |_| | | |\n |_|  |_|\\___/|_| |_|\\___/|_|_|\\__|_| |_|\033[0m\n"
    lea fw_rules(%rip), %rdi            # saved firewall rules
    lea st(%rip), %rsi
    SYS STAT
    test %rax, %rax
    js 1f
    lea fw_argv(%rip), %rbx
    call start
    mov %eax, %edi
    call wait_for
1:  lea rc_path(%rip), %rdi             # the administrator's own start-up
    lea st(%rip), %rsi                  # script replaces the default, DHCP
    SYS STAT
    test %rax, %rax
    js 11f
    cmpl $0, st+DE_UID(%rip)            # root's file, nobody else's
    jne 11f
    testb $2, st+DE_MODE(%rip)
    jnz 11f
    lea rc_argv(%rip), %rbx
    call start
    mov %eax, %edi
    call wait_for
    jmp 2f
11: lea net_argv(%rip), %rbx            # address configuration, silently in
    call start_bg                       # the background
2:  lea shadow_path(%rip), %rdi         # first boot: create accounts
    lea st(%rip), %rsi
    SYS STAT
    test %rax, %rax
    jns 3f
    lea setup_argv(%rip), %rbx
    call start
    mov %eax, %edi
    call wait_for
    jmp 2b
3:  lea login_argv(%rip), %rbx
    call start
    test %rax, %rax
    js 4f
    mov %eax, %edi
    call wait_for
    jmp 3b
4:  mov $1000, %edi
    SYS SLEEP
    jmp 3b

# start(rbx {path offset, argument offsets..., 0}) -> pid.  The tables hold
# offsets because position independent images cannot contain pointers.
start:
    xor %r10d, %r10d
    xor %edx, %edx
    jmp 1f
start_bg:
    mov $SP_BG, %r10d
    lea closed(%rip), %rdx
1:  sub $40, %rsp
    xor %ecx, %ecx
2:  movslq (%rbx,%rcx,4), %rax
    test %eax, %eax
    jz 3f
    lea fw_argv(%rip), %rsi
    add %rsi, %rax
    mov %rax, (%rsp,%rcx,8)
    inc %ecx
    jmp 2b
3:  movq $0, (%rsp,%rcx,8)
    mov (%rsp), %rdi
    lea 8(%rsp), %rsi
    mov $CAP_ALL, %r8d
    SYS SPAWN
    add $40, %rsp
    ret

.section .rodata
fw_rules: .asciz "/etc/fw.rules"
rc_path:  .asciz "/etc/rc"
.balign 4
closed: .long -1, -1, -1
fw_argv:    .long p_fw-fw_argv, a_fw-fw_argv, a_load-fw_argv, 0
net_argv:   .long p_net-fw_argv, a_net-fw_argv, a_dhcp-fw_argv, a_keep-fw_argv, 0
rc_argv:    .long p_sh-fw_argv, a_sh-fw_argv, rc_path-fw_argv, 0
setup_argv: .long p_user-fw_argv, a_user-fw_argv, a_setup-fw_argv, 0
login_argv: .long p_login-fw_argv, a_login-fw_argv, 0
p_fw:    .asciz "/bin/fw"
a_fw:    .asciz "fw"
a_load:  .asciz "load"
p_sh:    .asciz "/bin/sh"
a_sh:    .asciz "sh"
p_net:   .asciz "/bin/net"
a_net:   .asciz "net"
a_dhcp:  .asciz "dhcp"
a_keep:  .asciz "-k"
p_user:  .asciz "/bin/user"
a_user:  .asciz "user"
a_setup: .asciz "setup"
p_login: .asciz "/bin/login"
a_login: .asciz "login"
