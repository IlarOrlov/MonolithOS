# Opening the MonoFS volume.  The rest of the kernel relies on the metadata,
# so every mount checks all of it: sizes, block pointers, directory entries
# and that each file has exactly one name.  Whatever a crash or a failing disk
# has damaged is repaired, and files that lost their name go to /lost+found.
.include "defs.inc"

ZERO fs_kind, NINODE                    # 0 free, 1 file, 2 directory
ZERO fs_seen, NINODE                    # 1 has a name, 2 is named by a
                                        # directory that has none itself
ZERO fs_queue, NINODE*2
ZERO fs_qlen, 8
ZERO fs_fixed, 8                        # repairs
ZERO fs_found, 8                        # files that lost their name

FN fs_init
    ENTER
    sub $8, %rsp
.Lopen:
    mov blk_count(%rip), %rbx
    dec %rbx                            # the last block repeats the first one
    movq $0, fs_fixed(%rip)
    xor %edi, %edi
    call bget
    test %rax, %rax
    jz .Lunreadable
    call super_ok
    jnc .Lscan
    mov %ebx, %edi
    call bget
    test %rax, %rax
    jz 1f
    call super_ok
    jc 1f
    mov %rcx, fs_blocks(%rip)
    KLOG "monofs: superblock restored from its copy\n"
    xor %edi, %edi
    call write_super
    incl fs_fixed(%rip)
    mov fs_blocks(%rip), %rcx
    jmp .Lscan
1:  xor %edi, %edi                      # only a blank volume is formatted
    call bget
    test %rax, %rax
    jz .Lunreadable
    mov %rax, %rdi
    xor %eax, %eax
    mov $512, %ecx
    repe scasq
    je .Lformat
    KLOG "monofs: not a valid volume, it is left as it is\n"
.Lunreadable:
    cmpb $0, disk_present(%rip)
    je .Lfs_dead
    call blk_use_ram
    jmp .Lopen
.Lfs_dead:
    STR %rdi, "monofs: cannot read the volume"
    call panic

.Lformat:
    KLOG "monofs: formatting a new volume\n"
    mov %rbx, fs_blocks(%rip)
    mov $ITABLE, %ebp
2:  mov %ebp, %edi
    call bnew
    mov %ebp, %edi
    call bwrite
    jc .Lunreadable
    inc %ebp
    cmp $DATA0, %ebp
    jb 2b
    mov $ROOT, %edi
    call iget
    movw $T_DIR, I_TYPE(%rax)
    movw $0755, I_MODE(%rax)
    mov boot_epoch(%rip), %rcx
    mov %rcx, I_MTIME(%rax)
    mov $ROOT, %edi
    call iwrite
    mov %ebx, %edi
    call write_super
    xor %edi, %edi
    call write_super
    jc .Lunreadable
    mov %rbx, %rcx

# First pass: every inode by itself.  Builds the map of used blocks.
.Lscan:
    mov %rcx, fs_blocks(%rip)
    lea fs_map(%rip), %rdi
    xor %eax, %eax
    mov $65536/8, %ecx
    rep stosq
    lea fs_map(%rip), %rdi
    mov $DATA0, %ecx
    mov $1, %al
    rep stosb
    lea fs_kind(%rip), %rdi
    xor %eax, %eax
    mov $NINODE/8, %ecx
    rep stosq
    lea fs_seen(%rip), %rdi
    mov $NINODE/8, %ecx
    rep stosq
    mov fs_blocks(%rip), %rax
    sub $DATA0, %rax
    mov %rax, fs_free(%rip)
    movq $DATA0-1, fs_hint(%rip)
    movq $ROOT, ino_hint(%rip)
    mov $ROOT, %ebx
    call check_inode
    cmpb $0, fs_kind+ROOT(%rip)         # no root directory, no file system
    je .Lunreadable
    inc %ebx
3:  call check_inode
    inc %ebx
    cmp $NINODE, %ebx
    jb 3b

# Second pass: every name, starting at the root directory.
    mov $ROOT, %edi
    call walk

# Third pass: inodes nobody has named.  Directories come back with everything
# in them, so only the topmost ones need a new name.
    movq $0, fs_found(%rip)
    mov $ROOT, %ebx
4:  lea fs_seen(%rip), %rax
    cmpb $0, (%rax,%rbx)
    jne 5f
    mov %ebx, %edi
    mov $2, %esi
    call check_dir
5:  inc %ebx
    cmp $NINODE, %ebx
    jb 4b
    xor %ebp, %ebp                      # then the ones that name each other
6:  mov $ROOT+1, %ebx
7:  lea fs_kind(%rip), %rax
    cmpb $0, (%rax,%rbx)
    je 8f
    lea fs_seen(%rip), %rax
    cmp %bpl, (%rax,%rbx)
    jne 8f
    call adopt
