# asm - assembler for x86-64 programs in AT&T syntax: the part of GNU as that
# integer code needs.
#   asm [-l] [-s] [-o OUT] FILE.s    -l lists addresses and machine code,
#                                    -s leaves out the names of labels
#   asm -e                      print an example program
#
# The source is read in passes until no label moves any more.  Jumps start
# short and grow when they have to, so the code matches GNU as byte for byte.
# Throughout this file %r15 is the position in the source text.
.include "user.inc"

.set MAXSYM, 8192                       # power of two
.set MAXNUM, 8192
.set MAXBR, 32768
.set MAXINC, 16
.set SECCAP, 262144                     # bytes per section
.set MAXPASS, 100

.set SEC_TEXT, 0
.set SEC_RO, 1
.set SEC_DATA, 2
.set SEC_BSS, 3

.set S_NAME, 0                          # symbol
.set S_LEN, 8
.set S_KIND, 12                         # 0 undefined 1 number 2 address
.set S_FREF, 13                         # used before its definition
.set S_PASS, 14                         # pass of the last definition
.set S_VAL, 16
.set S_SIZEOF, 24
.set BUILTIN, 0xffff

.set O_TYPE, 0                          # operand
.set O_STAR, 1
.set O_SIZE, 2
.set O_REG, 3
.set O_RF, 4                            # RF_* flags of a register
.set O_BASE, 5                          # -1 none, 16 rip
.set O_INDEX, 6
.set O_SCALE, 7
.set O_VAL, 8
.set O_REL, 16                          # addresses in the value
.set O_FWD, 20                          # value not final yet
.set O_SIZEOF, 32
.set OT_REG, 1
.set OT_IMM, 2
.set OT_MEM, 3
.set RF_REX, 1                          # spl bpl sil dil
.set RF_HI, 2                           # ah bh ch dh

BSS syms, 8
BSS nsym, 8
BSS nums, 8                             # {id, value} of 1: 2: ... in order
BSS num_count, 8
BSS num_total, 8
BSS br_long, MAXBR                      # this jump needs the long form
BSS br_addr, MAXBR*4                    # where it was in the previous pass
BSS br_idx, 8
BSS bufs, 32
BSS off, 32
BSS base, 32
BSS filepos, 32
BSS sec, 8
BSS pass, 8
BSS changed, 8
BSS nerr, 8
BSS err_sp, 8
BSS cur_file, 8
BSS cur_line, 8
BSS line_at, 8                          # listing: start of the line
BSS line_sec, 8
BSS line_off, 8
BSS f_list, 8
BSS f_strip, 8
BSS listing, 8
BSS inc_names, MAXINC*8
BSS inc_bufs, MAXINC*8
BSS inc_count, 8
BSS str_buf, 512
BSS outname, 512
BSS ex_fwd, 8                           # expression used an unsettled symbol
BSS ops, 3*O_SIZEOF
BSS nops, 8
BSS osz, 8                              # operand size 1 2 4 8
BSS sfx, 8                              # size given by the mnemonic
BSS e_pfx, 8                            # mandatory prefix
BSS e_rep, 8                            # rep or lock in front of this one
BSS e_isz, 8                            # immediate size and value
BSS e_ival, 8
BSS e_rf, 8
BSS ehdr, 256

.macro ERR s:vararg
    STR %rdi, \s
    jmp error
.endm

FN main
    push %rbx
    push %r12
    push %r15
    lea 8(%rsi), %rbx
    xor %r12d, %r12d                    # output name
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz .Lusage
    STR %rsi, "-e"
    call streq
    jne 2f
    lea example(%rip), %rdi
    call print
    jmp .Ldone
2:  mov (%rbx), %rdi
    STR %rsi, "-l"
    call streq
    jne 3f
    movb $1, f_list(%rip)
    add $8, %rbx
    jmp 1b
3:  mov (%rbx), %rdi
    STR %rsi, "-s"
    call streq
    jne 31f
    movb $1, f_strip(%rip)
    add $8, %rbx
    jmp 1b
31: mov (%rbx), %rdi
    STR %rsi, "-o"
    call streq
    jne 4f
    mov 8(%rbx), %r12
    test %r12, %r12
    jz .Lusage
    add $16, %rbx
    jmp 1b
4:  cmpq $0, 8(%rbx)
    jne .Lusage
    test %r12, %r12
    jnz 5f
    lea outname(%rip), %rdi             # FILE.s -> FILE
    mov %rdi, %r12
    mov (%rbx), %rsi
    mov $500, %edx
    call strlcpy
    cmp $3, %rax
    jb .Lusage
    cmpw $0x732e, -2(%r12,%rax)
    jne .Lusage
    movb $0, -2(%r12,%rax)
5:  mov $MAXSYM*S_SIZEOF, %edi
    call get_mem
    mov %rax, syms(%rip)
    mov $MAXNUM*16, %edi
    call get_mem
    mov %rax, nums(%rip)
    mov $3*SECCAP, %edi
    call get_mem
    mov %rax, bufs(%rip)
    add $SECCAP, %rax
    mov %rax, bufs+8(%rip)
    add $SECCAP, %rax
    mov %rax, bufs+16(%rip)
    movq $64+56, base(%rip)

.Lpass:
    incl pass(%rip)
    lea off(%rip), %rdi
    xor %eax, %eax
    mov $4, %ecx
    rep stosq
    mov %eax, num_count(%rip)
    mov %eax, br_idx(%rip)
    mov %eax, changed(%rip)
    mov %eax, sec(%rip)
    mov (%rbx), %rdi
    call do_file
    cmpl $0, nerr(%rip)
    jne .Lfail
    mov num_count(%rip), %eax
    mov %eax, num_total(%rip)
    call layout
    cmpl $1, pass(%rip)
    je .Lpass
    cmpl $0, changed(%rip)
    je 6f
    cmpl $MAXPASS, pass(%rip)
    jb .Lpass
    DIE "asm: the label addresses do not settle\n"
6:  mov f_list(%rip), %eax              # one more round to print the listing
    test %eax, %eax
    jz 7f
    movl $0, f_list(%rip)
    movb $1, listing(%rip)
    jmp .Lpass
7:  mov %r12, %rdi
    call write_elf
.Ldone:
    xor %eax, %eax
    jmp 9f
.Lfail:
    mov $1, %eax
9:  pop %r15
    pop %r12
    pop %rbx
    ret
.Lusage:
    DIE "usage: asm [-l] [-s] [-o OUT] FILE.s\n       asm -e > hello.s    (an example to start from)\n"

get_mem:
    SYS ALLOC
    test %rax, %rax
    js 1f
    ret
1:  DIE "asm: out of memory\n"

# error(rdi text): report, drop the rest of the line, carry on
error:
    mov err_sp(%rip), %rsp
    mov %rdi, %rcx
    mov cur_file(%rip), %rsi
    mov cur_line(%rip), %edx
    STR %rdi, "%s:%u: %s\n"
    call eprintf
    incl nerr(%rip)
    cmpl $20, nerr(%rip)
    jb .Lline_end
    DIE "asm: too many errors\n"

# --- source files and lines --------------------------------------------------

# do_file(rdi name)
do_file:
    push %rbx
    push %r15
    push cur_file(%rip)
    push cur_line(%rip)
    push err_sp(%rip)
    call load_source
    mov %rax, %r15
    mov %rdx, cur_file(%rip)
    movl $1, cur_line(%rip)
.Lline:
    mov %rsp, err_sp(%rip)
    cmpb $0, (%r15)
    je .Lfile_end
    mov %r15, line_at(%rip)
    mov sec(%rip), %eax
    mov %eax, line_sec(%rip)
    lea off(%rip), %rcx
    mov (%rcx,%rax,8), %rax
    mov %rax, line_off(%rip)
.Lstmt:
    call skip_ws
    call at_end
    jne 1f
    cmp $';', %al
    jne .Lline_end
    inc %r15
    jmp .Lstmt
1:  lea -'0'(%rax), %ecx
    cmp $9, %cl
    ja 2f
    call dec_num                        # numeric label
    cmpb $':', (%r15)
    jne .Lbad_stmt
    inc %r15
    call num_define
    jmp .Lstmt
2:  call ident                          # rdi name, esi length
    test %esi, %esi
    jz .Lbad_stmt
    cmpb $':', (%r15)
    jne 3f
    inc %r15
    call lookup
    mov %rax, %rbx
    mov pass(%rip), %eax
    cmp %ax, S_PASS(%rbx)
    jne 21f
    ERR "this label is defined twice"
21: call here
    mov $2, %ecx
    call define
    jmp .Lstmt
3:  call skip_ws
    cmpb $'=', (%r15)
    jne 4f
    inc %r15
    call assign
    jmp 6f
4:  cmpb $'.', (%rdi)
    jne 5f
    call directive
    jmp 6f
5:  call instruction
6:  call skip_ws
    call at_end
    je .Lstmt
    ERR "unexpected text after the statement"
.Lbad_stmt:
    ERR "expected a label, a directive or an instruction"
.Lline_end:
    cmpb $0, listing(%rip)
    je 1f
    call list_line
1:  mov (%r15), %al
    test %al, %al
    jz .Lline
    inc %r15
    cmp $10, %al
    jne 1b
    incl cur_line(%rip)
    jmp .Lline
.Lfile_end:
    pop err_sp(%rip)
    pop cur_line(%rip)
    pop cur_file(%rip)
    pop %r15
    pop %rbx
    ret

# load_source(rdi name) -> rax text, rdx lasting copy of the name; each file is
# read only once
load_source:
    push %rbx
    push %r12
    push %r13
    mov %rdi, %rbx
    xor %r12d, %r12d
1:  cmp inc_count(%rip), %r12d
    jae 2f
    lea inc_names(%rip), %rax
    mov (%rax,%r12,8), %rdi
    mov %rbx, %rsi
    call streq
    je 3f
    inc %r12d
    jmp 1b
2:  cmp $MAXINC, %r12d
    jae 8f
    mov %rbx, %rdi
    call slurp
    test %rax, %rax
    js 7f
    lea inc_bufs(%rip), %rcx
    mov %rax, (%rcx,%r12,8)
    mov %rbx, %rdi
    call strlen
    lea 1(%rax), %rdi
    mov %rdi, %r13
    call get_mem
    lea inc_names(%rip), %rcx
    mov %rax, (%rcx,%r12,8)
    mov %rax, %rdi
    mov %rbx, %rsi
    mov %r13, %rdx
    call strlcpy
    incl inc_count(%rip)
3:  lea inc_bufs(%rip), %rax
    mov (%rax,%r12,8), %rax
    lea inc_names(%rip), %rdx
    mov (%rdx,%r12,8), %rdx
    pop %r13
    pop %r12
    pop %rbx
    ret
7:  mov %rbx, %rdi
    mov %rax, %rsi
    call perr
    mov $1, %edi
    SYS EXIT
8:  DIE "asm: too many include files\n"

list_line:                              # address, up to 8 bytes, source
    push %rbx
    push %r12
    push %r13
    mov line_sec(%rip), %eax
    lea off(%rip), %rcx
    mov (%rcx,%rax,8), %r12
    mov line_off(%rip), %rbx
    sub %rbx, %r12                      # bytes produced
    jbe 3f
    lea base(%rip), %rcx
    mov (%rcx,%rax,8), %rsi
    add %rbx, %rsi
    PRINTF "%5x  "
    xor %r13d, %r13d
1:  cmp %r12, %r13
    jae 2f
    cmpl $SEC_BSS, line_sec(%rip)
    je 2f
    mov line_sec(%rip), %eax
    lea bufs(%rip), %rcx
    mov (%rcx,%rax,8), %rcx
    add line_off(%rip), %rcx
    movzbl (%rcx,%r13), %esi
    PRINTF "%02x "
    inc %r13d
    cmp $10, %r13d
    jb 1b
