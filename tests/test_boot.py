"""Starting up: first boot, all kinds of machines, damaged kernels."""
import re
import shutil
import time

from vm import IMAGE, PROMPT, VM, image, machine


def test_first_boot():
    """The setup wizard insists on real passwords; login tells strangers nothing."""
    with VM(net=False) as v:
        def ask(prompt, reply, complaint=""):
            text = v.expect(re.escape(prompt))
            assert complaint in text, text
            v.send(reply + "\n")
        ask("New password for root: ", "short", "there are no default passwords")
        ask("New password for root: ", "rootpassword", "At least 8 characters")
        ask("Repeat password: ", "different")
        ask("New password for root: ", "rootpassword", "The passwords differ")
        ask("Repeat password: ", "rootpassword")
        ask("skip): ", "Bad Name")
        ask("skip): ", "alice", "Use 1 to 16 characters")
        ask("New password for alice: ", "alicepassword")
        ask("Repeat password: ", "alicepassword")
        ask("monolith login: ", "alice", "Setup complete")
        ask("Password: ", "wrong password")
        ask("monolith login: ", "nobody", "\nLogin incorrect\n")
        ask("Password: ", "wrong password")
        ask("monolith login: ", "alice", "\nLogin incorrect\n")
        ask("Password: ", "alicepassword")
        v.expect(PROMPT)
        assert "password" not in v.log.split("monolith login: ")[-1].replace("Password", "")
        v.check([("pwd", "/home/alice"), ("id", "alice (uid 1000)"),
                 ("dmesg | grep complete", "boot complete, starting /bin/init")])


def test_login_delay():
    """Every wrong password makes the next one wait longer, and nothing resets that."""
    with machine() as v:
        v.send("exit\n")
        for name, delay in ("alice", 1), ("nobody", 2), ("alice", 4):
            v.expect("monolith login: ")
            v.send("\x04")
            v.expect("monolith login: ")
            v.send(name + "\n")
            v.expect("Password: ")
            start = time.time()
            v.send("wrong password\n")
            v.expect("Login incorrect", 60)
            assert time.time() - start > delay


def test_login_names():
    """Nobody can find out which accounts exist from the time an answer takes."""
    with machine() as v:
        times = {"root": [], "nobody": []}
        for _ in range(3):
            for name in times:
                v.send(f"su {name}\n")
                v.expect("Password: ")
                start = time.time()
                v.send("wrong password\n")
                v.expect("authentication failed", 60)
                times[name].append(time.time() - start - 2)     # su waits two seconds
        one, other = (min(t) for t in times.values())           # the least disturbed measurement
        assert 0.6 < one / other < 1.6, times


def use(message, **options):
    with machine("root", **options) as v:
        log = v.cmd("dmesg")
        assert re.search(message, log), log
        v.check([("echo data > /root/x; cat /root/x", "data"),
                 ("cp /bin/sh /root/y; cat /root/y | sha256 > a; sha256 < /bin/sh > b; [ \"$(cat a)\" = \"$(cat b)\" ] "
                  "&& echo same", "same")])


def test_machine_isa():
    """A PC without PCI: programmed I/O, no network."""
    use(r"programmed I/O[\s\S]*loopback only", net=False, cpu="qemu64", extra=["-M", "isapc"])


def test_machine_q35():
    """A chipset without an IDE disk: everything runs from memory."""
    use(r"RAM disk[\s\S]*e1000 ready", extra=["-M", "q35"])


def test_machine_virtio():
    """An unsupported disk controller: the volume is left alone."""
    folder, disk = image()
    with folder:
        use("RAM disk", disk="", extra=["-drive", f"file={disk},format=raw,if=virtio"])


def test_machine_old_cpu():
    """A processor without the newer protection features."""
    use(r"feature mask 0x1\n[\s\S]*, DMA", cpu="kvm64")


def test_machine_small():
    """24 MB of memory."""
    use(r"mem: 1\d MiB|mem: 2\d MiB", mem="24M")


def test_machine_big():
    """Memory above the 4 GB line."""
    use(r"mem: 51\d\d MiB", mem="5G")


def refuse(message, **options):
    with VM(**options) as v:
        v.expect(message, 8)
        v.settle(0.5)
        assert "login" not in v.log and "password" not in v.log, v.log


def test_refuses_weak_cpu():
    """No 64-bit mode or no NX: say so instead of running unprotected."""
    refuse("needs a 64-bit CPU with NX", cpu="qemu32")
    refuse("needs a 64-bit CPU with NX", cpu="qemu64,-nx")


def test_refuses_changed_kernel():
    """One flipped bit anywhere in the kernel or in a program stops the boot."""
    folder, disk = image()
    with folder:
        for at in (100, 100000, 300000):
            shutil.copyfile(IMAGE, disk)
            with open(disk, "r+b") as f:
                f.seek(32 * 512 + at)
                byte = f.read(1)[0]
                f.seek(32 * 512 + at)
                f.write(bytes([byte ^ 1]))
            refuse("KERNEL INTEGRITY FAILURE", disk=disk)


def test_startup_script():
    """/etc/rc runs at boot, but not when others could have written it."""
    folder, disk = image()
    with folder:
        with machine("root", disk=disk) as v:
            v.put("/etc/rc", "echo ran as $(user whoami) > /root/ran\nnet set 10.0.2.44/24 10.0.2.2")
            v.cmd("fw allow tcp 80; fw save")
            v.send("power reboot\n")
            v.proc.wait(10)
        with VM(disk=disk) as v:
            v.login()
            v.check([("cat /root/ran; rm /root/ran", "ran as root (uid 0)"), ("net | grep address", "address   10.0.2.44/24"),
                     ("fw | grep -c 'allow tcp 80'", "1"), ("chmod 666 /etc/rc", "")])
            v.send("power off\n")
            assert v.proc.wait(10) == 0
        with VM(disk=disk) as v:
            v.login()
            v.check([("ls /root", ""), ("fw | grep -c 'allow tcp 80'", "1")])