8:  inc %ebx
    cmp $NINODE, %ebx
    jb 7b
    add $2, %ebp
    cmp $2, %ebp
    jbe 6b

    lea skeleton(%rip), %rbx            # the directories everybody expects
9:  cmpb $0, 2(%rbx)
    je 11f
    lea 2(%rbx), %rdi
    call fs_lookup
    test %rax, %rax
    jns 10f
    lea 2(%rbx), %rdi
    movzwl (%rbx), %edx
    call make_dir
10: add $16, %rbx
    jmp 9b
11: xor %esi, %esi                      # report
    lea fs_kind(%rip), %rdx
    mov $ROOT, %ecx
12: cmpb $1, (%rdx,%rcx)
    sbb $-1, %esi
    inc %ecx
    cmp $NINODE, %ecx
    jb 12b
    mov fs_free(%rip), %rdx
    mov fs_fixed(%rip), %ecx
    KLOG "monofs: mounted, %u inodes, %u blocks free, %u repairs\n"
    mov fs_found(%rip), %esi
    test %esi, %esi
    jz 13f
    KLOG "monofs: %u files without a name are now in /lost+found\n"
13: add $8, %rsp
    LEAVE
    ret

# super_ok(rax block) -> rcx blocks in the volume, CF when it is not valid
super_ok:
    movabs $FS_MAGIC, %rcx
    cmp %rcx, (%rax)
    jne 1f
    mov 8(%rax), %ecx
    mov %ecx, %edx
    not %edx
    cmp %edx, 16(%rax)
    jne 1f
    cmpl $NINODE, 12(%rax)
    jne 1f
    cmpl $~NINODE, 20(%rax)
    jne 1f
    cmp blk_count(%rip), %rcx
    jae 1f
    cmp $DATA0+8, %ecx
    jb 1f
    clc
    ret
1:  stc
    ret

write_super:                            # edi block; CF on error
    push %rdi
    call bnew
    movabs $FS_MAGIC, %rcx
    mov %rcx, (%rax)
    mov fs_blocks(%rip), %ecx
    mov %ecx, 8(%rax)
    not %ecx
    mov %ecx, 16(%rax)
    movl $NINODE, 12(%rax)
    movl $~NINODE, 20(%rax)
    pop %rdi
    jmp bwrite

# check_inode(ebx ino).  Registers: r12 inode, r13 changes, r14 blocks up to
# the end of the file, rbp pointer number.
check_inode:
    push %rbp
    push %r12
    push %r13
    push %r14
    push %r15
    xor %r13d, %r13d
    mov %ebx, %edi
    call iget
    test %rax, %rax
    jz 9f                               # unreadable: not used from now on
    mov %rax, %r12
    movzwl I_TYPE(%r12), %eax
    cmp $ROOT, %ebx
    je 2f
    test %eax, %eax
    jz 9f
    dec %eax
    cmp $T_DIR-1, %eax
    jbe 3f
    movw $0, I_TYPE(%r12)               # neither file nor directory
    incl fs_fixed(%rip)
    mov %ebx, %edi
    call iwrite
    jmp 9f
2:  cmp $T_DIR, %eax
    je 3f
    movw $T_DIR, I_TYPE(%r12)           # the root must be one
    movw $0755, I_MODE(%r12)
    movl $0, I_UID(%r12)
    inc %r13d
3:  cmpq $MAXSIZE, I_SIZE(%r12)
    jbe 4f
    call extent
    mov %rax, I_SIZE(%r12)
    inc %r13d
4:  cmpw $T_DIR, I_TYPE(%r12)
    jne 5f
    testb $DENT-1, I_SIZE(%r12)
    jz 5f
    andq $-DENT, I_SIZE(%r12)
    inc %r13d
5:  lea fs_kind(%rip), %rax
    movzwl I_TYPE(%r12), %ecx
    mov %cl, (%rax,%rbx)
    mov I_SIZE(%r12), %r14
    add $4095, %r14
    shr $12, %r14
    xor %ebp, %ebp
6:  lea I_DIRECT(%r12,%rbp,4), %rdi
    call claim
    inc %ebp
    cmp $NDIRECT, %ebp
    jb 6b
    lea I_IND(%r12), %rdi               # the two tables: valid when the file
    call claim                          # is long enough to need them
    add $1024, %ebp
    lea I_DIND(%r12), %rdi
    call claim
    test %r13d, %r13d
    jz 7f
    add %r13d, fs_fixed(%rip)
    mov %ebx, %edi
    call iwrite
7:  mov I_DIND(%r12), %r13d
    mov I_IND(%r12), %edi
    mov $NDIRECT, %ebp
    mov $1, %r15d
    call claim_table
    mov %r13d, %r12d                    # table of tables
    test %r12d, %r12d
    jz 9f
    mov %r12d, %edi
    mov $NDIRECT+1024, %ebp
    mov $1024, %r15d
    call claim_table
    mov $1, %r15d
    xor %r13d, %r13d
