#!/usr/bin/env python3
"""arch-imports-check: what each arm's REPL image still imports, pinned name by name.

A per-ISA body (Kernel/Arch/<isa>/, docs/SELF_HOST_PER_ISA.md) is DONE when its name leaves the
arm's unresolved-import list, so this list is the progress measure of that work. It compiles
tests/exec/cases/kernel_repl_exepubs_demo.hc with each arm's --target and reads the import
trailer (tools/blob_imports.py) -- the same witness blob-imports-check uses on rv64.

An arm's Kernel/Arch/<dir>/ does not have every file yet, and `#include "Arch/Target/X"` throws
on a missing one. The image is therefore compiled from a TEMPORARY OVERLAY ROOT: symlinks to the
real tree, plus an EMPTY file for each ASP file the arm lacks. Nothing is written into the
worktree (a shared worktree; an earlier probe wrote and deleted stubs in place). An empty file
defines nothing, so every name the arm has no body for stays an import and shows up below.

RED when:
  * an arm's image does not compile;
  * a name is imported that tests/arch_imports/<arm>.txt does not list (the list GREW);
  * a listed name is no longer imported (progress: delete it from the list, so it cannot
    come back unnoticed);
  * any arm's list is empty or missing (it measured nothing).
--self-test drops one name from a copy of one list and must see the run go red.

m68k is not here: its image stops at M12 (non-zero initialised globals on a big-endian target)
before any import trailer exists. It joins when M12 is fixed.
"""
import os, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
UNIT = 'tests/exec/cases/kernel_repl_exepubs_demo.hc'
ARMS = [('rv32', 'riscv32'), ('x86-64', 'x86_64'), ('arm64', 'arm64'), ('arm32', 'arm32')]
REF = 'riscv'   # the ASP directory that has every file


def overlay(tmp, d):
    """tmp/ mirrors ROOT. Top-level entries other than Kernel/ are symlinks. Kernel/ is REAL
    directories holding per-file symlinks, because a relative include such as
    "../Arch/Target/ArchIrq" from a SYMLINKED Kernel/Drv would resolve `..` in the real tree,
    which lacks the arm's files (measured: the image failed in VirtioPciNet.HC). Kernel/Arch/<d>/
    gets the arm's real files plus an EMPTY one for each file only REF has."""
    for e in os.listdir(ROOT):
        if e != 'Kernel':
            os.symlink(os.path.join(ROOT, e), os.path.join(tmp, e))
    src = os.path.join(ROOT, 'Kernel')
    for dp, dns, fns in os.walk(src):
        rel = os.path.relpath(dp, src)
        os.makedirs(os.path.join(tmp, 'Kernel', rel), exist_ok=True)
        for f in fns:
            os.symlink(os.path.join(dp, f), os.path.join(tmp, 'Kernel', rel, f))
    t = os.path.join(tmp, 'Kernel', 'Arch', d)
    os.makedirs(t, exist_ok=True)
    have = set(os.listdir(t))
    stubbed = []
    for f in sorted(os.listdir(os.path.join(ROOT, 'Kernel', 'Arch', REF))):
        if f not in have:
            open(os.path.join(t, f), 'w').close()
            stubbed.append(f)
    return stubbed


def imports(arm, d):
    with tempfile.TemporaryDirectory() as tmp:
        stubbed = overlay(tmp, d)
        out = os.path.join(tmp, 'img.bin')
        env = dict(os.environ, HOLYC_INCLUDE_ROOT=tmp)
        r = subprocess.run([os.path.join(ROOT, 'holyc-riscv'), os.path.join(tmp, UNIT), '--target', arm,
                            '-o', out], capture_output=True, text=True, env=env, cwd=tmp)
        if r.returncode:
            tail = (r.stderr or r.stdout).strip().split('\n')[-3:]
            return None, stubbed, 'does not compile: ' + ' | '.join(tail)
        b = subprocess.run([sys.executable, '-I', os.path.join(ROOT, 'tools', 'blob_imports.py'), out],
                           capture_output=True, text=True)
        if b.returncode:
            return None, stubbed, 'blob_imports failed: ' + b.stderr.strip()
        return sorted(set(b.stdout.split())), stubbed, None


def pinned(arm):
    p = os.path.join(ROOT, 'tests', 'arch_imports', arm + '.txt')
    if not os.path.exists(p):
        return None
    return sorted({ln.split('#', 1)[0].strip() for ln in open(p)} - {''})


def compare(arm, got, want):
    bad = []
    if not want:
        bad.append('%s: tests/arch_imports/%s.txt is missing or empty -- it pins nothing' % (arm, arm))
        return bad
    for n in sorted(set(got) - set(want)):
        bad.append('%s: NEW import %s -- the image lost a definition (or add it to the list, with a reason)' % (arm, n))
    for n in sorted(set(want) - set(got)):
        bad.append('%s: %s is no longer imported -- progress: delete it from tests/arch_imports/%s.txt' % (arm, n, arm))
    return bad


def main():
    if '--self-test' in sys.argv:
        got, _, err = imports(*ARMS[0])
        if err:
            print('arch-imports: SELF-TEST could not compile %s: %s' % (ARMS[0][0], err), file=sys.stderr)
            return 1
        want = pinned(ARMS[0][0]) or []
        if not want or compare(ARMS[0][0], got, want):
            print('arch-imports: SELF-TEST needs a green %s list first' % ARMS[0][0], file=sys.stderr)
            return 1
        if not compare(ARMS[0][0], got, want[1:]) or not compare(ARMS[0][0], got[1:], want):
            print('arch-imports: SELF-TEST FAILED -- a dropped name was not caught', file=sys.stderr)
            return 1
        print('arch-imports: self-test OK (a name added or removed goes red)')
        return 0
    if '--print' in sys.argv:   # regenerate: prints each arm's current list
        for arm, d in ARMS:
            got, stubbed, err = imports(arm, d)
            print('== %s (%s)' % (arm, err or '%d imports, stubbed %s' % (len(got), ' '.join(stubbed) or 'none')))
            for n in got or []:
                print(n)
        return 0
    bad = []
    # one compile each, minutes long and independent (each in its own overlay): all at once
    with ThreadPoolExecutor(len(ARMS)) as ex:
        runs = list(ex.map(lambda a: imports(*a), ARMS))
    for (arm, d), (got, stubbed, err) in zip(ARMS, runs):
        if err:
            bad.append('%s: %s' % (arm, err))
            continue
        b = compare(arm, got, pinned(arm))
        bad += b
        print('arch-imports: %-7s %3d import(s)%s; empty stand-ins for %d ASP file(s)' % (
            arm, len(got), '' if b else ', as pinned', len(stubbed)))
    for b in bad:
        print('arch-imports: ' + b, file=sys.stderr)
    if bad:
        print('arch-imports: FAIL', file=sys.stderr)
        return 1
    print('arch-imports: OK')
    return 0


if __name__ == '__main__':
    sys.exit(main())
