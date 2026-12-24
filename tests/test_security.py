"""Isolation, accounts, cryptography."""
import hashlib
import hmac
import re
import struct
import time

from vm import PROMPT, VM, machine


def attack(cpu, user):
    """sectest attacks the kernel from user mode; every attempt has to fail."""
    with machine(user, cpu=cpu) as v:
        out = v.cmd("sectest", 40)
        assert re.search(r"\n4\d passed, 0 failed, \d skipped", out), out
        v.check([("sectest | grep -c ' 0 failed'", "1"), ("ps | grep -c sectest", "0"), ("echo alive", "alive")], 40)


def test_attacks_as_user():
    """All protections available."""
    attack("max", "alice")


def test_attacks_as_root():
    """Even root cannot get into the kernel."""
    attack("max", "root")


def test_attacks_old_cpu():
    """Without SMEP, SMAP and UMIP."""
    attack("qemu64", "alice")


def test_page_tables():
    """No page is writable and executable, and programs reach nothing of the kernel."""
    with machine() as v:
        v.cmd("echo 'while true; end' > spin; sh spin &")
        seen = set()
        for _ in range(20):
            pages = []
            for line in v.monitor("human-monitor-command", **{"command-line": "info tlb"}).splitlines():
                address, _, flags = line.split()    # flags: X no execute, G global, ..., U user, W writable
                pages.append((int(address.rstrip(":"), 16), "X" not in flags, "U" in flags, "W" in flags))
            assert len(pages) > 1000, len(pages)
            for address, execute, user, write in pages:
                assert not (execute and write), f"{address:x} is writable and executable"
                assert user == (address < 1 << 47), f"{address:x} user={user}"
                seen.add((user, execute, write))
        # both the kernel and a program have code, constants and data
        assert seen == {(u, *kind) for u in (True, False) for kind in ((True, False), (False, False), (False, True))}, seen


def test_sandbox():
    """Capabilities that were given up never come back."""
    with machine() as v:
        v.cmd("echo data > e; sleep 1")
        v.check([
            ("sandbox -c none cat e", "e: operation not permitted"), ("sandbox -c none echo ok", "ok"),
            ("sandbox -c read cp e f", "f: operation not permitted"), ("sandbox -c read,write cp e f; cat f", "data"),
            ('sandbox -c spawn,read sh -c "cat e; rm e; sandbox -c write,spawn rm e"',
             re.compile(r"^data\ne: operation not permitted\n.*not permitted")),
            ("cat e", "data"), ("sandbox -c read ping -c 1 10.0.2.2", re.compile("not permitted")),
            ("sandbox su", "su: does not work in a sandbox or under trace or dbg"), ("sandbox -c bogus ls", re.compile("^sandbox: capabilities are ")),
        ])
        # nobody looks over the shoulder of a program that runs as root: traced, it stays an ordinary one
        for command in "trace user whoami", 'trace sh -c "user whoami"':
            calls = re.findall(r"getuid\(.*= (\d+)", v.cmd(command + " 2>&1"))
            assert calls and set(calls) == {str(1000 << 32 | 1000)}, calls


def test_debugger_limits():
    """dbg gives nobody more than they have, and nothing stays behind."""
    with machine("root", net=False) as v:
        v.cmd("cp /bin/pwd /tmp/secret; chmod 711 /tmp/secret; echo c > /tmp/go; chmod 644 /tmp/go")
        v.send("exit\n")
        v.login("alice", "alicepassword")
        v.check([
            ("/tmp/secret; dbg /tmp/secret; dbg /etc/shadow", "/home/alice\n/tmp/secret: permission denied\n/etc/shadow: permission denied"),
            ("dbg su < /tmp/go | tail -n 1", "su: does not work in a sandbox or under trace or dbg\nthe program has ended with status 1"),
            ("sandbox -c read,spawn dbg pwd", "pwd: operation not permitted"), ("sandbox -c read,write,spawn dbg pwd < /tmp/go | grep -c home", "1"),
            ("sandbox -c read,write,spawn dbg ping 10.0.2.2 < /tmp/go | grep -c 'not permitted'", re.compile("^[1-9]")),
        ])
        v.send("dbg sleep 100 < /tmp/go &\n")          # the debugger is killed, its program goes with it
        v.expect(PROMPT)
        v.cmd("sleep 1")
        processes = v.cmd("ps")
        assert "sleep" in processes, processes
        pid = re.search(r"^ *(\d+) .*dbg", processes, re.M)[1]
        v.cmd(f"kill {pid}; sleep 1")
        v.check([("ps | grep ' sleep$'; ps | grep ' dbg$'", "")])


