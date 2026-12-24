# VGA text console with an ANSI subset, serial mirror, keyboard, tty line
# discipline, status bar and the kernel/audit logs.
.include "defs.inc"

.set COM1, 0x3f8
.set COLS, 80
.set ROWS, 25                           # row 0 is the status bar
.set KLOG_SIZE, 32768
.set AUDIT_SIZE, 16384
.set TTYQ, 4096
.set LINE_MAX, 510                      # characters in a typed line

ZERO cur_pos, 8                         # cell index, 80..1999
ZERO cur_full, 8                        # the row is full: wrap before more text
ZERO esc_state, 8
ZERO esc_n, 8
ZERO esc_args, 32
ZERO fmt_buf, 512
ZERO bar_buf, 160
ZERO klog_buf, KLOG_SIZE
ZERO klog_head, 8                       # total bytes ever written
ZERO audit_buf, AUDIT_SIZE
ZERO audit_head, 8
ZERO tty_q, TTYQ
ZERO tty_seen, 8                        # when it was last read from
ZERO tty_held, 8                        # the serial port has to wait
ZERO tty_r, 8
ZERO tty_w, 8
ZERO tty_line, 512
ZERO tty_len, 8
ZERO tty_eof, 8
ZERO tty_raw, 8
ZERO tty_intr, 8                        # ^C seen since the last query
ZERO tty_session, 8                     # counts logins
ZERO kbd_shift, 8
ZERO kbd_ctrl, 8
ZERO kbd_caps, 8
ZERO kbd_e0, 8
ZERO has_serial, 8

.section .data
.globl cons_boot
cons_boot: .byte 1                      # mirror kprintf to the screen
cons_attr: .byte 0x07
ansi_map:  .byte 0, 4, 2, 6, 1, 5, 3, 7

.section .rodata
keymap:
    .byte 0, 27
    .ascii "1234567890-=\b\tqwertyuiop[]\n"
    .byte 0
    .ascii "asdfghjkl;'`"
    .byte 0
    .ascii "\\zxcvbnm,./"
    .byte 0, '*', 0, ' '
.set KEYMAX, . - keymap
keymap_shift:
    .byte 0, 27
    .ascii "!@#$%^&*()_+\b\tQWERTYUIOP{}\n"
    .byte 0
    .ascii "ASDFGHJKL:\"~"
    .byte 0
    .ascii "|ZXCVBNM<>?"
    .byte 0, '*', 0, ' '

FN cons_init
    mov $COM1+7, %edx                   # scratch register test
    mov $0x5a, %al
    out %al, %dx
    in %dx, %al
    cmp $0x5a, %al
    jne 1f
    movb $1, has_serial(%rip)
    mov $COM1+1, %edx
    xor %eax, %eax
    out %al, %dx
    mov $COM1+3, %edx
    mov $0x80, %al
    out %al, %dx
    mov $COM1, %edx
    mov $1, %al                         # 115200 8N1
    out %al, %dx
    inc %edx
    xor %eax, %eax
    out %al, %dx
    mov $COM1+3, %edx
    mov $3, %al
    out %al, %dx
    dec %edx
    mov $0xc7, %al
    out %al, %dx
    mov $COM1+4, %edx
    mov $0x0b, %al
    out %al, %dx
    mov $COM1+1, %edx                   # receive interrupts
    mov $1, %al
    out %al, %dx
1:  movabs $PHYSMAP+0xb8000, %rdi
    movabs $0x0720072007200720, %rax
    mov $500, %ecx
    rep stosq
    movq $COLS, cur_pos(%rip)
    jmp vga_cursor

FN vga_cursor
    mov cur_pos(%rip), %ecx
    mov $0x3d4, %edx
    mov $0x0f, %al
    out %al, %dx
    inc %edx
    mov %cl, %al
    out %al, %dx
    dec %edx
    mov $0x0e, %al
    out %al, %dx
    inc %edx
    mov %ch, %al
    out %al, %dx
    ret

serial_putc:                            # dil
    cmpb $0, has_serial(%rip)
    je 3f
    mov $100000, %ecx
    mov $COM1+5, %edx
1:  in %dx, %al
    test $0x20, %al
    jnz 2f
    dec %ecx
    jnz 1b
2:  mov $COM1, %edx
    mov %edi, %eax
    out %al, %dx
