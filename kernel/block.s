# Block layer: an ATA disk or a RAM disk behind a write-through LRU cache of
# 4 KiB blocks.  The disk uses bus-master DMA, or programmed I/O when the
# controller has none.
.include "defs.inc"

.set NCACHE, 256
.set RAM_BLOCKS, 4096
.set RUN_MAX, 32                        # blocks in one disk command

ZERO disk_present, 8
ZERO ata_base, 8
ZERO ata_drive, 8
ZERO part_lba, 8
ZERO blk_count, 8                       # 4 KiB blocks in the volume
ZERO ram_pages, RAM_BLOCKS*8
ZERO c_tag, NCACHE*4                    # block + 1, 0 = empty
ZERO c_stamp, NCACHE*8
ZERO c_clock, 8
ZERO sector0, 512
ZERO bm_base, 8                         # bus master registers, 0 = none
ZERO run_first, 8                       # writes waiting to leave together
ZERO run_count, 8
ZERO run_data, RUN_MAX*8
ZERO blk_dirty, 8                       # drive has data in its write cache
.pushsection .bss
.balign 4096                            # DMA buffers may not cross 64 KiB
c_data: .skip NCACHE*4096
prd:    .skip RUN_MAX*8
.popsection

# ata_wait(): CF on error or timeout, otherwise ready for data
ata_wait:
    mov ata_base(%rip), %edx
    add $7, %edx
    mov $10000000, %ecx
1:  in %dx, %al
    test $0x80, %al
    jnz 2f
    test $0x21, %al                     # ERR or DF
    jnz 3f
    test $0x08, %al
    jnz 4f
2:  dec %ecx
    jnz 1b
3:  stc
    ret
4:  clc
    ret
ata_idle:                               # wait for BSY clear; CF on error
    mov ata_base(%rip), %edx
    add $7, %edx
    mov $10000000, %ecx
1:  in %dx, %al
    test $0x80, %al
    jz 2f
    dec %ecx
    jnz 1b
    stc
    ret
2:  test $0x21, %al
    jnz 3f
    clc
    ret
3:  stc
    ret

# ata_cmd(edi lba, esi count, r8b command)
ata_cmd:
    mov ata_base(%rip), %edx
    add $6, %edx
    mov %edi, %eax
    shr $24, %eax
    and $15, %eax
    or ata_drive(%rip), %eax
    out %al, %dx
    mov ata_base(%rip), %edx
    lea 0x206(%rdx), %edx
    mov $2, %al                         # polled: no drive interrupts
    out %al, %dx
    in %dx, %al
    in %dx, %al
    in %dx, %al
    in %dx, %al
    mov ata_base(%rip), %edx
    add $2, %edx
    mov %esi, %eax
    out %al, %dx
    inc %edx
    mov %edi, %eax
    out %al, %dx
    inc %edx
    shr $8, %eax
    out %al, %dx
    inc %edx
    shr $8, %eax
    out %al, %dx
    add $2, %edx
    mov %r8b, %al
    out %al, %dx
    ret

# ata_read(edi lba, esi sectors, rdx buffer) -> CF on error
ata_read:
    push %rbx
    push %r12
    mov %rdx, %r12
    mov %esi, %ebx
    call ata_ready
    mov $0x20, %r8b
    call ata_cmd
1:  call ata_wait
    jc 2f
    mov ata_base(%rip), %edx
    mov %r12, %rdi
    mov $256, %ecx
    rep insw
    mov %rdi, %r12
    dec %ebx
    jnz 1b
    clc
2:  pop %r12
    pop %rbx
    ret

# ata_write(edi lba, esi sectors, rdx buffer) -> CF on error
ata_write:
    push %rbx
    push %r12
    mov %rdx, %r12
    mov %esi, %ebx
    call ata_ready
    mov $0x30, %r8b
    call ata_cmd
1:  call ata_wait
    jc 2f
    mov ata_base(%rip), %edx
    mov %r12, %rsi
    mov $256, %ecx
    rep outsw
    mov %rsi, %r12
    dec %ebx
    jnz 1b
    call ata_idle
2:  pop %r12
    pop %rbx
    ret

ata_ready:                              # let a cache flush finish; keeps rdi, rsi
    push %rdi
    push %rsi
    call ata_idle
    pop %rsi
    pop %rdi
    ret

