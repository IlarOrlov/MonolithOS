#!/usr/bin/env python3
"""Compare Monolith's diff, built for this computer, with GNU diff.

    diff_fuzz.py [COUNT]    COUNT pairs of random files

The output has to turn the first file into the second one, with no more
changed lines than GNU diff --minimal needs.
"""
import concurrent.futures
import os
import random
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIFF = os.path.join(ROOT, "build", "host", "diff")


def files(rnd):
    """Two versions of a text with many equal lines."""
    words = [rnd.choice(["", "a", "b", "}", "    ret", "x" * 300]) + str(rnd.randrange(3)) for _ in range(rnd.choice([1, 2, 5, 40]))]
    old = [rnd.choice(words) for _ in range(rnd.choice([0, 1, 2, 8, 30, 200]))]
    new = list(old) if rnd.random() < 0.8 else [rnd.choice(words) for _ in range(rnd.randrange(40))]
    for _ in range(rnd.choice([0, 1, 1, 3, 20])):
        at, size = rnd.randrange(len(new) + 1), rnd.choice([1, 1, 2, 9])
        if rnd.random() < 0.5:
            del new[at:at + size]
        else:
            new[at:at] = [rnd.choice(words) for _ in range(size)]
    ends = [rnd.choice(["\n", "\n", "\n", ""]) for _ in range(2)]
    return ["\n".join(lines) + (end if lines else "") for lines, end in zip((old, new), ends)]


def patch(old, output):
    """Apply unified diff output strictly: each line must be where it says."""
    lines, source, result, at = output.split("\n"), old.splitlines(True), [], 0
    assert lines[0].startswith("--- ") and lines[1].startswith("+++ ") and lines[-1] == "", lines[:2]
    i = 2
    while i < len(lines) - 1:
        m = re.fullmatch(r"@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@", lines[i])
        assert m, lines[i]
        first, count, new_first, new_count = (int(x) if x is not None else 1 for x in m.groups())
        start = first - 1 if count else first
        assert start >= at, "hunks overlap"
        result += source[at:start]
        assert len(result) == (new_first - 1 if new_count else new_first), "wrong line number"
        before, at, i, goal = at, start, i + 1, len(result) + new_count
        context, lead = 0, None
        while i < len(lines) - 1 and not lines[i].startswith("@@"):
            sign, text = lines[i][0], lines[i][1:] + "\n"
            i += 1
            if lines[i].startswith("\\"):
                text, i = text[:-1], i + 1
            if sign in " -":
                assert source[at] == text, (source[at], text)
                at += 1
            if sign in " +":
                result.append(text)
            if sign != " " and lead is None:
                lead = context
            context = context + 1 if sign == " " else 0
            assert context <= 6, "too much context"
        assert at == start + count and len(result) == goal, "wrong number of lines"
        assert lead == 3 or lead < 3 and start == before, "context in front"
        assert context == 3 or context < 3 and at == len(source), "context behind"
    return "".join(result + source[at:])


def changes(output):
    return sum(line[0] in "+-" for line in output.split("\n")[2:] if line)


def check(seed):
    old, new = files(random.Random(seed))
    with tempfile.TemporaryDirectory() as folder:
        names = [os.path.join(folder, n) for n in "ab"]
        for name, text in zip(names, (old, new)):
            with open(name, "w") as f:
                f.write(text)
        mine = subprocess.run([DIFF] + names, capture_output=True, text=True)
        gnu = subprocess.run(["diff", "-U3", "--minimal"] + names, capture_output=True, text=True)
    assert mine.returncode == gnu.returncode, (seed, mine.returncode, gnu.returncode, mine.stderr)
    if old == new:
        assert mine.stdout == "", seed
        return
    try:
        assert patch(old, mine.stdout) == new, "wrong result"
        assert changes(mine.stdout) == changes(gnu.stdout), f"{changes(mine.stdout)} changes, GNU {changes(gnu.stdout)}"
    except (AssertionError, IndexError) as error:
        raise AssertionError(f"seed {seed}: {error}\n{mine.stdout[-1500:]}") from None


if __name__ == "__main__":
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        for _ in pool.map(check, range(count)):
            pass
    print(count, "pairs of files, all correct")