2:  mov $10, %r12d
    sub %r13d, %r12d
    jmp 4f
3:  PRINT "       "
    mov $10, %r12d
4:  test %r12d, %r12d
    jz 5f
    PRINT "   "
    dec %r12d
    jmp 4b
5:  mov line_at(%rip), %rsi
    mov %rsi, %rdi
6:  mov (%rdi), %al
    test %al, %al
    jz 7f
    cmp $10, %al
    je 7f
    inc %rdi
    jmp 6b
7:  mov %rdi, %rdx
    sub %rsi, %rdx
    call out
    mov $10, %edi
    call putc
    pop %r13
    pop %r12
    pop %rbx
    ret

# --- scanning ----------------------------------------------------------------

skip_ws:
    mov (%r15), %al
    cmp $' ', %al
    je 1f
    cmp $9, %al
    je 1f
    cmp $13, %al
    je 1f
    ret
1:  inc %r15
    jmp skip_ws

at_end:                                 # ZF at the end of a statement; al
    movzbl (%r15), %eax
    test %al, %al
    jz 1f
    cmp $10, %al
    je 1f
    cmp $';', %al
    je 1f
    cmp $'#', %al
1:  ret

# is_word(al) -> CF set for characters of a name; preserves everything else
is_word:
    push %rax
    cmp $'_', %al
    je 1f
    cmp $'.', %al
    je 1f
    sub $'0', %al
    cmp $10, %al
    jb 2f
    mov (%rsp), %al
    or $0x20, %al
    sub $'a', %al
    cmp $26, %al
    jmp 2f
1:  stc
2:  pop %rax
    ret

ident:                                  # -> rdi start, esi length (0: none)
    mov %r15, %rdi
1:  mov (%r15), %al
    call is_word
    jnc 2f
    inc %r15
    jmp 1b
2:  mov %r15, %rsi
    sub %rdi, %rsi
    ret

dec_num:                                # -> rax
    xor %eax, %eax
1:  movzbl (%r15), %ecx
    sub $'0', %ecx
    cmp $9, %ecx
    ja 2f
    imul $10, %rax, %rax
    add %rcx, %rax
    inc %r15
    jmp 1b
2:  ret

comma:                                  # skip a comma; CF when there is none
    call skip_ws
    cmpb $',', (%r15)
    jne 1f
    inc %r15
    clc
    ret
1:  stc
    ret
need_comma:
    call comma
    jc 1f
    ret
1:  ERR "expected a comma"

# --- symbols -----------------------------------------------------------------

# lookup(rdi name, esi length) -> rax entry, created when it is new
lookup:
    push %rbx
    push %r12
    push %r13
    mov %rdi, %r12
    mov %esi, %r13d
    mov $0x811c9dc5, %ebx
    xor %ecx, %ecx
1:  movzbl (%rdi,%rcx), %edx
    xor %edx, %ebx
    imul $0x01000193, %ebx, %ebx
    inc %ecx
    cmp %r13d, %ecx
    jb 1b
2:  and $MAXSYM-1, %ebx
    imul $S_SIZEOF, %rbx, %rax
    add syms(%rip), %rax
    cmpq $0, S_NAME(%rax)
    je 4f
    cmp %r13d, S_LEN(%rax)
    jne 3f
    mov S_NAME(%rax), %rdi
    mov %r12, %rsi
    mov %r13d, %ecx
    repe cmpsb
    je 9f
3:  inc %ebx
    jmp 2b
4:  incl nsym(%rip)
    cmpl $MAXSYM*3/4, nsym(%rip)
    jb 5f
    DIE "asm: too many symbols\n"
5:  mov %r12, S_NAME(%rax)
    mov %r13d, S_LEN(%rax)
    lea builtins(%rip), %rdx            # SYS_* and the like
6:  movzbl (%rdx), %ecx
    test %ecx, %ecx
    jz 9f
    lea 1(%rdx), %rsi
    lea (%rsi,%rcx), %rdx
    add $4, %rdx
    cmp %r13d, %ecx
    jne 6b
    mov %r12, %rdi
    repe cmpsb
    jne 6b
    movslq (%rsi), %rcx
    mov %rcx, S_VAL(%rax)
    movb $1, S_KIND(%rax)
    movw $BUILTIN, S_PASS(%rax)
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# define(rbx entry, rax value, ecx kind)
define:
    cmp %rax, S_VAL(%rbx)
    jne 1f
    cmp %cl, S_KIND(%rbx)
    je 2f
1:  cmpb $0, S_FREF(%rbx)               # somebody relied on the old value
    je 2f
    movl $1, changed(%rip)
2:  mov %rax, S_VAL(%rbx)
    mov %cl, S_KIND(%rbx)
    mov pass(%rip), %eax
    mov %ax, S_PASS(%rbx)
    ret

assign:                                 # NAME = expression; rdi, esi name
    push %rbx
    call lookup
    mov %rax, %rbx
    call expr
    mov $1, %ecx
    test %edx, %edx
    jz 1f
    mov $2, %ecx
    cmp $1, %edx
    jne bad_address
1:  call define
    pop %rbx
    ret

num_define:                             # numeric label eax
    mov %eax, %edx
    call here
    mov num_count(%rip), %ecx
    cmp $MAXNUM, %ecx
    jae 2f
    mov %ecx, %esi
    shl $4, %rsi
    add nums(%rip), %rsi
    cmp %rax, 8(%rsi)
    je 1f
    movl $1, changed(%rip)
1:  mov %rdx, (%rsi)
    mov %rax, 8(%rsi)
    incl num_count(%rip)
    ret
2:  DIE "asm: too many numeric labels\n"

here:                                   # -> rax current address
    push %rcx
    push %rdx
    mov sec(%rip), %ecx
    lea off(%rip), %rdx
    mov (%rdx,%rcx,8), %rax
    lea base(%rip), %rdx
    add (%rdx,%rcx,8), %rax
    pop %rdx
    pop %rcx
    ret

# --- expressions -------------------------------------------------------------

# expr() -> rax value, edx how many addresses it contains (0 plain number,
# 1 address).  Operator levels are those of GNU as: * / % << >> bind tightest,
# then | & ^, then + -.
expr:
    mov $1, %edi
expr_level:
    push %rbx
    push %rbp
    push %r12
    push %r13
    mov %edi, %ebp
    call unary
    mov %rax, %rbx
    mov %edx, %r12d
1:  call skip_ws
    movzbl (%r15), %eax
    mov $1, %ecx
    cmp $'+', %al
    je 2f
    cmp $'-', %al
    je 2f
    mov $2, %ecx
    cmp $'|', %al
    je 2f
    cmp $'&', %al
    je 2f
    cmp $'^', %al
    je 2f
    mov $3, %ecx
    cmp $'*', %al
    je 2f
    cmp $'/', %al
    je 2f
    cmp $'%', %al
    je 2f
    cmpw $0x3c3c, (%r15)                # <<
    je 2f
    cmpw $0x3e3e, (%r15)                # >>
    jne 9f
2:  cmp %ebp, %ecx
    jb 9f
    inc %r15
    mov %eax, %r13d
    cmp $'<', %al
    je 21f
    cmp $'>', %al
    jne 3f
21: inc %r15
3:  lea 1(%rcx), %edi
    call expr_level
    cmp $'+', %r13d
    jne 4f
    add %rax, %rbx
    add %edx, %r12d
    jmp 1b
4:  cmp $'-', %r13d
    jne 5f
    sub %rax, %rbx
    sub %edx, %r12d
    jmp 1b
5:  or %r12d, %edx
    jnz bad_address
    cmp $'|', %r13d
    jne 6f
    or %rax, %rbx
    jmp 1b
6:  cmp $'&', %r13d
    jne 61f
    and %rax, %rbx
    jmp 1b
61: cmp $'^', %r13d
    jne 62f
    xor %rax, %rbx
    jmp 1b
62: cmp $'*', %r13d
    jne 63f
    imul %rax, %rbx
    jmp 1b
63: mov %rax, %rcx
    cmp $'<', %r13d
    jne 64f
    shl %cl, %rbx
    jmp 1b
64: cmp $'>', %r13d
    jne 65f
    shr %cl, %rbx
    jmp 1b
65: test %rcx, %rcx
    jnz 66f
    cmpl $0, ex_fwd(%rip)               # may still get its value
    jne 1b
    ERR "division by zero"
66: cmp $-1, %rcx
    jne 67f
    neg %rbx                            # avoids the overflow trap
    cmp $'/', %r13d
    je 1b
    xor %ebx, %ebx
    jmp 1b
67: mov %rbx, %rax
    cqto
    idiv %rcx
    mov %rax, %rbx
    cmp $'/', %r13d
    je 1b
    mov %rdx, %rbx
    jmp 1b
9:  mov %rbx, %rax
    mov %r12d, %edx
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret
bad_address:
    ERR "an address cannot be used like this"

unary:
    call skip_ws
    movzbl (%r15), %eax
    cmp $'-', %al
    jne 1f
    inc %r15
    call unary
    neg %rax
    neg %edx
    ret
1:  cmp $'~', %al
    jne 2f
    inc %r15
    call unary
    test %edx, %edx
    jnz bad_address
    not %rax
    ret
2:  cmp $'+', %al
    jne 3f
    inc %r15
    jmp unary
3:  cmp $'(', %al
    jne 4f
    inc %r15
    call expr
    push %rax
    call skip_ws
    cmpb $')', (%r15)
    pop %rax
    jne 31f
    inc %r15
    ret
31: ERR "missing )"
4:  cmp $39, %al                        # character: 'a' or 'a
    jne 5f
    inc %r15
    call char_code
    cmpb $39, (%r15)
    jne 41f
    inc %r15
41: xor %edx, %edx
    ret
5:  lea -'0'(%rax), %ecx
    cmp $9, %ecx
    jbe number
    cmp $'.', %al                       # the current address
    jne 6f
    mov 1(%r15), %al
    call is_word
    jc 6f
    inc %r15
    call here
    mov $1, %edx
    ret
6:  call ident
    test %esi, %esi
    jz 8f
    call lookup
    mov S_VAL(%rax), %rcx
    movzbl S_KIND(%rax), %edx
    movzwl S_PASS(%rax), %esi
    cmp $BUILTIN, %esi
    je 7f
    cmp pass(%rip), %esi
    je 7f
    movb $1, S_FREF(%rax)               # comes later, or not at all
    movl $1, ex_fwd(%rip)
    test %edx, %edx
    jnz 7f
    cmpl $1, pass(%rip)
    jbe 71f
    mov S_NAME(%rax), %rsi
    mov S_LEN(%rax), %ecx
    cmp $60, %ecx
    jbe 61f
    mov $60, %ecx
61: lea str_buf(%rip), %rdi             # message with the name in it
    movl $0x65646e75, (%rdi)            # "undefined: "
    movl $0x656e6966, 4(%rdi)
    movl $0x00203a64, 8(%rdi)
    add $11, %rdi
    rep movsb
    movb $0, (%rdi)
    lea str_buf(%rip), %rdi
    jmp error
7:  dec %edx                            # kind 2 is an address
71: mov %rcx, %rax
    ret
8:  ERR "expected a number or a name"

number:
    push %rbx
    mov %r15, %rbx
    call dec_num
    mov (%r15), %cl
    mov 1(%r15), %dl
    cmp $'b', %cl
    je 1f
    cmp $'f', %cl
    jne 2f
1:  xchg %al, %dl                       # 1b / 1f, unless more follows
    call is_word
    xchg %al, %dl
    jc 2f
    inc %r15
    pop %rbx
    jmp num_ref