# ata_dma(edi lba, esi blocks, rdx -> their buffers, ecx write?) -> CF on error
ata_dma:
    push %rbx
    push %rbp
    push %r12
    mov %edi, %ebp
    mov %esi, %r12d
    mov %ecx, %ebx
    lea prd(%rip), %rdi                 # one descriptor per block
1:  mov (%rdx), %rax
    sub $KBASE, %rax
    mov %eax, (%rdi)
    movl $4096, 4(%rdi)
    add $8, %rdx
    add $8, %rdi
    dec %esi
    jnz 1b
    movb $0x80, -1(%rdi)                # end of the table
    call ata_ready
    mov bm_base(%rip), %edx
    add $4, %edx
    lea prd(%rip), %rax
    sub $KBASE, %rax
    out %eax, %dx
    sub $2, %edx                        # clear old error and interrupt bits
    in %dx, %al
    or $6, %al
    out %al, %dx
    sub $2, %edx
    xor %eax, %eax
    mov $0xca, %r8d                     # WRITE DMA
    test %ebx, %ebx
    jnz 2f
    mov $8, %eax                        # towards memory
    mov $0xc8, %r8d                     # READ DMA
2:  mov %eax, %ebx
    out %al, %dx
    mov %ebp, %edi
    lea (,%r12,8), %esi
    call ata_cmd
    mov bm_base(%rip), %edx
    lea 1(%rbx), %eax                   # go
    out %al, %dx
    add $2, %edx
    mov $10000000, %ecx
3:  in %dx, %al
    test $2, %al
    jnz 5f
    test $1, %al
    jz 4f
    dec %ecx
    jnz 3b
    jmp 5f
4:  sub $2, %edx                        # stop, then ask the drive
    mov %ebx, %eax
    out %al, %dx
    call ata_idle
    jmp 6f
5:  sub $2, %edx
    mov %ebx, %eax
    out %al, %dx
    stc
6:  pop %r12
    pop %rbp
    pop %rbx
    ret

# bm_find(): bus master registers of the IDE controller, if it has them
bm_find:
    push %rbx
    push %r12
    lea pci_table(%rip), %rbx
    mov pci_count(%rip), %r12d
1:  test %r12d, %r12d
    jz 9f
    mov 8(%rbx), %eax
    test $0x8000, %eax                  # can it do DMA?
    jz 2f
    shr $16, %eax
    cmp $0x0101, %eax                   # storage, IDE
    je 3f
2:  add $16, %rbx
    dec %r12d
    jmp 1b
3:  mov (%rbx), %ebx
    lea 0x20(%rbx), %edi
    call pci_read
    test $1, %al                        # must be an I/O range
    jz 9f
    and $0xfff0, %eax
    jz 9f
    cmpl $0x170, ata_base(%rip)
    jne 4f
    add $8, %eax                        # second channel
4:  mov %eax, bm_base(%rip)
    lea 4(%rbx), %edi                   # I/O space + bus master
    call pci_read
    and $0xffff, %eax                   # status bits are write-one-to-clear
    or $5, %eax
    mov %eax, %esi
    lea 4(%rbx), %edi
    call pci_write
9:  pop %r12
    pop %rbx
    ret

# blk_sync(edi wait?): ask the drive to put its write cache on the medium
FN blk_sync
    cmpb $0, blk_dirty(%rip)
    je 1f
    movb $0, blk_dirty(%rip)
    push %rdi
    call ata_ready
    xor %edi, %edi
    xor %esi, %esi
    mov $0xe7, %r8b
    call ata_cmd
    pop %rdi
    test %edi, %edi
    jnz ata_idle
1:  ret

# Look for a disk that carries the Monolith signature.  Any other disk is
# left alone and the system runs from RAM.
FN blk_init
    push %rbx
    push %r12
    xor %ebx, %ebx
1:  mov $0x1f0, %eax
    test $2, %bl
    jz 2f
    mov $0x170, %eax
