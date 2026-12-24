# entropy FILE... - Shannon entropy in bits per byte.  Encrypted, compressed
# or packed data sits close to 8.
.include "user.inc"
BSS counts, 256*8
FN main
    ENTER
    lea 8(%rsi), %rbx
    xor %r15d, %r15d
    cmpq $0, (%rbx)
    je 9f
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 8f
    call slurp
    test %rax, %rax
    js 7f
    mov %rdx, %r12                      # N
    lea counts(%rip), %rbp
    mov %rax, %rsi
    mov %rbp, %rdi
    xor %eax, %eax
    mov $256, %ecx
    rep stosq
    test %r12, %r12
    jz 6f
    mov %r12, %rcx
2:  movzbl (%rsi), %eax
    incq (%rbp,%rax,8)
    inc %rsi
    dec %rcx
    jnz 2b
    xor %r13d, %r13d                    # sum of c*log2(c), 16.16
    xor %r14d, %r14d
3:  mov (%rbp,%r14,8), %rdi
    test %rdi, %rdi
    jz 4f
    call log2
    imul (%rbp,%r14,8), %rax
    add %rax, %r13
4:  inc %r14d
    cmp $256, %r14d
    jb 3b
    mov %r13, %rax                      # H = log2(N) - sum / N
    xor %edx, %edx
    div %r12
    mov %rax, %r13
    mov %r12, %rdi
    call log2
    sub %r13, %rax
    jns 6f
    xor %eax, %eax
6:  mov %rax, %rcx                      # thousandths
    imul $1000, %rcx, %rcx
    shr $16, %rcx
    STR %r9, "compressed or encrypted"
    cmp $7300, %rcx
    ja 61f
    STR %r9, "machine code or binary data"
    cmp $5200, %rcx
    ja 61f
    STR %r9, "text or structured data"
    cmp $1000, %rcx
    ja 61f
    STR %r9, "almost constant"
61: mov %rcx, %rax
    xor %edx, %edx
    mov $1000, %ecx
    div %rcx
    mov %rax, %rsi
    mov %r12, %rcx
    mov (%rbx), %r8
    PRINTF "%u.%03u bits/byte  %8u bytes  %s: %s\n"
    jmp 71f
7:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %r15d
71: add $8, %rbx
    jmp 1b
8:  mov %r15d, %eax
    LEAVE
    ret
9:  DIE "usage: entropy FILE...\n"

# log2(rdi x >= 1) -> rax log2(x) in 16.16 fixed point, by repeated squaring
log2:
    bsr %rdi, %rax
    mov $63, %ecx
    sub %eax, %ecx
    shl %cl, %rdi
    shr $32, %rdi                       # mantissa in [2^31, 2^32)
    mov $16, %ecx
1:  imul %rdi, %rdi
    add %rax, %rax
    test %rdi, %rdi                     # >= 2 after squaring?
    jns 2f
    inc %rax
    shr $1, %rdi
2:  shr $31, %rdi
    dec %ecx
    jnz 1b
    ret
