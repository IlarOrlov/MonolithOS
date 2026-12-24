"""Programs: text, numbers, the assembler and its relatives, the editor."""
import hashlib
import os
import random
import re
import subprocess
import sys
import tempfile
import time

from screen import Screen
from web import web
from vm import PROMPT, ROOT, machine

HERE = os.path.dirname(os.path.abspath(__file__))


def test_text_tools():
    """sort, grep, wc, head, tail, cat, strings, hexdump."""
    with machine(net=False) as v:
        v.put("f", "pear 10\napple 9\nFig 100\napple 9\n")
        v.put("n", "30 c\n4 a\n-5 z\n30 a")
        v.put("t", "x[1] abc-9 Zed\nfoo.bar 42")
        v.check([
            ("sort f", "Fig 100\napple 9\napple 9\npear 10"), ("sort -r f | head -n 1", "pear 10"), ("sort -u f | wc -l", "3"),
            ("sort -n n", "-5 z\n4 a\n30 a\n30 c"), ("grep apple f | wc -l", "2"), ("grep -v apple f", "pear 10\nFig 100"),
            ("grep -n Fig f", "3:Fig 100"), ("grep -c apple f n", "f:2\nn:0"), ("grep -i FIG f", "Fig 100"),
            ("grep nothing f; echo $?; grep x nosuch; echo $?", "1\nnosuch: no such file or directory\n2"),
            ("grep '^[a-f]' t; grep '4[0-9]*$' t", "foo.bar 42\nfoo.bar 42"), ("grep 'o\\.b' t; grep '[]]' t", "foo.bar 42\nx[1] abc-9 Zed"),
            ("grep 'c[-+]9' t; grep '[^a-z .0-9]' t", "x[1] abc-9 Zed\nx[1] abc-9 Zed"), ("grep '[0-9][0-9]*[ ]abc' t; grep 'a*x*$' t | wc -l", "2"),
            ("wc f", "       4       8      32 f"), ("wc -l f; wc -w -l f f", "4 f\n       4       8 f\n       4       8 f\n       8      16 total"),
            ("seq 20 > s; head -n 2 s; tail -n 2 s", "1\n2\n19\n20"), ("head -c 5 s; tail -c 6 s; tail -c 999 s | wc -l", "1\n2\n319\n20\n20"),
            ("head -c 3 < s | hexdump", "00000000  31 0a 32                                          |1.2|"),
            ("seq 100000 | tail -n 1; seq 100000 | head -n 1", "100000\n1"), ("cat f | cat - n | wc -l", re.compile("^(8|4)$|no such")),
            ("strings /bin/echo | grep -c 'no such file'", "1"), ("entropy f", re.compile("^3.503 bits/byte +32 bytes  f: text")),
            ("rand 4 | wc -c; rand | wc -c", "9\n65"), ("uptime", re.compile("^up 0 days 00:00:0")),
        ])


def test_collected_output():
    """Output to files and pipes is written in few pieces, but still in order."""
    with machine(net=False) as v:
        v.check([
            ("seq 20000 > a; grep -v 7 a > b; sort -r -n b | tail -n 1; wc a", "1\n   20000   20000  108894 a"),
            ("sh -c 'echo 1; ls /nosuch; echo 2; nosuch; echo 3 | cat; echo 4; seq 5 6' > o 2>&1; cat o",
             "1\n/nosuch: no such file or directory\n2\nsh: nosuch: command not found\n3\n4\n5\n6"),
            ("find a nothere b 2>&1 | cat", "a\nnothere: no such file or directory\nb"), ("seq 100000 | head -n 1; echo $?", "1\n0"),
            ("seq 3000 | tail -n 1", "3000"), ("trace seq 500 2>&1 > o | grep -c write", "1"), ("seq 200 > a; grep 7 a > b", ""),
        ], 5)
        for command in ("help", "help -l", "help shell", "elf /bin/sh", "dis /bin/pwd", "hexdump /bin/pwd", "strings /bin/pwd", "entropy /bin/sh", "seq 300",
                        "sha256 /bin/sh /bin/ls", "lspci", "find /etc", "cat a", "sort b", "grep 77 a", "head -n 40 a", "tail a", "wc a b", "asm -e", "diff a a"):
            v.check([(f"{command} | cat", v.cmd(command).strip("\n"))])     # the same as on the screen
        v.send("sh -c 'echo first; sleep 3; echo second' | cat\n")     # before it waits, not at the end
        started = time.time()
        v.expect("\nfirst")
        assert time.time() - started < 2
        v.expect("\nsecond")


