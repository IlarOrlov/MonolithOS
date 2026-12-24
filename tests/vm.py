"""Drive a Monolith virtual machine through its serial console."""
import contextlib
import json
import os
import re
import select
import selectors
import shutil
import socket
import subprocess
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
IMAGE = os.path.join(ROOT, "build", "monolith.img")
QEMU = os.environ.get("QEMU", "qemu-system-x86_64")
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")
PROMPT = re.compile(r"[a-z0-9_-]+@monolith:[^\n]*[$#] $")


class Timeout(Exception):
    pass


class VM:
    """One QEMU instance.  The disk is a private copy unless `disk` is given."""

    def __init__(self, cpu="max", mem="256M", net=True, disk=None, hostfwd="", extra=(), wire=None):
        self.tmp = tempfile.mkdtemp(prefix="monolith-")
        if disk is None:
            disk = os.path.join(self.tmp, "disk.img")
            shutil.copyfile(IMAGE, disk)
        self.disk = disk
        args = [QEMU, "-m", mem, "-cpu", cpu, "-display", "none", "-serial", "stdio",
                "-monitor", "none", "-no-reboot", "-qmp", f"unix:{self.tmp}/qmp,server=on,wait=off"]
        if disk:
            args += ["-drive", f"file={disk},format=raw,if=ide"]
        if wire:
            args += wire.qemu
        elif net:
            args += ["-netdev", f"user,id=n0{hostfwd}", "-device", "e1000,netdev=n0"]
        else:
            args += ["-nic", "none"]
        self.proc = subprocess.Popen(args + list(extra), stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        os.set_blocking(self.proc.stdout.fileno(), False)
        self.sel = selectors.DefaultSelector()
        self.sel.register(self.proc.stdout, selectors.EVENT_READ)
        self.log = ""       # everything received, escape sequences removed
        self.raw = ""       # a possibly incomplete escape sequence
        self.pos = 0
        self.screen = None  # a Screen that should see the raw output

    def pump(self, wait):
        if self.sel.select(wait):
            data = self.proc.stdout.read()
            if data:
                if self.screen:
                    self.screen.feed(data.decode("latin-1"))
                text = ANSI.sub("", self.raw + data.decode("latin-1"))
                cut = text.rfind("\x1b")
                self.raw = text[cut:] if cut >= 0 else ""
                self.log += (text[:cut] if cut >= 0 else text).replace("\r", "")
                return True
            if data == b"":
                time.sleep(min(wait, 0.05))
        return False

    def expect(self, pattern, timeout=15):
        """Wait for a regular expression in new output; return text before it."""
        rx = pattern if hasattr(pattern, "search") else re.compile(pattern)
        end = time.time() + timeout
        while True:
            text = self.log[self.pos:]
            m = rx.search(text)
            if m:
                self.pos += m.end()
                self.match = m
                return text[:m.start()]
            if "KERNEL PANIC" in text:
                self.pump(0.5)
                raise AssertionError("kernel panic:\n" + self.log[-1500:])
            left = end - time.time()
            if left <= 0:
                raise Timeout(f"waiting for {rx.pattern!r}; got:\n{text[-1500:]}")
            self.pump(min(left, 0.5))

    def send(self, text):
        data, pipe = text.encode("latin-1"), self.proc.stdin.fileno()
        while data:                 # the echo has to be read meanwhile
            if select.select([], [pipe], [], 0)[1]:
                data = data[os.write(pipe, data[:4096]):]
            else:
                self.pump(0.05)

    def settle(self, quiet=0.15, timeout=5):
        """Wait until no output arrives for a moment."""
        end = time.time() + timeout
        while time.time() < end and self.pump(quiet):
            pass
        self.pos = len(self.log)

    def cmd(self, line, timeout=15):
        """Run one shell command and return its output."""
        self.send(line + "\n")
        for _ in range(line.count("\n") + 1):  # long lines are redrawn while
            self.expect(r"\n", timeout)        # they are typed: skip that
        return self.expect(PROMPT, timeout)

    def put(self, path, text):
        """Create a text file by typing it into cat."""
        self.send(f"echo ready; cat > {path}\n")     # typed too early, the text
        self.expect(r"\nready\n")                     # would not be echoed
        for line in text.rstrip("\n").split("\n"):
            self.send(line + "\n")
            self.expect(r"\n")
        self.send("\x04")
        self.expect(PROMPT)

    def setup(self, root_pw="rootpassword", user="alice", user_pw="alicepassword"):
        self.expect(r"New password for root: ")
        self.send(root_pw + "\n")
        self.expect(r"Repeat password: ")
        self.send(root_pw + "\n")
        self.expect(r"skip\): ")
        self.send(user + "\n")
        self.expect(r"New password for \w+: ")
        self.send(user_pw + "\n")
        self.expect(r"Repeat password: ")
        self.send(user_pw + "\n")
        self.expect(r"Setup complete")

    def login(self, name="root", password="rootpassword"):
        self.expect(r"monolith login: ")
        self.send(name + "\n")
        self.expect(r"Password: ")
        self.send(password + "\n")
        self.expect(PROMPT)

    def monitor(self, name, **arguments):
        """Give an order to QEMU itself."""
        with socket.socket(socket.AF_UNIX) as s:
            s.connect(os.path.join(self.tmp, "qmp"))
            stream = s.makefile("rw")
            stream.readline()
            for order in ({"execute": "qmp_capabilities"}, {"execute": name, "arguments": arguments}):
                stream.write(json.dumps(order) + "\n")
                stream.flush()
                while "return" not in (reply := json.loads(stream.readline())):
                    assert "error" not in reply, reply
            return reply["return"]

    def vga(self):
        """The text on the monitor, below the status bar."""
        dump = self.monitor("human-monitor-command", **{"command-line": "xp /1920hx 0xb80a0"})
        cells = [chr(int(x, 16) & 255) for line in dump.splitlines() for x in line.split(":")[1].split()]
        return "\n".join("".join(cells[r * 80:r * 80 + 80]).rstrip() for r in range(24))

    def close(self):
        if self.proc.poll() is None:
            self.proc.kill()
        self.proc.wait()
        shutil.rmtree(self.tmp, ignore_errors=True)

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()

    def answer(self, line, *answers, timeout=20):
        """Run a command that asks questions."""
        self.send(line + "\n")
        self.expect(r"\n")
        for text in answers:
            self.expect(r"(assword|record|Repeat)[^:\n]*: ", timeout)
            self.send(text + "\n")
        return self.expect(PROMPT, timeout).strip()

    def check(self, rows, timeout=15):
        """Each row is a command and its exact output, or a pattern for it."""
        wrong = []
        for command, want in rows:
            got = self.cmd(command, timeout).strip("\n")
            if want.search(got) if hasattr(want, "search") else got == want:
                continue
            want = getattr(want, "pattern", want)
            wrong.append(f"$ {command}\n  got  {got!r}\n  want {want!r}")
        assert not wrong, "\n".join(wrong)


@contextlib.contextmanager
def machine(user="alice", **options):
    """A freshly installed system with somebody logged in."""
    with VM(**options) as v:
        v.setup()
        v.login(user, user + "password")
        yield v


def image():
    """A private copy of the disk image that outlives its virtual machine."""
    folder = tempfile.TemporaryDirectory(prefix="monolith-")
    path = os.path.join(folder.name, "disk.img")
    shutil.copyfile(IMAGE, path)
    return folder, path
