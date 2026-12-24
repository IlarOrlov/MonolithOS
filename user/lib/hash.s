# SHA-256 of whole files.
.include "user.inc"
BSS hf_ctx, 104
BSS hf_buf, 32768
BSS hf_digest, 32

# hash_file(rdi path or 0 for standard input, rsi out[65]) -> 0 / -errno
FN hash_file
    push %rbx
    push %r12
    push %r13
    mov %rsi, %r13
    xor %ebx, %ebx
    test %rdi, %rdi
    jz 1f
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js 4f
    mov %eax, %ebx
1:  lea hf_ctx(%rip), %rdi
    call sha256_init
2:  mov %ebx, %edi
    lea hf_buf(%rip), %rsi
    mov $32768, %edx
    SYS READ
    mov %rax, %r12
    test %rax, %rax
    jle 3f
    lea hf_ctx(%rip), %rdi
    lea hf_buf(%rip), %rsi
    mov %rax, %rdx
    call sha256_update
    jmp 2b
3:  test %ebx, %ebx
    jz 31f
    mov %ebx, %edi
    SYS CLOSE
31: lea hf_ctx(%rip), %rdi
    lea hf_digest(%rip), %rsi
    call sha256_final
    mov %r13, %rdi
    lea hf_digest(%rip), %rsi
    mov $32, %edx
    call hex_encode
    mov %r12, %rax
4:  pop %r13
    pop %r12
    pop %rbx
    ret
