# Interactive line editor: cursor movement, history, completion hook.
.include "user.inc"

.set HIST, 32
.set LINE, 512

BSS rl_prompt, 8
BSS rl_plen, 8                          # columns the prompt occupies
BSS rl_buf, 8
BSS rl_size, 8
BSS rl_len, 8
BSS rl_pos, 8
BSS rl_complete, 8                      # optional hook: rdi buf, rsi cursor
BSS rl_hist, HIST*LINE
BSS rl_hcount, 8                        # lines ever stored
BSS rl_hback, 8                         # how far back we are browsing
BSS rl_save, LINE
BSS rl_out, 2048
BSS rl_tabs, 8                          # consecutive TAB presses

rl_getc:                                # -> eax character, -1 at the end
    push $0
    xor %edi, %edi
    mov %rsp, %rsi
    mov $1, %edx
    SYS READ
    pop %rcx
    cmp $1, %rax
    mov $-1, %eax
    cmove %ecx, %eax
    ret

# rl_refresh(): redraw the line, scrolling sideways when it is too long
FN rl_refresh
    push %rbx
    push %r12
    lea rl_out(%rip), %rbx
    movb $13, (%rbx)
    lea 1(%rbx), %rdi
    mov rl_prompt(%rip), %rsi
    mov $512, %edx
    call strlcpy
    lea 1(%rbx,%rax), %rdi
    mov $79, %ecx
    sub rl_plen(%rip), %ecx             # columns available for text
    mov rl_pos(%rip), %eax
    xor %edx, %edx                      # first character shown
    cmp %ecx, %eax
    jbe 1f
    mov %eax, %edx
    sub %ecx, %edx
1:  sub %edx, %eax
    mov %eax, %r12d                     # cursor column within the text
    mov rl_len(%rip), %eax
    sub %edx, %eax
    cmp %eax, %ecx
    cmova %eax, %ecx
    mov rl_buf(%rip), %rsi
    add %rdx, %rsi
    rep movsb
    movl $0x0d4b5b1b, (%rdi)            # ESC [ K, CR
    add $4, %rdi
    add rl_plen(%rip), %r12d
    jz 2f
    mov $16, %esi
    STR %rdx, "\033[%uC"
    mov %r12d, %ecx
    push %rdi
    call sprintf
    pop %rdi
    add %rax, %rdi
2:  mov %rdi, %rdx
    sub %rbx, %rdx
    mov %rbx, %rsi
    call out
    pop %r12
    pop %rbx
    ret

# rl_insert(rdi text, rsi length): insert at the cursor
FN rl_insert
    push %rbx
    push %r12
    push %r13
    mov %rdi, %r12
    mov %rsi, %r13
    mov rl_len(%rip), %rax
    lea 1(%rax,%rsi), %rcx
    cmp rl_size(%rip), %rcx
    ja 9f
    mov rl_buf(%rip), %rbx
    mov rl_pos(%rip), %rcx
    mov %rax, %rdx
    sub %rcx, %rdx
    lea (%rbx,%rcx), %rsi
    lea (%rsi,%r13), %rdi
    call memmove
    mov rl_pos(%rip), %rcx
    lea (%rbx,%rcx), %rdi
    mov %r12, %rsi
    mov %r13, %rcx
    rep movsb
    add %r13, rl_len(%rip)
    add %r13, rl_pos(%rip)
    mov rl_len(%rip), %rax
    movb $0, (%rbx,%rax)
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# rl_erase(rdi from, rsi to): delete that range, cursor to its start
rl_erase:
    push %rbx
    mov rl_buf(%rip), %rbx
    mov rl_len(%rip), %rdx
    sub %rsi, %rdx
    mov %rdi, rl_pos(%rip)
    sub %rdi, %rsi
    sub %rsi, rl_len(%rip)
    add %rdi, %rsi
    add %rbx, %rdi
    add %rbx, %rsi
    call memmove
    mov rl_len(%rip), %rax
    movb $0, (%rbx,%rax)
    pop %rbx
    ret

hist_slot:                              # rax line number -> rax address
    and $HIST-1, %eax
    imul $LINE, %rax, %rax
    lea rl_hist(%rip), %rcx
    add %rcx, %rax
    ret