3:  ret

# cons_write(rdi kernel buffer, rsi length)
FN cons_write
    push %rbx
    push %rbp
    mov %rdi, %rbx
    mov %rsi, %rbp
1:  test %rbp, %rbp
    jz 2f
    movzbl (%rbx), %edi
    call cons_putc
    inc %rbx
    dec %rbp
    jmp 1b
2:  pop %rbp
    pop %rbx
    jmp vga_cursor

FN cons_putc
    push %rbx
    movzbl %dil, %ebx
    cmp $'\n', %bl
    jne 1f
    mov $'\r', %edi
    call serial_putc
1:  mov %ebx, %edi
    call serial_putc
    mov esc_state(%rip), %eax
    cmp $1, %eax
    je .Lesc1
    ja .Lesc2
    cmp $27, %bl
    jne 2f
    movl $1, esc_state(%rip)
    jmp .Lret
2:  mov cur_pos(%rip), %rcx
    movzbl cur_full(%rip), %esi
    movb $0, cur_full(%rip)
    cmp $'\n', %bl
    je .Lnl
    cmp $'\r', %bl
    je .Lcr
    cmp $8, %bl
    je .Lbs
    cmp $'\t', %bl
    je .Ltab
    cmp $32, %bl                        # other control characters: nothing
    jae 21f
    mov %sil, cur_full(%rip)
    jmp .Lret
21: test %esi, %esi
    jz 3f
    inc %ecx
    call scroll
3:  movabs $PHYSMAP+0xb8000, %rdx
    mov %bl, (%rdx,%rcx,2)
    mov cons_attr(%rip), %al
    mov %al, 1(%rdx,%rcx,2)
    call column
    cmp $COLS-1, %edx                   # the cursor stays in the last column
    je 4f                               # until more text arrives
    inc %ecx
    jmp .Lstore
4:  movb $1, cur_full(%rip)
.Lstore:
    mov %rcx, cur_pos(%rip)
.Lret:
    pop %rbx
    ret
.Lnl:
    call column
    sub %edx, %ecx
    add $COLS, %ecx
    call scroll
    jmp .Lstore
.Lcr:
    call column
    sub %edx, %ecx
    jmp .Lstore
.Lbs:
    test %esi, %esi                     # right behind the last character
    jnz .Lret
    cmp $COLS, %ecx                     # also back over a line break, to erase
    jbe .Lret                           # what was typed
    dec %ecx
    jmp .Lstore
.Ltab:
    call column
    add $8, %edx
    and $~7, %edx
    call to_column
    jmp .Lstore

column:                                 # rcx position -> edx column
    mov %ecx, %eax
    xor %edx, %edx
    mov $COLS, %esi
    div %esi
    ret
to_column:                              # edx, at most the last one, of row rcx
    push %rdx
    call column
    sub %edx, %ecx
    pop %rdx
    cmp $COLS-1, %edx
    jbe 1f
    mov $COLS-1, %edx
1:  add %edx, %ecx
    ret
scroll:                                 # rcx position: make room below the screen
    cmp $COLS*ROWS, %rcx
    jb 1f
    movabs $PHYSMAP+0xb8000+320, %rsi   # rows 2..24 up by one
    lea -160(%rsi), %rdi
    mov $COLS*23/4, %ecx
    rep movsq
    movzbl cons_attr(%rip), %eax
    shl $8, %eax
    or $32, %eax
    mov $COLS, %ecx
    rep stosw
    mov $COLS*24, %ecx
1:  ret

.Lesc1:
    cmp $'[', %bl
    jne .Lesc_end
    movl $2, esc_state(%rip)
    movq $0, esc_n(%rip)
    movq $0, esc_args(%rip)
    movq $0, esc_args+8(%rip)
    jmp .Lret
.Lesc2:
    mov esc_n(%rip), %ecx
    lea esc_args(%rip), %rdx
    cmp $'?', %bl
    je .Lret
    cmp $';', %bl
    jne 1f
    cmp $3, %ecx
    jae .Lret
    incl esc_n(%rip)
    jmp .Lret
1:  lea -48(%rbx), %eax
    cmp $9, %eax
    ja 2f
    mov (%rdx,%rcx,4), %esi
    imul $10, %esi, %esi
    add %eax, %esi
    cmp $255, %esi
    ja .Lret
    mov %esi, (%rdx,%rcx,4)
    jmp .Lret
