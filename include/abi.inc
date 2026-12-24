# Monolith user/kernel ABI.  Number in %rax; args %rdi %rsi %rdx %r10 %r8.
# Result in %rax; negative values are -errno.  %rcx and %r11 are clobbered.

.set SYS_EXIT,      0
.set SYS_READ,      1
.set SYS_WRITE,     2
.set SYS_OPEN,      3
.set SYS_CLOSE,     4
.set SYS_SPAWN,     5
.set SYS_WAIT,      6
.set SYS_GETPID,    7
.set SYS_YIELD,     8
.set SYS_SLEEP,     9
.set SYS_ALLOC,     10
.set SYS_RANDOM,    11
.set SYS_TIME,      12
.set SYS_UPTIME,    13
.set SYS_READDIR,   14
.set SYS_STAT,      15
.set SYS_UNLINK,    16
.set SYS_MKDIR,     17
.set SYS_RENAME,    18
.set SYS_CHDIR,     19
.set SYS_GETCWD,    20
.set SYS_PIPE,      21
.set SYS_KILL,      22
.set SYS_TTYMODE,   23
.set SYS_SETUID,    24
.set SYS_GETUID,    25
.set SYS_PLEDGE,    26
.set SYS_PROCLIST,  27
.set SYS_SYSINFO,   28
.set SYS_KLOG,      29
.set SYS_POWER,     30
.set SYS_PCIINFO,   31
.set SYS_CHMOD,     32
.set SYS_CHOWN,     33
.set SYS_SEEK,      34
.set SYS_SHIELD,    35
.set SYS_UDP_OPEN,  36
.set SYS_SENDTO,    37
.set SYS_RECVFROM,  38
.set SYS_CONNECT,   39
.set SYS_LISTEN,    40
.set SYS_ACCEPT,    41
.set SYS_PING,      42
.set SYS_NETCFG,    43
.set SYS_FW,        44
.set SYS_SNIFF,     45
.set SYS_SHUTDOWN,  46
.set SYS_DEBUG,     47
.set NSYS,          48

.set EPERM, 1
.set ENOENT, 2
.set ESRCH, 3
.set EINTR, 4
.set EIO, 5
.set E2BIG, 7
.set ENOEXEC, 8
.set EBADF, 9
.set ECHILD, 10
.set EAGAIN, 11
.set ENOMEM, 12
.set EACCES, 13
.set EFAULT, 14
.set EBUSY, 16
.set EEXIST, 17
.set ENOTDIR, 20
.set EISDIR, 21
.set EINVAL, 22
.set EMFILE, 24
.set ENOSPC, 28
.set EPIPE, 32
.set ENAMETOOLONG, 36
.set ENOSYS, 38
.set ENOTEMPTY, 39
.set EADDRINUSE, 98
.set ENETDOWN, 100
.set ECONNRESET, 104
.set ETIMEDOUT, 110
.set ECONNREFUSED, 111
.set EHOSTUNREACH, 113

# open() flags (reading is always requested)
.set O_WRITE, 1
.set O_CREATE, 2
.set O_TRUNC, 4
.set O_APPEND, 8
.set O_PRIVATE, 16                      # created files get mode 0600

.set ARG_MAX, 128                       # arguments per program

# spawn() flags
.set SP_BG, 1
.set SP_TRACE, 2
.set SP_QUIET, 8                        # no console message when it faults
.set SP_DEBUG, 16                       # stopped, for debug() by its parent

# debug() operations
.set DB_WAIT, 0                         # until it stops -> exception, DB_BREAK
.set DB_GETREGS, 1
.set DB_SETREGS, 2
.set DB_READ, 3                         # memory
.set DB_WRITE, 4
.set DB_RUN, 5
.set DB_STEP, 6                         # one instruction
.set DB_BREAK, 32                       # ^C
# registers of a stopped process (152 bytes): r15 r14 r13 r12 r11 r10 r9 r8 rbp
# rdi rsi rdx rcx rbx rax rip flags rsp, then the address of a page fault
.set DR_RDI, 72
.set DR_RAX, 112
.set DR_RIP, 120
.set DR_FLAGS, 128
.set DR_RSP, 136
.set DR_ADDR, 144
.set DR_SIZEOF, 152

# Capabilities.  A process can only ever lose them.
.set CAP_READ,  1       # open files for reading, list directories
.set CAP_WRITE, 2       # create, modify, delete files
.set CAP_NET,   4       # sockets, ping
.set CAP_SPAWN, 8       # start programs
.set CAP_ADMIN, 16      # firewall, net config, audit log, power, foreign kill
.set CAP_RAW,   32      # packet capture
.set CAP_ALL,   63

# directory entry / stat record (96 bytes)
.set DE_INO, 0          # u32
.set DE_TYPE, 4         # u16
.set DE_MODE, 6         # u16
.set DE_UID, 8          # u32
.set DE_SIZE, 16        # u64
.set DE_MTIME, 24       # u64
.set DE_NAME, 32        # 60 bytes, NUL terminated
.set DE_SIZEOF, 96
.set T_FILE, 1
.set T_DIR, 2

# proclist record (72 bytes)
.set PI_PID, 0          # u32
.set PI_PPID, 4
.set PI_UID, 8
.set PI_STATE, 12       # 1 runnable 2 sleeping 3 zombie
.set PI_CAPS, 16
.set PI_PAGES, 20
.set PI_TICKS, 24       # u64
.set PI_NAME, 32        # 32 bytes
.set PI_SIZEOF, 72

# sysinfo record (160 bytes)
.set SI_MEMTOTAL, 0     # pages
.set SI_MEMFREE, 8
.set SI_TASKS, 16
.set SI_UPMS, 24
.set SI_IDLE, 32        # idle ticks
.set SI_FSTOTAL, 40     # blocks
.set SI_FSFREE, 48
.set SI_FLAGS, 56       # SF_*
.set SI_CPU, 64         # 48-byte brand
.set SI_SWITCHES, 112
.set SI_SYSCALLS, 120
.set SI_SIZEOF, 128
.set SF_NX, 1
.set SF_SMEP, 2
.set SF_SMAP, 4
.set SF_UMIP, 8
.set SF_RDRAND, 16
.set SF_DISK, 32
.set SF_NET, 64

# netcfg record (32 bytes)
.set NC_IP, 0
.set NC_MASK, 4
.set NC_GW, 8
.set NC_DNS, 12
.set NC_MAC, 16         # 6 bytes
.set NC_UP, 22          # u8
.set NC_GEN, 23         # u8, counts changes of the settings
.set NC_RX, 24          # u32
.set NC_TX, 28          # u32

# firewall ops: 0 get status, 1 set policy, 2 append rule, 3 flush, 4 get rule
# rule (16 bytes)
.set FR_ACTION, 0       # u8 1 allow 2 deny
.set FR_PROTO, 1        # u8 0 any, else IP protocol
.set FR_PORT, 2         # u16 host order, 0 any
.set FR_IP, 4           # u32 network order
.set FR_MASK, 8         # u32 network order
.set FR_HITS, 12        # u32
.set FR_SIZEOF, 16
