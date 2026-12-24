# dbg PROGRAM [ARGS...] - run a program step by step
#
# The program is our child, started with SP_DEBUG.  Breakpoints are int3
# instructions that are in its memory only while it runs, so what is shown is
# always the real code.  Addresses in the program are given from its start, as
# asm -l and dis show them, because it is loaded somewhere else each time.
.include "user.inc"

.set NBREAK, 16
.set LINE, 256
.set IMAGE_MAX, 0x4000000               # no real address is as low as this

# why it stopped: exceptions, DB_BREAK and
.set STEP, 1
.set INT3, 3
.set PAGE_FAULT, 14
.set BREAKPOINT, 33
.set ENDED, -1

BSS d_path, 512
BSS d_argv, 8
BSS d_pid, 8                            # 0 when it has ended
BSS d_base, 8                           # where it is loaded
BSS d_span, 8                           # size of its image
BSS d_entry, 8
BSS d_regs, DR_SIZEOF
BSS d_old, DR_SIZEOF                    # as they were shown last
BSS d_tty, 8
BSS d_line, LINE
BSS d_last, LINE                        # an empty line repeats it
BSS d_again, 8                          # and this was one
BSS d_next, 8                           # where u and x go on
BSS d_bytes, 16
BSS d_text, 128
BSS d_name, 64
BSS d_breaks, (NBREAK+1)*16             # address or 0, byte that belongs there;
BSS d_hit, 8                            # the last one is for the command n

FN main
    ENTER
    lea 8(%rsi), %rbx
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz .Lusage
    mov %rbx, d_argv(%rip)
    lea d_path(%rip), %rsi
    call find_prog
    mov %rax, %rdi
    call slurp
    test %rax, %rax
    js .Lfailed
    call examine
    jc .Lnot_elf
    xor %edi, %edi
    call isatty
    mov %eax, d_tty(%rip)
    test %eax, %eax
    jnz 1f
    xor %edi, %edi
    call rd_open
1:  mov $1, %edi                        # ^C is for the program
    SYS SHIELD
    call launch
    test %rax, %rax
    js .Lfailed
    mov (%rbx), %rsi
    mov d_base(%rip), %rdx
    PRINTF "%s is loaded at 0x%x; h lists the commands\n"
    call show_here
.Lprompt:
    cmpl $0, d_tty(%rip)
    je 2f
    STR %rdi, "dbg> "
    mov $5, %esi
    lea d_line(%rip), %rdx
    mov $LINE, %ecx
    call readline
    cmp $-2, %rax                       # ^C
    je .Lprompt
    jmp 3f
2:  lea d_line(%rip), %rdi
    mov $LINE, %esi
    call getline
3:  test %rax, %rax
    sete d_again(%rip)
    js do_quit
    lea d_line(%rip), %rdi
    lea d_last(%rip), %rsi
    jz 4f                               # an empty line: the last one again
    xchg %rdi, %rsi
4:  mov $LINE, %edx
    call strlcpy
    lea d_line(%rip), %rdi
    cmpl $0, d_tty(%rip)
    je 5f
    call rl_history_add
5:  lea d_line(%rip), %r12
    call blanks
    mov %r12, %rbx                      # the command
6:  mov (%r12), %al
    test %al, %al
    jz 7f
    inc %r12
    cmp $' ', %al
    jne 6b
    movb $0, -1(%r12)
    call blanks                         # r12: its arguments
7:  cmpb $0, (%rbx)
    je .Lprompt
    lea commands(%rip), %rbp
8:  cmpb $0, (%rbp)
    je .Lunknown
    mov %rbx, %rdi
    mov %rbp, %rsi
    call streq
    je 9f
    mov %rbx, %rdi
    lea 6(%rbp), %rsi
    call streq
    je 9f
    add $24, %rbp
    jmp 8b
9:  cmpb $0, 5(%rbp)                    # needs a program that is alive
    je 10f
    cmpl $0, d_pid(%rip)
    jne 10f
    PRINT "the program has ended; start begins again\n"
    jmp .Lprompt
10: movslq 20(%rbp), %rax
    lea commands(%rip), %rdx
    add %rdx, %rax
    call *%rax
    jmp .Lprompt
.Lunknown:
    mov %rbx, %rsi
    PRINTF "%s? h lists the commands\n"
    jmp .Lprompt
.Lnot_elf:
    mov (%rbx), %rsi
    DIE "dbg: %s is not a program\n"
.Lfailed:
    mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    LEAVE
    ret
.Lusage:
    DIE "usage: dbg PROGRAM [ARGS...]\n"

    .section .rodata
    .macro CMD short, alive, long, fn
