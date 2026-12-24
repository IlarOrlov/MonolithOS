# Stage 2: collect the memory map, load the kernel, enter long mode, check
# the kernel's SHA-256 against the digest assembled into this loader, jump.
.include "macros.inc"

.set BOOTINFO, 0x6000           # u32 count; entries of 24 bytes at +16
.set LOADSEG, 0x1000            # kernel bounce buffer, physical 0x10000
.set KPHYS, 0x200000
.set KVIRT, 0xffffffff80200000
.set BOOT_DRIVE, 0x5ff0         # BIOS drive number saved by stage 1
.set PT, 0x1000                 # temporary page tables 0x1000..0x4fff

.code16
.section .text.start,"ax"
.globl _start
_start:
    mov $0x0003, %ax            # 80x25 text
    int $0x10
    mov $msg_load, %si
    call puts16

    mov $0x2401, %ax            # A20 through the BIOS, then port 0x92
    int $0x15
    in $0x92, %al
    or $2, %al
    and $0xfe, %al
    out %al, $0x92

    # Long mode available?
    mov $0x80000000, %eax
    cpuid
    cmp $0x80000001, %eax
    jb no_lm
    mov $0x80000001, %eax
    cpuid
    bt $29, %edx
    jnc no_lm
    bt $20, %edx                # no-execute is mandatory for Monolith
    jnc no_lm

    # E820 memory map
    xor %ebx, %ebx
    mov %ebx, BOOTINFO
    mov $BOOTINFO+16, %di
1:  mov $0xe820, %eax
    mov $24, %ecx
    mov $0x534d4150, %edx
    movl $1, 20(%di)
    int $0x15
    jc 2f
    cmp $0x534d4150, %eax
    jne 2f
    incl BOOTINFO
    add $24, %di
    cmpl $64, BOOTINFO
    jae 2f
    test %ebx, %ebx
    jnz 1b
2:  cmpl $0, BOOTINFO
    je no_mem

    # Kernel sectors, 32 at a time
    mov $KSECTORS, %bp
3:  mov $32, %ax
    cmp %ax, %bp
    jae 4f
    mov %bp, %ax
4:  mov %ax, dap_n
    mov $dap, %si
    mov BOOT_DRIVE, %dl
    mov $0x42, %ah
    int $0x13
    jc io_err
    mov dap_n, %ax
    add %ax, dap_lba
    sub %ax, %bp
    shl $5, %ax
    add %ax, dap_seg
    test %bp, %bp
    jnz 3b

    cli
    mov $0xff, %al              # mask both PICs until the kernel is ready
    out %al, $0x21
    out %al, $0xa1

    # PML4[0], [256], [511] all lead to the first GiB as 2 MiB pages.
    mov $PT, %di
    xor %eax, %eax
    mov $0x1000, %cx
    rep stosl
    movl $PT+0x1003, PT
    movl $PT+0x1003, PT+256*8
    movl $PT+0x2003, PT+511*8
    movl $PT+0x3003, PT+0x1000
    movl $PT+0x3003, PT+0x2000+510*8
    mov $PT+0x3000, %di
    mov $0x83, %eax
    mov $512, %cx
5:  mov %eax, (%di)
    add $0x200000, %eax
    add $8, %di
    loop 5b

    lgdt gdtr
    mov %cr4, %eax
    or $0x20, %eax              # PAE
    mov %eax, %cr4
    mov $PT, %eax
    mov %eax, %cr3
    mov $0xc0000080, %ecx       # EFER.LME | NXE
    rdmsr
    or $0x900, %eax
    wrmsr
    mov %cr0, %eax
    or $0x80000001, %eax
    mov %eax, %cr0
    ljmp $8, $long_mode

no_lm:
    mov $msg_lm, %si
    jmp die
no_mem:
    mov $msg_mem, %si
    jmp die
io_err:
    mov $msg_io, %si
die:
    call puts16
6:  hlt
    jmp 6b

puts16:                                 # screen and, for headless machines,
    mov $0x3fd, %dx                     # the first serial port
    xor %cx, %cx
1:  in %dx, %al                         # room in the transmitter?
    test $0x20, %al
    loopz 1b
    lodsb
    test %al, %al
    jz 7f
    mov $0x3f8, %dx
    out %al, %dx
    mov $0x0e, %ah
    mov $7, %bx
    int $0x10
    jmp puts16
7:  ret

.code64
long_mode:
    mov $0x10, %eax
    mov %eax, %ds
    mov %eax, %es
    mov %eax, %ss
    mov $0x7b00, %esp
    mov $LOADSEG*16, %esi
    mov $KPHYS, %edi
    mov $KSECTORS*512/8, %ecx
    rep movsq

    sub $112+32, %rsp
    mov %rsp, %rdi
    call sha256_init
    mov %rsp, %rdi
    mov $KPHYS, %esi
    mov $KSECTORS*512, %edx
    call sha256_update
    mov %rsp, %rdi
    lea 112(%rsp), %rsi
    call sha256_final
    lea 112(%rsp), %rdi
    lea kernel_hash(%rip), %rsi
    mov $32, %edx
    call memcmp_ct
    test %eax, %eax
    jnz bad_hash
    mov $BOOTINFO, %edi
    movabs $KVIRT, %rax
    jmp *%rax

bad_hash:
    lea msg_hash(%rip), %rsi
    mov $0xb8000+160*3, %edi
1:  mov $0x3fd, %edx
    mov $0x10000, %ecx
11: in %dx, %al
    test $0x20, %al
    loopz 11b
    movzbl (%rsi), %eax
    test %al, %al
    jz 2f
    mov $0x3f8, %edx
    out %al, %dx
    mov $0x4f, %ah
    mov %ax, (%rdi)
    inc %rsi
    add $2, %rdi
    jmp 1b
2:  hlt
    jmp 2b

.section .data
msg_load: .asciz "Monolith loader\r\n"
msg_lm:   .asciz "Monolith needs a 64-bit CPU with NX support\r\n"
msg_mem:  .asciz "No BIOS memory map\r\n"
msg_io:   .asciz "Disk read error while loading the kernel\r\n"
msg_hash: .asciz "KERNEL INTEGRITY FAILURE: SHA-256 mismatch. System halted.\n"
.balign 4
dap:     .byte 16, 0
dap_n:   .word 0
         .word 0
dap_seg: .word LOADSEG
dap_lba: .quad 32
.balign 8
gdt:
    .quad 0
    .quad 0x00af9a000000ffff
    .quad 0x00cf92000000ffff
gdtr:
    .word . - gdt - 1
    .quad gdt
.globl kernel_hash
kernel_hash:
    .include "kernel_hash.inc"