2:  cmpb $'0', (%rbx)
    jne 6f
    lea 1(%rbx), %rdx
    or $0x20, %cl
    cmp %rdx, %r15
    jne 5f                              # 0123: octal
    mov $16, %esi
    cmp $'x', %cl
    je 3f
    mov $2, %esi
    cmp $'b', %cl
    jne 6f
3:  inc %r15
    jmp 51f
5:  mov %rdx, %r15
    mov $8, %esi
51: xor %eax, %eax
    mov %r15, %rdx
52: movzbl (%r15), %ecx
    sub $'0', %ecx
    cmp $9, %ecx
    jbe 53f
    add $'0', %ecx
    or $0x20, %ecx
    sub $'a'-10, %ecx
    cmp $10, %ecx
    jb 54f
53: cmp %esi, %ecx
    jae 54f
    imul %rsi, %rax
    add %rcx, %rax
    inc %r15
    jmp 52b
54: cmp %rdx, %r15
    je 8f
6:  mov %rax, %rbx
    mov (%r15), %al
    call is_word
    jc 8f
    mov %rbx, %rax
    xor %edx, %edx
    pop %rbx
    ret
8:  ERR "bad number"

num_ref:                                # label eax, direction cl -> value
    mov num_count(%rip), %edx
    mov nums(%rip), %rsi
    cmp $'f', %cl
    je 3f
1:  sub $1, %edx                        # the closest one above
    js 2f
    mov %edx, %ecx
    shl $4, %rcx
    cmp %rax, (%rsi,%rcx)
    jne 1b
    mov 8(%rsi,%rcx), %rax
    mov $1, %edx
    ret
2:  ERR "no such label above this line"
3:  movl $1, ex_fwd(%rip)               # the closest one below, as of the
4:  cmp num_total(%rip), %edx           # previous pass
    jae 5f
    mov %edx, %ecx
    shl $4, %rcx
    inc %edx
    cmp %rax, (%rsi,%rcx)
    jne 4b
    mov 8(%rsi,%rcx), %rax
    mov $1, %edx
    ret
5:  xor %eax, %eax
    mov $1, %edx
    cmpl $1, pass(%rip)
    ja 6f
    ret
6:  ERR "no such label below this line"

char_code:                              # one, possibly escaped, character
    movzbl (%r15), %eax
    cmp $10, %al
    jbe 8f
    inc %r15
    cmp $'\\', %al
    jne 9f
    movzbl (%r15), %eax
    cmp $10, %al
    jbe 8f
    inc %r15
    lea escapes(%rip), %rcx
1:  mov (%rcx), %dl
    test %dl, %dl
    jz 2f
    add $2, %rcx
    cmp %dl, %al
    jne 1b
    movzbl -1(%rcx), %eax
    ret
2:  cmp $'x', %al
    je 5f
    sub $'0', %eax
    cmp $7, %eax
    ja 7f
    mov $2, %ecx                        # up to three octal digits
3:  movzbl (%r15), %edx
    sub $'0', %edx
    cmp $7, %edx
    ja 9f
    lea (%rdx,%rax,8), %eax
    inc %r15
    dec %ecx
    jnz 3b
    movzbl %al, %eax
9:  ret
5:  xor %eax, %eax
6:  movzbl (%r15), %edx
    sub $'0', %edx
    cmp $9, %edx
    jbe 61f
    add $'0', %edx
    or $0x20, %edx
    sub $'a'-10, %edx
    cmp $10, %edx
    jb 9b
    cmp $15, %edx
    ja 9b
61: shl $4, %eax
    or %edx, %eax
    movzbl %al, %eax
    inc %r15
    jmp 6b
7:  ERR "unknown escape sequence"
8:  ERR "character missing"

# --- output ------------------------------------------------------------------

emit:                                   # al; preserves all registers
    push %rcx
    push %rdx
    push %rsi
    mov sec(%rip), %ecx
    cmp $SEC_BSS, %ecx
    je 8f
    lea off(%rip), %rdx
    lea (%rdx,%rcx,8), %rdx
    mov (%rdx), %rsi
    cmp $SECCAP, %rsi
    jae 9f
    lea bufs(%rip), %rcx
    push %rax
    mov sec(%rip), %eax
    add (%rcx,%rax,8), %rsi
    pop %rax
    mov %al, (%rsi)
    incq (%rdx)
    pop %rsi
    pop %rdx
    pop %rcx
    ret
8:  ERR ".bss can only reserve space (.skip)"
9:  ERR "section is too large"

emit_n:                                 # rax value, ecx bytes
    test %ecx, %ecx
    jz 1f
    call emit
    shr $8, %rax
    dec %ecx
    jmp emit_n
1:  ret

# fits(rax value, ecx bytes): error unless it fits signed or unsigned
fits:
    cmp $8, %ecx
    jae 1f
    push %rcx
    push %rax
    shl $3, %ecx
    mov %rax, %rdx
    shr %cl, %rdx                       # unsigned?
    jz 2f
    dec %ecx
    sar %cl, %rax                       # negative and in range?
    cmp $-1, %rax
    jne 3f
2:  pop %rax
    pop %rcx
1:  ret
3:  cmpl $1, pass(%rip)
    je 2b
    ERR "the value does not fit"

# --- directives --------------------------------------------------------------

directive:                              # rdi name, esi length
    push %rbx
    push %r12
    lea dirs(%rip), %rbx
1:  movzbl (%rbx), %ecx                 # length, handler, argument, name
    test %ecx, %ecx
    jz 9f
    lea 3(%rbx,%rcx), %rdx
    cmp %esi, %ecx
    jne 2f
    push %rdi
    push %rsi
    lea 3(%rbx), %rsi
    repe cmpsb
    pop %rsi
    pop %rdi
    je 3f
2:  mov %rdx, %rbx
    jmp 1b
3:  movzbl 1(%rbx), %eax
    movzbl 2(%rbx), %r12d               # argument
    lea dir_tab(%rip), %rcx
    movslq (%rcx,%rax,4), %rax
    add %rcx, %rax
    call *%rax
    pop %r12
    pop %rbx
    ret
9:  ERR "unknown directive"

d_section:                              # r12: section, 255: named
    cmp $255, %r12d
    jne 3f
    call skip_ws
    call ident
    lea secnames(%rip), %rbx
1:  movzbl (%rbx), %ecx
    test %ecx, %ecx
    jz 8f
    movzbl 1(%rbx), %r12d
    lea 2(%rbx,%rcx), %rdx
    cmp %esi, %ecx
    jne 2f
    push %rdi
    push %rsi
    lea 2(%rbx), %rsi
    repe cmpsb
    pop %rsi
    pop %rdi
    je 4f
2:  mov %rdx, %rbx
    jmp 1b
4:  call d_ignore                       # flags are implied by the name
3:  mov %r12d, sec(%rip)
    ret
8:  ERR "sections are .text .rodata .data .bss"

d_ignore:
    call at_end
    je 1f
    cmp $'"', %al
    je 2f
    inc %r15
    jmp d_ignore
1:  ret
2:  inc %r15                            # do not stop at # or ; in a string
3:  mov (%r15), %al
    cmp $10, %al
    jbe 1b
    inc %r15
    cmp $'"', %al
    jne 3b
    jmp d_ignore

d_ascii:                                # r12: append a NUL
    call skip_ws
    cmpb $'"', (%r15)
    jne 8f
    inc %r15
1:  mov (%r15), %al
    cmp $10, %al
    jbe 8f
    cmp $'"', %al
    je 2f
    call char_code
    call emit
    jmp 1b
2:  inc %r15
    test %r12d, %r12d
    jz 3f
    xor %eax, %eax
    call emit
3:  call comma
    jnc d_ascii
    ret
8:  ERR "expected a string in double quotes"

d_data:                                 # r12: bytes per value
    call expr
    test %edx, %edx
    jz 1f
    cmpl $1, pass(%rip)
    je 1f
    ERR "addresses in data need a loader: store a difference (a - b) instead"
1:  mov %r12d, %ecx
    call fits
    call emit_n
    call comma
    jnc d_data
    ret

number_arg:                             # an expression that is a number
    call expr
    test %edx, %edx
    jnz bad_address
    ret

d_skip:
    call number_arg
    mov %rax, %rbx
    call comma
    mov $0, %eax
    jc 1f
    call number_arg
1:  cmp $0x4000000, %rbx
    ja 8f
fill:                                   # rbx copies of al
    cmpl $SEC_BSS, sec(%rip)
    jne 2f
    add %rbx, off+8*SEC_BSS(%rip)
    ret
2:  test %rbx, %rbx
    jz 3f
    call emit
    dec %rbx
    jmp 2b
3:  ret
8:  ERR "bad size"

d_align:                                # r12: 1 when given as a power of two
    call number_arg
    mov %rax, %rbx
    test %r12d, %r12d
    jz 1f
    cmp $12, %rax
    ja 8b
    mov %eax, %ecx
    mov $1, %ebx
    shl %cl, %rbx
1:  lea -1(%rbx), %rcx
    cmp $4096, %rcx
    jae 8b
    test %rbx, %rcx
    jnz 8b
    mov %rcx, %r12
    call comma
    jc 2f
    call number_arg
    jmp 3f
2:  xor %eax, %eax
    cmpl $SEC_TEXT, sec(%rip)
    jne 3f
    mov $0x90, %eax
3:  push %rax
    call here
    neg %rax
    and %r12, %rax
    mov %rax, %rbx
    pop %rax
    jmp fill

d_set:
    call skip_ws
    call ident
    test %esi, %esi
    jz 1f
    push %rdi
    push %rsi
    call need_comma
    pop %rsi
    pop %rdi
    jmp assign
1:  ERR "expected a name"

d_include:
    call skip_ws
    cmpb $'"', (%r15)
    jne 8f
    inc %r15
    sub $256, %rsp
    xor %ebx, %ebx
1:  mov (%r15), %al
    cmp $10, %al
    jbe 8f
    inc %r15
    cmp $'"', %al
    je 2f
    cmp $250, %ebx
    jae 8f
    mov %al, (%rsp,%rbx)
    inc %ebx
    jmp 1b
2:  movb $0, (%rsp,%rbx)
    lea inc_depth(%rip), %rcx
    incl (%rcx)
    cmpl $8, (%rcx)
    ja 7f
    push line_at(%rip)
    push line_sec(%rip)
    push line_off(%rip)
    lea 24(%rsp), %rdi
    call do_file
    pop line_off(%rip)
    pop line_sec(%rip)
    pop line_at(%rip)
    decl inc_depth(%rip)
    add $256, %rsp
    ret
7:  DIE "asm: files include each other\n"
8:  ERR "expected a file name in double quotes"
BSS inc_depth, 8

# --- operands ----------------------------------------------------------------

# operand(rbx -> record)
operand:
    push %r12
    mov %rbx, %rdi
    xor %eax, %eax
    mov $O_SIZEOF/8, %ecx
    rep stosq
    movw $-1, O_BASE(%rbx)              # no base, no index
    call skip_ws
    cmp $'*', %al
    jne 1f
    movb $1, O_STAR(%rbx)
    inc %r15
    call skip_ws
1:  cmp $'%', %al
    jne 2f
    call register
    cmp $16, %eax
    je 9f
    movb $OT_REG, O_TYPE(%rbx)
    mov %al, O_REG(%rbx)
    mov %cl, O_SIZE(%rbx)
    mov %dl, O_RF(%rbx)
    jmp 8f
2:  cmp $'$', %al
    jne 3f
    inc %r15
    movb $OT_IMM, O_TYPE(%rbx)
    call 7f
    jmp 8f
3:  movb $OT_MEM, O_TYPE(%rbx)
    call paren
    je 4f
    call 7f                             # displacement
    call skip_ws
    call paren
    jne 8f
