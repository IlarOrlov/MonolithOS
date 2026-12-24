# Physical page allocator and page tables.  There is no kernel heap: every
# kernel object lives in a fixed table or owns whole pages.
.include "defs.inc"

ZERO regions, 64*16                     # {next free phys, end phys}
ZERO nregions, 8
ZERO free_list, 8                       # singly linked through the physmap
ZERO mem_total, 8
ZERO mem_free, 8
ZERO phys_top, 8
ZERO kernel_pml4, 8

# palloc() -> rax physical address of a zeroed page, 0 when out of memory
FN palloc
    push %rdi
    push %rcx
    CUR %rcx
    xor %eax, %eax
    test %rcx, %rcx                     # still starting up
    jz 1f
    cmpl $0, T_EUID(%rcx)
    je 1f
    cmpq $ROOT_PAGES, mem_free(%rip)
    jbe 9f
1:  movabs $PHYSMAP, %rcx
    mov free_list(%rip), %rax
    test %rax, %rax
    jz 1f
    mov (%rax,%rcx), %rdi
    mov %rdi, free_list(%rip)
    jmp 4f
1:  push %rdx
    lea regions(%rip), %rdx             # untouched RAM: bump allocate
    mov nregions(%rip), %rdi
2:  test %rdi, %rdi
    jz 3f
    mov (%rdx), %rax
    cmp 8(%rdx), %rax
    jb 5f
    add $16, %rdx
    dec %rdi
    jmp 2b
3:  pop %rdx
    xor %eax, %eax
    jmp 9f
5:  addq $4096, (%rdx)
    pop %rdx
4:  decq mem_free(%rip)
    lea (%rax,%rcx), %rdi
    push %rax
    xor %eax, %eax
    mov $512, %ecx
    rep stosq
    pop %rax
9:  pop %rcx
    pop %rdi
    ret

# pfree(rdi phys)
FN pfree
    push %rax
    push %rcx
    movabs $PHYSMAP, %rcx
    mov free_list(%rip), %rax
    mov %rax, (%rdi,%rcx)
    mov %rdi, free_list(%rip)
    incq mem_free(%rip)
    pop %rcx
    pop %rax
    ret

# map_page(rdi pml4 phys, rsi va, rdx pte) -> 0 / -ENOMEM / -EEXIST
FN map_page
    push %rbx
    push %rbp
    movabs $PHYSMAP, %r9
    mov $PTE_P|PTE_W, %r10d
    test %rsi, %rsi
    js 1f
    or $PTE_U, %r10d
1:  mov $39, %ecx
    lea (%rdi,%r9), %rbx
2:  mov %rsi, %rbp
    shr %cl, %rbp
    and $511, %ebp
    mov (%rbx,%rbp,8), %rax
    test $PTE_P, %al
    jnz 3f
    call palloc
    test %rax, %rax
    jz 5f
    or %r10, %rax
    mov %rax, (%rbx,%rbp,8)
3:  movabs $0x000ffffffffff000, %rbx
    and %rax, %rbx
    add %r9, %rbx
    sub $9, %ecx
    cmp $12, %ecx
    ja 2b
    mov %rsi, %rbp
    shr $12, %rbp
    and $511, %ebp
    testb $PTE_P, (%rbx,%rbp,8)
    jnz 4f
    mov %rdx, (%rbx,%rbp,8)
    xor %eax, %eax
    jmp 6f
4:  mov $-EEXIST, %rax
    jmp 6f
5:  mov $-ENOMEM, %rax
6:  pop %rbp
    pop %rbx
    ret

# mm_init(rdi boot info phys)
FN mm_init
    ENTER
    movabs $PHYSMAP, %r15
    lea (%rdi,%r15), %rbx
    mov (%rbx), %r12d                   # entry count
    add $16, %rbx
    lea __end(%rip), %r13
    movabs $KBASE, %rax
    sub %rax, %r13                      # first byte after the kernel
    lea regions(%rip), %rbp
    xor %r14d, %r14d
