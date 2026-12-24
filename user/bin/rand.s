# rand [N]      N random bytes as hex (32)
# rand -p [N]   a random password of N characters (20)
.include "user.inc"
BSS buf, 1024
BSS text, 2064
FN main
    push %rbx
    push %r12
    push %r13
    lea 8(%rsi), %rbx
    xor %r12d, %r12d
    mov $32, %r13d
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
    STR %rsi, "-p"
    call streq
    jne 1f
    inc %r12d
    mov $20, %r13d
    add $8, %rbx
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
    call parse_num
    jc 9f
    lea -1(%rax), %rcx
    cmp $1023, %rcx
    ja 9f
    mov %rax, %r13
2:  test %r12d, %r12d
    jnz 3f
    lea buf(%rip), %rdi
    mov %r13, %rsi
    SYS RANDOM
    lea text(%rip), %rdi
    lea buf(%rip), %rsi
    mov %r13, %rdx
    call hex_encode
    jmp 6f
3:  lea text(%rip), %rbx                # 64 symbols: 6 unbiased bits each
4:  lea buf(%rip), %rdi
    mov $1, %esi
    SYS RANDOM
    movzbl buf(%rip), %eax
    and $63, %eax
    lea symbols(%rip), %rcx
    mov (%rcx,%rax), %al
    mov %al, (%rbx)
    inc %rbx
    dec %r13
    jnz 4b
    movb $0, (%rbx)
6:  lea text(%rip), %rsi
    PRINTF "%s"
    lea text+1023(%rip), %rdi           # printf prints up to 1023 at a time
    cmpb $0, text+1023(%rip)
    je 7f
    call strlen
    cmp $1040, %rax
    ja 7f
    lea text+1023(%rip), %rdi
    call print
7:  mov $10, %edi
    call putc
    xor %eax, %eax
    pop %r13
    pop %r12
    pop %rbx
    ret
9:  DIE "usage: rand [BYTES] | rand -p [LENGTH]   (1 to 1024)\n"
.section .rodata
symbols: .ascii "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz0123456789-_+=."
.if . - symbols != 64
    .error "need exactly 64 symbols"
.endif
