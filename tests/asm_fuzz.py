"""Differential test: Monolith's own assembler against GNU as.

Random programs are assembled by both; code, data and label addresses must
come out byte for byte the same.
"""
import os
import random
import struct
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
ASM = os.path.join(ROOT, "build", "host", "asm")

R64 = "rax rcx rdx rbx rsp rbp rsi rdi r8 r9 r10 r11 r12 r13 r14 r15".split()
R32 = "eax ecx edx ebx esp ebp esi edi r8d r9d r10d r11d r12d r13d r14d r15d".split()
R16 = "ax cx dx bx sp bp si di r8w r9w r10w r11w r12w r13w r14w r15w".split()
R8 = "al cl dl bl spl bpl sil dil r8b r9b r10b r11b r12b r13b r14b r15b".split()
REG = {1: R8, 2: R16, 4: R32, 8: R64}
SFX = {1: "b", 2: "w", 4: "l", 8: "q"}
CC = "o no b c nae ae nb nc e z ne nz be na a nbe s ns p pe np po l nge ge nl le ng g nle".split()


class Gen:
    def __init__(self, seed):
        self.r = random.Random(seed)
        self.labels = [f"L{i}" for i in range(12)]

    def reg(self, size):
        return "%" + self.r.choice(REG[size])

    def disp(self):
        return self.r.choice([0, 1, -1, 8, 127, 128, -128, -129, 4096, 0x7fffffff, -0x80000000,
                              self.r.randint(-300, 300)])

    def mem(self):
        r = self.r
        kind = r.randrange(8)
        if kind == 0:
            return f"(%{r.choice(R64)})"
        if kind == 1:
            return f"{self.disp()}(%{r.choice(R64)})"
        if kind in (2, 3):
            index = r.choice([x for x in R64 if x != "rsp"])
            d = r.choice(["", str(self.disp())])
            return f"{d}(%{r.choice(R64)},%{index},{r.choice([1, 2, 4, 8])})"
        if kind == 4:
            index = r.choice([x for x in R64 if x != "rsp"])
            return f"{self.disp()}(,%{index},{r.choice([1, 2, 4, 8])})"
        if kind == 5:
            return r.choice(["var0", "var1+8", "ro0", "zero0-4", "L3", "8+var1"]) + "(%rip)"
        if kind == 6:
            return f"(%{r.choice(R64)},%{r.choice([x for x in R64 if x != 'rsp'])})"
        return f"{self.disp()}(%rip)"

    def imm(self, size):
        r = self.r
        bits = min(size, 4) * 8
        top = 1 << (bits - 1)
        pool = [0, 1, -1, 2, 127, 128, -128, -129, top - 1, -top, r.randint(-top, top - 1)]
        if size < 8:
            pool += [2 * top - 1, 2 * top - 2, 2 * top - 128, 2 * top - 129, r.randint(0, 2 * top - 1)]
        # GNU as truncates values that do not fit; ours reports an error.
        v = r.choice([x for x in pool if x >= -top])
        return "$" + r.choice([str(v), hex(v)])

    def rm(self, size):
        return self.reg(size) if self.r.random() < 0.5 else self.mem()

    def insn(self):
        r = self.r
        size = r.choice([1, 2, 4, 8])
        big = r.choice([2, 4, 8])
        s = SFX[size]
        kind = r.randrange(30)
        if kind < 5:
            op = r.choice("add or adc sbb and sub xor cmp".split())
            form = r.randrange(4)
            if form == 0:
                return f"{op}{s} {self.imm(size)}, {self.rm(size)}"
            if form == 1:
                return f"{op} {self.reg(size)}, {self.rm(size)}"
            if form == 2:
                return f"{op} {self.mem()}, {self.reg(size)}"
            return f"{op} {self.imm(size)}, %{REG[size][0]}"
        if kind < 8:
            form = r.randrange(5)
            if form == 0:
                return f"mov{s} {self.imm(size)}, {self.rm(size)}"
            if form == 1:
                return f"mov {self.reg(size)}, {self.rm(size)}"
            if form == 2:
                return f"mov {self.mem()}, {self.reg(size)}"
            if form == 3:
                return f"movabs ${r.getrandbits(64) - (r.getrandbits(1) << 63)}, {self.reg(8)}"
            return f"mov ${r.choice([0x7fffffff, 0x80000000, 0xffffffff, 1 << 40, -(1 << 31), -(1 << 31) - 1])}, {self.reg(8)}"
        if kind == 8:
            return f"lea {self.mem()}, {self.reg(big)}"
        if kind == 9:
            return r.choice([f"test{s} {self.imm(size)}, {self.rm(size)}",
                             f"test {self.reg(size)}, {self.rm(size)}",
                             f"test {self.mem()}, {self.reg(size)}"])
        if kind == 10:
            return r.choice([f"xchg {self.reg(size)}, {self.rm(size)}",
                             f"xchg {self.mem()}, {self.reg(size)}",
                             f"xchg %{REG[big][0]}, {self.reg(big)}",
                             f"xchg {self.reg(big)}, %{REG[big][0]}"])
        if kind in (11, 12):
            op = r.choice("not neg mul imul div idiv inc dec".split())
            return f"{op}{s} {self.rm(size)}"
        if kind == 13:
            return r.choice([f"imul {self.rm(big)}, {self.reg(big)}",
                             f"imul {self.imm(big)}, {self.rm(big)}, {self.reg(big)}",
                             f"imul {self.imm(big)}, {self.reg(big)}"])
        if kind in (14, 15):
            op = r.choice("rol ror rcl rcr shl sal shr sar".split())
            return r.choice([f"{op}{s} ${r.choice([1, 2, 31, 63, 255])}, {self.rm(size)}",
                             f"{op}{s} %cl, {self.rm(size)}", f"{op}{s} {self.rm(size)}"])
        if kind == 16:
            op = r.choice(["shld", "shrd"])
            return f"{op} {r.choice(['$5', '%cl', '$1'])}, {self.reg(big)}, {self.rm(big)}"
        if kind in (17, 18):
            return r.choice([f"push {self.reg(8)}", f"pop {self.reg(8)}", f"pushq {self.mem()}",
                             f"popq {self.mem()}", f"push ${r.choice([0, 127, 128, -128, -129, 70000])}",
                             f"pushq ${r.randint(-200, 200)}"])
        if kind == 19:
            return r.choice([f"call *{self.reg(8)}", f"jmp *{self.reg(8)}", f"call *{self.mem()}",
                             f"jmp *{self.mem()}", f"call {r.choice(self.labels)}"])
        if kind == 20:
            return f"set{r.choice(CC)} {self.rm(1)}"
        if kind == 21:
            sf = r.choice(["", SFX[big]])
            return f"cmov{r.choice(CC)}{sf} {self.rm(big)}, {self.reg(big)}"
        if kind == 22:
            a, b = r.choice([(1, 2), (1, 4), (1, 8), (2, 4), (2, 8)])
            return f"mov{r.choice('zs')}{SFX[a]}{SFX[b]} {self.rm(a)}, {self.reg(b)}"
        if kind == 23:
            return r.choice([f"movslq {self.rm(4)}, {self.reg(8)}", f"bswap {self.reg(r.choice([4, 8]))}",
                             f"{r.choice(['bsf', 'bsr', 'popcnt', 'tzcnt', 'lzcnt'])} {self.rm(big)}, {self.reg(big)}"])
        if kind == 24:
            op = r.choice(["bt", "bts", "btr", "btc"])
            return r.choice([f"{op}{SFX[big]} ${r.randrange(64)}, {self.rm(big)}",
                             f"{op} {self.reg(big)}, {self.rm(big)}"])
        if kind == 25:
            op = r.choice(["xadd", "cmpxchg"])
            m = self.mem()
            return r.choice([f"{op} {self.reg(size)}, {self.rm(size)}", f"lock {op} {self.reg(size)}, {m}",
                             f"lock; inc{s} {m}"])
        if kind == 26:
            return r.choice("ret|ret $16|nop|leave|cltq|cqto|cltd|cwtl|cbtw|cwtd|syscall|int $0x80|int3|ud2|cpuid|"
                            "rdtsc|pause|cld|std|clc|stc|cmc|hlt|cli|sti|pushfq|popfq|lahf|sahf|cdqe|cqo|cdq|"
                            "mfence|lfence|sfence|leaveq|retq".split("|"))
        if kind == 27:
            return r.choice(["", "rep ", "repne ", "repe "]) + r.choice(["movs", "stos", "lods", "scas", "cmps"]) + s
        if kind == 28:
            hi, lo = r.choice(["ah", "bh", "ch", "dh"]), r.choice(["al", "bl", "cl", "dl"])
            return r.choice([f"mov %{hi}, %{lo}", f"mov %{lo}, %{hi}", f"add $3, %{hi}", f"movzbl %{hi}, %eax",
                             f"xchg %{hi}, %{lo}", f"test %{hi}, %{hi}", f"mov $7, %{hi}", f"mov %{hi}, 5(%rsi)"])
        return ".byte " + ", ".join(str(r.randint(-128, 255)) for _ in range(r.randrange(1, 60)))

    def jump(self, last):
        r = self.r
        t = r.choice(self.labels + ["1b", "1f", "2f", "2b"])
        if t[1] == "b" and int(t[0]) not in last:
            t = "1f"
        return f"{r.choice(['jmp'] + ['j' + c for c in CC])} {t}"

    def program(self, n):
        r = self.r
        out = [".text", ".globl _start", "_start:", ".set K, 40", "M = K*3 + (7<<2) - 1"]
        places = sorted(r.sample(range(n), len(self.labels)))
        order = self.labels[:]
        r.shuffle(order)
        where = dict(zip(places, order))
        last = set()
        for i in range(n):
            if i in where:
                out.append(f"{where[i]}:")
            x = r.random()
            if x < 0.05:
                d = r.choice([1, 2])
                last.add(d)
                out.append(f"{d}:")
            elif x < 0.30:
                out.append("    " + self.jump(last))
            elif x < 0.32:
                out.append(r.choice(["    add $K, %eax", "    cmpq $M-K, 8(%rsp)", "    mov $L1-L0, %ecx",
                                     "    movb $'\\n', (%rax); movb $'a', %al # note", "    add $later, %eax",
                                     "    lea . + 4(%rip), %rax"]))
            else:
                out.append("    " + self.insn())
        out += ["1:", "2:", "ret", ".set later, 5", ".data", "var0: .long 1, -2, 0x7fffffff", ".balign 8",
                "var1: .quad 1<<40, -1, L5-L2, K|1, 7%4", "  .word 65535, -32768", "  .asciz \"a\\tb\\n\\\"q\\\\ \\101\\x41;#\"",
                ".p2align 4", ".byte 'x', '\\n', ~0 & 0xff", ".section .rodata", "ro0: .ascii \"one\", \"two\"",
                ".zero 5", ".space 3, 0xcc", "dif: .long var1-var0, dif-ro0", ".bss", ".skip 3", ".balign 16",
                "zero0: .skip 100"]
        return "\n".join(out) + "\n"