98: .ascii "\short"
    .org 98b+5, 0
    .byte \alive
    .ascii "\long"
    .org 98b+20, 0
    .long \fn - commands
    .endm
    .balign 4
commands:
    CMD s, 1, step, do_step
    CMD n, 1, next, do_next
    CMD f, 1, finish, do_finish
    CMD c, 1, continue, do_continue
    CMD w, 1, watch, do_watch
    CMD b, 0, break, do_break
    CMD d, 0, delete, do_delete
    CMD r, 1, registers, do_registers
    CMD set, 1, set, do_set
    CMD x, 1, memory, do_memory
    CMD u, 1, code, do_code
    CMD k, 1, stack, do_stack
    CMD p, 1, print, do_print
    CMD run, 0, start, do_start
    CMD q, 0, quit, do_quit
    CMD h, 0, help, do_help
    .byte 0

    .section .text.main
do_help:
    PRINT "s [N]         one instruction, or N\nn [N]         the same, but called functions run to their end\nf             run until this function returns\nc             run on, until a breakpoint, an error or ^C\nw ADDRESS     run until the 8 bytes there change\nb [ADDRESS]   set a breakpoint, or list them\nd [N]         delete breakpoint N, or all\nr             registers\nset REGISTER VALUE, set ADDRESS VALUE (8 bytes)\nx [ADDRESS [LENGTH]]   show memory\nu [ADDRESS [N]]        show instructions\nk             the top of the stack\np VALUE       work out a value\nstart         begin again\nq             end the program and leave\n"
    PRINT "Values are numbers, registers, labels, *ADDRESS for the 8 bytes there, and\nsums of these.  An empty line repeats the last command.\n"
    ret

# --- the program -------------------------------------------------------------

# examine(rax file, rdx size): entry point, size in memory, labels; CF when it
# is no program
examine:
    push %rbx
    push %r12
    mov %rax, %r12
    cmp $64, %rdx
    jb 8f
    cmpl $0x464c457f, (%rax)
    jne 8f
    movzwl 56(%rax), %ecx               # program headers
    imul $56, %rcx, %rsi
    mov 32(%rax), %rbx
    add %rbx, %rsi
    jc 9f
    cmp %rsi, %rdx
    jb 9f
    add %rax, %rbx
    mov 24(%rax), %rsi
    mov %rsi, d_entry(%rip)
1:  test %ecx, %ecx
    jz 3f
    cmpl $1, (%rbx)
    jne 2f
    mov 16(%rbx), %rsi
    add 40(%rbx), %rsi
    cmp d_span(%rip), %rsi
    jbe 2f
    mov %rsi, d_span(%rip)
2:  add $56, %rbx
    dec %ecx
    jmp 1b
3:  mov %r12, %rdi
    mov %rdx, %rsi
    call sym_load
    clc
    jmp 9f
8:  stc
9:  pop %r12
    pop %rbx
    ret

# launch() -> rax 0 / -errno: it waits before its first instruction.  The
# breakpoints move along with it.
launch:
    lea d_path(%rip), %rdi
    mov d_argv(%rip), %rsi
    mov $SP_DEBUG, %edx
    call run
    test %rax, %rax
    js 9f
    mov %eax, d_pid(%rip)
    call get_regs
    test %rax, %rax                     # a sandbox may forbid this
    js 8f
    mov d_regs+DR_RIP(%rip), %rax
    sub d_entry(%rip), %rax
    mov %rax, %rsi
    mov d_base(%rip), %rdi
    mov %rax, d_base(%rip)
    sub %rdi, %rsi
    lea d_breaks(%rip), %rdx
    mov $NBREAK, %ecx
1:  mov (%rdx), %rax
    test %rax, %rax
    jz 2f
    sub %rdi, %rax
    cmp d_span(%rip), %rax
    jae 2f
    add %rsi, (%rdx)
2:  add $16, %rdx
    dec %ecx
    jnz 1b
    call keep_regs
    xor %eax, %eax
    ret
8:  push %rax
    call end_program
    pop %rax
9:  ret

# control(edi operation DB_*, rdx address, r10 buffer, r8 length) -> rax
control:
    mov d_pid(%rip), %esi
    SYS DEBUG
    ret

get_regs:
    lea d_regs(%rip), %r10
    mov $DB_GETREGS, %edi
    jmp control
set_regs:
    lea d_regs(%rip), %r10
    mov $DB_SETREGS, %edi
    jmp control
keep_regs:
    lea d_regs(%rip), %rsi
    lea d_old(%rip), %rdi
    mov $DR_SIZEOF/8, %ecx
    rep movsq
    ret

