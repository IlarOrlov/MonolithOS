# Labels of a program, from the symbol table of its ELF file.
.include "user.inc"

.set E_SHOFF, 40
.set E_SHENTSIZE, 58
.set E_SHNUM, 60
.set SH_TYPE, 4
.set SH_OFFSET, 24
.set SH_SIZE, 32
.set SH_LINK, 40
.set ST_INFO, 4
.set ST_SHNDX, 6
.set ST_VALUE, 8

BSS sym_tab, 8
BSS sym_num, 8
BSS sym_str, 8                          # their names
BSS sym_strlen, 8

# sym_load(rdi file in memory, rsi size): use its symbol table, when it has a
# sound one
FN sym_load
    movq $0, sym_num(%rip)
    cmp $64, %rsi
    jb 9f
    cmpw $64, E_SHENTSIZE(%rdi)
    jne 9f
    movzwl E_SHNUM(%rdi), %r8d
    mov E_SHOFF(%rdi), %rax
    mov %r8d, %edx
    shl $6, %edx
    call .Linside
    jc 9f
    lea (%rdi,%rax), %r9                # section headers
    mov %r9, %r10
    mov %r8d, %r11d
1:  test %r11d, %r11d
    jz 9f
    cmpl $2, SH_TYPE(%r10)
    je 2f
    add $64, %r10
    dec %r11d
    jmp 1b
2:  mov SH_LINK(%r10), %r11d            # the section with the names
    cmp %r8d, %r11d
    jae 9f
    shl $6, %r11
    add %r9, %r11
    mov SH_OFFSET(%r11), %rax
    mov SH_SIZE(%r11), %rdx
    test %rdx, %rdx
    jz 9f
    call .Linside
    jc 9f
    add %rdi, %rax
    cmpb $0, -1(%rax,%rdx)
    jne 9f
    mov %rax, sym_str(%rip)
    mov %rdx, sym_strlen(%rip)
    mov SH_OFFSET(%r10), %rax
    mov SH_SIZE(%r10), %rdx
    call .Linside
    jc 9f
    add %rdi, %rax
    mov %rax, sym_tab(%rip)
    mov %rdx, %rax
    xor %edx, %edx
    mov $24, %ecx
    div %rcx
    mov %rax, sym_num(%rip)
9:  ret
.Linside:                               # CF unless rax .. rax+rdx is inside
    cmp %rax, %rsi
    jb 1f
    mov %rsi, %rcx
    sub %rax, %rcx
    cmp %rdx, %rcx
1:  ret

# sym_get(edi index) -> rax address, rsi name ("" for what is no label);
# CF after the last one
FN sym_get
    mov %edi, %edi
    cmp sym_num(%rip), %rdi
    jae 3f
    lea (%rdi,%rdi,2), %rdx
    mov sym_tab(%rip), %rax
    lea (%rax,%rdx,8), %rdx
    lea .Lnone(%rip), %rsi
    mov (%rdx), %eax
    cmp sym_strlen(%rip), %rax
    jae 1f
    cmpw $0, ST_SHNDX(%rdx)             # not defined here
    je 1f
    mov ST_INFO(%rdx), %cl
    and $15, %cl
    cmp $3, %cl                         # names of sections and source files
    jae 1f
    add sym_str(%rip), %rax
    mov %rax, %rsi
1:  mov $-1, %rax
    cmpb $0, (%rsi)
    je 2f
    mov ST_VALUE(%rdx), %rax
2:  clc
    ret
3:  stc
    ret
    .section .rodata
.Lnone: .byte 0

# sym_find(rdi name) -> rax address, CF when unknown
FN sym_find
    push %rbx
    push %r12
    push %r13
    mov %rdi, %r12
    xor %ebx, %ebx
1:  mov %ebx, %edi
    call sym_get
    jc 9f
    inc %ebx
    mov %rax, %r13
    cmpb $0, (%rsi)
    je 1b
    mov %r12, %rdi
    call streq
    jne 1b
    mov %r13, %rax
    clc
9:  pop %r13
    pop %r12
    pop %rbx
    ret

# sym_at(rdi address) -> rax the nearest label at or before it, rdx distance;
# CF when there is none
FN sym_at
    push %rbx
    push %r12
    push %r13
    push %r14
    mov %rdi, %r12
    xor %ebx, %ebx
    mov $-1, %r13                       # distance
1:  mov %ebx, %edi
    call sym_get
    jc 2f
    inc %ebx
    cmpb $0, (%rsi)
    je 1b
    mov %r12, %rdx
    sub %rax, %rdx
    jb 1b
    cmp %r13, %rdx
    jae 1b
    mov %rdx, %r13
    mov %rsi, %r14
    jmp 1b
2:  mov %r14, %rax
    mov %r13, %rdx
    lea 1(%r13), %rcx
    cmp $1, %rcx                        # CF when it is still -1
    pop %r14
    pop %r13
    pop %r12
    pop %rbx
    ret
