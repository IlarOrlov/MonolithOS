# bench - how fast is this machine?  Every line runs for about a quarter of a
# second.
.include "user.inc"

.set BLOCK, 65536
.set FILE_SIZE, 262144
.set MIN_MS, 200

BSS src, 8
BSS dst, 8
BSS ctx, 104
BSS digest, 32
BSS cipher, 64
BSS to_child, 8
BSS to_parent, 8
BSS fds, 16
BSS file, 64

FN main
    ENTER
    mov 8(%rsi), %rdi                   # helper roles
    test %rdi, %rdi
    jz 1f
    mov (%rdi), %al
    cmp $'x', %al
    je 9f
    cmp $'e', %al
    je echoer
    DIE "usage: bench\n"
1:  mov $FILE_SIZE, %edi
    SYS ALLOC
    mov %rax, src(%rip)
    mov $FILE_SIZE, %edi
    SYS ALLOC
    mov %rax, dst(%rip)
    test %rax, %rax
    js 8f
    lea ctx(%rip), %rdi
    call sha256_init
    lea cipher(%rip), %rdi
    mov src(%rip), %rsi
    mov src(%rip), %rdx
    call chacha20_init
    SYS GETPID
    mov %eax, %ecx
    lea file(%rip), %rdi
    mov $64, %esi
    STR %rdx, "/tmp/.bench%u"
    call sprintf
    .macro MEASURE label, routine, bytes=0
    STR %rdi, "\label"
    lea \routine(%rip), %rsi
    mov $\bytes, %edx
    call measure
    .endm
    MEASURE "system call", t_call
    call start_echo
    MEASURE "pipe round trip, two processes", t_pipe
    MEASURE "start a program and wait for it", t_spawn
    MEASURE "copy memory", t_copy, BLOCK
    MEASURE "random numbers", t_random, BLOCK
    MEASURE "SHA-256", t_sha, BLOCK
    MEASURE "ChaCha20", t_cipher, BLOCK
    MEASURE "write a file", t_write, FILE_SIZE
    MEASURE "read a file", t_read, FILE_SIZE
    lea file(%rip), %rdi
    SYS UNLINK
9:  xor %eax, %eax
    LEAVE
    ret
8:  DIE "bench: out of memory\n"

# measure(rdi name, rsi function, edx bytes per call or 0)
measure:
    ENTER
    mov %rdi, %rbx
    mov %rsi, %rbp
    mov %edx, %r12d
    mov $1, %r13d                       # calls per round
1:  SYS UPTIME
    mov %rax, %r14
    mov %r13, %r15
2:  call *%rbp
    test %rax, %rax
    js 8f
    dec %r15
    jnz 2b
    SYS UPTIME
    sub %r14, %rax
    cmp $MIN_MS, %rax
    jae 3f
    mov $4, %ecx                        # grow quickly, then aim for the goal
    cmp $30, %rax
    jb 11f
    mov %rax, %rcx
    mov $MIN_MS+50, %eax
    mul %r13
    div %rcx
    mov %rax, %r13
    jmp 1b
11: imul %rcx, %r13
    jmp 1b
3:  mov %rax, %rcx                      # milliseconds
    test %r12d, %r12d
    jnz 4f
    mov %r13, %r8                       # ns = ms * 10^6 / calls
    imul $1000000, %rcx, %rax
    xor %edx, %edx
    div %r8
    mov %rax, %rdx
    mov %rbx, %rsi
    STR %rdi, "%-34s %8u ns\n"
    cmp $100000, %rdx
    jb 5f
    mov %rdx, %rax
    xor %edx, %edx
    mov $1000, %ecx
    div %rcx
    mov %rax, %rdx
    STR %rdi, "%-34s %8u us\n"
    jmp 5f
4:  mov %r12, %rax                      # MB/s = bytes * calls / ms / 1000
    mul %r13
    imul $1000, %rcx, %rcx
    div %rcx
    mov %rax, %rdx
    mov %rbx, %rsi
    STR %rdi, "%-34s %8u MB/s\n"
5:  call printf
    LEAVE
    ret
8:  mov %rbx, %rdi
    mov %rax, %rsi
    call perr
    LEAVE
    ret

t_call:
    SYS GETPID
    ret
t_copy:
    mov src(%rip), %rsi
    mov dst(%rip), %rdi
    mov $BLOCK/8, %ecx
    rep movsq
    xor %eax, %eax
    ret
t_random:
    mov dst(%rip), %rdi
    mov $BLOCK, %esi
    SYS RANDOM
    ret
t_sha:
    lea ctx(%rip), %rdi
    mov src(%rip), %rsi
    mov $BLOCK, %edx
    call sha256_update
    xor %eax, %eax
    ret
t_cipher:
    lea cipher(%rip), %rdi
    mov src(%rip), %rsi
    mov $BLOCK, %edx
    call chacha20_xor
    xor %eax, %eax
    ret
t_write:
    lea file(%rip), %rdi
    mov src(%rip), %rsi
    mov $FILE_SIZE, %edx
    mov $O_PRIVATE, %ecx
    jmp write_file
t_read:
    push %rbx
    lea file(%rip), %rdi
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js 2f
    mov %eax, %ebx
    mov %ebx, %edi
    mov dst(%rip), %rsi
    mov $FILE_SIZE, %edx
    SYS READ
    push %rax
    mov %ebx, %edi
    SYS CLOSE
    pop %rax
2:  pop %rbx
    ret
t_spawn:
    STR %rax, "x"
    pushq $0
    push %rax
    STR %rdi, "/bin/bench"
    push %rdi
    mov %rsp, %rsi
    xor %edx, %edx
    call run
    add $24, %rsp
    test %rax, %rax
    js 1f
    mov %eax, %edi
    call wait_for
    mov %eax, %eax
1:  ret
t_pipe:
    push %rax
    mov to_child(%rip), %edi
    mov %rsp, %rsi
    mov $1, %edx
    SYS WRITE
    test %rax, %rax
    js 1f
    mov to_parent(%rip), %edi
    mov %rsp, %rsi
    mov $1, %edx
    SYS READ
1:  pop %rcx
    ret

start_echo:                             # child that returns every byte
    push %rbx
    push %r12
    sub $24, %rsp
    lea 12(%rsp), %rdi
    SYS PIPE
    mov 12(%rsp), %ebx                  # child reads
    mov 16(%rsp), %eax
    mov %eax, to_child(%rip)
    lea 12(%rsp), %rdi
    SYS PIPE
    mov 12(%rsp), %eax
    mov %eax, to_parent(%rip)
    mov 16(%rsp), %r12d                 # child writes
    mov %ebx, (%rsp)
    mov %r12d, 4(%rsp)
    movl $-1, 8(%rsp)
    mov %rsp, %rdx
    STR %rax, "e"
    pushq $0
    push %rax
    STR %rdi, "/bin/bench"
    push %rdi
    mov %rsp, %rsi
    mov $SP_BG, %r10d
    xor %r8d, %r8d                      # needs no rights at all
    SYS SPAWN
    add $24, %rsp
    mov %ebx, %edi
    SYS CLOSE
    mov %r12d, %edi
    SYS CLOSE
    add $24, %rsp
    pop %r12
    pop %rbx
    ret

echoer:
    push %rax
1:  xor %edi, %edi
    mov %rsp, %rsi
    mov $1, %edx
    SYS READ
    cmp $1, %rax
    jne 2f
    mov $1, %edi
    mov %rsp, %rsi
    mov $1, %edx
    SYS WRITE
    cmp $1, %rax
    je 1b
2:  xor %edi, %edi
    SYS EXIT