8:  mov %r12d, %edi
    call bget
    test %rax, %rax
    jz 9f
    mov (%rax,%r13,4), %edi
    call claim_table
    add $1024, %ebp
    inc %r13d
    cmp $NLEAF, %r13d
    jb 8b
9:  pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %rbp
    ret

# claim_table(edi table block or 0, ebp file block of its first entry, r15
# file blocks for each entry); keeps ebp, r12, r13
claim_table:
    test %edi, %edi
    jz 3f
    push %rbx
    push %rbp
    push %r12
    push %r13
    mov %edi, %r12d
    call bget
    test %rax, %rax
    jz 2f
    mov %rax, %rbx
    xor %r13d, %r13d
1:  mov %rbx, %rdi
    call claim
    add %r15, %rbp
    add $4, %rbx
    test $4095, %ebx
    jnz 1b
    test %r13d, %r13d
    jz 2f
    add %r13d, fs_fixed(%rip)
    mov %r12d, %edi
    call bwrite
2:  pop %r13
    pop %r12
    pop %rbp
    pop %rbx
3:  ret

# claim(rdi -> block pointer): mark the block as used; clear the pointer when
# it is out of range, in use by another file or past the end of this one
claim:
    mov (%rdi), %eax
    test %eax, %eax
    jz 2f
    cmp %r14, %rbp
    jae 1f
    cmp $DATA0, %eax
    jb 1f
    cmp fs_blocks(%rip), %rax
    jae 1f
    lea fs_map(%rip), %rcx
    cmpb $0, (%rcx,%rax)
    jne 1f
    movb $1, (%rcx,%rax)
    decq fs_free(%rip)
    ret
1:  movl $0, (%rdi)
    inc %r13d
2:  ret

# extent(r12 inode) -> rax bytes up to its last block, or a little more, for a
# size that cannot be right
extent:
    mov I_DIND(%r12), %edi
    call last_entry
    jz 1f
    mov $NLEAF, %ecx
    cmp %ecx, %eax
    cmova %ecx, %eax
    shl $10, %eax
    add $NDIRECT+1024, %eax
    jmp 4f
1:  mov I_IND(%r12), %edi
    call last_entry
    jz 2f
    add $NDIRECT, %eax
    jmp 4f
2:  mov $NDIRECT, %eax
3:  cmpl $0, I_DIRECT-4(%r12,%rax,4)
    jne 4f
    dec %eax
    jnz 3b
4:  shl $12, %rax
    ret
last_entry:                             # edi table -> eax entries up to the
    cmp $DATA0, %edi                    # last one in use; ZF when none
    jb 2f
    cmp fs_blocks(%rip), %rdi
    jae 2f
    call bget
    test %rax, %rax
    jz 2f
    mov $1024, %ecx
1:  cmpl $0, -4(%rax,%rcx,4)
    jne 3f
    dec %ecx
    jnz 1b
2:  xor %ecx, %ecx
3:  mov %ecx, %eax
    test %eax, %eax
    ret

# walk(edi ino): it has a name, and so has everything below it
walk:
    push %rbx
    lea fs_seen(%rip), %rax
    movb $1, (%rax,%rdi)
    mov %di, fs_queue(%rip)
    movl $1, fs_qlen(%rip)
    xor %ebx, %ebx
1:  lea fs_queue(%rip), %rax
    movzwl (%rax,%rbx,2), %edi
    mov $1, %esi
    call check_dir
    inc %ebx
    cmp fs_qlen(%rip), %ebx
    jb 1b
    pop %rbx
    ret

# check_dir(edi ino, esi 1 or 2): look at every entry of a directory.
# 1: remove the impossible ones, queue the directories among the others.
# 2: only note which inodes are named here.
# Registers: ebp directory, r13 size, r14 offset, rbx entry, r12d its inode
check_dir:
    ENTER
    sub $24, %rsp                       # 0 mode, 4 block, 8 block changed
    mov %edi, %ebp
    mov %esi, (%rsp)
    lea fs_kind(%rip), %rax
    cmpb $T_DIR, (%rax,%rbp)
    jne 9f
    call iget
    test %rax, %rax
    jz 9f
    mov I_SIZE(%rax), %r13
    xor %r14d, %r14d
1:  cmp %r13, %r14
    jae 9f
    mov %ebp, %edi
    mov %r14, %rsi
    shr $12, %rsi
    xor %edx, %edx
    call bmap
    test %eax, %eax
    jz 8f
    mov %eax, 4(%rsp)
    mov %eax, %edi
    call bget
    test %rax, %rax
    jz 8f
    mov %rax, %rbx
    movl $0, 8(%rsp)