def compare(seed, work, n=400):
    base = os.path.join(work, str(seed))
    with open(base + ".s", "w") as f:
        f.write(Gen(seed).program(n))
    p = subprocess.run([ASM, "-o", base + ".mine", base + ".s"], capture_output=True, text=True)
    if p.returncode:
        return f"seed {seed}: asm failed: {(p.stdout + p.stderr)[:400]}"
    mine = open(base + ".mine", "rb").read()
    phnum = struct.unpack_from("<H", mine, 56)[0]
    seg = [struct.unpack_from("<IIQQQQQQ", mine, 64 + 56 * i) for i in range(phnum)]
    text0 = 64 + 56 * phnum
    subprocess.run(["as", "-o", base + ".o", base + ".s"], check=True)
    ends = seg[2][3] + seg[2][5]
    bss = (ends + 15) & ~15
    # GNU ld cannot place .bss below its own alignment, so take the address
    # of zero0 from the reference output instead of forcing it.
    script = (f"SECTIONS {{ .text {text0:#x} : {{ *(.text) }} .rodata {seg[1][3]:#x} : {{ *(.rodata) }} "
              f".data {seg[2][3]:#x} : SUBALIGN(1) {{ *(.data) }} .bss {bss:#x} : SUBALIGN(1) {{ *(.bss) }} }}")
    with open(base + ".ld", "w") as f:
        f.write(script)
    subprocess.run(["ld", "-T", base + ".ld", "-o", base + ".ref", base + ".o"], check=True, capture_output=True)
    got = {".text": mine[text0:seg[0][5]], ".rodata": mine[seg[1][2]:seg[1][2] + seg[1][5]],
           ".data": mine[seg[2][2]:seg[2][2] + seg[2][5]]}
    for name, have in got.items():
        subprocess.run(["objcopy", "-O", "binary", "-j", name, base + ".ref", base + name], check=True)
        want = open(base + name, "rb").read()
        if want != have:
            at = next((i for i, (a, b) in enumerate(zip(want, have)) if a != b), min(len(want), len(have)))
            listing = subprocess.run([ASM, "-l", "-o", base + ".mine", base + ".s"], capture_output=True, text=True).stdout
            addr, line = {".text": text0, ".rodata": seg[1][3], ".data": seg[2][3]}[name] + at, "?"
            for row in listing.splitlines():
                try:
                    a = int(row[:5], 16)
                except ValueError:
                    continue
                if a <= addr:
                    line = row
            return (f"seed {seed}: {name}+{at:#x} (address {addr:#x}): GNU {want[at:at + 12].hex(' ')}, "
                    f"ours {have[at:at + 12].hex(' ')}\n    {line}")
    return None


def run(count, first=0):
    with tempfile.TemporaryDirectory(prefix="monolith-asm-") as work:
        with ThreadPoolExecutor(max_workers=4) as pool:
            return [e for e in pool.map(lambda s: compare(s, work), range(first, first + count)) if e]


if __name__ == "__main__":
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 100
    bad = run(count)
    print("\n".join(bad[:8]))
    print(f"{count - len(bad)} of {count} programs identical")
    sys.exit(bool(bad))
