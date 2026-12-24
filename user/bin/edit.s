# edit FILE - full-screen text editor, 80 x 24.
#
#   ^S save   ^Q quit   ^F find   ^N next match   ^G go to line   ^Z undo
#   ^K cut line   ^U paste   ^B build with asm   ^R build and run
# Sources ending in .s are coloured.  Only screen cells that changed are sent
# to the terminal, so it stays usable on a serial line.
.include "user.inc"

.set COLS, 80
.set ROWS, 24
.set TEXTROWS, 22
.set UNDOSZ, 262144
.set CLIPSZ, 65536

# colours: index into sgr
.set C_TEXT, 0
.set C_COMMENT, 1
.set C_DIRECTIVE, 2
.set C_LABEL, 3
.set C_REGISTER, 4
.set C_NUMBER, 5
.set C_STRING, 6
.set C_BAR, 7
.set C_ALERT, 8

BSS buf, 8                              # text and its size
BSS len, 8
BSS cap, 8
BSS pos, 8                              # cursor
BSS top, 8                              # first visible line: offset, number
BSS topline, 8
BSS left, 8                             # horizontal scroll
BSS goal, 8                             # column wanted by up and down
BSS keep_goal, 8
BSS dirty, 8
BSS colour, 8
BSS path, 8
BSS crow, 8                             # cursor on the screen
BSS ccol, 8
BSS new, ROWS*COLS*2                    # character, colour
BSS old, ROWS*COLS*2
BSS obuf, 40000
BSS msg, 128
BSS msg_alert, 8
BSS input, 128
BSS needle, 128
BSS clip, 8
BSS clip_len, 8
BSS clip_more, 8                        # last command was a cut too
BSS undo, 8
BSS undo_len, 8
BSS undoing, 8
BSS typing, 8                           # last edit was a typed character
BSS info, DE_SIZEOF
BSS tmpname, 300
BSS outname, 300
BSS pfds, 16
BSS sfds, 16
BSS quit_armed, 8

FN main
    push %rbx
    push %r12
    cmp $2, %rdi
    jne 8f
    mov 8(%rsi), %rbx
    mov %rbx, path(%rip)
    xor %edi, %edi
    call isatty
    test %eax, %eax
    jz 7f
    mov %rbx, %rdi
    call strlen
    cmp $2, %rax
    jb 1f
    cmpw $0x732e, -2(%rbx,%rax)         # ".s"
    sete colour(%rip)
1:  mov $UNDOSZ, %edi
    SYS ALLOC
    mov %rax, undo(%rip)
    mov $CLIPSZ, %edi
    SYS ALLOC
    mov %rax, clip(%rip)
    test %rax, %rax
    js 6f
    mov %rbx, %rdi
    call slurp
    cmp $-ENOENT, %rax
    jne 2f
    STR %rdi, "new file"
    call say
    xor %edx, %edx
    jmp 3f
2:  test %rax, %rax
    js 5f
    mov %rax, buf(%rip)                 # text is copied into a buffer with
3:  mov %rdx, len(%rip)                 # room to grow
    mov %rdx, %rdi
    call grow
    mov $1, %edi
    SYS TTYMODE
    PRINT "\033[0m\033[2J"
    call forget_screen
    cmpb $0, msg(%rip)
    jne 4f
    STR %rdi, "^S save  ^Q quit  ^F find  ^G line  ^K cut  ^U paste  ^Z undo  ^B build  ^R run"
    call say
4:  call render
    call getkey
    call command
    test %eax, %eax
    jz 4b
    PRINT "\033[0m\033[2J\033[H"
    xor %edi, %edi
    SYS TTYMODE
    xor %eax, %eax
    pop %r12
    pop %rbx
    ret
5:  mov %rbx, %rdi
    mov %rax, %rsi
    call perr
    pop %r12
    pop %rbx
    ret
6:  DIE "edit: out of memory\n"
7:  DIE "edit: needs a terminal\n"
8:  DIE "usage: edit FILE\n"

# say(rdi text): message for the bottom line
say:
    movb $0, msg_alert(%rip)
    mov %rdi, %rsi
    lea msg(%rip), %rdi
    mov $COLS, %edx
    jmp strlcpy
alert:
    call say
    movb $1, msg_alert(%rip)
    ret
say_error:                              # rax -errno
    mov %rax, %rdi
    call errstr
    mov %rax, %rdi
    jmp alert

# --- text --------------------------------------------------------------------

line_start:                             # rax offset -> rax start of its line
    mov buf(%rip), %rcx
1:  test %rax, %rax
    jz 2f
    cmpb $10, -1(%rcx,%rax)
    je 2f
    dec %rax
    jmp 1b
2:  ret
line_end:                               # rax offset -> rax its newline or end
    mov buf(%rip), %rcx
