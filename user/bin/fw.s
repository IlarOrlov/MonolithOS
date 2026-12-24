# fw - packet filter control (root)
#   fw [list]
#   fw allow|deny tcp|udp|icmp|any [PORT] [from IP[/PREFIX]]
#   fw policy drop|accept
#   fw flush | save | load
# Rules apply to new inbound traffic, first match wins; replies to our own
# connections always pass.
.include "user.inc"

BSS status, 32
BSS rule, 16
BSS words, 64
BSS line, 256
BSS text, 2048
BSS lineno, 8
BSS dry, 8

FN main
    push %rbx
    push %r12
    mov %rdi, %r12
    lea 8(%rsi), %rbx
    call get_status
    cmp $1, %r12
    jbe .Llist
    .macro CMD word, label
    mov (%rbx), %rdi
    STR %rsi, "\word"
    call streq
    je \label
    .endm
    CMD list, .Llist
    CMD save, .Lsave
    CMD load, .Lload
    mov %rbx, %rdi
    call apply
    test %rax, %rax
    jz .Lok
    js fail
.Lusage:
    DIE "usage: fw [list]\n       fw allow|deny tcp|udp|icmp|any [PORT] [from IP[/PREFIX]]\n       fw policy drop|accept\n       fw flush | save | load\n"
.Lok:
    xor %eax, %eax
    pop %r12
    pop %rbx
    ret
fail:
    STR %rdi, "fw"
    mov %rax, %rsi
    call perr
    mov $1, %edi
    SYS EXIT

get_status:
    xor %edi, %edi
    lea status(%rip), %rsi
    SYS FW
    test %rax, %rax
    js 1f
    ret
1:  DIE "fw: only root can manage the firewall (try su)\n"

.Llist:
    STR %rsi, "drop"
    cmpl $0, status(%rip)
    je 1f
    STR %rsi, "accept"
1:  mov status+16(%rip), %rdx
    PRINTF "default policy: %s, %u packets dropped\n"
    xor %r12d, %r12d
2:  cmp status+8(%rip), %r12d
    jae .Lok
    mov %r12d, %edi
    call describe
    mov %r12d, %esi
    mov rule+FR_HITS(%rip), %edx
    lea text(%rip), %rcx
    PRINTF "%3u  %8u hits  %s\n"
    inc %r12d
    jmp 2b

# describe(edi rule index): the rule in command syntax -> text, rax length
describe:
    push %rbx
    push %r12
    mov %edi, rule(%rip)
    mov $4, %edi
    lea rule(%rip), %rsi
    SYS FW
    test %rax, %rax
    js fail
    STR %rcx, "allow"
    cmpb $1, rule+FR_ACTION(%rip)
    je 1f
    STR %rcx, "deny"
1:  movzbl rule+FR_PROTO(%rip), %edi
    lea protos(%rip), %rax
2:  cmp %dil, (%rax)
    je 3f
    add $8, %rax
    cmpb $0, 1(%rax)
    jne 2b
3:  lea 1(%rax), %r8
    lea text(%rip), %rdi
    mov $256, %esi
    STR %rdx, "%s %s"
    call sprintf
    mov %rax, %rbx
    movzwl rule+FR_PORT(%rip), %ecx
    test %ecx, %ecx
    jz 4f
    lea text(%rip), %rdi
    add %rbx, %rdi
    mov $32, %esi
    STR %rdx, " %u"
    call sprintf
    add %rax, %rbx
4:  mov rule+FR_MASK(%rip), %edi
    test %edi, %edi
    jz 5f
    call mask_prefix
    mov %eax, %r8d
    mov rule+FR_IP(%rip), %ecx
    lea text(%rip), %rdi
    add %rbx, %rdi
    mov $64, %esi
    STR %rdx, " from %i/%u"
    call sprintf
    add %rax, %rbx
5:  mov %rbx, %rax
    pop %r12
    pop %rbx
    ret

.Lsave:
    push %r13
    push %r14
    mov $4096, %edi
    SYS ALLOC
    test %rax, %rax
    js fail
    mov %rax, %r13
    mov %rax, %rdi
    mov $64, %esi
    STR %rcx, "drop"
    cmpl $0, status(%rip)
    je 1f
    STR %rcx, "accept"
1:  STR %rdx, "policy %s\n"
    call sprintf
    lea (%r13,%rax), %r14
    xor %r12d, %r12d
2:  cmp status+8(%rip), %r12d
    jae 3f
    mov %r12d, %edi
    call describe
    lea text(%rip), %rsi
    mov %r14, %rdi
    mov %rax, %rcx
    rep movsb
    movb $10, (%rdi)
    lea 1(%rdi), %r14
    inc %r12d
    jmp 2b