1:  cmpl $1, 16(%rbx)
    jne 4f
    mov (%rbx), %rax
    mov 8(%rbx), %rcx
    add %rax, %rcx
    jc 4f
    and $~4095, %rcx
    add $4095, %rax
    and $~4095, %rax
    cmp %r13, %rax                      # keep clear of kernel and low memory
    jae 2f
    mov %r13, %rax
2:  movabs $64<<30, %rdx
    cmp %rdx, %rcx
    jbe 3f
    mov %rdx, %rcx
3:  cmp %rcx, %rax
    jae 4f
    mov %rax, (%rbp)
    mov %rcx, 8(%rbp)
    add $16, %rbp
    incq nregions(%rip)
    cmp phys_top(%rip), %rcx
    jbe 5f
    mov %rcx, phys_top(%rip)
5:  sub %rax, %rcx
    shr $12, %rcx
    add %rcx, mem_total(%rip)
    add %rcx, mem_free(%rip)
4:  add $24, %rbx
    dec %r12d
    jnz 1b
    cmpq $1024, mem_free(%rip)
    jae 6f
    STR %rdi, "not enough memory"
    call panic

6:  call palloc                         # the real PML4
    mov %rax, kernel_pml4(%rip)
    mov %rax, %r12

    # Physmap: 2 MiB no-execute pages up to max(4 GiB, top of RAM)
    call palloc
    mov %rax, %r13
    lea PTE_P|PTE_W(%rax), %rcx
    mov %rcx, 256*8(%r12,%r15)
    xor %ebx, %ebx                      # physical cursor
7:  test $0x3fffffff, %ebx
    jnz 8f
    call palloc
    lea (%rax,%r15), %r14               # page directory for this GiB
    or $PTE_P|PTE_W, %rax
    mov %rbx, %rcx
    shr $30, %rcx
    lea (%r13,%r15), %rdx
    mov %rax, (%rdx,%rcx,8)
8:  mov %rbx, %rcx
    shr $21, %rcx
    and $511, %ecx
    movabs $PTE_NX|PTE_G|PTE_PS|PTE_W|PTE_P, %rax
    or %rbx, %rax
    mov %rax, (%r14,%rcx,8)
    add $0x200000, %rbx
    mov $1, %eax
    shl $32, %rax
    cmp %rax, %rbx
    jb 7b
    cmp phys_top(%rip), %rbx
    jb 7b

    # The 2 MiB frame holding kernel code is split so that the physmap alias
    # of text and rodata is read-only as well.
    call palloc
    mov %rax, %rbp
    mov (%r13,%r15), %rcx
    and $~0xfff, %rcx
    or $PTE_P|PTE_W, %rax
    mov %rax, 8(%rcx,%r15)
    lea __data(%rip), %r14
    movabs $KBASE, %rax
    sub %rax, %r14                      # phys end of read-only image
    mov $0x200000, %ebx
    xor %ecx, %ecx
9:  movabs $PTE_NX|PTE_G|PTE_P, %rax
    or %rbx, %rax
    cmp %r14, %rbx
    jb 10f
    or $PTE_W, %rax
10: lea (%rbp,%r15), %rdx
    mov %rax, (%rdx,%rcx,8)
    add $4096, %rbx
    inc %ecx
    cmp $512, %ecx
    jb 9b

    # Kernel image, 4 KiB pages: text RX, rodata R, data+bss RW
    lea __text(%rip), %rbx
11: movabs $KBASE, %rax
    mov %rbx, %rdx
    sub %rax, %rdx
    or $PTE_G|PTE_P, %rdx
    lea __rodata(%rip), %rcx
    cmp %rcx, %rbx
    jb 12f
    bts $63, %rdx
    lea __data(%rip), %rcx
    cmp %rcx, %rbx
    jb 12f
    or $PTE_W, %rdx
12: mov %r12, %rdi
    mov %rbx, %rsi
    call map_page
    add $4096, %rbx
    lea __end(%rip), %rcx
    cmp %rcx, %rbx
    jb 11b
    mov %r12, %cr3                      # drops the identity mapping

    mov mem_total(%rip), %rsi
    shr $8, %rsi
    KLOG "mem: %u MiB usable\n"
    LEAVE
    ret