# peek(rdi address) -> rax the 8 bytes there; CF when there is no memory
peek:
    mov %rdi, %rdx
    lea d_bytes(%rip), %r10
    movq $0, (%r10)
    mov $8, %r8d
    mov $DB_READ, %edi
    call control
    test %rax, %rax
    mov d_bytes(%rip), %rax
    js 1f
    clc
    ret
1:  stc
    ret

# go(edi DB_STEP or DB_RUN) -> eax why it stopped, or ENDED
go_step:
    mov $DB_STEP, %edi
go:
    push %rbx
    call control
    mov $DB_WAIT, %edi
    call control
    test %rax, %rax
    js 1f
    mov %eax, %ebx
    call get_regs
    mov %ebx, %eax
    pop %rbx
    ret
1:  mov d_pid(%rip), %edi
    movl $0, d_pid(%rip)
    call wait_for
    cmp $137, %eax
    je 2f
    mov %eax, %esi
    PRINTF "the program has ended with status %u\n"
    jmp 3f
2:  PRINT "the program was killed\n"
3:  mov $ENDED, %eax
    pop %rbx
    ret

# resume() -> eax why it stopped: run with all breakpoints in place
resume:
    push %rbx
    call go_step                        # one may be right here
    cmp $STEP, %eax
    jne 9f
    lea d_breaks(%rip), %rbx
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
    call peek
    jc 2f
    mov %al, 8(%rbx)
    mov (%rbx), %rdx
    STR %r10, "\314"
    call poke
2:  add $16, %rbx
    lea d_breaks+(NBREAK+1)*16(%rip), %rax
    cmp %rax, %rbx
    jb 1b
    mov $DB_RUN, %edi
    call go
    cmp $ENDED, %eax
    je 9f
    push %rax
3:  sub $16, %rbx                       # backwards: two may share an address
    mov (%rbx), %rdx
    test %rdx, %rdx
    jz 4f
    lea 8(%rbx), %r10
    call poke
4:  lea d_breaks(%rip), %rax
    cmp %rax, %rbx
    ja 3b
    pop %rax
    cmp $INT3, %eax
    jne 9f
    mov d_regs+DR_RIP(%rip), %rdi       # one of ours?
    dec %rdi
    call find_break
    mov $INT3, %eax
    jc 9f
    mov %rdi, d_regs+DR_RIP(%rip)
    call set_regs
    mov $BREAKPOINT, %eax
9:  pop %rbx
    ret

poke:                                   # one byte from r10 to address rdx
    mov $1, %r8d
    mov $DB_WRITE, %edi
    jmp control

# find_break(rdi address): CF when there is none, else its number in d_hit
find_break:
    xor %ecx, %ecx
    lea d_breaks(%rip), %rdx
1:  cmp %rdi, (%rdx)
    je 2f
    add $16, %rdx
    inc %ecx
    cmp $NBREAK, %ecx
    jbe 1b
    stc
    ret
2:  mov %ecx, d_hit(%rip)
    clc
    ret

# cancelled(): CF when ^C was pressed since the last call
cancelled:
    mov $3, %edi
    SYS TTYMODE
    neg %rax
    ret

# --- commands: r12 points to the arguments -----------------------------------

do_continue:
    call cancelled
    call resume
    jmp report

do_step:
    call count
    jc 9f
    mov %rax, %rbx
    call cancelled
1:  call go_step
    cmp $STEP, %eax
    jne report
    dec %rbx
    jz report
    test $63, %bl
    jnz 1b
    call cancelled
    jnc 1b
    mov $DB_BREAK, %eax
    jmp report
9:  ret

do_next:
    call count
    jc 9f
    mov %rax, %rbx
    call cancelled
1:  mov d_regs+DR_RIP(%rip), %rdi
    call decode_at
    jc 2f
    cmpb $2, kind(%rip)                 # a call, or an instruction that repeats
    je 3f
    cmpb $0, prep(%rip)
    je 2f
    movzbl opcode(%rip), %ecx
    sub $0xa4, %ecx                     # movs cmps stos lods scas
    cmp $0xaf-0xa4, %ecx
    jbe 3f
2:  call go_step
    jmp 6f
3:  add d_regs+DR_RIP(%rip), %rax
    mov %rax, d_breaks+NBREAK*16(%rip)
    mov d_regs+DR_RSP(%rip), %r13
4:  call resume
    cmp $BREAKPOINT, %eax
    jne 5f
    cmpl $NBREAK, d_hit(%rip)
    jne 5f
    cmp %r13, d_regs+DR_RSP(%rip)       # the same place further in: go on
    jb 4b
    mov $STEP, %eax
5:  movq $0, d_breaks+NBREAK*16(%rip)
6:  cmp $STEP, %eax
    jne report
    dec %rbx
    jnz 1b
    jmp report
9:  ret

