#!/usr/bin/env python3
"""Run every gate of `make ci` in several clean worktrees at once.

    make ci-parallel                         # all gates, 4 worktrees
    tools/ci_parallel.py -j 2                # fewer
    tools/ci_parallel.py --only fmt-check --only relax-test
    tools/ci_parallel.py --list              # the groups, runs nothing
    tools/ci_parallel.py --check             # the groups cover the recipes, runs nothing

What it does that `make ci` does not:
  * A red gate does not stop the gates after it.
  * It tests HEAD in a clean checkout. Uncommitted changes are NOT tested (it says so), and a gate that
    only passes because of a file left in build/ goes red here.
  * Each worktree has its own build/ and generated headers, so gates in different worktrees cannot
    overwrite each other's files. Inside one worktree gates run one at a time.

The gate list is read from the `ci:`, `qemu-integration:` and `cross-exec-oracle:` recipes, so it cannot
go stale. Those three are replaced by the gates they call; any other line in them is an error. Only the
grouping lives here: a new gate joins the group of the gate before it in the recipe.

Green means every gate has exactly one result and it is rc=0. A gate with no result (its worker died)
is red. Exit status: 0 green, 1 red, 2 could not run.

There is no timeout, on purpose: some gates change host/ and put it back when they end.
Logs and results.tsv stay in build/ci-parallel/. The worktrees are removed after a green run and kept
after a red one, so a red gate can be run again alone: `make -C build/ci-parallel/wtN GATE`.
"""
import argparse
import fcntl
import os
import re
import shutil
import signal
import subprocess
import sys
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
EXPAND = ("ci", "qemu-integration", "cross-exec-oracle")   # recipes that only call other gates

# A group starts at each of these gates and runs to the next one, in recipe order. Gates in a group
# may use what an earlier one built.
STARTS = [
    "unwired-gates-check", "cfs-xlat-smoke", "repl-arch-gap", "arm-harness-check",
    "arm64-kernel-smoke", "x86-kernel-smoke", "m68k-kernel-smoke", "m68k-guest-boot", "exec-oracle-corpus",
    "compliance", "compiler-stress", "exec-oracle", "templeos-smoke", "rv32-uart-smoke", "kernel-virtio-net-smoke",
    "kernel-cdc-smoke", "kernel-plat-smoke", "kernel-phase3-smoke", "repl-holyc-smoke", "kernel-cfs-smoke",
]
# Started first: the longest ones, so that none of them is left running alone at the end.
FIRST = ["exec-oracle", "exec-oracle-corpus", "m68k-kernel-smoke"]
# GATE -> run it right after this one instead. It measures the win image, which kernel-win-* builds.
MOVE_AFTER = {"portability-seam-check": "kernel-win-serial-smoke"}


def die(msg):
    print(f"ci-parallel: {msg}", file=sys.stderr)
    sys.exit(2)


def recipe_gates(makefile, target="ci"):
    """The gates `target` calls, in order, each once, with the EXPAND recipes opened up."""
    gates, inside, seen = [], False, False
    for line in makefile.splitlines():
        if re.match(rf"{re.escape(target)}:(?!=)", line):
            inside = seen = True
        elif inside and line and not line.startswith(("\t", "#")):
            break
        elif inside and line.strip() and not line.lstrip().startswith("#"):
            m = re.fullmatch(r"\t@?\$\(MAKE\) ([A-Za-z0-9_-]+)\s*", line)
            if m:
                gates += recipe_gates(makefile, m.group(1)) if m.group(1) in EXPAND else [m.group(1)]
            elif not line.startswith("\t@chmod +x "):
                die(f"the `{target}` recipe does something besides calling gates: {line.strip()}")
    if not seen or not gates:
        die(f"no gates found in the `{target}` recipe")
    return list(dict.fromkeys(gates))


