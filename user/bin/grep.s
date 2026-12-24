# grep [-i] [-v] [-n] [-c] PATTERN [FILE...]
# Patterns: ^ start, $ end, . any character, [a-z] [^a-z] sets, x* repetition,
# \x literal.
.include "user.inc"
BSS f_icase, 8
BSS f_inv, 8
BSS f_num, 8
BSS f_count, 8
BSS f_name, 8
BSS pat, 256
BSS line, 4096
BSS fold, 4096
BSS total, 8
BSS failed, 8
FN main
    push %rbx
    push %r12
    lea 8(%rsi), %rbx
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 9f
    cmpb $'-', (%rdi)
    jne 3f
    cmpb $0, 1(%rdi)
    je 3f
2:  inc %rdi
    mov (%rdi), %al
    lea f_icase(%rip), %rcx
    cmp $'i', %al
    je 21f
    lea f_inv(%rip), %rcx
    cmp $'v', %al
    je 21f
    lea f_num(%rip), %rcx
    cmp $'n', %al
    je 21f
    lea f_count(%rip), %rcx
    cmp $'c', %al
    je 21f
    test %al, %al
    jnz 9f
    add $8, %rbx
    jmp 1b
21: movb $1, (%rcx)
    jmp 2b
3:  mov %rdi, %rsi
    lea pat(%rip), %rdi
    mov $256, %edx
    call strlcpy
    cmpb $0, f_icase(%rip)
    je 4f
    lea pat(%rip), %rdi
    mov %rdi, %rsi
    call lower
4:  add $8, %rbx
    cmpq $0, (%rbx)
    jne 5f
    xor %edi, %edi
    xor %esi, %esi
    call search
    jmp 7f
5:  cmpq $0, 8(%rbx)
    setne f_name(%rip)
6:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 7f
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js 61f
    mov %eax, %r12d
    mov %eax, %edi
    mov (%rbx), %rsi
    call search
    mov %r12d, %edi
    SYS CLOSE
    jmp 62f
61: mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    movl $1, failed(%rip)
62: add $8, %rbx
    jmp 6b
7:  mov $2, %eax                        # 0 found, 1 not found, 2 trouble
    cmpl $0, failed(%rip)
    jne 8f
    xor %eax, %eax
    cmpq $0, total(%rip)
    sete %al
8:  pop %r12
    pop %rbx
    ret
9:  DIE "usage: grep [-i] [-v] [-n] [-c] PATTERN [FILE...]\n"

lower:                                  # rdi dst, rsi src string
1:  mov (%rsi), %al
    lea -'A'(%rax), %ecx
    cmp $25, %cl
    ja 2f
    add $32, %al
2:  mov %al, (%rdi)
    inc %rsi
    inc %rdi
    test %al, %al
    jnz 1b
    ret

search:                                 # edi fd, rsi name
    push %rbx
    push %rbp
    push %r12
    push %r13
    mov %rsi, %rbx
    xor %ebp, %ebp                      # line number
    xor %r12d, %r12d                    # matches here
    call rd_open
1:  lea line(%rip), %rdi
    mov $4096, %esi
    call getline
    test %rax, %rax
    js 5f
    inc %rbp
    lea line(%rip), %rsi
    cmpb $0, f_icase(%rip)
    je 2f
    lea fold(%rip), %rdi
    call lower
    lea fold(%rip), %rsi
2:  lea pat(%rip), %rdi
    call match
    xor f_inv(%rip), %eax
    jz 1b
    inc %r12
    cmpb $0, f_count(%rip)
    jne 1b
    cmpb $0, f_name(%rip)
    je 3f
    mov %rbx, %rsi
    PRINTF "%s:"
3:  cmpb $0, f_num(%rip)
    je 4f
    mov %rbp, %rsi
    PRINTF "%u:"
4:  lea line(%rip), %rdi
    call print
    mov $10, %edi
    call putc
    jmp 1b
5:  add %r12, total(%rip)
    cmpb $0, f_count(%rip)
    je 7f
    cmpb $0, f_name(%rip)
    je 6f
    mov %rbx, %rsi
    PRINTF "%s:"
6:  mov %r12, %rsi
    PRINTF "%u\n"
7:  pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# match(rdi pattern, rsi text) -> eax 1 when it occurs anywhere
match:
    cmpb $'^', (%rdi)
    jne 1f
    inc %rdi
    jmp here
1:  push %rdi
    push %rsi
    call here
    pop %rsi
    pop %rdi
    test %eax, %eax
    jnz 2f
    cmpb $0, (%rsi)
    lea 1(%rsi), %rsi
    jne 1b
2:  ret

# here(rdi pattern, rsi text) -> eax 1 when it matches at this position
here:
    push %rbx
    push %rbp
    push %r12
    mov %rdi, %rbx
    mov %rsi, %rbp
1:  cmpb $0, (%rbx)
    je 8f
    cmpw $'$', (%rbx)                   # "$" and nothing after it
    jne 2f
    cmpb $0, (%rbp)
    je 8f
    jmp 9f
2:  call atom
    cmpb $'*', (%r12)
    je 3f
    call one
    jne 9f
    inc %rbp
    mov %r12, %rbx
    jmp 1b
3:  lea 1(%r12), %rdi                   # x*: try zero, one, two ... copies
    mov %rbp, %rsi
    call here
    test %eax, %eax
    jnz 8f
    call one
    jne 9f
    inc %rbp
    jmp 3b
8:  mov $1, %eax
    jmp 10f
9:  xor %eax, %eax
10: pop %r12
    pop %rbp
    pop %rbx
    ret

atom:                                   # the pattern for one character is
    lea 1(%rbx), %r12                   # rbx to r12
    cmpb $'\\', (%rbx)
    jne 1f
    cmpb $1, (%r12)                     # "\\" at the very end is itself
    sbb $-1, %r12
    ret
1:  cmpb $'[', (%rbx)
    jne 3f
    mov %r12, %rax
    cmpb $'^', (%rax)
    jne 2f
    inc %rax
2:  cmpb $0, (%rax)                     # "]" ends the set unless it is first
    je 3f                               # no end: "[" is an ordinary character
    inc %rax
    cmpb $']', (%rax)
    jne 2b
    lea 1(%rax), %r12
3:  ret

one:                                    # ZF when the text goes on with a
    movzbl (%rbp), %ecx                 # character that rbx to r12 allows
    cmp $1, %cl
    jb 8f
    mov (%rbx), %al
    cmp $'.', %al
    je 9f
    lea 1(%rbx), %rdx
    cmp %rdx, %r12
    je 2f
    cmp $'[', %al
    je 3f
    mov (%rdx), %al                     # \x
2:  cmp %al, %cl
    ret
3:  xor %r8d, %r8d                      # [set], [^set], with ranges like a-z
    cmpb $'^', (%rdx)
    jne 4f
    inc %r8d
    inc %rdx
4:  lea -1(%r12), %r9
5:  cmp %r9, %rdx
    jae 7f
    mov (%rdx), %al
    lea 2(%rdx), %r10
    cmpb $'-', 1(%rdx)
    jne 6f
    cmp %r9, %r10
    jae 6f
    add $3, %rdx
    cmp %al, %cl
    jb 5b
    cmp (%r10), %cl
    ja 5b
    jmp 61f
6:  inc %rdx
    cmp %al, %cl
    jne 5b
61: test %r8d, %r8d
    ret
7:  cmp $1, %r8d
    ret
8:  or $1, %eax                         # the end of the text: ZF clear
9:  ret