do_finish:
    call cancelled
    xor %ebx, %ebx
    mov d_regs+DR_RSP(%rip), %r13
1:  mov d_regs+DR_RIP(%rip), %r14
    call go_step
    cmp $STEP, %eax
    jne report
    cmp %r13, d_regs+DR_RSP(%rip)
    jbe 3f
    mov %r14, %rdi                      # was it a return?
    call peek
    cmp $0xf3, %al
    jne 2f
    shr $8, %eax
2:  and $0xfe, %al
    cmp $0xc2, %al
    mov $STEP, %eax
    je report
3:  call each_step
    jnc 1b
    jmp report

do_watch:
    call last_address
    jc 9f
    mov %rax, %r13
    mov %rax, %rdi
    call peek
    mov %r13, %rdi
    jc no_memory
    mov %rax, %r14
    xor %ebx, %ebx
    call cancelled
1:  mov d_regs+DR_RIP(%rip), %r15
    call go_step
    cmp $STEP, %eax
    jne report
    mov %r13, %rdi
    call peek
    cmp %r14, %rax
    jne 2f
    call each_step
    jnc 1b
    jmp report
2:  mov %rax, %rbx
    mov %r13, %rdi
    call show_place
    mov %r14, %rsi
    mov %rbx, %rdx
    PRINTF " changed from 0x%x to 0x%x by\n"
    mov %r15, %rdi
    call show_insn
    mov $STEP, %eax
    jmp report
9:  ret

# each_step(): between the steps of f and w -> CF and eax when to stop
each_step:
    mov d_regs+DR_RIP(%rip), %rdi
    call find_break
    mov $BREAKPOINT, %eax
    cmc
    jc 1f
    inc %ebx
    test $63, %bl                       # clears CF
    jnz 1f
    call cancelled
    mov $DB_BREAK, %eax
1:  ret

do_break:
    cmpb $0, (%r12)
    je 5f
    call last_address
    jc 9f
    mov %rax, %rbx
    mov %rax, %rdi
    cmpl $0, d_pid(%rip)
    je 1f
    call peek
    mov %rbx, %rdi
    jc no_memory
1:  call find_break
    jnc 4f
    xor %ecx, %ecx
    lea d_breaks(%rip), %rdx
2:  cmpq $0, (%rdx)
    je 3f
    add $16, %rdx
    inc %ecx
    cmp $NBREAK, %ecx
    jb 2b
    PRINT "no more than 16 breakpoints\n"
    ret
3:  mov %rbx, (%rdx)
    mov %ecx, d_hit(%rip)
4:  mov d_hit(%rip), %ebx
    jmp show_break
5:  xor %ebx, %ebx                      # list them
    xor %ebp, %ebp
6:  mov %ebx, %eax
    shl $4, %eax
    lea d_breaks(%rip), %rdx
    cmpq $0, (%rdx,%rax)
    je 7f
    inc %ebp
    call show_break
7:  inc %ebx
    cmp $NBREAK, %ebx
    jb 6b
    test %ebp, %ebp
    jnz 9f
    PRINT "no breakpoints\n"
9:  ret
show_break:                             # number ebx
    lea 1(%rbx), %esi
    PRINTF "breakpoint %u at "
    mov %ebx, %eax
    shl $4, %eax
    lea d_breaks(%rip), %rdx
    mov (%rdx,%rax), %rdi
    call show_place
    mov $10, %edi
    jmp putc

do_delete:
    xor %eax, %eax
    cmpb $0, (%r12)
    je 1f
    call last_expr
    jc 9f
    dec %rax
    cmp $NBREAK, %rax
    jae 8f
    shl $4, %eax
    lea d_breaks(%rip), %rdx
    movq $0, (%rdx,%rax)
    ret
1:  lea d_breaks(%rip), %rdi
    mov $NBREAK*2, %ecx
    rep stosq
    ret
8:  PRINT "there is no such breakpoint\n"
9:  ret

do_registers:
    xor %ebx, %ebx
1:  lea reg_order(%rip), %rdx
    movzbl (%rdx,%rbx), %ebp
    lea reg_names(%rip), %rsi
    imul $6, %ebp, %eax
    add %rax, %rsi
    lea d_regs(%rip), %rdx
    mov (%rdx,%rbp,8), %rdx
    cmp $16, %ebp
    je 3f
    PRINTF "%-5s %016x   "
    inc %ebx
    mov %ebx, %eax
    xor %edx, %edx
    mov $3, %ecx
    div %ecx
    test %edx, %edx
    jnz 1b
    mov $10, %edi
    call putc
    jmp 1b
3:  mov %rdx, %rdi                      # the flags are the last one
    call flags_text
    lea d_text(%rip), %rsi
    PRINTF "flags%s\n"
    ret

