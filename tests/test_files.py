"""Files: tools, ownership, power cuts, full disks, damaged volumes."""
import random
import re
import shutil
import time

from vm import PROMPT, VM, image, machine

START = 2048 * 512              # the volume on the disk image
BLOCK = 4096


def test_file_tools():
    """cp, mv, rm, mkdir, ls and what they say when something is wrong."""
    with machine(net=False) as v:
        v.check([
            ("echo one > f; cp f g; mv g h; cat h; ls", "one\nf  h"),
            ("mv h /nosuch/x; mv nosuch y; rm nosuch; cp f f; cp nosuch y",
             "h -> /nosuch/x: no such file or directory\nnosuch -> y: no such file or directory\n"
             "nosuch: no such file or directory\ncp: source and destination are the same file\nnosuch: no such file or directory"),
            ("mkdir -p a/b/c; mkdir a; rm a; cp f a/b; ls a/b; mv h a; ls a",
             "a: already exists\na: directory not empty\nc  f\nb  h"),
            ("mv a a/b/x; echo $?", re.compile("a -> a/b/x: .*\n1")),
            ("cd a/b/c; rm -r /home/alice/a; pwd; ls; cd; ls", re.compile("f$")),
            ("echo x > .hidden; ls; ls -a", "f\n.hidden  f"),
            ("chmod 700 f; ls -l f", re.compile("^-rwx--- alice +4 ")), ("chmod 9 f", re.compile("^usage: chmod")),
            ("cp /bin/echo e; ./e works; echo '#!' > s; echo 'echo script $1' >> s; chmod 755 s; ./s 5", "works\nscript 5"),
            ("cat /bin/* > all; wc -c all | wc -l; cat all | sha256 > x; cp all all2; sha256 < all2 > y; cat x | grep -c \"$(cat y)\"",
             "1\n1"),
        ])
        name = "n" * 59
        v.check([(f"echo long > {name}; cat {name}; rm {name}", "long"), (f"echo x > {name * 2}", f"{name * 2}: name is too long"),
                 (f"cat {'x/' * 130}", re.compile("name is too long"))])


def test_deep_directories():
    """No tree is too deep to be searched, watched and deleted."""
    with machine(net=False) as v:
        v.cmd("n=" + "n" * 55)
        v.check([
            ("mkdir a; cd a; for i in $(seq 100); mkdir a && cd a; echo $i > f; end; cd; find a -name f | wc -l; rm -r a; ls", "100"),
            # moving makes paths that are longer than any path may be
            ("mkdir t; for i in $(seq 6); mkdir -p x/$n/$n/$n; echo $i > x/$n/$n/$n/f; mv t x/$n/$n/$n; mv x t; end", ""),
            ("find t | wc -l; echo $?", re.compile("name is too long\n(8|9)\n0$")), ("rm -r t; echo $?; ls", "0"),
            ("mkdir -p k/s/t/u k/.rm1/v/w; echo 1 > k/.rm0; echo 2 > k/s/t/u/z; echo 3 > other; rm -r k; ls", "other"),
            ("mkdir -p k/s; echo 1 > k/s/f; rm k; rm -r nothere k other; echo $?; ls", "k: directory not empty\nnothere: no such file or directory\n1"),
            ("mkdir -p k/s/t; cd k; rm -r s; pwd; ls; cd; rm -r k", "/home/alice/k"),
        ])


NAMES = """.text
_start: lea name(%rip), %rdi
    mov $O_WRITE|O_CREATE, %esi
    mov $SYS_OPEN, %eax
    syscall
    mov %eax, %edi
    mov $SYS_CLOSE, %eax
    syscall
    lea good(%rip), %rdi
    lea name(%rip), %rsi
    mov $SYS_RENAME, %eax
    syscall
    neg %eax
    mov %eax, %edi
    mov $SYS_EXIT, %eax
    syscall
.rodata
name: .asciz "d/x@y"
good: .asciz "good"
"""


def test_file_names():
    """Names cannot contain what would confuse a terminal or a list."""
    with machine(net=False) as v:
        v.cmd("mkdir d; echo x > good")
        for i, bad in enumerate(["\\n", "\\033[31m", "\\177", "\\r"]):
            v.put("n.s", NAMES.replace("@", bad))
            v.check([("asm n.s; ./n; echo $?", "22")])
        v.check([("ls d; cat good", "x")])
        v.put("n.s", NAMES.replace("@", "\\303\\244 "))
        v.check([("asm n.s; ./n; echo $?; ls d | wc -c", "0\n6")])


