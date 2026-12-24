# help - the manual
#   help           commands by subject
#   help -l        one line about each
#   help NAME      details; a word that is no command is searched for
.include "user.inc"

BSS wordlen, 8

FN main
    ENTER
    lea 8(%rsi), %rbx
    mov (%rbx), %rbp
    test %rbp, %rbp
    jz overview
    mov %rbp, %rdi
    STR %rsi, "-l"
    call streq
    je all
    lea manual(%rip), %r12
1:  cmpb $0, (%r12)
    je 5f
    cmpb $'=', (%r12)
    jne 2f
    call next
    jmp 1b
2:  mov %rbp, %rdi
    mov %r12, %rsi
    call streq
    mov %r12, %r13
    call next
    mov %r12, %r14
    call next
    mov %r12, %r15
    call next
    jne 1b
    mov %r13, %rsi
    mov %r14, %rdx
    PRINTF "%s - %s\n"
    cmpb $0, (%r15)
    je 9f
    mov $10, %edi
    call putc
    mov %r15, %rdi
    call print
    jmp 9f
5:  xor %ebx, %ebx                      # no such entry: search
    lea manual(%rip), %r12
    mov %rbp, %rdi
    call strlen
    mov %rax, wordlen(%rip)
6:  cmpb $0, (%r12)
    je 8f
    cmpb $'=', (%r12)
    jne 7f
    call next
    jmp 6b
7:  mov %r12, %r13
    call next
    mov %r12, %r14
    call next
    call next
    mov %r14, %rdi
    call contains
    jne 6b
    inc %ebx
    mov %r13, %rsi
    mov %r14, %rdx
    PRINTF "%-10s %s\n"
    jmp 6b
8:  test %ebx, %ebx
    jnz 9f
    mov %rbp, %rsi
    DIE "help: nothing about %s\n"
9:  xor %eax, %eax
    LEAVE
    ret

next:                                   # r12 -> the string after this one;
    mov (%r12), %al                     # keeps the flags
    lea 1(%r12), %r12
    movzbl %al, %ecx
    jrcxz 1f
    jmp next
1:  ret

contains:                               # rdi text, rbp word -> ZF, any case
    push %rbx
    mov %rdi, %rbx
1:  cmpb $0, (%rbx)
    je 8f
    xor %ecx, %ecx
2:  cmp wordlen(%rip), %rcx
    je 9f
    mov (%rbx,%rcx), %al
    mov (%rbp,%rcx), %dl
    or $0x20, %al
    or $0x20, %dl
    inc %rcx
    cmp %al, %dl
    je 2b
    inc %rbx
    jmp 1b
8:  or $1, %al                          # clears ZF
9:  pop %rbx
    ret

overview:
    PRINT "\"help NAME\" explains a command, \"help -l\" lists them all, \"help WORD\" searches.\n"
    lea manual(%rip), %r12
1:  cmpb $0, (%r12)
    je 5f
    cmpb $'=', (%r12)
    jne 2f
    lea 1(%r12), %rsi                   # subject
    PRINTF "\n%-12s"
    mov $12, %ebp                       # column
    call next
    jmp 1b
2:  mov %r12, %rdi
    call strlen
    mov %rax, %r14
    lea 1(%rbp,%r14), %r13
    cmp $78, %r13
    jbe 3f
    PRINT "\n            "
    lea 13(%r14), %r13
3:  mov %r13, %rbp
    mov %r12, %rsi
    PRINTF "%s "
    call next
    call next
    call next
    jmp 1b
5:  PRINT "\n\nKeys        Tab completes, Up and Down recall commands, ^C stops a program,\n            ^D ends input.  Long output: COMMAND | more\n"
    xor %eax, %eax
    LEAVE
    ret

all:
    lea manual(%rip), %r12
1:  cmpb $0, (%r12)
    je 5f
    cmpb $'=', (%r12)
    jne 2f
    lea 1(%r12), %rsi
    PRINTF "\n%s\n"
    call next
    jmp 1b