2:  mov (%rbx), %r12d
    test %r12d, %r12d
    jz 6f
    cmp $ROOT, %r12d
    jbe 5f
    cmp $NINODE, %r12d
    jae 5f
    lea fs_kind(%rip), %rax
    cmpb $0, (%rax,%r12)
    je 5f
    lea 4(%rbx), %rdi
    call name_ok
    jc 5f
    lea fs_seen(%rip), %rcx
    cmpl $2, (%rsp)
    je 3f
    cmpb $1, (%rcx,%r12)
    je 5f                               # a second name
    movb $1, (%rcx,%r12)
    lea fs_kind(%rip), %rax
    cmpb $T_DIR, (%rax,%r12)
    jne 6f
    mov fs_qlen(%rip), %eax
    lea fs_queue(%rip), %rcx
    mov %r12w, (%rcx,%rax,2)
    incl fs_qlen(%rip)
    jmp 6f
3:  cmpb $0, (%rcx,%r12)
    jne 6f
    cmp %ebp, %r12d
    je 6f
    movb $2, (%rcx,%r12)
    jmp 6f
5:  cmpl $2, (%rsp)
    je 6f
    movl $0, (%rbx)
    movl $1, 8(%rsp)
    incl fs_fixed(%rip)
6:  add $DENT, %rbx
    add $DENT, %r14
    test $4095, %r14d
    jz 7f
    cmp %r13, %r14
    jb 2b
7:  cmpl $0, 8(%rsp)
    je 1b
    mov 4(%rsp), %edi
    call bwrite
    jmp 1b
8:  add $4096, %r14                     # a hole or a bad sector
    jmp 1b
9:  add $24, %rsp
    LEAVE
    ret

name_ok:                                # rdi 60 bytes -> CF when not a name
    cmpb $0, (%rdi)
    je 3f
    cmpw $'.', (%rdi)
    je 3f
    cmpw $0x2e2e, (%rdi)
    jne 1f
    cmpb $0, 2(%rdi)
    je 3f
1:  xor %ecx, %ecx
2:  movzbl (%rdi,%rcx), %eax
    test %eax, %eax
    jz 4f
    cmp $'/', %eax
    je 3f
    inc %ecx
    cmp $60, %ecx
    jb 2b
3:  stc
    ret
4:  clc
    ret

make_dir:                               # rdi path, edx mode -> eax ino/-errno
    push %rdx
    mov %rdi, %rsi
    lea path_a(%rip), %rdi              # split_path needs a writable copy
    mov $16, %edx
    call strlcpy
    pop %rdx
    lea path_a(%rip), %rdi
    mov $T_DIR, %esi
    call fs_create
    test %eax, %eax
    js 1f
    lea fs_kind(%rip), %rcx
    movb $T_DIR, (%rcx,%rax)
    lea fs_seen(%rip), %rcx
    movb $1, (%rcx,%rax)
1:  ret

# adopt(ebx ino): give a nameless file the name /lost+found/#NUMBER.  Empty
# ones are what a crash in the middle of creating a file leaves: free them.
adopt:
    push %rbp
    mov %ebx, %edi
    call iget
    test %rax, %rax
    jz 9f
    cmpq $0, I_SIZE(%rax)
    jne 1f
    movw $0, I_TYPE(%rax)
    mov %ebx, %edi
    call iwrite
    lea fs_kind(%rip), %rax
    movb $0, (%rax,%rbx)
    incl fs_fixed(%rip)
    jmp 9f
1:  mov $ROOT, %edi
    STR %rsi, "lost+found"
    call dir_find
    test %eax, %eax
    jns 2f
    STR %rdi, "/lost+found"
    mov $0700, %edx
    call make_dir
    test %eax, %eax
    js 9f
2:  mov %eax, %ebp
    lea name_buf(%rip), %rdi            # "#" and the inode number
    movb $'#', (%rdi)
    add $5, %rdi
    movb $0, (%rdi)
    mov %ebx, %eax
    mov $10, %ecx
3:  xor %edx, %edx
    div %ecx
    add $'0', %dl
    dec %rdi
    mov %dl, (%rdi)
    lea name_buf+1(%rip), %rdx
    cmp %rdx, %rdi
    ja 3b
    mov %ebp, %edi
    lea name_buf(%rip), %rsi
    mov %ebx, %edx
    call dir_add
    test %rax, %rax
    jnz 9f
    incl fs_found(%rip)
    incl fs_fixed(%rip)
    mov %ebx, %edi
    call walk
9:  pop %rbp
    ret

.section .rodata
.balign 16
.macro SKEL mode, path
98: .word \mode
    .asciz "\path"
    .org 98b+16
.endm
skeleton:
    SKEL 0755, /bin
    SKEL 0755, /etc
    SKEL 0755, /home
    SKEL 0700, /root
    SKEL 0755, /srv
    SKEL 0777, /tmp
    .quad 0, 0