2:  cmp $'m', %bl
    je .Lsgr
    cmp $'H', %bl
    je .Lcup
    cmp $'J', %bl
    je .Led
    cmp $'K', %bl
    je .Lel
    cmp $'C', %bl
    je .Lcuf
    cmp $'D', %bl
    je .Lcub
.Lesc_end:
    movl $0, esc_state(%rip)
    jmp .Lret
.Lcuf:                                  # right or left, within the row
    mov (%rdx), %edi
    cmp $1, %edi
    adc $0, %edi
    jmp 1f
.Lcub:
    mov (%rdx), %edi
    cmp $1, %edi
    adc $0, %edi
    neg %edi
1:  mov cur_pos(%rip), %ecx
    call column
    add %edi, %edx
    jns 2f
    xor %edx, %edx
2:  call to_column
    mov %rcx, cur_pos(%rip)
    movb $0, cur_full(%rip)
    jmp .Lesc_end
.Lcup:                                  # rows 1..24 map to screen rows 1..24
    mov (%rdx), %eax
    mov 4(%rdx), %ecx
    test %eax, %eax
    jnz 1f
    inc %eax
1:  cmp $ROWS-1, %eax
    jbe 2f
    mov $ROWS-1, %eax
2:  test %ecx, %ecx
    jz 3f
    dec %ecx
3:  cmp $COLS-1, %ecx
    jbe 4f
    mov $COLS-1, %ecx
4:  imul $COLS, %eax, %eax
    add %ecx, %eax
    mov %rax, cur_pos(%rip)
    movb $0, cur_full(%rip)
    jmp .Lesc_end
.Led:                                   # erase whole screen (2) or to end
    mov $COLS, %ecx
    cmpl $2, (%rdx)
    je 1f
    mov cur_pos(%rip), %ecx
1:  mov $COLS*ROWS, %edx
    jmp .Lerase
.Lel:
    mov cur_pos(%rip), %eax
    mov %eax, %ecx
    xor %edx, %edx
    mov $COLS, %esi
    div %esi
    sub %ecx, %edx
    neg %edx
    add $COLS, %edx
.Lerase:                                # cells ecx .. edx-1
    movb $0, cur_full(%rip)
    movabs $PHYSMAP+0xb8000, %rdi
    lea (%rdi,%rcx,2), %rdi
    sub %ecx, %edx
    mov %edx, %ecx
    mov cons_attr(%rip), %ah
    mov $32, %al
    rep stosw
    jmp .Lesc_end
.Lsgr:
    xor %esi, %esi
1:  cmp %ecx, %esi
    ja .Lesc_end
    mov (%rdx,%rsi,4), %eax
    inc %esi
    test %eax, %eax
    jnz 2f
    movb $0x07, cons_attr(%rip)
    jmp 1b
2:  cmp $1, %eax
    jne 3f
    orb $0x08, cons_attr(%rip)
    jmp 1b
3:  cmp $7, %eax
    jne 4f
    rolb $4, cons_attr(%rip)
    jmp 1b
4:  lea ansi_map(%rip), %r8
    lea -30(%rax), %edi
    cmp $7, %edi
    ja 5f
    mov (%r8,%rdi), %al
    andb $0xf8, cons_attr(%rip)
    or %al, cons_attr(%rip)
    jmp 1b
5:  lea -90(%rax), %edi
    cmp $7, %edi
    ja 6f
    mov (%r8,%rdi), %al
    or $8, %al
    andb $0xf0, cons_attr(%rip)
    or %al, cons_attr(%rip)
    jmp 1b
6:  lea -40(%rax), %edi
    cmp $7, %edi
    ja 1b
    mov (%r8,%rdi), %al
    shl $4, %al
    andb $0x0f, cons_attr(%rip)
    or %al, cons_attr(%rip)
    jmp 1b

# --- formatted output --------------------------------------------------------

# Build the argument array expected by vfmt; result text in fmt_buf, len rax.
.macro FORMAT_ARGS buf, size, prefix=0
    push %r9
    push %r8
    push %rcx
    push %rdx
    push %rsi
    mov %rdi, %rdx
    mov %rsp, %rcx
    lea \buf+\prefix(%rip), %rdi
    mov $\size-\prefix, %esi
    call vfmt
    add $40, %rsp
