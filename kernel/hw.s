# Interrupt controller, timer, wall clock, random numbers, PCI, power.
.include "defs.inc"

ZERO ticks, 8                           # 10 ms units since boot
ZERO idle_ticks, 8
ZERO tsc_base, 8
ZERO tsc_tick, 8                        # processor cycles per tick
ZERO next_net, 8                        # when periodic work is due, in ticks
ZERO next_status, 8
ZERO boot_epoch, 8
ZERO rng_key, 32
ZERO rng_pool, 32
ZERO rng_idx, 8
ZERO rng_state, 64
ZERO rng_block, 64
ZERO pci_table, 64*16                   # {bdf u32, id u32, class u32, irq u32}
ZERO pci_count, 8

# Remap the PICs to vectors 32..47 and start the 100 Hz tick.
FN irq_init
    mov $0x11, %al
    out %al, $0x20
    out %al, $0xa0
    mov $32, %al
    out %al, $0x21
    mov $40, %al
    out %al, $0xa1
    mov $4, %al
    out %al, $0x21
    mov $2, %al
    out %al, $0xa1
    mov $1, %al
    out %al, $0x21
    out %al, $0xa1
    mov $0x34, %al                      # channel 0, rate generator
    out %al, $0x43
    mov $1193182/HZ, %eax
    out %al, $0x40
    mov %ah, %al
    out %al, $0x40
    mov $0xffe8, %eax                   # timer, keyboard, cascade, COM1
    mov nic_irq(%rip), %ecx
    test %ecx, %ecx
    jz 1f
    btr %ecx, %eax
1:  out %al, $0x21
    mov %ah, %al
    out %al, $0xa1
2:  in $0x64, %al                       # drain stale keyboard bytes
    test $1, %al
    jz 3f
    in $0x60, %al
    jmp 2b
3:  ret

# clock_init(): how many cycles make one tick?  Measured against channel 2 of
# the interval timer.  The shortest of four runs was disturbed least.
FN clock_init
    push %rbx
    mov $-1, %r9
    mov $4, %r8d
    in $0x61, %al
    mov %al, %bl
    and $0xfc, %al                      # speaker off, counter gate on
    or $1, %al
    out %al, $0x61
1:  mov $0xb0, %al                      # channel 2, one shot
    out %al, $0x43
    mov $(1193182/HZ) & 0xff, %al
    out %al, $0x42
    mov $(1193182/HZ) >> 8, %al
    out %al, $0x42
    call cycles
    mov %rax, %r10
    mov $10000000, %ecx
2:  in $0x61, %al
    test $0x20, %al
    jnz 3f
    dec %ecx
    jnz 2b
    jmp 4f                              # no such timer: count interrupts
3:  call cycles
    sub %r10, %rax
    cmp %r9, %rax
    cmovb %rax, %r9
    dec %r8d
    jnz 1b
    mov %r9, tsc_tick(%rip)
4:  mov %bl, %al
    out %al, $0x61
    call cycles
    mov %rax, tsc_base(%rip)
    pop %rbx
    ret
cycles:
    rdtsc
    shl $32, %rdx
    or %rdx, %rax
    ret

# clock_us() -> rax microseconds since boot
FN clock_us
    mov tsc_tick(%rip), %rcx
    test %rcx, %rcx
    jz 1f
    call cycles
    sub tsc_base(%rip), %rax
    mov $1000000/HZ, %edx
    mul %rdx
    div %rcx
    ret
1:  imul $1000000/HZ, ticks(%rip), %rax
    ret

# timer_tick(rdi trap frame).  The interrupt says "look at the clock", it does
# not advance it: interrupts are lost while a long system call runs.
FN timer_tick
    push %rbx
    push %r12
    mov %rdi, %rbx
    mov ticks(%rip), %r12
    lea 1(%r12), %rax
    mov tsc_tick(%rip), %rcx
    test %rcx, %rcx
    jz 1f
    call cycles
    sub tsc_base(%rip), %rax
    xor %edx, %edx
    div %rcx
1:  cmp %r12, %rax
    jbe 3f
    mov %rax, ticks(%rip)
    sub %r12, %rax
    testb $3, TF_CS(%rbx)
    jz 2f
    CUR %rcx
    add %rax, T_TICKS(%rcx)
    movb $1, need_resched(%rip)
    jmp 3f
2:  add %rax, idle_ticks(%rip)
3:  call wake_sleepers
    cmpb $0, tty_held(%rip)
    je 31f
    call serial_irq
31: mov ticks(%rip), %rax
    cmp next_net(%rip), %rax
    jb 4f
    add $HZ/10, %rax
    mov %rax, next_net(%rip)
    call net_tick                       # every 100 ms
    mov ticks(%rip), %rax
    cmp next_status(%rip), %rax
    jb 4f
    add $HZ, %rax
    mov %rax, next_status(%rip)
    call status_bar                     # every second
    xor %edi, %edi
    call blk_sync
4:  pop %r12
    pop %rbx
    ret

# --- wall clock --------------------------------------------------------------

