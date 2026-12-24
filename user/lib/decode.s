# Disassembler for x86-64 integer code, AT&T syntax.  Bytes that are no such
# instruction become .byte.
.include "user.inc"

# operand formats
.set F_NONE, 0
.set F_EG, 1                            # register to r/m
.set F_GE, 2
.set F_AI, 3                            # immediate to accumulator
.set F_EI, 4
.set F_EB, 5                            # signed byte immediate
.set F_E, 6
.set F_Z, 7                             # register in the opcode
.set F_ZB, 8
.set F_ZI, 9
.set F_J8, 10
.set F_J32, 11
.set F_I8, 12
.set F_I32, 13
.set F_I16, 14
.set F_GEI, 15
.set F_GEB, 16
.set F_E1, 17                           # shift by one
.set F_ECL, 18
.set F_MOVX, 19
.set F_STR, 20
.set F_IN8, 21
.set F_INDX, 22
.set F_OUT8, 23
.set F_OUTDX, 24
.set F_CR, 25
.set F_MOFFS, 26
.set F_SHD, 27
.set F_SHDCL, 28
.set F_CONV, 29
.set F_GROUP, 30
.set F_XAX, 31
.set F_SREG, 32
.set F_EW, 33
.set F_ENTER, 34
.set F_EBU, 35                          # unsigned byte immediate (shifts)

# flags
.set W, 1                               # bit 0 of the opcode: byte or full size
.set D64, 2                             # 64 bit without a REX prefix
.set SUF, 4                             # needs a size letter with a memory operand
.set CC, 8                              # condition in the opcode
.set BYTE, 16
.set Q, 32                              # "q" is added with REX.W
.set MEM, 64                            # no register form
.set REG, 128                           # no memory form

BSS code, 8                             # machine code, its size and address
BSS csize, 8
BSS cbase, 8
BSS bad_sp, 8
BSS start, 8                            # first byte of this instruction
BSS p66, 8
BSS prep, 8                             # f2, f3
BSS rep_used, 8
BSS plock, 8
BSS pseg, 8
BSS seg_used, 8
BSS rex, 8
BSS opcode, 8
BSS have_modrm, 8
BSS mod, 8
BSS reg, 8
BSS rm, 8
BSS ea, 96
BSS ins, 160
BSS kind, 8                             # 1 jump, 2 call
BSS target, 8
BSS ripdisp, 8
BSS has_rip, 8
BSS eax_now, 8

# r12 next byte, r13 end, rbx output, rbp table entry, r14d operand size

.macro PUT s
    STR %rsi, "\s"
    call put
.endm

# syscall_name(rdi number) -> rax name, CF when there is no such call
FN syscall_name
    cmp $NSYS, %rdi
    jae 3f
    lea syscall_names(%rip), %rax
1:  test %edi, %edi                     # clears CF
    jz 4f
2:  inc %rax
    cmpb $0, -1(%rax)
    jne 2b
    dec %edi
    jmp 1b
3:  stc
4:  ret

# decode(rdi offset in "code") -> rax length; text in "ins"
#   kind     1 for a jump, 2 for a call, to the address in "target"
#   has_rip  an operand is relative to the next instruction, by "ripdisp"
#   eax_now  the number it puts into %eax, or -1
FN decode
    ENTER
    mov %rsp, bad_sp(%rip)
    mov code(%rip), %r12
    mov %r12, %r13
    add %rdi, %r12
    add csize(%rip), %r13
    mov %r12, start(%rip)
    lea ins(%rip), %rbx
    xor %eax, %eax
    mov %rax, p66(%rip)
    mov %rax, prep(%rip)
    mov %rax, rep_used(%rip)
    mov %rax, plock(%rip)
    mov %rax, pseg(%rip)
    mov %rax, seg_used(%rip)
    mov %rax, rex(%rip)
    mov %rax, have_modrm(%rip)
    mov %rax, kind(%rip)
    mov %rax, has_rip(%rip)
    movq $-1, eax_now(%rip)
1:  call fetch                          # prefixes
    cmp $0x66, %al
    jne 2f
    movb $1, p66(%rip)
    jmp 1b
2:  cmp $0xf0, %al
    jne 3f
    movb $1, plock(%rip)
    jmp 1b
3:  mov %al, %cl
    and $0xfe, %cl
    cmp $0xf2, %cl
    jne 4f
    mov %al, prep(%rip)
    jmp 1b
4:  mov $'c', %ecx
    cmp $0x2e, %al
    je 41f
    mov $'d', %ecx
    cmp $0x3e, %al
    je 41f
    mov $'e', %ecx
    cmp $0x26, %al
    je 41f
    mov $'s', %ecx
    cmp $0x36, %al
    je 41f
    mov $'f', %ecx
    cmp $0x64, %al
    je 41f
    mov $'g', %ecx
    cmp $0x65, %al
    jne 5f
41: mov %cl, pseg(%rip)
    jmp 1b
5:  mov %al, %cl
    and $0xf0, %cl
    cmp $0x40, %cl
    jne 6f
    mov %al, rex(%rip)
    call fetch
6:  xor %ecx, %ecx                      # one-byte opcodes
    cmp $0x0f, %al
    jne 7f
    call fetch
    inc %ecx
    cmp $0x1e, %al                      # endbr64
    jne 7f
    cmpb $0xf3, prep(%rip)
    jne 7f
    call fetch
    cmp $0xfa, %al
    jne bad
    PUT "endbr64"
    movb $1, rep_used(%rip)
    jmp done
