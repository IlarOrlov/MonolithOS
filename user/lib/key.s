# Keys of a terminal in raw mode.
.include "user.inc"
BSS key_fd, 8                           # where they come from, 0 by default

# getkey() -> eax character or K_*
FN getkey
    call getbyte
    cmp $27, %eax
    jne 9f
    call getbyte
    cmp $'[', %eax
    je 1f
    cmp $'O', %eax
    jne getkey
1:  call getbyte
    lea seqs(%rip), %rcx
2:  movzbl (%rcx), %edx
    test %edx, %edx
    jz 3f
    add $2, %rcx
    cmp %edx, %eax
    jne 2b
    movzbl -1(%rcx), %eax
    add $256, %eax
    ret
3:  lea -'0'(%rax), %ecx                # ESC [ n ~
    cmp $9, %ecx
    ja getkey
    push %rcx
4:  call getbyte
    cmp $'~', %eax
    je 5f
    cmp $'0', %eax                      # longer sequence: ignore it
    jb 4b
    cmp $';', %eax
    jbe 4b
5:  pop %rcx
    lea tildes(%rip), %rax
    movzbl (%rax,%rcx), %eax
    test %eax, %eax
    jz getkey
    add $255, %eax
9:  ret

# getbyte() -> eax; ends the program when the terminal is gone
FN getbyte
    push %rax
    mov key_fd(%rip), %edi
    mov %rsp, %rsi
    mov $1, %edx
    SYS READ
    test %rax, %rax
    pop %rax
    jle 2f
    movzbl %al, %eax
    ret
2:  mov $1, %edi
    SYS EXIT

.section .rodata
seqs:   .byte 'A', 0, 'B', 1, 'C', 2, 'D', 3, 'H', 4, 'F', 5, 0
tildes: .byte 0, 5, 0, 9, 6, 7, 8, 5, 6, 0      # K_* - 255 by number before ~
