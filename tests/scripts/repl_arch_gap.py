#!/usr/bin/env python3
"""Per-arm IC gap between a HolyC unit's demand and each backend's switch.

Called by run_repl_arch_gap.sh, which states what this can and cannot see.
The groups below are the ORDER the work would be done in, not a classification
for its own sake: each is one coherent piece with one owner in the plan.
"""
import re, sys

GROUPS = [
    ("floating point (M5: the soft-F64 bridge, or an arm's own FPU)",
     lambda n: n.startswith("IC_F") or n in ("IC_IMM_F64", "IC_TO_F64", "IC_TO_I64")),
    ("RISC-V asm{} in the sources (X0/X3: portable primitives, not a lowering)",
     lambda n: n == "IC_RAW_RV"),
    ("the system group (X1: IRQ state, wait, spin hint, trap, snapshot, lock)",
     lambda n: n in ("IC_CLI", "IC_STI", "IC_PUSHFD", "IC_POPFD", "IC_PAUSE", "IC_HLT",
                     "IC_INT", "IC_REGS_SNAP", "IC_LOCK_ENTER", "IC_LOCK_LEAVE")),
    ("try/throw",
     lambda n: n in ("IC_TRY_ENTER", "IC_TRY_LEAVE", "IC_THROW")),
    ("everything else", lambda n: True),
]

BACKENDS = [("x86-64", "host/backend/x86/be_x86.c"),
            ("arm64",  "host/backend/arm64/be_arm64.c"),
            ("arm32",  "host/backend/arm32/be_arm32.c"),
            ("m68k",   "host/backend/m68k/be_m68k.c")]


def demand(path):
    rows = []
    for ln in open(path):
        m = re.match(r"\s+0x[0-9a-f]{2}\s+(IC_\w+)\s+(\d+)\s*$", ln)
        if m:
            rows.append((m.group(1), int(m.group(2))))
    return rows


def handled(path):
    return set(re.findall(r"case\s+(IC_\w+)\s*:", open(path).read()))


def group_of(name):
    for i, (_, pred) in enumerate(GROUPS):
        if pred(name):
            return i
    return len(GROUPS) - 1


def self_check(unionfile):
    """Every IC the oracle corpus demands must be FOUND in every backend, because every arm
    runs every case. A miss is a defect in the `case` regex, not in a backend."""
    rows = demand(unionfile)
    if not rows:
        print("repl-arch-gap self-check: the union survey listed no ICs -- it measured nothing",
              file=sys.stderr)
        return 1
    names = sorted({n for n, _ in rows})
    bad = 0
    for arm, src in BACKENDS:
        have = handled(src)
        miss = [n for n in names if n not in have]
        if miss:
            print("repl-arch-gap self-check: %s -- the regex did not find %d IC(s) this arm "
                  "demonstrably lowers: %s" % (arm, len(miss), " ".join(miss)), file=sys.stderr)
            bad = 1
    if bad:
        print("repl-arch-gap self-check: FAILED -- every gap number below would over-count",
              file=sys.stderr)
        return 1
    print("repl-arch-gap self-check: OK -- the `case` regex finds all %d IC(s) the oracle "
          "corpus proves all four arms lower" % len(names))
    return 0


def main():
    if sys.argv[1] == "--self-check":
        return self_check(sys.argv[2])
    survey, basefile, unit = sys.argv[1], sys.argv[2], sys.argv[3]
    rows = demand(survey)
    if not rows:
        print("repl-arch-gap: the survey listed no ICs", file=sys.stderr)
        return 1
    total = sum(c for _, c in rows)
    print("repl-arch-gap: %s demands %d distinct IC(s), %d occurrence(s)" % (unit, len(rows), total))

    base = {}
    try:
        for ln in open(basefile):
            ln = ln.split("#", 1)[0].strip()
            if ln:
                a, n = ln.split()
                base[a] = int(n)
    except FileNotFoundError:
        pass

    # OCCURRENCE CAPS ("occ:IC_NAME n"). The IC count cannot move until the LAST asm{} block of a
    # kind is gone, so a migration that removes 98 instruction words looks identical to one that
    # removes none -- 49 of the 50 X2a conversions would read as zero progress. This ratchets what
    # actually moves. Same direction rule as the per-arm gap: may fall, must never rise.
    occ_caps = {k.split(":", 1)[1]: v for k, v in base.items() if k.startswith("occ:")}
    for k in list(base):
        if k.startswith("occ:"):
            del base[k]

    fail = 0
    counts = {}
    for arm, src in BACKENDS:
        have = handled(src)
        missing = [(n, c) for n, c in rows if n not in have]
        counts[arm] = len(missing)
        print("\n  %-7s %d/%d demanded ICs have a case; MISSING %d (%d occurrence(s))"
              % (arm, len(rows) - len(missing), len(rows), len(missing),
                 sum(c for _, c in missing)))
        for i, (title, _) in enumerate(GROUPS):
            g = [(n, c) for n, c in missing if group_of(n) == i]
            if not g:
                continue
            print("      %-62s %2d IC(s) %7d" % (title, len(g), sum(c for _, c in g)))
            for n, c in sorted(g, key=lambda x: -x[1]):
                print("          %-22s %7d" % (n, c))

    print()
    for arm, _ in BACKENDS:
        want = base.get(arm)
        if want is None:
            print("repl-arch-gap: %s has NO BASELINE -- add '%s %d' to %s"
                  % (arm, arm, counts[arm], basefile))
            fail = 1
        elif counts[arm] > want:
            print("repl-arch-gap: %s MISSING %d, baseline %d -- the gap GREW"
                  % (arm, counts[arm], want))
            fail = 1
        elif counts[arm] < want:
            print("repl-arch-gap: %s MISSING %d, baseline %d -- lower it in %s"
                  % (arm, counts[arm], want, basefile))
    if occ_caps:
        have = dict(rows)
        print()
        for name, cap in sorted(occ_caps.items()):
            got = have.get(name, 0)
            if got > cap:
                print("repl-arch-gap: %s occurs %d time(s), cap %d -- the occurrence count GREW"
                      % (name, got, cap))
                fail = 1
            elif got < cap:
                print("repl-arch-gap: %s occurs %d time(s), cap %d -- lower it in %s"
                      % (name, got, cap, basefile))
            else:
                print("repl-arch-gap: %s occurs %d time(s), at its cap" % (name, got))

    if not fail:
        print("repl-arch-gap: OK -- no arm's gap grew. A zero here would be P1, not a REPL:")
        print("  boot entry, linker script, UART/timer, the trap frame and the GUEST compiler")
        print("  (whose assembler is RISC-V only) are not measured here.")
    return fail


if __name__ == "__main__":
    sys.exit(main())