def make_groups(gates):
    for name in STARTS + FIRST + list(MOVE_AFTER) + list(MOVE_AFTER.values()):
        if name not in gates:
            die(f"{name} is named in tools/ci_parallel.py but no recipe calls it")
    if gates[0] not in STARTS:
        die(f"the first gate, {gates[0]}, must be in STARTS")
    order = [g for g in gates if g not in MOVE_AFTER]
    for gate, after in MOVE_AFTER.items():
        order.insert(order.index(after) + 1, gate)
    groups = []
    for g in order:
        if g in STARTS:
            groups.append([])
        groups[-1].append(g)
    if sorted(sum(groups, [])) != sorted(gates):
        die("the groups do not cover the recipes exactly")
    return sorted(groups, key=lambda gr: FIRST.index(gr[0]) if gr[0] in FIRST else len(FIRST))


def git(*args, cwd=ROOT):
    r = subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True)
    if r.returncode:
        die(f"git {' '.join(args)}: {r.stderr.strip()}")
    return r.stdout


def tracked_changes(cwd):
    return git("status", "--porcelain", "--untracked-files=no", cwd=cwd).splitlines()


class Run:
    def __init__(self, groups, jobs, out):
        self.queue = list(groups)
        self.expected = sum(groups, [])
        self.jobs, self.out = jobs, out
        self.rows = []              # (gate, rc, seconds, worker)
        self.lock = threading.Lock()
        self.procs = set()
        self.stopping = False
        self.env = {k: v for k, v in os.environ.items() if k not in ("MAKEFLAGS", "MFLAGS", "MAKELEVEL")}

    def wt(self, n):
        return os.path.join(self.out, f"wt{n}")

    def remove_worktrees(self):
        """Only this tool's own: the wtN directories in its output directory."""
        for name in sorted(os.listdir(self.out)):
            path = os.path.join(self.out, name)
            if re.fullmatch(r"wt\d+", name) and os.path.isdir(path):
                r = subprocess.run(["git", "worktree", "remove", "--force", path], cwd=ROOT, capture_output=True)
                if r.returncode:
                    shutil.rmtree(path)

    def setup(self):
        os.makedirs(self.out, exist_ok=True)
        # A second run would delete the worktrees of the first. The lock goes when this process does.
        self.lockfile = open(os.path.join(self.out, "lock"), "w")
        try:
            fcntl.flock(self.lockfile, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            die(f"another run is using {self.out}")
        self.remove_worktrees()
        for name in os.listdir(self.out):
            if name.endswith((".log", ".tsv")):
                os.unlink(os.path.join(self.out, name))
        # Most of vendor/ is fetched, not tracked. Clone it (free on APFS, and on Linux where reflinks work).
        vendor = git("ls-files", "-o", "--directory", "vendor").splitlines()
        cp = ["cp", "-cR"] if sys.platform == "darwin" else ["cp", "-R", "--reflink=auto"]
        for n in range(1, self.jobs + 1):
            git("worktree", "add", "--detach", "--force", self.wt(n), "HEAD")
            for path in vendor:
                path = path.rstrip("/")
                dst = os.path.join(self.wt(n), path)
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                if subprocess.run([*cp, os.path.join(ROOT, path), dst]).returncode:
                    die(f"could not copy {path}")

    def make(self, n, target, log):
        with open(os.path.join(self.out, log), "wb") as f:
            with self.lock:
                if self.stopping:
                    return None
                p = subprocess.Popen(["make", target], cwd=self.wt(n), env=self.env, stdin=subprocess.DEVNULL,
                                     stdout=f, stderr=subprocess.STDOUT, start_new_session=True)
                self.procs.add(p)
            rc = p.wait()
            with self.lock:
                self.procs.discard(p)
                return None if self.stopping else rc

    def worker(self, n):
        rc = self.make(n, "holyc-riscv", f"build{n}.log")
        if rc != 0:
            print(f"RED  worker {n}: the compiler did not build, see build{n}.log", flush=True)
            return
        while True:
            with self.lock:
                if not self.queue or self.stopping:
                    return
                group = self.queue.pop(0)
            for gate in group:
                start = time.time()
                rc = self.make(n, gate, f"{gate}.log")
                if rc is None:
                    return
                row = (gate, rc, int(time.time() - start), n)
                with self.lock:
                    self.rows.append(row)
                    with open(os.path.join(self.out, "results.tsv"), "a") as f:
                        f.write("%s\trc=%d\t%ds\twt%d\n" % row)
                    if rc:
                        print("RED  %s rc=%d after %ds in wt%d" % row, flush=True)

    def stop(self, signum, _frame):
        # Runs in the main thread, which never holds the lock while it waits for the workers.
        with self.lock:
            self.stopping = True
            for p in self.procs:
                try:
                    os.killpg(p.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
        print(f"ci-parallel: stopped by signal {signum}", flush=True)

    def verdict(self):
        """Lines that say what is not green. Empty = green."""
        bad = []
        for gate in self.expected:
            rcs = [r[1] for r in self.rows if r[0] == gate]
            if rcs != [0]:
                bad.append(f"{gate}: " + (f"rc={rcs[0]}" if len(rcs) == 1 else f"{len(rcs)} results, wanted 1"))
        return bad

    def go(self, keep):
        sha = git("rev-parse", "--short", "HEAD").strip()
        dirty = tracked_changes(ROOT)
        if dirty:
            print(f"NOTE {len(dirty)} tracked file(s) have uncommitted changes; they are NOT tested, only {sha} is")
        self.setup()
        print(f"ci-parallel: {len(self.expected)} gates at {sha} in {self.jobs} worktrees, logs in {self.out}", flush=True)
        signal.signal(signal.SIGINT, self.stop)
        signal.signal(signal.SIGTERM, self.stop)
        start = time.time()
        threads = [threading.Thread(target=self.worker, args=(n,)) for n in range(1, self.jobs + 1)]
        for t in threads:
            t.start()
        for t in threads:
            while t.is_alive():
                t.join(1)
        for n in range(1, self.jobs + 1):
            for line in tracked_changes(self.wt(n)):
                print(f"NOTE wt{n}: a gate changed a tracked file: {line} (a committed generated file may be stale)")
        bad = self.verdict()
        for line in bad:
            print(f"RED  {line}")
        mins = (time.time() - start) / 60
        print(f"ci-parallel: {'RED' if bad else 'GREEN'}, {len(self.expected) - len(bad)} of {len(self.expected)} "
              f"gates green at {sha} in {mins:.0f} min", flush=True)
        if bad:
            print(f"worktrees kept; run one gate again with: make -C {self.out}/wtN GATE")
        elif not keep:
            self.remove_worktrees()
        return 1 if bad else 0


def main():
    ap = argparse.ArgumentParser(description="Run every gate of `make ci` in several clean worktrees at once.")
    ap.add_argument("-j", "--jobs", type=int, default=4, help="worktrees (default 4)")
    ap.add_argument("--only", action="append", metavar="GATE", help="run only this gate or make target; repeatable")
    ap.add_argument("--keep", action="store_true", help="keep the worktrees after a green run too")
    ap.add_argument("--out", default=os.path.join(ROOT, "build", "ci-parallel"), help="logs and worktrees")
    ap.add_argument("--list", action="store_true", help="print the groups and stop")
    ap.add_argument("--check", action="store_true", help="check that the groups cover the recipes and stop")
    a = ap.parse_args()
    if a.jobs < 1:
        die("-j must be at least 1")
    with open(os.path.join(ROOT, "Makefile"), encoding="utf-8") as f:
        gates = recipe_gates(f.read())
    groups = make_groups(gates)
    if a.list or a.check:
        if a.list:
            for g in groups:
                print(" ".join(g))
        print(f"OK ci-parallel — {len(gates)} gates in {len(groups)} groups")
        return 0
    if a.only:
        only = list(dict.fromkeys(a.only))
        groups = [g for g in ([x for x in gr if x in only] for gr in groups) if g]
        groups += [[x] for x in only if x not in gates]
    return Run(groups, min(a.jobs, len(groups)), os.path.abspath(a.out)).go(a.keep)


if __name__ == "__main__":
    sys.exit(main())