# rl_history_get(rdi n lines back, from 1) -> rax text, 0 when out of range
FN rl_history_get
    xor %eax, %eax
    test %rdi, %rdi
    jz 1f
    cmp $HIST, %rdi
    ja 1f
    cmp rl_hcount(%rip), %rdi
    ja 1f
    mov rl_hcount(%rip), %rax
    sub %rdi, %rax
    jmp hist_slot
1:  ret

# rl_history_add(rdi line): skips blanks and immediate repeats
FN rl_history_add
    push %rbx
    mov %rdi, %rbx
    cmpb $0, (%rbx)
    je 9f
    cmpb $' ', (%rbx)                   # leading space: keep it private
    je 9f
    mov $1, %edi
    call rl_history_get
    test %rax, %rax
    jz 1f
    mov %rax, %rdi
    mov %rbx, %rsi
    call streq
    je 9f
1:  mov rl_hcount(%rip), %rax
    incq rl_hcount(%rip)
    call hist_slot
    mov %rax, %rdi
    mov %rbx, %rsi
    mov $LINE, %edx
    call strlcpy
9:  pop %rbx
    ret

rl_load:                                # rsi text -> becomes the line
    mov rl_buf(%rip), %rdi
    mov rl_size(%rip), %rdx
    call strlcpy
    mov %rax, rl_len(%rip)
    mov %rax, rl_pos(%rip)
    ret

# readline(rdi prompt, rsi prompt columns, rdx buf, rcx size)
#   -> length, -1 on end of input, -2 on ^C.  Leaves the tty in cooked mode.
FN readline
    push %rbx
    push %r12
    mov %rdi, rl_prompt(%rip)
    mov %rsi, rl_plen(%rip)
    mov %rdx, rl_buf(%rip)
    mov $LINE, %eax
    cmp %rax, %rcx
    cmova %rax, %rcx
    mov %rcx, rl_size(%rip)
    movq $0, rl_len(%rip)
    movq $0, rl_pos(%rip)
    movq $0, rl_hback(%rip)
    movb $0, (%rdx)
    mov $1, %edi
    SYS TTYMODE
.Lrl_show:
    call rl_refresh
.Lrl_key:
    call rl_getc
    mov %eax, %ebx
    cmp $9, %ebx
    je 1f
    movl $0, rl_tabs(%rip)
1:  cmp $-1, %ebx
    je .Lrl_eof
    cmp $32, %ebx
    jb .Lrl_ctl
    cmp $126, %ebx
    ja .Lrl_key
    push %rbx
    mov %rsp, %rdi
    mov $1, %esi
    call rl_insert
    pop %rbx
    mov rl_pos(%rip), %rax              # fast path: append on screen
    cmp rl_len(%rip), %rax
    jne .Lrl_show
    add rl_plen(%rip), %rax
    cmp $78, %rax
    ja .Lrl_show
    mov %ebx, %edi
    call putc
    jmp .Lrl_key
.Lrl_ctl:
    lea .Lrl_tab(%rip), %rax
    movslq (%rax,%rbx,4), %rcx
    add %rcx, %rax
    jmp *%rax
    .section .rodata
    .balign 4
.Lrl_tab:                               # indexed by control character
    .macro K t
    .long .Lrl_\t - .Lrl_tab
    .endm
    K key; K home; K left; K intr; K del; K end; K right; K key
    K bs; K comp; K enter; K kill; K clear; K enter; K next; K key
    K prev; K key; K key; K key; K key; K ukill; K key; K word
    K key; K key; K key; K esc; K key; K key; K key; K key
    .section .text.readline
.Lrl_home:
    movq $0, rl_pos(%rip)
    jmp .Lrl_show
.Lrl_end:
    mov rl_len(%rip), %rax
    mov %rax, rl_pos(%rip)
    jmp .Lrl_show
.Lrl_left:
    cmpq $0, rl_pos(%rip)
    je .Lrl_key
    decq rl_pos(%rip)
    jmp .Lrl_show
.Lrl_right:
    mov rl_pos(%rip), %rax
    cmp rl_len(%rip), %rax
    jae .Lrl_key
    incq rl_pos(%rip)
    jmp .Lrl_show
.Lrl_bs:
    mov rl_pos(%rip), %rsi
    lea -1(%rsi), %rdi
    test %rsi, %rsi
    jz .Lrl_key
    call rl_erase
    jmp .Lrl_show
