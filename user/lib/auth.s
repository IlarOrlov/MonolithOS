# Accounts.  /etc/passwd  name:uid:home            (world readable)
#            /etc/shadow  name:iterations:salt:hash (root only)
.include "user.inc"

BSS pw_data, 8
BSS uid_text, 16
BSS name_out, 32
BSS auth_salt, 16
BSS auth_want, 32
BSS auth_got, 32

.section .rodata
.globl passwd_path, shadow_path
passwd_path: .asciz "/etc/passwd"
shadow_path: .asciz "/etc/shadow"

# find_entry(rdi file text, rsi name) -> rax field after "name:", or 0
FN find_entry
    push %rbx
    push %r12
    mov %rdi, %rbx
    mov %rsi, %r12
1:  cmpb $0, (%rbx)
    je 7f
    mov %r12, %rcx
2:  mov (%rcx), %al
    test %al, %al
    jz 3f
    cmp $':', %al                       # a name must not reach other fields
    je 7f
    cmp (%rbx), %al
    jne 4f
    inc %rcx
    inc %rbx
    jmp 2b
3:  cmpb $':', (%rbx)
    jne 4f
    lea 1(%rbx), %rax
    jmp 8f
4:  mov (%rbx), %al                     # next line
    test %al, %al
    jz 7f
    inc %rbx
    cmp $10, %al
    jne 4b
    jmp 1b
7:  xor %eax, %eax
8:  pop %r12
    pop %rbx
    ret

load_passwd:                            # rax text, never null
    mov pw_data(%rip), %rax
    test %rax, %rax
    jnz 2f
    lea passwd_path(%rip), %rdi
    call slurp
    test %rax, %rax
    jns 1f
    lea empty(%rip), %rax
1:  mov %rax, pw_data(%rip)
2:  ret
.section .rodata
empty: .byte 0
.section .text.find_entry

# user_by_name(rdi name) -> eax uid, -1 when unknown
FN user_by_name
    push %rdi
    call load_passwd
    mov %rax, %rdi
    pop %rsi
    call find_entry
    test %rax, %rax
    jz 1f
    mov %rax, %rdi
    call scan_num
    jc 1f
    ret
1:  mov $-1, %eax
    ret

# user_by_uid(edi uid) -> rax name (static), or the number as text
FN user_by_uid
    push %rbx
    push %r12
    mov %edi, %r12d
    call load_passwd
    mov %rax, %rbx
1:  cmpb $0, (%rbx)
    je 6f
    lea name_out(%rip), %rdi            # copy the name, then look at the uid
    mov $31, %ecx
2:  mov (%rbx), %al
    test %al, %al
    jz 6f
    inc %rbx
    cmp $':', %al
    je 3f
    test %ecx, %ecx
    jz 2b
    mov %al, (%rdi)
    inc %rdi
    dec %ecx
    jmp 2b
3:  movb $0, (%rdi)
    mov %rbx, %rdi
    call scan_num
    jc 4f
    cmp %r12d, %eax
    lea name_out(%rip), %rax
    je 9f
4:  mov (%rbx), %al
    test %al, %al
    jz 6f
    inc %rbx
    cmp $10, %al
    jne 4b
    jmp 1b
6:  lea uid_text(%rip), %rdi
    mov $16, %esi
    STR %rdx, "%u"
    mov %r12d, %ecx
    call sprintf
    lea uid_text(%rip), %rax
9:  pop %r12
    pop %rbx
    ret

# home_by_name(rdi name, rsi out, rdx size) -> CF when unknown
FN home_by_name
    push %rbx
    push %r12
    mov %rsi, %rbx
    mov %rdx, %r12
    push %rdi
    call load_passwd
    mov %rax, %rdi
    pop %rsi
    call find_entry
    test %rax, %rax
    jz 8f
    mov %rax, %rdi
    mov $':', %esi
    call strchr
    test %rax, %rax
    jz 8f
    inc %rax
1:  movzbl (%rax), %ecx
    cmp $32, %cl                        # up to the end of the line
    jbe 2f
    cmp $1, %r12
    jbe 2f
    mov %cl, (%rbx)
    inc %rbx
    inc %rax
    dec %r12
    jmp 1b
2:  movb $0, (%rbx)
    clc
    jmp 9f
8:  stc
9:  pop %r12
    pop %rbx
    ret

.set MIN_ROUNDS, 100000                 # what "user" chooses, see there
.set MAX_ROUNDS, 2000000

# most_rounds(rdi shadow file) -> rax the largest number any account uses
most_rounds:
    push %rbx
    push %r12
    mov $MIN_ROUNDS, %r12d
1:  mov $':', %esi                      # after the name
    call strchr
    test %rax, %rax
    jz 3f
    lea 1(%rax), %rbx
    mov %rbx, %rdi
    call scan_num
    jc 2f
    cmp $MAX_ROUNDS, %rax               # a damaged entry must not slow down
    ja 2f                               # everybody
    cmp %r12, %rax
    cmova %rax, %r12
2:  mov %rbx, %rdi
    mov $'\n', %esi
    call strchr
    lea 1(%rax), %rdi
    test %rax, %rax
    jnz 1b
3:  mov %r12, %rax
    pop %r12
    pop %rbx
    ret

# auth_check(rdi name, rsi password) -> eax 0 when it matches, else 1
# Every name costs the same time, whether it exists or not: as much as the
# account with the most rounds.
FN auth_check
    ENTER
    mov %rdi, %rbx
    mov %rsi, %rbp
    mov $MIN_ROUNDS, %r15d              # for every name
    xor %r13d, %r13d                    # for this account
    xor %r12d, %r12d
    lea shadow_path(%rip), %rdi
    call slurp
    test %rax, %rax
    js 1f
    mov %rax, %r14
    mov %rax, %rdi
    call most_rounds
    mov %rax, %r15
    mov %r14, %rdi
    mov %rbx, %rsi
    call find_entry
    test %rax, %rax
    jz 1f
    mov %rax, %rdi
    call scan_num
    jc 1f
    cmpb $':', (%rdi)
    jne 1f
    cmp $1, %rax
    jb 1f
    mov %rax, %r14
    lea 1(%rdi), %rbx
    lea auth_salt(%rip), %rdi
    mov %rbx, %rsi
    mov $16, %edx
    call hex_decode
    jc 1f
    cmpb $':', 32(%rbx)
    jne 1f
    lea auth_want(%rip), %rdi
    lea 33(%rbx), %rsi
    mov $32, %edx
    call hex_decode
    jc 1f
    mov %r14, %r13
    inc %r12d                           # a complete record was found
1:  mov %r15, %rcx                      # the rounds this account has less, or
    sub %r13, %rcx                      # all of them; the result is not used
    jbe 2f
    call derive
2:  mov %r13, %rcx
    test %r12d, %r12d
    jz 3f
    call derive
3:  lea auth_got(%rip), %rdi
    lea auth_want(%rip), %rsi
    mov $32, %edx
    call memcmp_ct
    test %eax, %eax
    setne %al
    movzbl %al, %eax
    xor $1, %r12d
    or %r12d, %eax
    LEAVE
    ret
derive:                                 # rcx rounds, rbp password -> auth_got
    push %rcx
    mov %rbp, %rdi
    call strlen
    mov %rax, %rsi
    mov %rbp, %rdi
    lea auth_salt(%rip), %rdx
    pop %rcx
    lea auth_got(%rip), %r8
    mov $32, %r9d
    jmp pbkdf2

# audit_event(rdi text): append to the kernel audit log (root only)
FN audit_event
    mov %rdi, %rsi
    mov $2, %edi
    SYS KLOG
    ret
