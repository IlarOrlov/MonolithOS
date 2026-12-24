#!/usr/bin/env python3
"""Monolith's test suite.  It boots the real image in QEMU and uses it the way
a person, a network peer or an attacker would.

    run.py [-l] [-j JOBS] [NAME...]     run the tests whose name contains NAME

Every function called test_* in the test_*.py files next to this one is a test.
Each gets its own process and its own virtual machines, so they run side by
side.  QEMU=/path/to/qemu-system-x86_64 selects another emulator.
"""
import argparse
import concurrent.futures
import glob
import importlib
import multiprocessing
import os
import shutil
import sys
import time
import traceback

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)


def find():
    tests = []
    for path in sorted(glob.glob(os.path.join(HERE, "test_*.py"))):
        module = os.path.basename(path)[:-3]
        tests += [(module, name) for name in vars(importlib.import_module(module)) if name.startswith("test_")]
    return tests


def run(test):
    module, name = test
    start = time.time()
    try:
        getattr(importlib.import_module(module), name)()
        return "", time.time() - start
    except BaseException:
        return traceback.format_exc(), time.time() - start


def main():
    parser = argparse.ArgumentParser(description="Monolith's test suite")
    parser.add_argument("-l", action="store_true", help="list the tests")
    parser.add_argument("-j", type=int, metavar="JOBS", help="how many run side by side",
                        default=max(1, min(6, (os.cpu_count() or 2) - 2)))
    parser.add_argument("name", nargs="*")
    options = parser.parse_args()
    tests = [t for t in find() if not options.name or any(n in ":".join(t) for n in options.name)]
    if options.l:
        for module, name in tests:
            text = getattr(importlib.import_module(module), name).__doc__ or ""
            print(f"{name[5:]:24} {' '.join(text.split())}")
        return 0
    from vm import IMAGE, QEMU
    if not shutil.which(QEMU):
        sys.exit(f"{QEMU} not found: install QEMU or set QEMU=/path/to/it")
    if not os.path.exists(IMAGE):
        sys.exit("build/monolith.img not found: run make first")

    start, failed, times = time.time(), [], {}
    context = multiprocessing.get_context("spawn")
    with concurrent.futures.ProcessPoolExecutor(options.j, mp_context=context) as pool:
        jobs = {pool.submit(run, test): test for test in tests}
        for job in concurrent.futures.as_completed(jobs):
            name = jobs[job][1][5:]
            error, times[name] = job.result()
            print(f"{'FAIL' if error else 'pass'}  {name:24} {times[name]:5.1f} s", flush=True)
            if error:
                failed.append((name, error))
    for name, error in failed:
        print(f"\n--- {name}\n{error}")
    print(f"\n{len(tests) - len(failed)} passed, {len(failed)} failed in {time.time() - start:.0f} s")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
