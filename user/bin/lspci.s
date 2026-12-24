# lspci - devices on the PCI bus
.include "user.inc"
BSS rec, 16
FN main
    push %rbx
    push %r12
    xor %ebx, %ebx
1:  mov %rbx, %rdi
    lea rec(%rip), %rsi
    SYS PCIINFO
    test %rax, %rax
    jle 9f
    inc %rbx
    mov rec(%rip), %eax                 # bus<<16 | dev<<11 | fn<<8
    mov %eax, %esi
    shr $16, %esi
    mov %eax, %edx
    shr $11, %edx
    and $31, %edx
    mov %eax, %ecx
    shr $8, %ecx
    and $7, %ecx
    movzwl rec+4(%rip), %r8d
    movzwl rec+6(%rip), %r9d
    PRINTF "%02x:%02x.%u  %04x:%04x  "
    movzwl rec+10(%rip), %eax           # class, subclass
    lea classes(%rip), %r12
2:  movzwl (%r12), %ecx
    lea 2(%r12), %rsi
    cmp %eax, %ecx
    je 4f
    cmp $0xffff, %ecx
    je 4f
    mov %rsi, %r12
3:  cmpb $0, (%r12)
    lea 1(%r12), %r12
    jne 3b
    jmp 2b
4:  PRINTF "%s"
    mov rec+12(%rip), %esi
    lea -1(%rsi), %eax
    cmp $14, %eax
    ja 5f
    PRINTF " (irq %u)"
5:  mov $10, %edi
    call putc
    jmp 1b
9:  xor %eax, %eax
    pop %r12
    pop %rbx
    ret
.section .rodata
classes:
    .macro CL c, s
    .word \c
    .asciz "\s"
    .endm
    CL 0x0100, "SCSI controller"
    CL 0x0101, "IDE controller"
    CL 0x0106, "SATA controller"
    CL 0x0108, "NVMe controller"
    CL 0x0200, "Ethernet controller"
    CL 0x0280, "Network controller"
    CL 0x0300, "VGA display"
    CL 0x0302, "3D controller"
    CL 0x0380, "Display controller"
    CL 0x0401, "Audio device"
    CL 0x0403, "HD Audio controller"
    CL 0x0500, "RAM controller"
    CL 0x0600, "Host bridge"
    CL 0x0601, "ISA bridge"
    CL 0x0604, "PCI bridge"
    CL 0x0680, "Other bridge"
    CL 0x0780, "Communication controller"
    CL 0x0c03, "USB controller"
    CL 0x0c05, "SMBus controller"
    CL 0xffff, "Unknown device"
