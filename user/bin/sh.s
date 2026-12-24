# sh - the Monolith shell.
#
#   words        'literal'  "with $VAR"  \x escapes  * and ? globs  ~
#   variables    NAME=value  $NAME ${NAME} $? $# $1..$9 (never re-split)
#   output       $(command) is replaced by what it prints, a word per line,
#                or by all of it inside "..."
#   conditions   [ A = B ]  [ N -lt M ]  [ -f FILE ]  ! command
#   pipelines    a | b   < in   > out   >> append   2> errors   2>&1   &
#   lists        a ; b    a && b    a || b    time cmd    # comment
#   blocks       if CMD; ...; else; ...; end    while CMD; ...; end
#                for NAME in WORDS; ...; end    (";" or a new line)
.include "user.inc"

.set MAXWORDS, 1024                      # a list for "for" can be longer than
.set STG_ARGC, (MAXWORDS+1)*8           # what a program accepts
.set STG_IN, STG_ARGC+8
.set STG_OUT, STG_ARGC+16
.set STG_APP, STG_ARGC+24
.set STG_ERR, STG_ARGC+32
.set STG_SIZE, STG_ARGC+40
.set MAXSTAGE, 8
.set ARENA, 16384
.set NVAR, 64
.set VARSZ, 1024
.set MAXDEPTH, 12
.set FORSZ, 8192
.set VNAME, 32
.set LINESZ, 512
.set SCRIPTSZ, 8192

.set TK_END, 0
.set TK_WORD, 1
.set TK_PIPE, 2
.set TK_OUT, 3
.set TK_APP, 4
.set TK_IN, 5
.set TK_BG, 6
.set TK_AND, 7
.set TK_OR, 8
.set TK_SEMI, 9
.set TK_ERR, 10
.set TK_WITH, 11                        # 2>&1

.set M_STAR, 1                          # bytes with a meaning inside words
.set M_ANY, 2
.set M_BREAK, 3                         # end of a line of $(...)
.set M_NONE, 4                          # $(...) without output
.set ERR_LONG, 2                        # parse_err; 1 is a syntax error
.set ERR_INTR, 3

BSS stages, MAXSTAGE*STG_SIZE
BSS oldpwd, 256
BSS newpwd, 256
BSS nstage, 8
BSS tp, 8                               # tokenizer position
BSS arena, ARENA
BSS arena_p, 8
BSS tok_glob, 8
BSS sub_ran, 8                          # did the line contain one?
BSS tok_sub, 8                          # output of $(...) in this word?
BSS subst_args, 8192
BSS for_words, MAXDEPTH*FORSZ
BSS tok_word, 8
BSS parse_err, 8
BSS status, 8
BSS quit, 8
BSS depth, 8
BSS pids, MAXSTAGE*8
BSS npid, 8
BSS late, MAXSTAGE*16                  # built-ins of a pipeline: stage, output
BSS nlate, 8
BSS vars, NVAR*VARSZ
BSS pos_argc, 8
BSS pos_argv, 8
BSS pathbuf, 512
BSS linebuf, LINESZ
BSS script, SCRIPTSZ
BSS prompt, 512
BSS prompt_cols, 8
BSS cwd, 256
BSS home, 128
BSS uid, 8
BSS dent, DE_SIZEOF
BSS numbuf, 32
BSS c_word, 256
BSS c_common, 64

FN main
    push %rbx
    push %r12
    mov %rdi, %rbx
    mov %rsi, %r12
    SYS GETUID
    shr $32, %rax
    mov %eax, uid(%rip)
    mov %eax, %edi
    call user_by_uid
    push %rax
    STR %rdi, "USER"
    mov %rax, %rsi
    call set_var
    pop %rdi
    lea home(%rip), %rsi
    mov $128, %edx
    call home_by_name
    jnc 1f
    movw $'/', home(%rip)
1:  STR %rdi, "HOME"
    lea home(%rip), %rsi
    call set_var
    cmp $2, %rbx
    jb 3f
    mov 8(%r12), %rdi
    STR %rsi, "-c"
    call streq
    jne 2f
    mov 16(%r12), %rdi                  # sh -c "commands"
    test %rdi, %rdi
    jz 3f
    push %rdi
    add $24, %r12                       # NAME=value ... -- $1 $2 ...
    lea -3(%rbx), %rbx
1:  dec %rbx
    js 14f
    mov (%r12), %rdi
    add $8, %r12
    cmpw $0x2d2d, (%rdi)
    jne 13f
    cmpb $0, 2(%rdi)
    je 12f
13: call is_assignment
    test %rax, %rax
    jz 1b
    movb $0, (%rax)
    lea 1(%rax), %rsi
    mov -8(%r12), %rdi
    call set_var
    jmp 1b
12: mov %rbx, pos_argc(%rip)
    lea -8(%r12), %rax
    mov %rax, pos_argv(%rip)
14: pop %rdi
    push %rdi
    call strlen
    pop %rdi
    lea (%rdi,%rax), %rsi
    call run_source
    jmp 9f
2:  lea -2(%rbx), %rax                  # sh script args...
    mov %rax, pos_argc(%rip)
    lea 8(%r12), %rax
    mov %rax, pos_argv(%rip)
    mov 8(%r12), %rdi
    call slurp
    test %rax, %rax
    js 8f
    mov %rax, %rdi
    lea (%rax,%rdx), %rsi
    call run_source
    jmp 9f
3:  xor %edi, %edi
    call isatty
    test %eax, %eax
    jz 4f
    call interactive
    jmp 9f
4:  xor %edi, %edi                      # commands from a pipe
    call slurp
    test %rax, %rax
    js 8f
    mov %rax, %rdi
    lea (%rax,%rdx), %rsi
    call run_source
    jmp 9f
8:  mov 8(%r12), %rdi
    mov %rax, %rsi
    call perr
    movl $127, status(%rip)
9:  mov status(%rip), %eax
    pop %r12
    pop %rbx
    ret

# --- interactive loop --------------------------------------------------------

interactive:
    push %rbx
    push %r12
    mov $1, %edi
    SYS SHIELD
    lea complete(%rip), %rax
    mov %rax, rl_complete(%rip)
1:  call reap
    call make_prompt
    lea prompt(%rip), %rdi
    mov prompt_cols(%rip), %rsi
    lea linebuf(%rip), %rdx
    mov $LINESZ, %ecx
    call readline
    cmp $-2, %rax
    je 5f
    test %rax, %rax
    js 8f
    lea linebuf(%rip), %rdi
    call rl_history_add
    lea script(%rip), %r12              # collect a block until its "end"
    xor %ebx, %ebx
2:  lea linebuf(%rip), %rdi
    call strlen
    lea linebuf(%rip), %rdi
    lea (%rdi,%rax), %rsi
    call split_lines
    add %eax, %ebx
    lea linebuf(%rip), %rdi
    call strlen
    lea script+SCRIPTSZ-LINESZ(%rip), %rcx
    cmp %rcx, %r12
    jae 6f
    mov %r12, %rdi
    lea linebuf(%rip), %rsi
    mov %rax, %rcx
    rep movsb
    movb $10, (%rdi)
    lea 1(%rdi), %r12
    test %ebx, %ebx
    jle 3f
    STR %rdi, "... "
    mov $4, %esi
    lea linebuf(%rip), %rdx
    mov $LINESZ, %ecx
    call readline
    test %rax, %rax
    js 5f
    lea linebuf(%rip), %rdi
    call rl_history_add
    jmp 2b
3:  mov $3, %edi                        # forget an old ^C
    SYS TTYMODE
    lea script(%rip), %rdi
    mov %r12, %rsi
    call run_text
    cmpb $0, quit(%rip)
    je 1b
    jmp 9f
5:  movl $130, status(%rip)
    jmp 1b
6:  PRINT "sh: block too long\n"
    jmp 1b
8:  PRINT "exit\n"
9:  pop %r12
    pop %rbx
    ret

reap:                                   # collect finished background jobs
    sub $8, %rsp
1:  mov $-1, %rdi
    mov %rsp, %rsi
    mov $1, %edx
    SYS WAIT
    test %rax, %rax
    jle 2f
    mov %eax, %esi
    mov (%rsp), %edx
    PRINTF "[%u] done, status %u\n"
    jmp 1b
2:  add $8, %rsp
    ret

make_prompt:
    push %rbx
    push %r12
    sub $8, %rsp
    lea cwd(%rip), %rdi
    mov $256, %esi
    SYS GETCWD
    lea cwd(%rip), %rbx
    lea home(%rip), %rdi                # abbreviate the home directory
    call strlen
    cmp $1, %rax
    jbe 3f
    mov %rax, %rcx
    lea home(%rip), %rsi
    mov %rbx, %rdi
    repe cmpsb
    jne 3f
    cmpb $0, (%rdi)
    je 1f
    cmpb $'/', (%rdi)
    jne 3f
1:  lea -1(%rdi), %rbx
    movb $'~', (%rbx)
3:  mov %rbx, %rdi
    call strlen
    cmp $30, %rax                       # keep long paths to 30 columns
    jbe 4f
    lea -30(%rbx,%rax), %rbx
    movw $0x2e2e, (%rbx)
    mov $30, %eax
