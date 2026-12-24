# Stage 1: BIOS boot sector.  Loads stage 2 (LBA 1..31) to 0x8000.
.set BOOT_DRIVE, 0x5ff0         # one byte, clear of stack and tables
.code16
.section .text
.globl _start
_start:
    cli
    ljmp $0, $1f
1:  xor %ax, %ax
    mov %ax, %ds
    mov %ax, %es
    mov %ax, %ss
    mov $0x7c00, %sp
    cld
    sti
    mov %dl, BOOT_DRIVE             # BIOS drive number, read by stage 2
    mov $0x41, %ah
    mov $0x55aa, %bx
    int $0x13
    jc fail
    cmp $0xaa55, %bx
    jne fail
    mov $dap, %si
    mov BOOT_DRIVE, %dl
    mov $0x42, %ah
    int $0x13
    jc fail
    ljmp $0, $0x8000
fail:
    mov $msg, %si
2:  lodsb
    test %al, %al
    jz 3f
    mov $0x0e, %ah
    mov $7, %bx
    int $0x10
    jmp 2b
3:  hlt
    jmp 3b
msg: .asciz "Monolith: cannot read boot disk\r\n"
.balign 4
dap:
    .byte 16, 0
    .word 31
    .word 0x8000, 0
    .quad 1

# "MONO" disk signature plus one type-0x7f partition holding MonoFS.  The
# kernel refuses to touch any disk that does not carry both.
    .org 440
    .ascii "MONO"
    .word 0
    .byte 0x80, 0xfe, 0xff, 0xff, 0x7f, 0xfe, 0xff, 0xff
    .long FS_LBA, FS_SECTORS
    .org 510
    .word 0xaa55
