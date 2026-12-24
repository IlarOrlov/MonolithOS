# diff FILE1 FILE2 - show in which lines two files differ, in unified format.
# Exit status 0 when they are equal, 1 when they differ, 2 on trouble.
#
# The shortest list of changes is found with Myers' algorithm: for d = 0, 1, 2
# ... how far do d deletions and insertions get on each diagonal of the grid
# FILE1 x FILE2, when equal lines are free?  The state before each round is
# kept, to find the way back.
.include "user.inc"

.set DMAX, 3500                         # changes; beyond that, all is replaced
.set CONTEXT, 3
.set CHUNK, 1<<20                       # room for these states at a time
.set OUTSIZE, 32768

.set D_NAME, 0                          # a file
.set D_COUNT, 8                         # lines
.set D_TAB, 16
.set D_MARK, 24                         # a byte per line: 1 when it is changed
.set D_SIZEOF, 32
.set L_START, 0                         # a line, with its newline
.set L_LEN, 8
.set L_HASH, 16
.set L_SHIFT, 5

BSS old, D_SIZEOF
BSS new, D_SIZEOF
BSS binary, 8
BSS reach, (2*DMAX+5)*4                 # how far diagonal k gets, from the middle
BSS rows, (DMAX+1)*8                    # these, before round d
BSS chunk, 8
BSS chunk_left, 8
BSS f_tty, 8
BSS obuf, OUTSIZE
BSS olen, 8
BSS num, 96

FN main
    ENTER
    cmp $3, %rdi
    jne .Lusage
    mov %rsi, %rbx
    mov $1, %edi
    call isatty
    mov %eax, f_tty(%rip)
    mov 8(%rbx), %rsi
    lea old(%rip), %rdi
    call load
    mov 16(%rbx), %rsi
    lea new(%rip), %rdi
    call load
    call compare
    mov %eax, %ebx                      # different?
    test %eax, %eax
    jz 9f
    cmpb $0, binary(%rip)
    jne 8f
    call show
    call flush
    jmp 9f
8:  mov old+D_NAME(%rip), %rsi
    mov new+D_NAME(%rip), %rdx
    PRINTF "Binary files %s and %s differ\n"
9:  mov %ebx, %eax
    LEAVE
    ret
.Lusage:
    STR %rdi, "usage: diff FILE1 FILE2\n"
    call eprintf
    jmp trouble

no_memory:
    STR %rdi, "diff: out of memory\n"
    call eprintf
trouble:
    mov $2, %edi
    SYS EXIT

get_mem:                                # rdi bytes -> rax
    inc %rdi
    SYS ALLOC
    test %rax, %rax
    js no_memory
    ret

# load(rdi file record, rsi name)
load:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi, %rbx
    mov %rsi, D_NAME(%rbx)
    mov %rsi, %rdi
    call slurp
    test %rax, %rax
    js 9f
    mov %rax, %r12                      # text
    lea (%rax,%rdx), %r13               # its end
    xor %r14d, %r14d                    # lines
    mov %r12, %rdi
1:  cmp %r13, %rdi
    jae 4f
2:  mov (%rdi), %al
    inc %rdi
    test %al, %al
    jnz 3f
    movb $1, binary(%rip)
3:  cmp $10, %al
    je 31f
    cmp %r13, %rdi
    jb 2b
31: inc %r14
    jmp 1b
4:  mov %r14, D_COUNT(%rbx)
    mov %r14, %rdi
    call get_mem
    mov %rax, D_MARK(%rbx)
    mov %r14, %rdi
    shl $L_SHIFT, %rdi
    call get_mem
    mov %rax, D_TAB(%rbx)
    movabs $0x100000001b3, %r9          # FNV-1a
5:  cmp %r13, %r12
    jae 8f
    mov %r12, L_START(%rax)
    movabs $0xcbf29ce484222325, %r8
6:  movzbl (%r12), %ecx
    inc %r12
    xor %rcx, %r8
    imul %r9, %r8
    cmp $10, %cl
    je 7f
    cmp %r13, %r12
    jb 6b
7:  mov %r8, L_HASH(%rax)
    mov %r12, %rcx
    sub L_START(%rax), %rcx
    mov %rcx, L_LEN(%rax)
    add $1<<L_SHIFT, %rax
    jmp 5b
8:  pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
9:  mov D_NAME(%rbx), %rdi
    mov %rax, %rsi
    call perr
    jmp trouble

