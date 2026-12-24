# show_log(edi kind) -> eax status: print the kernel (0) or audit (1) log
.include "user.inc"
BSS log_buf, 4096
FN show_log
    push %rbx
    push %r12
    mov %edi, %ebx
    xor %r12d, %r12d
1:  mov %ebx, %edi
    lea log_buf(%rip), %rsi
    mov $4096, %edx
    mov %r12, %r10
    SYS KLOG
    test %rax, %rax
    jle 2f
    add %rax, %r12
    lea log_buf(%rip), %rsi
    mov %rax, %rdx
    call out
    jmp 1b
2:  pop %r12
    pop %rbx
    ret