do_set:
    call register
    jc 2f
    mov %rax, %rbx
    call last_expr
    jc 9f
    cmp $15, %ebx
    jne 1f
    call to_address
1:
    lea d_regs(%rip), %rdx
    mov (%rdx,%rbx,8), %rbp
    mov %rax, (%rdx,%rbx,8)
    push %rdx
    call set_regs
    pop %rdx
    test %rax, %rax
    jns 1f
    mov %rbp, (%rdx,%rbx,8)
    PRINT "not possible\n"
    ret
1:  call get_regs                       # some flags cannot be changed
    jmp keep_regs
2:  call address
    jc 9f
    mov %rax, %rbx
    call last_expr
    jc 9f
    mov %rax, d_bytes(%rip)
    lea d_bytes(%rip), %r10
    mov %rbx, %rdx
    mov $8, %r8d
    mov $DB_WRITE, %edi
    call control
    mov %rbx, %rdi
    test %rax, %rax
    js no_memory
9:  ret

do_memory:
    mov $64, %ebx
    cmpb $0, (%r12)
    je 1f
    call address
    jc 9f
    mov %rax, d_next(%rip)
    cmpb $0, (%r12)
    je 1f
    call last_expr
    jc 9f
    mov %rax, %rbx
1:  movl $'x', d_last(%rip)             # an empty line shows what follows
    call cancelled
2:  test %rbx, %rbx
    jle 9f
    call cancelled
    jc 9f
    mov d_next(%rip), %rdx
    lea d_bytes(%rip), %r10
    mov $16, %r8d
    cmp %r8, %rbx
    cmovb %rbx, %r8
    mov $DB_READ, %edi
    call control
    mov d_next(%rip), %rdi
    test %rax, %rax
    js no_memory
    mov %rax, %r13                      # bytes in this line
    call show_address
    xor %ebp, %ebp
3:  test $7, %ebp
    jnz 4f
    mov $' ', %edi
    call putc
4:  STR %rdi, "   "
    cmp %r13, %rbp
    jae 5f
    lea d_bytes(%rip), %rdx
    movzbl (%rdx,%rbp), %esi
    STR %rdi, " %02x"
5:  call printf
    inc %ebp
    cmp $16, %ebp
    jb 3b
    PRINT "  "
    xor %ebp, %ebp
6:  lea d_bytes(%rip), %rdx
    movzbl (%rdx,%rbp), %edi
    lea -32(%rdi), %eax
    cmp $94, %eax
    jbe 7f
    mov $'.', %edi
7:  call putc
    inc %ebp
    cmp %r13, %rbp
    jb 6b
    mov $10, %edi
    call putc
    add %r13, d_next(%rip)
    sub %r13, %rbx
    jmp 2b
9:  ret

do_code:
    mov $10, %ebx
    cmpb $0, (%r12)
    jne 1f
    cmpb $0, d_again(%rip)              # nothing given: here, then what follows
    jne 3f
    mov d_regs+DR_RIP(%rip), %rax
    mov %rax, d_next(%rip)
    jmp 3f
1:  call address
    jc 9f
    mov %rax, d_next(%rip)
    cmpb $0, (%r12)
    je 3f
    call last_expr
    jc 9f
    mov %rax, %rbx
3:  movl $'u', d_last(%rip)
4:  test %rbx, %rbx
    jle 9f
    mov d_next(%rip), %rdi
    call show_insn
    jc 9f
    add %rax, d_next(%rip)
    dec %rbx
    jmp 4b
9:  ret

do_stack:
    xor %ebx, %ebx
1:  mov d_regs+DR_RSP(%rip), %rdi
    add %rbx, %rdi
    call peek
    jc 9f
    mov %rax, %rbp
    mov %rax, %rdx
    mov %rbx, %rsi
    PRINTF "rsp+%02x  %016x"
    mov %rbp, %rax
    sub d_base(%rip), %rax
    cmp d_span(%rip), %rax
    jae 2f
    PRINT "  "
    mov %rbp, %rdi
    call show_place
2:  mov $10, %edi
    call putc
    add $8, %ebx
    cmp $12*8, %ebx
    jb 1b
9:  ret

do_print:
    call last_expr
    jc 9f
    mov %rax, %rbx
    mov %rax, %rsi
    mov %rax, %rdx
    PRINTF "0x%x   %d"
    lea -32(%rbx), %rax
    cmp $94, %rax
    ja 1f
    mov %rbx, %rsi
    PRINTF "   '%c'"
1:  mov %rbx, %rax
    sub d_base(%rip), %rax
    cmp d_span(%rip), %rax
    jae 2f
    PRINT "   "
    mov %rbx, %rdi
    call show_place
