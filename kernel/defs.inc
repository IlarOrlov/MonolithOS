# Kernel-wide constants and structure layouts.
.include "macros.inc"
.include "abi.inc"

.set KBASE,     0xffffffff80000000      # kernel image: virt = phys + KBASE
.set PHYSMAP,   0xffff800000000000      # all physical memory, never executable
.set KSTACKS,   0xffffc00000000000      # per-task kernel stacks with guard pages
.set USER_TOP,  0x00007ffffffff000

.set PTE_P, 1
.set PTE_W, 2
.set PTE_U, 4
.set PTE_CD, 0x18
.set PTE_PS, 0x80
.set PTE_G, 0x100
.set PTE_NX, 1<<63

.set SEL_KCODE, 0x08
.set SEL_KDATA, 0x10
.set SEL_UDATA, 0x23
.set SEL_UCODE, 0x2b
.set SEL_TSS,   0x30

.set HZ, 100

# trap frame
.set TF_R15, 0
.set TF_R14, 8
.set TF_R13, 16
.set TF_R12, 24
.set TF_R11, 32
.set TF_R10, 40
.set TF_R9, 48
.set TF_R8, 56
.set TF_RBP, 64
.set TF_RDI, 72
.set TF_RSI, 80
.set TF_RDX, 88
.set TF_RCX, 96
.set TF_RBX, 104
.set TF_RAX, 112
.set TF_VEC, 120
.set TF_ERR, 128
.set TF_RIP, 136
.set TF_CS, 144
.set TF_FLAGS, 152
.set TF_RSP, 160
.set TF_SS, 168
.set TF_SIZEOF, 176

.macro PUSH_REGS
    push %rax
    push %rbx
    push %rcx
    push %rdx
    push %rsi
    push %rdi
    push %rbp
    push %r8
    push %r9
    push %r10
    push %r11
    push %r12
    push %r13
    push %r14
    push %r15
.endm
.macro POP_REGS
    pop %r15
    pop %r14
    pop %r13
    pop %r12
    pop %r11
    pop %r10
    pop %r9
    pop %r8
    pop %rbp
    pop %rdi
    pop %rsi
    pop %rdx
    pop %rcx
    pop %rbx
    pop %rax
.endm

# stac/clac are patched to a 3-byte nop on CPUs without SMAP.
.macro USER_OPEN
771: stac
    .pushsection .smap_sites,"a"
    .quad 771b
    .popsection
.endm
.macro USER_CLOSE
771: clac
    .pushsection .smap_sites,"a"
    .quad 771b
    .popsection
.endm
# A fault at \insn resumes at \fix instead of panicking.
.macro EXTABLE insn, fix
    .pushsection .extable,"a"
    .quad \insn, \fix
    .popsection
.endm

# task
.set T_STATE, 0
.set T_PID, 4
.set T_PPID, 8
.set T_UID, 12
.set T_EUID, 16
.set T_CAPS, 20
.set T_FLAGS, 24
.set T_KILLED, 28                       # TK_* below
.set T_CR3, 32
.set T_KTOP, 40
.set T_KRSP, 48
.set T_WCHAN, 56
.set T_WAKE, 64
.set T_EXIT, 72
.set T_PAGES, 76
.set T_TICKS, 80
.set T_HEAP, 88
.set T_TRACE, 96                        # where to report system calls, or 0
.set T_NAME, 104
.set T_TIMEDOUT, 136
.set T_DENIALS, 140
.set MAX_DENIALS, 5                     # logged per process, against floods
.set T_FDS, 144
.set T_CWD, 272
.set T_SESSION, 528                     # login it belongs to, see foreground
.set T_DSTOP, 532                       # stopped for its debugger: why, plus 1
.set T_DADDR, 536                       # address of its last page fault
.set T_SIZEOF, 1024
.set T_SHIFT, 10
.set NTASK, 64
.set NFD, 16
.set CWD_MAX, 256

.set TS_FREE, 0
.set TS_RUN, 1
.set TS_SLEEP, 2
.set TS_ZOMBIE, 3

.set TFL_BG, 1
.set TFL_TRACE, 2
.set TFL_SHIELD, 4
.set TFL_QUIET, 8
.set TFL_DEBUG, 16

.set TK_KILL, 1
.set TK_BREAK, 2                        # ^C: stop it for its debugger

.set MAX_USER_PAGES, 16384              # 64 MiB per process
.set USTACK_PAGES, 16

# open file object
.set F_TYPE, 0
.set F_REFS, 4
.set F_FLAGS, 8
.set F_INO, 12
.set F_POS, 16
.set F_PTR, 24
.set F_SIZE, 32
.set F_SIZEOF, 64
.set NFILE, 256
.set ROOT_FILES, 32                      # of them only for root, who must always
.set ROOT_PAGES, 512                    # be able to log in and clean up
.set FT_TTY, 1
.set FT_INODE, 2
.set FT_PIPER, 3
.set FT_PIPEW, 4
.set FT_SOCK, 5
.set FT_INITRD, 6
.set FT_NULL, 7                         # /dev/null

# initrd table entry
.set IR_NAME, 0                         # 24 bytes
.set IR_PTR, 24
.set IR_SIZE, 32
.set IR_FLAGS, 40                       # bit0 set-uid root
.set IR_SIZEOF, 48

# MonoFS: block 0 superblock, then the inodes, then data.  A file has 24 direct
# blocks, a table with 1024 more and a table of 64 such tables.
.set FS_MAGIC, 0x313053466f6e6f4d       # "MonoFS01"
.set NINODE, 4096
.set ITABLE, 1
.set DATA0, ITABLE+NINODE/32
.set I_TYPE, 0
.set I_MODE, 2
.set I_UID, 4
.set I_SIZE, 8
.set I_MTIME, 16
.set I_DIRECT, 24
.set NDIRECT, 24
.set I_IND, 120
.set I_DIND, 124
.set I_SIZEOF, 128
.set NLEAF, 64
.set MAXBLK, NDIRECT+1024+NLEAF*1024
.set MAXSIZE, MAXBLK*4096
.set ROOT, 1
.set DENT, 64


.macro CUR reg
    mov current(%rip), \reg
.endm
.macro KLOG fmt:vararg
    STR %rdi, \fmt
    call kprintf
.endm
.macro AUDIT fmt:vararg
    STR %rdi, \fmt
    call audit
.endm
.macro ZERO sym, bytes
    .pushsection .bss
    .balign 16
    .globl \sym
\sym: .skip \bytes
    .popsection
.endm
