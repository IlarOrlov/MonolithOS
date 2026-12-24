# Bounded string formatting shared by the kernel log and user printf.
.include "macros.inc"

# vfmt(rdi buf, rsi size, rdx fmt, rcx args) -> rax length written
# args points at an array of 64-bit values.
# Supports %[-][0][width] with d u x s c, i (IPv4 address) and %%.
FN vfmt
    ENTER
    sub $40, %rsp               # 0..31 digits, 32 base pointer
    mov %rdi, 32(%rsp)
    mov %rdi, %r12
    lea -1(%rdi,%rsi), %r13
    mov %rdx, %r14
    mov %rcx, %r15
.Lnext:
    movzbl (%r14), %eax
    inc %r14
    test %al, %al
    jz .Ldone
    cmp $'%', %al
    je .Lspec
.Lputc:
    cmp %r13, %r12
    jae .Lnext
    mov %al, (%r12)
    inc %r12
    jmp .Lnext
.Lspec:
    xor %ebx, %ebx              # width
    xor %ebp, %ebp              # bit0 left, bit1 zero pad
    cmpb $'-', (%r14)
    jne 1f
    or $1, %ebp
    inc %r14
1:  cmpb $'0', (%r14)
    jne 2f
    or $2, %ebp
    inc %r14
2:  movzbl (%r14), %eax
    inc %r14
    lea -48(%rax), %ecx
    cmp $9, %ecx
    ja 3f
    imul $10, %ebx, %ebx
    add %ecx, %ebx
    jmp 2b
3:  test %al, %al
    jz .Ldone
    cmp $'%', %al
    je .Lputc
    mov (%r15), %rdx
    add $8, %r15
    cmp $'s', %al
    je .Lstrarg
    cmp $'c', %al
    je .Lchr
    cmp $'i', %al
    je .Lip
    lea 31(%rsp), %rdi          # digits grow downwards
    mov $10, %r9d
    xor %r10d, %r10d            # negative flag
    cmp $'x', %al
    je .Lhex
    cmp $'d', %al
    jne .Lnum
    test %rdx, %rdx
    jns .Lnum
    neg %rdx
    inc %r10d
    jmp .Lnum
.Lhex:
    mov $16, %r9d
.Lnum:
    mov %rdx, %rax
    lea 31(%rsp), %r8
4:  xor %edx, %edx
    div %r9
    cmp $10, %dl
    jb 5f
    add $39, %dl
5:  add $48, %dl
    dec %rdi
    mov %dl, (%rdi)
    test %rax, %rax
    jnz 4b
    test %r10d, %r10d
    jz 6f
    dec %rdi
    movb $'-', (%rdi)
6:  mov %r8, %rdx
    sub %rdi, %rdx
    jmp .Lemit
.Lip:                           # last octet first, digits right to left
    lea 31(%rsp), %rdi
    mov $4, %r8d
    mov $10, %r9d
    bswap %edx
    mov %edx, %r10d
21: movzbl %r10b, %eax
    shr $8, %r10d
22: xor %edx, %edx
    div %r9d
    add $48, %dl
    dec %rdi
    mov %dl, (%rdi)
    test %eax, %eax
    jnz 22b
    dec %r8d
    jz 23f
    dec %rdi
    movb $'.', (%rdi)
    jmp 21b
23: lea 31(%rsp), %rdx
    sub %rdi, %rdx
    jmp .Lemit
.Lchr:
    mov %dl, (%rsp)
    mov %rsp, %rdi
    mov $1, %edx
    jmp .Lemit
.Lstrarg:
    mov %rdx, %rdi
    call strlen
    mov %rax, %rdx
.Lemit:                         # rdi text, rdx length
    mov %rbx, %rcx
    sub %rdx, %rcx              # padding
    mov $' ', %al
    test $1, %ebp
    jnz 9f
    test $2, %ebp
    jz 7f
    mov $'0', %al
7:  test %rcx, %rcx
    jle 9f
8:  cmp %r13, %r12
    jae 9f
    mov %al, (%r12)
    inc %r12
    dec %rcx
    jnz 8b
9:  test %rdx, %rdx
    jz 11f
    cmp %r13, %r12
    jae 11f
    movzbl (%rdi), %r8d
    mov %r8b, (%r12)
    inc %r12
    inc %rdi
    dec %rdx
    jmp 9b
11: test $1, %ebp
    jz .Lnext
12: test %rcx, %rcx
    jle .Lnext
    cmp %r13, %r12
    jae .Lnext
    movb $' ', (%r12)
    inc %r12
    dec %rcx
    jmp 12b
.Ldone:
    movb $0, (%r12)
    mov %r12, %rax
    sub 32(%rsp), %rax
    add $40, %rsp
    LEAVE
    ret