4:  inc %r15                            # (base, index, scale)
    call skip_ws
    cmp $'%', %al
    jne 5f
    call register
    cmp $8, %ecx
    jne 9f
    mov %al, O_BASE(%rbx)
5:  call comma
    jc 6f
    call skip_ws
    call register
    cmp $8, %ecx
    jne 9f
    cmp $4, %eax                        # rsp and rip cannot be an index
    je 9f
    cmp $16, %eax
    je 9f
    cmpb $16, O_BASE(%rbx)
    je 9f
    mov %al, O_INDEX(%rbx)
    call comma
    jc 6f
    call number_arg
    lea -1(%rax), %rcx                  # 1 2 4 8
    cmp $7, %rcx
    ja 9f
    test %rax, %rcx
    jnz 9f
    bsf %eax, %eax
    mov %al, O_SCALE(%rbx)
6:  call skip_ws
    cmp $')', %al
    jne 9f
    inc %r15
8:  pop %r12
    ret
7:  movl $0, ex_fwd(%rip)               # value with its properties
    call expr
    mov %rax, O_VAL(%rbx)
    mov %edx, O_REL(%rbx)
    mov ex_fwd(%rip), %eax
    mov %eax, O_FWD(%rbx)
    ret
9:  ERR "bad operand"

paren:                                  # ZF at "(%" or "(,": not a number
    cmpb $'(', (%r15)
    jne 3f
    push %r15
1:  inc %r15
    mov (%r15), %al
    cmp $' ', %al
    je 1b
    pop %r15
    cmp $'%', %al
    je 3f
    cmp $',', %al
3:  ret

register:                               # -> eax number, ecx size, edx flags
    cmpb $'%', (%r15)
    jne 8f
    inc %r15
    call ident
    cmp $4, %esi
    ja 8f
    xor %eax, %eax
1:  dec %esi
    js 2f
    shl $8, %eax
    mov (%rdi,%rsi), %al
    jmp 1b
2:  lea regs(%rip), %rcx
3:  mov (%rcx), %edx
    test %edx, %edx
    jz 8f
    add $8, %rcx
    cmp %edx, %eax
    jne 3b
    movzbl -4(%rcx), %eax
    movzbl -2(%rcx), %edx
    movzbl -3(%rcx), %ecx
    ret
8:  ERR "unknown register"

# --- instructions ------------------------------------------------------------

instruction:                            # rdi name, esi length
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    cmp $8, %esi
    ja .Lunknown
    xor %ebp, %ebp                      # name packed into a register
    mov %esi, %r12d
1:  dec %esi
    js 2f
    shl $8, %rbp
    movzbl (%rdi,%rsi), %eax
    or %rax, %rbp
    jmp 1b
2:  movl $0, sfx(%rip)
    movl $0, e_pfx(%rip)
    movl $0, e_isz(%rip)
    call find
    jnc 4f
    lea -1(%r12), %ecx                  # split off the size letter
    test %ecx, %ecx
    jz .Lunknown
    shl $3, %ecx
    mov %rbp, %rax
    shr %cl, %rax
    mov $1, %edx
    cmp $'b', %al
    je 3f
    mov $2, %edx
    cmp $'w', %al
    je 3f
    mov $4, %edx
    cmp $'l', %al
    je 3f
    mov $8, %edx
    cmp $'q', %al
    jne .Lunknown
3:  mov %edx, sfx(%rip)
    mov $1, %eax
    shl %cl, %rax
    dec %rax
    and %rax, %rbp
    call find
    jc .Lunknown
    cmpb $0, 9(%rbx)                    # takes a size letter at all?
    je .Lunknown
4:  movzbl 8(%rbx), %eax                # handler
    cmp $1, %eax
    jbe 6f                              # fixed codes and prefixes
    push %rax
    call operands
    pop %rax
6:  lea handlers(%rip), %rcx
    movslq (%rcx,%rax,4), %rax
    add %rcx, %rax
    call *%rax
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret
.Lunknown:
    ERR "unknown instruction"
bad_operands:
    ERR "this instruction does not take these operands"

# find(rbp packed name) -> rbx table entry, r14 its argument; CF when unknown
find:
    lea insns(%rip), %rbx
1:  mov (%rbx), %rax
    test %rax, %rax
    jz 2f
    cmp %rax, %rbp
    je 7f
    add $16, %rbx
    jmp 1b
2:  lea fam_j(%rip), %rbx               # families with a condition code
    mov %rbp, %rax
    cmp $'j', %al
    jne 3f
    shr $8, %rax
    jmp 5f
3:  lea fam_set(%rip), %rbx
    mov %ebp, %ecx
    and $0xffffff, %ecx
    cmp $0x746573, %ecx                 # "set"
    jne 4f
    shr $24, %rax
    jmp 5f
4:  lea fam_cmov(%rip), %rbx
    cmp $0x766f6d63, %ebp               # "cmov"
    jne 8f
    shr $32, %rax
5:  mov %rax, %rcx
    shr $24, %rcx
    jnz 8f
    lea conds(%rip), %rcx
6:  mov (%rcx), %edx
    test %edx, %edx
    jz 8f
    add $4, %rcx
    mov %edx, %esi
    and $0xffffff, %esi
    cmp %esi, %eax
    jne 6b
    shr $24, %edx
    mov %edx, %r14d
    clc
    ret
7:  movzbl 10(%rbx), %r14d
    clc
    ret
8:  stc
    ret

operands:                               # up to three, separated by commas
    push %rbx
    movl $0, nops(%rip)
    lea ops(%rip), %rbx
    call skip_ws
    call at_end
    je 9f
1:  call operand
    incl nops(%rip)
    add $O_SIZEOF, %rbx
    call comma
    jc 9f
    cmpl $3, nops(%rip)
    jb 1b
    jmp bad_operands
9:  pop %rbx
    ret

.set A, ops                             # first, second, third operand
.set B, ops+O_SIZEOF
.set C, ops+2*O_SIZEOF

# want(n): number of operands
.macro WANT n
    cmpl $\n, nops(%rip)
    jne bad_operands
.endm
# ISTYPE operand, type, else-label
.macro ISTYPE o, t, no
    cmpb $OT_\t, \o+O_TYPE(%rip)
    jne \no
.endm

# size2(): operand size from the suffix or the registers of A and B;
# sizes(rdx, rsi) for any two operands -> ecx
size2:
    lea A(%rip), %rdx
    lea B(%rip), %rsi
sizes:
    mov sfx(%rip), %ecx
    call 1f
    mov %rsi, %rdx
    call 1f
size_done:
    test %ecx, %ecx
    jz 8f
    mov %ecx, osz(%rip)
    ret
1:  cmpb $OT_REG, O_TYPE(%rdx)
    jne 2f
    movzbl O_SIZE(%rdx), %eax
    test %ecx, %ecx
    jz 3f
    cmp %eax, %ecx
    jne 9f
2:  ret
3:  mov %eax, %ecx
    ret
8:  ERR "unclear operand size: add b, w, l or q to the instruction"
9:  ERR "operand sizes do not agree"
size1:                                  # the same, from operand rdx only
    mov sfx(%rip), %ecx
    call 1b
    jmp size_done

# wide(eax opcode) -> opcode for the operand size: +1 unless bytes
wide:
    cmpl $1, osz(%rip)
    je 1f
    inc %eax
1:  ret

# imm_small(rdx operand) -> CF when it is a settled value in -128..127, taken
# at the operand size
imm_small:
    mov O_VAL(%rdx), %rcx
    cmpl $4, osz(%rip)
    ja 2f
    je 1f
    movzwl %cx, %esi
    cmp %rcx, %rsi
    jne 2f
    movswq %cx, %rcx
    jmp 2f
1:  mov %ecx, %esi
    cmp %rcx, %rsi
    jne 2f
    movslq %ecx, %rcx
2:  mov O_REL(%rdx), %esi
    or O_FWD(%rdx), %esi
    jnz 3f
    lea 128(%rcx), %rsi
    cmp $256, %rsi                      # CF
    ret
3:  clc
    ret

# imm(rdx operand, ecx bytes): attach an immediate; 32-bit ones are sign
# extended for 64-bit operations
imm:
    cmpl $0, O_REL(%rdx)
    jne 8f
    mov %ecx, e_isz(%rip)
    mov O_VAL(%rdx), %rax
    mov %rax, e_ival(%rip)
    cmpl $8, osz(%rip)
    jne 1f
    cmp $4, %ecx
    jne 1f
    movslq %eax, %rsi
    cmp %rax, %rsi
    je 2f
    cmpl $1, pass(%rip)
    je 2f
    ERR "the value needs movabs"
1:  push %rdx
    call fits
    pop %rdx
2:  ret
8:  cmpl $1, pass(%rip)
    je 2b
    ERR "programs are loaded at a random address: use lea NAME(%rip), %REG"

imm_full:                               # rdx: immediate as wide as allowed
    mov osz(%rip), %ecx
    cmp $4, %ecx
    jbe imm
    mov $4, %ecx
    jmp imm

# rm(eax opcode, | 0x100 for the 0F map; edi register field; rsi operand;
# e_pfx, osz, e_rf, e_isz, e_ival): prefixes, opcode, ModRM, immediate
rm:
    push %rbx
    push %rbp
    push %r12
    push %r13
    mov %eax, %ebp
    mov %edi, %r12d
    mov %rsi, %rbx
    call opsize_prefix
    xor %ecx, %ecx                      # REX
    mov %r12d, %eax
    shr $3, %eax
    lea (%rcx,%rax,4), %ecx
    cmpl $8, osz(%rip)
    jne 1f
    or $8, %ecx
1:  mov e_rf(%rip), %edx
    cmpb $OT_REG, O_TYPE(%rbx)
    jne 2f
    movzbl O_REG(%rbx), %eax
    shr $3, %eax
    or %eax, %ecx
    or O_RF(%rbx), %dl
    jmp 4f
2:  movzbl O_BASE(%rbx), %eax
    cmp $16, %eax
    jae 3f
    shr $3, %eax
    or %eax, %ecx
3:  movzbl O_INDEX(%rbx), %eax
    cmp $16, %eax
    jae 4f
    shr $3, %eax
    lea (%rcx,%rax,2), %ecx
4:  call put_rex
    movl $0, e_rf(%rip)
    test $0x100, %ebp
    jz 5f
    mov $0x0f, %al
    call emit
5:  mov %ebp, %eax
    call emit
    and $7, %r12d
    shl $3, %r12d
    cmpb $OT_REG, O_TYPE(%rbx)
    jne 6f
    movzbl O_REG(%rbx), %eax
    and $7, %eax
    lea 0xc0(%rax,%r12), %eax
    call emit
    jmp .Lrm_imm
6:  mov O_VAL(%rbx), %r13
    movsbl O_BASE(%rbx), %eax
    cmp $16, %eax
    je .Lrm_rip
    cmpl $0, O_REL(%rbx)
    je 7f
    cmpl $1, pass(%rip)
    je 7f
    ERR "address memory by name with NAME(%rip)"
7:  movslq %r13d, %rcx
    cmp %rcx, %r13
    je 71f
    cmpl $1, pass(%rip)
    je 71f
    ERR "displacement is too large"
71: test %eax, %eax
    js .Lrm_nobase
    xor %edx, %edx                      # mod: 0 none, 0x40 byte, 0x80 long
    cmpl $0, O_FWD(%rbx)
    jne 72f
    and $7, %eax
    cmp $5, %eax                        # rbp and r13 always have one
    je 73f
    test %r13, %r13
    jz 74f
73: mov $0x40, %edx
    lea 128(%r13), %rcx
    cmp $256, %rcx
    jb 74f