4:  mov %rax, %r12
    STR %rdi, "USER"
    call get_var
    mov %rax, %rcx
    mov %rax, %rdi
    push %rcx
    call strlen
    lea 12(%r12,%rax), %rax             # user@monolith:path$_
    mov %rax, prompt_cols(%rip)
    pop %r8
    mov $32, %ecx
    mov $'$', %eax
    cmpl $0, uid(%rip)
    jne 5f
    mov $31, %ecx
    mov $'#', %eax
5:  mov %rbx, %r9
    push %rax
    lea prompt(%rip), %rdi
    mov $440, %esi
    STR %rdx, "\033[1;%um%s@monolith\033[0m:\033[1;34m%s\033[0m"
    call sprintf
    pop %rcx
    lea prompt(%rip), %rdi
    add %rax, %rdi
    mov %cl, (%rdi)
    movw $' ', 1(%rdi)
    add $8, %rsp
    pop %r12
    pop %rbx
    ret

# --- blocks ------------------------------------------------------------------

# first_word(rdi line) -> rdi first word, rcx its length, rdx rest of line
first_word:
1:  cmpb $' ', (%rdi)
    je 11f
    cmpb $9, (%rdi)
    jne 2f
11: inc %rdi
    jmp 1b
2:  xor %ecx, %ecx
3:  mov (%rdi,%rcx), %al
    cmp $' ', %al
    jbe 4f
    inc %rcx
    jmp 3b
4:  lea (%rdi,%rcx), %rdx
    ret

# word_is(rdi word, rcx length, rsi literal): ZF; preserves rdi rcx rdx
word_is:
    push %rcx
    push %rdi
1:  movzbl (%rsi), %eax
    test %rcx, %rcx
    jz 2f
    cmp (%rdi), %al
    jne 3f
    inc %rsi
    inc %rdi
    dec %rcx
    jmp 1b
2:  test %al, %al
3:  pop %rdi
    pop %rcx
    ret

# block_word(rdi line) -> eax nesting change: +1 if/while/for, -1 end
block_word:
    call first_word
    STR %rsi, "end"
    call word_is
    mov $-1, %eax
    je 9f
    STR %rsi, "if"
    call word_is
    je 8f
    STR %rsi, "while"
    call word_is
    je 8f
    STR %rsi, "for"
    call word_is
    je 8f
    xor %eax, %eax
9:  ret
8:  mov $1, %eax
    ret

# split_lines(rdi start, rsi end) -> eax nesting change of the whole text.
# A ";" outside quotes and comments, and the blank after a "&", become line
# breaks, which makes "for f in *.s; asm $f; end" the same as the three lines.
split_lines:
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    mov %rdi, %rbx
    mov %rsi, %r12
    xor %ebp, %ebp                      # nesting
    mov %rbx, %r14                      # start of the current line
    xor %r13d, %r13d                    # open quote
1:  cmp %r12, %rbx
    jae 7f
    mov (%rbx), %al
    cmp $10, %al
    je 6f
    cmpw $'$'|'('<<8, (%rbx)            # $(...) has lines of its own
    jne 12f
    cmp $'\'', %r13d
    je 12f
    lea 2(%rbx), %rdi
    call subst_end
    test %rax, %rax
    jz 5f
    mov %rax, %rbx
    jmp 5f
12: test %r13d, %r13d
    jz 2f
    cmp %r13b, %al                      # inside quotes: only their end counts
    jne 3f
    xor %r13d, %r13d
    jmp 5f
2:  cmp $'\'', %al
    je 21f
    cmp $'"', %al
    jne 22f
21: movzbl %al, %r13d
    jmp 5f
22: cmp $';', %al
    je 6f
    cmp $'&', %al                       # so does the blank after "job &"
    jne 23f
    lea 1(%rbx), %rax
    cmp %r12, %rax
    jae 5f
    cmpb $' ', (%rax)
    ja 24f                              # "&&", or part of "2>&1"
    mov %rax, %rbx
    jmp 6f
24: cmpb $'&', (%rax)
    jne 5f
    mov %rax, %rbx
    jmp 5f
23: cmp $'#', %al
    jne 3f
    cmp %r14, %rbx                      # a comment starts a word
    je 4f
    cmpb $' ', -1(%rbx)
    jne 5f
4:  inc %rbx                            # skip it
    cmp %r12, %rbx
    jae 7f
    cmpb $10, (%rbx)
    jne 4b
    jmp 6f
3:  cmp $'\\', %al
    jne 5f
    cmp $'\'', %r13b
    je 5f
    lea 1(%rbx), %rax
    cmp %r12, %rax
    jae 5f
    cmpb $10, 1(%rbx)
    je 5f
    inc %rbx
5:  inc %rbx
    jmp 1b
6:  movb $10, (%rbx)
    xor %r13d, %r13d
    mov %r14, %rdi
    call block_word
    add %eax, %ebp
    inc %rbx
    mov %rbx, %r14
    jmp 1b
7:  cmp %r12, %r14
    jae 8f
    mov %r14, %rdi
    call block_word
    add %eax, %ebp
8:  mov %ebp, %eax
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# subst_end(rdi text after "$(") -> rax the matching ")", 0 when there is none
subst_end:
    mov $1, %ecx                        # open parentheses
    xor %edx, %edx                      # open quote
1:  movzbl (%rdi), %eax
    test %al, %al
    jz 8f
    cmp $10, %al
    je 8f
    cmp $'\\', %al
    jne 2f
    cmp $'\'', %edx
    je 7f
    cmpb $0, 1(%rdi)
    je 8f
    inc %rdi
    jmp 7f
2:  test %edx, %edx
    jz 3f
    cmp %edx, %eax
    jne 7f
    xor %edx, %edx
    jmp 7f
3:  cmp $'\'', %al
    je 4f
    cmp $'"', %al
    jne 5f
4:  mov %eax, %edx
    jmp 7f
5:  cmp $'(', %al
    jne 6f
    inc %ecx
6:  cmp $')', %al
    jne 7f
    dec %ecx
    jz 9f
7:  inc %rdi
    jmp 1b
8:  xor %eax, %eax
    ret
9:  mov %rdi, %rax
    ret

run_source:                             # run_text() for text as it was typed
    push %rdi
    push %rsi
    call split_lines
    pop %rsi
    pop %rdi
    jmp run_text

# take_line(rdi text, rsi end, rdx buffer[LINESZ]) -> rax next line
take_line:
    mov $LINESZ-1, %ecx
1:  cmp %rsi, %rdi
    jae 3f
    mov (%rdi), %al
    inc %rdi
    cmp $10, %al
    je 3f
    cmp $13, %al
    je 1b
    test %ecx, %ecx
    jz 1b
    mov %al, (%rdx)
    inc %rdx
    dec %ecx
    jmp 1b
3:  movb $0, (%rdx)
    mov %rdi, %rax
    ret

# run_text(rdi start, rsi end): execute lines, handling blocks recursively
.set RT_LINE, 0
.set RT_ELSE, LINESZ
.set RT_END, LINESZ+8
.set RT_NEXT, LINESZ+16
.set RT_BODY, LINESZ+24
.set RT_ARG, LINESZ+32
.set RT_WORDS, LINESZ+40                # scratch line
.set RT_LIST, LINESZ+40+LINESZ          # words of a "for", and their limit
.set RT_SIZE, LINESZ+40+LINESZ+16
FN run_text
    ENTER
    sub $RT_SIZE, %rsp
    mov %rdi, %r12
    mov %rsi, %r13
    incl depth(%rip)
    cmpl $MAXDEPTH, depth(%rip)
    ja .Lrt_deep
.Lrt_next:
    cmpb $0, quit(%rip)
    jne .Lrt_done
    cmp %r13, %r12
    jae .Lrt_done
    mov $3, %edi
    SYS TTYMODE
    test %eax, %eax
    jnz .Lrt_intr
    mov %r12, %rdi
    mov %r13, %rsi
    mov %rsp, %rdx
    call take_line
    mov %rax, %r12
    mov %rsp, %rdi
    call block_word
    cmp $1, %eax
    je 1f
    mov %rsp, %rdi
    call exec_line
    jmp .Lrt_next
1:  mov %rdx, RT_ARG(%rsp)
    movzbl (%rdi), %ebx                 # 'i', 'w' or 'f'
    mov %r12, RT_BODY(%rsp)             # find the matching else / end
    movq $0, RT_ELSE(%rsp)
    mov $1, %ebp
    mov %r12, %r14
2:  cmp %r13, %r14
    jae .Lrt_noend
    mov %r14, %r15
    mov %r14, %rdi
    mov %r13, %rsi
    lea RT_WORDS(%rsp), %rdx
    call take_line
    mov %rax, %r14
    lea RT_WORDS(%rsp), %rdi
    call block_word
    add %eax, %ebp
    jz 4f
    cmp $1, %ebp
    jne 2b
    STR %rsi, "else"
    call word_is
    jne 2b
    mov %r15, RT_ELSE(%rsp)
    jmp 2b
4:  mov %r15, RT_END(%rsp)
    mov %r14, RT_NEXT(%rsp)
41: movzbl (%rdx), %eax                 # nothing else on that line
    inc %rdx
    cmp $' ', %al
    je 41b
    cmp $9, %al
    je 41b
    cmp $'#', %al
    je 42f
    test %al, %al
    jnz .Lrt_tail
