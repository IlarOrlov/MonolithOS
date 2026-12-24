# MonoFS: inodes, directories, permissions.  Writes go straight to disk in
# the order data -> block pointers -> inode -> directory entry, and the free
# map is rebuilt from the inode table on every mount, so a crash cannot leave
# it stale.
.include "defs.inc"

ZERO fs_map, 65536                      # one byte per block
ZERO fs_blocks, 8
ZERO fs_free, 8
ZERO fs_hint, 8
ZERO ino_hint, 8
ZERO path_a, 1024
ZERO path_b, 1024
ZERO path_raw, 1024
ZERO name_buf, 64
ZERO dirent_slot, 8                     # offset found by dir_find
ZERO new_leaf, 8                        # block tables with new pointers: they
ZERO new_root, 8                        # are written after data, before inodes

# iget(edi ino) -> rax inode in the block cache, 0 on error
FN iget
    cmp $NINODE, %edi
    jae 1f
    push %rdi
    shr $5, %edi
    add $ITABLE, %edi
    call bget
    pop %rdi
    test %rax, %rax
    jz 2f
    and $31, %edi
    shl $7, %edi
    add %rdi, %rax
    ret
1:  xor %eax, %eax
2:  ret
# iwrite(edi ino): waiting data and block pointers, then the inode; CF on error
FN iwrite
    push %rdi
    call bflush
    jc 2f
    lea new_leaf(%rip), %rdi
    call write_table
    jc 2f
    lea new_root(%rip), %rdi
    call write_table
    jc 2f
    pop %rdi
    shr $5, %edi
    add $ITABLE, %edi
    jmp bwrite
2:  pop %rdi
    ret
write_table:                            # rdi new_leaf or new_root; CF on error
    mov (%rdi), %eax
    test %eax, %eax                     # clears CF
    jz 1f
    movl $0, (%rdi)
    mov %eax, %edi
    call bwrite
1:  ret

# balloc() -> eax block, 0 when full.  It is zeroed in the cache only: whoever
# asked for it must write it before an inode refers to it.
balloc:
    push %rbx
    mov fs_blocks(%rip), %rcx
    mov fs_hint(%rip), %rbx
    lea fs_map(%rip), %rdx
    mov %ecx, %eax
1:  inc %rbx
    cmp %rcx, %rbx
    jb 2f
    mov $DATA0, %ebx
2:  cmpb $0, (%rdx,%rbx)
    je 3f
    dec %eax
    jnz 1b
    xor %eax, %eax
    pop %rbx
    ret
3:  movb $1, (%rdx,%rbx)
    mov %rbx, fs_hint(%rip)
    decq fs_free(%rip)
    mov %ebx, %edi
    call bnew
    mov %ebx, %eax
    pop %rbx
    ret
bfree:                                  # edi block
    cmp $DATA0, %edi
    jb 1f
    cmp fs_blocks(%rip), %rdi
    jae 1f
    lea fs_map(%rip), %rdx
    cmpb $0, (%rdx,%rdi)
    je 1f
    movb $0, (%rdx,%rdi)
    incq fs_free(%rip)
1:  ret

# bmap(edi ino, esi file block, edx allocate?) -> eax disk block or 0
# Registers: ebp inode number, r12d block, r13d allocate?, r14 where the
# pointer is in the inode
FN bmap
    push %rbx
    push %rbp
    push %r12
    push %r13
    push %r14
    mov %edi, %ebp
    mov %esi, %r12d
    mov %edx, %r13d
    xor %eax, %eax
    cmp $MAXBLK, %esi
    jae 9f
    cmp $NDIRECT, %esi
    jae 1f
    lea I_DIRECT(,%rsi,4), %r14d
    call inode_ptr
    jmp 9f
1:  sub $NDIRECT, %r12d
    mov $I_IND, %r14d
    cmp $1024, %r12d
    jae 2f
    call inode_ptr
    test %eax, %eax
    jz 9f
    cmpb $0, ptr_new(%rip)              # an empty table must reach the disk
    je 3f                               # even if nothing fits into it
    mov %eax, %edi
    call leaf_changed
    jmp 3f
2:  sub $1024, %r12d
    mov $I_DIND, %r14d
    call inode_ptr
    test %eax, %eax
    jz 9f
    mov %eax, %r14d                     # table of tables
    cmpb $0, ptr_new(%rip)
    je 21f
    mov %eax, new_root(%rip)
21: mov %eax, %edi
    mov %r12d, %esi
    shr $10, %esi
    call table_ptr
    test %eax, %eax
    jz 9f
    cmpb $0, ptr_new(%rip)
    je 3f
    mov %r14d, new_root(%rip)
    mov %eax, %edi
    call leaf_changed
3:  mov %eax, %r14d
    mov %eax, %edi
    mov %r12d, %esi
    and $1023, %esi
    call table_ptr
    test %eax, %eax
    jz 9f
    cmpb $0, ptr_new(%rip)
    je 9f
    mov %r14d, %edi
    call leaf_changed
9:  pop %r14
    pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret
ZERO ptr_new, 8                         # did the last lookup allocate?