72: mov $0x80, %edx
74: movzbl O_BASE(%rbx), %eax
    and $7, %eax
    cmpb $-1, O_INDEX(%rbx)
    jne 75f
    cmp $4, %eax                        # rsp and r12 need a SIB byte
    je 75f
    or %edx, %eax
    or %r12d, %eax
    call emit
    jmp 77f
75: lea 4(%rdx,%r12), %eax
    call emit
    call .Lsib
77: mov %r13, %rax
    test %edx, %edx
    jz .Lrm_imm
    mov $1, %ecx
    cmp $0x40, %edx
    je 78f
    mov $4, %ecx
78: call emit_n
    jmp .Lrm_imm
.Lrm_nobase:                            # index only, or a fixed address
    lea 4(%r12), %eax
    call emit
    call .Lsib
    mov %r13, %rax
    mov $4, %ecx
    call emit_n
    jmp .Lrm_imm
.Lrm_rip:
    lea 5(%r12), %eax
    call emit
    mov %r13, %rax
    cmpl $0, O_REL(%rbx)
    je 8f
    cmpl $1, O_REL(%rbx)
    jne bad_address
    call here                           # distance from the next instruction
    mov %rax, %rcx
    mov %r13, %rax
    sub %rcx, %rax
    sub $4, %rax
    mov e_isz(%rip), %ecx
    sub %rcx, %rax
8:  mov $4, %ecx
    call emit_n
.Lrm_imm:
    call put_imm
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret
.Lsib:                                  # scale, index, base
    movzbl O_SCALE(%rbx), %eax
    shl $3, %eax
    movzbl O_INDEX(%rbx), %ecx
    cmp $0xff, %cl
    jne 1f
    mov $4, %ecx
1:  and $7, %ecx
    or %ecx, %eax
    shl $3, %eax
    movzbl O_BASE(%rbx), %ecx
    cmp $0xff, %cl
    jne 2f
    mov $5, %ecx
2:  and $7, %ecx
    or %ecx, %eax
    jmp emit

put_imm:
    mov e_ival(%rip), %rax
    mov e_isz(%rip), %ecx
    jmp emit_n

opsize_prefix:
    cmpl $2, osz(%rip)
    jne 1f
    mov $0x66, %al
    call emit
1:  call put_rep
    mov e_pfx(%rip), %eax
    test %eax, %eax
    jz 2f
    call emit
2:  ret
put_rep:
    mov e_rep(%rip), %eax
    test %eax, %eax
    jz 2b
    movl $0, e_rep(%rip)
    jmp emit

put_rex:                                # ecx bits, edx register flags
    test $RF_REX, %edx
    jz 1f
    or $0x40, %ecx
1:  test %ecx, %ecx
    jz 2f
    test $RF_HI, %edx
    jnz 3f
    mov %ecx, %eax
    or $0x40, %eax
    call emit
2:  ret
3:  ERR "ah, bh, ch and dh cannot be combined with this register"

# plus_reg(eax opcode, rdx register operand): opcode + register number
plus_reg:
    push %rbp
    push %rbx
    mov %eax, %ebp
    mov %rdx, %rbx
    call opsize_prefix
    xor %ecx, %ecx
    cmpl $8, osz(%rip)
    jne 1f
    mov $8, %ecx
1:  movzbl O_REG(%rbx), %eax
    shr $3, %eax
    or %eax, %ecx
    movzbl O_RF(%rbx), %edx
    call put_rex
    test $0x100, %ebp
    jz 2f
    mov $0x0f, %al
    call emit
2:  movzbl O_REG(%rbx), %eax
    and $7, %eax
    add %ebp, %eax
    call emit
    call put_imm
    pop %rbx
    pop %rbp
    ret

# reg_rm(eax opcode, rdx register operand, rsi other operand)
reg_rm:
    movzbl O_RF(%rdx), %ecx
    mov %ecx, e_rf(%rip)
    movzbl O_REG(%rdx), %edi
    jmp rm

is_acc:                                 # ZF when B is al ax eax rax
    cmpb $OT_REG, B+O_TYPE(%rip)
    jne 1f
    cmpb $0, B+O_REG(%rip)
1:  ret

# Handlers.  rbx: table entry, r14: its argument.

i_fixed:                                # up to four code bytes
    movl $0, nops(%rip)
    call skip_ws
    call at_end
    jne bad_operands
    call put_rep
    mov 12(%rbx), %eax
    mov %r14d, %ecx
    jmp emit_n

i_prefix:                               # rep, lock: the instruction follows
    call skip_ws
    call at_end
    je 1f
    mov %r14d, e_rep(%rip)              # goes after an operand size prefix
    call ident
    test %esi, %esi
    jz .Lunknown
    call instruction
    cmpl $0, e_rep(%rip)
    jne 2f
    ret
1:  mov %r14d, %eax
    jmp emit
2:  movl $0, e_rep(%rip)
    ERR "this prefix does not fit the instruction"

i_alu:                                  # add or adc sbb and sub xor cmp
    WANT 2
    call size2
    shl $3, %r14d
    ISTYPE A, IMM, 4f
    cmpb $OT_IMM, B+O_TYPE(%rip)
    je bad_operands
    lea A(%rip), %rdx
    cmpl $1, osz(%rip)
    jne 1f
    mov $1, %ecx
    call imm
    call is_acc
    lea 4(%r14), %eax
    je put_acc
    mov $0x80, %eax
    jmp 3f
1:  call imm_small
    jnc 2f
    mov %rcx, O_VAL(%rdx)
    mov $1, %ecx
    call imm
    mov $0x83, %eax
    jmp 3f
2:  call imm_full
    call is_acc
    lea 5(%r14), %eax
    je put_acc
    mov $0x81, %eax
3:  mov %r14d, %edi
    shr $3, %edi
    lea B(%rip), %rsi
    jmp rm
4:  mov %r14d, %eax
i_two:                                  # eax: opcode of "register to r/m"
    ISTYPE A, REG, 5f
    cmpb $OT_IMM, B+O_TYPE(%rip)
    je bad_operands
    call wide
    lea A(%rip), %rdx
    lea B(%rip), %rsi
    jmp reg_rm
5:  ISTYPE B, REG, bad_operands
    ISTYPE A, MEM, bad_operands
    add $2, %eax
    call wide
    lea B(%rip), %rdx
    lea A(%rip), %rsi
    jmp reg_rm

put_acc:                                # short form for the accumulator
    push %rax
    call opsize_prefix
    cmpl $8, osz(%rip)
    jne 1f
    mov $0x48, %al
    call emit
1:  pop %rax
    call emit
    jmp put_imm

i_mov:
    WANT 2
    call size2
    mov $0x88, %eax
    ISTYPE A, IMM, i_two
    lea A(%rip), %rdx
    cmpb $OT_REG, B+O_TYPE(%rip)
    jne 2f
    cmpl $8, osz(%rip)
    je 1f
    call imm_full
    mov $0xb0, %eax
    cmpl $1, osz(%rip)
    je 11f
    mov $0xb8, %eax
11: lea B(%rip), %rdx
    jmp plus_reg
1:  cmpl $0, O_FWD(%rdx)                # 64-bit: sign-extended if possible
    jne 2f
    mov O_VAL(%rdx), %rax
    movslq %eax, %rcx
    cmp %rax, %rcx
    je 2f
    jmp i_movabs2
2:  cmpb $OT_IMM, B+O_TYPE(%rip)
    je bad_operands
    call imm_full
    mov $0xc6, %eax
    call wide
    xor %edi, %edi
    lea B(%rip), %rsi
    jmp rm

i_movabs:
    WANT 2
    ISTYPE A, IMM, bad_operands
i_movabs2:
    ISTYPE B, REG, bad_operands
    cmpb $8, B+O_SIZE(%rip)
    jne bad_operands
    movl $8, osz(%rip)
    lea A(%rip), %rdx
    mov $8, %ecx
    call imm
    mov $0xb8, %eax
    lea B(%rip), %rdx
    jmp plus_reg

i_lea:
    WANT 2
    call size2
    ISTYPE A, MEM, bad_operands
    ISTYPE B, REG, bad_operands
    cmpl $1, osz(%rip)
    je bad_operands
    mov $0x8d, %eax
    lea B(%rip), %rdx
    lea A(%rip), %rsi
    jmp reg_rm

i_test:
    WANT 2
    call size2
    ISTYPE A, IMM, 2f
    lea A(%rip), %rdx
    call imm_full
    call is_acc
    mov $0xa8, %eax
    jne 1f
    call wide
    jmp put_acc
1:  cmpb $OT_IMM, B+O_TYPE(%rip)
    je bad_operands
    mov $0xf6, %eax
    call wide
    xor %edi, %edi
    lea B(%rip), %rsi
    jmp rm
2:  mov $0x84, %eax
i_sym:                                  # operands may come in either order
    call wide
    lea A(%rip), %rdx
    lea B(%rip), %rsi
    cmpb $OT_REG, O_TYPE(%rdx)
    je 3f
    xchg %rdx, %rsi
    cmpb $OT_REG, O_TYPE(%rdx)
    jne bad_operands
    cmpb $OT_MEM, O_TYPE(%rsi)
    jne bad_operands
3:  cmpb $OT_IMM, O_TYPE(%rsi)
    je bad_operands
    jmp reg_rm

i_xchg:
    WANT 2
    call size2
    ISTYPE A, REG, 3f
    ISTYPE B, REG, 3f
    cmpl $1, osz(%rip)
    je 3f
    lea B(%rip), %rdx
    cmpb $0, A+O_REG(%rip)
    je 1f
    lea A(%rip), %rdx
    cmpb $0, B+O_REG(%rip)
    jne 3f
1:  cmpb $0, O_REG(%rdx)                # the register with itself: a nop,
    jne 2f                              # except that 32 bits clear the rest
    cmpl $4, osz(%rip)
    je 3f
    jb 2f
    mov $0x90, %eax
    jmp emit
2:  mov $0x90, %eax
    jmp plus_reg
3:  mov $0x86, %eax
    jmp i_sym

i_unary:                                # not neg mul div idiv, inc dec
    WANT 1
    lea A(%rip), %rdx
    call size1
    ISTYPE A, IMM, 1f
    jmp bad_operands
1:  movzbl 11(%rbx), %eax
    call wide
    mov %r14d, %edi
    lea A(%rip), %rsi
    jmp rm

i_imul:
    cmpl $1, nops(%rip)
    je i_unary
    cmpl $2, nops(%rip)
    jne 2f
    call size2
    cmpb $OT_IMM, A+O_TYPE(%rip)
    je 1f
    mov $0x1af, %eax
    jmp i_load
1:  lea B(%rip), %rsi                   # imul $n, %reg = imul $n, %reg, %reg
    lea C(%rip), %rdi
    mov $O_SIZEOF/8, %ecx
    rep movsq
2:  ISTYPE A, IMM, bad_operands
    ISTYPE C, REG, bad_operands
    lea C(%rip), %rdx
    lea B(%rip), %rsi
    call sizes
    cmp $1, %ecx
    je bad_operands
    cmpb $OT_IMM, B+O_TYPE(%rip)
    je bad_operands
    lea A(%rip), %rdx
    call imm_small
    jnc 3f
    mov %rcx, O_VAL(%rdx)
    mov $1, %ecx
    call imm
    mov $0x6b, %eax
    jmp 4f
3:  call imm_full
    mov $0x69, %eax
4:  lea C(%rip), %rdx
    lea B(%rip), %rsi
    jmp reg_rm

i_load:                                 # eax opcode: r/m to register
    ISTYPE B, REG, bad_operands
    cmpb $OT_IMM, A+O_TYPE(%rip)
    je bad_operands
    cmpl $1, osz(%rip)
    je bad_operands
    lea B(%rip), %rdx
    lea A(%rip), %rsi
    jmp reg_rm