def test_find_and_compare():
    """find, diff, tee, touch."""
    with machine(net=False) as v:
        v.cmd("mkdir -p t/sub/deep; echo one > t/a.txt; echo two > t/sub/b.txt; echo x > t/sub/deep/c.s; chmod 666 t/sub/b.txt")
        v.cmd("head -c 3000 /bin/sh > t/big; mkdir t/empty")
        v.check([
            ("find t | sort", "t\nt/a.txt\nt/big\nt/empty\nt/sub\nt/sub/b.txt\nt/sub/deep\nt/sub/deep/c.s"),
            ("cd t; find -name '*.txt' | sort; cd", "./a.txt\n./sub/b.txt"), ("find t -name '?.s'", "t/sub/deep/c.s"),
            ("find t -name 'b*' ! -name '*.txt'", "t/big"), ("find t/sub -type d | sort", "t/sub\nt/sub/deep"),
            ("find t -perm -002", "t/sub/b.txt"), ("find t -perm 666", "t/sub/b.txt"), ("find t -size +2k", "t/big"),
            ("find t -type f -size -5c | sort", "t/a.txt\nt/sub/b.txt\nt/sub/deep/c.s"), ("find t -size 3000c", "t/big"), ("find t -type f -size 6 ", "t/big"),
            ("find /bin/sh /etc/passwd -user root", "/bin/sh\n/etc/passwd"), ("find t -user root", ""), ("find t -user alice -type f | wc -l", "4"),
            ("find t/a.txt nowhere; echo $?", "t/a.txt\nnowhere: no such file or directory\n1"), ("find t -type x", "find: -type x: not a possible value"),
            ("find t -size 5q", "find: -size 5q: not a possible value"), ("find t -name", re.compile("^usage")), ("find t -frob 1", re.compile("^usage")),
            ("find / -name shadow", "/etc/shadow\n/root: permission denied"), ("find /home/nobody; echo $?", re.compile("no such file or directory\n1$")),
            # diff
            ("seq 9 > 9; grep -v 5 9 > 8; diff 9 8; echo $?", "--- 9\n+++ 8\n@@ -2,7 +2,6 @@\n 2\n 3\n 4\n-5\n 6\n 7\n 8\n1"),
            ("diff 9 9; echo $?", "0"), ("diff 9 nowhere; echo $?", "nowhere: no such file or directory\n2"), ("diff 9; echo $?", "usage: diff FILE1 FILE2\n2"),
            ("diff /bin/sh /bin/ls; echo $?", "Binary files /bin/sh and /bin/ls differ\n1"), ("diff /bin/sh /bin/sh; echo $?", "0"),
            ("echo -n a > n; echo a > m; diff n m", "--- n\n+++ m\n@@ -1 +1 @@\n-a\n\\ No newline at end of file\n+a"),
            # tee
            ("seq 3 | tee x y | wc -l; cat x y | wc -l", "3\n6"), ("seq 2 | tee -a x > /dev/null; wc -l x", "5 x"),
            ("seq 3 | tee /etc/no x; echo $?", "/etc/no: permission denied\n1\n2\n3\n1"), ("tee", re.compile("^usage")),
            # touch
            ("touch new; wc -c new; echo data > old; sleep 1; echo later > ref; sleep 1; find old -newer ref", "0 new"),
            ("touch old; find old -newer ref; cat old", "old\ndata"),
            ("touch /etc/no; echo $?", "/etc/no: permission denied\n1"), ("touch", re.compile("^usage")),
        ])


