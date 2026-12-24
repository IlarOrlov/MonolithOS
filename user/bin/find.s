# find [PATH...] [TEST...] - list files, everything below the paths
#   -name PATTERN   -type f|d   -user NAME   -newer FILE
#   -size [+-]N[ckM]     blocks of 512 bytes, bytes, KiB or MiB, rounded up
#   -perm MODE, -perm -MODE    exactly these bits, or at least these
# All tests must be true.  ! turns the next one around.
.include "user.inc"

.set MAXTEST, 32
.set TEST_WHAT, 0                       # address of the function
.set TEST_NOT, 8
.set TEST_HOW, 12                       # '+', '-' or 0
.set TEST_UNIT, 16
.set TEST_VALUE, 24
.set TEST_SIZEOF, 32

BSS tests, MAXTEST*TEST_SIZEOF
BSS ntest, 8
BSS path, 1024
BSS status, 8
BSS info, DE_SIZEOF

FN main
    ENTER
    lea 8(%rsi), %rbx
    mov %rbx, %rbp                      # paths come first
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
    cmpb $'-', (%rdi)
    je 2f
    cmpw $'!', (%rdi)
    je 2f
    add $8, %rbx
    jmp 1b
2:  mov %rbx, %r12                      # where they end
    lea tests(%rip), %r13
    xor %r14d, %r14d                    # turned around?
3:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz .Lsearch
    add $8, %rbx
    cmpw $'!', (%rdi)
    jne 4f
    xor $1, %r14d
    jmp 3b
4:  mov %rdi, %r15
    lea options(%rip), %rdx
5:  cmpb $0, (%rdx)
    je .Lbad
    push %rdx
    mov %r15, %rdi
    mov %rdx, %rsi
    call streq
    pop %rdx
    je 6f
    add $16, %rdx
    jmp 5b
6:  cmpl $MAXTEST, ntest(%rip)
    jae .Lbad
    movslq 8(%rdx), %rax
    lea options(%rip), %rcx
    add %rcx, %rax
    mov %rax, TEST_WHAT(%r13)
    mov %r14d, TEST_NOT(%r13)
    xor %r14d, %r14d
    movslq 12(%rdx), %rax
    add %rcx, %rax
    mov (%rbx), %rdi                    # its value
    test %rdi, %rdi
    jz .Lbad
    add $8, %rbx
    call *%rax
    jc .Lvalue
    mov %rax, TEST_VALUE(%r13)
    add $TEST_SIZEOF, %r13
    incl ntest(%rip)
    jmp 3b
.Lsearch:
    test %r14d, %r14d
    jnz .Lbad
    movq $0, (%r12)
    cmpq $0, (%rbp)
    jne 7f
    movb $'.', path(%rip)
    call search
    jmp 8f
7:  mov (%rbp), %rsi
    test %rsi, %rsi
    jz 8f
    lea path(%rip), %rdi
    mov $512, %edx
    call strlcpy
    call search
    add $8, %rbp
    jmp 7b
8:  mov status(%rip), %eax
    LEAVE
    ret
.Lvalue:
    mov -8(%rbx), %rdx
    mov -16(%rbx), %rsi
    DIE "find: %s %s: not a possible value\n"
.Lbad:
    DIE "usage: find [PATH...] [-name PATTERN] [-type f|d] [-user NAME] [-newer FILE]\n            [-size [+-]N[ckM]] [-perm [-]MODE]     ! before a test: not\n"

    .section .rodata
    .macro OPT name, test, value
98: .asciz "\name"
    .org 98b+8, 0
    .long \test - options, \value - options
    .endm
    .balign 4
options:
    OPT -name, is_name, get_pattern
    OPT -type, is_type, get_type
    OPT -user, is_user, get_user
    OPT -newer, is_newer, get_time
    OPT -size, is_size, get_size
    OPT -perm, is_perm, get_perm
    .byte 0

    .section .text.main
# search(): "path" and everything below it
search:
    lea path(%rip), %rdi
    lea info(%rip), %rsi
    SYS STAT
    test %rax, %rax
    js complain
    lea path(%rip), %rdi
    call basename
    mov %rax, %rsi
    lea info+DE_NAME(%rip), %rdi        # the name as it was given
    mov $60, %edx
    call strlcpy
visit:                                  # record in "info"
    push %rbx
    push %rbp
    push %r12
    movzwl info+DE_TYPE(%rip), %ebp
    call check
    jne 1f
    lea path(%rip), %rdi
    call print
    mov $10, %edi
    call putc
1:  cmp $T_DIR, %ebp
    jne 9f
    lea path(%rip), %rdi
    call strlen
    mov %rax, %rbp                      # length of the path
    xor %ebx, %ebx