i_shift:
    cmpl $1, nops(%rip)
    jne 1f
    lea A(%rip), %rdx
    call size1
    lea A(%rip), %rsi
    mov $0xd0, %eax
    jmp 4f
1:  WANT 2
    lea B(%rip), %rdx
    call size1
    lea B(%rip), %rsi
    ISTYPE A, IMM, 3f
    mov $0xd0, %eax
    cmpl $0, A+O_FWD(%rip)
    jne 2f
    cmpq $1, A+O_VAL(%rip)
    je 4f
2:  lea A(%rip), %rdx
    mov $1, %ecx
    call imm
    lea B(%rip), %rsi
    mov $0xc0, %eax
    jmp 4f
3:  call is_cl
    mov $0xd2, %eax
4:  cmpb $OT_IMM, O_TYPE(%rsi)
    je bad_operands
    call wide
    mov %r14d, %edi
    jmp rm
is_cl:                                  # A must be %cl
    cmpb $OT_REG, A+O_TYPE(%rip)
    jne bad_operands
    cmpw $0x0101, A+O_SIZE(%rip)        # size 1, register 1
    jne bad_operands
    ret

i_shld:                                 # r14: a4 shld, ac shrd
    WANT 3
    lea B(%rip), %rdx
    lea C(%rip), %rsi
    call sizes
    cmp $1, %ecx
    je bad_operands
    ISTYPE B, REG, bad_operands
    cmpb $OT_IMM, C+O_TYPE(%rip)
    je bad_operands
    lea 0x100(%r14), %eax
    ISTYPE A, IMM, 1f
    push %rax
    lea A(%rip), %rdx
    mov $1, %ecx
    call imm
    pop %rax
    jmp 2f
1:  call is_cl
    inc %eax
2:  lea B(%rip), %rdx
    lea C(%rip), %rsi
    jmp reg_rm

i_push:                                 # r14: 0 push, 1 pop
    WANT 1
    movl $4, osz(%rip)                  # 64 bits are the default here
    ISTYPE A, REG, 1f
    cmpb $8, A+O_SIZE(%rip)
    jne bad_operands
    lea 0x50(,%r14,8), %eax
    lea A(%rip), %rdx
    jmp plus_reg
1:  mov sfx(%rip), %eax
    and $7, %eax
    jnz bad_operands
    ISTYPE A, IMM, 3f
    test %r14d, %r14d
    jnz bad_operands
    movl $8, osz(%rip)
    lea A(%rip), %rdx
    call imm_small
    mov $0x6a, %eax
    mov $1, %ecx
    jc 2f
    mov $0x68, %eax
    mov $4, %ecx
2:  push %rax
    call imm
    pop %rax
    call emit
    jmp put_imm
3:  lea A(%rip), %rsi
    mov $0xff, %eax
    mov $6, %edi
    test %r14d, %r14d
    jz rm
    mov $0x8f, %eax
    xor %edi, %edi
    jmp rm

target:                                 # A must be a plain label -> rax
    WANT 1
    ISTYPE A, MEM, 8f
    cmpw $-1, A+O_BASE(%rip)
    jne 8f
    cmpl $1, A+O_REL(%rip)
    je 1f
    cmpl $1, pass(%rip)
    jne 8f
1:  mov A+O_VAL(%rip), %rax
    ret
8:  ERR "expected a label, or * before a register or memory operand"

i_call:                                 # r14: 2 call, 4 jmp
    WANT 1
    cmpb $0, A+O_STAR(%rip)
    je 1f
    movl $4, osz(%rip)
    ISTYPE A, REG, 2f
    cmpb $8, A+O_SIZE(%rip)
    jne bad_operands
2:  mov $0xff, %eax
    mov %r14d, %edi
    lea A(%rip), %rsi
    jmp rm
1:  cmp $4, %r14d
    je 3f
    call target
    mov $0xe8, %edx
    mov $1, %ecx
    jmp long_branch
3:  call target
    mov $0xeb, %edx                     # short, and the long alternative
    mov $0xe9, %esi
    mov $1, %ecx
    jmp branch
i_jcc:
    call target
    lea 0x70(%r14), %edx
    mov %r14d, %esi
    shl $8, %esi
    add $0x800f, %esi
    mov $2, %ecx
branch:                                 # rax target, dl short code, esi long
    push %rbx                           # code, ecx its length
    mov br_idx(%rip), %ebx
    cmp $MAXBR, %ebx
    jae 8f
    incl br_idx(%rip)
    lea br_long(%rip), %rdi
    add %rbx, %rdi
    mov %rax, %r8
    call here
    lea br_addr(%rip), %r9
    lea (%r9,%rbx,4), %r9
    mov (%r9), %r10d
    mov %eax, (%r9)
    pop %rbx
    cmpb $0, (%rdi)
    jne 2f
    cmpl $0, A+O_FWD(%rip)              # A target further down moves along
    je 11f                              # when code before it grows.  Its last
    cmpl $1, pass(%rip)                 # known distance is the safe estimate:
    je 1f                               # code never shrinks again.
    mov %r10, %rax
11: sub %rax, %r8
    sub $2, %r8
    lea 128(%r8), %r9
    cmp $256, %r9
    jb 1f
    movb $1, (%rdi)                     # too far: long from now on
    movl $1, changed(%rip)
    jmp 2f
1:  mov %edx, %eax
    call emit
    mov %r8d, %eax
    jmp emit
2:  mov A+O_VAL(%rip), %rax
    mov %esi, %edx
long_branch:                            # rax target, edx code, ecx length
    push %rax
    mov %edx, %eax
    call emit_n
    call here
    pop %rcx
    sub %rax, %rcx
    lea -4(%rcx), %rax
    mov $4, %ecx
    jmp emit_n
8:  DIE "asm: too many jumps\n"

i_loop:                                 # short only
    call target
    push %rax
    mov 12(%rbx), %eax
    mov %r14d, %ecx
    call emit_n
    call here
    pop %rcx
    sub %rax, %rcx
    lea -1(%rcx), %rax
    lea 128(%rax), %rcx
    cmp $256, %rcx
    jb emit
    cmpl $1, pass(%rip)
    je emit
    ERR "the label is too far away for this instruction"

i_set:
    WANT 1
    cmpb $OT_IMM, A+O_TYPE(%rip)
    je bad_operands
    movl $1, sfx(%rip)
    lea A(%rip), %rdx
    call size1
    lea 0x190(%r14), %eax
    xor %edi, %edi
    lea A(%rip), %rsi
    jmp rm

i_cmov:
    WANT 2
    call size2
    lea 0x140(%r14), %eax
    jmp i_load

i_ext:                                  # movzbl and friends: r14 opcode,
    WANT 2                              # byte 12 source size, 13 target size
    movzbl 12(%rbx), %eax
    mov %eax, sfx(%rip)
    lea A(%rip), %rdx
    call size1
    movzbl 13(%rbx), %eax
    mov %eax, sfx(%rip)
    lea B(%rip), %rdx
    call size1
    movzbl 14(%rbx), %eax               # 0F map?
    shl $8, %eax
    or %r14d, %eax
    jmp i_load

i_scan:                                 # bsf bsr popcnt tzcnt lzcnt
    WANT 2
    call size2
    movzbl 12(%rbx), %eax
    mov %eax, e_pfx(%rip)
    lea 0x100(%r14), %eax
    jmp i_load

i_bt:                                   # r14: 4..7
    WANT 2
    ISTYPE A, IMM, 1f
    lea B(%rip), %rdx
    call size1
    cmp $1, %ecx
    je bad_operands
    lea A(%rip), %rdx
    mov $1, %ecx
    call imm
    mov $0x1ba, %eax
    mov %r14d, %edi
    lea B(%rip), %rsi
    cmpb $OT_IMM, O_TYPE(%rsi)
    je bad_operands
    jmp rm
1:  call size2
    cmp $1, %ecx
    je bad_operands
    lea 0x183(,%r14,8), %eax
    ISTYPE A, REG, bad_operands
    lea A(%rip), %rdx
    lea B(%rip), %rsi
    cmpb $OT_IMM, O_TYPE(%rsi)
    je bad_operands
    jmp reg_rm

i_bswap:
    WANT 1
    ISTYPE A, REG, bad_operands
    lea A(%rip), %rdx
    call size1
    cmp $4, %ecx
    jb bad_operands
    mov $0x1c8, %eax
    lea A(%rip), %rdx
    jmp plus_reg

i_xadd:                                 # xadd, cmpxchg: register to r/m
    WANT 2
    call size2
    ISTYPE A, REG, bad_operands
    cmpb $OT_IMM, B+O_TYPE(%rip)
    je bad_operands
    lea 0x100(%r14), %eax
    call wide
    lea A(%rip), %rdx
    lea B(%rip), %rsi
    jmp reg_rm

i_int:
    WANT 1
    ISTYPE A, IMM, bad_operands
    movl $1, osz(%rip)
    lea A(%rip), %rdx
    mov $1, %ecx
    call imm
    mov $0xcd, %eax
    call emit
    jmp put_imm

i_ret:
    call put_rep
    cmpl $0, nops(%rip)
    jne 1f
    mov $0xc3, %eax
    jmp emit
1:  WANT 1
    ISTYPE A, IMM, bad_operands
    movl $2, osz(%rip)
    lea A(%rip), %rdx
    mov $2, %ecx
    call imm
    mov $0xc2, %eax
    call emit
    jmp put_imm

i_string:                               # movs stos lods scas cmps + size
    WANT 0
    mov sfx(%rip), %eax
    test %eax, %eax
    jz .Lunknown
    mov %eax, osz(%rip)
    call opsize_prefix
    cmpl $8, osz(%rip)
    jne 1f
    mov $0x48, %al
    call emit
1:  mov %r14d, %eax
    call wide
    jmp emit

# --- result ------------------------------------------------------------------

# layout(): section addresses from the sizes.  Every kind of segment starts
# on a page of its own, at the same offset within the page as in the file.
layout:
    push %rbx
    push %r12
    push %r13
    mov $64, %ebx                       # file header, program headers
    cmpq $0, off(%rip)
    je 1f
    add $56, %ebx
1:  cmpq $0, off+8(%rip)
    je 2f
    add $56, %ebx
2:  mov off+16(%rip), %rax
    or off+24(%rip), %rax
    jz 3f
    add $56, %ebx
3:  xor %edi, %edi
    mov %rbx, %rax
    call .Lplace
    mov %rbx, filepos(%rip)
    add off(%rip), %rbx                 # rbx: file position, r12: end address
    mov %rbx, %r12
    mov $1, %edi
    call .Lnext
    mov $2, %edi
    call .Lnext
    lea 15(%r12), %rax
    and $-16, %rax
    mov $3, %edi
    call .Lplace
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lnext:
    add $15, %rbx
    and $-16, %rbx
    add $4095, %r12
    and $-4096, %r12
    mov %ebx, %eax
    and $4095, %eax
    add %rax, %r12
    lea filepos(%rip), %rcx
    mov %rbx, (%rcx,%rdi,8)
    mov %r12, %rax
    lea off(%rip), %rcx
    add (%rcx,%rdi,8), %rbx
    add (%rcx,%rdi,8), %r12
.Lplace:
    lea base(%rip), %rcx
    cmp %rax, (%rcx,%rdi,8)
    je 1f
    mov %rax, (%rcx,%rdi,8)
    movl $1, changed(%rip)
1:  ret