inode_ptr:                              # the pointer at r14 of inode ebp
    movb $0, ptr_new(%rip)
    mov %ebp, %edi
    call iget
    test %rax, %rax
    jz 9f
    mov (%rax,%r14), %eax
    test %eax, %eax
    jnz check_ptr
    test %r13d, %r13d
    jz 9f
    call balloc
    test %eax, %eax
    jz 9f
    push %rax
    mov %ebp, %edi
    call iget
    pop %rcx
    test %rax, %rax
    jz 9f
    mov %ecx, (%rax,%r14)               # the caller writes the inode
    movb $1, ptr_new(%rip)
    mov %ecx, %eax
9:  ret
table_ptr:                              # entry esi of the table in block edi
    push %rbx
    push %r12
    movb $0, ptr_new(%rip)
    mov %edi, %ebx
    mov %esi, %r12d
    call bget
    test %rax, %rax
    jz 9f
    mov (%rax,%r12,4), %eax
    test %eax, %eax
    jnz 8f
    test %r13d, %r13d
    jz 9f
    call balloc
    test %eax, %eax
    jz 9f
    push %rax
    mov %ebx, %edi
    call bget
    pop %rcx
    test %rax, %rax
    jz 9f
    mov %ecx, (%rax,%r12,4)
    movb $1, ptr_new(%rip)
    mov %ecx, %eax
    jmp 9f
8:  call check_ptr
9:  pop %r12
    pop %rbx
    ret
check_ptr:                              # eax: never trust on-disk pointers
    cmp fs_blocks(%rip), %rax
    jae 1f
    cmp $DATA0, %eax
    jae 2f
1:  xor %eax, %eax
2:  ret
leaf_changed:                           # edi table; keeps eax
    push %rax
    cmpl $0, new_leaf(%rip)
    je 1f
    cmp new_leaf(%rip), %edi
    je 1f
    push %rdi                           # on to the next table: finish this one
    call bflush
    lea new_leaf(%rip), %rdi
    call write_table
    pop %rdi
1:  mov %edi, new_leaf(%rip)
    pop %rax
    ret

# fs_read(edi ino, rsi offset, rdx buffer, rcx len) -> bytes or -errno
# Buffers may be kernel memory or range-checked user memory.
FN fs_read
    ENTER
    mov %edi, %ebp
    mov %rsi, %r12
    mov %rdx, %r13
    mov %rcx, %r14
    xor %r15d, %r15d
    call iget
    test %rax, %rax
    jz 8f
    mov I_SIZE(%rax), %rax
    sub %r12, %rax
    jbe 7f
    cmp %rax, %r14
    cmova %rax, %r14
1:  test %r14, %r14
    jz 7f
    mov %ebp, %edi
    mov %r12, %rsi
    shr $12, %rsi
    xor %edx, %edx
    call bmap
    mov $4096, %ebx                     # chunk = min(rest of block, len)
    mov %r12, %rcx
    and $4095, %ecx
    sub %ecx, %ebx
    cmp %r14, %rbx
    cmova %r14, %rbx
    push %rcx
    mov %eax, %edi
    test %eax, %eax
    jnz 2f
    lea zero_page(%rip), %rax           # hole
    jmp 3f
2:  call bget
3:  pop %rcx
    test %rax, %rax
    jz 8f
    lea (%rax,%rcx), %rsi
    mov %r13, %rdi
    mov %rbx, %rdx
    test %r13, %r13
    js 4f
    call copy_to_user
    test %rax, %rax
    jnz 9f
    jmp 5f
4:  mov %rdx, %rcx
    rep movsb
5:  add %rbx, %r12
    add %rbx, %r13
    add %rbx, %r15
    sub %rbx, %r14
    jmp 1b
7:  mov %r15, %rax
    jmp 9f
8:  mov $-EIO, %rax
9:  LEAVE
    ret
ZERO zero_page, 4096

# fs_write(edi ino, rsi offset, rdx buffer, rcx len) -> bytes or -errno
FN fs_write
    ENTER
    mov %edi, %ebp
    mov %rsi, %r12
    mov %rdx, %r13
    mov %rcx, %r14
    xor %r15d, %r15d
    mov $-EINVAL, %rax
    cmp $MAXSIZE, %rsi
    ja 9f
1:  test %r14, %r14
    jz 6f
    mov %ebp, %edi
    mov %r12, %rsi
    shr $12, %rsi
    mov $1, %edx
    call bmap
    test %eax, %eax
    jz 6f                               # disk full or file too large
    mov $4096, %ebx
    mov %r12, %rcx
    and $4095, %ecx
    sub %ecx, %ebx
    cmp %r14, %rbx
    cmova %r14, %rbx
    push %rcx
    push %rax
    mov %eax, %edi
    mov %ebx, %eax                      # whole blocks need no old contents
    xor $4096, %eax
    neg %eax
    sbb %esi, %esi
    neg %esi
    call bget_common
    pop %r8
    pop %rcx
    test %rax, %rax
    jz 6f
    lea (%rax,%rcx), %rdi
    mov %r13, %rsi
    mov %rbx, %rdx
    push %r8
    test %r13, %r13
    js 2f
    call copy_from_user
    jmp 3f
2:  mov %rdx, %rcx
    rep movsb
    xor %eax, %eax
3:  pop %rdi
    push %rax
    call bwrite_later
    pop %rax
    jc 6f
    test %rax, %rax
    jnz 5f
    add %rbx, %r12
    add %rbx, %r13
    add %rbx, %r15
    sub %rbx, %r14
    jmp 1b
5:  test %r15, %r15                     # fault after partial progress
    jz 51f
6:  push $-ENOSPC
    jmp 7f