.endm

# cprintf(rdi fmt, rsi rdx rcx r8 r9): straight to the console
FN cprintf
    FORMAT_ARGS fmt_buf, 512
    lea fmt_buf(%rip), %rdi
    mov %rax, %rsi
    jmp cons_write

# kprintf: dmesg, plus the console while booting or panicking
FN kprintf
    FORMAT_ARGS fmt_buf, 512
    push %rax
    cmpb $0, cons_boot(%rip)
    je 1f
    lea fmt_buf(%rip), %rdi
    mov %rax, %rsi
    call cons_write
1:  pop %rdx
    lea klog_buf(%rip), %rdi
    lea klog_head(%rip), %r8
    mov $KLOG_SIZE-1, %r9d
    jmp log_append

# audit: security event log, "[seconds] text"
FN audit
    FORMAT_ARGS fmt_buf, 512, 16
    push %rax
    lea fmt_buf(%rip), %rdi             # fixed 16-byte prefix
    mov $16, %esi
    push %rdi
    mov ticks(%rip), %rax
    xor %edx, %edx
    mov $HZ, %ecx
    div %rcx
    push %rax
    mov %rsp, %rcx
    STR %rdx, "[%11u] "
    movzbl fmt_buf+16(%rip), %eax
    push %rax
    mov $17, %esi
    # vfmt writes at most size-1 characters: "[" + 11 + "] " = 14
    call vfmt
    pop %rcx
    mov %cl, fmt_buf+16(%rip)
    movw $0x2020, fmt_buf+14(%rip)
    pop %rax
    pop %rdi
    pop %rdx
    add $16, %rdx
    lea audit_buf(%rip), %rdi
    lea audit_head(%rip), %r8
    mov $AUDIT_SIZE-1, %r9d
# log_append(rdi ring, rdx len, r8 head pointer, r9 mask), text in fmt_buf
log_append:
    lea fmt_buf(%rip), %rsi
    mov (%r8), %rcx
1:  test %rdx, %rdx
    jz 2f
    mov (%rsi), %al
    mov %rcx, %r10
    and %r9, %r10
    mov %al, (%rdi,%r10)
    inc %rcx
    inc %rsi
    dec %rdx
    jmp 1b
2:  mov %rcx, (%r8)
    ret

# sys_klog(edi kind, rsi user buf, rdx len, rcx offset) -> bytes copied
# kind 0 reads the kernel log, 1 the audit log; offset counts from the oldest
# byte still in the ring.  kind 2 appends a string to the audit log (root).
FN sys_klog
    cmp $2, %edi
    je klog_append
    ENTER
    test %rdx, %rdx
    js 8f
    lea klog_buf(%rip), %rbx
    mov klog_head(%rip), %rax
    mov $KLOG_SIZE, %r12d
    test %edi, %edi
    jz 1f
    CUR %r8
    testl $CAP_ADMIN, T_CAPS(%r8)
    jz 9f
    lea audit_buf(%rip), %rbx
    mov audit_head(%rip), %rax
    mov $AUDIT_SIZE, %r12d
1:  mov %rax, %r8                       # start = max(0, head - size) + offset
    sub %r12, %r8
    jns 2f
    xor %r8d, %r8d
2:  cmp %r12, %rcx
    ja 8f
    add %rcx, %r8
    sub %r8, %rax                       # available
    jle 7f
    cmp %rdx, %rax
    jbe 3f
    mov %rdx, %rax
3:  mov %r12, %rcx                      # contiguous run up to ring end
    dec %rcx
    and %rcx, %r8
    mov %r12, %rcx
    sub %r8, %rcx
    cmp %rcx, %rax
    jbe 4f
    mov %rcx, %rax
4:  mov %rax, %r13
    mov %rsi, %rdi
    lea (%rbx,%r8), %rsi
    mov %rax, %rdx
    call copy_to_user
    test %rax, %rax
    jnz 10f
    mov %r13, %rax
    jmp 10f
7:  xor %eax, %eax
    jmp 10f
8:  mov $-EINVAL, %rax
    jmp 10f
9:  mov $-EPERM, %rax
10: LEAVE
    ret

