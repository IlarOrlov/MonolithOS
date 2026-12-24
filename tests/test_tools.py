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
from vm import ROOT, machine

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


def host(script, *args):
    result = subprocess.run([sys.executable, os.path.join(HERE, script), *args], capture_output=True, text=True)
    assert result.returncode == 0, result.stdout[-3000:] + result.stderr[-3000:]


def test_assembler_against_gnu():
    """Random programs: the same bytes as GNU as."""
    host("asm_fuzz.py", "1500")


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
    """help covers every program; more pages and searches."""
    with machine(net=False) as v:
        programs = v.cmd("ls /bin | cat").split()
        assert len(programs) >= 60, programs
        missing = [p for p in programs if p not in ("init", "login") and "nothing about" in v.cmd(f"help {p}")]
        assert not missing, missing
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