51: push %rax
7:  mov %ebp, %edi
    call iget
    pop %rcx
    test %rax, %rax
    jz 8f
    test %r15, %r15                     # writing nothing only sets the time
    jz 71f
    cmp I_SIZE(%rax), %r12
    jbe 71f
    mov %r12, I_SIZE(%rax)
71: push %rcx
    push %rax
    call time_now
    pop %rcx
    mov %rax, I_MTIME(%rcx)
    mov %ebp, %edi
    call iwrite
    pop %rcx
    jc 8f
    mov %r15, %rax
    test %r15, %r15
    jnz 9f
    test %r14, %r14                     # nothing asked, nothing written
    jz 9f
    mov %rcx, %rax
    jmp 9f
8:  mov $-EIO, %rax
9:  LEAVE
    ret

# itrunc(edi ino): release every block, size 0
FN itrunc
    push %rbx
    push %rbp
    push %r12
    push %r13
    mov %edi, %ebp
    call iget
    test %rax, %rax
    jz 9f
    mov %rax, %rbx
    xor %r12d, %r12d
1:  mov I_DIRECT(%rbx,%r12,4), %edi
    call bfree
    movl $0, I_DIRECT(%rbx,%r12,4)
    inc %r12d
    cmp $NDIRECT, %r12d
    jb 1b
    mov I_IND(%rbx), %r12d
    mov I_DIND(%rbx), %r13d
    movq $0, I_IND(%rbx)
    movq $0, I_SIZE(%rbx)
    mov %ebp, %edi
    call iwrite                         # unreachable before it is reused
    mov %r12d, %edi
    call free_table
    test %r13d, %r13d
    jz 9f
    xor %ebp, %ebp
2:  mov %r13d, %edi
    call bget
    test %rax, %rax
    jz 3f
    mov (%rax,%rbp,4), %edi
    call free_table
    inc %ebp
    cmp $NLEAF, %ebp
    jb 2b
3:  mov %r13d, %edi
    call bfree
9:  pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret
free_table:                             # edi table of data blocks, or 0
    push %rbx
    push %r12
    mov %edi, %r12d
    test %edi, %edi
    jz 3f
    call bget
    test %rax, %rax
    jz 2f
    mov %rax, %rbx
1:  mov (%rbx), %edi
    call bfree
    add $4, %rbx
    test $4095, %ebx
    jnz 1b
2:  mov %r12d, %edi
    call bfree
3:  pop %r12
    pop %rbx
    ret

# --- permissions -------------------------------------------------------------

# fs_access(edi ino, esi want: 4 read 2 write 1 execute) -> 0 / -EACCES
FN fs_access
    push %rsi
    call iget
    pop %rsi
    test %rax, %rax
    jz 3f
    CUR %rdx
    movzwl I_MODE(%rax), %ecx
    mov T_EUID(%rdx), %edx
    test %edx, %edx
    jnz 1f
    test $1, %esi                       # root: execute needs some x bit
    jz 2f
    test $0111, %ecx
    jnz 2f
    jmp 3f
1:  cmp I_UID(%rax), %edx
    jne 11f
    shr $6, %ecx
11: and %esi, %ecx
    cmp %esi, %ecx
    jne 3f
2:  xor %eax, %eax
    ret
3:  mov $-EACCES, %rax
    ret

FN fs_file_size                         # edi ino -> size / -EISDIR
    call iget
    test %rax, %rax
    jz 2f
    cmpw $T_FILE, I_TYPE(%rax)
    jne 1f
    mov I_SIZE(%rax), %rax
    ret
1:  mov $-EISDIR, %rax
    ret
2:  mov $-EIO, %rax
    ret

# --- directories -------------------------------------------------------------

# dir_find(edi dir ino, rsi name) -> eax ino / -ENOENT; sets dirent_slot
FN dir_find
    ENTER
    mov %edi, %ebp
    mov %rsi, %r12
    call iget
    test %rax, %rax
    jz 7f
    cmpw $T_DIR, I_TYPE(%rax)
    jne 8f
    mov I_SIZE(%rax), %r13
    xor %r14d, %r14d
1:  cmp %r13, %r14
    jae 7f
    mov %ebp, %edi
    mov %r14, %rsi
    shr $12, %rsi
    xor %edx, %edx
    call bmap
    test %eax, %eax
    jz 4f
    mov %eax, %edi
    call bget
    test %rax, %rax
    jz 7f
    mov %rax, %rbx
    mov $64, %r15d
2:  cmpl $0, (%rbx)
    je 3f
    lea 4(%rbx), %rdi
    mov %r12, %rsi
    call strcmp
    test %rax, %rax
    jz 5f
3:  add $DENT, %rbx
    add $DENT, %r14
    dec %r15d
    jnz 2b
    jmp 1b
4:  add $4096, %r14
    jmp 1b
5:  mov %r14, dirent_slot(%rip)
    mov (%rbx), %eax
    jmp 9f
7:  mov $-ENOENT, %rax
    jmp 9f
8:  mov $-ENOTDIR, %rax
9:  LEAVE
    ret

# dir_add(edi dir ino, rsi name, edx ino) -> 0 / -errno
FN dir_add
    ENTER
    sub $72, %rsp
    mov %edi, %ebp
    mov %edx, (%rsp)
    lea 4(%rsp), %rdi
    xor %eax, %eax
    mov $15, %ecx
    rep stosl
    lea 4(%rsp), %rdi
    mov $60, %edx
    call strlcpy
    xor %r12d, %r12d                    # reuse a free slot or append