def test_ownership():
    """What belongs to others stays out of reach."""
    with machine("root", net=False) as v:
        v.answer("user add bob", "bobpassword", "bobpassword")
        v.cmd("echo secret > /home/alice/s; chown alice /home/alice/s; echo x > /tmp/roots; mkdir /srv/pub; "
              "echo y > /srv/pub/y; chmod 777 /srv/pub; echo keep > /tmp/alices; chown alice /tmp/alices")
        v.send("exit\n")
        v.login("bob", "bobpassword")
        denied = re.compile(r"^\S+: (permission denied|operation not permitted)$")
        v.check([(c, denied) for c in (
            "cat /home/alice/s", "cat /etc/shadow", "ls /root", "echo x > /etc/passwd", "echo x > /etc/new", "echo x > /bin/new",
            "rm /tmp/roots", "rm /tmp/alices", "rm /bin/sh", "rm -r /home/alice", "chmod 777 /etc/shadow", "chmod 777 /tmp/alices",
            "chown bob /etc/shadow", "chown bob /tmp/alices", "mkdir /home/eve", "chown alice /home/bob", "rm /srv/pub/y",
            "wipe /tmp/alices")])
        refused = re.compile("not permitted|denied")
        v.check([("mv /tmp/alices /tmp/mine", refused), ("mv /etc/shadow /tmp/x", refused), ("cat /tmp/alices", "keep"),
                 ("echo z > /srv/pub/z; cat /srv/pub/z /srv/pub/y; rm /srv/pub/z; ls /srv/pub", "z\ny\ny")])


def survive(stop):
    folder, disk = image()
    with folder:
        with machine(disk=disk, net=False) as v:
            v.cmd("cat /bin/* > big; mkdir -p a/b; cp /bin/sh a/b/c; chmod 640 a/b/c; echo x > gone; rm gone")
            before = v.cmd("sha256 big a/b/c; ls -l . a/b")
            stop(v)
        with VM(disk=disk, net=False) as v:
            v.login("alice", "alicepassword")
            log = v.cmd("dmesg | grep monofs")
            assert "formatting" not in log and "not a valid" not in log, log
            after = v.cmd("sha256 big a/b/c; ls -l . a/b | grep -v late")
            assert before == after, before + after
            v.check([("rm -r a; rm big; rm late* 2> /dev/null; ls; cat /bin/* > n; cat n | wc -l > /dev/null; echo ok", "ok")])
            return log


def test_restart():
    """Files are there after an orderly shutdown."""
    def off(v):
        v.send("su\n")
        v.expect("assword: ")
        v.send("rootpassword\n")
        v.expect(PROMPT)
        v.send("poweroff\n")
        assert v.proc.wait(10) == 0
    assert ", 0 repairs" in survive(off)


def test_power_cut():
    """And after the power fails in the middle of writing."""
    def cut(delay):
        def stop(v):
            v.send("for i in $(seq 9); cat /bin/* > late$i; rm late$i; mkdir lated$i; end\n")
            time.sleep(delay)
            v.proc.kill()
        return stop
    for delay in (0.02, 0.05, 0.11, 0.2):
        survive(cut(delay))


def test_big_file():
    """Files as large as the volume allows."""
    folder, disk = image()
    with folder:
        with machine(disk=disk, net=False) as v:
            storage = "mono | grep storage"
            v.cmd("cat /bin/* > a; rm a")
            before = v.cmd(storage)
            v.put("mk", "for i in $(seq 24); cat /bin/*; end")
            digest = v.cmd("sh mk > big; sha256 big", 40).split()[0]
            v.check([("cp big big2; sha256 big2", digest + "  big2"), ("echo tail >> big2; tail -c 5 big2", "tail"),
                     ("rm big2; echo x > big2; cat big2; rm big2", "x")], 40)
        with VM(disk=disk, net=False) as v:         # the power was cut just now
            v.login("alice", "alicepassword")
            v.check([("sha256 big", digest + "  big"), ("dmesg | grep -c ' 0 repairs'", "1"), ("rm big mk", "")], 40)
            assert v.cmd(storage) == before


def test_full_disk():
    """No space left: an error message, no damage, and room again after rm."""
    with machine(net=False) as v:
        v.put("mk", "for i in $(seq 24); cat /bin/*; end")
        v.cmd("echo keep > small; sh mk > big", 40)
        digest = v.cmd("sha256 big").split()[0]
        out = v.cmd("for i in $(seq 9); cp big f$i; end", 60)
        assert "no space left" in out, out
        v.check([("echo x > new; echo $?", "output: no space left\n1"), ("cp /bin/sh c", "c: no space left"),
                 ("echo y >> small; cat small", "keep\ny"), ("sha256 big", digest + "  big"),
                 ("rm f1; echo y > new2; cat new2", "y"), ("rm f*; rm big; mono | grep -c 'storage   [0-9][0-9][0-9] of'",
                                                          re.compile("[01]"))], 40)