klog_append:
    CUR %rax
    cmpl $0, T_EUID(%rax)
    jne 3f
    sub $200, %rsp
    mov %rsp, %rdi
    mov $192, %edx
    call str_from_user
    test %rax, %rax
    js 2f
    mov %rsp, %rsi                      # keep the log free of control bytes
1:  mov (%rsi), %al
    test %al, %al
    jz 11f
    inc %rsi
    sub $32, %al
    cmp $94, %al
    jbe 1b
    movb $'?', -1(%rsi)
    jmp 1b
11: mov %rsp, %rsi
    AUDIT "%s\n"
    xor %eax, %eax
2:  add $200, %rsp
    ret
3:  mov $-EPERM, %rax
    ret

# --- input -------------------------------------------------------------------

# When the queue has no room for another line, what comes next is left in the
# serial port, and the sender waits: pasted text must not get lost because a
# program waits for the disk.  When nobody has read for five seconds it is
# dropped after all, or ^C could not get through.
FN serial_irq
    mov tty_w(%rip), %rax
    sub tty_r(%rip), %rax
    cmp $TTYQ-LINE_MAX-2, %rax
    ja 3f
    movb $0, tty_held(%rip)
0:  mov $COM1+5, %edx
    in %dx, %al
    test $1, %al
    jz 9f
    cmp $0xff, %al
    je 9f
    mov $COM1, %edx
    in %dx, %al
    movzbl %al, %edi
    cmp $13, %edi
    jne 1f
    mov $10, %edi
1:  cmp $127, %edi
    jne 2f
    mov $8, %edi
2:  call tty_input
    jmp serial_irq
3:  movb $1, tty_held(%rip)
    mov ticks(%rip), %rax
    sub tty_seen(%rip), %rax
    cmp $5*HZ, %rax
    ja 0b
9:  ret

FN kbd_irq
    in $0x60, %al
    movzbl %al, %eax
    cmp $0xe0, %al
    jne 1f
    movb $1, kbd_e0(%rip)
    ret
1:  movzbl kbd_e0(%rip), %r8d
    movb $0, kbd_e0(%rip)
    mov %eax, %ecx
    and $0x7f, %ecx
    mov %eax, %edx
    shr $7, %edx
    xor $1, %edx                        # 1 = pressed
    cmp $0x2a, %ecx
    je 2f
    cmp $0x36, %ecx
    je 2f
    cmp $0x1d, %ecx
    je 3f
    test %edx, %edx
    jz 9f
    cmp $0x3a, %ecx
    je 4f
    test %r8d, %r8d
    jnz 7f
    cmp $KEYMAX, %ecx
    jae 9f
    lea keymap(%rip), %rsi
    lea keymap_shift(%rip), %rdi
    cmpb $0, kbd_shift(%rip)
    cmovne %rdi, %rsi
    movzbl (%rsi,%rcx), %edi
    test %edi, %edi
    jz 9f
    mov %edi, %eax
    or $0x20, %eax
    lea -'a'(%rax), %ecx
    cmp $25, %ecx
    ja 6f
    cmpb $0, kbd_caps(%rip)
    je 5f
    xor $0x20, %edi
5:  cmpb $0, kbd_ctrl(%rip)
    je 6f
    lea 1(%rcx), %edi
6:  jmp tty_input
2:  test %r8d, %r8d                     # fake shifts around E0 keys
    jnz 9f
    mov %dl, kbd_shift(%rip)
    ret
3:  mov %dl, kbd_ctrl(%rip)
    ret
4:  xorb $1, kbd_caps(%rip)
    ret
7:  lea ext_keys(%rip), %rsi            # extended keys send ESC [ sequences
8:  mov (%rsi), %eax
    test %al, %al
    jz 9f
    add $4, %rsi
    cmp %al, %cl
    jne 8b
    shr $8, %eax
    movzbl %al, %edi
    test $0xff00, %eax
    jz 6b                               # plain character
    push %rax
    mov $27, %edi
    call tty_push
    mov $'[', %edi
    call tty_push
    mov (%rsp), %rdi
    call tty_push
    pop %rdi
    shr $8, %edi
    cmp $1, %edi
    je tty_wake
    call tty_push
    jmp tty_wake