1:  mov %ebp, %edi
    mov %r12, %rsi
    lea 64(%rsp), %rdx
    mov $4, %ecx
    call fs_read
    cmp $4, %rax
    jne 2f
    cmpl $0, 64(%rsp)
    je 2f
    add $DENT, %r12
    jmp 1b
2:  mov %ebp, %edi
    mov %r12, %rsi
    mov %rsp, %rdx
    mov $DENT, %ecx
    call fs_write
    cmp $DENT, %rax
    jne 3f
    xor %eax, %eax
    jmp 4f
3:  test %rax, %rax
    js 4f
    mov $-ENOSPC, %rax
4:  add $72, %rsp
    LEAVE
    ret

# dir_clear(edi dir ino, rsi offset): remove an entry
dir_clear:
    push $0
    mov %rsp, %rdx
    mov $4, %ecx
    call fs_write
    pop %rcx
    ret

# fs_lookup(rdi absolute path) -> ino / -errno, checking search permission
FN fs_lookup
    push %rbx
    push %rbp
    mov %rdi, %rbx
    mov $ROOT, %ebp
1:  cmpb $'/', (%rbx)
    jne 2f
    inc %rbx
    jmp 1b
2:  cmpb $0, (%rbx)
    je 5f
    mov %ebp, %edi
    mov $1, %esi
    call fs_access
    test %rax, %rax
    js 6f
    lea name_buf(%rip), %rdi
    xor %ecx, %ecx
3:  movzbl (%rbx), %eax
    test %al, %al
    jz 4f
    cmp $'/', %al
    je 4f
    cmp $59, %ecx
    jae 7f
    mov %al, (%rdi,%rcx)
    inc %ecx
    inc %rbx
    jmp 3b
4:  movb $0, (%rdi,%rcx)
    mov %ebp, %edi
    lea name_buf(%rip), %rsi
    call dir_find
    test %rax, %rax
    js 6f
    mov %eax, %ebp
    jmp 1b
5:  mov %ebp, %eax
6:  pop %rbp
    pop %rbx
    ret
7:  mov $-ENAMETOOLONG, %rax
    jmp 6b

# split_path(rdi path) -> eax parent ino / -errno, rdx last component
# The path is modified temporarily.
split_path:
    push %rbx
    push %r12
    mov %rdi, %rbx
    mov %rdi, %rax
    xor %r12d, %r12d
1:  movzbl (%rax), %ecx
    test %cl, %cl
    jz 2f
    cmp $'/', %cl
    cmove %rax, %r12
    inc %rax
    jmp 1b
2:  test %r12, %r12
    jz 4f
    cmpb $0, 1(%r12)                    # "/" itself
    je 4f
    movb $0, (%r12)
    mov %rbx, %rdi
    call fs_lookup
    movb $'/', (%r12)
    lea 1(%r12), %rdx
    test %rax, %rax
    js 3f
    push %rax
    mov %rdx, %rdi
    call strlen
    mov %rax, %rcx
    pop %rax
    lea 1(%r12), %rdx
    cmp $59, %rcx
    ja 5f
3:  pop %r12
    pop %rbx
    ret
4:  mov $-EINVAL, %rax
    jmp 3b
5:  mov $-ENAMETOOLONG, %rax
    jmp 3b

# in_bin(rdi path): ZF set when the path is /bin or below it
in_bin:
    cmpl $0x6e69622f, (%rdi)
    jne 1f
    cmpb $0, 4(%rdi)
    je 1f
    cmpb $'/', 4(%rdi)
1:  ret

# plain_name(rdx name): CF when it has control characters.  They could play
# tricks on a terminal, and on programs that read names line by line.
plain_name:
    mov %rdx, %rcx
1:  mov (%rcx), %al
    inc %rcx
    test %al, %al                       # clears CF
    jz 3f
    cmp $127, %al
    je 2f
    cmp $32, %al
    jae 1b
2:  stc
3:  ret

# fs_create(rdi path, esi type, edx mode) -> ino / -errno
FN fs_create
    ENTER
    sub $8, %rsp
    mov %esi, %r12d
    mov %edx, %r13d
    call split_path
    test %rax, %rax
    js 9f
    mov %eax, %ebp                      # parent
    mov %rdx, %r14                      # name
    call plain_name
    mov $-EINVAL, %rax
    jc 9f
    mov %ebp, %edi
    mov %r14, %rsi
    call dir_find
    cmp $-ENOENT, %rax
    je 1f
    test %rax, %rax
    js 9f
    mov $-EEXIST, %rax
    jmp 9f
1:  mov %ebp, %edi
    mov $2, %esi
    call fs_access
    test %rax, %rax
    js 9f
    mov $NINODE, %r15d                  # find a free inode
    mov ino_hint(%rip), %ebx
2:  inc %ebx
    cmp $NINODE, %ebx
    jb 3f
    mov $ROOT+1, %ebx
3:  mov %ebx, %edi
    call iget
    test %rax, %rax
    jz 8f
    cmpw $0, I_TYPE(%rax)
    je 4f
    dec %r15d
    jnz 2b
8:  mov $-ENOSPC, %rax
    jmp 9f