def test_file_limit():
    """4096 files are the limit; reaching it breaks nothing."""
    with machine(net=False) as v:
        v.put("mk", "mkdir d; cd d; for i in $(seq 60); mkdir m$i; for j in $(seq 70); echo $j > m$i/f$j; end; end")
        v.cmd("sh mk 2> err", 60)
        v.check([("grep -c 'm[0-9]*: no space left' err", re.compile("^[1-9]")), ("cat d/m3/f70", "70"),
                 ("rm -r d; echo z > z; cat z; ls", re.compile("^z\n"))], 60)


def damage(seed, seconds):
    """Whatever a volume contains, the kernel starts and works with the rest."""
    rnd = random.Random(seed)
    folder, disk = image()
    with folder:
        with machine("root", disk=disk, net=False) as v:
            v.cmd("mkdir -p a/b/c; cat /bin/* > big; cat big big big big big big big big big big big big big big big > a/big; "
                  "for i in $(seq 12); echo file $i > a/b/f$i; end")
            v.send("power off\n")
            v.proc.wait(10)
        with open(disk, "rb") as f:
            good = f.read()
        usable, end = 0, time.time() + seconds
        while time.time() < end:
            bad = bytearray(good)
            for _ in range(rnd.choice([1, 2, 8, 64])):
                bad[START + rnd.randrange(0, rnd.choice([1, 2, 3, 33, 60, 400]) * BLOCK)] = rnd.choice([0, 255, rnd.randrange(256)])
            if rnd.random() < 0.3:
                at = START + BLOCK * rnd.randrange(1, 40)
                bad[at:at + BLOCK] = rnd.randbytes(BLOCK)
            with open(disk, "r+b") as f:
                f.write(bad)
            with VM(disk=disk, net=False) as v:
                v.expect(r"(monolith login: |New password for root: )")
                if "login" not in v.match.group(1):
                    continue
                v.send("root\n")
                v.expect("assword: ")
                v.send("rootpassword\n")
                v.expect(r"([#$] $|incorrect)")
                if v.match.group(1) == "incorrect":
                    continue
                v.cmd("ls -l a/b / /etc /home /lost+found > /dev/null 2> /dev/null; sha256 big a/big; rm big; rm -r a", 20)
                v.check([("echo x > new; cat new", "x"), ("mkdir z; cat /bin/* > z/all; rm -r z; echo $?", "0")])
                usable += 1
        assert usable > 3, usable


def test_damaged_volume_1():
    """Random damage to the metadata of a volume."""
    damage(1, 16)


def test_damaged_volume_2():
    """More of it."""
    damage(2, 16)


def test_damaged_volume_3():
    """And more."""
    damage(3, 16)


def test_repairs():
    """Damage with a known outcome."""
    folder, disk = image()
    with folder:
        with machine("root", disk=disk, net=False) as v:
            v.cmd("cat /bin/* > /srv/big; mkdir /srv/d; echo deep > /srv/d/f")
            digest = v.cmd("sha256 /srv/big").split()[0]
            v.send("power off\n")
            v.proc.wait(10)
        with open(disk, "rb") as f:
            good = f.read()

        def boot(change):
            bad = bytearray(good)
            change(bad)
            with open(disk, "r+b") as f:
                f.write(bad)
            return VM(disk=disk, net=False), bytes(bad)

        def flip(*places):
            def change(d):
                for at in places:
                    d[at] ^= 0x21
            return change
        for change in (flip(START), flip(START + 9), flip(len(good) - BLOCK)):     # one superblock
            vm, _ = boot(change)
            with vm as v:
                v.login()
                v.check([("sha256 /srv/big", digest + "  /srv/big"), ("cat /srv/d/f", "deep")])
        vm, bad = boot(flip(START, len(good) - BLOCK))                              # both of them
        with vm as v:
            v.expect("New password for root: ")
            with open(disk, "rb") as f:
                assert f.read() == bad, "a volume that was not understood has been changed"

        def no_root(d):
            d[START + BLOCK + 128:START + BLOCK + 256] = bytes(128)
        vm, _ = boot(no_root)                                                       # the root directory
        with vm as v:
            v.setup()
            v.login()
            v.check([("dmesg | grep -c lost+found", "1"),
                     ("for f in /lost+found/*; [ -f $f/big ] && sha256 $f/big; end", re.compile(digest)),
                     ("cat /lost+found/*/d/f /lost+found/*/f 2> /dev/null", "deep")])