1:  cmp len(%rip), %rax
    jae 2f
    cmpb $10, (%rcx,%rax)
    je 2f
    inc %rax
    jmp 1b
2:  ret
count_lines:                            # newlines in [rax, rdx) -> rax
    mov buf(%rip), %rcx
    xor %esi, %esi
1:  cmp %rdx, %rax
    jae 2f
    cmpb $10, (%rcx,%rax)
    lea 1(%rax), %rax
    jne 1b
    inc %rsi
    jmp 1b
2:  mov %rsi, %rax
    ret
column:                                 # -> rax screen column of the cursor
    push %rbx
    mov pos(%rip), %rax
    call line_start
    xor %ebx, %ebx
1:  cmp pos(%rip), %rax
    jae 3f
    cmpb $9, (%rcx,%rax)
    jne 2f
    or $7, %rbx
2:  inc %rbx
    inc %rax
    jmp 1b
3:  mov %rbx, %rax
    pop %rbx
    ret
to_column:                              # rax line start: cursor to "goal"
    mov buf(%rip), %rcx
    xor %edx, %edx
1:  cmp len(%rip), %rax
    jae 3f
    cmpb $10, (%rcx,%rax)
    je 3f
    cmp goal(%rip), %rdx
    jae 3f
    cmpb $9, (%rcx,%rax)
    jne 2f
    or $7, %rdx
2:  inc %rdx
    inc %rax
    jmp 1b
3:  mov %rax, pos(%rip)
    ret

# grow(rdi bytes needed): make sure the buffer holds them
grow:
    push %rbx
    cmp cap(%rip), %rdi
    jb 9f
    lea 65536(%rdi,%rdi), %rbx
    mov %rbx, %rdi
    SYS ALLOC
    test %rax, %rax
    js 8f
    mov %rbx, cap(%rip)
    mov %rax, %rbx
    mov %rax, %rdi
    mov buf(%rip), %rsi
    mov len(%rip), %rcx
    test %rsi, %rsi
    jz 1f
    rep movsb
1:  mov %rbx, buf(%rip)
9:  clc
    pop %rbx
    ret
8:  STR %rdi, "out of memory"
    call alert
    stc
    pop %rbx
    ret

# insert(rsi text, rdx length) at the cursor
insert:
    push %rbx
    push %r12
    push %r13
    mov %rsi, %rbx
    mov %rdx, %r12
    test %rdx, %rdx
    jz 9f
    mov len(%rip), %rdi
    add %rdx, %rdi
    call grow
    jc 9f
    mov buf(%rip), %rsi
    add pos(%rip), %rsi
    lea (%rsi,%r12), %rdi
    mov len(%rip), %rdx
    sub pos(%rip), %rdx
    call memmove
    mov buf(%rip), %rdi
    add pos(%rip), %rdi
    mov %rbx, %rsi
    mov %r12, %rcx
    rep movsb
    mov pos(%rip), %rdi
    mov %r12, %rsi
    xor %edx, %edx
    call record
    add %r12, len(%rip)
    add %r12, pos(%rip)
    movb $1, dirty(%rip)
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# erase(rdi offset, rsi length); the cursor ends up there
erase:
    push %rbx
    push %r12
    mov %rdi, %rbx
    mov %rsi, %r12
    test %rsi, %rsi
    jz 9f
    mov buf(%rip), %rdx
    add %rdi, %rdx
    call record
    mov buf(%rip), %rdi
    add %rbx, %rdi
    lea (%rdi,%r12), %rsi
    mov len(%rip), %rdx
    sub %rbx, %rdx
    sub %r12, %rdx
    call memmove
    sub %r12, len(%rip)
    mov %rbx, pos(%rip)
    movb $1, dirty(%rip)
9:  pop %r12
    pop %rbx
    ret

# record(rdi offset, rsi length, rdx deleted text or 0): undo journal, a stack
# of {text, offset, length, deleted?}.  A full journal starts over.
record:
    cmpb $0, undoing(%rip)
    jne 9f
    mov undo(%rip), %r8
    mov undo_len(%rip), %r9
    test %rdx, %rdx                     # join characters typed in a row
    jnz 1f
    cmpb $0, typing(%rip)
    je 1f
    cmp $24, %r9
    jb 1f
    cmpq $0, -8(%r8,%r9)
    jne 1f
    mov -24(%r8,%r9), %rax
    add -16(%r8,%r9), %rax
    cmp %rdi, %rax
    jne 1f
    add %rsi, -16(%r8,%r9)
    ret
1:  lea 24(%r9,%rsi), %rax
    cmp $UNDOSZ, %rax
    jbe 2f
    xor %r9d, %r9d
    lea 24(%rsi), %rax
    cmp $UNDOSZ, %rax
    ja 8f
