# fim - file integrity monitor: notice files that were changed behind your back
#   fim init [-f RECORD] PATH...   record everything below the paths
#   fim check [-f RECORD]          compare; exit status 1 when something differs
#
# The record (~/.fim) keeps content hash, permissions, owner and size of every
# file and carries an HMAC-SHA256 under a key derived from a password, so an
# intruder cannot adjust it unnoticed.  fim itself lives in /bin, which nobody
# can change while the system runs.
.include "user.inc"

.set DBSIZE, 1048576
.set MAXFILES, 4096
.set ITERATIONS, 100000

BSS dbpath, 520
BSS db, 8                               # text under construction, or read
BSS dblen, 8
BSS paths, MAXFILES*8                   # recorded files
BSS npaths, 8
BSS visit, 8                            # what walk() does with a file
BSS line, 1024
BSS abs, 512
BSS info, DE_SIZEOF
BSS modes, 16
BSS digest, 72
BSS pass1, 128
BSS pass2, 128
BSS salt, 16
BSS key, 32
BSS mac, 312
BSS tag, 32
BSS hexsalt, 40
BSS hextag, 72
BSS n_same, 8
BSS n_changed, 8
BSS n_missing, 8
BSS n_new, 8

FN main
    ENTER
    lea 8(%rsi), %rbx
    mov (%rbx), %rbp
    test %rbp, %rbp
    jz .Lusage
    add $8, %rbx
    mov (%rbx), %rdi
    test %rdi, %rdi
    jz 1f
    STR %rsi, "-f"
    call streq
    jne 1f
    mov 8(%rbx), %rdi
    test %rdi, %rdi
    jz .Lusage
    call absolute
    add $16, %rbx
    lea dbpath(%rip), %rdi
    lea abs(%rip), %rsi
    mov $512, %edx
    call strlcpy
    jmp 2f
1:  call eff_uid                        # default: ~/.fim
    mov %eax, %edi
    call user_by_uid
    mov %rax, %rdi
    lea abs(%rip), %rsi
    mov $256, %edx
    call home_by_name
    jc 8f
    lea dbpath(%rip), %rdi
    lea abs(%rip), %rsi
    STR %rdx, ".fim"
    call path_join
2:  mov %rbp, %rdi
    STR %rsi, "init"
    call streq
    je init
    mov %rbp, %rdi
    STR %rsi, "check"
    call streq
    jne .Lusage
    cmpq $0, (%rbx)
    je check
.Lusage:
    DIE "usage: fim init [-f RECORD] PATH... | fim check [-f RECORD]\n"
8:  DIE "fim: no home directory, use -f\n"

absolute:                               # rdi path -> abs
    push %rbx
    mov %rdi, %rbx
    cmpb $'/', (%rdi)
    je 1f
    lea line(%rip), %rdi
    mov $256, %esi
    SYS GETCWD
    test %rax, %rax
    js 1f
    lea abs(%rip), %rdi
    lea line(%rip), %rsi
    mov %rbx, %rdx
    cmpw $'.', (%rbx)                   # "." is the directory itself
    jne 2f
    mov $512, %edx
    call strlcpy
    pop %rbx
    ret
2:  call path_join
    pop %rbx
    ret
1:  lea abs(%rip), %rdi
    mov %rbx, %rsi
    mov $512, %edx
    call strlcpy
    pop %rbx
    ret

init:
    cmpq $0, (%rbx)
    je .Lusage
    mov $DBSIZE, %edi
    SYS ALLOC
    test %rax, %rax
    js .Lmemory
    mov %rax, db(%rip)
    lea record(%rip), %rax
    mov %rax, visit(%rip)
1:  mov (%rbx), %rdi
    test %rdi, %rdi
    jz 2f
    call absolute
    lea abs(%rip), %rdi
    lea info(%rip), %rsi
    SYS STAT
    test %rax, %rax
    js 7f
    STR %rdx, "D %s\n"
    lea abs(%rip), %rcx
    call append
    lea abs(%rip), %rdi
    xor %esi, %esi
    call walk
    add $8, %rbx
    jmp 1b