42:
    cmp $'w', %ebx
    je .Lrt_while
    cmp $'f', %ebx
    je .Lrt_for
    mov RT_ARG(%rsp), %rdi
    call exec_line
    mov RT_BODY(%rsp), %rdi
    mov RT_ELSE(%rsp), %rsi
    cmpl $0, status(%rip)
    jne 5f
    test %rsi, %rsi
    jnz 6f
    mov RT_END(%rsp), %rsi
    jmp 6f
5:  test %rsi, %rsi
    jz .Lrt_after
    mov %rsi, %rdi                      # skip the "else" line itself
    mov RT_END(%rsp), %rsi
    lea RT_WORDS(%rsp), %rdx
    call take_line
    mov %rax, %rdi
    mov RT_END(%rsp), %rsi
6:  call run_text
.Lrt_after:
    mov RT_NEXT(%rsp), %r12
    jmp .Lrt_next
.Lrt_while:
    mov $3, %edi                        # ^C counts even if no program runs
    SYS TTYMODE
    test %eax, %eax
    jnz .Lrt_intr
    mov RT_ARG(%rsp), %rdi
    call exec_line
    cmpl $0, status(%rip)
    jne 7f
    mov RT_BODY(%rsp), %rdi
    mov RT_END(%rsp), %rsi
    call run_text
    cmpb $0, quit(%rip)
    jne .Lrt_done
    cmpl $130, status(%rip)
    jne .Lrt_while
    jmp .Lrt_after
7:  cmpl $130, status(%rip)
    je .Lrt_after
    movl $0, status(%rip)
    jmp .Lrt_after
.Lrt_for:                               # for NAME in WORDS
    movb $0, parse_err(%rip)
    mov RT_ARG(%rsp), %rdi
    call first_word
    test %rcx, %rcx
    jz .Lrt_syntax
    mov %rdi, %rbx
    push %rdx
    mov %rdx, %rdi
    call first_word
    STR %rsi, "in"
    call word_is
    pop %rdi
    jne .Lrt_syntax
    movb $0, (%rdi)                     # terminate NAME
    mov %rdx, %rdi
    call begin_parse
    movl $1, nstage(%rip)
8:  cmpb $0, parse_err(%rip)
    jne .Lrt_syntax
    call next_token
    test %eax, %eax
    jz 9f
    cmp $TK_WORD, %eax
    jne .Lrt_syntax
    call add_word
    jmp 8b
9:  cmpb $0, parse_err(%rip)
    jne .Lrt_syntax
    mov depth(%rip), %eax               # private copy, the arena is reused
    imul $FORSZ, %rax, %rax
    lea for_words-FORSZ(%rip), %rdi
    add %rax, %rdi
    mov %rdi, RT_LIST(%rsp)
    lea FORSZ-LINESZ(%rdi), %rax
    mov %rax, RT_LIST+8(%rsp)
    lea stages(%rip), %rbp
    mov STG_ARGC(%rbp), %r14
    mov %r14, %r15
10: test %r15, %r15
    jz 11f
    mov (%rbp), %rsi
    add $8, %rbp
    dec %r15
    cmp RT_LIST+8(%rsp), %rdi
    jae .Lrt_long
    push %rdi
    mov $LINESZ, %edx
    call strlcpy
    pop %rdi
    lea 1(%rdi,%rax), %rdi
    jmp 10b
11: mov RT_LIST(%rsp), %rbp
12: test %r14, %r14
    jz .Lrt_after
    dec %r14
    mov %rbx, %rdi
    mov %rbp, %rsi
    call set_var
    mov %rbp, %rdi
    call strlen
    lea 1(%rbp,%rax), %rbp
    mov RT_BODY(%rsp), %rdi
    mov RT_END(%rsp), %rsi
    call run_text
    cmpb $0, quit(%rip)
    jne .Lrt_done
    cmpl $130, status(%rip)
    je .Lrt_after
    jmp 12b
.Lrt_intr:
    movl $130, status(%rip)
    jmp .Lrt_done
.Lrt_noend:
    STR %rdi, "sh: block without \"end\"\n"
    jmp .Lrt_err
.Lrt_syntax:
    cmpb $ERR_INTR, parse_err(%rip)
    je .Lrt_intr
    cmpb $ERR_LONG, parse_err(%rip)
    je .Lrt_long
    STR %rdi, "sh: usage: for NAME in WORDS\n"
    jmp .Lrt_err
.Lrt_tail:
    STR %rdi, "sh: only a new line or \";\" may follow \"end\"\n"
    jmp .Lrt_err
.Lrt_long:
    STR %rdi, "sh: too many words after \"in\"\n"
    jmp .Lrt_err
.Lrt_deep:
    STR %rdi, "sh: blocks nested too deeply\n"
.Lrt_err:
    call eprintf
    movl $2, status(%rip)
.Lrt_done:
    decl depth(%rip)
    add $RT_SIZE, %rsp
    LEAVE
    ret

# --- variables ---------------------------------------------------------------

# find_var(rdi name) -> rax slot, or 0; rdx first free slot or 0
find_var:
    push %rbx
    push %r12
    push %r13
    mov %rdi, %r12
    lea vars(%rip), %rbx
    mov $NVAR, %r13d
    push $0
1:  cmpb $0, (%rbx)
    jne 2f
    cmpq $0, (%rsp)
    jne 3f
    mov %rbx, (%rsp)
    jmp 3f
2:  mov %rbx, %rdi
    mov %r12, %rsi
    call streq
    je 4f
3:  add $VARSZ, %rbx
    dec %r13d
    jnz 1b
    xor %ebx, %ebx
4:  mov %rbx, %rax
    pop %rdx
    pop %r13
    pop %r12
    pop %rbx
    ret

get_var:                                # rdi name -> rax value ("" if unset)
    call find_var
    test %rax, %rax
    jz 1f
    add $VNAME, %rax
    ret
1:  STR %rax, ""
    ret

set_var:                                # rdi name, rsi value
    push %rbx
    push %r12
    push %r13
    mov %rdi, %rbx
    mov %rsi, %r12
    call find_var
    mov %rax, %r13
    test %rax, %rax
    jnz 1f
    mov %rdx, %r13
    test %rdx, %rdx
    jz 2f
    mov %r13, %rdi
    mov %rbx, %rsi
    mov $VNAME, %edx
    call strlcpy
1:  lea VNAME(%r13), %rdi
    mov %r12, %rsi
    mov $VARSZ-VNAME, %edx
    call strlcpy
    mov %r12, %rdi
    call strlen
    cmp $VARSZ-VNAME, %rax
    jb 3f
    STR %rdi, "sh: %s: the value is too long and was cut\n"
    mov %rbx, %rsi
    jmp 21f
2:  STR %rdi, "sh: too many variables\n"
21: call eprintf
    movl $1, status(%rip)
3:  pop %r13
    pop %r12
    pop %rbx
    ret

# --- tokenizer ---------------------------------------------------------------

begin_parse:                            # rdi line
    mov %rdi, tp(%rip)
    lea arena(%rip), %rax
    mov %rax, arena_p(%rip)
    movb $0, parse_err(%rip)
    movl $0, sub_ran(%rip)
    movq $0, nstage(%rip)
    lea stages(%rip), %rdi
    jmp clear_stage
clear_stage:                            # rdi stage
    push %rdi
    xor %eax, %eax
    mov $STG_SIZE/8, %ecx
    rep stosq
    pop %rdi
    ret

emit:                                   # al -> arena
    mov arena_p(%rip), %rdx
    lea arena+ARENA-1(%rip), %rcx
    cmp %rcx, %rdx
    jae 1f
    mov %al, (%rdx)
    incq arena_p(%rip)
    ret
1:  movb $ERR_LONG, parse_err(%rip)
    ret
emit_str:                               # rdi string
    push %rbx
    mov %rdi, %rbx
1:  movzbl (%rbx), %eax
    test %al, %al
    jz 2f
    call emit
    inc %rbx
    jmp 1b
2:  pop %rbx
    ret

is_name_char:                           # al: CF set when not [A-Za-z0-9_]
    cmp $'_', %al
    je 1f
    mov %al, %cl
    sub $'0', %cl
    cmp $10, %cl
    jb 1f
    mov %al, %cl
    or $0x20, %cl
    sub $'a', %cl
    cmp $26, %cl
    jb 1f
    stc
    ret
1:  clc
    ret

# subst(): rbx points to the "(" of $(command).  Another shell runs it, with
# our arguments and the variables it mentions; its output becomes part of the
# word.  r13d: open quote of the word, inside "..." lines are kept together.
subst:
    ENTER
    sub $ARG_MAX*8+24+48, %rsp          # argument pointers; then 48 bytes:
    .set SU_FDS, ARG_MAX*8+24           # descriptors, pipe, status
    .set SU_PIPE, SU_FDS+16
    .set SU_STATUS, SU_FDS+24
    lea 1(%rbx), %r12
    mov %r12, %rdi
    call subst_end
    test %rax, %rax
    jz .Lsu_syntax
    mov %rax, %rbp                      # the ")"
    movb $0, (%rbp)
    STR %rax, "sh"
    mov %rax, (%rsp)
    STR %rax, "-c"
    mov %rax, 8(%rsp)
    mov %r12, 16(%rsp)
    mov $3, %r14d
    lea subst_args(%rip), %r15
    lea vars(%rip), %rbx