2:  add %r9, %r8
    test %rdx, %rdx
    jz 3f
    push %rsi
    push %rdi
    mov %rsi, %rcx
    mov %r8, %rdi
    mov %rdx, %rsi
    rep movsb
    mov %rdi, %r8
    pop %rdi
    pop %rsi
    add %rsi, %r9
3:  mov %rdi, (%r8)
    mov %rsi, 8(%r8)
    mov %rdx, 16(%r8)
    add $24, %r9
8:  mov %r9, undo_len(%rip)
9:  ret

undo_last:
    mov undo_len(%rip), %rax
    test %rax, %rax
    jnz 1f
    STR %rdi, "nothing to undo"
    jmp say
1:  mov undo(%rip), %rcx
    add %rax, %rcx
    mov -24(%rcx), %rdi
    mov -16(%rcx), %rsi
    movb $1, undoing(%rip)
    subq $24, undo_len(%rip)
    cmpq $0, -8(%rcx)
    jne 2f
    call erase
    jmp 3f
2:  sub %rsi, undo_len(%rip)
    mov %rdi, pos(%rip)
    mov %rsi, %rdx
    neg %rsi
    lea -24(%rcx,%rsi), %rsi
    call insert
3:  movb $0, undoing(%rip)
    ret

# --- commands ----------------------------------------------------------------

# command(eax key) -> eax non-zero to leave
command:
    push %rbx
    push %r12
    mov %eax, %ebx
    cmpb $0, keep_goal(%rip)            # vertical movement keeps its column
    jne 1f
    call column
    mov %rax, goal(%rip)
1:  movb $0, keep_goal(%rip)
    cmp $17, %ebx                       # ^Q asks once
    je 2f
    movb $0, quit_armed(%rip)
2:  cmp $11, %ebx
    je 3f
    movb $0, clip_more(%rip)
3:  movb $0, msg(%rip)
    lea keys(%rip), %rcx
4:  movzwl (%rcx), %eax
    test %eax, %eax
    jz 5f
    movslq 4(%rcx), %rdx
    add $8, %rcx
    cmp %eax, %ebx
    jne 4b
    movb $0, typing(%rip)
    lea keys(%rip), %rcx
    add %rcx, %rdx
    call *%rdx
    jmp 9f
5:  cmp $32, %ebx                       # ordinary text
    jb 8f
    cmp $126, %ebx
    ja 8f
    push %rbx
    mov %rsp, %rsi
    mov $1, %edx
    call insert
    pop %rbx
    movb $1, typing(%rip)
8:  xor %eax, %eax
9:  pop %r12
    pop %rbx
    ret

k_left:
    cmpq $0, pos(%rip)
    je zero
    decq pos(%rip)
zero:
    xor %eax, %eax
    ret
k_right:
    mov pos(%rip), %rax
    cmp len(%rip), %rax
    jae zero
    incq pos(%rip)
    jmp zero
k_up:
    mov $1, %r12d
up_lines:                               # r12 lines
    movb $1, keep_goal(%rip)
    mov pos(%rip), %rax
    call line_start
1:  test %rax, %rax
    jz 2f
    dec %rax
    call line_start
    dec %r12d
    jnz 1b
2:  call to_column
    jmp zero
k_down:
    mov $1, %r12d
down_lines:
    movb $1, keep_goal(%rip)
    mov pos(%rip), %rax
1:  push %rax
    call line_end
    pop %rdx
    cmp len(%rip), %rax
    jae 3f
    inc %rax
    dec %r12d
    jnz 1b
2:  call to_column
    jmp zero
3:  mov %rdx, %rax                      # already on the last line
    call line_start
    jmp 2b
k_pgup:
    mov $TEXTROWS-1, %r12d
    jmp up_lines
k_pgdn:
    mov $TEXTROWS-1, %r12d
    jmp down_lines
k_home:                                 # first the indentation, then column 1
    mov pos(%rip), %rax
    call line_start
    mov %rax, %rdx
1:  cmp len(%rip), %rdx
    jae 2f
    cmpb $' ', (%rcx,%rdx)
    jne 2f
    inc %rdx
    jmp 1b
2:  cmp pos(%rip), %rdx
    je 3f
    mov %rdx, %rax
3:  mov %rax, pos(%rip)
    jmp zero
k_end:
    mov pos(%rip), %rax
    call line_end
    mov %rax, pos(%rip)
    jmp zero
k_backspace:
    mov pos(%rip), %rdi
    test %rdi, %rdi
    jz zero
    dec %rdi
    jmp 1f
k_delete:
    mov pos(%rip), %rdi
    cmp len(%rip), %rdi
    jae zero
1:  mov $1, %esi
    call erase
    jmp zero
k_enter:                                # new line with the same indentation
    push %rbx
    mov pos(%rip), %rax
    call line_start
    lea input(%rip), %rsi
    movb $10, (%rsi)
    mov $1, %edx