4:  mov %ebx, ino_hint(%rip)
    mov %rax, %rdi
    mov %rax, %r15
    xor %eax, %eax
    mov $I_SIZEOF/8, %ecx
    rep stosq
    mov %r12w, I_TYPE(%r15)
    mov %r13w, I_MODE(%r15)
    CUR %rax
    mov T_EUID(%rax), %eax
    mov %eax, I_UID(%r15)
    call time_now
    mov %rax, I_MTIME(%r15)
    mov %ebx, %edi
    call iwrite
    mov %ebp, %edi
    mov %r14, %rsi
    mov %ebx, %edx
    call dir_add
    test %rax, %rax
    jz 5f
    mov %rax, (%rsp)                    # undo
    mov %ebx, %edi
    call iget
    test %rax, %rax
    jz 51f
    movw $0, I_TYPE(%rax)
    mov %ebx, %edi
    call iwrite
51: mov (%rsp), %rax
    jmp 9f
5:  mov %ebx, %eax
9:  add $8, %rsp
    LEAVE
    ret

# may_remove(edi parent ino, esi child ino) -> 0 / -EACCES
# Write permission on the directory plus sticky-bit semantics everywhere.
may_remove:
    push %rbx
    push %rbp
    mov %edi, %ebx
    mov %esi, %ebp
    mov $2, %esi
    call fs_access
    test %rax, %rax
    js 9f
    CUR %rdx
    mov T_EUID(%rdx), %edx
    test %edx, %edx
    jz 8f
    push %rdx
    mov %ebx, %edi
    call iget
    pop %rdx
    test %rax, %rax
    jz 7f
    cmp I_UID(%rax), %edx
    je 8f
    push %rdx
    mov %ebp, %edi
    call iget
    pop %rdx
    test %rax, %rax
    jz 7f
    cmp I_UID(%rax), %edx
    je 8f
7:  mov $-EACCES, %rax
    jmp 9f
8:  xor %eax, %eax
9:  pop %rbp
    pop %rbx
    ret

# fs_unlink(rdi path) -> 0 / -errno; directories must be empty
FN fs_unlink
    ENTER
    call split_path
    test %rax, %rax
    js 9f
    mov %eax, %ebp
    mov %ebp, %edi
    mov %rdx, %rsi
    call dir_find
    test %rax, %rax
    js 9f
    mov %eax, %ebx
    mov dirent_slot(%rip), %r12
    mov %ebp, %edi
    mov %ebx, %esi
    call may_remove
    test %rax, %rax
    js 9f
    mov %ebx, %edi
    call file_busy                      # open inodes must not be recycled
    test %eax, %eax
    jnz 7f
    mov %ebx, %edi
    call iget
    test %rax, %rax
    jz 8f
    cmpw $T_DIR, I_TYPE(%rax)
    jne 3f
    mov I_SIZE(%rax), %r13
    xor %r14d, %r14d
    sub $8, %rsp
1:  cmp %r13, %r14
    jae 2f
    mov %ebx, %edi
    mov %r14, %rsi
    mov %rsp, %rdx
    mov $4, %ecx
    call fs_read
    cmpl $0, (%rsp)
    jne 6f
    add $DENT, %r14
    jmp 1b
2:  add $8, %rsp
3:  mov %ebp, %edi
    mov %r12, %rsi
    call dir_clear
    test %rax, %rax
    js 9f
    mov %ebx, %edi
    call itrunc
    mov %ebx, %edi
    call iget
    test %rax, %rax
    jz 8f
    movw $0, I_TYPE(%rax)
    mov %ebx, %edi
    call iwrite
    xor %eax, %eax
    jmp 9f
6:  add $8, %rsp
    mov $-ENOTEMPTY, %rax
    jmp 9f
7:  mov $-EBUSY, %rax
    jmp 9f
8:  mov $-EIO, %rax
9:  LEAVE
    ret

# --- mount and format --------------------------------------------------------

# --- initrd: /bin is compiled into the verified kernel image -----------------

# initrd_find(rdi path) -> rax entry or 0
FN initrd_find
    push %rbx
    push %r12
    xor %eax, %eax
    cmpl $0x6e69622f, (%rdi)
    jne 9f
    cmpb $'/', 4(%rdi)
    jne 9f
    lea 5(%rdi), %r12
    lea initrd_table(%rip), %rbx
1:  xor %eax, %eax
    cmpb $0, (%rbx)
    je 9f
    mov %rbx, %rdi
    mov %r12, %rsi
    call strcmp
    test %rax, %rax
    jz 8f
    add $IR_SIZEOF, %rbx
    jmp 1b
8:  mov %rbx, %rax
9:  pop %r12
    pop %rbx
    ret

# --- path handling -----------------------------------------------------------

# user_path(rdi user string, rsi kernel dst[512]) -> 0 / -errno
# Joins with the working directory and resolves "." ".." and "//".
FN user_path
    push %rbx
    push %r12
    mov %rsi, %rbx
    mov %rdi, %rsi
    lea path_raw(%rip), %rdi
    mov $256, %edx
    call str_from_user
    test %rax, %rax
    js 81f
    jz 8f
    mov %rbx, %rdi                      # output cursor; empty = root
    lea path_raw(%rip), %rsi
    cmpb $'/', (%rsi)
    je 2f
    CUR %rdx
    add $T_CWD, %rdx
    cmpb $0, 1(%rdx)                    # cwd "/" contributes nothing
    je 2f