7:  mov %al, opcode(%rip)
lookup:                                 # ecx map, al opcode
    lea optable(%rip), %rbp
1:  mov 3(%rbp), %dl
    cmp $0xff, %dl
    je bad
    cmp (%rbp), %cl
    jne 2f
    cmp 1(%rbp), %al
    jb 2f
    cmp 2(%rbp), %al
    jbe 3f
2:  add $16, %rbp
    jmp 1b
3:  mov 4(%rbp), %cl                    # operand size
    mov $1, %r14d
    test $BYTE, %cl
    jnz 5f
    test $W, %cl
    jz 4f
    testb $1, opcode(%rip)
    jz 5f
4:  mov $8, %r14d
    testb $8, rex(%rip)
    jnz 5f
    mov $2, %r14d
    cmpb $0, p66(%rip)
    jne 5f
    mov $4, %r14d
    test $D64, %cl
    jz 5f
    mov $8, %r14d
5:  cmpb $0, p66(%rip)                  # 66 must have made a difference
    je 6f
    cmp $2, %r14d
    jne bad
6:  movzbl 3(%rbp), %eax
    lea formats(%rip), %rdx
    movslq (%rdx,%rax,4), %rax
    add %rdx, %rax
    jmp *%rax
done:
    movb $0, (%rbx)
    cmpb $0, prep(%rip)                 # a prefix without effect here
    je 1f
    cmpb $0, rep_used(%rip)
    je bad
1:  cmpb $0, pseg(%rip)
    je 2f
    cmpb $0, seg_used(%rip)
    je bad
2:  mov %r12, %rax
    sub start(%rip), %rax
    LEAVE
    ret
bad:                                    # one byte of data
    mov bad_sp(%rip), %rsp
    lea ins(%rip), %rdi
    mov $64, %esi
    STR %rdx, ".byte 0x%02x"
    mov start(%rip), %rcx
    movzbl (%rcx), %ecx
    call sprintf
    movb $0, kind(%rip)
    movb $0, has_rip(%rip)
    mov $1, %eax
    LEAVE
    ret

fetch:                                  # -> eax next byte
    cmp %r13, %r12
    jae bad
    movzbl (%r12), %eax
    inc %r12
    ret
fetch_s8:
    call fetch
    movsbq %al, %rax
    ret
fetch_s32:
    lea 4(%r12), %rax
    cmp %r13, %rax
    ja bad
    movslq (%r12), %rax
    add $4, %r12
    ret
fetch_u16:
    lea 2(%r12), %rax
    cmp %r13, %rax
    ja bad
    movzwl (%r12), %eax
    add $2, %r12
    ret
fetch_z:                                # immediate of the operand size, at
    cmp $1, %r14d                       # most 32 bits
    je fetch
    cmp $2, %r14d
    je fetch_u16
    call fetch_s32
    cmp $8, %r14d
    je 1f
    mov %eax, %eax
1:  ret

put:                                    # rsi string -> output
    mov (%rsi), %al
    test %al, %al
    jz 1f
    mov %al, (%rbx)
    inc %rbx
    inc %rsi
    jmp put
1:  ret
comma:
    movw $0x202c, (%rbx)
    add $2, %rbx
    ret
number:                                 # rax signed
    test %rax, %rax
    jns 1f
    movb $'-', (%rbx)
    inc %rbx
    neg %rax
1:  cmp $10, %rax
    jae 2f
    add $'0', %al
    mov %al, (%rbx)
    inc %rbx
    ret
2:  mov %rax, %rcx
    mov %rbx, %rdi
    mov $32, %esi
    STR %rdx, "0x%x"
    call sprintf
    add %rax, %rbx
    ret
imm:                                    # $rax
    movb $'$', (%rbx)
    inc %rbx
    jmp number

register:                               # eax number, r14d size
    movb $'%', (%rbx)
    inc %rbx
    cmp $8, %eax
    jae 5f
    cmp $1, %r14d
    je 3f
    lea reg16(%rip), %rsi               # ax, eax, rax
    cmp $2, %r14d
    je 2f
    movb $'e', (%rbx)
    cmp $4, %r14d
    je 1f
    movb $'r', (%rbx)
1:  inc %rbx
2:  mov (%rsi,%rax,2), %ax
    mov %ax, (%rbx)
    add $2, %rbx
    ret
3:  cmpb $0, rex(%rip)
    je 4f
    add $8, %eax
4:  lea reg8(%rip), %rsi
    lea (%rsi,%rax,4), %rsi
    jmp put
5:  push %rax
    mov %eax, %ecx
    mov %rbx, %rdi
    mov $8, %esi
    STR %rdx, "r%u"
    call sprintf
    add %rax, %rbx
    pop %rax
    cmp $8, %r14d
    je 6f
    mov $'d', %al
    cmp $4, %r14d
    je 7f
    mov $'w', %al
    cmp $2, %r14d
    je 7f
    mov $'b', %al
7:  mov %al, (%rbx)
    inc %rbx
6:  ret

