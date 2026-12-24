#!/usr/bin/env python3
"""Take the pictures in docs/: use the system, then save what the screen shows."""
import os
import struct
import sys
import time
import zlib

from vm import ROOT, machine


FACTORIAL = """    .text
_start: mov $4, %edi
    call fact
    mov %rax, result(%rip)
    xor %edi, %edi
    mov $SYS_EXIT, %eax
    syscall
fact: cmp $1, %edi
    jbe one
    push %rdi
    dec %edi
    call fact
back: pop %rdi
    imul %rdi, %rax
    ret
one: mov $1, %eax
    ret
    .bss
result: .skip 8
"""


def png(path, ppm):
    """The binary PPM file that QEMU writes, as PNG."""
    _, size, _, pixels = ppm.split(b"\n", 3)
    width, height = map(int, size.split())
    rows = b"".join(b"\0" + pixels[y * width * 3:(y + 1) * width * 3] for y in range(height))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        for kind, data in ((b"IHDR", struct.pack("!IIBBBBB", width, height, 8, 2, 0, 0, 0)),
                           (b"IDAT", zlib.compress(rows, 9)), (b"IEND", b"")):
            f.write(struct.pack("!I", len(data)) + kind + data + struct.pack("!I", zlib.crc32(kind + data)))


def main(folder):
    with machine() as v:
        def picture(name):
            v.settle(0.4)
            path = os.path.join(v.tmp, "screen.ppm")
            v.monitor("screendump", filename=path)
            with open(path, "rb") as f:
                png(os.path.join(folder, name + ".png"), f.read())
        time.sleep(1)
        v.cmd("asm -e > hello.s; echo 'the launch codes' > plan")
        v.cmd("clear; mono")
        v.cmd("asm hello.s && ./hello world; sandbox -c none cat plan")
        v.cmd("sectest | grep passed", 30)
        picture("overview")
        v.send("clear; edit hello.s\n")
        v.settle()
        picture("editor")
        v.send("\x11")
        v.settle()
        v.cmd("clear; dis hello | head -n 9; trace ./hello 2>&1 | tail -n 4")
        v.cmd("ps")
        picture("tools")
        v.put("fact.s", FACTORIAL)
        v.send("clear; asm fact.s; dbg ./fact\n")
        for command in "b back", "c", "k", "d", "w result", "p *result":
            v.expect("dbg> ")
            v.send(command + "\n")
        v.expect("dbg> ")
        picture("dbg")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, "docs"))