2:  mov %r12, %rsi
    call next
    mov %r12, %rdx
    PRINTF "  %-10s %s\n"
    call next
    call next
    jmp 1b
5:  xor %eax, %eax
    LEAVE
    ret

.section .rodata
manual:                                 # =SUBJECT, or name, summary, details
.asciz "=Files"
.asciz "ls", "list directories", "ls [-l] [-a] [PATH...]\n  -l  permissions, owner, size, time     -a  names that start with a dot\n"
.asciz "cat", "print files", "cat [FILE...]\n"
.asciz "more", "read text page by page", "more [FILE...]        or  COMMAND | more\n  space next page, b back, arrows one line, g start, G end, /TEXT find,\n  n find again, q quit\n"
.asciz "edit", "full-screen text editor", "edit FILE\n  ^S save        ^Q quit         ^Z undo\n  ^F find        ^N next match   ^G go to line\n  ^K cut line    ^U paste        ^A ^E start and end of line\n  ^B build the .s file, the cursor jumps to the first error\n  ^R build it and run it (other files run as shell scripts)\n"
.asciz "cp", "copy a file", "cp SOURCE DEST\n"
.asciz "mv", "rename or move a file", "mv SOURCE DEST\n"
.asciz "rm", "delete files", "rm [-r] PATH...\n  -r  directories with everything in them\nSee also: wipe\n"
.asciz "wipe", "overwrite files with random data, then delete them", "wipe FILE...\nThe blocks are overwritten where they are.  An SSD or a virtual disk may keep\ncopies of its own.\n"
.asciz "touch", "create empty files, or set their time to now", "touch FILE...\n"
.asciz "mkdir", "create directories", "mkdir [-p] DIR...\n  -p  parents too, and no complaint when it exists\n"
.asciz "pwd", "print the current directory", ""
.asciz "find", "search for files", "find [PATH...] [TEST...]\n  -name PATTERN    with * for any text and ? for any character, in quotes\n  -type f or d     -user NAME     -newer FILE\n  -size +10k       larger; -10k smaller, 10k exactly.  c bytes, k KiB, M MiB\n  -perm 600        these permissions; -perm -002 at least this one\nAll of them must be true; ! turns the next one around.\nWhat everybody may change:  find / -type f -perm -002\n"
.asciz "chmod", "change permissions", "chmod MODE PATH...\n  MODE is octal, for example 644, 755 or 600.  The first digit is the owner,\n  the last everybody else; the middle one is ignored, there are no groups.\n"
.asciz "chown", "give a file to another user", "chown USER PATH...     (root)\n"
.asciz "head", "print the first lines", "head [-n LINES | -c BYTES] [FILE]\n"
.asciz "tail", "print the last lines", "tail [-n LINES | -c BYTES] [FILE]\n"
.asciz "wc", "count lines, words and bytes", "wc [-lwc] [FILE...]    all three without an option, and a total for several\n"
.asciz "diff", "show how two files differ", "diff FILE1 FILE2\n  - lines are only in the first file, + lines only in the second.\nExit status 0 when they are equal, 1 when they differ.\n"
.asciz "tee", "write the input to files and to the output", "COMMAND | tee [-a] FILE...\n  -a  add to the end of the files\n"
.asciz "sort", "sort lines", "sort [-r] [-n] [-u] [FILE]\n  -r reverse   -n by number   -u drop repeated lines\n"
.asciz "grep", "find lines that match a pattern", "grep [-i] [-v] [-n] [-c] PATTERN [FILE...]\n  -i any case   -v lines that do not match   -n line numbers   -c only count\n  In a pattern ^ is the start and $ the end of a line, . any character,\n  [a-z] one of these, [^a-z] any other, x* any number of x, \\. a dot.\n"