# modrm(): registers to reg and rm, a memory operand as text to "ea"
modrm:
    cmpb $0, have_modrm(%rip)
    jne 9f
    movb $1, have_modrm(%rip)
    push %rbx
    push %r14
    push %r15
    call fetch
    mov %eax, %ecx
    shr $6, %ecx
    mov %ecx, mod(%rip)
    mov %eax, %ecx
    shr $3, %ecx
    and $7, %ecx
    testb $4, rex(%rip)
    jz 1f
    or $8, %ecx
1:  mov %ecx, reg(%rip)
    and $7, %eax
    mov %eax, %r15d                     # base without REX.B
    testb $1, rex(%rip)
    jz 2f
    or $8, %eax
2:  mov %eax, rm(%rip)
    cmpl $3, mod(%rip)
    je 8f
    mov $8, %r14d
    push $-1                            # index
    push $0                             # scale
    push %rax                           # base, -1 none, -2 rip
    cmp $4, %r15d
    jne 4f
    call fetch                          # SIB
    mov %eax, %ecx
    shr $6, %ecx
    mov %rcx, 8(%rsp)
    mov %eax, %ecx
    shr $3, %ecx
    and $7, %ecx
    testb $2, rex(%rip)
    jz 3f
    or $8, %ecx
3:  cmp $4, %ecx
    je 31f
    mov %rcx, 16(%rsp)
31: and $7, %eax
    mov %eax, %r15d
    testb $1, rex(%rip)
    jz 32f
    or $8, %eax
32: mov %rax, (%rsp)
    cmp $5, %r15d
    jne 5f
    cmpl $0, mod(%rip)
    jne 5f
    movq $-1, (%rsp)                    # displacement only
    jmp 41f
4:  cmp $5, %r15d
    jne 5f
    cmpl $0, mod(%rip)
    jne 5f
    movq $-2, (%rsp)
41: call fetch_s32
    jmp 6f
5:  xor %eax, %eax
    cmpl $0, mod(%rip)
    je 6f
    cmpl $1, mod(%rip)
    jne 51f
    call fetch_s8
    jmp 6f
51: call fetch_s32
6:  lea ea(%rip), %rbx                  # write it down
    mov %rax, %r15
    movzbl pseg(%rip), %eax
    test %eax, %eax
    jz 61f
    movb $1, seg_used(%rip)
    movb $'%', (%rbx)
    mov %al, 1(%rbx)
    movw $0x3a73, 2(%rbx)               # "s:"
    add $4, %rbx
61: mov %r15, %rax
    test %rax, %rax
    jnz 62f
    mov (%rsp), %rcx                    # a zero is only needed alone
    and 16(%rsp), %rcx
    cmp $-1, %rcx
    je 62f
    cmpq $-2, (%rsp)
    jne 63f
62: call number
63: mov (%rsp), %rax
    mov %rax, %rcx
    and 16(%rsp), %rcx
    cmp $-1, %rcx
    je 7f
    movb $'(', (%rbx)
    inc %rbx
    cmp $-2, %rax
    jne 64f
    mov %r15, ripdisp(%rip)
    movb $1, has_rip(%rip)
    PUT "%rip"
    jmp 66f
64: cmp $-1, %rax
    je 65f
    call register
65: mov 16(%rsp), %rax
    cmp $-1, %rax
    je 66f
    movb $',', (%rbx)
    inc %rbx
    call register
    mov 8(%rsp), %rcx
    mov (%rsp), %rax                    # scale 1 is written without a base
    test %ecx, %ecx
    jnz 67f
    cmp $-1, %rax
    jne 66f
67: movb $',', (%rbx)
    mov $1, %eax
    shl %cl, %eax
    add $'0', %al
    mov %al, 1(%rbx)
    add $2, %rbx
66: movb $')', (%rbx)
    inc %rbx
7:  movb $0, (%rbx)
    add $24, %rsp
8:  pop %r15
    pop %r14
    pop %rbx
9:  ret

op_e:                                   # r/m operand
    mov rm(%rip), %eax
    cmpl $3, mod(%rip)
    je register
    lea ea(%rip), %rsi
    jmp put
op_g:
    mov reg(%rip), %eax
    jmp register

# mnemonic(): prefixes, name, size letter, then a blank
mnemonic:
    mov 4(%rbp), %cl
    cmpl $3, mod(%rip)
    je 1f
    test $REG, %cl
    jnz bad
    jmp 2f
1:  test $MEM, %cl
    jnz bad
2:  call name
    mov 4(%rbp), %cl
    test $SUF, %cl
    jz 3f
    cmpl $3, mod(%rip)
    je 3f
    call letter
3:  cmpb $'*', -1(%rbx)
    je 4f
    movb $' ', (%rbx)
    inc %rbx
4:  ret
name:
    cmpb $0, plock(%rip)
    je 1f
    PUT "lock "
1:  lea 5(%rbp), %rsi
    cmpb $'#', (%rsi)                   # name chosen by the reg field
    jne 3f
    mov reg(%rip), %eax
    and $7, %eax
    lea alu(%rip), %rcx
    cmpb $'a', 1(%rsi)
    je 2f
    lea shifts(%rip), %rcx
    cmpb $'s', 1(%rsi)
    je 2f
    lea bits(%rip), %rcx
2:  lea (%rcx,%rax,4), %rsi
    cmpb $0, (%rsi)
    je bad