9:  ret
.section .rodata
ext_keys:                               # scan code, characters after ESC [
    .byte 0x48, 'A', 1, 0,   0x50, 'B', 1, 0,   0x4d, 'C', 1, 0
    .byte 0x4b, 'D', 1, 0,   0x47, 'H', 1, 0,   0x4f, 'F', 1, 0
    .byte 0x52, '2', '~', 0, 0x53, '3', '~', 0
    .byte 0x49, '5', '~', 0, 0x51, '6', '~', 0
    .byte 0x1c, 10, 0, 0,    0x35, '/', 0, 0    # keypad: no sequence
    .long 0
.section .text.kbd_irq

tty_push:                               # dil -> queue, dropped when full
    mov tty_w(%rip), %rcx
    mov %rcx, %rax
    sub tty_r(%rip), %rax
    cmp $TTYQ, %rax
    jae 1f
    mov %ecx, %eax
    and $TTYQ-1, %eax
    lea tty_q(%rip), %rdx
    mov %dil, (%rdx,%rax)
    inc %rcx
    mov %rcx, tty_w(%rip)
1:  ret
tty_wake:
    lea tty_q(%rip), %rdi
    jmp wakeup

# tty_input(dil): one character from the keyboard or the serial port
FN tty_input
    cmpb $0, tty_raw(%rip)
    je 1f
    call tty_push
    jmp tty_wake
1:  push %rbx
    movzbl %dil, %ebx
    mov tty_len(%rip), %rcx
    lea tty_line(%rip), %rdx
    cmp $3, %bl
    je 5f
    cmp $4, %bl
    je 6f
    cmp $8, %bl
    je 7f
    cmp $10, %bl
    je 2f
    cmp $9, %bl
    je 2f
    cmp $32, %bl
    jb 9f
2:  cmp $LINE_MAX, %rcx
    jae 9f
    mov %bl, (%rdx,%rcx)
    incq tty_len(%rip)
    mov %ebx, %edi
    call cons_putc
    call vga_cursor
    cmp $10, %bl
    jne 9f
3:  call tty_commit
9:  pop %rbx
    ret
5:  movq $0, tty_len(%rip)              # ^C, also for what was typed before it
    mov tty_w(%rip), %rax
    mov %rax, tty_r(%rip)
    mov $'^', %edi
    call cons_putc
    mov $'C', %edi
    call cons_putc
    mov $10, %edi
    call cons_putc
    movl $1, tty_intr(%rip)
    call kill_foreground
    jmp 9b
6:  test %rcx, %rcx                     # ^D
    jnz 3b
    movb $1, tty_eof(%rip)
    call tty_wake
    jmp 9b
7:  test %rcx, %rcx
    jz 9b
    decq tty_len(%rip)
    mov $8, %edi
    call cons_putc
    mov $32, %edi
    call cons_putc
    mov $8, %edi
    call cons_putc
    call vga_cursor
    jmp 9b

tty_commit:                             # the line as it is goes to the reader
    push %r12
    push %r13
    lea tty_line(%rip), %r12
    mov tty_len(%rip), %r13
    movq $0, tty_len(%rip)
1:  test %r13, %r13
    jz 2f
    movzbl (%r12), %edi
    call tty_push
    inc %r12
    dec %r13
    jmp 1b
2:  pop %r13
    pop %r12
    jmp tty_wake

# tty_read(rdi user buf, rsi len) -> bytes; blocks until something arrives.
# Only for the foreground: nobody else may listen when a password is typed.
FN tty_read
    push %rbx
    push %r12
    push %r13
    mov %rdi, %rbx
    mov %rsi, %r12
    xor %r13d, %r13d
    test %r12, %r12
    jz 4f
0:  CUR %rdi
    call foreground
    test %eax, %eax
    mov $-EPERM, %rax
    jz 6f
1:  mov tty_r(%rip), %rcx
    cmp tty_w(%rip), %rcx
    jne 2f
    test %r13, %r13
    jnz 4f
    cmpb $0, tty_eof(%rip)
    jne 5f
    lea tty_q(%rip), %rdi
    xor %esi, %esi
    call sleep_on
    test %rax, %rax
    jz 0b
    jmp 6f
