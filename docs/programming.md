# Programming

There are two ways to write programs for Monolith: on the machine with `asm`, or in this repository with GNU `as`, which makes them part of `/bin`.

## On the machine

```asm
    .text
_start:                         # argument count in %rdi, array in %rsi
    mov $1, %edi                # descriptor: 0 input, 1 output, 2 errors
    lea hello(%rip), %rsi
    mov $hello_len, %edx
    mov $SYS_WRITE, %eax
    syscall
    xor %edi, %edi
    mov $SYS_EXIT, %eax
    syscall
    .rodata
hello:
    .ascii "Hello\n"
    .set hello_len, . - hello
```

`asm hello.s` turns this into the program `hello`. What to know:

- Programs are loaded at a random address. Refer to data with `NAME(%rip)`; an absolute address is an error.
- Sections are `.text`, `.rodata`, `.data` and `.bss`. Code cannot be written to and data cannot be executed.
- The names `SYS_*`, `O_*`, `CAP_*`, `SP_*` and `DB_*` are built in.
- Labels are kept in the program for `dis` and `dbg`. Those that start with `.L` are left out, and with `asm -s` all of them are.
- There are no x87, SSE or AVX registers. Using them ends the program.
- `rdtsc` is not available either; use `SYS_UPTIME`.
- The stack is 64 KiB. Larger memory comes from `.bss` or `SYS_ALLOC`, up to 64 MiB per process.

`asm` covers the general-purpose instructions of x86-64 and the usual directives. The test suite compares its output with GNU `as` byte by byte.

## Finding mistakes

This program should add up three numbers to 42, but ends with status 43:

```asm
_start: lea table(%rip), %rsi
    mov $count, %ecx
next: add (%rsi), %edi
    add $4, %rsi
    dec %ecx
    jnz next
    mov $SYS_EXIT, %eax
    syscall
    .rodata
table: .long 10, 20, 12
    .set count, (. - table) / 4
```

`dbg` starts it and stops before the first instruction. It shows the instruction that comes next, and which registers have changed since the last stop:

```
$ dbg ./sum
./sum is loaded at 0x555a570f8000; h lists the commands
      b0  _start            lea 0x1019(%rip), %rsi    # table
dbg> b next
breakpoint 1 at next
dbg> c
breakpoint 1
rcx 0x0 -> 0x3   rsi 0x7fe0d3ed5800 -> 0x555a570f9110
      bc  next              add (%rsi), %edi
dbg> c
breakpoint 1
rcx 0x3 -> 0x2   rsi 0x555a570f9110 -> 0x555a570f9114   rdi 0x1 -> 0xb
      bc  next              add (%rsi), %edi
```

`%rdi` was 1 before the first number was added: it held the argument count.

| Command | |
|---|---|
| `s`, `n` | one instruction; `n` runs a called function to its end |
| `f` | run until this function returns |
| `b LABEL`, `d 1`, `c` | set a breakpoint, delete it, run on. `^C` stops a program that does not come to an end |
| `w LABEL` | run until the 8 bytes there change, and show what changed them |
| `r`, `p rax+8`, `k` | registers, a value, the top of the stack |
| `x LABEL`, `u LABEL` | memory, instructions |
| `set rax 5` | change a register or memory |

`h` lists the rest. Addresses count from the start of the program, as `dis` and `asm -l` show them. Program and debugger share the terminal, so programs that fill the screen, such as `edit`, are hard to follow. `trace` shows the system calls only.

## In this repository

A file `user/bin/NAME.s` becomes `/bin/NAME`; the Makefile finds it by itself. The start-up code calls `main` with the argument count in `%rdi` and the array in `%rsi`, and its result in `%eax` is the exit status.

```asm
# greet [NAME]
.include "user.inc"

FN main
    STR %rax, "world"
    cmp $2, %rdi
    jb 1f
    mov 8(%rsi), %rax
1:  mov %rax, %rsi
    PRINTF "Hello, %s!\n"
    xor %eax, %eax
    ret
```

`FN` opens a function in its own section, so unused library functions are not linked. Do not let one `FN` function run into the next, as they need not be neighbours in memory. `STR` loads the address of a string, `BSS NAME, SIZE` reserves memory, `SYS NAME` makes a system call.

Library functions follow the System V convention: arguments in `%rdi %rsi %rdx %rcx %r8 %r9`, and `%rbx %rbp %r12`-`%r15` are preserved. They are in `user/lib` and `common`, each with a comment that gives its arguments and result.

What `print`, `printf` and `out` write to a file or a pipe is collected, and written before the next system call that may wait or that others can notice. So make system calls with `SYS`, not with a bare `syscall`.

`printf` knows `%s %c %d %u %x`, `%i` for an IPv4 address and `%%`, with `-`, `0` and a width. Numbers are 64 bits wide. It takes up to five values.

A program that runs with root rights must be listed in `SUID` in the Makefile and has to check the real user itself. Add new programs to `user/bin/help.s`; a test compares the two.

## System calls