3:  call put
    testb $CC, 4(%rbp)
    jz 4f
    movzbl opcode(%rip), %eax
    and $15, %eax
    lea conds(%rip), %rsi
    lea (%rsi,%rax,4), %rsi
    call put
4:  testb $Q, 4(%rbp)
    jz 5f
    testb $8, rex(%rip)
    jz 5f
    movb $'q', (%rbx)
    inc %rbx
5:  ret
letter:                                 # size letter for r14d
    lea sizes(%rip), %rax
    mov (%rax,%r14), %al
    mov %al, (%rbx)
    inc %rbx
    ret

f_none:
    cmpb $0x90, opcode(%rip)            # nop, pause, xchg
    jne 2f
    cmpb $0, (%rbp)
    jne 2f
    cmpb $0xf3, prep(%rip)
    jne 1f
    movb $1, rep_used(%rip)
    PUT "pause"
    jmp done
1:  testb $1, rex(%rip)
    jnz f_xax
    cmpb $0, p66(%rip)
    jne f_xax
2:  cmpb $0, p66(%rip)
    jne bad
    call name
    jmp done
f_eg:
    call modrm
    call mnemonic
    call op_g
    call comma
    call op_e
    jmp done
f_ge:
    cmpb $1, (%rbp)                     # popcnt, tzcnt and lzcnt need F3
    jne 1f
    mov opcode(%rip), %al
    cmp $0xb8, %al
    je 2f
    cmp $0xbc, %al
    je 3f
    cmp $0xbd, %al
    je 3f
1:  call modrm
    call mnemonic
    call op_e
    call comma
    call op_g
    jmp done
2:  cmpb $0xf3, prep(%rip)
    jne bad
    movb $1, rep_used(%rip)
    jmp 1b
3:  cmpb $0xf3, prep(%rip)
    jne 1b
    movb $1, rep_used(%rip)
    call modrm
    PUT "tzcnt "
    cmpb $0xbc, opcode(%rip)
    je 4f
    movb $'l', -6(%rbx)
4:  call op_e
    call comma
    call op_g
    jmp done
f_ai:
    call fetch_z
    push %rax
    call name
    movb $' ', (%rbx)
    inc %rbx
    pop %rax
    call imm
    call comma
    xor %eax, %eax
    call register
    jmp done
f_ei:
    call modrm
    call fetch_z
    jmp 1f
f_ebu:
    call modrm
    call fetch
    jmp 1f
f_eb:
    call modrm
    call fetch_s8
1:  push %rax
    call mnemonic
    pop %rax
    call imm
    call comma
    call op_e
    jmp done
f_e:
    cmpb $0xc7, opcode(%rip)            # cmpxchg8b becomes 16b with REX.W
    jne 1f
    cmpb $'c', 5(%rbp)
    jne 1f
    testb $8, rex(%rip)
    jz 1f
    call modrm
    cmpb $0, plock(%rip)
    je 11f
    PUT "lock "
11: PUT "cmpxchg16b "
    call op_e
    jmp done
1:  call modrm
    call mnemonic
    call op_e
    jmp done
f_ew:
    mov $2, %r14d
    jmp f_e
f_z:
    call name
    movb $' ', (%rbx)
    inc %rbx
    call opreg
    jmp done
opreg:                                  # register in the opcode
    movzbl opcode(%rip), %eax
    and $7, %eax
    testb $1, rex(%rip)
    jz register
    or $8, %eax
    jmp register
f_zb:
    mov $1, %r14d
    call fetch
    jmp 1f
f_zi:
    cmp $8, %r14d
    je 2f
    call fetch_z
    testb $1, rex(%rip)
    jnz 1f
    cmp $4, %r14d
    jne 1f
    cmpb $0xb8, opcode(%rip)
    jne 1f
    mov %rax, eax_now(%rip)             # may be a system call number
1:  push %rax
    PUT "mov "
    pop %rax
    call imm
    jmp 3f
2:  lea 8(%r12), %rax
    cmp %r13, %rax
    ja bad
    push (%r12)
    mov %rax, %r12
    PUT "movabs $"
    pop %rcx                            # all 64 bits, unsigned
    mov %rbx, %rdi
    mov $32, %esi
    STR %rdx, "0x%x"
    call sprintf
    add %rax, %rbx
3:  call comma
    call opreg
    jmp done
f_j8:
    cmpb $0, p66(%rip)
    jne bad
    call fetch_s8
    jmp 1f
f_j32:
    cmpb $0, p66(%rip)
    jne bad
    call fetch_s32
1:  mov %r12, %rcx
    sub code(%rip), %rcx
    add cbase(%rip), %rcx
    add %rcx, %rax
    mov %rax, target(%rip)
    movb $1, kind(%rip)
    cmpb $0, (%rbp)
    jne 2f
    cmpb $0xe8, opcode(%rip)
    jne 2f
    movb $2, kind(%rip)
2:  call name
    mov %rbx, %rdi
    mov $32, %esi
    STR %rdx, " 0x%x"
    mov target(%rip), %rcx
    call sprintf
    add %rax, %rbx
    jmp done
f_i8:
    cmpb $0, p66(%rip)
    jne bad
    call fetch_s8
    cmpb $0xcd, opcode(%rip)            # int counts from 0 to 255
    jne 1f
    movzbl %al, %eax
    jmp 1f