2:  mov %eax, ata_base(%rip)
    mov %ebx, %eax
    and $1, %eax
    shl $4, %eax
    or $0xe0, %eax
    mov %eax, ata_drive(%rip)
    mov ata_base(%rip), %edx
    add $7, %edx
    in %dx, %al
    cmp $0xff, %al                      # floating bus: no controller
    je 3f
    xor %edi, %edi
    xor %esi, %esi
    mov $0xec, %r8b                     # IDENTIFY
    call ata_cmd
    mov ata_base(%rip), %edx
    add $7, %edx
    in %dx, %al
    test %al, %al
    jz 3f
    call ata_wait
    jc 3f
    mov ata_base(%rip), %edx
    lea sector0(%rip), %rdi
    mov $256, %ecx
    rep insw
    mov sector0+120(%rip), %eax         # LBA28 capacity
    mov sector0+98(%rip), %r12d         # capabilities
    push %rax
    xor %edi, %edi
    mov $1, %esi
    lea sector0(%rip), %rdx
    call ata_read
    pop %rcx
    jc 3f
    cmpl $0x4f4e4f4d, sector0+440(%rip) # "MONO"
    jne 3f
    cmpb $0x7f, sector0+450(%rip)
    jne 3f
    mov sector0+454(%rip), %eax
    mov sector0+458(%rip), %edx
    lea (%rax,%rdx), %rsi
    cmp %rcx, %rsi
    ja 3f
    mov %rax, part_lba(%rip)
    shr $3, %edx
    mov $65536, %ecx
    cmp %ecx, %edx
    cmova %ecx, %edx
    mov %rdx, blk_count(%rip)
    movb $1, disk_present(%rip)
    orl $SF_DISK, cpu_flags(%rip)
    test $0x100, %r12d
    jz 21f
    call bm_find
21: mov blk_count(%rip), %rsi
    STR %rdx, "DMA"
    cmpl $0, bm_base(%rip)
    jne 22f
    STR %rdx, "programmed I/O"
22: KLOG "disk: ata volume, %u blocks, %s\n"
    pop %r12
    pop %rbx
    ret
3:  inc %ebx
    cmp $4, %ebx
    jb 1b
    pop %r12
    pop %rbx
    jmp blk_use_ram

# blk_use_ram(): work in memory, without a disk or in place of a bad one
FN blk_use_ram
    movb $0, disk_present(%rip)
    andl $~SF_DISK, cpu_flags(%rip)
    movl $0, bm_base(%rip)
    movq $RAM_BLOCKS, blk_count(%rip)
    lea c_tag(%rip), %rdi               # nothing cached is valid any more
    xor %eax, %eax
    mov $NCACHE, %ecx
    rep stosl
    KLOG "disk: using a RAM disk, files are not kept\n"
    ret

# bget(edi block) -> rax cached data, 0 on I/O error
FN bget
    mov $1, %esi
    jmp bget_common
# bnew(edi block) -> rax zeroed cache slot, nothing read from disk
FN bnew
    xor %esi, %esi
    jmp bget_common

FN bget_common
    push %rbx
    push %r12
    push %r13
    mov %edi, %r12d
    mov %esi, %r13d
    lea 1(%rdi), %eax
    lea c_tag(%rip), %rdi
    mov $NCACHE, %ecx
    repne scasl
    jne 1f
    mov $NCACHE-1, %ebx
    sub %ecx, %ebx
    jmp 4f
1:  lea c_stamp(%rip), %rdx             # evict the least recently used
    xor %ebx, %ebx
    mov (%rdx), %rax
    mov $1, %ecx
2:  cmp %rax, (%rdx,%rcx,8)
    jae 3f
    mov (%rdx,%rcx,8), %rax
    mov %ecx, %ebx
3:  inc %ecx
    cmp $NCACHE, %ecx
    jb 2b
    lea c_tag(%rip), %rdx
    movl $0, (%rdx,%rbx,4)
    test %r13d, %r13d
    jz 4f
    mov %r12d, %edi
    call slot_data
    mov %rax, %rsi
    call dev_read
    jc 6f
4:  incq c_clock(%rip)
    mov c_clock(%rip), %rax
    lea c_stamp(%rip), %rdx
    mov %rax, (%rdx,%rbx,8)
    lea 1(%r12), %eax
    lea c_tag(%rip), %rdx
    mov %eax, (%rdx,%rbx,4)
    call slot_data
    test %r13d, %r13d
    jnz 7f
    mov %rax, %rdi
    mov %rax, %rdx
    xor %eax, %eax
    mov $512, %ecx
    rep stosq
    mov %rdx, %rax
    jmp 7f
6:  xor %eax, %eax
7:  pop %r13
    pop %r12
    pop %rbx
    ret
slot_data:                              # ebx slot -> rax
    mov %rbx, %rax
    shl $12, %rax
    lea c_data(%rip), %rcx
    add %rcx, %rax
    ret