.Lrl_del:                               # ^D: end of input on an empty line
    cmpq $0, rl_len(%rip)
    je .Lrl_eof
.Lrl_delkey:
    mov rl_pos(%rip), %rdi
    lea 1(%rdi), %rsi
    cmp rl_len(%rip), %rdi
    jae .Lrl_key
    call rl_erase
    jmp .Lrl_show
.Lrl_kill:
    mov rl_pos(%rip), %rdi
    mov rl_len(%rip), %rsi
    call rl_erase
    jmp .Lrl_show
.Lrl_ukill:
    xor %edi, %edi
    mov rl_pos(%rip), %rsi
    call rl_erase
    jmp .Lrl_show
.Lrl_word:                              # ^W: previous word
    mov rl_pos(%rip), %rsi
    mov %rsi, %rdi
    mov rl_buf(%rip), %rax
1:  test %rdi, %rdi
    jz 3f
    cmpb $' ', -1(%rax,%rdi)
    jne 2f
    dec %rdi
    jmp 1b
2:  test %rdi, %rdi
    jz 3f
    cmpb $' ', -1(%rax,%rdi)
    je 3f
    dec %rdi
    jmp 2b
3:  call rl_erase
    jmp .Lrl_show
.Lrl_clear:
    PRINT "\033[2J\033[H"
    jmp .Lrl_show
.Lrl_comp:
    mov rl_complete(%rip), %rax
    test %rax, %rax
    jz .Lrl_key
    incl rl_tabs(%rip)
    mov rl_buf(%rip), %rdi
    mov rl_pos(%rip), %rsi
    call *%rax
    jmp .Lrl_show
.Lrl_prev:
    mov rl_hback(%rip), %rdi
    inc %rdi
    call rl_history_get
    test %rax, %rax
    jz .Lrl_key
    mov %rax, %r12
    cmpq $0, rl_hback(%rip)             # keep the unfinished line
    jne 1f
    lea rl_save(%rip), %rdi
    mov rl_buf(%rip), %rsi
    mov $LINE, %edx
    call strlcpy
1:  incq rl_hback(%rip)
    mov %r12, %rsi
    call rl_load
    jmp .Lrl_show
.Lrl_next:
    mov rl_hback(%rip), %rdi
    test %rdi, %rdi
    jz .Lrl_key
    dec %rdi
    mov %rdi, rl_hback(%rip)
    call rl_history_get
    mov %rax, %rsi
    test %rax, %rax
    jnz 1f
    lea rl_save(%rip), %rsi
1:  call rl_load
    jmp .Lrl_show
.Lrl_esc:                               # ESC [ x, ESC O x, ESC [ n ~
    call rl_getc
    cmp $'[', %eax
    je 1f
    cmp $'O', %eax
    jne .Lrl_key
1:  call rl_getc
    cmp $'A', %eax
    je .Lrl_prev
    cmp $'B', %eax
    je .Lrl_next
    cmp $'C', %eax
    je .Lrl_right
    cmp $'D', %eax
    je .Lrl_left
    cmp $'H', %eax
    je .Lrl_home
    cmp $'F', %eax
    je .Lrl_end
    lea -'1'(%rax), %ebx
    cmp $8, %ebx
    ja .Lrl_key
    call rl_getc                        # the ~
    cmp $2, %ebx                        # 3~ delete
    je .Lrl_delkey
    cmp $0, %ebx                        # 1~ 7~ home, 4~ 8~ end
    je .Lrl_home
    cmp $6, %ebx
    je .Lrl_home
    cmp $3, %ebx
    je .Lrl_end
    cmp $7, %ebx
    je .Lrl_end
    jmp .Lrl_key
.Lrl_intr:
    PRINT "^C\n"
    mov $-2, %rbx
    jmp .Lrl_out
.Lrl_eof:
    mov $-1, %rbx
    jmp .Lrl_out
.Lrl_enter:
    mov rl_len(%rip), %rax
    mov %rax, rl_pos(%rip)
    mov $10, %edi
    call putc
    mov rl_len(%rip), %rbx
.Lrl_out:
    xor %edi, %edi
    SYS TTYMODE
    mov %rbx, %rax
    pop %r12
    pop %rbx
    ret
