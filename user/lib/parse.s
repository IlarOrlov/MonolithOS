# Numbers, addresses, text helpers, calendar.
.include "user.inc"

# scan_num(rdi text) -> rax value, rdi first unused character; CF when there
# is no number or it overflows.  Decimal, or hex after 0x.
FN scan_num
    xor %eax, %eax
    mov $10, %ecx
    cmpb $'0', (%rdi)
    jne 1f
    mov 1(%rdi), %dl
    or $0x20, %dl
    cmp $'x', %dl
    jne 1f
    mov $16, %ecx
    add $2, %rdi
1:  mov %rdi, %r8
2:  movzbl (%rdi), %esi
    sub $'0', %esi
    cmp $9, %esi
    jbe 3f
    cmp $16, %ecx
    jne 4f
    add $'0', %esi
    or $0x20, %esi
    sub $'a'-10, %esi
    cmp $10, %esi
    jb 4f
    cmp $15, %esi
    ja 4f
3:  mul %rcx
    jo 5f
    add %rsi, %rax
    jc 5f
    inc %rdi
    jmp 2b
4:  cmp %r8, %rdi
    je 5f
    clc
    ret
5:  stc
    ret

# parse_num(rdi string) -> rax; CF unless the whole string is a number
FN parse_num
    call scan_num
    jc 1f
    cmpb $1, (%rdi)
    cmc
1:  ret

# parse_ip(rdi string) -> eax network order; CF unless dotted quad
FN parse_ip
    push %rbx
    push %r12
    xor %ebx, %ebx
    mov $4, %r12d
1:  cmpb $'0', (%rdi)
    jb 8f
    call scan_num
    jc 8f
    cmp $255, %rax
    ja 8f
    or %eax, %ebx
    ror $8, %ebx
    dec %r12d
    jz 2f
    cmpb $'.', (%rdi)
    jne 8f
    inc %rdi
    jmp 1b
2:  cmpb $0, (%rdi)
    jne 8f
    mov %ebx, %eax
    clc
    jmp 9f
8:  stc
9:  pop %r12
    pop %rbx
    ret

# streq(rdi, rsi): ZF set when equal
FN streq
    call strcmp
    test %rax, %rax
    ret

# strchr(rdi string, sil char) -> rax pointer or 0
FN strchr
    mov %rdi, %rax
1:  mov (%rax), %cl
    cmp %sil, %cl
    je 2f
    inc %rax
    test %cl, %cl
    jnz 1b
    xor %eax, %eax
2:  ret

# basename(rdi path) -> rax
FN basename
    mov %rdi, %rax
1:  movzbl (%rdi), %ecx
    inc %rdi
    cmp $'/', %cl
    cmove %rdi, %rax
    test %cl, %cl
    jnz 1b
    ret

# path_join(rdi out[512], rsi directory, rdx name) -> rax out
FN path_join
    push %rbx
    push %r12
    push %r13
    mov %rdi, %rbx
    mov %rdx, %r12
    mov $256, %edx
    call strlcpy
    test %rax, %rax
    jz 1f
    cmpb $'/', -1(%rbx,%rax)
    je 1f
    movb $'/', (%rbx,%rax)
    inc %rax
1:  lea (%rbx,%rax), %rdi
    mov %r12, %rsi
    mov $250, %edx
    call strlcpy
    mov %rbx, %rax
    pop %r13
    pop %r12
    pop %rbx
    ret

# hex_encode(rdi out, rsi data, rdx len): lower case, NUL terminated
FN hex_encode
1:  test %rdx, %rdx
    jz 2f
    movzbl (%rsi), %eax
    mov %eax, %ecx
    shr $4, %eax
    and $15, %ecx
    lea hexdigits(%rip), %r8
    mov (%r8,%rax), %al
    mov (%r8,%rcx), %cl
    mov %al, (%rdi)
    mov %cl, 1(%rdi)
    add $2, %rdi
    inc %rsi
    dec %rdx
    jmp 1b
2:  movb $0, (%rdi)
    ret
.section .rodata
hexdigits: .ascii "0123456789abcdef"

# hex_decode(rdi out, rsi text, rdx bytes) -> CF on a non-hex character
FN hex_decode
1:  test %rdx, %rdx
    jz 3f
    call 4f
    jc 9f
    shl $4, %eax
    mov %eax, %ecx
    call 4f
    jc 9f
    or %ecx, %eax
    mov %al, (%rdi)
    inc %rdi
    dec %rdx
    jmp 1b
3:  clc
9:  ret
4:  movzbl (%rsi), %eax                 # one digit
    inc %rsi
    sub $'0', %eax
    cmp $10, %eax
    jb 5f
    add $'0', %eax
    or $0x20, %eax
    sub $'a', %eax
    cmp $6, %eax
    jae 6f
    add $10, %eax
5:  clc
    ret
6:  stc
    ret

# fmt_time(rdi buf[20], rsi seconds since 1970): YYYY-MM-DD HH:MM:SS
FN fmt_time
    push %rbx
    push %r12
    push %r13
    push %rdi
    mov %rsi, %rax
    xor %edx, %edx
    mov $86400, %ecx
    div %rcx
    mov %rdx, %r13                      # second of day
    add $719468, %rax                   # civil date from day count
    xor %edx, %edx
    mov $146097, %ecx
    div %rcx
    imul $400, %eax, %r8d               # era years
    mov %edx, %r9d                      # day of era
    mov %r9d, %eax
    xor %edx, %edx
    mov $1460, %ecx
    div %ecx
    mov %r9d, %ebx
    sub %eax, %ebx
    mov %r9d, %eax
    xor %edx, %edx
    mov $36524, %ecx
    div %ecx
    add %eax, %ebx
    mov %r9d, %eax
    xor %edx, %edx
    mov $146096, %ecx
    div %ecx
    sub %eax, %ebx
    mov %ebx, %eax
    xor %edx, %edx
    mov $365, %ecx
    div %ecx
    mov %eax, %ebx                      # year of era
    add %eax, %r8d
    imul $365, %ebx, %ecx
    mov %ebx, %eax
    shr $2, %eax
    add %eax, %ecx
    mov %ebx, %eax
    xor %edx, %edx
    mov $100, %esi
    div %esi
    sub %eax, %ecx
    sub %ecx, %r9d                      # day of year, from 1 March
    lea 2(%r9,%r9,4), %eax
    xor %edx, %edx
    mov $153, %ecx
    div %ecx
    mov %eax, %r10d                     # month, March = 0
    imul $153, %eax, %eax
    add $2, %eax
    xor %edx, %edx
    mov $5, %ecx
    div %ecx
    sub %eax, %r9d
    inc %r9d                            # day of month
    add $3, %r10d
    cmp $12, %r10d
    jbe 1f
    sub $12, %r10d
    inc %r8d
1:  mov %r13d, %eax
    xor %edx, %edx
    mov $60, %ecx
    div %ecx
    push %rdx                           # seconds
    xor %edx, %edx
    div %ecx
    push %rdx                           # minutes
    push %rax                           # hours
    push %r9
    push %r10
    push %r8
    mov 48(%rsp), %rdi
    mov $20, %esi
    STR %rdx, "%04u-%02u-%02u %02u:%02u:%02u"
    mov %rsp, %rcx
    call vfmt
    add $56, %rsp
    pop %r13
    pop %r12
    pop %rbx
    ret