# same(rsi, rdi two lines) -> ZF; changes rcx, rsi and rdi only
same:
    mov L_HASH(%rsi), %rcx
    cmp L_HASH(%rdi), %rcx
    jne 1f
    mov L_LEN(%rsi), %rcx
    cmp L_LEN(%rdi), %rcx
    jne 1f
    mov L_START(%rsi), %rsi
    mov L_START(%rdi), %rdi
    repe cmpsb
1:  ret

# compare() -> eax 1 when there are changes, which are then marked
compare:
    ENTER
    mov old+D_TAB(%rip), %r12           # the first lines in question
    mov new+D_TAB(%rip), %r13
    mov old+D_COUNT(%rip), %r14         # how many
    mov new+D_COUNT(%rip), %r15
1:  test %r14, %r14                     # what is equal at the start ...
    jz 3f
    test %r15, %r15
    jz 3f
    mov %r12, %rsi
    mov %r13, %rdi
    call same
    jne 2f
    add $1<<L_SHIFT, %r12
    add $1<<L_SHIFT, %r13
    dec %r14
    dec %r15
    jmp 1b
2:  test %r14, %r14                     # ... and at the end is not part of it
    jz 3f
    test %r15, %r15
    jz 3f
    mov %r14, %rsi
    dec %rsi
    shl $L_SHIFT, %rsi
    add %r12, %rsi
    mov %r15, %rdi
    dec %rdi
    shl $L_SHIFT, %rdi
    add %r13, %rdi
    call same
    jne 3f
    dec %r14
    dec %r15
    jmp 2b
3:  xor %eax, %eax
    mov %r14, %rcx
    or %r15, %rcx
    jz 9f
    test %r14, %r14                     # only new lines, or only old ones
    jz 7f
    test %r15, %r15
    jz 7f

    lea reach+(DMAX+2)*4(%rip), %rbx
    xor %ebp, %ebp                      # d
.Lround:
    cmp $DMAX, %ebp
    ja 7f
    lea 12(,%rbp,8), %edi               # keep diagonals -d-1 .. d+1
    call get_row
    jc 7f
    lea rows(%rip), %rcx
    lea 4(%rax,%rbp,4), %rdx            # its middle
    mov %rdx, (%rcx,%rbp,8)
    mov %rax, %rdi
    mov %rbp, %rsi
    not %rsi                            # -d-1
    lea (%rbx,%rsi,4), %rsi
    lea 3(%rbp,%rbp), %ecx
    rep movsl
    mov %rbp, %r8
    neg %r8                             # diagonal k
.Ldiagonal:
    movslq 4(%rbx,%r8,4), %rax          # one more line of the new file ...
    mov %rbp, %rcx
    neg %rcx
    cmp %rcx, %r8
    je 4f
    movslq -4(%rbx,%r8,4), %rdx         # ... or one less of the old one
    cmp %rbp, %r8
    je 31f
    cmp %rax, %rdx
    jl 4f
31: lea 1(%rdx), %rax
4:  mov %rax, %r9
    sub %r8, %r9                        # rax, r9: position in both
5:  cmp %r14, %rax
    jge 6f
    cmp %r15, %r9
    jge 6f
    mov %rax, %rsi
    shl $L_SHIFT, %rsi
    add %r12, %rsi
    mov %r9, %rdi
    shl $L_SHIFT, %rdi
    add %r13, %rdi
    call same
    jne 6f
    inc %rax
    inc %r9
    jmp 5b
6:  mov %eax, (%rbx,%r8,4)
    cmp %r14, %rax
    jl 61f
    cmp %r15, %r9
    jge .Lback
61: add $2, %r8
    cmp %rbp, %r8
    jle .Ldiagonal
    inc %ebp
    jmp .Lround

.Lback:                                 # from the end back to the start
    mov %r14, %rax
    mov %r15, %r9
    call marks                          # rsi, rdi: marks of the first lines
1:  lea rows(%rip), %rcx
    mov (%rcx,%rbp,8), %rbx
    mov %rax, %r8
    sub %r9, %r8
    movslq 4(%rbx,%r8,4), %rax
    test %ebp, %ebp
    jz 8f
    mov %rbp, %rcx
    neg %rcx
    cmp %rcx, %r8
    je 3f
    movslq -4(%rbx,%r8,4), %rdx
    cmp %rbp, %r8
    je 2f
    cmp %rax, %rdx
    jl 3f
2:  mov %rdx, %rax                      # deleted
    lea -1(%r8), %r9
    neg %r9
    add %rax, %r9
    movb $1, (%rsi,%rax)
    jmp 4f