3:  lea rules_file(%rip), %rdi
    mov %r13, %rsi
    mov %r14, %rdx
    sub %r13, %rdx
    mov $O_PRIVATE, %ecx
    call write_file
    test %rax, %rax
    js fail
    pop %r14
    pop %r13
    mov status+8(%rip), %rsi
    PRINTF "rules saved: %u, applied at every boot\n"
    jmp .Lok

# Every line is checked before the first one takes effect.
.Lload:
    movb $1, dry(%rip)
    call pass
    movb $0, dry(%rip)
    mov $3, %edi
    SYS FW
    call pass
    jmp .Lok
pass:
    push %rbx
    lea rules_file(%rip), %rdi
    xor %esi, %esi
    SYS OPEN
    test %rax, %rax
    js fail
    mov %eax, %ebx
    mov %eax, %edi
    call rd_open
    movq $0, lineno(%rip)
1:  lea line(%rip), %rdi
    mov $256, %esi
    call getline
    test %rax, %rax
    js 6f
    incq lineno(%rip)
    lea line(%rip), %rsi                # split into words
    lea words(%rip), %rdi
    xor %ecx, %ecx
2:  mov (%rsi), %al
    test %al, %al
    jz 5f
    cmp $'#', %al
    je 5f
    cmp $' ', %al
    jne 3f
    inc %rsi
    jmp 2b
3:  cmp $6, %ecx
    jae 7f
    mov %rsi, (%rdi,%rcx,8)
    inc %ecx
4:  inc %rsi
    mov (%rsi), %al
    test %al, %al
    jz 5f
    cmp $' ', %al
    jne 4b
    movb $0, (%rsi)
    inc %rsi
    jmp 2b
5:  movq $0, (%rdi,%rcx,8)
    test %ecx, %ecx
    jz 1b
    call apply
    test %rax, %rax
    jz 1b
    js fail
7:  mov lineno(%rip), %rsi
    DIE "fw: /etc/fw.rules line %u is not valid, nothing was changed\n"
6:  mov %ebx, %edi
    SYS CLOSE
    pop %rbx
    ret

# apply(rdi word list ending in 0) -> 0, 1 for a syntax error, or -errno
apply:
    push %rbx
    push %r12
    mov %rdi, %rbx
    movq $0, rule(%rip)
    movq $0, rule+8(%rip)
    CMD flush, .Lflush
    CMD policy, .Lpolicy
    movb $1, rule+FR_ACTION(%rip)
    CMD allow, 1f
    movb $2, rule+FR_ACTION(%rip)
    CMD deny, 1f
.Lbad:
    mov $1, %eax
    jmp .Lapplied
1:  add $8, %rbx                        # protocol
    cmpq $0, (%rbx)
    je .Lbad
    lea protos(%rip), %r12
2:  mov (%rbx), %rdi
    lea 1(%r12), %rsi
    call streq
    je 3f
    add $8, %r12
    cmpb $0, 1(%r12)
    jne 2b
    jmp .Lbad
3:  mov (%r12), %al
    mov %al, rule+FR_PROTO(%rip)
    add $8, %rbx
    mov (%rbx), %rdi                    # port, meaningful for tcp and udp
    test %rdi, %rdi
    jz 5f
    call parse_port
    jc 4f
    cmpb $17, rule+FR_PROTO(%rip)
    je 31f
    cmpb $6, rule+FR_PROTO(%rip)
    jne .Lbad
31: mov %ax, rule+FR_PORT(%rip)
    add $8, %rbx
4:  mov (%rbx), %rdi                    # source
    test %rdi, %rdi
    jz 5f
    STR %rsi, "from"
    call streq
    jne .Lbad
    mov 8(%rbx), %rdi
    test %rdi, %rdi
    jz .Lbad
    call parse_cidr
    jc .Lbad
    mov %eax, rule+FR_IP(%rip)
    mov %edx, rule+FR_MASK(%rip)
    cmpq $0, 16(%rbx)
    jne .Lbad
5:  mov $2, %edi
    lea rule(%rip), %rsi
    jmp .Lissue
.Lflush:
    mov $3, %edi
    jmp .Lissue
.Lpolicy:
    add $8, %rbx
    cmpq $0, (%rbx)
    je .Lbad
    mov $1, %edi
    push %rdi
    push $0
    CMD drop, 6f
    movq $1, (%rsp)
    CMD accept, 6f
    pop %rcx
    pop %rcx
    jmp .Lbad
6:  pop %rsi
    pop %rdi
.Lissue:
    xor %eax, %eax
    cmpb $0, dry(%rip)
    jne .Lapplied
    SYS FW
.Lapplied:
    pop %r12
    pop %rbx
    ret

.section .rodata
rules_file: .asciz "/etc/fw.rules"
protos:                                 # number, name
    .byte 6
    .ascii "tcp\0\0\0\0"
    .byte 17
    .ascii "udp\0\0\0\0"
    .byte 1
    .ascii "icmp\0\0\0"
    .byte 0
    .ascii "any\0\0\0\0"
    .quad 0