2:  cmpq $0, npaths(%rip)
    je 8f
    STR %rdi, "Password for the record: "
    lea pass1(%rip), %rsi
    mov $128, %edx
    call getpass
    test %rax, %rax
    js 6f
    STR %rdi, "Repeat: "
    lea pass2(%rip), %rsi
    mov $128, %edx
    call getpass
    test %rax, %rax
    js 6f
    lea pass1(%rip), %rdi
    lea pass2(%rip), %rsi
    call streq
    jne 6f
    lea salt(%rip), %rdi
    mov $16, %esi
    SYS RANDOM
    mov $ITERATIONS, %r12d
    mov db(%rip), %rbp
    mov dblen(%rip), %r13
    call authenticate
    lea hexsalt(%rip), %rdi
    lea salt(%rip), %rsi
    mov $16, %edx
    call hex_encode
    lea hextag(%rip), %rdi
    lea tag(%rip), %rsi
    mov $32, %edx
    call hex_encode
    lea line(%rip), %rdi                # header line, then the text
    mov $1024, %esi
    STR %rdx, "MFIM1 %u %s %s\n"
    mov %r12, %rcx
    lea hexsalt(%rip), %r8
    lea hextag(%rip), %r9
    call sprintf
    mov %rax, %r14
    lea dbpath(%rip), %rdi
    mov $O_WRITE|O_CREATE|O_TRUNC|O_PRIVATE, %esi
    SYS OPEN
    test %rax, %rax
    js 5f
    mov %eax, %r15d
    mov %eax, %edi
    lea line(%rip), %rsi
    mov %r14, %rdx
    call write_all
    test %rax, %rax
    js 5f
    mov %r15d, %edi
    mov %rbp, %rsi
    mov %r13, %rdx
    call write_all
    test %rax, %rax
    js 5f
    mov npaths(%rip), %rsi
    lea dbpath(%rip), %rdx
    PRINTF "%u files recorded in %s\n"
    xor %eax, %eax
    LEAVE
    ret
5:  lea dbpath(%rip), %rdi
    mov %rax, %rsi
    call perr
    LEAVE
    ret
6:  DIE "fim: the passwords do not match\n"
7:  mov (%rbx), %rdi
    mov %rax, %rsi
    call perr
    LEAVE
    ret
8:  DIE "fim: no files there\n"
.Lmemory:
    DIE "fim: out of memory\n"

check:
    lea dbpath(%rip), %rdi
    call slurp
    test %rax, %rax
    js 5b
    mov %rax, %rbx
    mov %rdx, %r13
    add %rax, %r13                      # end of the text
    movabs $0x20314d49464d, %rcx        # "MFIM1 "
    mov (%rax), %rdx
    shl $16, %rdx
    shr $16, %rdx
    cmp %rcx, %rdx
    jne 8f
    lea 6(%rbx), %rdi
    call scan_num
    jc 8f
    cmpb $' ', (%rdi)
    jne 8f
    dec %rax
    cmp $10000000, %rax
    jae 8f
    lea 1(%rax), %r12
    lea 1(%rdi), %rbx
    lea salt(%rip), %rdi
    mov %rbx, %rsi
    mov $16, %edx
    call hex_decode
    jc 8f
    cmpb $' ', 32(%rbx)
    jne 8f
    lea key(%rip), %rdi                 # borrowed for the recorded tag
    lea 33(%rbx), %rsi
    mov $32, %edx
    call hex_decode
    jc 8f
    cmpb $10, 97(%rbx)
    jne 8f
    lea 98(%rbx), %rbp
    sub %rbp, %r13
    lea hextag(%rip), %rdi
    lea key(%rip), %rsi
    mov $32, %ecx
    rep movsb
    STR %rdi, "Password for the record: "
    lea pass1(%rip), %rsi
    mov $128, %edx
    call getpass
    test %rax, %rax
    js 7f
    call authenticate
    lea tag(%rip), %rdi
    lea hextag(%rip), %rsi
    mov $32, %edx
    call memcmp_ct
    test %eax, %eax
    jnz 7f
    mov %rbp, db(%rip)

    mov %rbp, %rbx                      # known files
