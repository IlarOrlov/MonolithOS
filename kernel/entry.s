# Kernel entry point and CPU setup.
.include "defs.inc"

ZERO boot_stack, 16384
ZERO boot_stack_top, 16
ZERO ist_df, 8192
ZERO ist_df_top, 16
ZERO ist_nmi, 8192
ZERO ist_nmi_top, 16
ZERO idt, 4096
ZERO tss, 112
ZERO cpu_flags, 8                       # SF_* bits for sysinfo
ZERO cpu_brand, 64

.section .data
.balign 16
gdt:
    .quad 0
    .quad 0x00af9a000000ffff            # 08 kernel code
    .quad 0x00cf92000000ffff            # 10 kernel data
    .quad 0                             # 18 (sysret base)
    .quad 0x00cff2000000ffff            # 20 user data
    .quad 0x00affa000000ffff            # 28 user code
gdt_tss: .quad 0, 0                     # 30 TSS
gdtr: .word . - gdt - 1
      .quad gdt
idtr: .word 4095
      .quad idt

# kstart(rdi = physical boot info).  Interrupts are off.
FN kstart
    mov %rdi, %r12
    lea __bss(%rip), %rdi
    lea __end(%rip), %rcx
    sub %rdi, %rcx
    xor %eax, %eax
    cld
    rep stosb
    lea boot_stack_top(%rip), %rsp
    xor %ebp, %ebp

    call cpu_tables
    call cons_init
    KLOG "Monolith 1.0  x86_64  pure assembly kernel\n"
    call cpu_features
    mov %r12, %rdi
    call mm_init
    call cpu_protect
    call rng_init
    call clock_init
    call time_init
    call task_init
    call pci_init
    call blk_init
    call fs_init
    call net_init
    call irq_init
    KLOG "boot complete, starting /bin/init\n"
    movb $0, cons_boot(%rip)
    call start_init
    jmp schedule                        # never returns to this stack

# GDT, TSS, IDT, syscall MSRs
FN cpu_tables
    lea tss(%rip), %rax
    lea ist_df_top(%rip), %rcx
    mov %rcx, 36(%rax)                  # IST1: double fault
    lea ist_nmi_top(%rip), %rcx
    mov %rcx, 44(%rax)                  # IST2: NMI, machine check
    movw $104, 102(%rax)                # no I/O bitmap: ring 3 has no ports
    mov %rax, %rcx
    mov %rax, %rdx
    and $0xffffff, %ecx
    shl $16, %rcx
    or $103, %rcx
    mov $0x89, %esi
    shl $40, %rsi
    or %rsi, %rcx
    mov %rdx, %rsi
    shr $24, %rsi
    and $0xff, %esi
    shl $56, %rsi
    or %rsi, %rcx
    mov %rcx, gdt_tss(%rip)
    shr $32, %rdx
    mov %rdx, gdt_tss+8(%rip)
    lgdt gdtr(%rip)
    pushq $SEL_KCODE
    lea 1f(%rip), %rax
    push %rax
    lretq
1:  mov $SEL_KDATA, %eax
    mov %eax, %ds
    mov %eax, %es
    mov %eax, %ss
    xor %eax, %eax
    mov %eax, %fs
    mov %eax, %gs
    mov $SEL_TSS, %eax
    ltr %ax

    lea idt(%rip), %rdi
    lea isr_stubs(%rip), %rax
    xor %ecx, %ecx
2:  mov %ax, (%rdi)
    movw $SEL_KCODE, 2(%rdi)
    movw $0x8e00, 4(%rdi)               # present, DPL0 interrupt gate
    mov %rax, %rdx
    shr $16, %rdx
    mov %dx, 6(%rdi)
    shr $16, %rdx
    mov %edx, 8(%rdi)
    add $16, %rax
    add $16, %rdi
    inc %ecx
    cmp $48, %ecx
    jb 2b
    lea idt(%rip), %rdi
    movb $2, 2*16+4(%rdi)
    movb $1, 8*16+4(%rdi)
    movb $2, 18*16+4(%rdi)
    movb $0xee, 3*16+5(%rdi)            # int3 allowed from ring 3
    lidt idtr(%rip)

    mov $0xc0000080, %ecx               # EFER.SCE
    rdmsr
    or $1, %eax
    wrmsr
    mov $0xc0000081, %ecx               # STAR
    xor %eax, %eax
    mov $0x00180008, %edx
    wrmsr
    mov $0xc0000082, %ecx               # LSTAR
    lea syscall_entry(%rip), %rax
    mov %rax, %rdx
    shr $32, %rdx
    wrmsr
    mov $0xc0000084, %ecx               # SFMASK: IF DF TF NT AC IOPL RF
    mov $0x57700, %eax
    xor %edx, %edx
    wrmsr
    ret

FN cpu_features
    push %rbx
    lea cpu_brand(%rip), %rdi
    mov $0x80000002, %esi
1:  mov %esi, %eax
    cpuid
    mov %eax, (%rdi)
    mov %ebx, 4(%rdi)
    mov %ecx, 8(%rdi)
    mov %edx, 12(%rdi)
    add $16, %rdi
    inc %esi
    cmp $0x80000005, %esi
    jb 1b
    mov $SF_NX, %r8d                    # checked by the loader
    mov $1, %eax
    cpuid
    bt $30, %ecx
    jnc 2f
    or $SF_RDRAND, %r8d
2:  xor %eax, %eax
    cpuid
    cmp $7, %eax
    jb 5f
    mov $7, %eax
    xor %ecx, %ecx
    cpuid
    bt $7, %ebx
    jnc 3f
    or $SF_SMEP, %r8d
3:  bt $20, %ebx
    jnc 4f
    or $SF_SMAP, %r8d
4:  bt $2, %ecx
    jnc 5f
    or $SF_UMIP, %r8d
5:  mov %r8d, cpu_flags(%rip)
    test $SF_SMAP, %r8d
    jnz 7f
    lea __smap_sites(%rip), %rsi        # text is still writable here
    lea __smap_sites_end(%rip), %rdi
6:  cmp %rdi, %rsi
    jae 7f
    mov (%rsi), %rax
    movw $0x1f0f, (%rax)
    movb $0x00, 2(%rax)
    add $8, %rsi
    jmp 6b
7:  lea cpu_brand(%rip), %rsi
    KLOG "cpu: %s\n"
    pop %rbx
    ret

# Turn on every supported hardening bit.
FN cpu_protect
    mov %cr0, %rax
    or $0x10024, %rax                   # WP | NE | EM (no FPU state exists)
    and $~8, %rax
    mov %rax, %cr0
    mov %cr4, %rax
    or $0x84, %rax                      # PGE | TSD (no user cycle counter)
    mov cpu_flags(%rip), %ecx
    test $SF_SMEP, %ecx
    jz 1f
    or $1<<20, %rax
1:  test $SF_SMAP, %ecx
    jz 2f
    or $1<<21, %rax
2:  test $SF_UMIP, %ecx
    jz 3f
    or $1<<11, %rax
3:  mov %rax, %cr4
    mov %ecx, %esi
    KLOG "protect: W^X NX WP TSD on, feature mask 0x%x\n"
    ret