3:  lea 1(%r8), %r9                     # inserted
    neg %r9
    add %rax, %r9
    movb $1, (%rdi,%r9)
4:  dec %ebp
    jmp 1b

7:  call marks                          # all of it is different
    mov %rdi, %rdx
    mov %rsi, %rdi
    mov $1, %al
    mov %r14, %rcx
    rep stosb
    mov %rdx, %rdi
    mov %r15, %rcx
    rep stosb
8:  mov $1, %eax
9:  LEAVE
    ret

marks:                                  # r12, r13 lines -> rsi, rdi their marks
    mov %r12, %rsi
    sub old+D_TAB(%rip), %rsi
    shr $L_SHIFT, %rsi
    add old+D_MARK(%rip), %rsi
    mov %r13, %rdi
    sub new+D_TAB(%rip), %rdi
    shr $L_SHIFT, %rdi
    add new+D_MARK(%rip), %rdi
    ret

get_row:                                # edi bytes -> rax, CF: out of memory
    mov chunk_left(%rip), %rax
    sub %rdi, %rax
    jae 1f
    push %rdi
    mov $CHUNK, %edi
    SYS ALLOC
    pop %rdi
    test %rax, %rax
    js 2f
    mov %rax, chunk(%rip)
    mov $CHUNK, %eax
    sub %rdi, %rax
1:  mov %rax, chunk_left(%rip)
    mov chunk(%rip), %rax
    add %rax, %rdi
    mov %rdi, chunk(%rip)
    clc
    ret
2:  stc
    ret

# show(): the marked lines with some context.  r12, r13 position in the old and
# new file, r14, r15 end of the present hunk
show:
    ENTER
    STR %rdi, "--- "
    mov old+D_NAME(%rip), %rsi
    call heading
    STR %rdi, "+++ "
    mov new+D_NAME(%rip), %rsi
    call heading
    xor %r12d, %r12d
    xor %r13d, %r13d
    xor %ebx, %ebx                      # where the last hunk ended
1:  call changed                        # to the next change
    jc 2f
    jz 9f
    inc %r12
    inc %r13
    jmp 1b
2:  mov %r12, %r14
    mov %r13, %r15
    mov %r12, %rax                      # context before it
    sub %rbx, %rax
    mov $CONTEXT, %ecx
    cmp %rcx, %rax
    cmova %rcx, %rax
    sub %rax, %r12
    sub %rax, %r13
3:  xchg %r12, %r14                     # behind the change
    xchg %r13, %r15
4:  mov old+D_MARK(%rip), %rax
    cmp old+D_COUNT(%rip), %r12
    jae 5f
    cmpb $0, (%rax,%r12)
    je 5f
    inc %r12
    jmp 4b
5:  mov new+D_MARK(%rip), %rax
    cmp new+D_COUNT(%rip), %r13
    jae 6f
    cmpb $0, (%rax,%r13)
    je 6f
    inc %r13
    jmp 5b
6:  xor %ebp, %ebp                      # equal lines up to the next one
7:  call changed
    jc 71f
    jz 8f
    inc %r12
    inc %r13
    inc %ebp
    cmp $2*CONTEXT, %ebp
    jbe 7b
    jmp 8f
71: xchg %r12, %r14                     # it is near: same hunk
    xchg %r13, %r15
    jmp 3b
8:  mov %ebp, %eax                      # context behind it
    sub $CONTEXT, %eax
    jbe 81f
    sub %rax, %r12
    sub %rax, %r13
81: xchg %r12, %r14
    xchg %r13, %r15
    call hunk
    mov %r12, %rbx
    jmp 1b
9:  LEAVE
    ret

# changed() -> CF when the line at r12 or r13 is marked; ZF at the end of both
changed:
    mov old+D_MARK(%rip), %rax
    cmp old+D_COUNT(%rip), %r12
    jae 1f
    cmpb $1, (%rax,%r12)
    je 3f
1:  mov new+D_MARK(%rip), %rax
    cmp new+D_COUNT(%rip), %r13
    jae 2f
    cmpb $1, (%rax,%r13)
    je 3f
    or $1, %eax                         # neither CF nor ZF
    ret
2:  cmp old+D_COUNT(%rip), %r12
    jae 4f
    or $1, %eax
    ret
3:  stc
    ret
4:  xor %eax, %eax
    ret

