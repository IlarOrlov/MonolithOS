# more [FILE...] - read text page by page
#   space, PgDn next page   b, PgUp back   arrows one line   g G start, end
#   /TEXT find   n find again   q quit
.include "user.inc"

.set ROWS, 23
.set COLS, 80

BSS text, 8
BSS len, 8
BSS rows, 8                             # where each screen row starts, u32
BSS nrows, 8
BSS top, 8
BSS name, 8
BSS obuf, 32768
BSS needle, 80
BSS note, 8

FN main
    ENTER
    lea 8(%rsi), %rbx
    mov $1, %edi
    call isatty
    mov %eax, %r12d
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jnz 2f
    STR %rax, "standard input"
2:  cmovnz %rdi, %rax
    mov %rax, name(%rip)
    call slurp
    test %rax, %rax
    js 7f
    mov %rax, text(%rip)
    mov %rdx, len(%rip)
    test %r12d, %r12d
    jz 3f
    call layout
    cmpq $ROWS, nrows(%rip)
    ja 4f
3:  mov text(%rip), %rsi                # nothing to page
    mov len(%rip), %rdx
    call out
    jmp 5f
4:  call pager
    test %eax, %eax
    jnz 6f
5:  cmpq $0, (%rbx)
    je 6f
    add $8, %rbx
    cmpq $0, (%rbx)
    jne 1b
6:  xor %eax, %eax
    LEAVE
    ret
7:  mov name(%rip), %rdi
    mov %rax, %rsi
    call perr
    LEAVE
    ret

# skip_sgr: rsi text, rax offset of ESC, rcx end -> rax behind a colour
# sequence; CF when it is something else
skip_sgr:
    push %rax
    inc %rax
    cmp %rcx, %rax
    jae 8f
    cmpb $'[', (%rsi,%rax)
    jne 8f
1:  inc %rax
    cmp %rcx, %rax
    jae 8f
    mov (%rsi,%rax), %dl
    cmp $'m', %dl
    je 2f
    cmp $'0', %dl
    jb 8f
    cmp $';', %dl
    jbe 1b
8:  pop %rax
    stc
    ret
2:  inc %rax
    pop %rdx
    clc
    ret

layout:                                 # find the start of every row
    push %rbx
    push %r12
    mov len(%rip), %rdi
    lea 8(,%rdi,4), %rdi
    SYS ALLOC
    test %rax, %rax
    js 9f
    mov %rax, rows(%rip)
    mov %rax, %rbx
    mov text(%rip), %rsi
    mov len(%rip), %rcx
    xor %eax, %eax
    xor %r12d, %r12d                    # rows
1:  cmp %rcx, %rax
    jae 8f
    mov %eax, (%rbx,%r12,4)
    inc %r12
    xor %r8d, %r8d                      # column
2:  cmp %rcx, %rax
    jae 8f
    mov (%rsi,%rax), %dl
    cmp $27, %dl
    jne 3f
    call skip_sgr
    jnc 2b
    mov (%rsi,%rax), %dl
3:  cmp $10, %dl
    jne 4f
    inc %rax
    jmp 1b
4:  mov $1, %r9d
    cmp $9, %dl
    jne 5f
    mov %r8d, %r9d                      # to the next multiple of eight
    not %r9d
    and $7, %r9d
    inc %r9d
5:  add %r9d, %r8d
    cmp $COLS, %r8d
    ja 1b                               # does not fit: starts a new row
    inc %rax
    jmp 2b
8:  mov %r12, nrows(%rip)
    movq $0, top(%rip)
    pop %r12
    pop %rbx
    ret
9:  DIE "more: out of memory\n"

pager:                                  # -> eax non-zero to stop completely
    push %rbx
    push %r12
    movq $2, key_fd(%rip)               # standard input may be the text
    mov $1, %edi
    SYS TTYMODE
    PRINT "\033[2J"
1:  call draw
    movq $0, note(%rip)
    call getkey
    mov top(%rip), %rbx
    cmp $'q', %eax
    je 8f
    cmp $3, %eax
    je 8f
    cmp $17, %eax
    je 8f
    lea ROWS-1(%rbx), %rcx
    cmp $' ', %eax
    je 5f
    cmp $K_PGDN, %eax
    je 5f
    lea 1(%rbx), %rcx
    cmp $10, %eax
    je 5f
    cmp $K_DOWN, %eax
    je 5f
    cmp $'j', %eax
    je 5f
    lea -1(%rbx), %rcx
    cmp $K_UP, %eax
    je 5f
    cmp $'k', %eax
    je 5f
    lea -ROWS+1(%rbx), %rcx
    cmp $'b', %eax
    je 5f
    cmp $K_PGUP, %eax
    je 5f
    xor %ecx, %ecx
    cmp $'g', %eax
    je 5f
    cmp $K_HOME, %eax
    je 5f
    mov nrows(%rip), %rcx
    cmp $'G', %eax
    je 5f
    cmp $K_END, %eax
    je 5f
    cmp $'n', %eax
    je 3f
    cmp $'/', %eax
    jne 1b
    call ask
    jc 1b
3:  call find
    jmp 1b