# mmio_map(rdi phys) -> rax virtual.  Marks the frame uncached (below 4 GiB).
FN mmio_map
    movabs $PHYSMAP, %r8
    mov kernel_pml4(%rip), %rax
    movabs $0x000ffffffffff000, %r9
    mov 256*8(%rax,%r8), %rax
    and %r9, %rax
    add %r8, %rax
    mov %rdi, %rcx
    shr $30, %rcx
    mov (%rax,%rcx,8), %rax
    and %r9, %rax
    add %r8, %rax
    mov %rdi, %rcx
    shr $21, %rcx
    and $511, %ecx
    orq $PTE_CD, (%rax,%rcx,8)
    lea (%rdi,%r8), %rax
    invlpg (%rax)
    ret

# vm_new() -> rax pml4 phys or 0; shares the kernel half
FN vm_new
    call palloc
    test %rax, %rax
    jz 1f
    movabs $PHYSMAP+256*8, %rcx
    mov kernel_pml4(%rip), %rsi
    lea (%rsi,%rcx), %rsi
    lea (%rax,%rcx), %rdi
    mov $256, %ecx
    rep movsq
1:  ret

# vm_free(rdi pml4 phys): frees every user page and table
FN vm_free
    push %rbx
    push %r12
    mov %rdi, %rbx
    mov $256, %r12d
    mov $3, %esi
    call free_level
    mov %rbx, %rdi
    call pfree
    pop %r12
    pop %rbx
    ret
# free_level(rdi table phys, esi levels below, r12d entries)
free_level:
    push %rbx
    push %r13
    push %r14
    push %r15
    movabs $PHYSMAP, %rax
    lea (%rdi,%rax), %rbx
    mov %esi, %r13d
    mov %r12d, %r14d
1:  mov (%rbx), %r15
    test $PTE_P, %r15b
    jz 3f
    movabs $0x000ffffffffff000, %rax
    and %rax, %r15
    test %r13d, %r13d
    jz 2f
    mov %r15, %rdi
    lea -1(%r13), %esi
    push %r12
    mov $512, %r12d
    call free_level
    pop %r12
2:  mov %r15, %rdi
    call pfree
3:  add $8, %rbx
    dec %r14d
    jnz 1b
    pop %r15
    pop %r14
    pop %r13
    pop %rbx
    ret

# user_page(rdi task, rsi va, rdx flags) -> rax phys of a fresh page / 0
# Charges the page to the task's quota.
FN user_page
    push %rbx
    push %r12
    mov %rdi, %rbx
    cmpl $MAX_USER_PAGES, T_PAGES(%rbx)
    jae 2f
    call palloc
    test %rax, %rax
    jz 3f
    mov %rax, %r12
    or %rax, %rdx
    or $PTE_P|PTE_U, %rdx
    mov T_CR3(%rbx), %rdi
    call map_page
    test %rax, %rax
    jnz 1f
    incl T_PAGES(%rbx)
    mov %r12, %rax
    jmp 3f
1:  mov %r12, %rdi
    call pfree
2:  xor %eax, %eax
3:  pop %r12
    pop %rbx
    ret

# user_frame(rdi pml4 phys, rsi va) -> rax kernel address of that byte of a
# process, 0 when it has no page there
FN user_frame
    xor %eax, %eax
    movabs $USER_TOP, %rcx
    cmp %rcx, %rsi
    jae 3f
    movabs $PHYSMAP, %r8
    movabs $0x000ffffffffff000, %r9
    mov $39, %ecx
1:  add %r8, %rdi
    mov %rsi, %rax
    shr %cl, %rax
    and $511, %eax
    mov (%rdi,%rax,8), %rdi
    mov %edi, %eax
    not %eax
    test $PTE_P|PTE_U, %al
    jnz 2f
    and %r9, %rdi
    sub $9, %ecx
    cmp $12, %ecx
    jae 1b
    mov %rsi, %rax
    and $4095, %eax
    add %rdi, %rax
    add %r8, %rax
    ret
2:  xor %eax, %eax
3:  ret
