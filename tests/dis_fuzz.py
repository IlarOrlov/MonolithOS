#!/usr/bin/env python3
"""Differential test of the disassembler: what dis prints must assemble, with
GNU as, to the very bytes it was shown.

    dis_fuzz.py [COUNT]        COUNT random programs, then Monolith's own code
    dis_fuzz.py -f FILE...     executable code of other ELF files, compared
                               where objdump finds integer instructions
"""
import os
import random
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import asm_fuzz

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIS = os.path.join(ROOT, "build/host/dis")
LINE = re.compile(r"^ *([0-9a-f]+)[ >] {2}(?:[0-9a-f]{2} |   ){8}[ +](.*)$")
LONG = re.compile(rb"[\x40-\x4f]?(\x68|\x69|\x81|[\x05\x0d\x15\x1d\x25\x2d\x35\x3d]....$)", re.S)
BRANCH = re.compile(r"^(j\w+|call|loop\w*) (0x)?([0-9a-f]+)$")


def disassemble(path):
    """[(address, text)] in file order."""
    text = subprocess.run([DIS, path], capture_output=True, check=True).stdout.decode("latin-1")
    out = []
    for line in text.splitlines():
        m = LINE.match(line)
        if m:
            out.append((int(m.group(1), 16), m.group(2).split("    # ")[0]))
    return out


def assemble(texts, work, name):
    """Machine code of every line; None where GNU as rejects it."""
    src, obj = f"{work}/{name}.s", f"{work}/{name}.o"
    bad = set()
    while True:
        with open(src, "w") as f:
            f.write(".text\n")
            for i, t in enumerate(texts):
                f.write(f"L{i}: {'' if i in bad else t}\n")
            f.write(f"L{len(texts)}:\n.section .len,\"\",@progbits\n")
            for i in range(len(texts)):
                f.write(f".long L{i+1}-L{i}\n")
        r = subprocess.run(["as", "-o", obj, src], capture_output=True, text=True)
        if r.returncode == 0:
            break
        new = {int(m) - 2 for m in re.findall(r":(\d+): Error", r.stderr)} - bad
        if not new:
            raise RuntimeError(r.stderr[:500])
        bad |= new
    parts = []
    for section in (".text", ".len"):
        subprocess.run(["objcopy", "-O", "binary", "-j", section, "--set-section-flags",
                        f"{section}=alloc", obj, f"{obj}{section}"], check=True)
        with open(f"{obj}{section}", "rb") as f:
            parts.append(f.read())
    code, lens, pos = parts[0], parts[1], 0
    out = []
    for i in range(len(texts)):
        n = int.from_bytes(lens[4 * i:4 * i + 4], "little")
        out.append(None if i in bad else code[pos:pos + n])
        pos += n
    return out


def check(lines, code, base, work, name, only=None):
    """Compare (address, text) with the bytes; returns (checked, problems)."""
    problems, todo = [], []
    for i, (addr, text) in enumerate(lines):
        end = lines[i + 1][0] if i + 1 < len(lines) else base + len(code)
        have = code[addr - base:end - base]
        if only is not None and only.get(addr) != len(have):
            if addr in only:
                problems.append((addr, text, have, f"objdump: {only[addr]} bytes"))
            continue
        if text.startswith((".byte", "nop")) or text == "xchg %ax, %ax":
            continue                    # padding has several spellings
        m = BRANCH.match(text)
        if m:
            size = 1 if have[0] in range(0x70, 0x80) or have[0] in (0xEB, 0xE0, 0xE1, 0xE2, 0xE3) else 4
            want = end + int.from_bytes(have[-size:], "little", signed=True)
            if int(m.group(3), 16) != want & (1 << 64) - 1:
                problems.append((addr, text, have, f"target {want:#x}"))
            continue
        if LONG.match(have) and -128 <= int.from_bytes(have[-4:], "little", signed=True) < 128:
            continue                    # GNU as would have used one byte
        todo.append((addr, text, have))
    for (addr, text, have), got in zip(todo, assemble([t for _, t, _ in todo], work, name)):
        if got != have and got != have[1::-1] + have[2:]:   # "lock" and 66 commute
            problems.append((addr, text, have, got.hex(" ") if got is not None else "rejected"))
    return len(todo), problems


def fuzz(seed, work):
    base = f"{work}/p{seed}"
    with open(base + ".s", "w") as f:   # without the random data in between
        f.write(re.sub(r"(?m)^ *\.byte .*$", "", asm_fuzz.Gen(seed).program(400)))
    subprocess.run(["as", "-o", base + ".o", base + ".s"], check=True, capture_output=True)
    subprocess.run(["ld", "-o", base, base + ".o"], check=True, capture_output=True)
    return whole(base, work, False)