.asciz "=System"
.asciz "mono", "overview of the machine and its protection", ""
.asciz "ps", "list processes", "CAPS shows what a process may still do:\n  r read files   w write files   n network   s start programs\n  a administration   x capture packets\n"
.asciz "kill", "stop processes", "kill PID...\nkill -u NAME    everything a user has running\n"
.asciz "uptime", "time since boot and processor load", ""
.asciz "date", "time and date (UTC)", "date [-s]\n  -s  seconds since 1970\n"
.asciz "sleep", "wait", "sleep SECONDS\n"
.asciz "dmesg", "kernel messages", ""
.asciz "lspci", "list PCI devices", ""
.asciz "echo", "print words", "echo [-n] WORDS...\n"
.asciz "clear", "clear the screen", ""
.asciz "power", "switch off or restart", "power off | reboot\nAlso: poweroff, reboot, halt\n"
.asciz "help", "this manual", "help [-l | NAME | WORD]\n"

.asciz "=Accounts"
.asciz "user", "manage accounts and passwords", "user list                accounts\nuser whoami              who am I?\nuser passwd [NAME]       change a password (somebody else's: root)\nuser add NAME            (root)\nuser del NAME            (root)\n"
.asciz "su", "become another user", "su [NAME]\nAsks for that user's password; without a name it is root.  \"exit\" returns.\n"

.asciz "=Network"
.asciz "net", "network settings", "net                                show them\nnet dhcp                           get an address and keep it renewed (root)\nnet set IP/PREFIX [GATEWAY [DNS]]  by hand (root)\nnet down                           give up the address (root)\n"
.asciz "ping", "is a host there?", "ping [-c COUNT] HOST\n"
.asciz "dns", "look up names", "dns NAME...\n"
.asciz "fetch", "download over HTTP", "fetch [-i] [-o FILE] URL\n  -i  also show the reply headers\nRedirections are followed.  There is no TLS: https addresses do not work.\n"
.asciz "nc", "raw TCP connections", "nc HOST PORT      connect the terminal, or a pipe, to a port\nnc -l PORT        wait for one connection (allow the port with fw)\n"
.asciz "httpd", "web server for static files", "httpd [-p PORT] [DIR]     (root for ports below 1024)\nServes /srv on port 80.  After opening the port it gives up root, and every\nrequest runs in a process that can only read files.  Allow visitors with\n  fw allow tcp 80\nThe log goes to the output:  httpd >> /srv.log &\n"

.asciz "=Security"
.asciz "fw", "firewall", "fw                                        show rules and counters\nfw allow|deny tcp|udp|icmp|any [PORT] [from IP[/PREFIX]]\nfw policy drop|accept                     what happens without a rule\nfw flush                                  delete all rules\nfw save | load                            /etc/fw.rules, loaded at boot\nThe first rule that matches decides.  Replies to our own connections always\npass, everything else is dropped by default.\n"
.asciz "scan", "find open TCP ports", "scan [-b] HOST [PORTS]\n  PORTS  22,80,8000-8100; without it the common ones\n  -b     ask open ports to identify themselves\nOnly scan machines you are allowed to test.\n"
.asciz "sniff", "watch network packets", "sniff [-x] [-c COUNT] [tcp|udp|icmp|arp] [port N] [host IP]     (root)\n  -x  contents as well\n"
.asciz "audit", "security log", "Logins, su, denied system calls, crashed programs, firewall drops and port\nscans, newest last.  (root)\n"
.asciz "fim", "notice files that were changed", "fim init [-f RECORD] PATH...    record hashes, permissions and owners\nfim check [-f RECORD]           compare with the record\nThe record is protected by a password; whoever changes a file cannot adjust\nthe record to match.\n"
.asciz "vault", "encrypt files with a password", "vault seal [-w] FILE [OUT]    to FILE.vault; -w wipes the original\nvault open FILE [OUT]\nvault show FILE               to the screen only\nChaCha20 and HMAC-SHA256, keys from PBKDF2 with 100000 rounds.  There is no way\nback without the password.\n"
.asciz "sandbox", "run a program with fewer rights", "sandbox [-c CAPS] COMMAND [ARGS...]\n  CAPS  any of read,write,net,spawn,admin,raw or none; default: read\nThe limits also hold for everything the program starts.\n"
.asciz "sectest", "attack this system and check its defences", "Runs more than forty attacks, each in a process of its own.\n"
.asciz "sha256", "SHA-256 checksums", "sha256 [FILE...]\nsha256 -c LIST     verify a list made by the first form\n"
.asciz "entropy", "does a file look encrypted?", "entropy FILE...\nBits of information per byte; encrypted or packed data comes close to 8.\n"
.asciz "rand", "random numbers and passwords", "rand [N]           N random bytes in hexadecimal\nrand -p [N]        a password of N characters\n"