1:  cmp pos(%rip), %rax
    jae 2f
    mov (%rcx,%rax), %bl
    cmp $' ', %bl
    je 11f
    cmp $9, %bl
    jne 2f
11: cmp $100, %edx
    jae 2f
    mov %bl, (%rsi,%rdx)
    inc %edx
    inc %rax
    jmp 1b
2:  call insert
    pop %rbx
    jmp zero
k_tab:                                  # spaces to the next multiple of four
    call column
    and $3, %eax
    mov $4, %edx
    sub %eax, %edx
    STR %rsi, "    "
    call insert
    jmp zero
k_undo:
    call undo_last
    jmp zero
k_redraw:
    PRINT "\033[0m\033[2J"
    call forget_screen
    jmp zero

k_cut:                                  # lines cut in a row are collected
    cmpb $0, clip_more(%rip)
    jne 1f
    movq $0, clip_len(%rip)
1:  movb $1, clip_more(%rip)
    mov pos(%rip), %rax
    call line_start
    mov %rax, %rdi
    call line_end
    cmp len(%rip), %rax
    jae 2f
    inc %rax                            # with its newline
2:  mov %rax, %rsi
    sub %rdi, %rsi
    mov clip_len(%rip), %rdx
    add %rsi, %rdx
    cmp $CLIPSZ, %rdx
    ja 3f
    push %rdi
    push %rsi
    mov %rsi, %rcx
    mov buf(%rip), %rsi
    add %rdi, %rsi
    mov clip(%rip), %rdi
    add clip_len(%rip), %rdi
    rep movsb
    mov %rdx, clip_len(%rip)
    pop %rsi
    pop %rdi
    call erase
    jmp zero
3:  STR %rdi, "the clipboard is full"
    call alert
    jmp zero
k_paste:
    mov clip(%rip), %rsi
    mov clip_len(%rip), %rdx
    call insert
    jmp zero

k_goto:
    STR %rdi, "Go to line: "
    call ask
    jc zero
    lea input(%rip), %rdi
    call parse_num
    jc zero
goto_line:                              # rax line number
    mov %rax, %rdi
    xor %eax, %eax
    mov buf(%rip), %rcx
1:  cmp $1, %rdi
    jbe 2f
    call line_end
    cmp len(%rip), %rax
    jae 2f
    inc %rax
    dec %rdi
    jmp 1b
2:  mov %rax, pos(%rip)
    jmp zero

k_find:
    STR %rdi, "Find: "
    call ask
    jc zero
    cmpb $0, input(%rip)
    je k_next
    lea needle(%rip), %rdi
    lea input(%rip), %rsi
    mov $128, %edx
    call strlcpy
k_next:
    push %rbx
    push %rbp
    lea needle(%rip), %rdi
    call strlen
    mov %rax, %rbx
    test %rax, %rax
    jz 8f
    mov pos(%rip), %rbp                 # search on from the cursor, then from
    mov len(%rip), %rdx                 # the start of the text
    inc %rdx
1:  dec %rdx
    js 7f
    inc %rbp
    cmp len(%rip), %rbp
    jb 2f
    xor %ebp, %ebp
2:  lea (%rbp,%rbx), %rax
    cmp len(%rip), %rax
    ja 1b
    mov buf(%rip), %rsi
    add %rbp, %rsi
    lea needle(%rip), %rdi
    mov %rbx, %rcx
    repe cmpsb
    jne 1b
    mov %rbp, pos(%rip)
    jmp 8f
7:  STR %rdi, "not found"
    call alert
8:  pop %rbp
    pop %rbx
    jmp zero

k_save:
    call save
    jmp zero
k_quit:
    cmpb $0, dirty(%rip)
    je 1f
    cmpb $0, quit_armed(%rip)
    jne 1f
    movb $1, quit_armed(%rip)
    STR %rdi, "unsaved changes: ^S saves them, ^Q again throws them away"
    call alert
    jmp zero
1:  mov $1, %eax
    ret

# save() -> CF on failure.  Our own files are replaced in one step, so a crash
# cannot leave half a file behind.
save:
    push %rbx
    push %r12
    mov path(%rip), %rbx
    mov $0644, %r12d
    mov %rbx, %rdi
    lea info(%rip), %rsi
    SYS STAT
    cmp $-ENOENT, %rax
    je 1f
    test %rax, %rax
    js 8f
    movzwl info+DE_MODE(%rip), %r12d
    call eff_uid
    cmp info+DE_UID(%rip), %eax
    jne 3f
1:  lea tmpname(%rip), %rdi
    mov $300, %esi
    STR %rdx, "%s.new"
    mov %rbx, %rcx
    call sprintf
    lea tmpname(%rip), %rdi
    mov buf(%rip), %rsi
    mov len(%rip), %rdx
    mov $O_PRIVATE, %ecx
    call write_file
    test %rax, %rax
    js 2f
    lea tmpname(%rip), %rdi
    mov %r12d, %esi
    and $0777, %esi
    SYS CHMOD
    lea tmpname(%rip), %rdi
    mov %rbx, %rsi
    SYS RENAME
    test %rax, %rax
    jns 4f
