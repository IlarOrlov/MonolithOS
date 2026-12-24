# A path and everything below it.
.include "user.inc"

BSS walk_path, 1024                     # where the walk is
BSS walk_info, DE_SIZEOF                # the record of that file or directory
BSS walk_errors, 8                      # what could not be read
BSS walk_visit, 8

# walk(rdi path, rsi function): call function() for the path itself and for all
# that is in it; walk_path and walk_info say what it is about.  Reports what
# cannot be read, counts it in walk_errors and goes on.
FN walk
    mov %rsi, walk_visit(%rip)
    mov %rdi, %rsi
    lea walk_path(%rip), %rdi
    mov $512, %edx
    call strlcpy
    lea walk_path(%rip), %rdi
    lea walk_info(%rip), %rsi
    SYS STAT
    test %rax, %rax
    js .Lfailed
    lea walk_path(%rip), %rdi
    call basename
    mov %rax, %rsi
    lea walk_info+DE_NAME(%rip), %rdi   # the name as it was given
    mov $60, %edx
    call strlcpy

.Lentry:                                # little stack: trees may be deep
    push %rbx
    push %rbp
    movzwl walk_info+DE_TYPE(%rip), %ebp
    call *walk_visit(%rip)
    cmp $T_DIR, %ebp
    jne 9f
    lea walk_path(%rip), %rdi
    call strlen
    mov %rax, %rbp                      # length of the path
    xor %ebx, %ebx
2:  lea walk_path(%rip), %rdi           # next entry
    movb $0, (%rdi,%rbp)
    mov %rbx, %rsi
    lea walk_info(%rip), %rdx
    SYS READDIR
    test %rax, %rax
    js 8f
    jz 9f
    mov %rax, %rbx
    lea walk_path(%rip), %rdi
    mov %rbp, %rax
    cmpb $'/', -1(%rdi,%rax)
    je 3f
    movb $'/', (%rdi,%rax)
    inc %rax
3:  add %rax, %rdi
    lea walk_info+DE_NAME(%rip), %rsi
    mov $60, %edx
    call strlcpy
    call .Lentry
    jmp 2b
8:  call .Lfailed
9:  pop %rbp
    pop %rbx
    ret
.Lfailed:                               # rax -errno
    incq walk_errors(%rip)
    lea walk_path(%rip), %rdi
    mov %rax, %rsi
    jmp perr