5:  mov nrows(%rip), %rdx               # keep the last page full
    sub $ROWS, %rdx
    cmp %rdx, %rcx
    cmovg %rdx, %rcx
    test %rcx, %rcx
    jns 6f
    xor %ecx, %ecx
6:  mov %rcx, top(%rip)
    jmp 1b
8:  PRINT "\033[24;1H\033[0m\033[K"
    xor %edi, %edi
    SYS TTYMODE
    mov $1, %eax
    pop %r12
    pop %rbx
    ret

draw:
    ENTER
    lea obuf(%rip), %rbx                # output
    xor %ebp, %ebp                      # screen row
1:  lea 1(%rbp), %ecx
    mov %rbx, %rdi
    mov $32, %esi
    STR %rdx, "\033[0m\033[%u;1H\033[K"
    call sprintf
    add %rax, %rbx
    mov top(%rip), %rax
    add %rbp, %rax
    cmp nrows(%rip), %rax
    jae 7f
    mov rows(%rip), %rdx
    mov len(%rip), %rcx
    lea 1(%rax), %r12
    cmp nrows(%rip), %r12
    jae 2f
    mov (%rdx,%r12,4), %ecx             # up to the next row
2:  mov (%rdx,%rax,4), %eax
    mov text(%rip), %rsi
    xor %r8d, %r8d
3:  cmp %rcx, %rax
    jae 7f
    mov (%rsi,%rax), %dl
    cmp $27, %dl
    jne 4f
    mov %rax, %r9
    call skip_sgr
    mov $'?', %dl
    jc 5f
31: mov (%rsi,%r9), %dl                 # colours pass through
    mov %dl, (%rbx)
    inc %rbx
    inc %r9
    cmp %rax, %r9
    jb 31b
    jmp 3b
4:  cmp $10, %dl
    je 7f
    cmp $9, %dl
    jne 41f
42: movb $' ', (%rbx)
    inc %rbx
    inc %r8d
    test $7, %r8d
    jnz 42b
    inc %rax
    jmp 3b
41: cmp $32, %dl
    jb 43f
    cmp $126, %dl
    jbe 5f
43: mov $'?', %dl
5:  mov %dl, (%rbx)
    inc %rbx
    inc %r8d
    inc %rax
    jmp 3b
7:  inc %ebp
    cmp $ROWS, %ebp
    jb 1b
    lea obuf(%rip), %rsi
    mov %rbx, %rdx
    sub %rsi, %rdx
    call out
    mov top(%rip), %rax                 # status line
    lea ROWS(%rax), %rdx
    mov nrows(%rip), %rcx
    cmp %rcx, %rdx
    cmova %rcx, %rdx
    lea 1(%rax), %rsi
    mov name(%rip), %r8
    PRINTF "\033[0m\033[24;1H\033[K\033[7m %u-%u of %u  %s"
    mov note(%rip), %rsi
    test %rsi, %rsi
    jnz 8f
    STR %rsi, "space page, b back, / find, q quit"
8:  PRINTF "  %s \033[0m"
    LEAVE
    ret

ask:                                    # text to find -> needle; CF cancelled
    push %rbx
    xor %ebx, %ebx
1:  lea needle(%rip), %rsi
    movb $0, (%rsi,%rbx)
    PRINTF "\033[24;1H\033[K/%s"
    call getkey
    cmp $10, %eax
    je 3f
    cmp $3, %eax
    je 4f
    cmp $8, %eax
    je 2f
    cmp $32, %eax
    jb 1b
    cmp $126, %eax
    ja 1b
    cmp $60, %ebx
    jae 1b
    lea needle(%rip), %rcx
    mov %al, (%rcx,%rbx)
    inc %ebx
    jmp 1b
2:  test %ebx, %ebx
    jz 4f
    dec %ebx
    jmp 1b
3:  test %ebx, %ebx
    jz 4f
    clc
    pop %rbx
    ret
4:  stc
    pop %rbx
    ret

find:                                   # next row with the text in it
    ENTER
    lea needle(%rip), %rdi
    call strlen
    mov %rax, %rbp
    test %rax, %rax
    jz 9f
    mov top(%rip), %rbx
    inc %rbx
    cmp nrows(%rip), %rbx
    jae 8f
    mov rows(%rip), %rax
    mov (%rax,%rbx,4), %r12d            # search from there
    mov text(%rip), %r13
1:  lea (%r12,%rbp), %rax
    cmp len(%rip), %rax
    ja 8f
    lea (%r13,%r12), %rsi
    lea needle(%rip), %rdi
    mov %rbp, %rcx
    repe cmpsb
    je 2f
    inc %r12
    jmp 1b
2:  mov rows(%rip), %rax                # which row is that?
3:  lea 1(%rbx), %rcx
    cmp nrows(%rip), %rcx
    jae 4f
    mov (%rax,%rcx,4), %edx
    cmp %r12, %rdx
    ja 4f
    mov %rcx, %rbx
    jmp 3b
4:  mov %rbx, top(%rip)
    jmp 9f
8:  STR %rax, "not found below"
    mov %rax, note(%rip)
9:  LEAVE
    ret
