# Name patterns.  In a pattern the byte 1 stands for any text and 2 for any
# character, so that a quoted * is just a star.
.include "user.inc"

# glob_prepare(rdi pattern): * and ? to these bytes, in place; \ quotes
FN glob_prepare
    mov %rdi, %rsi
1:  mov (%rsi), %al
    inc %rsi
    cmp $'\\', %al
    jne 2f
    cmpb $0, (%rsi)
    je 4f
    mov (%rsi), %al
    inc %rsi
    jmp 4f
2:  cmp $'*', %al
    jne 3f
    mov $1, %al
3:  cmp $'?', %al
    jne 4f
    mov $2, %al
4:  mov %al, (%rdi)
    inc %rdi
    test %al, %al
    jnz 1b
    ret

# glob_match(rdi pattern, rsi name) -> ZF when it matches
FN glob_match
    xor %r8d, %r8d                      # position after the last star
1:  mov (%rsi), %al
    mov (%rdi), %cl
    cmp $1, %cl
    je 4f
    test %al, %al
    jz 5f
    cmp $2, %cl
    je 2f
    cmp %al, %cl
    jne 3f
2:  inc %rdi
    inc %rsi
    jmp 1b
3:  test %r8, %r8                       # retry with the star one longer
    jz 6f
    inc %r9
    mov %r8, %rdi
    mov %r9, %rsi
    jmp 1b
4:  inc %rdi
    mov %rdi, %r8
    mov %rsi, %r9
    jmp 1b
5:  test %cl, %cl
    ret
6:  or $1, %eax
    ret