1:  cmpb $0, (%rbx)
    je 3f
    mov %rbx, %r14
    mov %rbx, %rdi
    mov $10, %esi
    call strchr
    test %rax, %rax
    jz 3f
    movb $0, (%rax)
    lea 1(%rax), %rbx
    cmpb $'F', (%r14)
    jne 1b
    mov %r14, %rdi
    call compare
    jmp 1b
3:  lea report_new(%rip), %rax          # then look for new ones
    mov %rax, visit(%rip)
    mov %rbp, %r14
4:  cmp %rbx, %r14
    jae 6f
    cmpb $'D', (%r14)
    jne 5f
    lea 2(%r14), %rdi
    xor %esi, %esi
    call walk
5:  mov %r14, %rdi
    call strlen
    lea 1(%r14,%rax), %r14
    jmp 4b
6:  mov n_same(%rip), %rsi
    mov n_changed(%rip), %rdx
    mov n_missing(%rip), %rcx
    mov n_new(%rip), %r8
    PRINTF "%u unchanged, %u changed, %u missing, %u new\n"
    mov n_changed(%rip), %rax
    or n_missing(%rip), %rax
    or n_new(%rip), %rax
    setnz %al
    movzbl %al, %eax
    LEAVE
    ret
7:  DIE "fim: wrong password, or the record was changed\n"
8:  lea dbpath(%rip), %rsi
    DIE "fim: %s is not a record made by fim\n"

# authenticate(): HMAC of rbp[r13] under the password -> tag; r12 iterations
authenticate:
    lea pass1(%rip), %rdi
    call strlen
    mov %rax, %rsi
    lea pass1(%rip), %rdi
    lea salt(%rip), %rdx
    mov %r12, %rcx
    lea key(%rip), %r8
    mov $32, %r9d
    call pbkdf2
    lea mac(%rip), %rdi
    lea key(%rip), %rsi
    mov $32, %edx
    call hmac_init
    lea mac(%rip), %rdi
    mov %rbp, %rsi
    mov %r13, %rdx
    call hmac_update
    lea mac(%rip), %rdi
    lea tag(%rip), %rsi
    jmp hmac_final

append:                                 # rdx format, rcx value: add to the text
    mov dblen(%rip), %rax
    mov db(%rip), %rdi
    add %rax, %rdi
    mov $DBSIZE-1, %esi
    sub %rax, %rsi
    cmp $1024, %rsi
    jb 1f
    call sprintf
    add %rax, dblen(%rip)
    ret
1:  DIE "fim: too many files\n"

# walk(rdi path, esi depth): call *visit(rdi path) for every file below it
walk:
    push %rbx
    push %r12
    push %r13
    sub $512+DE_SIZEOF, %rsp
    mov %rdi, %rbx
    mov %esi, %r13d
    call is_dir
    je 1f
    mov %rbx, %rdi                      # the record itself changes
    lea dbpath(%rip), %rsi
    call streq
    je 9f
    mov %rbx, %rdi
    call *visit(%rip)
    jmp 9f
1:  cmp $32, %r13d
    ja 9f
    xor %r12d, %r12d
2:  mov %rbx, %rdi
    mov %r12, %rsi
    lea 512(%rsp), %rdx
    SYS READDIR
    test %rax, %rax
    js 8f
    jz 9f
    mov %rax, %r12
    mov %rsp, %rdi
    mov %rbx, %rsi
    lea 512+DE_NAME(%rsp), %rdx
    call path_join
    mov %rax, %rdi
    lea 1(%r13), %esi
    call walk
    jmp 2b
8:  mov %rbx, %rdi
    mov %rax, %rsi
    call perr
9:  add $512+DE_SIZEOF, %rsp
    pop %r13
    pop %r12
    pop %rbx
    ret