The number goes in `%rax`, arguments in `%rdi %rsi %rdx %r10 %r8`. The result is in `%rax`; negative values are error numbers. `%rcx` and `%r11` are overwritten, all other registers are kept. `include/abi.inc` has every number, flag and record.

The third column names the capability that the call needs.

| Nr | Call | Needs | Result and remarks |
|---:|---|---|---|
| 0 | `exit(status)` | | |
| 1 | `read(fd, buf, len)` | | bytes, 0 at the end; at most 1 MiB per call |
| 2 | `write(fd, buf, len)` | | bytes; at most 1 MiB per call. Writing 0 bytes to a file sets its time |
| 3 | `open(path, flags)` | read | descriptor. `O_WRITE` 1, `O_CREATE` 2, `O_TRUNC` 4, `O_APPEND` 8, `O_PRIVATE` 16 (mode 600). Writing also needs *write* |
| 4 | `close(fd)` | | |
| 5 | `spawn(path, argv, fds, flags, caps)` | spawn | process number. `fds`: three descriptors for the child, -1 for none, or 0 to inherit. Flags: `SP_BG` 1, `SP_TRACE` 2, `SP_QUIET` 8 (no message when it crashes), `SP_DEBUG` 16 (stopped, for `debug`) |
| 6 | `wait(pid, status, nohang)` | | process number; `pid` -1 waits for any child |
| 7 | `getpid()` | | |
| 8 | `yield()` | | |
| 9 | `sleep(ms)` | | |
| 10 | `alloc(bytes)` | | address of zeroed memory |
| 11 | `random(buf, len)` | | up to 64 KiB |
| 12 | `time()` | | seconds since 1970 |
| 13 | `uptime()` | | milliseconds since boot |
| 14 | `readdir(path, index, record)` | read | next index, 0 at the end; start with 0 |
| 15 | `stat(path, record)` | read | |
| 16 | `unlink(path)` | write | files and empty directories |
| 17 | `mkdir(path)` | write | |
| 18 | `rename(old, new)` | write | |
| 19 | `chdir(path)` | read | |
| 20 | `getcwd(buf, len)` | | |
| 21 | `pipe(fds)` | | two 32-bit descriptors: read end, write end |
| 22 | `kill(pid)` | | own processes that have no capability the caller lacks; root with *admin*: all but process 1 |
| 23 | `ttymode(op, fd)` | | 0 lines, 1 single keys, 2 is `fd` a terminal?, 3 was `^C` pressed?, 4 single keys, forgetting what was typed so far. 5 is for `login`. All but 2 fail in the background |
| 24 | `setuid(uid)` | | root only, cannot be undone |
| 25 | `getuid()` | | real user, effective user in the upper 32 bits |
| 26 | `pledge(caps)` | | keeps only these capabilities; returns what is left |
| 27 | `proclist(index, record)` | | next index, 0 at the end |
| 28 | `sysinfo(record)` | | |
| 29 | `klog(kind, buf, len, offset)` | | 0 kernel log, 1 audit log (*admin*), 2 add a line to the audit log |
| 30 | `power(op)` | admin | 0 off, 1 restart |
| 31 | `pciinfo(index, record)` | | four 32-bit values |
| 32 | `chmod(path, mode)` | write | |
| 33 | `chown(path, uid)` | write | root only |
| 34 | `seek(fd, position)` | | |
| 35 | `shield(on)` | | ignore `^C` |
| 36 | `udp_open(port)` | net | descriptor; 0 picks a port |
| 37 | `sendto(fd, buf, len, ip, port)` | net | |
| 38 | `recvfrom(fd, buf, len, ms, from)` | net | bytes; `from` gets address and port |
| 39 | `connect(ip, port, ms)` | net | descriptor for `read` and `write` |
| 40 | `listen(port)` | net | descriptor; ports below 1024 are for root |
| 41 | `accept(fd, from, ms)` | net | descriptor |
| 42 | `ping(ip, ms)` | net | microseconds |
| 43 | `netcfg(set, record)` | | setting needs *admin* |
| 44 | `fw(op, argument)` | admin | 0 status, 1 policy, 2 add rule, 3 delete all, 4 read rule |
| 45 | `sniff(buf, len, ms)` | raw | one packet |
| 46 | `shutdown(fd)` | | no more data from this side of a TCP connection |
| 47 | `debug(op, pid, address, buf, len)` | spawn, write | for a child started with `SP_DEBUG`. 0 wait until it stops, 1 get registers, 2 set them, 3 read memory, 4 write memory, 5 run, 6 run one instruction |

`debug` with operation 0 returns why the child stopped: the number of the exception (1 after a single instruction, 3 for `int3`, 14 for a page fault) or 32 for `^C`. When the child has ended it returns -3, and `wait` gives the exit status.

IP addresses are in network byte order, ports are plain numbers. Exit status 137 means that the process was killed, 128 plus the exception number that it crashed.

## Program files

A program is a static, position-independent ELF64 file for x86-64. The kernel accepts at most 12 program headers within the first 1024 bytes, no segment that is writable and executable, and nothing that needs relocation. `elf FILE` shows whether a file qualifies.