def test_calc():
    """64-bit integer expressions."""
    with machine(net=False) as v:
        rows = [("2+3*4", "14"), ("(1<<40)-1 & 0xff00", "65280"), ("-1", "-1"), ("0b1010_0101 ^ 0xff", "90"), ("'A'+1", "66"),
                ("4K*3", "12288"), ("-7 / 2", "-3"), ("-7 % 3", "-1"), ("~0", "-1"), ("0xffff000000000000 >> 48", "65535"),
                ("-9223372036854775808/-1", "-9223372036854775808"), ("7/0", "calc: division by zero"), ("2+", "calc: a number is missing"),
                ("(2", "calc: missing )"), ("12ab", "calc: not a number: 12ab"), ("1 2", "calc: unexpected: 2"),
                ("99999999999999999999", "calc: not a number: 99999999999999999999")]
        rnd = random.Random(5)
        for _ in range(40):
            a, b, c = (rnd.randrange(-10**6, 10**6) for _ in range(3))
            op, op2 = rnd.choice("+-*&|^"), rnd.choice("+-*&|^")
            text = f"({a}{op}{b}){op2}({c})"
            rows.append((text, str(eval(text))))
        v.check([(f'calc "{text}" > o 2> e; cat o e', want) for text, want in rows])
        v.check([("calc 0x2a", "42  0x2a  0b0010_1010  '*'")])


def test_sha256():
    """The hash agrees with Python's for every kind of length."""
    with machine(net=False) as v:
        v.cmd("cat /bin/* > all")
        for n in (0, 1, 55, 56, 63, 64, 65, 119, 120, 4095, 4096, 4097, 70000):
            v.cmd(f"head -c {n} all > part")
            v.check([("sha256 part", hashlib.sha256(everything()[:n]).hexdigest() + "  part")])
        v.check([("sha256 all", hashlib.sha256(everything()).hexdigest() + "  all")])


def everything():
    """What "cat /bin/*" prints."""
    data = b""
    folder = os.path.join(ROOT, "build", "bin")
    for name in sorted(os.listdir(folder)):
        with open(os.path.join(folder, name), "rb") as f:
            data += f.read()
    return data


def test_assembler():
    """A program written, assembled, run, inspected and traced on Monolith."""
    source = """.equ LIMIT, 3
.text
.globl _start
_start: xor %ebx, %ebx
again:  mov $SYS_WRITE, %eax
    mov $1, %edi
    lea text(%rip), %rsi
    mov $size, %edx
    syscall
    incl count(%rip)
    inc %ebx
    cmp $LIMIT, %ebx
    jb again
    mov count(%rip), %edi
    mov $SYS_EXIT, %eax
    syscall
.section .rodata
text: .ascii "tick\\n"
.set size, . - text
.bss
count: .skip 4
"""
    with machine(net=False) as v:
        v.put("t.s", source)
        v.put("bad.s", ".text\n_start: mov %eax, %rbx\n    jmp nowhere\n    frob $1\n")
        v.check([
            ("asm t.s && ./t; echo $?", "tick\ntick\ntick\n3"),
            ("asm bad.s; echo $?", re.compile(r"bad\.s:2: .*\n[\s\S]*\n1$|bad\.s:2: .*\n1$")),
            ("asm -e > hello.s; asm hello.s && ./hello Monolith; ./hello", "Hello, Monolith!\nHello, world!"),
            ("dis t | grep -c syscall; dis t | head -n 3 | tail -n 1", re.compile(r"^2\n +e8 +31 db +xor %ebx, %ebx$")),
            ("elf t | grep -c yes", re.compile("^[56]$")), ("trace ./t 2> log; grep -c write log; tail -n 1 log", "tick\ntick\ntick\n3\n[trace] exit status 3"),
            ("asm -l t.s | grep -c again", re.compile("^[1-9]")), ("elf f.txt; elf t.s", re.compile("not a 64-bit ELF")),
        ])
        with tempfile.TemporaryDirectory() as folder:               # the same source, by GNU as
            path = os.path.join(folder, "t")
            with open(path + ".s", "w") as f:
                f.write(".set SYS_EXIT, 0\n.set SYS_WRITE, 2\n" + source)
            subprocess.run(["as", "-o", path + ".o", path + ".s"], check=True)
            subprocess.run(["objcopy", "-O", "binary", "-j", ".text", path + ".o", path + ".bin"], check=True)
            with open(path + ".bin", "rb") as f:
                size = len(f.read())
        listing = v.cmd("dis t | tail -n 1")
        assert re.match(rf" +{0xe8 + size - 2:x}   0f 05 +syscall", listing), (size, listing)