1:  mov (%rdx), %al
    test %al, %al
    jz 2f
    mov %al, (%rdi)
    inc %rdi
    inc %rdx
    jmp 1b
2:  cmpb $'/', (%rsi)
    jne 3f
    inc %rsi
    jmp 2b
3:  mov (%rsi), %al
    test %al, %al
    jz 7f
    cmp $'.', %al
    jne 5f
    mov 1(%rsi), %cl
    test %cl, %cl
    jz 7f
    cmp $'/', %cl
    jne 31f
    inc %rsi
    jmp 2b
31: cmp $'.', %cl
    jne 5f
    mov 2(%rsi), %cl
    test %cl, %cl
    jz 32f
    cmp $'/', %cl
    jne 5f
32: add $2, %rsi                        # "..": drop one component
4:  cmp %rbx, %rdi
    je 2b
    dec %rdi
    cmpb $'/', (%rdi)
    jne 4b
    jmp 2b
5:  movb $'/', (%rdi)
    inc %rdi
6:  mov (%rsi), %al
    test %al, %al
    jz 7f
    cmp $'/', %al
    je 2b
    mov %al, (%rdi)
    inc %rdi
    inc %rsi
    jmp 6b
7:  cmp %rbx, %rdi
    jne 71f
    movb $'/', (%rdi)
    inc %rdi
71: movb $0, (%rdi)
    xor %eax, %eax
    jmp 9f
8:  mov $-ENOENT, %rax
    jmp 9f
81: cmp $-E2BIG, %rax
    jne 9f
    mov $-ENAMETOOLONG, %rax
9:  pop %r12
    pop %rbx
    ret

# --- path system calls -------------------------------------------------------

.macro PATH_ARG buf                     # user path in rdi -> kernel buffer
    lea \buf(%rip), %rsi
    call user_path
    test %rax, %rax
    js 9f
.endm

FN sys_unlink
    PATH_ARG path_a
    lea path_a(%rip), %rdi
    call in_bin
    je 8f
    jmp fs_unlink
8:  mov $-EACCES, %rax
9:  ret

FN sys_mkdir
    PATH_ARG path_a
    lea path_a(%rip), %rdi
    call strlen
    cmp $CWD_MAX-1, %rax                # nobody could go there
    ja 7f
    lea path_a(%rip), %rdi
    call in_bin
    je 8f
    mov $T_DIR, %esi
    mov $0755, %edx
    call fs_create
    test %rax, %rax
    js 9f
    xor %eax, %eax
    ret
7:  mov $-ENAMETOOLONG, %rax
    ret
8:  mov $-EACCES, %rax
9:  ret

FN sys_chdir
    push %rbx
    PATH_ARG path_a
    lea path_a(%rip), %rdi
    call strlen
    cmp $CWD_MAX-1, %rax
    ja 6f
    lea path_a(%rip), %rdi
    call fs_lookup
    test %rax, %rax
    js 9f
    mov %eax, %ebx
    mov %eax, %edi
    mov $1, %esi
    call fs_access
    test %rax, %rax
    js 9f
    mov %ebx, %edi
    call iget
    test %rax, %rax
    jz 7f
    cmpw $T_DIR, I_TYPE(%rax)
    jne 8f
    CUR %rdi
    add $T_CWD, %rdi
    lea path_a(%rip), %rsi
    mov $CWD_MAX, %edx
    call strlcpy
    xor %eax, %eax
    jmp 9f
6:  mov $-ENAMETOOLONG, %rax
    jmp 9f
7:  mov $-EINVAL, %rax
    jmp 9f
8:  mov $-ENOTDIR, %rax
9:  pop %rbx
    ret

FN sys_getcwd
    push %rbx
    push %r12
    mov %rdi, %rbx
    mov %rsi, %r12
    CUR %rdi
    add $T_CWD, %rdi
    call strlen
    lea 1(%rax), %rdx
    mov $-EINVAL, %rax
    cmp %r12, %rdx
    ja 9f
    mov %rbx, %rdi
    CUR %rsi
    add $T_CWD, %rsi
    call copy_to_user
9:  pop %r12
    pop %rbx
    ret

# owner_or_root(rax inode): ZF set when the caller may change its metadata
owner_or_root:
    CUR %rdx
    mov T_EUID(%rdx), %edx
    test %edx, %edx
    jz 1f
    cmp I_UID(%rax), %edx
1:  ret

FN sys_chmod
    push %rbx
    push %r12
    mov %esi, %r12d
    PATH_ARG path_a
    lea path_a(%rip), %rdi
    call in_bin
    je 8f
    lea path_a(%rip), %rdi
    call fs_lookup
    test %rax, %rax
    js 9f
    mov %eax, %ebx
    mov %eax, %edi
    call iget
    test %rax, %rax
    jz 8f
    call owner_or_root
    jne 8f
    and $0777, %r12d
    mov %r12w, I_MODE(%rax)
    mov %ebx, %edi
    call iwrite
    xor %eax, %eax
    jmp 9f
8:  mov $-EACCES, %rax
9:  pop %r12
    pop %rbx
    ret