f_i16:
    call fetch_u16
    jmp 1f
f_i32:
    cmpb $0, p66(%rip)
    jne bad
    call fetch_s32
1:  push %rax
    call name
    movb $' ', (%rbx)
    inc %rbx
    pop %rax
    call imm
    jmp done
f_enter:
    call fetch_u16
    push %rax
    call fetch
    push %rax
    PUT "enter "
    mov 8(%rsp), %rax
    call imm
    call comma
    pop %rax
    call imm
    pop %rax
    jmp done
f_gei:
    call modrm
    call fetch_z
    jmp 1f
f_geb:
    call modrm
    call fetch_s8
1:  push %rax
    call mnemonic
    pop %rax
    call imm
    call comma
    call op_e
    call comma
    call op_g
    jmp done
f_e1:
    call modrm
    call mnemonic
    PUT "$1"
    call comma
    call op_e
    jmp done
f_ecl:
    call modrm
    call mnemonic
    PUT "%cl"
    call comma
    call op_e
    jmp done
f_shd:
    call modrm
    call fetch
    push %rax
    call mnemonic
    pop %rax
    call imm
1:  call comma
    call op_g
    call comma
    call op_e
    jmp done
f_shdcl:
    call modrm
    call mnemonic
    PUT "%cl"
    jmp 1b
f_movx:                                 # sign and zero extension
    cmpb $0, (%rbp)
    jne 1f
    cmp $8, %r14d                       # movslq
    jne bad
1:  call modrm
    call name
    push %r14
    mov $4, %r14d                       # source size
    cmpb $0, (%rbp)
    je 1f
    mov $1, %r14d
    testb $1, opcode(%rip)
    jz 1f
    inc %r14d
1:  call letter
    xchg (%rsp), %r14
    call letter
    movb $' ', (%rbx)
    inc %rbx
    xchg (%rsp), %r14
    call op_e
    pop %r14
    call comma
    call op_g
    jmp done
f_str:                                  # string instructions
    movzbl prep(%rip), %eax
    test %eax, %eax
    jz 3f
    movb $1, rep_used(%rip)
    mov opcode(%rip), %cl
    and $0xf6, %cl
    cmp $0xa6, %cl                      # cmps, scas
    STR %rsi, "rep "
    jne 1f
    STR %rsi, "repne "
    cmp $0xf2, %al
    je 2f
    STR %rsi, "repe "
    jmp 2f
1:  cmp $0xf3, %al
    jne bad
2:  call put
3:  call name
    call letter
    jmp done
f_in8:
    call port_size
    call fetch
    push %rax
    PUT "in "
    pop %rax
    call imm
    jmp 1f
f_indx:
    call port_size
    PUT "in %dx"
1:  call comma
    xor %eax, %eax
    call register
    jmp done
f_out8:
    call port_size
    call fetch
    push %rax
    PUT "out "
    xor %eax, %eax
    call register
    call comma
    pop %rax
    call imm
    jmp done
f_outdx:
    call port_size
    PUT "out "
    xor %eax, %eax
    call register
    PUT ", %dx"
    jmp done
port_size:                              # at most 32 bits
    cmp $8, %r14d
    jne 1f
    mov $4, %r14d
1:  ret
f_cr:                                   # control and debug registers
    call modrm
    cmpl $3, mod(%rip)
    jne bad
    mov $8, %r14d
    PUT "mov "
    testb $2, opcode(%rip)
    jnz 1f
    call special
    call comma
    call op_e
    jmp done
1:  call op_e
    call comma
    call special
    jmp done
special:
    PUT "%cr"
    testb $1, opcode(%rip)
    jz 1f
    movb $'d', -2(%rbx)
1:  mov reg(%rip), %ecx
    mov %rbx, %rdi
    mov $8, %esi
    STR %rdx, "%u"
    call sprintf
    add %rax, %rbx
    ret
f_moffs:
    lea 8(%r12), %rax
    cmp %r13, %rax
    ja bad
    push (%r12)
    mov %rax, %r12
    PUT "movabs "
    testb $2, opcode(%rip)
    jz 1f
    xor %eax, %eax
    call register
    call comma
1:  mov (%rsp), %rcx
    mov %rbx, %rdi
    mov $32, %esi
    STR %rdx, "0x%x"
    call sprintf
    add %rax, %rbx
    pop %rax
    testb $2, opcode(%rip)
    jnz done
    call comma
    xor %eax, %eax
    call register
    jmp done
f_conv:                                 # cbtw cwtl cltq, cwtd cltd cqto
    lea convs(%rip), %rsi
    testb $1, opcode(%rip)
    jz 1f
    add $15, %rsi
1:  cmp $2, %r14d
    je 2f
    add $5, %rsi
    cmp $4, %r14d
    je 2f
    add $5, %rsi
2:  call put
    jmp done
f_group:                                # the reg field continues the opcode
    call modrm
    movzbl 5(%rbp), %ecx
    mov reg(%rip), %eax
    and $7, %eax
    cmpl $3, mod(%rip)
    jne lookup
    cmp $20, %ecx                       # register forms with names of their own
    jb lookup
    mov -1(%r12), %al
    inc %ecx
    jmp lookup
f_xax:
    PUT "xchg "
    call opreg
    call comma
    xor %eax, %eax
    call register
    jmp done
