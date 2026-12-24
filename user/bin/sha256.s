# sha256 [FILE...]      print digests
# sha256 -c FILE        verify a list of "digest  name" lines
.include "user.inc"
BSS hexd, 72
BSS line, 512
FN main
    ENTER
    lea 8(%rsi), %rbx
    xor %r12d, %r12d
    mov (%rbx), %rdi
    test %rdi, %rdi
    jnz 1f
    lea hexd(%rip), %rsi
    call hash_file                      # rdi = 0: standard input
    lea hexd(%rip), %rsi
    PRINTF "%s  -\n"
    jmp 9f
1:  STR %rsi, "-c"
    call streq
    je 5f
2:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    lea hexd(%rip), %rsi
    call hash_file
    test %rax, %rax
    js 3f
    lea hexd(%rip), %rsi
    mov (%rbx), %rdx
    PRINTF "%s  %s\n"
    jmp 4f
3:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %r12d
4:  add $8, %rbx
    jmp 2b
5:  mov 8(%rbx), %rdi
    test %rdi, %rdi
    jz 8f
    call slurp
    test %rax, %rax
    js 7f
    mov %rax, %r13
6:  cmpb $0, (%r13)
    je 9f
    lea line(%rip), %rdi                # split off one line
    xor %ecx, %ecx
61: mov (%r13), %al
    test %al, %al
    jz 62f
    inc %r13
    cmp $10, %al
    je 62f
    cmp $511, %ecx
    jae 61b
    mov %al, (%rdi,%rcx)
    inc %ecx
    jmp 61b
62: movb $0, (%rdi,%rcx)
    cmp $67, %ecx                       # 64 digits, two spaces, a name
    jb 6b
    movb $0, 64(%rdi)
    lea 66(%rdi), %rdi
    mov %rdi, %rbp
    lea hexd(%rip), %rsi
    call hash_file
    STR %rdx, "MISSING"
    test %rax, %rax
    js 63f
    lea line(%rip), %rdi
    lea hexd(%rip), %rsi
    call streq
    STR %rdx, "ok"
    je 64f
    STR %rdx, "FAILED"
63: mov $1, %r12d
64: mov %rbp, %rsi
    PRINTF "%s: %s\n"
    jmp 6b
7:  mov 8(%rbx), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, %r12d
    jmp 9f
8:  DIE "usage: sha256 [FILE...] | sha256 -c LIST\n"
9:  mov %r12d, %eax
    LEAVE
    ret