2:  push %rax                           # clean up, then write directly: the
    lea tmpname(%rip), %rdi             # directory may be read-only
    SYS UNLINK
    pop %rax
    cmp $-EACCES, %rax
    jne 8f
3:  mov %rbx, %rdi
    mov buf(%rip), %rsi
    mov len(%rip), %rdx
    xor %ecx, %ecx
    call write_file
    test %rax, %rax
    js 8f
4:  movb $0, dirty(%rip)
    lea msg(%rip), %rdi
    mov $COLS, %esi
    STR %rdx, "saved %u bytes"
    mov len(%rip), %rcx
    call sprintf
    movb $0, msg_alert(%rip)
    clc
    jmp 9f
8:  call say_error
    stc
9:  pop %r12
    pop %rbx
    ret

# build() -> CF unless an up-to-date program exists; its name is in outname.
# The first error message moves the cursor to its line.
build:
    push %rbx
    push %r12
    cmpb $0, colour(%rip)
    jne 1f
    STR %rdi, "only .s files can be built"
    call alert
    jmp 8f
1:  call save
    jc 9f
    lea outname(%rip), %rdi
    mov path(%rip), %rsi
    mov $300, %edx
    call strlcpy
    lea outname(%rip), %rdi
    movb $0, -2(%rdi,%rax)
    lea pfds(%rip), %rdi
    SYS PIPE
    test %rax, %rax
    js 7f
    movl $-1, sfds(%rip)
    movl $-1, sfds+4(%rip)
    mov pfds+4(%rip), %eax
    mov %eax, sfds+8(%rip)
    pushq $0
    push path(%rip)
    STR %rax, "asm"
    push %rax
    mov %rsp, %rsi
    STR %rdi, "/bin/asm"
    lea sfds(%rip), %rdx
    xor %r10d, %r10d
    mov $CAP_READ|CAP_WRITE, %r8d
    SYS SPAWN
    add $24, %rsp
    mov %rax, %r12
    mov pfds+4(%rip), %edi
    SYS CLOSE
    xor %ebx, %ebx                      # collect the messages
2:  mov pfds(%rip), %edi
    lea obuf(%rip), %rsi
    add %rbx, %rsi
    mov $4000, %edx
    sub %ebx, %edx
    jnz 3f
    lea tmpname(%rip), %rsi             # enough: throw the rest away
    mov $256, %edx
    SYS READ
    test %rax, %rax
    jg 2b
    jmp 4f
3:  SYS READ
    test %rax, %rax
    jle 4f
    add %rax, %rbx
    jmp 2b
4:  lea obuf(%rip), %rax
    movb $0, (%rax,%rbx)
    mov pfds(%rip), %edi
    SYS CLOSE
    mov %r12, %rax
    test %rax, %rax
    js 7f
    mov %r12d, %edi
    call wait_for
    test %eax, %eax
    jnz 5f
    lea msg(%rip), %rdi
    mov $COLS, %esi
    STR %rdx, "built %s"
    lea outname(%rip), %rcx
    call sprintf
    movb $0, msg_alert(%rip)
    clc
    jmp 9f
5:  lea obuf(%rip), %rdi                # "file:line: message"
    mov $10, %esi
    call strchr
    test %rax, %rax
    jz 51f
    movb $0, (%rax)
51: lea obuf(%rip), %rdi
    call alert
    lea obuf(%rip), %rdi
    mov $':', %esi
    call strchr
    test %rax, %rax
    jz 8f
    lea 1(%rax), %rdi
    call scan_num
    jc 8f
    push %rdi
    call goto_line
    pop %rdi
    lea 2(%rdi), %rdi
    call alert
    jmp 8f
7:  call say_error
8:  stc
9:  pop %r12
    pop %rbx
    ret

k_build:
    call build
    jmp zero

k_run:                                  # programs, or scripts through sh
    push %rbx
    push $0
    lea outname(%rip), %rbx
    cmpb $0, colour(%rip)
    je 1f
    call build
    jc 9f
    push %rbx
    mov %rbx, %rdi
    jmp 2f
1:  call save
    jc 9f
    push path(%rip)
    STR %rax, "sh"
    push %rax
    STR %rdi, "/bin/sh"
2:  push %rdi
    PRINT "\033[0m\033[2J\033[H"
    xor %edi, %edi
    SYS TTYMODE
    pop %rdi
    mov %rsp, %rsi
    xor %edx, %edx
    call run
    test %rax, %rax
    js 3f
    mov %eax, %edi
    call wait_for
    mov %eax, %esi
    PRINTF "\n\033[7m exit status %u - press a key \033[0m"
    jmp 4f