2:  lea path(%rip), %rdi                # next entry
    movb $0, (%rdi,%rbp)
    mov %rbx, %rsi
    lea info(%rip), %rdx
    SYS READDIR
    test %rax, %rax
    js 8f
    jz 9f
    mov %rax, %rbx
    lea path(%rip), %rdi
    mov %rbp, %rax
    cmpb $'/', -1(%rdi,%rax)
    je 3f
    movb $'/', (%rdi,%rax)
    inc %rax
3:  add %rax, %rdi
    lea info+DE_NAME(%rip), %rsi
    mov $60, %edx
    call strlcpy
    call visit
    jmp 2b
8:  call complain
9:  pop %r12
    pop %rbp
    pop %rbx
    ret

complain:                               # rax -errno for "path"
    lea path(%rip), %rdi
    mov %rax, %rsi
    call perr
    mov %eax, status(%rip)
    ret

# check(): ZF when the record passes all tests
check:
    push %rbx
    push %r12
    lea tests(%rip), %rbx
    mov ntest(%rip), %r12d
1:  test %r12d, %r12d
    jz 2f
    mov TEST_VALUE(%rbx), %rdi
    call *TEST_WHAT(%rbx)               # ZF: true
    setne %al
    movzbl %al, %eax
    cmp TEST_NOT(%rbx), %eax
    jne 2f
    add $TEST_SIZEOF, %rbx
    dec %r12d
    jmp 1b
2:  pop %r12
    pop %rbx
    ret

# --- the tests: rdi value -> ZF; and reading their values: rdi text -> rax,
# CF when it makes no sense

get_pattern:
    push %rdi
    call glob_prepare
    pop %rax
    clc
    ret
is_name:
    lea info+DE_NAME(%rip), %rsi
    jmp glob_match

get_type:
    mov $T_FILE, %eax
    cmpw $'f', (%rdi)
    je 1f
    mov $T_DIR, %eax
    cmpw $'d', (%rdi)
    je 1f
    stc
1:  ret                                 # equal: CF is clear
is_type:
    cmp %di, info+DE_TYPE(%rip)
    ret

get_user:
    push %rdi
    call user_by_name
    pop %rdi
    cmp $-1, %eax
    jne 1f
    call parse_num
    ret
1:  clc
    ret
is_user:
    cmp %edi, info+DE_UID(%rip)
    ret

get_time:
    lea info(%rip), %rsi
    SYS STAT
    neg %rax                            # CF unless it was 0
    mov info+DE_MTIME(%rip), %rax
    ret
is_newer:
    cmp %rdi, info+DE_MTIME(%rip)
    setbe %al
    test %al, %al
    ret

get_size:
    movl $0, TEST_HOW(%r13)
    mov (%rdi), %al
    cmp $'+', %al
    je 1f
    cmp $'-', %al
    jne 2f
1:  mov %al, TEST_HOW(%r13)
    inc %rdi
2:  call scan_num
    jc 5f
    mov $512, %ecx
    mov (%rdi), %dl
    test %dl, %dl
    jz 4f
    cmpb $0, 1(%rdi)
    jne 5f
    mov $1, %ecx
    cmp $'c', %dl
    je 4f
    mov $1024, %ecx
    cmp $'k', %dl
    je 4f
    mov $1<<20, %ecx
    cmp $'M', %dl
    jne 5f
4:  mov %rcx, TEST_UNIT(%r13)
    clc
    ret
5:  stc
    ret
is_size:
    mov info+DE_SIZE(%rip), %rax
    mov TEST_UNIT(%rbx), %rcx
    lea -1(%rax,%rcx), %rax
    xor %edx, %edx
    div %rcx
    cmpb $'+', TEST_HOW(%rbx)
    je 1f
    cmpb $'-', TEST_HOW(%rbx)
    je 2f
    cmp %rdi, %rax
    ret
1:  cmp %rdi, %rax
    setbe %al
    test %al, %al
    ret
2:  cmp %rdi, %rax
    setae %al
    test %al, %al
    ret

get_perm:                               # octal
    movl $0, TEST_HOW(%r13)
    cmpb $'-', (%rdi)
    jne 1f
    movb $'-', TEST_HOW(%r13)
    inc %rdi
1:  xor %eax, %eax
    cmpb $0, (%rdi)
    je 3f
2:  movzbl (%rdi), %ecx
    test %ecx, %ecx                     # clears CF
    jz 4f
    sub $'0', %ecx
    cmp $8, %ecx
    jae 3f
    lea (%rcx,%rax,8), %eax
    inc %rdi
    cmp $0777, %eax
    jbe 2b
3:  stc
4:  ret
is_perm:
    movzwl info+DE_MODE(%rip), %eax
    and $0777, %eax
    cmpb $'-', TEST_HOW(%rbx)
    jne 1f
    and %edi, %eax
1:  cmp %edi, %eax
    ret
