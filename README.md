# Monolith

A complete operating system for 64-bit PCs, written entirely in x86-64 assembly (AT&T syntax): boot loader, kernel, file system, network stack, shell and 65 programs. No C, no libraries, no code from elsewhere.

It is built for security work and low-level development. You can write, assemble, debug, trace and sandbox programs on the machine itself, and `sectest` attacks the running system to show that its defences hold.

![mono, a program assembled on the machine, a sandbox and sectest](docs/overview.png)

## Try it

You need GNU binutils, make and QEMU. On Debian or Ubuntu:

```
sudo apt install binutils make qemu-system-x86
git clone https://github.com/IlarOrlov/MonolithOS.git
cd MonolithOS
make -j8 run
```

The first boot asks for a root password and creates your account. After that:

```
help                                     what there is; "help NAME" explains a command
asm -e > hello.s; asm hello.s; ./hello   write and run a program
sectest                                  attack the system
su                                       become root, for example for fw and audit
power off                                switch off
```

`make run-serial` uses the terminal instead of a window (leave QEMU with `Ctrl-A X`). Files are kept in `build/monolith.img`. Rebuilding replaces the system and leaves them alone; `make clean` deletes them.

## What it does

**Security.** No memory is ever writable and executable. Programs, stacks and heaps get random addresses, and there are guard pages around them. The kernel uses NX, SMEP, SMAP and UMIP where the processor has them. Every process has a set of capabilities that it can only lose. The firewall drops what you did not ask for. `/bin` is part of the kernel image, whose SHA-256 the loader checks at every boot.

**Tools for security work.** `fw` firewall, `scan` port scanner, `sniff` packet capture, `audit` security log with port scan detection, `fim` file integrity monitor, `vault` encrypted files, `sandbox`, `entropy`, `wipe`, `strings`, `hexdump`, `sha256`.

**Tools for development.** `asm` assembler for the syntax the system itself is written in, `dis` disassembler, `dbg` debugger with breakpoints and watched variables, `trace` for system calls, `elf` inspector, `edit` full-screen editor with highlighting that builds and runs what you write, `diff`, `find`, `calc`, `bench`, and a shell with pipes, variables, conditions and loops.

**Network.** Its own TCP/IP: DHCP, DNS, ping, TCP with SYN cookies and congestion control, an HTTP client (`fetch`), a web server (`httpd`) and `nc`.

**Small and quick.** The kernel image with all 65 programs is about 400 KiB. In QEMU, with the processor emulated in software, the login prompt appears 0.4 seconds after switching on, and a running system with a shell uses 1.2 MB of memory.

![The editor](docs/editor.png)

## Documentation

- [User guide](docs/guide.md): first steps, shell, files, network, security tools
- [Programming](docs/programming.md): writing programs, system calls, records
- [Architecture](docs/architecture.md): how the system works inside
- [Security](docs/security.md): what is protected, how, and what is not

## Tests

```
make test                          everything, about a minute on 8 cores (needs python3)
python3 tests/run.py -l            list the tests
python3 tests/run.py shell fetch   only tests whose name contains one of these
```

The tests boot the real image and use it as a person, a network peer or an attacker would. They cut the power during writes, damage volumes at random, drop 20 % of the packets, send hundreds of thousands of broken frames, and compare the assembler and disassembler with GNU `as` byte by byte.

## Limits

Monolith is made for virtual machines and has only been tested in QEMU.

- It starts through a BIOS, not UEFI, and uses one processor core.
- It drives IDE disks, Intel e1000 network cards, PS/2 keyboards, VGA text and the first serial port. There is no USB, no sound and no graphics mode.
- Volumes hold up to 4096 files. There are no floating point or SSE registers in programs.
- There is no TLS: `fetch` speaks plain HTTP. TCP does not keep segments that arrive out of order, so lossy lines are slower than they need to be.
- It cannot run Linux programs.

[Security](docs/security.md#what-is-not-protected) lists what the protection does not cover.

## Layout

```
boot/       boot sector and loader
kernel/     kernel
common/     SHA-256, ChaCha20, strings and formatting, shared by all parts
include/    macros, system call numbers and records
user/lib/   library for programs
user/bin/   programs, one file each
tests/      test suite
```

## License

[MIT](LICENSE)