3:  call say_error
4:  mov $4, %edi                        # what was typed for the program is not
    SYS TTYMODE                         # meant for the text
    cmpb $0, colour(%rip)               # drop the argument list
    lea 8(%rsp), %rsp
    jne 5f
    lea 8(%rsp), %rsp
5:  call getbyte
    PRINT "\033[0m\033[2J"
    call forget_screen
9:  pop %rcx
    pop %rbx
    jmp zero

# ask(rdi prompt) -> text in "input"; CF when cancelled with ^C or ESC
ask:
    push %rbx
    push %r12
    mov %rdi, %r12
    xor %ebx, %ebx
1:  lea input(%rip), %rcx
    movb $0, (%rcx,%rbx)
    mov %rcx, %r8
    mov %r12, %rcx
    lea msg(%rip), %rdi
    mov $COLS, %esi
    STR %rdx, "%s%s"
    call sprintf
    movb $0, msg_alert(%rip)
    push %rax
    call render
    pop %rax
    lea 1(%rax), %rcx                   # cursor behind the text
    lea tmpname(%rip), %rdi
    mov $32, %esi
    STR %rdx, "\033[24;%uH"
    call sprintf
    lea tmpname(%rip), %rdi
    call print
    call getbyte
    cmp $10, %eax
    je 7f
    cmp $3, %eax
    je 8f
    cmp $27, %eax
    je 8f
    cmp $8, %eax
    je 2f
    cmp $32, %eax
    jb 1b
    cmp $126, %eax
    ja 1b
    cmp $60, %ebx
    jae 1b
    lea input(%rip), %rcx
    mov %al, (%rcx,%rbx)
    inc %ebx
    jmp 1b
2:  test %ebx, %ebx
    jz 1b
    dec %ebx
    jmp 1b
7:  movb $0, msg(%rip)
    clc
    jmp 9f
8:  movb $0, msg(%rip)
    stc
9:  pop %r12
    pop %rbx
    ret

# --- display -----------------------------------------------------------------

forget_screen:                          # the terminal has been cleared
    lea old(%rip), %rdi
    mov $32, %eax
    mov $ROWS*COLS, %ecx
    rep stosw
    ret

render:
    ENTER
    mov pos(%rip), %rax                 # scroll until the cursor is visible
    call line_start
    mov %rax, %rbx                      # start of the cursor line
    mov top(%rip), %rax
    cmp len(%rip), %rax
    jbe 1f
    movq $0, top(%rip)                  # text got shorter
    movq $0, topline(%rip)
    xor %eax, %eax
1:  call line_start
    mov %rax, top(%rip)
    cmp %rax, %rbx
    jae 2f
    xor %eax, %eax                      # above: becomes the first line
    mov %rbx, %rdx
    call count_lines
    mov %rax, topline(%rip)
    mov %rbx, top(%rip)
    xor %eax, %eax
    jmp 4f
2:  mov %rbx, %rdx
    call count_lines
    cmp $TEXTROWS-1, %rax
    jbe 4f
    mov %rax, %r12                      # below: move the top down
    sub $TEXTROWS-1, %r12
3:  mov top(%rip), %rax
    call line_end
    inc %rax
    mov %rax, top(%rip)
    dec %r12
    jnz 3b
    mov $TEXTROWS-1, %eax
4:  mov %rax, crow(%rip)
    xor %eax, %eax
    mov top(%rip), %rdx
    call count_lines
    mov %rax, topline(%rip)
    call column
    mov %rax, %r13
    mov left(%rip), %rcx
    cmp %rcx, %rax
    jae 5f
    mov %rax, %rcx
    and $~7, %rcx
5:  lea COLS-1(%rcx), %rdx
    cmp %rdx, %rax
    jbe 6f
    lea -COLS+16(%rax), %rcx
    and $~7, %rcx
6:  mov %rcx, left(%rip)
    sub %rcx, %rax
    mov %rax, ccol(%rip)

    mov top(%rip), %rbx                 # text
    xor %r12d, %r12d
7:  mov %r12d, %edi
    mov %rbx, %rax
    call draw_line
    inc %rax
    mov %rax, %rbx
    inc %r12d
    cmp $TEXTROWS, %r12d
    jb 7b

    STR %r8, ""                         # status bar
    cmpb $0, dirty(%rip)
    je 8f
    STR %r8, " (modified)"