.asciz "=Development"
.asciz "asm", "assembler (AT&T syntax)", "asm [-l] [-s] [-o OUT] FILE.s\n  -l  also list addresses and machine code\n  -s  leave out the names of labels, which dbg and dis would show\nasm -e > hello.s     an example to start from\nThe result is a program: ./hello.  See also: help syscalls, help programs\n"
.asciz "dis", "disassembler", "dis FILE [START [END]]\nPrograms, or raw machine code from any other file.  Shows labels, the strings\nthat are referred to and the names of system calls.\n"
.asciz "trace", "show the system calls of a program", "trace COMMAND [ARGS...]\nThe calls go to the error output:  trace ls 2> calls\n                                   trace ls 2>&1 | grep open\n"
.asciz "dbg", "run a program step by step", "dbg PROGRAM [ARGS...]\nStops before the first instruction.  The most important commands:\n  s  one instruction          n  the same, but over a called function\n  b LABEL  set a breakpoint   c  run on            r  registers\n  x LABEL  show memory        u  show instructions\n  h  all commands             q  leave\nPrograms made by asm have labels.  See also: trace, dis\n"
.asciz "elf", "inspect programs", "elf FILE...\nSegments, and whether the usual protections are present.\n"
.asciz "hexdump", "show bytes", "hexdump [-s OFFSET] [-n LENGTH] [FILE]\n"
.asciz "strings", "find text in binary files", "strings [-n MIN] [FILE]\n"
.asciz "calc", "calculator for programmers", "calc [EXPRESSION]\n  + - * / %   << >> & | ^ ~   ( )   0x1f 0b101 'c' 4K 2M 1G   _ last result\nQuote * < > | & on the command line, or start calc alone.\nInto a pipe or $(...) it prints the decimal result only.\n"
.asciz "bench", "measure the speed of this machine", ""
.asciz "seq", "count", "seq [FIRST [STEP]] LAST\nFor example: for I in $(seq 5); echo $I; end\n"
.asciz "sh", "the shell", "sh [-c COMMAND | SCRIPT [ARGS...]]\nSee: help shell\n"

.asciz "=Shell"
.asciz "cd", "change the directory", "cd [DIR]\nWithout DIR: home.  \"cd -\" goes back.\n"
.asciz "exit", "leave the shell", "exit [STATUS]\n"
.asciz "history", "commands typed so far", ""
.asciz "set", "show the shell variables", "set               show all\nNAME=value        assign\nunset NAME        remove\n"
.asciz "source", "run a script in this shell", "source FILE\n. FILE\n"
.asciz "test", "check a condition", "[ TEXT ]                 not empty\n[ A = B ]  [ A != B ]    text\n[ N -eq M ]              numbers; also -ne -lt -le -gt -ge\n[ -e PATH ]              exists; -f file, -d directory, -s not empty\n[ ! ... ]                the opposite\nFor example: if [ -f notes ]; cat notes; end\n"
.asciz "wait", "wait for background programs", ""