2:  mov $10, %edi
    jmp putc
9:  ret

do_start:
    call end_program
    call launch
    test %rax, %rax
    js 1f
    jmp show_here
1:  lea d_path(%rip), %rdi
    mov %rax, %rsi
    jmp perr

do_quit:
    call end_program
    xor %edi, %edi
    SYS EXIT

end_program:
    mov d_pid(%rip), %edi
    test %edi, %edi
    jz 1f
    SYS KILL
    mov d_pid(%rip), %edi
    movl $0, d_pid(%rip)
    jmp wait_for
1:  ret

# --- what is shown -----------------------------------------------------------

# report(eax why it stopped): the reason, changed registers, next instruction
report:
    cmp $ENDED, %eax
    je 9f
    mov %eax, %ebx
    cmp $STEP, %eax
    je 5f
    cmp $BREAKPOINT, %eax
    jne 1f
    mov d_hit(%rip), %esi
    inc %esi
    PRINTF "breakpoint %u\n"
    jmp 5f
1:  lea reasons(%rip), %rsi
2:  movzbl (%rsi), %eax                 # number, text
    inc %rsi
    cmp $255, %eax
    je 4f
    cmp %ebx, %eax
    je 4f
3:  inc %rsi
    cmpb $0, -1(%rsi)
    jne 3b
    jmp 2b
4:  mov %ebx, %edx
    STR %rdi, "stopped: %s"
    cmp $255, %eax
    jne 40f
    STR %rdi, "stopped: %s %u"
40: call printf
    cmp $PAGE_FAULT, %ebx
    jne 41f
    PRINT " "
    mov d_regs+DR_ADDR(%rip), %rdi
    call show_place
41: mov $10, %edi
    call putc
5:  xor %ebx, %ebx                      # what has changed?
    xor %ebp, %ebp
6:  lea reg_order(%rip), %rdx
    movzbl (%rdx,%rbx), %r13d
    cmp $15, %r13d                      # rip has, always
    je 8f
    lea d_regs(%rip), %rax
    mov (%rax,%r13,8), %r14
    lea d_old(%rip), %rax
    mov (%rax,%r13,8), %r15
    cmp %r14, %r15
    je 8f
    STR %rdi, "%s"
    lea separators(%rip), %rsi          # three in a line
    mov %ebp, %eax
    inc %ebp
    cmp $3, %eax
    jb 61f
    mov $1, %ebp
    mov $3, %eax
61: lea (%rsi,%rax,4), %rsi
    call printf
    cmp $16, %r13d
    je 7f
    lea reg_names(%rip), %rsi
    imul $6, %r13d, %eax
    add %rax, %rsi
    mov %r15, %rdx
    mov %r14, %rcx
    PRINTF "%s 0x%x -> 0x%x"
    jmp 8f
7:  mov %r14, %rdi
    call flags_text
    lea d_text(%rip), %rsi
    PRINTF "flags%s"
8:  inc %ebx
    cmp $18, %ebx
    jb 6b
    test %ebp, %ebp
    jz 81f
    mov $10, %edi
    call putc
81: call keep_regs
show_here:
    mov d_regs+DR_RIP(%rip), %rdi
    jmp show_insn
9:  ret

# show_address(rdi): from the start of the program when it is inside
show_address:
    mov %rdi, %rsi
    sub d_base(%rip), %rsi
    cmp d_span(%rip), %rsi
    jae 1f
    PRINTF "%8x "
    ret
1:  mov %rdi, %rsi
    PRINTF "%12x "
    ret

# place(rdi address) -> CF when it has no name, else "label+0x12" in d_name
place:
    sub d_base(%rip), %rdi
    cmp d_span(%rip), %rdi
    jae 2f
    call sym_at
    jc 3f
    mov %rax, %rcx
    mov %rdx, %r8
    lea d_name(%rip), %rdi
    mov $64, %esi
    STR %rdx, "%s"
    test %r8, %r8
    jz 1f
    STR %rdx, "%s+0x%x"
1:  call sprintf
    clc
    ret
2:  stc
3:  ret

# show_place(rdi address): its name, or the number
show_place:
    push %rdi
    call place
    pop %rsi
    jc 1f
    lea d_name(%rip), %rdi
    jmp print
1:  mov %rsi, %rax
    sub d_base(%rip), %rax
    cmp d_span(%rip), %rax
    cmovb %rax, %rsi
    PRINTF "0x%x"
    ret

no_memory:                              # address rdi
    call show_place
    PRINT " is not in its memory\n"
    ret