f_sreg:
    call modrm
    mov reg(%rip), %eax
    cmp $5, %eax
    ja bad
    PUT "mov "
    testb $2, opcode(%rip)
    jnz 1f
    call segreg
    call comma
    call op_e
    jmp done
1:  cmpl $3, mod(%rip)
    jne 2f
    mov $4, %r14d
2:  call op_e
    call comma
    call segreg
    jmp done
segreg:
    movb $'%', (%rbx)
    mov reg(%rip), %eax
    lea segs(%rip), %rsi
    mov (%rsi,%rax), %al
    mov %al, 1(%rbx)
    movb $'s', 2(%rbx)
    add $3, %rbx
    ret

.section .rodata
reg16:  .ascii "axcxdxbxspbpsidi"
reg8:   .ascii "al\0\0cl\0\0dl\0\0bl\0\0ah\0\0ch\0\0dh\0\0bh\0\0"
        .ascii "al\0\0cl\0\0dl\0\0bl\0\0spl\0bpl\0sil\0dil\0"
sizes:  .ascii "?bw?l???q"
segs:   .ascii "ecsdfg"
conds:  .ascii "o\0\0\0no\0\0b\0\0\0ae\0\0e\0\0\0ne\0\0be\0\0a\0\0\0"
        .ascii "s\0\0\0ns\0\0p\0\0\0np\0\0l\0\0\0ge\0\0le\0\0g\0\0\0"
alu:    .ascii "add\0or\0\0adc\0sbb\0and\0sub\0xor\0cmp\0"
shifts: .ascii "rol\0ror\0rcl\0rcr\0shl\0shr\0\0\0\0\0sar\0"
bits:   .ascii "\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0bt\0\0bts\0btr\0btc\0"
convs:  .asciz "cbtw", "cwtl", "cltq", "cwtd", "cltd", "cqto"
syscall_names:
        .asciz "exit", "read", "write", "open", "close", "spawn", "wait", "getpid"
        .asciz "yield", "sleep", "alloc", "random", "time", "uptime", "readdir"
        .asciz "stat", "unlink", "mkdir", "rename", "chdir", "getcwd", "pipe"
        .asciz "kill", "ttymode", "setuid", "getuid", "pledge", "proclist"
        .asciz "sysinfo", "klog", "power", "pciinfo", "chmod", "chown", "seek"
        .asciz "shield", "udp_open", "sendto", "recvfrom", "connect", "listen"
        .asciz "accept", "ping", "netcfg", "fw", "sniff", "shutdown", "debug"
.balign 4
formats:
    .irp f, none eg ge ai ei eb e z zb zi j8 j32 i8 i32 i16 gei geb e1 ecl movx str in8 indx out8 outdx cr moffs shd shdcl conv group xax sreg ew enter ebu
    .long f_\f - formats
    .endr

.balign 16
optable:                                # map, first, last, format, flags, name
    .macro OPC map, first, last, fmt, flags, name
98: .byte \map, \first, \last, \fmt, \flags
    .ascii "\name"
    .org 98b+16, 0
    .endm
    .macro GRP map, op, last, group