1:  cmpb $0, (%rbx)
    je 2f
    mov %r12, %rdi
    mov %rbx, %rsi
    call mentions
    jc 2f
    lea subst_args+8192-VARSZ-8(%rip), %rax
    cmp %rax, %r15
    ja .Lsu_long
    mov %r15, %rdi
    mov $VARSZ+8, %esi
    STR %rdx, "%s=%s"
    mov %rbx, %rcx
    lea VNAME(%rbx), %r8
    call sprintf
    mov %r15, (%rsp,%r14,8)
    inc %r14d
    lea 1(%r15,%rax), %r15
2:  add $VARSZ, %rbx
    lea vars+NVAR*VARSZ(%rip), %rax
    cmp %rax, %rbx
    jb 1b
    STR %rax, "--"
    mov %rax, (%rsp,%r14,8)
    mov pos_argv(%rip), %rsi
    mov $1, %ecx
3:  inc %r14d
    cmp pos_argc(%rip), %rcx
    ja 4f
    cmp $ARG_MAX, %r14d
    jae .Lsu_long
    mov (%rsi,%rcx,8), %rax
    mov %rax, (%rsp,%r14,8)
    inc %ecx
    jmp 3b
4:  movq $0, (%rsp,%r14,8)
    lea SU_PIPE(%rsp), %rdi
    SYS PIPE
    test %rax, %rax
    js .Lsu_failed
    movl $0, SU_FDS(%rsp)
    mov SU_PIPE+4(%rsp), %eax
    mov %eax, SU_FDS+4(%rsp)
    movl $2, SU_FDS+8(%rsp)
    STR %rdi, "/bin/sh"
    mov %rsp, %rsi
    lea SU_FDS(%rsp), %rdx
    xor %r10d, %r10d
    mov $CAP_ALL, %r8d
    SYS SPAWN
    mov %rax, %r12
    mov SU_PIPE+4(%rsp), %edi
    SYS CLOSE
    xor %r14d, %r14d                    # line ends waiting: the last ones
    xor %r15d, %r15d                    # are dropped.  characters so far
    test %r12, %r12
    js .Lsu_closed
5:  mov SU_PIPE(%rsp), %edi
    lea subst_args(%rip), %rsi
    mov $4096, %edx
    SYS READ
    test %rax, %rax
    jle .Lsu_closed
    lea subst_args(%rip), %rbx
    lea (%rbx,%rax), %rdi
    mov %rdi, SU_STATUS(%rsp)
6:  cmp SU_STATUS(%rsp), %rbx
    jae 5b
    movzbl (%rbx), %eax
    inc %rbx
    cmp $10, %al
    je 8f
    cmp $M_NONE, %al                    # these bytes are ours
    jbe 6b
7:  test %r14d, %r14d
    jz 71f
    dec %r14d
    push %rax
    mov $10, %al
    test %r13d, %r13d
    jnz 70f
    mov $M_BREAK, %al
70: call emit
    pop %rax
    jmp 7b
71: call emit
    inc %r15d
    cmpb $0, parse_err(%rip)
    jne .Lsu_closed                     # too long
    jmp 6b
8:  inc %r14d
    jmp 6b
.Lsu_closed:
    mov SU_PIPE(%rsp), %edi
    SYS CLOSE
    test %r13d, %r13d
    jnz 9f
    movl $1, tok_sub(%rip)
    test %r15d, %r15d
    jnz 9f
    mov $M_NONE, %al
    call emit
9:  mov %r12, %rax
    test %r12, %r12
    js .Lsu_failed
    mov %r12, %rdi
    lea SU_STATUS(%rsp), %rsi
    xor %edx, %edx
    SYS WAIT
    mov SU_STATUS(%rsp), %eax
    mov %eax, status(%rip)
    movl $1, sub_ran(%rip)
    cmp $137, %eax                      # ^C stops the whole line
    jne .Lsu_out
    movb $ERR_INTR, parse_err(%rip)
    jmp .Lsu_out
.Lsu_failed:
    STR %rdi, "sh"
    mov %rax, %rsi
    call perr
    movb $ERR_INTR, parse_err(%rip)
    jmp .Lsu_out
.Lsu_long:
    movb $ERR_LONG, parse_err(%rip)
.Lsu_out:
    movb $')', (%rbp)
    lea 1(%rbp), %rax
.Lsu_end:
    add $ARG_MAX*8+24+48, %rsp
    LEAVE
    mov %rax, %rbx
    ret
.Lsu_syntax:
    movb $1, parse_err(%rip)
    mov %rbx, %rdi
    call strlen
    lea (%rbx,%rax), %rax
    jmp .Lsu_end

mentions:                               # rdi text, rsi name -> CF unless the
    push %rbx                           # text contains it
1:  cmpb $0, (%rdi)
    je 4f
    xor %ecx, %ecx
2:  mov (%rsi,%rcx), %al
    test %al, %al
    jz 5f
    cmp (%rdi,%rcx), %al
    jne 3f
    inc %ecx
    jmp 2b
3:  inc %rdi
    jmp 1b
4:  stc
    pop %rbx
    ret
5:  clc
    pop %rbx
    ret

# expand(): rbx points after '$'; emits the value and advances rbx
expand:
    cmpb $'(', (%rbx)
    je subst
    push %r12
    movzbl (%rbx), %eax
    cmp $'?', %al
    je 4f
    cmp $'#', %al
    je 5f
    lea -'0'(%rax), %ecx
    cmp $9, %ecx
    jbe 6f
    xor %r12d, %r12d
    cmp $'{', %al
    jne 1f
    inc %rbx
    inc %r12d
1:  sub $40, %rsp
    xor %esi, %esi
2:  mov (%rbx), %al
    call is_name_char
    jc 3f
    cmp $VNAME-1, %esi
    jae 21f
    mov %al, (%rsp,%rsi)
    inc %esi
21: inc %rbx
    jmp 2b
3:  movb $0, (%rsp,%rsi)
    test %r12d, %r12d
    jz 31f
    cmpb $'}', (%rbx)
    jne 32f
    inc %rbx
31: test %esi, %esi
    jz 33f
    mov %rsp, %rdi
    call get_var
    mov %rax, %rdi
    call emit_str
    add $40, %rsp
    jmp 9f
32: movb $1, parse_err(%rip)
    add $40, %rsp
    jmp 9f
33: add $40, %rsp                       # a lone dollar sign
    mov $'$', %al
    call emit
    jmp 9f
4:  mov status(%rip), %ecx
    jmp 7f
5:  mov pos_argc(%rip), %ecx
7:  inc %rbx
    lea numbuf(%rip), %rdi
    mov $32, %esi
    STR %rdx, "%u"
    call sprintf
    lea numbuf(%rip), %rdi
    call emit_str
    jmp 9f
6:  inc %rbx                            # $0 .. $9
    cmp pos_argc(%rip), %rcx
    ja 9f
    mov pos_argv(%rip), %rax
    test %rax, %rax
    jz 9f
    mov (%rax,%rcx,8), %rdi
    call emit_str
9:  pop %r12
    ret

# next_token() -> eax TK_*, rdx word.  Unquoted * and ? become bytes 1 and 2.
next_token:
    push %rbx
    push %r12
    push %r13
    mov tp(%rip), %rbx
1:  movzbl (%rbx), %eax
    test %al, %al
    jz .Ltk_end
    cmp $' ', %al                       # blanks and control characters
    ja 2f
    inc %rbx
    jmp 1b
2:  cmp $'#', %al
    je .Ltk_end
    movzbl 1(%rbx), %ecx
    mov $TK_SEMI, %edx
    cmp $';', %al
    je .Ltk_one
    mov $TK_IN, %edx
    cmp $'<', %al
    je .Ltk_one
    cmp $'|', %al
    jne 3f
    mov $TK_PIPE, %edx
    cmp $'|', %cl
    jne .Ltk_one
    mov $TK_OR, %edx
    jmp .Ltk_two
3:  cmp $'&', %al
    jne 4f
    mov $TK_BG, %edx
    cmp $'&', %cl
    jne .Ltk_one
    mov $TK_AND, %edx
    jmp .Ltk_two
4:  cmp $'>', %al
    jne 5f
    mov $TK_OUT, %edx
    cmp $'>', %cl
    jne .Ltk_one
    mov $TK_APP, %edx
    jmp .Ltk_two
5:  cmp $'2', %al
    jne 6f
    cmp $'>', %cl
    jne 6f
    mov $TK_ERR, %edx
    cmpw $0x3126, 2(%rbx)               # "&1"
    jne .Ltk_two
    mov $TK_WITH, %edx
    add $2, %rbx
    jmp .Ltk_two
6:  mov arena_p(%rip), %r12             # a word
    movl $0, tok_glob(%rip)
    movl $0, tok_sub(%rip)
    xor %r13d, %r13d                    # open quote
    cmp $'~', %al
    jne .Ltk_char
    cmp $'/', %cl
    je 7f
    cmp $' ', %cl
    ja .Ltk_char
7:  inc %rbx
    lea home(%rip), %rdi
    call emit_str
.Ltk_char:
    movzbl (%rbx), %eax
    test %al, %al
    jz .Ltk_wend
    inc %rbx
    cmp $'\'', %r13d
    jne 1f
    cmp $'\'', %al                      # inside '...'
    jne .Ltk_emit
    xor %r13d, %r13d
    jmp .Ltk_char
1:  cmp $'"', %al
    jne 2f
    xor $'"', %r13d
    jmp .Ltk_char
