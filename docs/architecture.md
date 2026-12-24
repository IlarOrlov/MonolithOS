# Architecture

Monolith is one kernel image that contains all programs, plus a data volume. The kernel is monolithic, runs on one processor core and is not preempted while it works; programs are preempted 100 times a second.

```
sector 0        boot sector and partition table
sector 1-31     loader, with the SHA-256 of the kernel
sector 32-      kernel image: kernel, then /bin
sector 2048-    MonoFS volume
```

## Start

`boot/mbr.s` loads the loader through the BIOS. `boot/stage2.s` collects the memory map, reads the kernel, switches to 64-bit mode and compares the kernel's SHA-256 with the value that was built into the loader. It refuses to start a kernel that differs, and processors without 64-bit mode or no-execute memory.

`kernel/entry.s` then sets up, in this order, descriptor tables, console, memory, protection features, random numbers, clock, PCI, disk, file system, network and interrupts, and starts `/bin/init`. `init` loads the firewall rules, runs `/etc/rc` or the DHCP client, runs the account setup if there are no accounts, and keeps a login prompt on the console.

## Memory

| Address | Content |
|---|---|
| `0000200000000000` + random | memory from `alloc` |
| `0000550000000000` + random | program |
| below `00007ff000000000` - random | stack, 64 KiB |
| `ffff800000000000` | all physical memory, never executable |
| `ffffc00000000000` | kernel stacks, 16 KiB each with a guard page |
| `ffffffff80200000` | kernel: code read-only, constants and data not executable |

The physical page allocator hands out zeroed 4 KiB pages. There is no kernel heap: every kernel object is in a table of fixed size or owns whole pages, so memory does not fragment and the limits are known in advance. The limits are 64 processes, 16 descriptors per process, 256 open files, 128 sockets and 64 MiB of memory per process. Some of each are kept for root: 5 processes, 32 open files, 16 sockets and 2 MiB of memory. So root can always log in and clean up, for example with `kill -u NAME`.

## Processes

`spawn` creates a process from a program file in one step; there is no `fork`. The loader accepts static position-independent ELF files and maps every segment with exactly the rights it asks for. A process inherits its parent's user and capabilities, and can be started with fewer.

Scheduling is round-robin. A process that waits sleeps on the address of the object it waits for, with an optional time limit. When nothing can run the processor halts until the next interrupt.

System calls use `syscall` and `sysret`. The kernel runs with interrupts off, so its data needs no locks. Calls that can take long, such as writing a megabyte to the terminal, let interrupts and other programs in between two steps. `sys_table` in `kernel/file.s` holds the handler of each call and the capability it needs; the dispatcher checks this capability in one place before any handler runs.

A child started with `SP_DEBUG` stops before its first instruction, at every exception and at `^C`, and sleeps in the kernel until its parent lets it go on. The parent reads and changes its registers and memory with the `debug` call. Breakpoints are the business of the debugger, which writes `int3` into the child's copy of the code. The child ends with its debugger.

Kernel code touches user memory only through `copy_from_user` and its relatives. They check the range, open SMAP for the duration of the copy, and turn a page fault into `-EFAULT`.

## Files

MonoFS uses 4 KiB blocks. Block 0 is the superblock, with a copy in the last block. 128 blocks of inodes follow, then data. An inode has 24 direct block numbers, one indirect and one double indirect table. Directories are files with entries of 64 bytes.

There is no journal. Instead, the order of writes makes sure that a crash at any moment leaves something that can be repaired: data first, then block tables, then the inode, then the directory entry. The map of free blocks exists only in memory and is rebuilt at every mount.

Writes reach the drive before the system call returns, and once a second the drive is told to empty its own cache. A power failure can cost what was written in the last second, and since a drive may reorder its cache, a file from that second can contain what its blocks held before.

Every mount checks all metadata (`kernel/mount.s`): sizes, block numbers, blocks used twice, directory entries, and that each file has exactly one name. Damage is repaired, and files without a name go to `/lost+found`. The rest of the kernel can therefore rely on the metadata. A volume whose superblock is beyond repair is left as it is, and the system runs from a RAM disk. Only a volume whose first block is entirely zero is formatted, and only on a disk that has Monolith's own signature and partition type.

The block layer has a write-through cache of 256 blocks and uses bus-master DMA, or programmed I/O if the controller has none. Neighbouring blocks go to the disk in one command. Programs collect what they write to files and pipes, because every write costs a disk access.

## Network

`kernel/net.s` contains the driver for Intel e1000 cards, ARP, IPv4, ICMP, UDP, TCP, the firewall and packet capture. Packets are handled in the interrupt of the network card. DHCP and DNS are programs.

TCP measures the round-trip time, retransmits after three duplicate acknowledgements, and probes closed windows. It starts with 10 segments in flight, grows to 16, halves this number when a segment is lost, and starts again with one after a timeout. Port numbers and initial sequence numbers are chosen as RFC 6056 and RFC 6528 recommend. A listener keeps at most 16 unfinished connections; beyond that it answers with SYN cookies, which take no memory. IP fragments are dropped, and so are TCP segments that arrive out of order; the sender repeats those.

The firewall sees every incoming packet before the protocols do. Replies to connections and requests of this machine pass, then up to 16 rules are tried in order, then the default applies, which is to drop.

## Console

The VGA text screen understands a subset of the ANSI escape sequences (cursor position, erase, colours) and wraps lines the way a VT100 does. The first serial port shows the same text, and both keyboard and serial line work as input. The status bar in the first line belongs to the kernel; programs cannot write to it.

Input waits in a queue of 4 KiB until a program reads it. When more arrives on the serial line, which happens with pasted text, the rest stays in the serial port and the sender has to wait, so nothing is lost. After 5 seconds in which nobody reads, the kernel takes and drops what does not fit, as it might contain a `^C`.

Only foreground programs can read from the terminal and change its mode. A program is in the background if it was started there, if an ancestor was, or if its parent ended without waiting for it. Every login starts a new session, and programs from earlier sessions lose the terminal: what they write is discarded.

## Time and random numbers

Time comes from the processor's cycle counter, measured against the interval timer at boot. The timer interrupt only says that time has passed, so nothing is lost while a long system call runs.

Random numbers come from ChaCha20, whose key is replaced after every request. The key is seeded from RDRAND, where there is one, and from timing jitter, and the timing of interrupts is mixed in all the time.
