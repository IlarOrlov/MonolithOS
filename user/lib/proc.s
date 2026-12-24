# Processes and small file helpers.
.include "user.inc"

# run(rdi path, rsi argv, edx flags) -> pid / -errno; inherits descriptors
FN run
    mov %edx, %r10d
    xor %edx, %edx
    mov $CAP_ALL, %r8d
    SYS SPAWN
    ret

# wait_for(edi pid) -> eax exit status; other children are reaped on the way
FN wait_for
    push %rbx
    push $0
    mov %edi, %ebx
1:  mov $-1, %rdi
    mov %rsp, %rsi
    xor %edx, %edx
    SYS WAIT
    test %rax, %rax
    js 2f
    cmp %ebx, %eax
    jne 1b
    mov (%rsp), %eax
2:  pop %rcx
    pop %rbx
    ret

# write_file(rdi path, rsi data, rdx length, ecx extra open flags) -> 0/-errno
FN write_file
    push %rbx
    push %r12
    push %r13
    mov %rsi, %r12
    mov %rdx, %r13
    lea O_WRITE|O_CREATE|O_TRUNC(%rcx), %esi
    SYS OPEN
    test %rax, %rax
    js 1f
    mov %eax, %ebx
    mov %ebx, %edi
    mov %r12, %rsi
    mov %r13, %rdx
    call write_all
    push %rax
    mov %ebx, %edi
    SYS CLOSE
    pop %rax
1:  pop %r13
    pop %r12
    pop %rbx
    ret

# real_uid() / eff_uid() -> eax
FN real_uid
    SYS GETUID
    mov %eax, %eax
    ret
FN eff_uid
    SYS GETUID
    shr $32, %rax
    ret

# is_dir(rdi path) -> ZF set when it is a directory
FN is_dir
    sub $DE_SIZEOF, %rsp
    mov %rsp, %rsi
    SYS STAT
    test %rax, %rax
    jnz 1f
    cmpw $T_DIR, DE_TYPE(%rsp)
1:  lea DE_SIZEOF(%rsp), %rsp
    ret

# mode_str(rdi buf[8], esi type, edx mode): "drwxr-x", owner then others
FN mode_str
    movb $'-', (%rdi)
    cmp $T_DIR, %esi
    jne 1f
    movb $'d', (%rdi)
1:  mov %edx, %eax
    shr $6, %eax
    call 2f
    mov %edx, %eax
    call 2f
    movb $0, 1(%rdi)
    test $04000, %edx
    jz 5f
    movb $'s', -3(%rdi)
5:  ret
2:  movl $0x2d2d2d, 1(%rdi)
    test $4, %al
    jz 3f
    movb $'r', 1(%rdi)
3:  test $2, %al
    jz 4f
    movb $'w', 2(%rdi)
4:  test $1, %al
    jz 6f
    movb $'x', 3(%rdi)
6:  add $3, %rdi
    ret

# find_prog(rdi name, rsi out[512]) -> rax out: bare names live in /bin
FN find_prog
    push %rbx
    push %r12
    mov %rdi, %rbx
    mov %rsi, %r12
    mov $'/', %esi
    call strchr
    mov %r12, %rdi
    test %rax, %rax
    jnz 1f
    STR %rsi, "/bin"
    mov %rbx, %rdx
    call path_join
    jmp 2f
1:  mov %rbx, %rsi
    mov $256, %edx
    call strlcpy
2:  mov %r12, %rax
    pop %r12
    pop %rbx
    ret

# wipe_file(rdi path) -> 0 / -errno: overwrite in place with random bytes, then
# delete.  MonoFS updates blocks where they are, so the old contents are gone
# from the disk (not from copies a virtual disk or an SSD may keep).
BSS wipe_buf, 32768
FN wipe_file
    push %rbx
    push %r12
    push %r13
    sub $DE_SIZEOF, %rsp
    mov %rdi, %r12
    mov %rsp, %rsi
    SYS STAT
    test %rax, %rax
    js 9f
    mov $-EISDIR, %rax
    cmpw $T_FILE, DE_TYPE(%rsp)
    jne 9f
    mov DE_SIZE(%rsp), %r13
    mov %r12, %rdi
    mov $O_WRITE, %esi
    SYS OPEN
    test %rax, %rax
    js 9f
    mov %eax, %ebx
1:  test %r13, %r13
    jz 2f
    lea wipe_buf(%rip), %rdi
    mov $32768, %esi
    SYS RANDOM
    mov $32768, %edx
    cmp %rdx, %r13
    cmovb %r13, %rdx
    sub %rdx, %r13
    mov %ebx, %edi
    lea wipe_buf(%rip), %rsi
    call write_all
    test %rax, %rax
    jns 1b
2:  push %rax
    push %rax
    mov %ebx, %edi
    SYS CLOSE
    pop %rax
    pop %rax
    test %rax, %rax
    js 9f
    mov %r12, %rdi
    SYS UNLINK
9:  add $DE_SIZEOF, %rsp
    pop %r13
    pop %r12
    pop %rbx
    ret