98: .byte \map, \op, \last, F_GROUP, 0, \group
    .org 98b+16, 0
    .endm
    .macro ALU base, name
    OPC 0, \base, \base+1, F_EG, W, \name
    OPC 0, \base+2, \base+3, F_GE, W, \name
    OPC 0, \base+4, \base+5, F_AI, W, \name
    .endm
    ALU 0x00, add
    ALU 0x08, or
    ALU 0x10, adc
    ALU 0x18, sbb
    ALU 0x20, and
    ALU 0x28, sub
    ALU 0x30, xor
    ALU 0x38, cmp
    OPC 0, 0x50, 0x57, F_Z, D64, push
    OPC 0, 0x58, 0x5f, F_Z, D64, pop
    OPC 0, 0x63, 0x63, F_MOVX, 0, movs
    OPC 0, 0x68, 0x68, F_I32, 0, push
    OPC 0, 0x69, 0x69, F_GEI, 0, imul
    OPC 0, 0x6a, 0x6a, F_I8, 0, push
    OPC 0, 0x6b, 0x6b, F_GEB, 0, imul
    OPC 0, 0x6c, 0x6d, F_STR, W, ins
    OPC 0, 0x6e, 0x6f, F_STR, W, outs
    OPC 0, 0x70, 0x7f, F_J8, CC, j
    OPC 0, 0x80, 0x81, F_EI, W|SUF, "#a"
    OPC 0, 0x83, 0x83, F_EB, SUF, "#a"
    OPC 0, 0x84, 0x85, F_EG, W, test
    OPC 0, 0x86, 0x87, F_EG, W, xchg
    OPC 0, 0x88, 0x89, F_EG, W, mov
    OPC 0, 0x8a, 0x8b, F_GE, W, mov
    OPC 0, 0x8c, 0x8c, F_SREG, 0, mov
    OPC 0, 0x8d, 0x8d, F_GE, MEM, lea
    OPC 0, 0x8e, 0x8e, F_SREG, 0, mov
    GRP 0, 0x8f, 0x8f, 2
    OPC 0, 0x90, 0x90, F_NONE, 0, nop
    OPC 0, 0x91, 0x97, F_XAX, 0, xchg
    OPC 0, 0x98, 0x99, F_CONV, 0, cwtl
    OPC 0, 0x9b, 0x9b, F_NONE, 0, fwait
    OPC 0, 0x9c, 0x9c, F_NONE, 0, pushf
    OPC 0, 0x9d, 0x9d, F_NONE, 0, popf
    OPC 0, 0x9e, 0x9e, F_NONE, 0, sahf
    OPC 0, 0x9f, 0x9f, F_NONE, 0, lahf
    OPC 0, 0xa0, 0xa3, F_MOFFS, W, movabs
    OPC 0, 0xa4, 0xa5, F_STR, W, movs
    OPC 0, 0xa6, 0xa7, F_STR, W, cmps
    OPC 0, 0xa8, 0xa9, F_AI, W, test
    OPC 0, 0xaa, 0xab, F_STR, W, stos
    OPC 0, 0xac, 0xad, F_STR, W, lods
    OPC 0, 0xae, 0xaf, F_STR, W, scas
    OPC 0, 0xb0, 0xb7, F_ZB, 0, mov
    OPC 0, 0xb8, 0xbf, F_ZI, 0, mov
    OPC 0, 0xc0, 0xc1, F_EBU, W|SUF, "#s"
    OPC 0, 0xc2, 0xc2, F_I16, 0, ret
    OPC 0, 0xc3, 0xc3, F_NONE, 0, ret
    GRP 0, 0xc6, 0xc7, 3
    OPC 0, 0xc8, 0xc8, F_ENTER, 0, enter
    OPC 0, 0xc9, 0xc9, F_NONE, 0, leave
    OPC 0, 0xca, 0xca, F_I16, Q, lret
    OPC 0, 0xcb, 0xcb, F_NONE, Q, lret
    OPC 0, 0xcc, 0xcc, F_NONE, 0, int3
    OPC 0, 0xcd, 0xcd, F_I8, 0, int
    OPC 0, 0xcf, 0xcf, F_NONE, Q, iret
    OPC 0, 0xd0, 0xd1, F_E1, W|SUF, "#s"
    OPC 0, 0xd2, 0xd3, F_ECL, W|SUF, "#s"
    OPC 0, 0xd7, 0xd7, F_NONE, 0, xlat
    OPC 0, 0xe0, 0xe0, F_J8, 0, loopne
    OPC 0, 0xe1, 0xe1, F_J8, 0, loope
    OPC 0, 0xe2, 0xe2, F_J8, 0, loop
    OPC 0, 0xe3, 0xe3, F_J8, 0, jrcxz
    OPC 0, 0xe4, 0xe5, F_IN8, W, in
    OPC 0, 0xe6, 0xe7, F_OUT8, W, out
    OPC 0, 0xe8, 0xe8, F_J32, 0, call
    OPC 0, 0xe9, 0xe9, F_J32, 0, jmp
    OPC 0, 0xeb, 0xeb, F_J8, 0, jmp
    OPC 0, 0xec, 0xed, F_INDX, W, in
    OPC 0, 0xee, 0xef, F_OUTDX, W, out
    OPC 0, 0xf4, 0xf4, F_NONE, 0, hlt
    OPC 0, 0xf5, 0xf5, F_NONE, 0, cmc
    GRP 0, 0xf6, 0xf7, 4
    OPC 0, 0xf8, 0xf8, F_NONE, 0, clc
    OPC 0, 0xf9, 0xf9, F_NONE, 0, stc
    OPC 0, 0xfa, 0xfa, F_NONE, 0, cli
    OPC 0, 0xfb, 0xfb, F_NONE, 0, sti
    OPC 0, 0xfc, 0xfc, F_NONE, 0, cld
    OPC 0, 0xfd, 0xfd, F_NONE, 0, std
    GRP 0, 0xfe, 0xfe, 5
    GRP 0, 0xff, 0xff, 6

    GRP 1, 0x00, 0x00, 7
    GRP 1, 0x01, 0x01, 20
    OPC 1, 0x02, 0x02, F_GE, 0, lar
    OPC 1, 0x03, 0x03, F_GE, 0, lsl
    OPC 1, 0x05, 0x05, F_NONE, 0, syscall
    OPC 1, 0x06, 0x06, F_NONE, 0, clts
    OPC 1, 0x07, 0x07, F_NONE, Q, sysret
    OPC 1, 0x08, 0x08, F_NONE, 0, invd
    OPC 1, 0x09, 0x09, F_NONE, 0, wbinvd
    OPC 1, 0x0b, 0x0b, F_NONE, 0, ud2
    OPC 1, 0x1f, 0x1f, F_E, SUF, nop
    OPC 1, 0x20, 0x23, F_CR, 0, mov
    OPC 1, 0x30, 0x30, F_NONE, 0, wrmsr
    OPC 1, 0x31, 0x31, F_NONE, 0, rdtsc
    OPC 1, 0x32, 0x32, F_NONE, 0, rdmsr
    OPC 1, 0x33, 0x33, F_NONE, 0, rdpmc
    OPC 1, 0x40, 0x4f, F_GE, CC, cmov
    OPC 1, 0x80, 0x8f, F_J32, CC, j
    OPC 1, 0x90, 0x9f, F_E, CC|BYTE, set
    OPC 1, 0xa0, 0xa0, F_NONE, 0, "push %fs"
    OPC 1, 0xa1, 0xa1, F_NONE, 0, "pop %fs"
    OPC 1, 0xa2, 0xa2, F_NONE, 0, cpuid
    OPC 1, 0xa3, 0xa3, F_EG, 0, bt
    OPC 1, 0xa4, 0xa4, F_SHD, 0, shld
    OPC 1, 0xa5, 0xa5, F_SHDCL, 0, shld
    OPC 1, 0xa8, 0xa8, F_NONE, 0, "push %gs"
    OPC 1, 0xa9, 0xa9, F_NONE, 0, "pop %gs"
    OPC 1, 0xab, 0xab, F_EG, 0, bts
    OPC 1, 0xac, 0xac, F_SHD, 0, shrd
    OPC 1, 0xad, 0xad, F_SHDCL, 0, shrd
    GRP 1, 0xae, 0xae, 22
    OPC 1, 0xaf, 0xaf, F_GE, 0, imul
    OPC 1, 0xb0, 0xb1, F_EG, W, cmpxchg
    OPC 1, 0xb3, 0xb3, F_EG, 0, btr
    OPC 1, 0xb6, 0xb7, F_MOVX, 0, movz
    OPC 1, 0xb8, 0xb8, F_GE, 0, popcnt
    OPC 1, 0xba, 0xba, F_EBU, SUF, "#b"
    OPC 1, 0xbb, 0xbb, F_EG, 0, btc
    OPC 1, 0xbc, 0xbc, F_GE, 0, bsf
    OPC 1, 0xbd, 0xbd, F_GE, 0, bsr
    OPC 1, 0xbe, 0xbf, F_MOVX, 0, movs
    OPC 1, 0xc0, 0xc1, F_EG, W, xadd
    OPC 1, 0xc3, 0xc3, F_EG, MEM, movnti
    GRP 1, 0xc7, 0xc7, 8
    OPC 1, 0xc8, 0xcf, F_Z, 0, bswap

    OPC 2, 0, 0, F_E, D64|SUF, pop
    OPC 3, 0, 0, F_EI, W|SUF, mov
    OPC 4, 0, 1, F_EI, W|SUF, test
    OPC 4, 2, 2, F_E, W|SUF, not
    OPC 4, 3, 3, F_E, W|SUF, neg
    OPC 4, 4, 4, F_E, W|SUF, mul
    OPC 4, 5, 5, F_E, W|SUF, imul
    OPC 4, 6, 6, F_E, W|SUF, div
    OPC 4, 7, 7, F_E, W|SUF, idiv
    OPC 5, 0, 0, F_E, BYTE|SUF, inc
    OPC 5, 1, 1, F_E, BYTE|SUF, dec
    OPC 6, 0, 0, F_E, SUF, inc
    OPC 6, 1, 1, F_E, SUF, dec
    OPC 6, 2, 2, F_E, D64, "call *"
    OPC 6, 4, 4, F_E, D64, "jmp *"
    OPC 6, 6, 6, F_E, D64|SUF, push
    OPC 7, 0, 0, F_EW, 0, sldt
    OPC 7, 1, 1, F_EW, 0, str
    OPC 7, 2, 2, F_EW, 0, lldt
    OPC 7, 3, 3, F_EW, 0, ltr
    OPC 7, 4, 4, F_EW, 0, verr
    OPC 7, 5, 5, F_EW, 0, verw
    OPC 8, 1, 1, F_E, MEM, cmpxchg8b
    OPC 8, 6, 6, F_E, REG, rdrand
    OPC 8, 7, 7, F_E, REG, rdseed
    OPC 20, 0, 0, F_E, 0, sgdt          # 0f 01 with memory ...
    OPC 20, 1, 1, F_E, 0, sidt
    OPC 20, 2, 2, F_E, 0, lgdt
    OPC 20, 3, 3, F_E, 0, lidt
    OPC 20, 4, 4, F_EW, 0, smsw
    OPC 20, 6, 6, F_EW, 0, lmsw
    OPC 20, 7, 7, F_E, 0, invlpg
    OPC 21, 0xc8, 0xc8, F_NONE, 0, monitor  # ... and with registers
    OPC 21, 0xc9, 0xc9, F_NONE, 0, mwait
    OPC 21, 0xca, 0xca, F_NONE, 0, clac
    OPC 21, 0xcb, 0xcb, F_NONE, 0, stac
    OPC 21, 0xd0, 0xd0, F_NONE, 0, xgetbv
    OPC 21, 0xd1, 0xd1, F_NONE, 0, xsetbv
    OPC 21, 0xf0, 0xf7, F_EW, 0, lmsw
    OPC 21, 0xf8, 0xf8, F_NONE, 0, swapgs
    OPC 21, 0xf9, 0xf9, F_NONE, 0, rdtscp
    OPC 22, 0, 0, F_E, 0, fxsave
    OPC 22, 1, 1, F_E, 0, fxrstor
    OPC 22, 7, 7, F_E, 0, clflush
    OPC 23, 0xe8, 0xe8, F_NONE, 0, lfence
    OPC 23, 0xf0, 0xf0, F_NONE, 0, mfence
    OPC 23, 0xf8, 0xf8, F_NONE, 0, sfence
    .byte 0, 0, 0, 0xff