# decode_at(rdi address) -> rax length, text in "ins"; CF: no memory there
decode_at:
    push %rdi
    mov %rdi, %rdx
    lea d_bytes(%rip), %r10
    mov $15, %r8d
    mov $DB_READ, %edi
    call control
    pop %rdi
    test %rax, %rax
    js 2f
    mov %rax, csize(%rip)
    lea d_bytes(%rip), %rax
    mov %rax, code(%rip)
    mov %rdi, %rax                      # addresses as dis shows them
    sub d_base(%rip), %rax
    cmp d_span(%rip), %rax
    cmovb %rax, %rdi
    mov %rdi, cbase(%rip)
    xor %edi, %edi
    call decode
    clc
    ret
2:  stc
    ret

# show_insn(rdi address) -> rax length; CF and a message: no memory there
show_insn:
    push %rbx
    push %r12
    mov %rdi, %rbx
    call decode_at
    mov %rbx, %rdi
    jc 8f
    mov %rax, %r12
    call show_address
    movb $0, d_name(%rip)
    mov %rbx, %rdi
    call place
    lea d_name(%rip), %rsi
    lea ins(%rip), %rdx
    PRINTF " %-16s  %s"
    cmpw $0x050f, d_bytes(%rip)
    jne 1f
    cmp d_regs+DR_RIP(%rip), %rbx       # a system call, and about to be made
    jne 7f
    mov d_regs+DR_RAX(%rip), %rdi
    call syscall_name
    jc 7f
    mov %rax, %rsi
    mov d_regs+9*8(%rip), %rdx
    mov d_regs+10*8(%rip), %rcx
    mov d_regs+11*8(%rip), %r8
    PRINTF "    # %s(0x%x, 0x%x, 0x%x)"
    jmp 7f
1:  mov target(%rip), %rdi
    cmpb $0, kind(%rip)
    jne 2f
    cmpb $0, has_rip(%rip)
    je 7f
    mov ripdisp(%rip), %rdi
    add cbase(%rip), %rdi
    add %r12, %rdi
    push %rdi
    add d_base(%rip), %rdi
    call place
    pop %rsi
    jnc 3f
    PRINTF "    # 0x%x"
    jmp 7f
2:  add d_base(%rip), %rdi
    call place
    jc 7f
3:  lea d_name(%rip), %rsi
    PRINTF "    # %s"
7:  mov $10, %edi
    call putc
    mov %r12, %rax
    clc
    jmp 9f
8:  call no_memory
    stc
9:  pop %r12
    pop %rbx
    ret

# flags_text(rdi flags) -> " ZF PF" in d_text
flags_text:
    lea flag_names(%rip), %rsi
    lea d_text(%rip), %rdx
1:  movzwl (%rsi), %eax                 # bit, letter
    test %eax, %eax
    jz 3f
    test %eax, %edi
    jz 2f
    movb $' ', (%rdx)
    mov 2(%rsi), %al
    mov %al, 1(%rdx)
    movb $'F', 2(%rdx)
    add $3, %rdx
2:  add $4, %rsi
    jmp 1b
3:  movb $0, (%rdx)
    lea d_text(%rip), %rax
    cmp %rax, %rdx
    jne 4f
    movl $0x2d20, (%rdx)                # " -"
4:  ret

    .section .rodata
    .balign 4
flag_names:
    .macro FLAG bit, letter
    .word \bit
    .ascii "\letter"
    .byte 0
    .endm
    FLAG 0x001, C
    FLAG 0x004, P
    FLAG 0x010, A
    FLAG 0x040, Z
    FLAG 0x080, S
    FLAG 0x400, D
    FLAG 0x800, O
    .long 0
separators:                             # before the first, second, ... register
    .ascii "\0\0\0\0", "   \0", "   \0", "\n\0\0\0"
reg_names:                              # in the order of the system call
    .irp n, r15, r14, r13, r12, r11, r10, r9, r8, rbp, rdi, rsi, rdx, rcx, rbx, rax, rip, flags, rsp
98: .ascii "\n"
    .org 98b+6, 0
    .endr
reg_order:
    .byte 14, 13, 12, 11, 10, 9, 8, 17, 7, 6, 5, 4, 3, 2, 1, 0, 15, 16
reasons:
    .byte 0
    .asciz "the division has no result"
    .byte INT3
    .asciz "an int3 instruction"
    .byte 6
    .asciz "not a valid instruction"
    .byte 13
    .asciz "not allowed (general protection fault)"
    .byte PAGE_FAULT
    .asciz "no access to"
    .byte DB_BREAK
    .asciz "^C"
    .byte 255
    .asciz "exception"

# --- values ------------------------------------------------------------------
    .section .text.main

blanks:                                 # move r12 to what comes next
    cmpb $' ', (%r12)
    jne 1f
    inc %r12
    jmp blanks
1:  ret