BUGGY = """.text
_start: mov $5, %edi
    call fact
    mov %eax, result(%rip)
    xor %edi, %edi
    lea text(%rip), %rsi
    mov $16, %edx
    mov $SYS_READ, %eax
    syscall
    xor %ecx, %ecx
    div %ecx
wrong:  ud2
loop:   inc %rbx
    jmp loop
fact:   cmp $1, %edi
    jbe one
    push %rdi
    dec %edi
    call fact
back:   pop %rdi
    imul %edi, %eax
    ret
one:    mov $1, %eax
    ret
.bss
result: .skip 8
text:   .skip 16
"""


def test_debugger():
    """Labels in programs; dbg steps, stops, watches and changes them."""
    with machine(net=False) as v:
        v.put("t.s", BUGGY)
        v.check([
            ("asm t.s; asm -s -o bare t.s; dis t | grep -c '^[a-z]*:$'; dis bare | grep -c '^[a-z]*:$'", "5\n0"),
            ("dis t | grep -c 'call .*# fact'; dis t | grep -c '# result'", "2\n1"),
            ("dbg; dbg nothing; dbg ./t.s; echo $?", "usage: dbg PROGRAM [ARGS...]\nnothing: no such file or directory\ndbg: ./t.s is not a program\n1"),
        ])
        v.send("dbg ./t\n")
        v.expect("dbg> ")
        for command, want in [
            ("b back", "^breakpoint 1 at back$"), ("c", r"^breakpoint 1\nrax 0x0 -> 0x1 [\s\S]* back +pop %rdi$"), ("", r"rdi 0x1 -> 0x2 "),
            ("k", r"rsp\+08  [0-9a-f]{16}  back\n"), ("d", "^$"), ("f", r"_start\+0xa|back"), ("start", r"_start +mov \$5, %edi$"),
            ("s", r"^rdi 0x1 -> 0x5\n +b5  _start\+0x5 +call 0xe0    # fact$"), ("n", r"^rax 0x0 -> 0x78 .*\n +ba  _start\+0xa "),
            ("start", ""), ("s 2", r" e0  fact +cmp \$1, %edi$"), ("f", r" ba  _start\+0xa "), ("p rax", "^0x78   120   'x'$"), ("p rax*2", "not understood"),
            ("w result", r"^result changed from 0x0 to 0x78 by\n +ba  _start\+0xa .*result\n"), ("p *result", r"^0x78 "), ("p nowhere", "^nowhere is no register or label$"),
            ("c\nhello", r"^(hello\n)?stopped: the division has no result\n"), ("x text", r" 2108   68 65 6c 6c 6f 0a 00 .*hello\."), ("u wrong 1", r"^ +d9  wrong +ud2$"),
            ("set rip wrong", "^$"), ("s", "^stopped: not a valid instruction"), ("set rip 0xffffffff80100000", "^not possible$"), ("set rip loop", "^$"),
            ("c\x03", r"^(\^C\n)?stopped: \^C\nrbx 0x0 -> 0x[0-9a-f]+ [\s\S]*loop"), ("set rip one", ""), ("set rax 7", "^$"), ("p rax + 1", "^0x8 "),
            ("set rip _start+0x5", "^$"), ("set rdi 1", ""), ("b _start+0xa", "^breakpoint 1 at"), ("c", "^breakpoint 1\n"), ("s", ""), ("b", "^breakpoint 1 at _start\\+0xa$"),
            ("start", "mov"), ("c", "^breakpoint 1\n"), ("set rip 0x10", ""), ("c", "^stopped: no access to 0x"), ("h", "breakpoint"), ("frob", "h lists the commands"),
        ]:
            if command[1:2] == "\n" or command[1:2] == "\x03":        # the program runs before it gets this
                v.send(command[0] + "\n")
                time.sleep(0.5)
                v.send(command[1:].lstrip("\n") + ("" if "\x03" in command else "\n"))
            else:
                v.send(command + "\n")
            got = v.expect("dbg> ").split("\n", 1)[-1].strip("\n")
            assert re.search(want, got), (command, got)
        v.send("q\n")
        v.expect(PROMPT)
        v.check([
            ("ps | grep -c ' ./t'", "0"), ("dbg ./t < /dev/null | wc -l", "2"),
            ("dbg ./bare 1 2 < /dev/null | tail -n 1", re.compile(r"^ +b0 +mov \$5, %edi$")),
            ("echo c > go; dbg pwd < go | tail -n 2", "/home/alice\nthe program has ended with status 0"),
            ("echo 'set rip 0xd9' > go; echo c >> go; dbg ./t < go | tail -n 2 | grep -c 'd9  wrong'", "1"),
        ])


