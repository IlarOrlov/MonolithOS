# Freestanding string and memory primitives.
.include "macros.inc"

# memcpy(rdi dst, rsi src, rdx n) -> rax dst
FN memcpy
    mov %rdi, %rax
    mov %rdx, %rcx
    rep movsb
    ret

# memmove(rdi dst, rsi src, rdx n) -> rax dst
FN memmove
    mov %rdi, %rax
    mov %rdx, %rcx
    mov %rdi, %r8
    sub %rsi, %r8
    cmp %rdx, %r8               # unsigned: dst inside [src, src+n)?
    jb 1f
    rep movsb
    ret
1:  lea -1(%rdi,%rdx), %rdi
    lea -1(%rsi,%rdx), %rsi
    std
    rep movsb
    cld
    ret

# memset(rdi dst, sil byte, rdx n) -> rax dst
FN memset
    mov %rdi, %r8
    movzbl %sil, %eax
    mov %rdx, %rcx
    rep stosb
    mov %r8, %rax
    ret

# memcmp_ct(rdi, rsi, rdx n) -> rax 0 when equal; constant time.
FN memcmp_ct
    xor %eax, %eax
    test %rdx, %rdx
    jz 2f
1:  movzbl -1(%rdi,%rdx), %ecx
    xorb -1(%rsi,%rdx), %cl
    or %ecx, %eax
    dec %rdx
    jnz 1b
2:  ret

# strlen(rdi) -> rax
FN strlen
    xor %eax, %eax
1:  cmpb $0, (%rdi,%rax)
    je 2f
    inc %rax
    jmp 1b
2:  ret

# strcmp(rdi, rsi) -> rax <0, 0, >0
FN strcmp
1:  movzbl (%rdi), %eax
    movzbl (%rsi), %ecx
    cmp %ecx, %eax
    jne 2f
    test %eax, %eax
    jz 3f
    inc %rdi
    inc %rsi
    jmp 1b
2:  sub %rcx, %rax
3:  ret

# strlcpy(rdi dst, rsi src, rdx size) -> rax bytes copied; always terminates.
FN strlcpy
    xor %eax, %eax
    test %rdx, %rdx
    jz 3f
    dec %rdx
1:  cmp %rdx, %rax
    jae 2f
    movzbl (%rsi,%rax), %ecx
    test %cl, %cl
    jz 2f
    mov %cl, (%rdi,%rax)
    inc %rax
    jmp 1b
2:  movb $0, (%rdi,%rax)
3:  ret