8:  lea obuf(%rip), %rdi
    mov $COLS, %esi
    mov path(%rip), %rcx
    STR %rdx, " %s%s"
    call sprintf
    mov $TEXTROWS, %edi
    mov $C_BAR, %ecx
    call draw_text
    mov topline(%rip), %rcx
    add crow(%rip), %rcx
    inc %rcx
    lea obuf(%rip), %rdi
    mov $COLS, %esi
    lea 1(%r13), %r8
    STR %rdx, "line %u  column %u "
    call sprintf
    mov $COLS, %ecx                     # right aligned over the bar
    sub %eax, %ecx
    lea new+TEXTROWS*COLS*2(%rip), %rdi
    lea (%rdi,%rcx,2), %rdi
    lea obuf(%rip), %rsi
9:  mov (%rsi), %al
    test %al, %al
    jz 10f
    mov %al, (%rdi)
    add $2, %rdi
    inc %rsi
    jmp 9b
10: lea obuf(%rip), %rdi                # message line
    lea msg(%rip), %rsi
    mov $COLS, %edx
    call strlcpy
    mov $ROWS-1, %edi
    mov $C_TEXT, %ecx
    cmpb $0, msg_alert(%rip)
    je 11f
    mov $C_ALERT, %ecx
11: call draw_text
    call flush
    LEAVE
    ret

# draw_text(edi row, ecx colour): obuf, padded to the full width
draw_text:
    imul $COLS*2, %edi, %edi
    lea new(%rip), %rax
    add %rax, %rdi
    lea obuf(%rip), %rsi
    mov $COLS, %edx
1:  mov (%rsi), %al
    test %al, %al
    jnz 2f
    mov $' ', %al
    dec %rsi
2:  inc %rsi
    cmp $32, %al
    jae 3f
    mov $'?', %al
3:  mov %al, (%rdi)
    mov %cl, 1(%rdi)
    add $2, %rdi
    dec %edx
    jnz 1b
    ret

# draw_line(edi row, rax offset, may lie beyond the end) -> rax its end
# r8 cell column, r9 colour, r10 state, r11 end of the current word
draw_line:
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    imul $COLS*2, %edi, %edi
    lea new(%rip), %rbp
    add %rdi, %rbp                      # cells of this row
    mov %rbp, %rdi
    mov $32, %edx
    mov %rax, %rbx
    mov %edx, %eax
    mov $COLS, %ecx
    rep stosw
    mov buf(%rip), %rsi
    mov len(%rip), %r12
    cmp %r12, %rbx
    jbe 1f
    movb $'~', (%rbp)                   # past the end of the text
    movb $C_COMMENT, 1(%rbp)
    jmp .Ldl_out
1:  xor %r8d, %r8d
    xor %r9d, %r9d
    xor %r10d, %r10d                    # 0 between words 1 word 2 string
    xor %r14d, %r14d                    # 3 comment; r14 previous character
.Ldl_next:
    cmp %r12, %rbx
    jae .Ldl_out
    movzbl (%rsi,%rbx), %eax
    cmp $10, %al
    je .Ldl_out
    cmpb $0, colour(%rip)
    je .Ldl_put
    cmp $3, %r10d
    je .Ldl_put
    cmp $2, %r10d
    je .Ldl_string
    call .Lwordch
    jc 2f
    xor %r10d, %r10d                    # a separator
    xor %r9d, %r9d
    cmp $'#', %al
    jne 11f
    mov $3, %r10d
    mov $C_COMMENT, %r9d
    jmp .Ldl_put
11: cmp $'"', %al
    jne .Ldl_put
    mov $2, %r10d
    mov $C_STRING, %r9d
    xor %r14d, %r14d
    jmp .Ldl_store
2:  test %r10d, %r10d                   # first character of a word?
    jnz .Ldl_put
    mov $1, %r10d
    mov $C_REGISTER, %r9d
    cmp $'%', %al
    je .Ldl_put
    mov $C_NUMBER, %r9d
    cmp $'$', %al
    je .Ldl_put
    mov %rbx, %rcx                      # NAME: is a label
3:  inc %rcx
    cmp %r12, %rcx
    jae 4f
    push %rax
    mov (%rsi,%rcx), %al
    call .Lwordch
    pop %rax
    jc 3b
    mov $C_LABEL, %r9d
    cmpb $':', (%rsi,%rcx)
    je .Ldl_put
4:  mov $C_DIRECTIVE, %r9d
    cmp $'.', %al
    je .Ldl_put
    mov $C_NUMBER, %r9d
    lea -'0'(%rax), %ecx
    cmp $9, %ecx
    jbe .Ldl_put
    xor %r9d, %r9d
    jmp .Ldl_put
.Ldl_string:
    cmp $'"', %al
    jne 5f
    cmp $'\\', %r14b
    je 5f
    xor %r10d, %r10d                    # closing quote
    jmp .Ldl_store
5:  cmp $'\\', %al                      # an escaped backslash escapes nothing
    jne .Ldl_put
    cmp $'\\', %r14b
    jne .Ldl_put
    xor %r14d, %r14d
    jmp .Ldl_store
.Ldl_put:
    mov %eax, %r14d
