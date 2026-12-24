# HMAC-SHA256 (RFC 2104) and PBKDF2-HMAC-SHA256 (RFC 8018).
.include "user.inc"

.set SHA_CTX, 104
.set H_INNER, 0                         # state after the ipad block
.set H_OUTER, 104                       # state after the opad block
.set H_WORK, 208
.set HMAC_CTX, 312

# hmac_init(rdi ctx, rsi key, rdx key length)
FN hmac_init
    push %rbx
    push %r12
    push %r13
    sub $64, %rsp
    mov %rdi, %rbx
    mov %rsi, %r12
    mov %rdx, %r13
    mov %rsp, %rdi
    xor %eax, %eax
    mov $8, %ecx
    rep stosq
    cmp $64, %r13
    ja 1f
    mov %rsp, %rdi
    mov %r12, %rsi
    mov %r13, %rcx
    rep movsb
    jmp 2f
1:  lea H_WORK(%rbx), %rdi              # long keys are hashed first
    call sha256_init
    lea H_WORK(%rbx), %rdi
    mov %r12, %rsi
    mov %r13, %rdx
    call sha256_update
    lea H_WORK(%rbx), %rdi
    mov %rsp, %rsi
    call sha256_final
2:  mov $0x3636363636363636, %rax
    lea H_INNER(%rbx), %rdi
    call 5f
    mov $0x3636363636363636^0x5c5c5c5c5c5c5c5c, %rax
    lea H_OUTER(%rbx), %rdi
    call 5f
    mov %rsp, %rdi
    xor %eax, %eax
    mov $8, %ecx
    rep stosq
    mov %rbx, %rdi
    call hmac_reset
    add $64, %rsp
    pop %r13
    pop %r12
    pop %rbx
    ret
5:  lea 8(%rsp), %rcx                   # xor the pad and absorb it
    mov $8, %edx
6:  xor %rax, -8(%rcx,%rdx,8)
    dec %edx
    jnz 6b
    push %rdi
    call sha256_init
    mov (%rsp), %rdi
    lea 16(%rsp), %rsi
    mov $64, %edx
    call sha256_update
    pop %rdi
    ret

# hmac_reset(rdi ctx): start a new message under the same key
FN hmac_reset
    lea H_INNER(%rdi), %rsi
    lea H_WORK(%rdi), %rdi
    mov $SHA_CTX/8, %ecx
    rep movsq
    ret

# hmac_update(rdi ctx, rsi data, rdx length)
FN hmac_update
    add $H_WORK, %rdi
    jmp sha256_update

# hmac_final(rdi ctx, rsi out32)
FN hmac_final
    push %rbx
    push %r12
    sub $32, %rsp
    mov %rdi, %rbx
    mov %rsi, %r12
    lea H_WORK(%rbx), %rdi
    mov %rsp, %rsi
    call sha256_final
    lea H_OUTER(%rbx), %rsi
    lea H_WORK(%rbx), %rdi
    mov $SHA_CTX/8, %ecx
    rep movsq
    lea H_WORK(%rbx), %rdi
    mov %rsp, %rsi
    mov $32, %edx
    call sha256_update
    lea H_WORK(%rbx), %rdi
    mov %r12, %rsi
    call sha256_final
    add $32, %rsp
    pop %r12
    pop %rbx
    ret

# pbkdf2(rdi password, rsi length, rdx salt16, rcx iterations, r8 out,
#        r9 output length, a multiple of 32)
# The salt is always 16 bytes.
FN pbkdf2
    ENTER
    sub $HMAC_CTX+192, %rsp             # +0 hmac, then U, T, block, state
    .set P_U, HMAC_CTX
    .set P_T, HMAC_CTX+32
    .set P_BLK, HMAC_CTX+64
    .set P_ST, HMAC_CTX+128
    .set P_IDX, HMAC_CTX+160
    mov %rdx, %r12
    mov %rcx, %r13
    mov %r8, %r14
    mov %r9, %r15
    mov %rsi, %rdx
    mov %rdi, %rsi
    mov %rsp, %rdi
    call hmac_init
    movl $0, P_IDX(%rsp)