FN sys_chown
    push %rbx
    push %r12
    mov %esi, %r12d
    PATH_ARG path_a
    CUR %rdx
    cmpl $0, T_EUID(%rdx)
    jne 8f
    lea path_a(%rip), %rdi
    call in_bin
    je 8f
    lea path_a(%rip), %rdi
    call fs_lookup
    test %rax, %rax
    js 9f
    mov %eax, %ebx
    mov %eax, %edi
    call iget
    test %rax, %rax
    jz 8f
    mov %r12d, I_UID(%rax)
    mov %ebx, %edi
    call iwrite
    xor %eax, %eax
    jmp 9f
8:  mov $-EPERM, %rax
9:  pop %r12
    pop %rbx
    ret

# sys_rename(rdi old, rsi new)
FN sys_rename
    ENTER
    mov %rsi, %rbx
    PATH_ARG path_a
    mov %rbx, %rdi
    PATH_ARG path_b
    lea path_a(%rip), %rdi
    call in_bin
    je .Lrn_acc
    lea path_b(%rip), %rdi
    call in_bin
    je .Lrn_acc
    lea path_a(%rip), %rdi              # new must not be old or inside it
    lea path_b(%rip), %rsi
1:  mov (%rdi), %al
    test %al, %al
    jz 2f
    cmp (%rsi), %al
    jne 3f
    inc %rdi
    inc %rsi
    jmp 1b
2:  mov $-EINVAL, %rax
    cmpb $0, (%rsi)
    je 9f
    cmpb $'/', (%rsi)
    je 9f
3:  lea path_a(%rip), %rdi
    call split_path
    test %rax, %rax
    js 9f
    mov %eax, %ebp                      # old parent
    mov %ebp, %edi
    mov %rdx, %rsi
    call dir_find
    test %rax, %rax
    js 9f
    mov %eax, %r12d                     # inode
    mov dirent_slot(%rip), %r13
    mov %ebp, %edi
    mov %r12d, %esi
    call may_remove
    test %rax, %rax
    js 9f
    lea path_b(%rip), %rdi
    call split_path
    test %rax, %rax
    js 9f
    mov %eax, %r14d                     # new parent
    mov %rdx, %r15
    call plain_name
    mov $-EINVAL, %rax
    jc 9f
    mov %r14d, %edi
    mov $2, %esi
    call fs_access
    test %rax, %rax
    js 9f
    mov %r14d, %edi
    mov %r15, %rsi
    call dir_find
    cmp $-ENOENT, %rax
    je 4f
    test %rax, %rax
    js 9f
    lea path_b(%rip), %rdi              # replace the target
    call fs_unlink
    test %rax, %rax
    js 9f
4:  mov %r14d, %edi
    mov %r15, %rsi
    mov %r12d, %edx
    call dir_add
    test %rax, %rax
    js 9f
    mov %ebp, %edi
    mov %r13, %rsi
    call dir_clear
    test %rax, %rax
    js 9f
    xor %eax, %eax
    jmp 9f
.Lrn_acc:
    mov $-EACCES, %rax
9:  LEAVE
    ret

# Fill a directory record at rdi from inode number esi; rax 0 on error.
fill_stat:
    push %rbx
    push %rdi
    mov %esi, %ebx
    mov %esi, %edi
    call iget
    pop %rdi
    test %rax, %rax
    jz 1f
    mov %ebx, DE_INO(%rdi)
    mov I_TYPE(%rax), %ecx              # type and mode together
    mov %ecx, DE_TYPE(%rdi)
    mov I_UID(%rax), %ecx
    mov %ecx, DE_UID(%rdi)
    mov I_SIZE(%rax), %rcx
    mov %rcx, DE_SIZE(%rdi)
    mov I_MTIME(%rax), %rcx
    mov %rcx, DE_MTIME(%rdi)
1:  pop %rbx
    ret
# Same from an initrd entry in rsi.
fill_initrd:
    movw $T_FILE, DE_TYPE(%rdi)
    movw $0755, DE_MODE(%rdi)
    testb $1, IR_FLAGS(%rsi)
    jz 1f
    movw $04755, DE_MODE(%rdi)
1:  mov IR_SIZE(%rsi), %rax
    mov %rax, DE_SIZE(%rdi)
    mov boot_epoch(%rip), %rax
    mov %rax, DE_MTIME(%rdi)
    add $DE_NAME, %rdi
    mov $24, %edx
    jmp strlcpy

.macro ZERO_DE                          # zeroed record on the stack
    sub $DE_SIZEOF, %rsp
    mov %rsp, %rdi
    xor %eax, %eax
    mov $DE_SIZEOF/8, %ecx
    rep stosq
.endm

# sys_stat(rdi path, rsi user record)
FN sys_stat
    push %rbx
    mov %rsi, %rbx
    PATH_ARG path_a
    ZERO_DE
    lea path_a(%rip), %rdi
    call initrd_find
    test %rax, %rax
    jz 1f
    mov %rax, %rsi
    mov %rsp, %rdi
    call fill_initrd
    jmp 2f
1:  lea path_a(%rip), %rdi
    call fs_lookup
    test %rax, %rax
    js 8f
    mov %eax, %esi
    mov %rsp, %rdi
    call fill_stat
    test %rax, %rax
    jz 7f
    lea path_a(%rip), %rsi              # last component
    mov %rsi, %rax
11: movzbl (%rax), %ecx
    inc %rax
    cmp $'/', %cl
    cmove %rax, %rsi
    test %cl, %cl
    jnz 11b
    lea DE_NAME(%rsp), %rdi
    mov $60, %edx
    call strlcpy