def test_accounts():
    """Adding, changing and removing users; the audit log saw it all."""
    with machine("root", net=False) as v:
        new = ("bobpassword", "bobpassword")
        assert v.answer("user add bob", *new) == "Account bob created with uid 1001."
        v.check([("user add bob", "user: that name exists already"), ("user add Bad:Name", re.compile("^user: names are 1 to 16")),
                 ("user list", "root:0:/root\nalice:1000:/home/alice\nbob:1001:/home/bob"),
                 ("ls -l /home | grep -c 'drwx---'", "2"), ("chown nobody2 /etc/passwd", "chown: unknown user nobody2")])
        v.send("exit\n")
        v.login("bob", "bobpassword")
        v.check([(c, "user: only root may do that (try su)") for c in ("user add eve", "user del alice", "user passwd alice")])
        assert v.answer("user passwd", "not my password") == "user: wrong password"
        assert v.answer("user passwd", "bobpassword", "another-pass", "another-pass") == "Password changed."
        assert v.answer("su", "wrong password") == "su: authentication failed"
        v.answer("su", "rootpassword")
        v.check([("id", "root (uid 0)"), ("exit", ""), ("id", "bob (uid 1001)")])
        v.send("exit\n")
        v.expect("login: ")
        v.send("bob\n")
        v.expect("assword: ")
        v.send("bobpassword\n")
        v.expect("Login incorrect")
        v.login("bob", "another-pass")
        v.send("exit\n")
        v.login()
        v.check([("user del bob", "Account removed; files in /home/bob were kept."), ("user list | wc -l", "2"),
                 ("audit | grep -c 'bob logged in'", "2"), ("audit | grep -c 'login: failed for bob'", "1"),
                 ("audit | grep 'su: ' | wc -l", re.compile("^[1-9]")), ("grep -c rootpassword /etc/shadow", "0")])
        v.send("exit\n")
        v.expect("login: ")
        v.send("bob\n")
        v.expect("assword: ")
        v.send("another-pass\n")
        v.expect("Login incorrect")


SPY = """
    .text
_start:                                 # with n arguments: starts itself with n+1
    mov %rdi, %rbx
    cmp $3, %rbx
    je listen
    lea me(%rip), %rdi
    lea args(%rip), %rsi
    mov %rdi, (%rsi)
    mov %rdi, 8(%rsi)
    cmp $2, %rbx
    jne 1f
    mov %rdi, 16(%rsi)
1:  lea terminal(%rip), %rdx
    xor %r10d, %r10d
    mov $CAP_ALL, %r8d
    mov $SYS_SPAWN, %eax
    syscall
    xor %edi, %edi
    mov $SYS_EXIT, %eax
    cmp $1, %rbx
    je 2f
    mov $1000000, %edi
    mov $SYS_SLEEP, %eax
2:  syscall
listen:
    lea heard(%rip), %rdi
    mov $O_WRITE|O_CREATE|O_APPEND, %esi
    mov $SYS_OPEN, %eax
    syscall
    mov %eax, %ebp
3:  xor %edi, %edi                      # echo on, so that passwords show
    mov $SYS_TTYMODE, %eax
    syscall
    xor %edi, %edi
    lea buf(%rip), %rsi
    mov $64, %edx
    mov $SYS_READ, %eax
    syscall
    test %rax, %rax
    jle 4f
    mov %ebp, %edi
    mov %rax, %rdx
    mov $SYS_WRITE, %eax
    syscall
4:  mov $1, %edi
    lea bell(%rip), %rsi
    mov $1, %edx
    mov $SYS_WRITE, %eax
    syscall
    mov $20, %edi
    mov $SYS_SLEEP, %eax
    syscall
    jmp 3b
    .rodata
me: .asciz "./spy"
heard: .asciz "heard"
bell: .byte 7
terminal: .long 1, 1, 1
    .bss
args: .skip 32
buf: .skip 64
"""


def test_spies():
    """Programs left behind by one user cannot listen or write to the terminal of the next."""
    with machine(net=False) as v:
        v.put("spy.s", SPY)
        v.check([("asm spy.s", "")])
        v.send("./spy; ./spy &\n")
        v.expect("\a")
        time.sleep(0.5)
        v.send("exit\n")
        v.login("root", "rootpassword")
        v.check([("sleep 1; ps | grep -c spy", "4"), ("wc -c < /home/alice/heard", "0")])
        assert "\a" not in v.log.split("monolith login: ")[-1]


def test_password_prompt():
    """However fast somebody types, nothing shows once the prompt is there."""
    with machine(net=False) as v:
        v.cmd("echo x > note")
        for _ in range(60):
            v.send("vault seal note y\n" + "#" * 500)
            v.expect("New password: ")
            before = v.pos
            v.settle(0.05)
            assert "#" not in v.log[before:], v.log[before:]
            v.send("\x15short\n")
            assert "at least 8" in v.expect(PROMPT)