.Ldl_store:
    cmp $9, %al
    jne 6f
    or $7, %r8
    jmp 8f
6:  cmp $32, %al
    jb 7f
    cmp $126, %al
    jbe 71f
7:  mov $'?', %al
71: mov %r8, %rcx
    sub left(%rip), %rcx
    cmp $COLS, %rcx
    jae 8f
    mov %al, (%rbp,%rcx,2)
    mov %r9b, 1(%rbp,%rcx,2)
8:  inc %r8
    inc %rbx
    jmp .Ldl_next
.Ldl_out:
    mov %rbx, %rax
    cmp %r12, %rbx
    ja 9f
    call line_end
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret
.Lwordch:                               # al -> CF for characters of a word
    cmp $'%', %al
    je 1f
    cmp $'$', %al
    je 1f
    cmp $'_', %al
    je 1f
    cmp $'.', %al
    je 1f
    push %rax
    sub $'0', %al
    cmp $10, %al
    pop %rax
    jb 2f
    push %rax
    or $0x20, %al
    sub $'a', %al
    cmp $26, %al
    pop %rax
    ret
1:  stc
2:  ret

# flush(): send the difference between "new" and "old"
flush:
    ENTER
    lea obuf(%rip), %rbx                # output position
    lea new(%rip), %r12
    lea old(%rip), %r13
    xor %ebp, %ebp                      # cell
    mov $-1, %r14d                      # cell the terminal cursor is at
    mov $-1, %r15d                      # colour in effect
1:  movzwl (%r12,%rbp,2), %eax
    cmp (%r13,%rbp,2), %ax
    je 4f
    cmp $ROWS*COLS-1, %ebp              # writing there would scroll
    je 4f
    mov %ax, (%r13,%rbp,2)
    cmp %ebp, %r14d
    je 2f
    mov %ebp, %eax
    call .Lgoto
2:  movzbl 1(%r12,%rbp,2), %eax
    cmp %eax, %r15d
    je 3f
    mov %eax, %r15d
    lea sgr(%rip), %rsi
    lea (%rsi,%rax,8), %rsi
21: mov (%rsi), %al
    test %al, %al
    jz 3f
    mov %al, (%rbx)
    inc %rbx
    inc %rsi
    jmp 21b
3:  mov (%r12,%rbp,2), %al
    mov %al, (%rbx)
    inc %rbx
    lea 1(%rbp), %r14d
    mov %r14d, %eax                     # terminals differ at the margin
    xor %edx, %edx
    mov $COLS, %ecx
    div %ecx
    test %edx, %edx
    jnz 4f
    mov $-1, %r14d
4:  inc %ebp
    cmp $ROWS*COLS, %ebp
    jb 1b
    test %r15d, %r15d                   # leave the default colour behind
    jle 5f
    movl $0x6d305b1b, (%rbx)
    add $4, %rbx
5:  imul $COLS, crow(%rip), %rax
    add ccol(%rip), %rax
    call .Lgoto
    lea obuf(%rip), %rsi
    mov %rbx, %rdx
    sub %rsi, %rdx
    call out
    LEAVE
    ret
.Lgoto:                                 # eax cell: cursor position sequence
    xor %edx, %edx
    mov $COLS, %ecx
    div %ecx
    lea 1(%rax), %ecx
    lea 1(%rdx), %r8d
    mov %rbx, %rdi
    mov $16, %esi
    STR %rdx, "\033[%u;%uH"
    call sprintf
    add %rax, %rbx
    ret

.section .rodata
        .balign 8
sgr:    .ascii "\033[0m\0\0\0\0"
        .ascii "\033[0;90m\0"
        .ascii "\033[0;33m\0"
        .ascii "\033[0;92m\0"
        .ascii "\033[0;96m\0"
        .ascii "\033[0;95m\0"
        .ascii "\033[0;93m\0"
        .ascii "\033[0;7m\0\0"
        .ascii "\033[0;91m\0"
        .balign 4
keys:
    .macro K code, fn
    .word \code, 0
    .long \fn - keys
    .endm
    K K_UP, k_up;       K K_DOWN, k_down;   K K_LEFT, k_left;   K K_RIGHT, k_right
    K K_HOME, k_home;   K K_END, k_end;     K K_PGUP, k_pgup;   K K_PGDN, k_pgdn
    K K_DEL, k_delete;  K 8, k_backspace;   K 10, k_enter;      K 9, k_tab
    K 1, k_home;        K 5, k_end;         K 4, k_delete;      K 12, k_redraw
    K 19, k_save;       K 17, k_quit;       K 6, k_find;        K 14, k_next
    K 7, k_goto;        K 11, k_cut;        K 21, k_paste;      K 26, k_undo
    K 2, k_build;       K 18, k_run;        K 16, k_up;         K 22, k_pgdn
    .quad 0