2:  mov %rbx, %rdi
    mov %rsp, %rsi
    mov $DE_SIZEOF, %edx
    call copy_to_user
    jmp 8f
7:  mov $-EIO, %rax
8:  add $DE_SIZEOF, %rsp
9:  pop %rbx
    ret

# sys_readdir(rdi path, rsi index, rdx user record) -> next index, 0 at end
FN sys_readdir
    push %rbx
    push %rbp
    push %r12
    push %r13
    mov %rsi, %rbx
    mov %rdx, %r12
    PATH_ARG path_a
    cmp $65536, %rbx
    ja 6f
    ZERO_DE
    lea path_a(%rip), %rdi
    call in_bin
    jne 2f
    cmpb $0, 4(%rdi)
    jne 2f
    lea initrd_table(%rip), %rsi        # /bin
    cmp $initrd_count, %rbx
    jae 7f
    imul $IR_SIZEOF, %rbx, %rax
    add %rax, %rsi
    mov %rsp, %rdi
    call fill_initrd
    jmp 5f
2:  lea path_a(%rip), %rdi
    call fs_lookup
    test %rax, %rax
    js 8f
    mov %eax, %ebp
    mov %ebp, %edi
    mov $4, %esi
    call fs_access
    test %rax, %rax
    js 8f
    mov %ebp, %edi
    call iget
    test %rax, %rax
    jz 7f
    cmpw $T_DIR, I_TYPE(%rax)
    jne 71f
3:  mov %ebp, %edi
    mov %rbx, %rsi
    shl $6, %rsi
    lea DE_NAME-4(%rsp), %rdx           # ino lands just before the name
    mov $DENT, %ecx
    call fs_read
    cmp $DENT, %rax
    jne 7f
    mov DE_NAME-4(%rsp), %esi
    test %esi, %esi
    jnz 4f
    inc %rbx
    jmp 3b
4:  movl $0, DE_NAME-4(%rsp)
    mov %rsp, %rdi
    call fill_stat
5:  mov %r12, %rdi
    mov %rsp, %rsi
    mov $DE_SIZEOF, %edx
    call copy_to_user
    test %rax, %rax
    jnz 8f
    lea 1(%rbx), %rax
    jmp 8f
71: mov $-ENOTDIR, %rax
    jmp 8f
7:  xor %eax, %eax
8:  add $DE_SIZEOF, %rsp
    jmp 9f
6:  xor %eax, %eax
9:  pop %r13
    pop %r12
    pop %rbp
    pop %rbx
    ret

# sys_open(rdi path, esi flags) -> fd
FN sys_open
    push %rbx
    push %rbp
    push %r12
    mov %esi, %r12d
    PATH_ARG path_a
    test $~31, %r12d
    jnz .Lop_inval
    test %r12d, %r12d
    jz 1f
    test $O_WRITE, %r12d                # the other flags need O_WRITE
    jz .Lop_inval
    CUR %rdx
    testl $CAP_WRITE, T_CAPS(%rdx)
    jz .Lop_perm
1:  lea path_a(%rip), %rdi
    STR %rsi, "/dev/null"
    call strcmp
    test %rax, %rax
    jnz 11f
    mov $FT_NULL, %edi
    call file_new
    test %rax, %rax
    jz .Lop_mfile
    jmp 7f
11: lea path_a(%rip), %rdi
    call initrd_find
    test %rax, %rax
    jz 2f
    test %r12d, %r12d
    jnz .Lop_acc
    push %rax
    mov $FT_INITRD, %edi
    call file_new
    pop %rcx
    test %rax, %rax
    jz .Lop_mfile
    mov IR_PTR(%rcx), %rdx
    mov %rdx, F_PTR(%rax)
    mov IR_SIZE(%rcx), %rdx
    mov %rdx, F_SIZE(%rax)
    jmp 7f
2:  lea path_a(%rip), %rdi
    call fs_lookup
    mov %rax, %rbx
    test %rax, %rax
    jns 3f
    cmp $-ENOENT, %rax
    jne 9f
    test $O_CREATE, %r12d
    jz 9f
    lea path_a(%rip), %rdi
    call in_bin
    je .Lop_acc
    mov $T_FILE, %esi
    mov $0644, %edx
    test $O_PRIVATE, %r12d
    jz 21f
    mov $0600, %edx
21: call fs_create
    test %rax, %rax
    js 9f
    mov %rax, %rbx
    jmp 5f
3:  mov %ebx, %edi
    call fs_file_size
    test %rax, %rax
    js 9f
    mov $4, %esi
    test $O_WRITE, %r12d
    jz 4f
    or $2, %esi
4:  mov %ebx, %edi
    call fs_access
    test %rax, %rax
    js 9f
    test $O_TRUNC, %r12d
    jz 5f
    mov %ebx, %edi
    call itrunc
5:  mov $FT_INODE, %edi
    call file_new
    test %rax, %rax
    jz .Lop_mfile
    mov %ebx, F_INO(%rax)
    mov %r12d, F_FLAGS(%rax)
7:  mov %rax, %rdi
    call fd_install
    jmp 9f
.Lop_inval:
    mov $-EINVAL, %rax
    jmp 9f
.Lop_perm:
    mov $-EPERM, %rax
    jmp 9f
.Lop_acc:
    mov $-EACCES, %rax
    jmp 9f
.Lop_mfile:
    mov $-EMFILE, %rax
9:  pop %r12
    pop %rbp
    pop %rbx
    ret