cmos:                                   # edi register -> eax
    mov %edi, %eax
    out %al, $0x70
    in $0x71, %al
    movzbl %al, %eax
    ret
cmos_num:                               # honours BCD mode (r15b = status B)
    call cmos
    test $4, %r15b
    jnz 1f
    mov %eax, %ecx
    shr $4, %ecx
    and $15, %eax
    imul $10, %ecx, %ecx
    add %ecx, %eax
1:  ret

FN time_init
    ENTER
1:  mov $10, %edi                       # wait out an update in progress
    call cmos
    test $0x80, %al
    jnz 1b
    mov $11, %edi
    call cmos
    mov %eax, %r15d
    xor %edi, %edi
    call cmos_num
    mov %eax, %ebx                      # seconds
    mov $2, %edi
    call cmos_num
    mov %eax, %ebp                      # minutes
    mov $4, %edi
    call cmos_num
    mov %eax, %r12d                     # hours, firmware uses 24h mode
    mov $7, %edi
    call cmos_num
    mov %eax, %r13d                     # day
    mov $8, %edi
    call cmos_num
    mov %eax, %r14d                     # month
    mov $9, %edi
    call cmos_num
    lea 2000(%rax), %ecx                # year
    # days from civil, March-based year
    cmp $2, %r14d
    ja 2f
    dec %ecx
    add $12, %r14d
2:  mov %ecx, %eax                      # 365y + y/4 - y/100 + y/400
    imul $365, %ecx, %esi
    shr $2, %eax
    add %eax, %esi
    mov %ecx, %eax
    xor %edx, %edx
    mov $100, %edi
    div %edi
    sub %eax, %esi
    shr $2, %eax
    add %eax, %esi
    lea -3(%r14), %eax                  # (153*(m-3)+2)/5
    imul $153, %eax, %eax
    add $2, %eax
    xor %edx, %edx
    mov $5, %edi
    div %edi
    add %eax, %esi
    lea -1(%rsi,%r13), %eax
    sub $719468, %eax                   # days since 1970-01-01
    imul $24, %rax, %rax
    add %r12, %rax
    imul $60, %rax, %rax
    add %rbp, %rax
    imul $60, %rax, %rax
    add %rbx, %rax
    mov %rax, boot_epoch(%rip)
    LEAVE
    ret

# time_now() -> rax seconds since 1970
FN time_now
    mov ticks(%rip), %rax
    xor %edx, %edx
    mov $HZ, %ecx
    div %rcx
    add boot_epoch(%rip), %rax
    ret
FN sys_time
    jmp time_now
FN sys_uptime
    call clock_us
    xor %edx, %edx
    mov $1000, %ecx
    div %rcx
    ret

# --- CSPRNG: ChaCha20 with fast key erasure ----------------------------------

# rng_stir(rdi sample): cheap, called from every interrupt
FN rng_stir
    mov rng_idx(%rip), %rax
    inc %rax
    mov %rax, rng_idx(%rip)
    and $3, %eax
    lea rng_pool(%rip), %rcx
    mov (%rcx,%rax,8), %rdx
    rol $13, %rdx
    xor %rdi, %rdx
    mov %rdx, (%rcx,%rax,8)
    ret

FN rng_init
    push %rbx
    push %r12
    testl $SF_RDRAND, cpu_flags(%rip)
    jz 2f
    mov $8, %ebx
1:  mov $10, %ecx
11: rdrand %rdi
    jc 12f
    dec %ecx
    jnz 11b
12: call rng_stir
    dec %ebx
    jnz 1b
2:  mov $4096, %r12d                    # timing jitter of port I/O
3:  in $0x40, %al
    movzbl %al, %ebx
    rdtsc
    shl $32, %rdx
    or %rdx, %rax
    lea (%rax,%rbx), %rdi
    call rng_stir
    test $255, %r12d
    jnz 4f
    call rng_mix
4:  dec %r12d
    jnz 3b
    pop %r12
    pop %rbx
    ret

# Fold the entropy pool into the key and replace the key.
rng_mix:
    lea rng_key(%rip), %rdi
    lea rng_pool(%rip), %rsi
    mov $4, %ecx
1:  mov -8(%rsi,%rcx,8), %rax
    xor %rax, -8(%rdi,%rcx,8)
    dec %ecx
    jnz 1b
    push $0
    push $0
    lea rng_state(%rip), %rdi
    lea rng_key(%rip), %rsi
    mov %rsp, %rdx
    call chacha20_init
    add $16, %rsp
    lea rng_state(%rip), %rdi
    lea rng_block(%rip), %rsi
    call chacha20_block
    lea rng_block(%rip), %rsi
    lea rng_key(%rip), %rdi
    mov $4, %ecx
    rep movsq
    ret

# rng_bytes(rdi kernel buf, rsi len)
FN rng_bytes
    push %rbx
    push %r12
    push %r13
    mov %rdi, %rbx
    mov %rsi, %r12
    call rng_mix
