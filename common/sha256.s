# SHA-256 (FIPS 180-4).  Linked into the boot loader and user programs.
.include "macros.inc"

.set SHA_STATE, 0
.set SHA_LEN, 32
.set SHA_BUF, 40
.set SHA_CTX, 104

.section .rodata
.balign 16
.Lk256:
    .long 0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5
    .long 0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174
    .long 0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da
    .long 0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967
    .long 0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85
    .long 0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070
    .long 0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3
    .long 0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
.Liv256:
    .long 0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a,0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19

.macro ROUND a b c d e f g h off
    mov \e, %r12d
    ror $14, %r12d
    xor \e, %r12d
    ror $5, %r12d
    xor \e, %r12d
    ror $6, %r12d
    add %r12d, \h
    mov \f, %r12d
    xor \g, %r12d
    and \e, %r12d
    xor \g, %r12d
    add %r12d, \h
    add 4*\off(%r15,%r14,4), \h
    add 4*\off(%rsp,%r14,4), \h
    add \h, \d
    mov \a, %r12d
    ror $9, %r12d
    xor \a, %r12d
    ror $11, %r12d
    xor \a, %r12d
    ror $2, %r12d
    add %r12d, \h
    mov \a, %r12d
    or \b, %r12d
    and \c, %r12d
    mov \a, %r13d
    and \b, %r13d
    or %r13d, %r12d
    add %r12d, \h
.endm

# sha256_block(rdi state, rsi block)
FN sha256_block
    ENTER
    sub $256, %rsp
    xor %ecx, %ecx
1:  mov (%rsi,%rcx,4), %eax
    bswap %eax
    mov %eax, (%rsp,%rcx,4)
    inc %ecx
    cmp $16, %ecx
    jb 1b
2:  mov -60(%rsp,%rcx,4), %eax
    mov %eax, %edx
    mov %eax, %ebx
    ror $7, %eax
    ror $18, %edx
    shr $3, %ebx
    xor %edx, %eax
    xor %ebx, %eax
    mov -8(%rsp,%rcx,4), %edx
    mov %edx, %ebx
    mov %edx, %ebp
    ror $17, %edx
    ror $19, %ebx
    shr $10, %ebp
    xor %ebx, %edx
    xor %ebp, %edx
    add %edx, %eax
    add -64(%rsp,%rcx,4), %eax
    add -28(%rsp,%rcx,4), %eax
    mov %eax, (%rsp,%rcx,4)
    inc %ecx
    cmp $64, %ecx
    jb 2b
    lea .Lk256(%rip), %r15
    xor %r14d, %r14d
    mov 0(%rdi), %eax
    mov 4(%rdi), %ebx
    mov 8(%rdi), %ecx
    mov 12(%rdi), %edx
    mov 16(%rdi), %r8d
    mov 20(%rdi), %r9d
    mov 24(%rdi), %r10d
    mov 28(%rdi), %r11d
3:  ROUND %eax %ebx %ecx %edx %r8d %r9d %r10d %r11d 0
    ROUND %r11d %eax %ebx %ecx %edx %r8d %r9d %r10d 1
    ROUND %r10d %r11d %eax %ebx %ecx %edx %r8d %r9d 2
    ROUND %r9d %r10d %r11d %eax %ebx %ecx %edx %r8d 3
    ROUND %r8d %r9d %r10d %r11d %eax %ebx %ecx %edx 4
    ROUND %edx %r8d %r9d %r10d %r11d %eax %ebx %ecx 5
    ROUND %ecx %edx %r8d %r9d %r10d %r11d %eax %ebx 6
    ROUND %ebx %ecx %edx %r8d %r9d %r10d %r11d %eax 7
    add $8, %r14d
    cmp $64, %r14d
    jb 3b
    add %eax, 0(%rdi)
    add %ebx, 4(%rdi)
    add %ecx, 8(%rdi)
    add %edx, 12(%rdi)
    add %r8d, 16(%rdi)
    add %r9d, 20(%rdi)
    add %r10d, 24(%rdi)
    add %r11d, 28(%rdi)
    add $256, %rsp
    LEAVE
    ret

# sha256_init(rdi ctx)
FN sha256_init
    lea .Liv256(%rip), %rsi
    mov $8, %ecx
    rep movsl
    movq $0, (%rdi)
    ret

# sha256_update(rdi ctx, rsi data, rdx len)
FN sha256_update
    push %rbx
    push %r12
    push %r13
    mov %rdi, %rbx
    mov %rsi, %r12
    mov %rdx, %r13
1:  test %r13, %r13
    jz 4f
    mov SHA_LEN(%rbx), %rax
    and $63, %eax
    jnz 2f
    cmp $64, %r13
    jb 2f
    mov %rbx, %rdi              # whole block straight from the input
    mov %r12, %rsi
    call sha256_block
    addq $64, SHA_LEN(%rbx)
    add $64, %r12
    sub $64, %r13
    jmp 1b
2:  mov $64, %ecx
    sub %eax, %ecx
    cmp %r13, %rcx
    cmova %r13, %rcx
    sub %rcx, %r13
    add %rcx, SHA_LEN(%rbx)
    lea SHA_BUF(%rbx,%rax), %rdi
    mov %r12, %rsi
    rep movsb
    mov %rsi, %r12
    testb $63, SHA_LEN(%rbx)
    jnz 1b
    mov %rbx, %rdi
    lea SHA_BUF(%rbx), %rsi
    call sha256_block
    jmp 1b
4:  pop %r13
    pop %r12
    pop %rbx
    ret

# sha256_final(rdi ctx, rsi out32)
FN sha256_final
    push %rbx
    push %r12
    push %r13
    mov %rdi, %rbx
    mov %rsi, %r12
    mov SHA_LEN(%rbx), %r13
    mov %r13, %rax
    and $63, %eax
    movb $0x80, SHA_BUF(%rbx,%rax)
    inc %eax
    cmp $56, %eax
    jbe 1f
    lea SHA_BUF(%rbx,%rax), %rdi
    mov $64, %ecx
    sub %eax, %ecx
    xor %eax, %eax
    rep stosb
    mov %rbx, %rdi
    lea SHA_BUF(%rbx), %rsi
    call sha256_block
    xor %eax, %eax
1:  lea SHA_BUF(%rbx,%rax), %rdi
    mov $56, %ecx
    sub %eax, %ecx
    xor %eax, %eax
    rep stosb
    shl $3, %r13
    bswap %r13
    mov %r13, SHA_BUF+56(%rbx)
    mov %rbx, %rdi
    lea SHA_BUF(%rbx), %rsi
    call sha256_block
    xor %ecx, %ecx
2:  mov (%rbx,%rcx,4), %eax
    bswap %eax
    mov %eax, (%r12,%rcx,4)
    inc %ecx
    cmp $8, %ecx
    jb 2b
    pop %r13
    pop %r12
    pop %rbx
    ret