# count() -> rax: a number of steps, 1 when none is given; CF on a mistake
count:
    mov $1, %eax
    cmpb $0, (%r12)
    je 1f                               # CF is clear
    call last_expr
    jc 1f
    cmp $1, %rax
1:  ret

# address() -> rax: small numbers count from the start of the program; CF on
# a mistake.  The last_ forms want nothing behind it.
last_address:
    call last_expr
    jmp 1f
address:
    call expr
1:  jc 2f
to_address:
    cmp $IMAGE_MAX, %rax
    jae 1f
    add d_base(%rip), %rax
1:  clc
2:  ret

last_expr:
    call expr
    jc 1f
    cmpb $0, (%r12)                     # CF is clear
    je 1f
    mov %r12, %rsi
    PRINTF "%s is not understood\n"
    stc
1:  ret

# expr() -> rax value of the text at r12, which moves on to what follows; CF
# and a message on a mistake
expr:
    push %rbx
    call term
    jc 9f
    mov %rax, %rbx
1:  call blanks
    mov (%r12), %al
    cmp $'+', %al
    je 2f
    cmp $'-', %al
    jne 8f
    inc %r12
    call term
    jc 9f
    sub %rax, %rbx
    jmp 1b
2:  inc %r12
    call term
    jc 9f
    add %rax, %rbx
    jmp 1b
8:  mov %rbx, %rax
    clc
9:  pop %rbx
    ret

term:
    call blanks
    movzbl (%r12), %eax
    cmp $'-', %al
    je .Lnegative
    cmp $'*', %al
    je .Lcontents
    cmp $'(', %al
    je .Lnested
    cmp $39, %al
    je .Lcharacter
    sub $'0', %al
    cmp $10, %al
    jb .Lnumber
    call register
    jc 1f
    lea d_regs(%rip), %rdx
    mov (%rdx,%rax,8), %rax
    ret
1:  call word                           # a label?
    cmpb $0, d_name(%rip)
    je .Lmissing
    lea d_name(%rip), %rdi
    call sym_find
    jc 2f
    add d_base(%rip), %rax
    clc
    ret
2:  lea d_name(%rip), %rsi
    PRINTF "%s is no register or label\n"
    stc
    ret
.Lmissing:
    PRINT "a value is missing\n"
    stc
    ret
.Lnumber:
    mov %r12, %rdi
    call scan_num
    mov %rdi, %r12
    jnc 1f
    PRINT "not a number\n"
    stc
1:  ret
.Lnegative:
    inc %r12
    call term
    jc 1f
    neg %rax
    clc
1:  ret
.Lcontents:
    inc %r12
    call term
    jc 1f
    call to_address
    mov %rax, %rdi
    push %rax
    call peek
    pop %rdi
    jnc 1f
    call no_memory
    stc
1:  ret
.Lnested:
    inc %r12
    call expr
    jc 2f
    cmpb $')', (%r12)
    jne 1f
    inc %r12
    clc
    ret
1:  PRINT "a ) is missing\n"
    stc
2:  ret
.Lcharacter:
    movzbl 1(%r12), %eax
    test %eax, %eax
    jz .Lmissing
    cmpb $39, 2(%r12)
    jne .Lmissing
    add $3, %r12
    clc
    ret

# word(): the name at r12 to d_name, empty when there is none
word:
    lea d_name(%rip), %rdi
    xor %ecx, %ecx
1:  movzbl (%r12), %eax
    mov %eax, %edx
    or $0x20, %edx
    sub $'a', %edx
    cmp $26, %edx
    jb 2f
    lea -48(%rax), %edx
    cmp $10, %edx
    jb 2f
    cmp $'_', %al
    je 2f
    cmp $'.', %al
    je 2f
    cmp $'$', %al
    jne 3f
2:  inc %r12
    cmp $63, %ecx
    jae 1b
    mov %al, (%rdi,%rcx)
    inc %ecx
    jmp 1b
3:  movb $0, (%rdi,%rcx)
    ret

# register() -> rax number of the register that is named at r12, which moves
# behind it; CF, and nothing has moved, when it is none
register:
    push %rbx
    mov %r12, %rbx
    cmpb $'%', (%r12)
    jne 1f
    inc %r12
1:  call word
    xor %ecx, %ecx
2:  push %rcx
    lea d_name(%rip), %rdi
    lea reg_names(%rip), %rsi
    imul $6, %ecx, %eax
    add %rax, %rsi
    call streq
    pop %rcx
    je 3f
    inc %ecx
    cmp $18, %ecx
    jb 2b
    mov %rbx, %r12
    stc
    jmp 4f
3:  mov %ecx, %eax
    clc
4:  pop %rbx
    ret