1:  test %r15, %r15
    jle 9f
    mov %rsp, %rdi                      # U1 = HMAC(P, S || INT(i))
    call hmac_reset
    mov %rsp, %rdi
    mov %r12, %rsi
    mov $16, %edx
    call hmac_update
    incl P_IDX(%rsp)
    mov P_IDX(%rsp), %eax
    bswap %eax
    mov %eax, P_IDX+4(%rsp)
    mov %rsp, %rdi
    lea P_IDX+4(%rsp), %rsi
    mov $4, %edx
    call hmac_update
    mov %rsp, %rdi
    lea P_U(%rsp), %rsi
    call hmac_final
    lea P_BLK+32(%rsp), %rdi            # constant padding: 96 bytes hashed
    xor %eax, %eax
    mov $4, %ecx
    rep stosq
    movb $0x80, P_BLK+32(%rsp)
    movw $0x0003, P_BLK+62(%rsp)        # 768 bits, big endian
    xor %ecx, %ecx                      # work on native words from here on
2:  mov P_U(%rsp,%rcx,4), %eax
    mov %eax, P_BLK(%rsp,%rcx,4)
    bswap %eax
    mov %eax, P_T(%rsp,%rcx,4)
    inc %ecx
    cmp $8, %ecx
    jb 2b
    lea -1(%r13), %rbp
3:  test %rbp, %rbp                     # two compressions per iteration
    jz 5f
    lea H_INNER(%rsp), %rsi
    call 6f
    lea H_OUTER(%rsp), %rsi
    call 6f
    xor %ecx, %ecx
4:  mov P_ST(%rsp,%rcx,8), %rax
    xor %rax, P_T(%rsp,%rcx,8)
    inc %ecx
    cmp $4, %ecx
    jb 4b
    dec %rbp
    jmp 3b
5:  mov P_T(%rsp,%rbp,4), %eax
    bswap %eax
    mov %eax, (%r14,%rbp,4)
    inc %ebp
    cmp $8, %ebp
    jb 5b
    add $32, %r14
    sub $32, %r15
    jmp 1b
9:  mov %rsp, %rdi                      # wipe key material
    xor %eax, %eax
    mov $(HMAC_CTX+192)/8, %ecx
    rep stosq
    add $HMAC_CTX+192, %rsp
    LEAVE
    ret
6:  lea P_ST+8(%rsp), %rdi              # state = midstate; compress block
    mov $4, %ecx
    rep movsq
    lea P_ST+8(%rsp), %rdi
    lea P_BLK+8(%rsp), %rsi
    call sha256_block
    xor %ecx, %ecx                      # digest becomes the next message
7:  mov P_ST+8(%rsp,%rcx,4), %eax
    bswap %eax
    mov %eax, P_BLK+8(%rsp,%rcx,4)
    inc %ecx
    cmp $8, %ecx
    jb 7b
    ret

# chacha20_xor(rdi state, rsi data, rdx length): encrypt or decrypt in place
FN chacha20_xor
    push %rbx
    push %r12
    push %r13
    sub $64, %rsp
    mov %rdi, %rbx
    mov %rsi, %r12
    mov %rdx, %r13
1:  test %r13, %r13
    jz 9f
    mov %rbx, %rdi
    mov %rsp, %rsi
    call chacha20_block
    incl 48(%rbx)
    cmp $64, %r13
    jb 3f
    xor %ecx, %ecx
2:  mov (%rsp,%rcx,8), %rax
    xor %rax, (%r12,%rcx,8)
    inc %ecx
    cmp $8, %ecx
    jb 2b
    add $64, %r12
    sub $64, %r13
    jmp 1b
3:  mov -1(%rsp,%r13), %al
    xor %al, -1(%r12,%r13)
    dec %r13
    jnz 3b
9:  mov %rsp, %rdi
    xor %eax, %eax
    mov $8, %ecx
    rep stosq
    add $64, %rsp
    pop %r13
    pop %r12
    pop %rbx
    ret