2:  cmp $'$', %al
    jne 3f
    call expand
    jmp .Ltk_char
3:  cmp $'\\', %al
    jne 5f
    movzbl (%rbx), %ecx
    test %cl, %cl
    jz .Ltk_char
    test %r13d, %r13d
    jz 4f
    cmp $'"', %cl                       # inside "...": only \" \\ \$
    je 4f
    cmp $'\\', %cl
    je 4f
    cmp $'$', %cl
    jne .Ltk_emit
4:  mov %ecx, %eax
    inc %rbx
    jmp .Ltk_emit
5:  test %r13d, %r13d
    jnz .Ltk_emit
    cmp $'\'', %al
    jne 6f
    mov $'\'', %r13d
    jmp .Ltk_char
6:  cmp $'*', %al
    jne 7f
    movl $1, tok_glob(%rip)
    mov $1, %al
    jmp .Ltk_emit
7:  cmp $'?', %al
    jne 8f
    movl $1, tok_glob(%rip)
    mov $2, %al
    jmp .Ltk_emit
8:  cmp $' ', %al
    jbe 9f
    cmp $'|', %al
    je 9f
    cmp $'&', %al
    je 9f
    cmp $';', %al
    je 9f
    cmp $'<', %al
    je 9f
    cmp $'>', %al
    je 9f
.Ltk_emit:
    call emit
    jmp .Ltk_char
9:  dec %rbx
.Ltk_wend:
    test %r13d, %r13d
    jz 1f
    movb $1, parse_err(%rip)
1:  xor %eax, %eax
    call emit
    mov %rbx, tp(%rip)
    mov %r12, %rdx
    mov $TK_WORD, %eax
    jmp .Ltk_out
.Ltk_two:
    inc %rbx
.Ltk_one:
    inc %rbx
    mov %rbx, tp(%rip)
    mov %edx, %eax
    jmp .Ltk_out
.Ltk_end:
    mov %rbx, tp(%rip)
    xor %eax, %eax
.Ltk_out:
    pop %r13
    pop %r12
    pop %rbx
    ret

cur_stage:                              # -> rax stage being filled
    mov nstage(%rip), %eax
    dec %eax
    imul $STG_SIZE, %rax, %rax
    lea stages(%rip), %rcx
    add %rcx, %rax
    ret

add_arg:                                # rdi word
    call cur_stage
    mov STG_ARGC(%rax), %rcx
    cmp $MAXWORDS, %rcx
    jae 1f
    mov %rdi, (%rax,%rcx,8)
    incq STG_ARGC(%rax)
    ret
1:  movb $ERR_LONG, parse_err(%rip)
    ret

unglob:                                 # rdi word: markers back to text
    mov %rdi, %rdx
1:  mov (%rdi), %al
    inc %rdi
    cmp $M_NONE, %al
    je 1b
    cmp $M_STAR, %al
    jne 2f
    mov $'*', %al
2:  cmp $M_ANY, %al
    jne 3f
    mov $'?', %al
3:  cmp $M_BREAK, %al
    jne 4f
    mov $10, %al
4:  mov %al, (%rdx)
    inc %rdx
    test %al, %al
    jnz 1b
    ret

is_assignment:                          # rdi word -> rax its "=", 0 if it is
    mov %rdi, %rdx                      # not NAME=value
1:  mov (%rdx), %al
    call is_name_char
    jc 2f
    inc %rdx
    jmp 1b
2:  cmp $'=', %al
    jne 3f
    cmp %rdi, %rdx
    je 3f
    cmpb $'9', (%rdi)
    jbe 3f
    mov %rdx, %rax
    ret
3:  xor %eax, %eax
    ret

# split_word(rdx word): add the output of $(...), one word for each line
split_word:
    push %rbx
    push %r12
    mov %rdx, %rbx
    mov %rdx, %r12
    call cur_stage
    cmpq $0, STG_ARGC(%rax)             # NAME=$(...) takes all of it
    jne 1f
    mov %rbx, %rdi
    call is_assignment
    test %rax, %rax
    jz 1f
    mov %rbx, %rdi
    call unglob
    mov %rbx, %rdi
    call add_arg
    jmp 4f
1:  mov (%r12), %al
    test %al, %al
    jz 3f
    cmp $M_BREAK, %al
    je 2f
    inc %r12
    jmp 1b
2:  movb $0, (%r12)
    call 5f
    inc %r12
    mov %r12, %rbx
    jmp 1b
3:  call 5f
4:  pop %r12
    pop %rbx
    ret
5:  mov %rbx, %rdi                      # an empty line is not a word
    call unglob
    cmpb $0, (%rbx)
    je 6f
    mov %rbx, %rdi
    jmp add_arg
6:  ret

# glob_match(rdi pattern, rsi name) -> ZF when it matches
glob_match:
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

# add_word(rdx word): add it to the current stage, expanding globs
add_word:
    cmpl $0, tok_sub(%rip)
    jne split_word
    cmpl $0, tok_glob(%rip)
    jne 1f
    mov %rdx, %rdi
    jmp add_arg
1:  ENTER
    mov %rdx, tok_word(%rip)
    call cur_stage
    mov STG_ARGC(%rax), %r13            # first match goes here
    movb $0, pathbuf(%rip)
    mov tok_word(%rip), %rdi
    lea pathbuf(%rip), %rsi
    call expand_path
    call cur_stage                      # sort the matches
    mov %rax, %rbx
    mov STG_ARGC(%rbx), %r14
    cmp %r13, %r14
    je 7f
    lea 1(%r13), %r12
6:  cmp %r14, %r12
    jae 8f
    mov %r12, %r15
61: cmp %r13, %r15
    jbe 62f
    mov -8(%rbx,%r15,8), %rdi
    mov (%rbx,%r15,8), %rsi
    call strcmp
    test %rax, %rax
    jle 62f
    mov -8(%rbx,%r15,8), %rax
    xchg %rax, (%rbx,%r15,8)
    mov %rax, -8(%rbx,%r15,8)
    dec %r15
    jmp 61b
62: inc %r12
    jmp 6b
7:  mov tok_word(%rip), %rdi            # nothing matched: keep it literally
    call unglob
    mov tok_word(%rip), %rdi
    call add_arg
8:  LEAVE
    ret

# expand_path(rdi rest of a pattern, rsi end of the path in pathbuf that leads
# there): add every file it matches
expand_path:
    ENTER
    sub $DE_SIZEOF, %rsp
    mov %rdi, %rbx
    mov %rsi, %rbp
1:  mov %rbx, %r14                      # one component, rbx to r14
    xor %ecx, %ecx
2:  mov (%r14), %al
    test %al, %al
    jz 3f
    cmp $'/', %al
    je 3f
    inc %r14
    cmp $M_ANY, %al                     # M_STAR or M_ANY
    ja 2b
    inc %ecx
    jmp 2b
3:  test %ecx, %ecx
    jnz 6f
4:  cmp %r14, %rbx                      # no wildcard: take it as it is
    je 5f
    mov (%rbx), %al
    inc %rbx
    call append
    jmp 4b
5:  cmpb $0, (%rbx)
    je 51f
    inc %rbx
    mov $'/', %al
    call append
    jmp 1b
51: lea pathbuf(%rip), %rdi             # the end: is there such a file?
    mov %rsp, %rsi
    SYS STAT
    test %rax, %rax
    js 9f
    call add_path
    jmp 9f

6:  movzbl (%r14), %r15d                # compare it with a whole directory
    movb $0, (%r14)
    xor %r12d, %r12d
7:  cmpb $0, parse_err(%rip)
    jne 8f
    movb $0, (%rbp)
    lea pathbuf(%rip), %rdi
    cmp %rdi, %rbp
    jne 71f
    STR %rdi, "."
71: mov %r12, %rsi
    mov %rsp, %rdx
    SYS READDIR
    test %rax, %rax
    jle 8f
    mov %rax, %r12
    cmpb $'.', DE_NAME(%rsp)            # hidden files only on request
    jne 72f
    cmpb $'.', (%rbx)
    jne 7b
72: mov %rbx, %rdi
    lea DE_NAME(%rsp), %rsi
    call glob_match
    jne 7b
    lea DE_NAME(%rsp), %rsi
    push %rbp
73: mov (%rsi), %al
    test %al, %al
    jz 74f
    inc %rsi
    call append
    jmp 73b
74: test %r15d, %r15d
    jz 75f
    mov $'/', %al
    call append
    lea 1(%r14), %rdi
    mov %rbp, %rsi
    call expand_path
    jmp 76f
75: call add_path
76: pop %rbp
    jmp 7b
8:  mov %r15b, (%r14)
9:  add $DE_SIZEOF, %rsp
    LEAVE
    ret
append:                                 # al at rbp, the end of the path
    lea pathbuf+510(%rip), %rcx
    cmp %rcx, %rbp
    jae 1f
    mov %al, (%rbp)
    inc %rbp
    movb $0, (%rbp)
1:  ret
add_path:
    push arena_p(%rip)
    lea pathbuf(%rip), %rdi
    call emit_str
    xor %eax, %eax
    call emit
    pop %rdi
    jmp add_arg

# --- execution ---------------------------------------------------------------

# exec_line(rdi line)
exec_line:
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi, tp(%rip)
    xor %r13d, %r13d                    # 0 always, 1 after &&, 2 after ||
