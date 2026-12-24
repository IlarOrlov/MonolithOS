# Runs Monolith user programs on a Linux host for unit tests: the subset of
# system calls that needs no Monolith kernel.  Same register rules as the
# real thing: only rax, rcx and r11 change.
.include "user.inc"

.globl _start, exit, host_sys
.text
_start:
    mov (%rsp), %rdi
    lea 8(%rsp), %rsi
    and $-16, %rsp
    call main
    mov %eax, %edi
exit:
    call flush_out
    mov $60, %eax
    syscall

host_sys:
    push %rdi
    push %rsi
    push %rdx
    push %r10
    push %r8
    push %r9
    movzbl %al, %eax
    lea map(%rip), %r11
    movzwl (%r11,%rax,2), %r11d
    cmp $SYS_OPEN, %eax
    je 1f
    cmp $SYS_ALLOC, %eax
    je 2f
    cmp $SYS_UPTIME, %eax
    je 3f
    cmp $SYS_TTYMODE, %eax
    je 4f
    cmp $SYS_GETUID, %eax
    je 4f
    cmp $SYS_RANDOM, %eax
    je 5f
    test %r11d, %r11d
    jz 8f
    dec %r11d
    mov %r11d, %eax
    syscall
    jmp 9f
1:  mov %esi, %eax                      # open flags
    xor %esi, %esi
    test $O_WRITE, %eax
    jz 11f
    or $2, %esi
11: test $O_CREATE, %eax
    jz 12f
    or $0x40, %esi
12: test $O_TRUNC, %eax
    jz 13f
    or $0x200, %esi
13: test $O_APPEND, %eax
    jz 14f
    or $0x400, %esi
14: mov $0600, %edx
    mov $2, %eax
    syscall
    jmp 9f
2:  mov %rdi, %rsi                      # anonymous memory
    xor %edi, %edi
    mov $3, %edx
    mov $0x22, %r10d
    mov $-1, %r8
    xor %r9d, %r9d
    mov $9, %eax
    syscall
    jmp 9f
3:  sub $16, %rsp                       # monotonic milliseconds
    mov $1, %edi
    mov %rsp, %rsi
    mov $228, %eax
    syscall
    mov 8(%rsp), %rax
    xor %edx, %edx
    mov $1000000, %ecx
    div %rcx
    imul $1000, (%rsp), %rcx
    add %rcx, %rax
    add $16, %rsp
    jmp 9f
4:  xor %eax, %eax
    jmp 9f
5:  xor %edx, %edx
    mov $318, %eax
    syscall
    xor %eax, %eax
    jmp 9f
8:  mov $-ENOSYS, %rax
9:  pop %r9
    pop %r8
    pop %r10
    pop %rdx
    pop %rsi
    pop %rdi
    ret

.section .rodata
map:                                    # Linux number + 1, 0: not available
    .macro M nr, linux
    .org map + 2*SYS_\nr
    .word \linux + 1
    .endm
    M EXIT, 60
    M READ, 0
    M WRITE, 1
    M CLOSE, 3
    M TIME, 201
    M UNLINK, 87
    M MKDIR, 83
    M RENAME, 82
    M CHMOD, 90
    .org map + 512