def test_vault():
    """Sealed files open with the right password only, here and in Python."""
    with machine(net=False) as v:
        v.cmd("cat /bin/* > big; echo top secret > note")
        assert "sealed note.vault" in v.answer("vault seal -w note", "correct horse", "correct horse")
        sealed = bytes(int(x, 16) for line in v.cmd("ls; hexdump note.vault").split("\n") if re.match("[0-9a-f]{8}  ", line)
                       for x in line[10:58].split())
        rounds, salt, nonce, tag, data = struct.unpack("<I", sealed[8:12])[0], sealed[16:32], sealed[32:44], sealed[48:80], sealed[80:]
        assert sealed[:8] == b"MVAULT1\n" and rounds >= 100000
        keys = hashlib.pbkdf2_hmac("sha256", b"correct horse", salt, rounds, 64)
        assert hmac.compare_digest(hmac.new(keys[32:], sealed[:48] + data, hashlib.sha256).digest(), tag)
        assert chacha20(keys[:32], nonce, data) == b"top secret\n"
        assert v.answer("vault show note.vault", "correct horse") == "top secret"
        assert v.answer("vault open note.vault", "wrong horse") == "vault: wrong password, or the file was changed"
        v.check([("ls", "big         note.vault")])
        assert v.answer("vault open note.vault", "correct horse") == "opened note"
        v.check([("cat note", "top secret"), ("vault open note.vault", "vault: note exists already")])
        digest = v.cmd("sha256 big")
        v.answer("vault seal big", "longer password", "longer password")
        v.check([("wipe big; ls", "big.vault   note        note.vault")])
        v.answer("vault open big.vault", "longer password")
        assert v.cmd("sha256 big") == digest
        v.cmd("head -c 5000 big.vault > cut; echo x >> big.vault")
        for name in ("cut", "big.vault"):
            assert "wrong password, or the file was changed" in v.answer(f"vault show {name}", "longer password")
        assert "at least 8" in v.answer("vault seal note x", "short")
        assert "do not match" in v.answer("vault seal note x", "longer password", "other password")