1:  test %r12, %r12
    jz 2f
    incl rng_state+48(%rip)
    lea rng_state(%rip), %rdi
    lea rng_block(%rip), %rsi
    call chacha20_block
    mov $64, %ecx
    cmp %r12, %rcx
    cmova %r12, %rcx
    sub %rcx, %r12
    lea rng_block(%rip), %rsi
    mov %rbx, %rdi
    rep movsb
    mov %rdi, %rbx
    jmp 1b
2:  lea rng_state(%rip), %rdi           # erase the key that produced this
    xor %eax, %eax
    mov $16, %ecx
    rep stosq
    pop %r13
    pop %r12
    pop %rbx
    ret

# rng_u64() -> rax
FN rng_u64
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    push %r8
    push $0
    mov %rsp, %rdi
    mov $8, %esi
    call rng_bytes
    pop %rax
    pop %r8
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    ret

# sys_random(rdi user buf, rsi len <= 64 KiB)
FN sys_random
    push %rbx
    push %r12
    push %r13
    sub $256, %rsp
    mov %rdi, %rbx
    mov %rsi, %r12
    mov %rsi, %r13
    mov $-EINVAL, %rax
    cmp $65536, %rsi
    ja 9f
1:  test %r12, %r12
    jz 8f
    mov $256, %esi
    cmp %r12, %rsi
    cmova %r12, %rsi
    push %rsi
    lea 8(%rsp), %rdi
    call rng_bytes
    pop %rdx
    mov %rsp, %rsi
    mov %rbx, %rdi
    add %rdx, %rbx
    sub %rdx, %r12
    call copy_to_user
    test %rax, %rax
    jnz 9f
    jmp 1b
8:  mov %r13, %rax
9:  add $256, %rsp
    pop %r13
    pop %r12
    pop %rbx
    ret

# --- PCI ---------------------------------------------------------------------

# pci_read(edi bdf<<8 | reg) -> eax
FN pci_read
    lea 0x80000000(%rdi), %eax
    mov $0xcf8, %edx
    out %eax, %dx
    mov $0xcfc, %edx
    in %dx, %eax
    ret
# pci_write(edi address, esi value)
FN pci_write
    lea 0x80000000(%rdi), %eax
    mov $0xcf8, %edx
    out %eax, %dx
    mov $0xcfc, %edx
    mov %esi, %eax
    out %eax, %dx
    ret

FN pci_init
    push %rbx
    push %r12
    push %r13
    xor %ebx, %ebx                      # bdf << 8
    lea pci_table(%rip), %r12
1:  mov %ebx, %edi
    call pci_read
    cmp $0xffff, %ax
    je 4f
    mov %ebx, (%r12)
    mov %eax, 4(%r12)
    lea 8(%rbx), %edi
    call pci_read
    mov %eax, 8(%r12)
    lea 0x3c(%rbx), %edi
    call pci_read
    movzbl %al, %eax
    mov %eax, 12(%r12)
    add $16, %r12
    incq pci_count(%rip)
    cmpq $64, pci_count(%rip)
    jae 5f
    test $0x700, %ebx                   # function 0: multifunction?
    jnz 3f
    lea 12(%rbx), %edi
    call pci_read
    test $0x800000, %eax
    jnz 3f
2:  add $0x700, %ebx
3:  add $0x100, %ebx
    cmp $0x1000000, %ebx
    jb 1b
    jmp 5f
4:  test $0x700, %ebx
    jz 2b
    jmp 3b
5:  mov pci_count(%rip), %rsi
    KLOG "pci: %u devices\n"
    pop %r13
    pop %r12
    pop %rbx
    ret

# sys_pciinfo(rdi index, rsi user buf16) -> 1 / 0 at end
FN sys_pciinfo
    xor %eax, %eax
    cmp pci_count(%rip), %rdi
    jae 1f
    shl $4, %rdi
    lea pci_table(%rip), %rax
    add %rax, %rdi
    xchg %rdi, %rsi
    mov $16, %edx
    call copy_to_user
    test %rax, %rax
    jnz 1f
    inc %eax
1:  ret

# sys_power(edi: 0 off, 1 reboot)
FN sys_power
    push %rdi
    mov $1, %edi
    call blk_sync
    pop %rdi
    cmp $1, %edi
    je 1f
    AUDIT "power: shutdown requested\n"
    mov $0x604, %edx                    # QEMU PIIX4/Q35 ACPI
    mov $0x2000, %eax
    out %ax, %dx
    mov $0xb004, %edx                   # Bochs, old QEMU
    out %ax, %dx
    mov $0x4004, %edx                   # VirtualBox
    mov $0x3400, %eax
    out %ax, %dx
    STR %rdi, "\nIt is now safe to turn off your computer.\n"
    call cprintf
    jmp halt_forever
1:  mov $0xfe, %al                      # pulse CPU reset
    out %al, $0x64
    mov $100000, %ecx
2:  in $0x80, %al
    dec %ecx
    jnz 2b
    pushq $0                            # fall back to a triple fault
    pushq $0
    lidt (%rsp)
    int3
