"""A minimal 80x24 terminal, enough to see what full-screen programs draw."""
import re

SEQ = re.compile(r"\x1b\[([0-9;?]*)([A-Za-z])")


class Screen:
    def __init__(self, rows=24, cols=80):
        self.rows, self.cols = rows, cols
        self.cells = [[" "] * cols for _ in range(rows)]
        self.attrs = [["0"] * cols for _ in range(rows)]
        self.r = self.c = 0
        self.attr = "0"
        self.rest = ""
        self.scrolled = 0

    def feed(self, text):
        text = self.rest + text
        self.rest = ""
        i = 0
        while i < len(text):
            ch = text[i]
            if ch == "\x1b":
                m = SEQ.match(text, i)
                if not m:
                    if len(text) - i < 16:
                        self.rest = text[i:]
                        return
                    i += 1
                    continue
                self.escape(m.group(1), m.group(2))
                i = m.end()
                continue
            i += 1
            if ch == "\n":
                self.down()
            elif ch == "\r":
                self.c = 0
            elif ch == "\b":
                if self.c > 0:
                    self.c -= 1
                elif self.r > 0:
                    self.r, self.c = self.r - 1, self.cols - 1
            elif ch == "\t":
                self.c = min((self.c // 8 + 1) * 8, self.cols - 1)
            elif ch >= " ":
                if self.c >= self.cols:
                    self.c = 0
                    self.down()
                self.cells[self.r][self.c] = ch
                self.attrs[self.r][self.c] = self.attr
                self.c += 1

    def down(self):
        if self.r < self.rows - 1:
            self.r += 1
            return
        self.scrolled += 1
        self.cells = self.cells[1:] + [[" "] * self.cols]
        self.attrs = self.attrs[1:] + [["0"] * self.cols]

    def escape(self, args, cmd):
        n = [int(x or 0) for x in args.strip("?").split(";")] if args else [0]
        if cmd != "m":
            self.c = min(self.c, self.cols - 1)     # a full row wraps later
        if cmd == "H":
            self.r = min(max(n[0], 1), self.rows) - 1
            self.c = min(max(n[1] if len(n) > 1 else 1, 1), self.cols) - 1
        elif cmd == "J":
            start = 0 if n[0] == 2 else self.r * self.cols + self.c
            for i in range(start, self.rows * self.cols):
                self.cells[i // self.cols][i % self.cols] = " "
        elif cmd == "K":
            for i in range(self.c, self.cols):
                self.cells[self.r][i] = " "
        elif cmd == "C":
            self.c = min(self.cols - 1, self.c + max(n[0], 1))
        elif cmd == "D":
            self.c = max(0, self.c - max(n[0], 1))
        elif cmd == "m":
            self.attr = args or "0"

    def line(self, row):
        return "".join(self.cells[row]).rstrip()

    def text(self):
        return "\n".join(self.line(r) for r in range(self.rows))