# describe(rdi path) -> line "F hash mode uid size path"; rax 0 / -errno
describe:
    push %rbx
    mov %rdi, %rbx
    lea info(%rip), %rsi
    SYS STAT
    test %rax, %rax
    js 9f
    lea modes(%rip), %rdi
    movzwl info+DE_TYPE(%rip), %esi
    movzwl info+DE_MODE(%rip), %edx
    call mode_str
    mov %rbx, %rdi
    lea digest(%rip), %rsi
    call hash_file
    test %rax, %rax
    jns 1f
    movw $'-', digest(%rip)             # not readable for us
1:  push %rbx
    push info+DE_SIZE(%rip)
    mov info+DE_UID(%rip), %eax
    push %rax
    lea modes(%rip), %rax
    push %rax
    lea digest(%rip), %rax
    push %rax
    mov %rsp, %rcx
    lea line(%rip), %rdi
    mov $1024, %esi
    STR %rdx, "F %s %s %u %u %s"
    call vfmt
    add $40, %rsp
    xor %eax, %eax
9:  pop %rbx
    ret

record:                                 # rdi path
    call describe
    test %rax, %rax
    js 1f
    STR %rdx, "%s\n"
    lea line(%rip), %rcx
    call append
    incq npaths(%rip)
1:  ret

field:                                  # rdi text -> rax length of its word
    xor %eax, %eax
1:  cmpb $' ', (%rdi,%rax)
    jbe 2f
    inc %rax
    jmp 1b
2:  ret

# compare(rdi recorded line): report differences from the present state
compare:
    ENTER
    mov %rdi, %rbx
    mov %rdi, %rbp                      # the path is the sixth word
    mov $5, %r12d
1:  mov %rbp, %rdi
    call field
    lea 1(%rbp,%rax), %rbp
    dec %r12d
    jnz 1b
    mov npaths(%rip), %rax
    cmp $MAXFILES, %rax
    jae 2f
    lea paths(%rip), %rcx
    mov %rbp, (%rcx,%rax,8)
    incq npaths(%rip)
2:  mov %rbp, %rdi
    call describe
    test %rax, %rax
    js 7f
    mov %rbx, %rdi
    lea line(%rip), %rsi
    call streq
    je 8f
    incq n_changed(%rip)
    mov %rbp, %rsi
    PRINTF "\033[1;33mchanged\033[0m  %s:"
    lea 2(%rbx), %rbx                   # name what differs
    lea line+2(%rip), %r13
    lea parts(%rip), %r12
3:  mov (%r12), %al
    test %al, %al
    jz 6f
    mov %rbx, %rdi
    call field
    mov %rax, %r14
    mov %r13, %rdi
    call field
    mov %rax, %r15
    cmp %r14, %r15
    jne 4f
    mov %rbx, %rsi
    mov %r13, %rdi
    mov %r14, %rcx
    repe cmpsb
    je 5f
4:  mov %r12, %rsi
    PRINTF " %s"
5:  lea 1(%rbx,%r14), %rbx
    lea 1(%r13,%r15), %r13
    add $16, %r12
    jmp 3b
6:  mov $10, %edi
    call putc
    jmp 9f
7:  incq n_missing(%rip)
    mov %rbp, %rsi
    PRINTF "\033[1;31mmissing\033[0m  %s\n"
    jmp 9f
8:  incq n_same(%rip)
9:  LEAVE
    ret

report_new:                             # rdi path: is it in the record?
    push %rbx
    push %r12
    mov %rdi, %rbx
    xor %r12d, %r12d
1:  cmp npaths(%rip), %r12
    jae 2f
    lea paths(%rip), %rax
    mov (%rax,%r12,8), %rdi
    mov %rbx, %rsi
    inc %r12
    call streq
    jne 1b
    jmp 3f
2:  incq n_new(%rip)
    mov %rbx, %rsi
    PRINTF "\033[1;36mnew\033[0m      %s\n"
3:  pop %r12
    pop %rbx
    ret

.section .rodata
parts:
    .macro PART name
98: .asciz "\name"
    .org 98b+16, 0
    .endm
    PART content
    PART permissions
    PART owner
    PART size
    .byte 0