2:  mov %ecx, %eax
    and $TTYQ-1, %eax
    lea tty_q(%rip), %rsi
    add %rax, %rsi
    lea (%rbx,%r13), %rdi
    mov $1, %edx
    push %rsi
    call copy_to_user
    pop %rsi
    test %rax, %rax
    jnz 6f
    incq tty_r(%rip)
    inc %r13
    cmp %r12, %r13
    jae 4f
    cmpb $10, (%rsi)
    jne 1b
4:  mov ticks(%rip), %rax
    mov %rax, tty_seen(%rip)
    cmpb $0, tty_held(%rip)
    je 41f
    call serial_irq
41: mov %r13, %rax
    jmp 6f
5:  movb $0, tty_eof(%rip)
    xor %eax, %eax
6:  pop %r13
    pop %r12
    pop %rbx
    ret

# sys_ttymode(edi, esi).  All but 2 are for the foreground only.
#   0  lines: echo and editing by the kernel
#   1  single keys; what has been typed of a line is there to be read
#   2  is descriptor esi a terminal?
#   3  was ^C pressed since the last time?
#   4  single keys, and forget what was typed before
#   5  a new login (root): like 0, but nothing typed so far is kept and
#      programs of earlier logins lose the terminal
FN sys_ttymode
    push %rbx
    mov %edi, %ebx
    cmp $2, %edi
    je 2f
    mov $-EINVAL, %rax
    cmp $5, %edi
    ja 9f
    CUR %rdi
    je 5f
    call foreground
    test %eax, %eax
    jnz 1f
    cmp $3, %ebx                        # ^C is none of its business
    je 9f
8:  mov $-EPERM, %rax
    jmp 9f
1:  cmp $3, %ebx
    je 3f
    movb $0, tty_eof(%rip)
    test %ebx, %ebx
    setne tty_raw(%rip)
    jz 7f
    cmp $4, %ebx
    je 4f
    call tty_commit
    jmp 7f
2:  mov %esi, %edi
    call fd_get
    test %rax, %rax
    jz 9f
    cmpl $FT_TTY, F_TYPE(%rax)
    sete %al
    movzbl %al, %eax
    jmp 9f
3:  mov tty_intr(%rip), %eax
    movl $0, tty_intr(%rip)
    jmp 9f
5:  cmpl $0, T_EUID(%rdi)
    jne 8b
    testl $CAP_ADMIN, T_CAPS(%rdi)
    jz 8b
    incl tty_session(%rip)
    mov tty_session(%rip), %eax
    mov %eax, T_SESSION(%rdi)
    movb $0, tty_eof(%rip)
    movb $0, tty_raw(%rip)
    movl $0, tty_intr(%rip)
    movl $0, esc_state(%rip)            # half a sequence or a colour
    movb $0x07, cons_attr(%rip)
4:  movq $0, tty_len(%rip)
    mov tty_w(%rip), %rax
    mov %rax, tty_r(%rip)
7:  xor %eax, %eax
9:  pop %rbx
    ret

# --- status bar --------------------------------------------------------------

FN status_bar
    push %rbx
    mov net_ip(%rip), %eax
    push %rax
    call count_tasks
    push %rax
    mov mem_total(%rip), %rcx
    mov %rcx, %rax
    sub mem_free(%rip), %rax
    shr $8, %rcx
    shr $8, %rax
    push %rcx
    push %rax
    call time_now
    xor %edx, %edx
    mov $86400, %ecx
    div %rcx
    mov %edx, %eax
    xor %edx, %edx
    mov $60, %ecx
    div %ecx
    push %rdx                           # s
    xor %edx, %edx
    div %ecx
    push %rdx                           # m
    push %rax                           # h
    mov %rsp, %rcx
    lea bar_buf(%rip), %rdi
    mov $81, %esi
    STR %rdx, " MONOLITH | %02u:%02u:%02u UTC | mem %u/%u MiB | tasks %u | net %i"
    call vfmt
    add $56, %rsp
    movabs $PHYSMAP+0xb8000, %rdi
    lea bar_buf(%rip), %rsi
    xor %ecx, %ecx
1:  mov $0x3f20, %edx                   # white on cyan
    cmp %rax, %rcx
    jae 2f
    mov (%rsi,%rcx), %dl
2:  mov %dx, (%rdi,%rcx,2)
    inc %ecx
    cmp $COLS, %ecx
    jb 1b
    pop %rbx
    ret