.asciz "=Topics"
.asciz "shell", "the command language", "words       'as it is'   \"with $NAME\"   \\x   * and ? match file names   ~ home\nvariables   NAME=value   $NAME ${NAME}   $? last status   $1..$9 $# arguments\noutput      $(command) becomes one word per line, \"$(command)\" a single one\npipes       a | b     < input   > output   >> append   2> errors   2>&1\nlists       a ; b     a && b     a || b     ! a     a &   in the background\nconditions  [ A = B ]   [ N -lt M ]   [ -f FILE ]      see: help test\nblocks      if COMMAND; ...; else; ...; end\n            while COMMAND; ...; end\n            for NAME in WORDS; ...; end\n            a new line does the same as each \";\"\ntiming      time COMMAND\ncomments    # to the end of the line\nstart-up    /etc/rc runs at boot instead of the DHCP client, when root owns it\n"
.asciz "security", "what protects this system", "No memory is ever writable and executable.  Programs get random addresses, guard\npages around stack and heap, and no access to the cycle counter.\nEvery process has capabilities (see ps) that it can only lose; /bin is part of\nthe kernel image, whose SHA-256 the loader checks, and nobody can change it.\nPasswords are stored as salted PBKDF2-HMAC-SHA256.  The firewall drops whatever\nyou did not ask for.  \"sectest\" checks all of this on your machine.\n"
.asciz "programs", "how to write a program", "  .text\n  _start:                     # argument count in %rdi, array in %rsi\n      mov $1, %edi            # descriptor: 0 input, 1 output, 2 errors\n      lea hello(%rip), %rsi   # always %rip-relative: programs move\n      mov $hello_len, %edx\n      mov $SYS_WRITE, %eax\n      syscall                 # result in %rax, negative: error number\n      xor %edi, %edi\n      mov $SYS_EXIT, %eax\n      syscall\n  .rodata\n  hello: .ascii \"Hello\\n\"\n  .set hello_len, . - hello\nSections: .text .rodata .data .bss.  Names that start\nwith SYS_, O_, CAP_, SP_ or DB_ are built in.  dbg runs a program step by step.\nSystem calls change %rcx and %r11 only.  There is no SSE and no x87.\n"
.asciz "syscalls", "system calls: arguments in rdi rsi rdx r10 r8", "0 exit(status)                      24 setuid(uid)\n1 read(fd, buf, len)                25 getuid() uid | effective << 32\n2 write(fd, buf, len)               26 pledge(caps) keep only these\n3 open(path, flags)                 27 proclist(index, rec72)\n4 close(fd)                         28 sysinfo(rec128)\n5 spawn(path, argv, fds, flags,     29 klog(kind, buf, len, offset)\n        caps)                       30 power(0 off, 1 reboot)\n6 wait(pid | -1, status, nohang)    31 pciinfo(index, rec16)\n7 getpid()                          32 chmod(path, mode)\n8 yield()                           33 chown(path, uid)\n9 sleep(ms)                         34 seek(fd, position)\n10 alloc(bytes)                     35 shield(on) ignore ^C\n11 random(buf, len)                 36 udp_open(port | 0)\n12 time() seconds since 1970        37 sendto(fd, buf, len, ip, port)\n13 uptime() ms                      38 recvfrom(fd, buf, len, ms, from)\n14 readdir(path, index, rec96)      39 connect(ip, port, ms)\n15 stat(path, rec96)                40 listen(port)\n16 unlink(path)                     41 accept(fd, from, ms)\n17 mkdir(path)                      42 ping(ip, ms) microseconds\n18 rename(old, new)                 43 netcfg(0 get | 1 set, rec32)\n19 chdir(path)                      44 fw(op, rec16)\n20 getcwd(buf, len)                 45 sniff(buf, len, ms)\n21 pipe(fds)                        46 shutdown(fd)\n22 kill(pid)                        47 debug(op, pid, addr, buf, len)\n23 ttymode(op, fd) 0 line, 1 raw, 2 is it a terminal?\n"
.byte 0