heading:                                # rdi start, rsi name
    push %rsi
    mov %rdi, %rsi
    mov $4, %edx
    call emit
    pop %rsi
    push %rsi
    mov %rsi, %rdi
    call strlen
    mov %rax, %rdx
    pop %rsi
    call emit
newline:
    STR %rsi, "\n"
    mov $1, %edx
    jmp emit

# hunk(): old lines r12 .. r14, new lines r13 .. r15; moves r12 and r13 there
hunk:
    STR %rdi, "\033[36m"
    call colour
    mov %r12, %rcx
    mov %r14, %r8
    mov $'-', %edi
    STR %rdx, "@@ %c%u"
    call range
    mov %r13, %rcx
    mov %r15, %r8
    mov $'+', %edi
    STR %rdx, " %c%u"
    call range
    STR %rsi, " @@"
    mov $3, %edx
    call emit
    call plain
    call newline
1:  mov old+D_MARK(%rip), %rax          # deleted lines, then the new ones
    cmp %r14, %r12
    jae 2f
    cmpb $0, (%rax,%r12)
    je 2f
    STR %rdi, "\033[31m"
    mov $'-', %esi
    mov %r12, %rdx
    mov old+D_TAB(%rip), %rcx
    call line
    inc %r12
    jmp 1b
2:  mov new+D_MARK(%rip), %rax
    cmp %r15, %r13
    jae 3f
    cmpb $0, (%rax,%r13)
    je 3f
    STR %rdi, "\033[32m"
    mov $'+', %esi
    mov %r13, %rdx
    mov new+D_TAB(%rip), %rcx
    call line
    inc %r13
    jmp 2b
3:  cmp %r14, %r12
    jae 4f
    STR %rdi, ""
    mov $' ', %esi
    mov %r12, %rdx
    mov old+D_TAB(%rip), %rcx
    call line
    inc %r12
    inc %r13
    jmp 1b
4:  ret

range:                                  # rdx format, edi sign, rcx .. r8
    push %rbx
    mov %r8, %rbx
    sub %rcx, %rbx                      # lines
    lea 1(%rcx), %r8                    # none: the number of the one before
    test %rbx, %rbx
    cmovz %rcx, %r8
    mov %edi, %ecx
    lea num(%rip), %rdi
    mov $96, %esi
    call sprintf
    lea num(%rip), %rsi
    mov %rax, %rdx
    call emit
    cmp $1, %rbx
    je 1f
    lea num(%rip), %rdi
    mov $96, %esi
    STR %rdx, ",%u"
    mov %rbx, %rcx
    call sprintf
    lea num(%rip), %rsi
    mov %rax, %rdx
    call emit
1:  pop %rbx
    ret

line:                                   # rdi colour, sil sign, rdx number, rcx table
    push %rbx
    push %rbp
    shl $L_SHIFT, %rdx
    lea (%rcx,%rdx), %rbx
    movb %sil, num(%rip)
    movb $0, num+1(%rip)
    call colour
    lea num(%rip), %rsi
    mov $1, %edx
    call emit
    mov L_START(%rbx), %rsi
    mov L_LEN(%rbx), %rdx
    xor %ebp, %ebp
    cmpb $10, -1(%rsi,%rdx)
    jne 1f
    dec %rdx                            # the colour ends before the newline
    inc %ebp
1:  call emit
    call plain
    call newline
    test %ebp, %ebp
    jnz 2f
    STR %rsi, "\\ No newline at end of file\n"
    mov $28, %edx
    call emit
2:  pop %rbp
    pop %rbx
    ret

plain:
    STR %rdi, "\033[0m"
colour:                                 # rdi sequence, on a terminal only
    cmpl $0, f_tty(%rip)
    je 1f
    push %rdi
    call strlen
    mov %rax, %rdx
    pop %rsi
    jmp emit
1:  ret

emit:                                   # rsi text, rdx length
    mov olen(%rip), %rax
    lea (%rax,%rdx), %rcx
    cmp $OUTSIZE, %rcx
    jbe 1f
    push %rsi
    push %rdx
    call flush
    pop %rdx
    pop %rsi
    xor %eax, %eax
    cmp $OUTSIZE, %rdx
    ja out                              # a very long line
1:  lea obuf(%rip), %rdi
    add %rax, %rdi
    mov %rdx, %rcx
    rep movsb
    add %rdx, olen(%rip)
    ret
flush:
    lea obuf(%rip), %rsi
    mov olen(%rip), %rdx
    movq $0, olen(%rip)
    jmp out