write_elf:                              # rdi output name
    push %rbx
    push %rbp
    push %r12
    push %r13
    mov %rdi, %rbx
    STR %rdi, "_start"
    mov $6, %esi
    call lookup
    mov base(%rip), %rcx
    cmpb $2, S_KIND(%rax)
    jne 1f
    mov S_VAL(%rax), %rcx
1:  lea ehdr(%rip), %rdi
    movl $0x464c457f, (%rdi)
    movl $0x00010102, 4(%rdi)
    movl $0x003e0003, 16(%rdi)          # position independent, x86-64
    movl $1, 20(%rdi)
    mov %rcx, 24(%rdi)
    movq $64, 32(%rdi)
    movl $0x00380040, 52(%rdi)
    lea 64(%rdi), %rdi
    xor %ebp, %ebp                      # segments
    xor %ecx, %ecx
2:  lea off(%rip), %rax
    mov (%rax,%rcx,8), %rdx             # size in the file
    mov %rdx, %rsi                      # size in memory
    cmp $2, %ecx
    jne 3f
    mov base+24(%rip), %rsi
    add off+24(%rip), %rsi
    sub base+16(%rip), %rsi
    cmpq $0, off+24(%rip)
    jne 3f
    mov %rdx, %rsi
3:  test %rsi, %rsi
    jz 4f
    lea segflags(%rip), %rax
    movl $1, (%rdi)
    movzbl (%rax,%rcx), %eax
    mov %eax, 4(%rdi)
    lea filepos(%rip), %rax
    mov (%rax,%rcx,8), %r8
    lea base(%rip), %rax
    mov (%rax,%rcx,8), %r9
    test %ecx, %ecx                     # the code segment covers the headers
    jnz 31f
    add %r8, %rdx
    add %r8, %rsi
    xor %r8d, %r8d
    xor %r9d, %r9d
31: mov %r8, 8(%rdi)
    mov %r9, 16(%rdi)
    mov %r9, 24(%rdi)
    mov %rdx, 32(%rdi)
    mov %rsi, 40(%rdi)
    movq $4096, 48(%rdi)
    add $56, %rdi
    inc %ebp
4:  inc %ecx
    cmp $3, %ecx
    jb 2b
    mov %bp, ehdr+56(%rip)

    call label_space
    mov filepos+16(%rip), %rdi          # build the file in memory
    add off+16(%rip), %rdi
    lea 64(%rdi,%rax), %rdi
    call get_mem
    mov %rax, %r12
    mov %rax, %rdi
    lea ehdr(%rip), %rsi
    imul $56, %ebp, %ecx
    add $64, %ecx
    rep movsb
    xor %edx, %edx
    mov %rdi, %r13
5:  lea off(%rip), %rax
    mov (%rax,%rdx,8), %rcx
    test %rcx, %rcx
    jz 6f
    lea bufs(%rip), %rax
    mov (%rax,%rdx,8), %rsi
    lea filepos(%rip), %rax
    mov (%rax,%rdx,8), %rdi
    add %r12, %rdi
    rep movsb
    mov %rdi, %r13
6:  inc %edx
    cmp $3, %edx
    jb 5b
    cmpb $0, f_strip(%rip)
    jne 7f
    mov %r13, %rdi
    call add_labels
    mov %rdi, %r13
7:  mov %rbx, %rdi
    mov %r12, %rsi
    mov %r13, %rdx
    sub %r12, %rdx
    xor %ecx, %ecx
    call write_file
    test %rax, %rax
    js 8f
    mov %rbx, %rdi
    mov $0755, %esi
    SYS CHMOD
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret
8:  mov %rbx, %rdi
    mov %rax, %rsi
    call perr
    mov $1, %edi
    SYS EXIT

# next_label(rdx symbol) -> rdx the next one that is a label, rsi and ecx its
# name; CF after the last one.  Names that start with .L stay local.
next_label:
    mov syms(%rip), %rcx
    add $MAXSYM*S_SIZEOF, %rcx
1:  add $S_SIZEOF, %rdx
    cmp %rcx, %rdx
    jae 2f
    mov S_NAME(%rdx), %rsi
    test %rsi, %rsi
    jz 1b
    cmpb $2, S_KIND(%rdx)
    jne 1b
    cmpw $0x4c2e, (%rsi)
    je 1b
    mov S_LEN(%rdx), %ecx
    clc
    ret
2:  stc
    ret

# label_space() -> rax bytes that add_labels() needs at most
label_space:
    mov $8*64+SECTION_NAMES, %eax
    mov syms(%rip), %rdx
    sub $S_SIZEOF, %rdx
1:  call next_label
    jc 2f
    lea 25(%rax,%rcx), %rax
    jmp 1b
2:  ret

# add_labels(rdi end of the segments, r12 file) -> rdi its new end.  A table of
# the labels, their names, and section headers to find it all by.
add_labels:
    push %rbx
    push %rbp
    push %r13
    push %r14
    add $7, %rdi
    and $-8, %rdi
    mov %rdi, %rbp                      # the first entry stays empty
    add $24, %rdi
    mov $SECTION_NAMES, %r13d           # position of the next name
    mov syms(%rip), %rdx
    sub $S_SIZEOF, %rdx
1:  call next_label
    jc 4f
    mov %r13d, (%rdi)
    lea 1(%r13,%rcx), %r13d
    movb $0x10, 4(%rdi)                 # visible everywhere
    mov S_VAL(%rdx), %rax
    mov %rax, 8(%rdi)
    lea base(%rip), %rsi                # which section?
    lea off(%rip), %r8
    mov $3, %ecx
2:  cmp (%rsi,%rcx,8), %rax
    jb 3f
    cmpq $0, (%r8,%rcx,8)
    jne 31f
3:  dec %ecx
    jnz 2b
31: inc %ecx
    mov %cx, 6(%rdi)
    add $24, %rdi
    jmp 1b
4:  mov %rdi, %r14
    lea section_names(%rip), %rsi
    mov $SECTION_NAMES, %ecx
    rep movsb
    mov syms(%rip), %rdx
    sub $S_SIZEOF, %rdx
5:  call next_label
    jc 6f
    rep movsb
    inc %rdi
    jmp 5b
6:  mov %rdi, %rbx                      # end of the names
    add $7, %rdi
    and $-8, %rdi
    mov %rdi, %rax
    sub %r12, %rax
    mov %rax, 40(%r12)
    movl $0x00070040, 58(%r12)          # seven headers, the last one of names
    movw $6, 62(%r12)
    xor %ecx, %ecx                      # the first one stays empty
7:  add $64, %rdi
    lea section_table(%rip), %rsi
    movzbl (%rsi,%rcx,4), %eax
    mov %eax, (%rdi)
    movzbl 1(%rsi,%rcx,4), %eax
    mov %eax, 4(%rdi)
    movzbl 2(%rsi,%rcx,4), %eax
    mov %eax, 8(%rdi)
    movzbl 3(%rsi,%rcx,4), %eax
    mov %eax, 48(%rdi)
    cmp $4, %ecx
    jae 9f
    lea base(%rip), %rsi
    mov (%rsi,%rcx,8), %rax
    mov %rax, 16(%rdi)
    lea off(%rip), %rsi
    mov (%rsi,%rcx,8), %rdx
    lea filepos(%rip), %rsi
    mov (%rsi,%rcx,8), %rax
    cmp $3, %ecx
    jne 8f
    mov filepos+16(%rip), %rax          # takes no room in the file
    add off+16(%rip), %rax
8:  mov %rax, 24(%rdi)
    mov %rdx, 32(%rdi)
    inc %ecx
    jmp 7b
9:  mov %r14, %rdx                      # .symtab, then .strtab
    mov %rbp, %rax
    movl $6, 40(%rdi)
    movl $1, 44(%rdi)
    movq $24, 56(%rdi)
    cmp $4, %ecx
    je 91f
    movq $0, 40(%rdi)
    movq $0, 56(%rdi)
    mov %rbx, %rdx
    mov %r14, %rax
91: sub %rax, %rdx
    sub %r12, %rax
    mov %rax, 24(%rdi)
    mov %rdx, 32(%rdi)
    inc %ecx
    cmp $6, %ecx
    jb 7b
    add $64, %rdi
    pop %r14
    pop %r13
    pop %rbp
    pop %rbx
    ret

# --- tables ------------------------------------------------------------------
.section .rodata
segflags: .byte 5, 4, 6                 # R+X, R, R+W

section_names:
    .asciz "", ".text", ".rodata", ".data", ".bss", ".symtab", ".strtab"
.set SECTION_NAMES, . - section_names
section_table:                          # name, type, flags, alignment
    .byte 1, 1, 6, 16,   7, 1, 2, 16,   15, 1, 3, 16,   21, 8, 3, 16
    .byte 26, 2, 0, 8,   34, 3, 0, 1

escapes: .byte 'n', 10, 't', 9, 'r', 13, 'b', 8, 'f', 12, '\\', '\\', '"', '"', 39, 39, 0

secnames:
    .macro SECN s, n
    .byte 11f-10f, \n
10: .ascii "\s"
11:
    .endm
    SECN .text, SEC_TEXT
    SECN .rodata, SEC_RO
    SECN .data, SEC_DATA
    SECN .bss, SEC_BSS
    .byte 0

dirs:                                   # length, handler, argument, name
    .macro DIR s, h, a=0
    .byte 11f-10f, \h, \a
10: .ascii "\s"
11:
    .endm
    DIR .text, 0, SEC_TEXT
    DIR .rodata, 0, SEC_RO
    DIR .data, 0, SEC_DATA
    DIR .bss, 0, SEC_BSS
    DIR .section, 0, 255
    DIR .globl, 1
    DIR .global, 1
    DIR .type, 1
    DIR .size, 1
    DIR .file, 1
    DIR .ident, 1
    DIR .ascii, 2, 0
    DIR .asciz, 2, 1
    DIR .string, 2, 1
    DIR .byte, 3, 1
    DIR .word, 3, 2
    DIR .short, 3, 2
    DIR .value, 3, 2
    DIR .long, 3, 4
    DIR .int, 3, 4
    DIR .quad, 3, 8
    DIR .skip, 4
    DIR .space, 4
    DIR .zero, 4
    DIR .balign, 5, 0
    DIR .align, 5, 0
    DIR .p2align, 5, 1
    DIR .set, 6
    DIR .equ, 6
    DIR .include, 7
    .byte 0
    .balign 4
dir_tab:
    .long d_section-dir_tab, d_ignore-dir_tab, d_ascii-dir_tab, d_data-dir_tab
    .long d_skip-dir_tab, d_align-dir_tab, d_set-dir_tab, d_include-dir_tab

    .balign 8
regs:                                   # name, number, size, flags
    .macro REG s, n, z, f=0
10: .ascii "\s"
    .org 10b+4, 0
    .byte \n, \z, \f, 0
    .endm
    REG rax, 0, 8; REG rcx, 1, 8; REG rdx, 2, 8; REG rbx, 3, 8
    REG rsp, 4, 8; REG rbp, 5, 8; REG rsi, 6, 8; REG rdi, 7, 8
    REG eax, 0, 4; REG ecx, 1, 4; REG edx, 2, 4; REG ebx, 3, 4
    REG esp, 4, 4; REG ebp, 5, 4; REG esi, 6, 4; REG edi, 7, 4
    REG ax, 0, 2; REG cx, 1, 2; REG dx, 2, 2; REG bx, 3, 2
    REG sp, 4, 2; REG bp, 5, 2; REG si, 6, 2; REG di, 7, 2
    REG al, 0, 1; REG cl, 1, 1; REG dl, 2, 1; REG bl, 3, 1
    REG spl, 4, 1, RF_REX; REG bpl, 5, 1, RF_REX
    REG sil, 6, 1, RF_REX; REG dil, 7, 1, RF_REX
    REG ah, 4, 1, RF_HI; REG ch, 5, 1, RF_HI
    REG dh, 6, 1, RF_HI; REG bh, 7, 1, RF_HI
    REG rip, 16, 8
    .irp r, 8,9,10,11,12,13,14,15
    REG r\r, \r, 8
    REG r\r\()d, \r, 4
    REG r\r\()w, \r, 2
    REG r\r\()b, \r, 1
    .endr
    .long 0, 0