.Lex_pipe:
    mov tp(%rip), %rdi
    call begin_parse
    movl $1, nstage(%rip)
.Lex_tok:
    cmpb $0, parse_err(%rip)
    jne .Lex_syntax
    call next_token
    cmp $TK_WORD, %eax
    jne 1f
    call add_word
    jmp .Lex_tok
1:  mov %eax, %ebx
    cmp $TK_OUT, %eax
    je 2f
    cmp $TK_APP, %eax
    je 2f
    cmp $TK_IN, %eax
    je 2f
    cmp $TK_ERR, %eax
    je 2f
    cmp $TK_WITH, %eax
    jne 4f
    call cur_stage
    movq $1, STG_ERR(%rax)              # not a name: with the output
    jmp .Lex_tok
2:  call next_token                     # redirection target
    cmp $TK_WORD, %eax
    jne .Lex_syntax
    mov %rdx, %r14
    mov %rdx, %rdi
    call unglob
    call cur_stage
    cmp $TK_IN, %ebx
    jne 3f
    mov %r14, STG_IN(%rax)
    jmp .Lex_tok
3:  cmp $TK_ERR, %ebx
    jne 31f
    mov %r14, STG_ERR(%rax)
    jmp .Lex_tok
31: mov %r14, STG_OUT(%rax)
    xor %ecx, %ecx
    cmp $TK_APP, %ebx
    sete %cl
    mov %rcx, STG_APP(%rax)
    jmp .Lex_tok
4:  call cur_stage
    mov STG_ARGC(%rax), %r12
    cmp $TK_PIPE, %ebx
    jne 5f
    test %r12, %r12
    jz .Lex_syntax
    cmpl $MAXSTAGE, nstage(%rip)
    jae .Lex_syntax
    incl nstage(%rip)
    call cur_stage
    mov %rax, %rdi
    call clear_stage
    jmp .Lex_tok
5:  cmpb $0, parse_err(%rip)            # end of one pipeline
    jne .Lex_syntax
    test %r12, %r12
    jnz 6f
    cmpl $1, nstage(%rip)
    jne .Lex_syntax
    mov STG_OUT(%rax), %rcx
    or STG_IN(%rax), %rcx
    jnz .Lex_syntax
    cmp $TK_SEMI, %ebx
    je .Lex_pipe
    cmp $TK_END, %ebx
    jne .Lex_syntax
    test %r13d, %r13d                   # "a &&" with nothing after it
    jnz .Lex_syntax
    jmp .Lex_out
6:  cmp $1, %r13d
    jb 8f
    ja 7f
    cmpl $0, status(%rip)
    jne 9f
    jmp 8f
7:  cmpl $0, status(%rip)
    je 9f
8:  push tp(%rip)
    xor %edi, %edi
    cmp $TK_BG, %ebx
    sete %dil
    call run_pipeline
    pop tp(%rip)
9:  xor %r13d, %r13d
    cmp $TK_AND, %ebx
    jne 10f
    mov $1, %r13d
10: cmp $TK_OR, %ebx
    jne 11f
    mov $2, %r13d
11: cmpb $0, quit(%rip)
    jne .Lex_out
    cmpl $130, status(%rip)             # interrupted: drop the whole line
    je .Lex_out
    test %ebx, %ebx
    jnz .Lex_pipe
.Lex_out:
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lex_syntax:
    movl $130, status(%rip)
    cmpb $ERR_INTR, parse_err(%rip)
    je .Lex_out
    STR %rdi, "sh: too long\n"
    cmpb $ERR_LONG, parse_err(%rip)
    je 12f
    STR %rdi, "sh: syntax error\n"
12: call eprintf
    movl $2, status(%rip)
    jmp .Lex_out

# run_pipeline(edi background)
run_pipeline:
    ENTER
    sub $24, %rsp                       # 0 start time, 8 pipe fds, 16 last pid
    mov %edi, %r15d
    lea stages(%rip), %rbx
    movq $-1, (%rsp)
    mov (%rbx), %rdi
    cmpw $'!', (%rdi)                   # "! command" turns its result around
    jne 10f
    cmpq $1, STG_ARGC(%rbx)
    jbe 10f
    lea 8(%rbx), %rsi
    mov %rbx, %rdi
    mov $MAXWORDS, %ecx
    rep movsq
    decq STG_ARGC(%rbx)
    mov %r15d, %edi
    call run_pipeline
    mov status(%rip), %eax
    cmp $130, %eax
    je 9f
    xor %ecx, %ecx
    test %eax, %eax
    sete %cl
    mov %ecx, status(%rip)
    jmp 9f
10: mov (%rbx), %rdi
    STR %rsi, "time"
    call streq
    jne 1f
    cmpq $1, STG_ARGC(%rbx)
    jbe 1f
    lea 8(%rbx), %rsi
    mov %rbx, %rdi
    mov $MAXWORDS, %ecx
    rep movsq
    decq STG_ARGC(%rbx)
    SYS UPTIME
    mov %rax, (%rsp)
1:  cmpl $1, nstage(%rip)
    jne 2f
    test %r15d, %r15d
    jnz 2f
    call find_builtin
    test %rax, %rax
    jz 2f
    mov %rbx, %rdi
    mov $1, %esi
    call run_builtin
    jmp 8f
2:  mov nstage(%rip), %r12d
    movq $0, npid(%rip)
    movl $0, nlate(%rip)
    xor %r13d, %r13d                    # input of the next stage
    test %r15d, %r15d
    jz 3f
    mov $-1, %r13d
3:  mov $1, %r14d
    movl $-1, 8(%rsp)
    cmp $1, %r12d
    je 4f
    lea 8(%rsp), %rdi
    SYS PIPE
    test %rax, %rax
    js 7f
    mov 12(%rsp), %r14d
4:  call find_builtin                   # built-ins run when all programs do,
    test %rax, %rax                     # so that somebody reads their output
    jz 41f
    mov nlate(%rip), %eax
    incl nlate(%rip)
    shl $4, %eax
    lea late(%rip), %rcx
    add %rax, %rcx
    mov %rbx, (%rcx)
    mov %r14, 8(%rcx)
    movq $-1, 16(%rsp)
    mov %r13d, %edi
    call close_extra
    jmp 51f
41: mov %rbx, %rdi
    mov %r13d, %esi
    mov %r14d, %edx
    mov %r15d, %ecx
    call run_stage
    mov %rax, 16(%rsp)
    test %rax, %rax
    js 5f
    mov npid(%rip), %rcx
    lea pids(%rip), %rdx
    mov %rax, (%rdx,%rcx,8)
    incq npid(%rip)
5:  mov %r13d, %edi
    call close_extra
    mov %r14d, %edi
    call close_extra
51: mov 8(%rsp), %r13d
    add $STG_SIZE, %rbx
    dec %r12d
    jnz 3b
    mov 16(%rsp), %rbp                  # last pid, negative if it failed or
    sub $STG_SIZE, %rbx                 # is built in
52: cmp nlate(%rip), %r12d
    jae 54f
    mov %r12d, %eax
    shl $4, %eax
    lea late(%rip), %r13
    add %rax, %r13
    mov status(%rip), %r14d
    mov (%r13), %rdi
    mov 8(%r13), %esi
    call run_builtin
    mov 8(%r13), %edi
    call close_extra
    cmp %rbx, (%r13)                    # only the last command's status counts
    je 53f
    mov %r14d, status(%rip)
53: inc %r12d
    jmp 52b
54:
    test %r15d, %r15d
    jz 6f
    test %rbp, %rbp
    js 8f
    mov %ebp, %esi
    PRINTF "[%u]\n"
    movl $0, status(%rip)
    jmp 9f
6:  xor %ebx, %ebx
61: cmp npid(%rip), %rbx
    jae 8f
    lea pids(%rip), %rdx
    mov (%rdx,%rbx,8), %rdi
    lea 8(%rsp), %rsi
    xor %edx, %edx
    SYS WAIT
    cmp %rbp, %rax
    jne 62f
    mov 8(%rsp), %eax
    mov %eax, status(%rip)
62: inc %rbx
    jmp 61b
7:  mov %rax, %rsi
    STR %rdi, "pipe"
    call perr
    movl $1, status(%rip)
8:  cmpq $-1, (%rsp)
    je 9f
    SYS UPTIME
    sub (%rsp), %rax
    xor %edx, %edx
    mov $1000, %ecx
    div %rcx
    mov %rax, %rsi
    PRINTF "real %u.%03us\n"
9:  add $24, %rsp
    LEAVE
    ret

close_extra:
    cmp $2, %edi
    jle 1f
    SYS CLOSE
1:  ret

# Convenience names: alias, program, optional first argument
.section .rodata
aliases:
    .macro AL a, p, x
    .asciz "\a"
    .asciz "\p"
    .asciz "\x"
    .endm
    AL ll, ls, "-l"
    AL dir, ls, ""
    AL cls, clear, ""
    AL reboot, power, reboot
    AL shutdown, power, off
    AL poweroff, power, off
    AL halt, power, off
    AL passwd, user, passwd
    AL whoami, user, whoami
    AL id, user, whoami
    AL ifconfig, net, ""
    AL man, help, ""
    AL vi, edit, ""
    AL nano, edit, ""
    AL xxd, hexdump, ""
    AL top, ps, ""
    AL less, more, ""
    AL free, mono, ""
    AL uname, mono, ""
    .byte 0
.section .text.run_text

