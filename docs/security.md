# Security

What Monolith defends against: programs that try to take over the kernel or other users' data, users who try to become root, and hosts on the network that send whatever they like. `sectest` tries 49 things on the running system and reports each one, and `make test` runs it as a user, as root and on a processor without the newer features.

## Memory

- No page is writable and executable, in programs or in the running kernel. The program loader rejects files that ask for it, and there is no system call that changes the rights of memory.
- Program, stack and allocated memory each get their own random address, with 28 random bits for program and heap and 24 for the stack. Guard pages follow allocations and end the stacks of programs and of the kernel.
- With SMEP and SMAP the processor itself stops the kernel from running or accidentally reading user memory. UMIP hides the addresses of kernel tables.
- Programs cannot read the cycle counter, which many timing attacks need.
- Memory is zeroed before a program gets it. There is no x87 or SSE state that could leak from one process to another.

## Rights

Every process has six capabilities: `read` and `write` files, `net`, `spawn`, `admin`, `raw` (packet capture). `ps` shows them. A process can give them up and never gets them back, and its children cannot have more than it has. This also holds for set-uid programs: in a sandbox `su` gains nothing.

A debugger could be a way around all this, so it works only on its own children, only on those started for it, and only while they have no right that the debugger lacks. Set-uid programs run without root's rights under `dbg` and `trace`, and a program that may be run but not read cannot be debugged. The kernel accepts neither registers that point outside of user memory nor flags that belong to the system.

The system uses this itself. `httpd` gives up root after opening its port, and each request runs in a process that can only read files.

A process without the right for a system call gets an error, and the attempt is recorded in the audit log, up to five times per process.

## Files and programs

`/bin` is part of the kernel image. Nobody can change it while the system runs, not even root, and there is no writable directory in which the shell looks for commands. The loader checks the image with SHA-256 before it starts.

Files have an owner and rights for the owner and everybody else. In every directory, files can be removed only by their owner, the owner of the directory and root. File names cannot contain control characters, which could fake output on a terminal.

`fim` records hashes of files under a password, so an intruder cannot adjust the record without being noticed.

## Accounts

Passwords are stored as PBKDF2-HMAC-SHA256 with a random salt of 16 bytes. The number of rounds is chosen to take about half a second on the machine, at least 100000 and at most 2000000. At the login prompt every name costs the same time, so nobody can find out which accounts exist. Each failure doubles the wait, up to 16 seconds. The audit log does not record unknown names, since these are often passwords typed at the wrong moment.

## Terminal

A program that one user leaves behind cannot listen when the next one types a password, and cannot write to that user's screen either. Echo is switched off before a password prompt appears, so nothing typed after it is ever shown.

Within one login, programs of the same user are not protected from each other. Someone who runs an untrusted program outside a sandbox should not type the root password into `su` afterwards.

## Network

- The firewall drops everything that was not asked for.
- Ten closed ports in three seconds from one address are reported as a port scan.
- SYN cookies keep listeners reachable during a SYN flood.
- Sequence numbers, ports and DNS query numbers are unpredictable.
- Every length in a packet is checked before it is used. The test suite sends hundreds of thousands of damaged frames.

## Cryptography

`vault` encrypts with ChaCha20 and authenticates with HMAC-SHA256, using keys from PBKDF2 with 100000 rounds. The tag is checked before anything is decrypted. SHA-256, HMAC and ChaCha20 are checked against published test vectors by `sectest`, and the tests decrypt a vault file with an independent implementation in Python.

The code is new and has not been audited by anybody else. Do not trust it with secrets that matter.

## What is not protected

- **Someone with access to the disk or the image.** The volume is not encrypted, apart from what you put into `vault`. The boot check finds a damaged kernel, but someone who can write to the disk can replace the loader together with the kernel. There is no Secure Boot.
- **Processor flaws.** There are no countermeasures against Meltdown, Spectre and similar attacks beyond taking away the cycle counter. The kernel is mapped, though not accessible, while programs run.
- **Kernel addresses.** The kernel itself is always loaded at the same address.
- **Data on the wire.** There is no TLS. `fetch`, `nc` and `httpd` send everything readable.
- **The audit log after a restart.** It is kept in memory only, and holds the last 16 KiB, so somebody who causes many entries can push out older ones.
- **Root.** Root can read every file, capture packets, change the firewall and switch the machine off. It cannot change `/bin` or get into the kernel.
- **Overload.** One user can still use most of the processor time and fill the volume. Root can always log in and stop this: `kill -u NAME` ends everything a user has running.