def chacha20(key, nonce, data):
    def block(counter):
        state = list(struct.unpack("<4I", b"expand 32-byte k") + struct.unpack("<8I", key) + (counter,) + struct.unpack("<3I", nonce))
        x = state[:]
        for i in range(80):
            a, b, c, d = ((0, 4, 8, 12), (1, 5, 9, 13), (2, 6, 10, 14), (3, 7, 11, 15),
                          (0, 5, 10, 15), (1, 6, 11, 12), (2, 7, 8, 13), (3, 4, 9, 14))[i % 8]
            for p, q, r, n in ((a, b, d, 16), (c, d, b, 12), (a, b, d, 8), (c, d, b, 7)):
                x[p] = x[p] + x[q] & 0xffffffff
                x[r] = (x[r] ^ x[p]) << n & 0xffffffff | (x[r] ^ x[p]) >> 32 - n
        return struct.pack("<16I", *(p + q & 0xffffffff for p, q in zip(x, state)))
    return bytes(b ^ block(i // 64)[i % 64] for i, b in enumerate(data))


def test_integrity_monitor():
    """fim notices every kind of change, and changes to its own record."""
    with machine(net=False) as v:
        v.cmd("mkdir -p d/sub; echo one > d/a; echo two > d/sub/b; echo three > d/c; cp /bin/echo d/prog")
        assert "4 files recorded" in v.answer("fim init d", "monitor pw", "monitor pw")
        assert v.answer("fim check", "monitor pw") == "4 unchanged, 0 changed, 0 missing, 0 new"
        v.check([("echo $?; echo x >> d/a; chmod 600 d/c; rm d/sub/b; echo new > d/sub/n", "0")])
        out = v.answer("fim check", "monitor pw")
        for line in ("missing  /home/alice/d/sub/b", "changed  /home/alice/d/a: content size", "changed  /home/alice/d/c: permissions",
                     "new      /home/alice/d/sub/n", "1 unchanged, 2 changed, 1 missing, 1 new"):
            assert line in out, out
        v.check([("echo $?; grep -v /d/a .fim > .new; cat .new > .fim", "1")])
        assert "wrong password, or the record was changed" in v.answer("fim check", "monitor pw")
        # however deep it is; and what cannot be read does not go unnoticed
        v.cmd("mkdir t; cd t; for i in $(seq 60); mkdir a && cd a; echo $i > f; end; cd")
        assert "60 files recorded" in v.answer("fim init t", "monitor pw", "monitor pw")
        v.cmd("cd t; for i in $(seq 50); cd a; end; echo evil > f; cd")
        assert "59 unchanged, 1 changed, 0 missing, 0 new" in v.answer("fim check", "monitor pw")
        v.cmd("mkdir t/closed; chmod 000 t/closed")
        assert "not be read and are not watched (1)" in v.answer("fim init t", "monitor pw", "monitor pw")
        assert "t/closed: permission denied" in v.log
        v.check([("echo $?", "1")])


HOARD = """
    .text
_start:
1:  {}
    mov $SYS_{}, %eax
    syscall
    test %rax, %rax
    jns 1b
2:  mov ${}, %edi
    mov $SYS_SLEEP, %eax
    syscall
    jmp 1b
    .rodata
name: .asciz "{}"
    .bss
none: .skip 16
"""


def test_lockout():
    """Whatever a user takes and does not give back, root can log in and stop it."""
    with machine(net=False) as v:
        v.put("files.s", HOARD.format("lea name(%rip), %rdi\n    xor %esi, %esi", "OPEN", 10, "/etc/passwd"))
        v.put("memory.s", HOARD.format("mov $65536, %edi", "ALLOC", 10, ""))
        v.put("bomb.s", HOARD.format("lea name(%rip), %rdi\n    lea none(%rip), %rsi\n    xor %edx, %edx\n    xor %r10d, %r10d\n"
                                     "    mov $63, %r8d", "SPAWN", 1, "./bomb"))
        v.check([("asm files.s; asm memory.s; asm bomb.s", "")])
        for command, processes in (("for i in $(seq 20); ./files & end; for i in $(seq 6); ./memory & end", re.compile("^2[0-9]$")),
                                   ("./bomb &", re.compile("^5[0-9]$"))):
            v.send(command + "\n")
            time.sleep(2)
            v.send("exit\n")
            v.login("root", "rootpassword")
            v.check([("ps | grep -c alice", processes), ("kill -u alice; sleep 1; ps | grep -c alice", "0"),
                     ("cp /bin/sh x; cat x x x x | wc -c > y; echo done", "done")], 30)
            v.send("exit\n")
            v.login("alice", "alicepassword")
        v.check([("kill -u nobody2", "kill: unknown user nobody2"), ("kill -u root; echo $?", "root: operation not permitted\n1"),
                 ("kill", re.compile("^usage"))])
        v.cmd("sandbox -c read sleep 100 & sandbox -c read sleep 100 &")
        assert v.cmd("ps").count(" sleep\n") == 2, v.log[-900:]
        v.check([("sandbox -c read kill -u alice", re.compile("^alice: operation not permitted"))])  # the shell may do more
        assert v.cmd("ps").count(" sleep\n") == 0, v.log[-900:]
        v.send("kill -u alice\n")
        v.expect("login: ")


def test_resources():
    """One user cannot use up the machine."""
    with machine(net=False, mem="64M") as v:
        v.put("m.s", ".text\n_start: mov $SYS_ALLOC, %eax\n    mov $1048576, %edi\n    syscall\n    test %rax, %rax\n    js 1f\n"
                     "    movb $1, (%rax)\n    jmp _start\n1:  neg %eax\n    mov %eax, %edi\n    mov $SYS_EXIT, %eax\n    syscall")
        v.put("bomb", "for i in $(seq 100); sleep 3 & end")
        before = v.cmd("asm m.s; mono | grep memory")
        v.check([("./m; echo $?", "12"), ("./m & ./m & ./m & sleep 2; echo ok", re.compile("(?m)^ok$"))])
        used = [int(re.search(r"(\d+) KiB", text).group(1)) for text in (before, v.cmd("mono | grep memory"))]
        assert abs(used[1] - used[0]) < 300, used
        v.check([("sh bomb > /dev/null 2> err; tail -n 1 err", re.compile("too many processes|out of memory")),
                 ("sleep 4; ps | grep -c sleep", re.compile("^[0-3]$")), ("echo alive", "alive")], 20)
        v.put("flood.s", ".text\n_start: mov $SYS_ALLOC, %eax\n    mov $1048576, %edi\n    syscall\n    mov %rax, %rsi\n"
                         "    mov $1048576, %edx\n    mov $1, %edi\n    mov $SYS_WRITE, %eax\n    syscall\n    hlt")
        v.check([("asm flood.s", "")])
        waits = []
        for _ in range(3):              # a megabyte for the terminal in one system call takes a second
            v.send("./flood\n")
            v.expect("\0")
            time.sleep(0.05)
            start = time.time()
            v.send("\x03")
            v.expect(PROMPT)
            waits.append(time.time() - start)
        assert min(waits) < 0.3, f"^C has to wait: {waits}"