def test_documented_session():
    """The example in docs/programming.md behaves as it says there."""
    with open(os.path.join(ROOT, "docs", "programming.md")) as f:
        text = f.read().split("## Finding mistakes")[1]
    source, session = (re.search(p, text, re.S)[1] for p in (r"```asm\n(.*?)```", r"```\n\$ (dbg.*?)```"))

    def plain(output):                          # addresses differ from run to run
        return re.sub(r"0x[57][0-9a-f]{11}", "ADDRESS", output).strip()
    with machine(net=False) as v:
        v.put("sum.s", source)
        v.check([("asm sum.s; ./sum; echo $?", "43")])
        start = len(v.log)
        for line in [session.split("\n")[0], *re.findall("^dbg> (.*)$", session, re.M)]:
            v.send(line + "\n")
            v.expect("dbg> ")
        assert plain(v.log[start:].rsplit("dbg> ", 1)[0]) == plain(session)


def host(script, *args):
    result = subprocess.run([sys.executable, os.path.join(HERE, script), *args], capture_output=True, text=True)
    assert result.returncode == 0, result.stdout[-3000:] + result.stderr[-3000:]


def test_assembler_against_gnu():
    """Random programs: the same bytes as GNU as."""
    host("asm_fuzz.py", "1500")


def test_diff_against_gnu():
    """Random files: diff's output is correct and as short as GNU's."""
    host("diff_fuzz.py", "500")


def test_disassembler_against_gnu():
    """Random programs, junk and all of Monolith: what dis prints assembles to the same bytes."""
    host("dis_fuzz.py", "300")


def test_editor():
    """Typing, undo, search, building and running from the editor."""
    with machine(net=False) as v:
        screen = v.screen = Screen()

        def key(keys):
            v.send(keys)
            v.settle()
            return screen.text()
        v.send("edit t.s\n")
        v.settle()
        key("# test\n.text\n_start:\n    mov $size, %edx\nlea msg(%rip), %rsi\nmov $1, %edi\nmov $SYS_WRITE, %eax\nsyscall\n"
            "xor %edi, %edi\nmov $SYS_EXIT, %eax\nsyscal\n")
        assert screen.line(4) == "    lea msg(%rip), %rsi", "the indentation was not continued"
        text = key('\x01msg: .ascii "built on Monolith\\n"\n.set size, . - msg\n')
        assert "(modified)" in text and "line 14  column 1" in text, text
        text = key("\x02")                                          # build: jumps to the error
        assert "unknown instruction" in text and "line 11  column 1" in text and "modified" not in text, text
        assert "built t" in key("\x05l\x02")
        v.send("\x12")                                              # run
        v.expect("press a key")
        v.settle()
        assert "built on Monolith" in screen.text() and "exit status 0" in screen.text(), screen.text()
        assert key("x").startswith("# test")
        key("\x06msg\n")
        assert (screen.r, screen.c) == (11, 0), (screen.r, screen.c)
        key("\x0e\x0e")                                             # the third is at the top
        assert (screen.r, screen.c) == (4, 8), (screen.r, screen.c)
        key("\x072\n")
        assert ".text" not in key("\x0b\x0b")                       # cut two lines
        assert ".text" in key("\x1a\x1a")                           # undo
        key("\x072\n\x0b\x0b\x15")                                  # cut and paste
        assert screen.line(1) == ".text" and screen.line(2) == "_start:", screen.text()
        assert "unsaved changes" in key("\x11")
        key("\x11")
        v.screen = None
        v.check([("head -n 1 t.s; ./t", "# test\nbuilt on Monolith")])
        v.screen = screen
        v.send("edit /bin/sh\n")                                    # binary, not ours
        v.settle()
        key("\x1b[6~\x1b[6~\x1b[B\x1b[C")
        assert "permission denied" in key("a\x13"), screen.text()
        key("\x11\x11")
        v.screen = None
        v.check([("edit /etc/shadow", "/etc/shadow: permission denied")])