skip_str:                               # rdi -> past the NUL
1:  cmpb $0, (%rdi)
    lea 1(%rdi), %rdi
    jne 1b
    ret

apply_alias:                            # rbx stage
    push %r12
    lea aliases(%rip), %r12
1:  cmpb $0, (%r12)
    je 9f
    mov %r12, %rdi
    mov (%rbx), %rsi
    call streq
    mov %r12, %rdi
    pushf
    call skip_str
    popf
    je 2f
    call skip_str
    call skip_str
    mov %rdi, %r12
    jmp 1b
2:  mov %rdi, (%rbx)
    call skip_str
    cmpb $0, (%rdi)
    je 9f
    mov STG_ARGC(%rbx), %rcx
    cmp $MAXWORDS, %rcx
    jae 9f
3:  cmp $1, %rcx                        # make room for the extra argument
    jbe 4f
    mov -8(%rbx,%rcx,8), %rax
    mov %rax, (%rbx,%rcx,8)
    dec %rcx
    jmp 3b
4:  mov %rdi, 8(%rbx)
    incq STG_ARGC(%rbx)
9:  pop %r12
    ret

# run_stage(rdi stage, esi in, edx out, ecx background) -> pid or negative
run_stage:
    ENTER
    sub $24, %rsp
    mov %rdi, %rbx
    mov %esi, (%rsp)
    mov %edx, 4(%rsp)
    mov %ecx, %r15d
    mov %rsp, %rdi
    call open_files
    test %rax, %rax
    js .Lrs_done
    call apply_alias
    mov (%rbx), %rdi
    mov $'/', %esi
    call strchr
    mov %rax, %rbp                      # non-zero: explicit path
    mov (%rbx), %rdx
    lea pathbuf(%rip), %rdi
    test %rbp, %rbp
    jnz 4f
    STR %rsi, "/bin"
    call path_join
    jmp 5f
4:  mov %rdx, %rsi
    mov $256, %edx
    call strlcpy
5:  call do_spawn
    cmp $-ENOEXEC, %rax
    jne 6f
    call is_text                        # not a program: a script perhaps
    mov $-ENOEXEC, %rax
    jc 6f
    mov STG_ARGC(%rbx), %rcx
    cmp $MAXWORDS, %rcx
    jae 6f
51: mov -8(%rbx,%rcx,8), %rdx
    mov %rdx, (%rbx,%rcx,8)
    dec %rcx
    jnz 51b
    STR %rdx, "/bin/sh"
    mov %rdx, (%rbx)
    lea pathbuf(%rip), %rdi
    mov %rdx, %rsi
    mov $16, %edx
    call strlcpy
    call do_spawn
6:  test %rax, %rax
    jns .Lrs_done
    mov %rax, %rsi
    movl $126, status(%rip)
    cmp $-ENOENT, %rsi
    jne 7f
    movl $127, status(%rip)
    test %rbp, %rbp
    jnz 7f
    mov (%rbx), %rsi
    STR %rdi, "sh: %s: command not found\n"
    call eprintf
    jmp 8f
7:  mov (%rbx), %rdi
    call perr
8:  mov $-1, %rax
    jmp .Lrs_done
.Lrs_done:
    mov %rax, %rbx
    mov %rsp, %rdi
    call close_files
    mov %rbx, %rax
    add $24, %rsp
    LEAVE
    ret

# open_files(rbx stage, rdi int[6]): the first two are the input and output it
# would have, replaced here by its redirections; third its errors; then the
# files opened, for close_files.  Our own messages about the stage follow its
# errors.  -> rax negative after a complaint
open_files:
    push %rbp
    mov %rdi, %rbp
    movl $2, 8(%rbp)
    movq $-1, 12(%rbp)
    movl $-1, 20(%rbp)
    mov STG_IN(%rbx), %rdi
    test %rdi, %rdi
    jz 1f
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js 8f
    mov %eax, (%rbp)
    mov %eax, 12(%rbp)
1:  mov STG_OUT(%rbx), %rdi
    test %rdi, %rdi
    jz 3f
    mov $O_WRITE|O_CREATE|O_TRUNC, %esi
    cmpq $0, STG_APP(%rbx)
    je 2f
    mov $O_WRITE|O_CREATE|O_APPEND, %esi
2:  SYS OPEN
    test %rax, %rax
    js 8f
    mov %eax, 4(%rbp)
    mov %eax, 16(%rbp)
3:  mov STG_ERR(%rbx), %rdi
    test %rdi, %rdi
    jz 4f
    mov 4(%rbp), %eax
    mov %eax, 8(%rbp)
    cmp $1, %rdi                        # 2>&1
    je 4f
    mov $O_WRITE|O_CREATE|O_TRUNC, %esi
    SYS OPEN
    test %rax, %rax
    js 8f
    mov %eax, 8(%rbp)
    mov %eax, 20(%rbp)
4:  mov 8(%rbp), %eax
    mov %eax, err_fd(%rip)
    xor %eax, %eax
    pop %rbp
    ret
8:  mov %rax, %rsi                      # rdi still holds the name
    call perr
    movl $1, status(%rip)
    mov $-1, %rax
    pop %rbp
    ret

close_files:                            # rdi int[6]
    push %rbx
    mov %rdi, %rbx
    movl $1, out_fd(%rip)
    movl $2, err_fd(%rip)
    mov 12(%rbx), %edi
    call close_extra
    mov 16(%rbx), %edi
    call close_extra
    mov 20(%rbx), %edi
    call close_extra
    pop %rbx
    ret

is_text:                                # file pathbuf -> CF when it is binary
    lea pathbuf(%rip), %rdi
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js 8f
    push %rax
    mov %eax, %edi
    lea numbuf(%rip), %rsi
    mov $32, %edx
    SYS READ
    pop %rdi
    push %rax
    SYS CLOSE
    pop %rcx
    test %rcx, %rcx
    js 8f
    jz 9f
    lea numbuf(%rip), %rdi
    xor %eax, %eax
    repne scasb
    je 8f
9:  clc
    ret
8:  stc
    ret
do_spawn:                               # uses run_stage's frame
    lea pathbuf(%rip), %rdi
    mov %rbx, %rsi
    lea 8(%rsp), %rdx
    mov %r15d, %r10d                    # SP_BG == 1
    mov $CAP_ALL, %r8d
    SYS SPAWN
    ret

# --- built-ins ---------------------------------------------------------------

.section .rodata
.balign 16
builtins:
    .macro BI n
    .long .Lbi_\n - builtins
    .ascii "\n"
    .byte 0
    .balign 16
    .endm
    .balign 16
    BI cd
    BI exit
    BI history
    BI set
    BI unset
    BI source
    BI true
    BI false
    BI wait
    BI test
    .long .Lbi_test - builtins
    .asciz "["
    .balign 16
    .long .Lbi_source - builtins
    .asciz "."
    .balign 16
    .long 0
.section .text.run_text

# find_builtin(rbx stage) -> rax its code, 0 when it is a program
find_builtin:
    push %r12
    cmpq $1, STG_ARGC(%rbx)
    jne 1f
    mov (%rbx), %rdi
    call is_assignment
    test %rax, %rax
    lea .Lbi_assign(%rip), %rax
    jnz 4f
1:  lea builtins(%rip), %r12
2:  xor %eax, %eax
    cmpl $0, (%r12)
    je 4f
    lea 4(%r12), %rdi
    mov (%rbx), %rsi
    call streq
    je 3f
    add $16, %r12
    jmp 2b
3:  movslq (%r12), %rax
    lea builtins(%rip), %rcx
    add %rcx, %rax
4:  pop %r12
    ret

# run_builtin(rdi stage, esi output): in the shell itself; sets status
run_builtin:
    ENTER
    sub $24, %rsp
    mov %rdi, %rbx
    movl $0, (%rsp)
    mov %esi, 4(%rsp)
    mov %rsp, %rdi
    call open_files
    test %rax, %rax
    js .Lbi_done
    mov 4(%rsp), %eax
    mov %eax, out_fd(%rip)
    mov status(%rip), %ebp              # before this command
    mov STG_ARGC(%rbx), %r14
    call find_builtin
    lea .Lbi_assign(%rip), %rcx
    cmp %rcx, %rax
    je 1f
    movl $0, status(%rip)
1:  jmp *%rax
.Lbi_done:
    mov %rsp, %rdi
    call close_files
    add $24, %rsp
    LEAVE
    ret

.Lbi_assign:                            # NAME=value
    mov (%rbx), %rdi
    call is_assignment
    movb $0, (%rax)
    lea 1(%rax), %rsi
    cmpl $0, sub_ran(%rip)              # NAME=$(command) keeps its status
    jne 1f
    movl $0, status(%rip)
1:  call set_var
    jmp .Lbi_done
.Lbi_true:
    jmp .Lbi_done
.Lbi_test:                              # test WORDS or [ WORDS ]
    mov (%rbx), %rdi
    cmpb $'[', (%rdi)
    jne 1f
    mov -8(%rbx,%r14,8), %rdi
    cmpw $']', (%rdi)
    jne 2f
    dec %r14d
1:  lea 8(%rbx), %rdi
    lea -1(%r14), %esi
    call cond_eval
    mov %eax, status(%rip)
    cmp $2, %eax
    jne .Lbi_done
2:  STR %rdi, "sh: test: cannot understand that (see: help test)\n"
    call eprintf
    movl $2, status(%rip)
    jmp .Lbi_done