cached:                                 # edi block -> rsi data; CF when absent
    lea 1(%rdi), %eax
    mov %edi, %edx
    lea c_tag(%rip), %rdi
    mov $NCACHE, %ecx
    repne scasl
    mov %edx, %edi
    jne 1f
    mov $NCACHE-1, %esi
    sub %ecx, %esi
    shl $12, %rsi
    lea c_data(%rip), %rax
    add %rax, %rsi
    clc
    ret
1:  stc
    ret

# bwrite(edi block): push a cached block to the device; CF on error
FN bwrite
    call cached
    jnc dev_write
    ret

# bwrite_later(edi block): the same, but neighbouring blocks share one disk
# command.  bflush sends them and must run before anything that refers to
# them is written.  CF on error.
FN bwrite_later
    call cached
    jc 9f
    cmpb $0, disk_present(%rip)
    je dev_write
    mov run_count(%rip), %rcx
    test %rcx, %rcx
    jz 1f
    mov run_first(%rip), %eax
    add %ecx, %eax
    cmp %eax, %edi
    jne 2f
    cmp $RUN_MAX, %ecx
    jae 2f
    lea run_data(%rip), %rax
    mov %rsi, (%rax,%rcx,8)
    incq run_count(%rip)
    clc
    ret
1:  mov %rdi, run_first(%rip)
    mov %rsi, run_data(%rip)
    movq $1, run_count(%rip)
    clc
    ret
2:  push %rdi
    push %rsi
    call bflush
    pop %rsi
    pop %rdi
    jnc 1b
9:  ret

# bflush(): send the waiting blocks; CF on error
FN bflush
    mov run_count(%rip), %rsi
    test %rsi, %rsi                     # clears CF
    jz 1f
    movq $0, run_count(%rip)
    mov run_first(%rip), %rdi
    lea run_data(%rip), %rdx
    mov $1, %ecx
    jmp disk_io
1:  ret

# disk_io(edi block, esi count, rdx -> buffers, ecx write?) -> CF on error
disk_io:
    push %rbx
    push %rbp
    push %r12
    push %r13
    mov %edi, %ebx
    mov %esi, %ebp
    mov %rdx, %r12
    mov %ecx, %r13d
    or %cl, blk_dirty(%rip)
    lea (%rbx,%rbp), %rax
    cmp blk_count(%rip), %rax
    ja 8f
    shl $3, %ebx
    add part_lba(%rip), %ebx
    cmpl $0, bm_base(%rip)
    je 1f
    mov %ebx, %edi
    mov %ebp, %esi
    call ata_dma
    jnc 9f
    movl $0, bm_base(%rip)              # do not trust it again
    KLOG "disk: DMA failed, falling back to programmed I/O\n"
1:  mov %ebx, %edi
    mov $8, %esi
    mov (%r12), %rdx
    lea ata_read(%rip), %rax
    test %r13d, %r13d
    jz 2f
    lea ata_write(%rip), %rax
2:  call *%rax
    jc 9f
    add $8, %ebx
    add $8, %r12
    dec %ebp
    jnz 1b
    clc
    jmp 9f
8:  stc
9:  pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# dev_read / dev_write(edi block, rsi buffer) -> CF on error
dev_read:
    mov %edi, %eax
    cmp blk_count(%rip), %rax
    jae 3f
    cmpb $0, disk_present(%rip)
    je 1f
    xor %ecx, %ecx
    jmp 4f
1:  lea ram_pages(%rip), %rdx
    mov (%rdx,%rax,8), %rax
    mov %rsi, %rdi
    mov $512, %ecx
    test %rax, %rax
    jz 2f
    movabs $PHYSMAP, %rsi
    add %rax, %rsi
    rep movsq
    clc
    ret
2:  rep stosq
    clc
    ret
3:  stc
    ret
4:  push %rsi                           # a transfer of one block
    mov $1, %esi
    mov %rsp, %rdx
    call disk_io
    pop %rsi
    ret
dev_write:
    mov %edi, %eax
    cmp blk_count(%rip), %rax
    jae 3b
    cmpb $0, disk_present(%rip)
    mov $1, %ecx
    jne 4b
    lea ram_pages(%rip), %rdx
    lea (%rdx,%rax,8), %rdx
    mov (%rdx), %rax
    test %rax, %rax
    jnz 2f
    push %rdx
    push %rsi
    call palloc
    pop %rsi
    pop %rdx
    test %rax, %rax
    jz 3b
    mov %rax, (%rdx)
2:  movabs $PHYSMAP, %rdi
    add %rax, %rdi
    mov $512, %ecx
    rep movsq
    clc
    ret