def junk(seed, work):
    """Random bytes: every byte must be accounted for, in order."""
    code = random.Random(seed).randbytes(20000)
    with open(f"{work}/j{seed}", "wb") as f:
        f.write(code)
    lines = disassemble(f"{work}/j{seed}")
    steps = [b[0] - a[0] for a, b in zip(lines, lines[1:] + [(len(code), "")])]
    if lines[0][0] != 0 or not all(0 < n <= 24 for n in steps):
        return 0, [(0, "junk", b"", "addresses out of step")]
    return 0, []


def kernel(work):
    """The kernel's code alone: its segment also holds the /bin images."""
    raw = f"{work}/kernel.text"
    subprocess.run(["objcopy", "-O", "binary", "-j", ".text", os.path.join(ROOT, "build/kernel.elf"), raw], check=True)
    with open(raw, "rb") as f:
        code = f.read()
    return check(disassemble(raw), code, 0, work, "kernel")


def segments(path):
    with open(path, "rb") as f:
        data = f.read()
    off, num = int.from_bytes(data[32:40], "little"), int.from_bytes(data[56:58], "little")
    for i in range(num):
        ph = data[off + 56 * i:off + 56 * i + 56]
        q = [int.from_bytes(ph[k:k + 8], "little") for k in range(8, 56, 8)]
        if ph[0] == 1 and ph[4] & 1:
            yield q[1], data[q[0]:q[0] + q[3]]


def objdump(path):
    """{address: length} of the integer instructions objdump finds."""
    text = subprocess.run(["objdump", "-d", "--no-show-raw-insn", "-w", path], capture_output=True, text=True).stdout
    addrs = []
    for line in text.splitlines():
        m = re.match(r"^ +([0-9a-f]+):\t(.*)$", line)
        if m:
            addrs.append((int(m.group(1), 16), m.group(2)))
    out = {}
    skip = re.compile(r"%[xyzk]mm|%k\d|%st|%mm|^f|\(bad\)|^(v|prefetch|data16|addr32|cs |ds |es |ss |rex|notrack|bnd|"
                      r"xsave|xrstor|ldmxcsr|stmxcsr|emms|nop|xchg +%ax|rdfsbase|rdgsbase|incssp|rdssp|cet|hint|"
                      r"andn|bls|bextr|mulx|sarx|shlx|shrx|rorx|pdep|pext|crc32|movbe|xabort|xbegin|xend|xtest|tpause|umwait|umonitor)")
    for (a, t), (b, _) in zip(addrs, addrs[1:]):
        if not skip.search(t):
            out[a] = b - a
    return out


def whole(path, work, foreign):
    lines = disassemble(path)
    n = 0
    problems = []
    only = objdump(path) if foreign else None
    for k, (base, code) in enumerate(segments(path)):
        mine = [x for x in lines if base <= x[0] < base + len(code)]
        c, p = check(mine, code, base, work, f"{os.path.basename(path)}-segment{k}", only)
        n += c
        problems += p
    return n, problems


def main():
    args = sys.argv[1:]
    with tempfile.TemporaryDirectory(prefix="monolith-") as work, ThreadPoolExecutor(os.cpu_count()) as pool:
        if args and args[0] == "-f":
            jobs = [(p, pool.submit(whole, p, work, True)) for p in args[1:]]
        else:
            count = int(args[0]) if args else 200
            jobs = [(f"random program {s}", pool.submit(fuzz, s, work)) for s in range(count)]
            jobs += [(f"junk {s}", pool.submit(junk, s, work)) for s in range(count // 4)]
            bins = os.path.join(ROOT, "build/bin")
            files = [os.path.join(bins, p) for p in sorted(os.listdir(bins))]
            jobs.append(("kernel", pool.submit(kernel, work)))
            jobs += [(p, pool.submit(whole, p, work, False)) for p in files]
        total = bad = shown = 0
        for name, job in jobs:
            n, problems = job.result()
            total += n
            bad += len(problems)
            for addr, text, have, got in problems[:3]:
                shown += 1
                if shown <= 40:
                    print(f"{os.path.basename(name)} {addr:#x}: {have.hex(' ')}  shown as '{text}'  -> {got}")
        print(f"{total} instructions checked, {bad} differ")
        return bad != 0


if __name__ == "__main__":
    sys.exit(main())