def test_pager_and_help():
    """help covers every program and system call; more pages and searches."""
    with machine(net=False) as v:
        programs = v.cmd("ls /bin | cat").split()
        assert len(programs) >= 60, programs
        missing = [p for p in programs if p not in ("init", "login") and "nothing about" in v.cmd(f"help {p}")]
        assert not missing, missing
        with open(os.path.join(ROOT, "include", "abi.inc")) as f:
            numbers = {name.lower(): number for name, number in re.findall(r"^\.set SYS_(\w+), +(\d+)$", f.read(), re.M)}
        with open(os.path.join(ROOT, "docs", "programming.md")) as f:
            table = f.read()
        shown = v.cmd("help syscalls")
        missing = [n for n, i in numbers.items() if not re.search(rf"\b{i} {n}\(", shown) or f"\n| {i} | `{n}(" not in table]
        assert len(numbers) > 40 and not missing, missing
        v.check([("help nosuchword", "help: nothing about nosuchword"), ("help password | grep -c vault", re.compile("^[1-9]"))])
        screen = v.screen = Screen()
        v.send("seq 100 | more\n")
        v.settle()
        assert screen.line(0) == "1", screen.text()

        def key(keys):
            v.send(keys)
            v.settle()
            return screen.line(0)
        assert [key(k) for k in " bGg"] == ["23", "1", "78", "1"], screen.text()
        assert key("/55\n") == "55", screen.text()
        key("q")
        v.screen = None
        v.check([("echo back", "back")])


def test_monitor():
    """The VGA text screen shows what a terminal on the serial line does."""
    rnd = random.Random(8)

    def noise(h):
        out = ""
        for _ in range(rnd.randrange(20, 160)):
            kind = rnd.randrange(12)
            if kind < 5:
                out += "".join(chr(rnd.randrange(33, 127)) for _ in range(rnd.choice([1, 5, 20, 79, 80, 81, 160])))
            elif kind < 9:
                out += rnd.choice(["\n", "\n", "\r", "\t", "\b", "\b \b", " ", "\x07"])
            elif kind < 11:
                n = rnd.choice(["", "0", "1", "2", "7", "79", "80", "200"])
                out += "\x1b[" + rnd.choice([n + "C", n + "D", "K", "J", "2J", "H", "7m", "0m", "1;31m",
                                             f"{rnd.randrange(30)};{rnd.randrange(90)}H"])
            else:
                out += "x" * rnd.randrange(70, 90) + rnd.choice(["\n", "\r\n", "\x1b[K\n", "\x1b[0m\n", "\b\b", "\t."])
        h.reply(200, out.encode())
    with web(noise) as port, machine() as v:
        v.cmd("sleep 1")
        screen = v.screen = Screen()
        v.send("clear\n")
        v.settle()
        for _ in range(40):
            v.send(f"fetch http://10.0.2.2:{port}/\n")
            v.settle(0.1)
            assert v.vga() == screen.text(), f"monitor:\n{v.vga()}\n\nterminal:\n{screen.text()}"


def test_clock():
    """Time passes at the right speed."""
    with machine(net=False) as v:
        a, start = int(v.cmd("date").split()[1][6:8]), time.time()
        time.sleep(3)
        b, passed = int(v.cmd("date").split()[1][6:8]), time.time() - start
        assert abs((b - a) % 60 - passed) < 1.6, (a, b, passed)
        real = re.search(r"real (\d+\.\d+)s", v.cmd("time sleep 2")).group(1)
        assert 1.9 < float(real) < 2.6, real
        today = time.strftime("%Y-%m-%d", time.gmtime())
        assert today in v.cmd("date")