.Lbi_false:
    movl $1, status(%rip)
    jmp .Lbi_done
.Lbi_cd:
    lea home(%rip), %rdi
    cmp $2, %r14
    jb 1f
    mov 8(%rbx), %rdi
    cmpw $'-', (%rdi)                   # "cd -": where we were before
    jne 1f
    lea oldpwd(%rip), %rdi
    cmpb $0, (%rdi)
    je .Lbi_done
    call print
    mov $10, %edi
    call putc
    lea oldpwd(%rip), %rdi
1:  mov %rdi, %r12
    lea newpwd(%rip), %rdi
    mov $256, %esi
    SYS GETCWD
    mov %r12, %rdi
    SYS CHDIR
    test %rax, %rax
    js 2f
    lea oldpwd(%rip), %rdi
    lea newpwd(%rip), %rsi
    mov $256, %edx
    call strlcpy
    jmp .Lbi_done
2:  mov %r12, %rdi
    mov %rax, %rsi
    call perr
    movl $1, status(%rip)
    jmp .Lbi_done
.Lbi_exit:
    movb $1, quit(%rip)
    mov %ebp, status(%rip)
    cmp $2, %r14
    jb .Lbi_done
    mov 8(%rbx), %rdi
    call parse_num
    jc .Lbi_done
    movzbl %al, %eax
    mov %eax, status(%rip)
    jmp .Lbi_done
.Lbi_history:
    mov $32, %r12d
1:  mov %r12, %rdi
    call rl_history_get
    test %rax, %rax
    jz 2f
    mov rl_hcount(%rip), %rsi
    sub %r12, %rsi
    inc %rsi
    mov %rax, %rdx
    PRINTF "%4u  %s\n"
2:  dec %r12
    jnz 1b
    jmp .Lbi_done
.Lbi_set:
    lea vars(%rip), %r12
    mov $NVAR, %r13d
1:  cmpb $0, (%r12)
    je 2f
    mov %r12, %rsi
    lea VNAME(%r12), %rdx
    PRINTF "%s=%s\n"
2:  add $VARSZ, %r12
    dec %r13d
    jnz 1b
    jmp .Lbi_done
.Lbi_unset:
    cmp $2, %r14
    jb .Lbi_done
    mov 8(%rbx), %rdi
    call find_var
    test %rax, %rax
    jz .Lbi_done
    movb $0, (%rax)
    jmp .Lbi_done
.Lbi_source:
    cmp $2, %r14
    jb .Lbi_done
    mov STG_OUT(%rbx), %rax             # its commands use the same tables:
    or STG_ERR(%rbx), %rax              # only alone and as it is
    or STG_IN(%rbx), %rax
    jnz 2f
    cmpl $1, nstage(%rip)
    jne 2f
    mov 8(%rbx), %r12
    mov %r12, %rdi
    call slurp
    test %rax, %rax
    js 1f
    mov %rax, %rdi
    lea (%rax,%rdx), %rsi
    call run_source
    jmp .Lbi_done
1:  mov %r12, %rdi
    mov %rax, %rsi
    call perr
    movl $1, status(%rip)
    jmp .Lbi_done
2:  STR %rdi, "sh: source works alone only; use sh FILE in pipelines\n"
    call eprintf
    movl $1, status(%rip)
    jmp .Lbi_done
.Lbi_wait:                              # all background jobs
    mov $-1, %rdi
    xor %esi, %esi
    xor %edx, %edx
    SYS WAIT
    test %rax, %rax
    jns .Lbi_wait
    jmp .Lbi_done

# --- completion --------------------------------------------------------------

# complete(rdi line, rsi cursor): the TAB key
complete:
    ENTER
    mov %rdi, %rbx
    mov %rsi, %r12
    mov %rsi, %r13                      # start of the word
1:  test %r13, %r13
    jz 3f
    movzbl -1(%rbx,%r13), %eax
    call is_break
    je 2f
    dec %r13
    jmp 1b
2:  mov %r13, %rcx                      # command position?
21: test %rcx, %rcx
    jz 3f
    movzbl -1(%rbx,%rcx), %eax
    cmp $' ', %al
    jne 22f
    dec %rcx
    jmp 21b
22: xor %r15d, %r15d
    cmp $'|', %al
    je 3f
    cmp $';', %al
    je 3f
    cmp $'&', %al
    jne 4f
3:  mov $1, %r15d
4:  mov %r12, %rcx
    sub %r13, %rcx
    cmp $200, %rcx
    ja 99f
    lea c_word(%rip), %rdi
    lea (%rbx,%r13), %rsi
    rep movsb
    movb $0, (%rdi)
    lea c_word(%rip), %rdi
    call basename
    mov %rax, %rbp                      # prefix to match
    lea c_word(%rip), %rcx
    cmp %rcx, %rbp
    jne 5f
    STR %rsi, "/bin"
    test %r15d, %r15d
    jnz 6f
    STR %rsi, "."
    jmp 6f
5:  xor %r15d, %r15d
    lea c_word(%rip), %rsi              # directory part, with ~
    cmpb $'~', (%rsi)
    jne 51f
    cmpb $'/', 1(%rsi)
    jne 51f
    lea pathbuf(%rip), %rdi
    lea home(%rip), %rsi
    lea c_word+2(%rip), %rdx
    call path_join
    lea pathbuf(%rip), %rdi
    jmp 52f
51: lea pathbuf(%rip), %rdi
    mov $256, %edx
    call strlcpy
    lea pathbuf(%rip), %rdi
52: call basename
    movb $0, (%rax)
    jmp 61f
6:  lea pathbuf(%rip), %rdi
    mov $64, %edx
    call strlcpy
61: xor %r14d, %r14d                    # matches
    movb $0, c_common(%rip)
    xor %r12d, %r12d                    # pass over the names
    xor %edi, %edi
    call each_match
    test %r14d, %r14d
    jz 99f
    mov %rbp, %rdi
    call strlen
    mov %rax, %r13
    lea c_common(%rip), %rdi
    call strlen
    sub %r13, %rax
    jz 7f
    lea c_common(%rip), %rdi
    add %r13, %rdi
    mov %rax, %rsi
    call rl_insert
    cmp $1, %r14d
    jne 99f
    jmp 71f
7:  cmp $1, %r14d
    jne 8f
71: STR %rdi, " "
    cmpw $T_DIR, dent+DE_TYPE(%rip)
    jne 72f
    STR %rdi, "/"
72: mov $1, %esi
    call rl_insert
    jmp 99f
8:  cmpl $2, rl_tabs(%rip)
    jb 99f
    mov $10, %edi
    call putc
    mov $1, %edi
    call each_match
    mov $10, %edi
    call putc
99: LEAVE
    ret

is_break:                               # al: ZF when it separates words
    cmp $' ', %al
    je 1f
    cmp $'|', %al
    je 1f
    cmp $';', %al
    je 1f
    cmp $'&', %al
    je 1f
    cmp $'<', %al
    je 1f
    cmp $'>', %al
    je 1f
    cmp $'=', %al
1:  ret

# each_match(edi 0 count and find the common prefix, 1 print).  Uses rbp
# prefix, r14 count, r15 command flag.  With one match dent describes it.
each_match:
    push %rbx
    push %r12
    push %r13
    mov %edi, %r13d
    xor %r12d, %r12d
    sub $DE_SIZEOF, %rsp
    test %r15d, %r15d                   # shell built-ins first
    jz 3f
    lea builtins(%rip), %rbx
1:  cmpl $0, (%rbx)
    je 3f
    lea 4(%rbx), %rdi
    call .Lem_name
    jne 2f
    movw $T_FILE, dent+DE_TYPE(%rip)
2:  add $16, %rbx
    jmp 1b
3:  lea pathbuf(%rip), %rdi
    mov %r12, %rsi
    mov %rsp, %rdx
    SYS READDIR
    test %rax, %rax
    jle 4f
    mov %rax, %r12
    lea DE_NAME(%rsp), %rdi
    cmpb $'.', (%rdi)
    jne 31f
    cmpb $'.', (%rbp)
    jne 3b
31: call .Lem_name
    jne 3b
    movzwl DE_TYPE(%rsp), %eax
    mov %ax, dent+DE_TYPE(%rip)
    jmp 3b
4:  add $DE_SIZEOF, %rsp
    pop %r13
    pop %r12
    pop %rbx
    ret
.Lem_name:                              # rdi candidate; ZF when it matched
    mov %rbp, %rsi
    mov %rdi, %rdx
1:  mov (%rsi), %al
    test %al, %al
    jz 2f
    cmp (%rdx), %al
    jne 9f
    inc %rsi
    inc %rdx
    jmp 1b
2:  test %r13d, %r13d
    jnz 6f
    inc %r14d
    lea c_common(%rip), %rsi
    cmp $1, %r14d
    jne 3f
    xchg %rdi, %rsi
    mov $60, %edx
    call strlcpy
    jmp 8f
3:  mov (%rsi), %al                     # shorten to the common prefix
    test %al, %al
    jz 8f
    cmp (%rdi), %al
    jne 4f
    inc %rsi
    inc %rdi
    jmp 3b
4:  movb $0, (%rsi)
    jmp 8f
6:  mov %rdi, %rsi
    PRINTF "%-16s"
8:  xor %eax, %eax
9:  ret