conds:                                  # three letters and the code
    .macro CC s, n
10: .ascii "\s"
    .org 10b+3, 0
    .byte \n
    .endm
    CC o, 0; CC no, 1; CC b, 2; CC c, 2; CC nae, 2; CC ae, 3; CC nb, 3; CC nc, 3
    CC e, 4; CC z, 4; CC ne, 5; CC nz, 5; CC be, 6; CC na, 6; CC a, 7; CC nbe, 7
    CC s, 8; CC ns, 9; CC p, 10; CC pe, 10; CC np, 11; CC po, 11
    CC l, 12; CC nge, 12; CC ge, 13; CC nl, 13; CC le, 14; CC ng, 14; CC g, 15; CC nle, 15
    .long 0

    .balign 4
handlers:
    .irp h, i_fixed, i_prefix, i_alu, i_mov, i_movabs, i_lea, i_test, i_xchg, i_unary, i_imul, i_shift, i_shld, i_push, i_call, i_jcc, i_loop, i_set, i_cmov, i_ext, i_scan, i_bt, i_bswap, i_xadd, i_int, i_ret, i_string
    .long \h - handlers
    .endr
    .set H, 0
    .irp h, fixed, prefix, alu, mov, movabs, lea, test, xchg, unary, imul, shift, shld, push, call, jcc, loop, set, cmov, ext, scan, bt, bswap, xadd, int, ret, string
    .set H_\h, H
    .set H, H+1
    .endr

    .balign 16
# name[8], handler, takes a size letter, argument, second argument, data[4]
insns:
    .macro I s, h, z, a=0, b=0, d=0
10: .ascii "\s"
    .org 10b+8, 0
    .byte H_\h, \z, \a, \b
    .long \d
    .endm
    I add, alu, 1, 0; I or, alu, 1, 1; I adc, alu, 1, 2; I sbb, alu, 1, 3
    I and, alu, 1, 4; I sub, alu, 1, 5; I xor, alu, 1, 6; I cmp, alu, 1, 7
    I mov, mov, 1; I movabs, movabs, 1; I lea, lea, 1; I test, test, 1
    I xchg, xchg, 1
    I not, unary, 1, 2, 0xf6; I neg, unary, 1, 3, 0xf6; I mul, unary, 1, 4, 0xf6
    I imul, imul, 1, 5, 0xf6; I div, unary, 1, 6, 0xf6; I idiv, unary, 1, 7, 0xf6
    I inc, unary, 1, 0, 0xfe; I dec, unary, 1, 1, 0xfe
    I rol, shift, 1, 0; I ror, shift, 1, 1; I rcl, shift, 1, 2; I rcr, shift, 1, 3
    I shl, shift, 1, 4; I sal, shift, 1, 4; I shr, shift, 1, 5; I sar, shift, 1, 7
    I shld, shld, 1, 0xa4; I shrd, shld, 1, 0xac
    I push, push, 1, 0; I pop, push, 1, 1
    I call, call, 1, 2; I jmp, call, 1, 4
    I loop, loop, 0, 1, 0, 0xe2; I loope, loop, 0, 1, 0, 0xe1
    I loopne, loop, 0, 1, 0, 0xe0; I jrcxz, loop, 0, 1, 0, 0xe3
    I jecxz, loop, 0, 2, 0, 0xe367
    .macro X s, op, from, to, map=1
    I \s, ext, 0, \op, 0, \from | \to<<8 | \map<<16
    .endm
    X movzbw, 0xb6, 1, 2; X movzbl, 0xb6, 1, 4; X movzbq, 0xb6, 1, 8
    X movzwl, 0xb7, 2, 4; X movzwq, 0xb7, 2, 8
    X movsbw, 0xbe, 1, 2; X movsbl, 0xbe, 1, 4; X movsbq, 0xbe, 1, 8
    X movswl, 0xbf, 2, 4; X movswq, 0xbf, 2, 8; X movslq, 0x63, 4, 8, 0
    I bsf, scan, 1, 0xbc; I bsr, scan, 1, 0xbd
    I popcnt, scan, 1, 0xb8, 0, 0xf3; I tzcnt, scan, 1, 0xbc, 0, 0xf3
    I lzcnt, scan, 1, 0xbd, 0, 0xf3
    I bt, bt, 1, 4; I bts, bt, 1, 5; I btr, bt, 1, 6; I btc, bt, 1, 7
    I bswap, bswap, 1
    I xadd, xadd, 1, 0xc0; I cmpxchg, xadd, 1, 0xb0
    I int, int, 0; I ret, ret, 1
    I movs, string, 1, 0xa4; I cmps, string, 1, 0xa6; I stos, string, 1, 0xaa
    I lods, string, 1, 0xac; I scas, string, 1, 0xae
    I rep, prefix, 0, 0xf3; I repe, prefix, 0, 0xf3; I repz, prefix, 0, 0xf3
    I repne, prefix, 0, 0xf2; I repnz, prefix, 0, 0xf2; I lock, prefix, 0, 0xf0
    I syscall, fixed, 0, 2, 0, 0x050f; I nop, fixed, 0, 1, 0, 0x90
    I leave, fixed, 1, 1, 0, 0xc9; I hlt, fixed, 0, 1, 0, 0xf4
    I cltq, fixed, 0, 2, 0, 0x9848; I cdqe, fixed, 0, 2, 0, 0x9848
    I cwtl, fixed, 0, 1, 0, 0x98; I cwde, fixed, 0, 1, 0, 0x98
    I cbtw, fixed, 0, 2, 0, 0x9866; I cwtd, fixed, 0, 2, 0, 0x9966
    I cltd, fixed, 0, 1, 0, 0x99; I cdq, fixed, 0, 1, 0, 0x99
    I cqto, fixed, 0, 2, 0, 0x9948; I cqo, fixed, 0, 2, 0, 0x9948
    I clc, fixed, 0, 1, 0, 0xf8; I stc, fixed, 0, 1, 0, 0xf9
    I cmc, fixed, 0, 1, 0, 0xf5; I cld, fixed, 0, 1, 0, 0xfc
    I std, fixed, 0, 1, 0, 0xfd; I cli, fixed, 0, 1, 0, 0xfa
    I sti, fixed, 0, 1, 0, 0xfb; I int3, fixed, 0, 1, 0, 0xcc
    I ud2, fixed, 0, 2, 0, 0x0b0f; I cpuid, fixed, 0, 2, 0, 0xa20f
    I rdtsc, fixed, 0, 2, 0, 0x310f; I pause, fixed, 0, 2, 0, 0x90f3
    I pushf, fixed, 1, 1, 0, 0x9c; I popf, fixed, 1, 1, 0, 0x9d
    I lahf, fixed, 0, 1, 0, 0x9f; I sahf, fixed, 0, 1, 0, 0x9e
    I mfence, fixed, 0, 3, 0, 0xf0ae0f; I lfence, fixed, 0, 3, 0, 0xe8ae0f
    I sfence, fixed, 0, 3, 0, 0xf8ae0f
    .quad 0, 0
fam_j:    .quad 0
    .byte H_jcc, 0, 0, 0
    .long 0
fam_set:  .quad 0
    .byte H_set, 1, 0, 0
    .long 0
fam_cmov: .quad 0
    .byte H_cmov, 1, 0, 0
    .long 0

builtins:                               # constants of the system interface
    .macro DEF names:vararg
    .irp n, \names
    .byte 11f-10f
10: .ascii "\n"
11: .long \n
    .endr
    .endm
    DEF SYS_EXIT, SYS_READ, SYS_WRITE, SYS_OPEN, SYS_CLOSE, SYS_SPAWN, SYS_WAIT
    DEF SYS_GETPID, SYS_YIELD, SYS_SLEEP, SYS_ALLOC, SYS_RANDOM, SYS_TIME
    DEF SYS_UPTIME, SYS_READDIR, SYS_STAT, SYS_UNLINK, SYS_MKDIR, SYS_RENAME
    DEF SYS_CHDIR, SYS_GETCWD, SYS_PIPE, SYS_KILL, SYS_TTYMODE, SYS_SETUID
    DEF SYS_GETUID, SYS_PLEDGE, SYS_PROCLIST, SYS_SYSINFO, SYS_KLOG, SYS_POWER
    DEF SYS_PCIINFO, SYS_CHMOD, SYS_CHOWN, SYS_SEEK, SYS_SHIELD, SYS_UDP_OPEN
    DEF SYS_SENDTO, SYS_RECVFROM, SYS_CONNECT, SYS_LISTEN, SYS_ACCEPT, SYS_PING
    DEF SYS_NETCFG, SYS_FW, SYS_SNIFF, SYS_SHUTDOWN, SYS_DEBUG
    DEF SP_BG, SP_TRACE, SP_QUIET, SP_DEBUG, DB_WAIT, DB_GETREGS, DB_SETREGS
    DEF DB_READ, DB_WRITE, DB_RUN, DB_STEP, DB_BREAK
    DEF O_WRITE, O_CREATE, O_TRUNC, O_APPEND, O_PRIVATE
    DEF CAP_READ, CAP_WRITE, CAP_NET, CAP_SPAWN, CAP_ADMIN, CAP_RAW, CAP_ALL
    .byte 0

example:
    .ascii "# hello.s - assemble and run:  asm hello.s && ./hello Monolith\n"
    .ascii "#\n"
    .ascii "# A program starts at _start with argc in %rdi and argv in %rsi.\n"
    .ascii "# System calls: number in %rax, arguments in %rdi %rsi %rdx %r10 %r8,\n"
    .ascii "# result in %rax (negative: error); %rcx and %r11 are overwritten.\n"
    .ascii "# Programs are loaded at a random address: use NAME(%rip) for data.\n"
    .ascii ".text\n"
    .ascii ".globl _start\n"
    .ascii "_start:\n"
    .ascii "    mov %rsi, %rbx              # argv\n"
    .ascii "    lea hello(%rip), %rdi\n"
    .ascii "    call print\n"
    .ascii "    mov 8(%rbx), %rdi           # first argument, if there is one\n"
    .ascii "    test %rdi, %rdi\n"
    .ascii "    jnz 1f\n"
    .ascii "    lea world(%rip), %rdi\n"
    .ascii "1:  call print\n"
    .ascii "    lea end(%rip), %rdi\n"
    .ascii "    call print\n"
    .ascii "    mov $SYS_EXIT, %eax\n"
    .ascii "    xor %edi, %edi\n"
    .ascii "    syscall\n"
    .ascii "\n"
    .ascii "# print(%rdi string): write it to standard output\n"
    .ascii "print:\n"
    .ascii "    mov %rdi, %rsi\n"
    .ascii "    xor %edx, %edx\n"
    .ascii "1:  cmpb $0, (%rsi,%rdx)        # length\n"
    .ascii "    je 2f\n"
    .ascii "    inc %edx\n"
    .ascii "    jmp 1b\n"
    .ascii "2:  mov $1, %edi\n"
    .ascii "    mov $SYS_WRITE, %eax\n"
    .ascii "    syscall\n"
    .ascii "    ret\n"
    .ascii "\n"
    .ascii ".section .rodata\n"
    .ascii "hello: .asciz \"Hello, \"\n"
    .ascii "world: .asciz \"world\"\n"
    .ascii "end:   .asciz \"!\\n\"\n"
    .byte 0
