#!/usr/bin/env python3
"""Per-arm IC gap between a HolyC unit's demand and each backend's switch.

Called by run_repl_arch_gap.sh, which states what this can and cannot see.
The groups below are the ORDER the work would be done in, not a classification
for its own sake: each is one coherent piece with one owner in the plan.
"""
import os, re, sys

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


def attribution(path, root):
    """HOLYC_RAW_ATTRIB lines -> {(file, name): words}. File is repo-relative; the line number is
    left out of the key because it moves with every edit above the block."""
    out = {}
    for ln in open(path):
        m = re.match(r"raw-rv: (.+):(\d+) (\S+) (\d+)\s*$", ln)
        if m:
            f = m.group(1)
            if root and f.startswith(root.rstrip("/") + "/"):
                f = f[len(root.rstrip("/")) + 1:]
            elif f.startswith("./"):
                f = f[2:]
            # An include written relative to its includer ("../Arch/Target/ArchIrq" from
            # Kernel/Drv/) reaches here as Kernel/Drv/../Arch/riscv/ArchIrq.HC. Unnormalised, the
            # Kernel/Arch/ test below calls those words neutral and the row looks new.
            f = os.path.normpath(f)
            k = (f, m.group(3))
            out[k] = out.get(k, 0) + int(m.group(4))
    return out
def handled(path):
    return set(re.findall(r"case\s+(IC_\w+)\s*:", open(path).read()))


def group_of(name):
    for i, (_, pred) in enumerate(GROUPS):
        if pred(name):
            return i
    return len(GROUPS) - 1


# ICs the NEUTRAL emit loop handles before any backend sees them (host/compiler.c). A backend
# has no `case` for these and must not, so their absence from a switch is not a regex defect.
NEUTRAL = {"IC_RAW_BYTES"}


def self_check(pairs):
    """Every IC an arm's own oracle demand holds must be FOUND in that arm's backend, because
    that arm compiled and RAN every case. A miss is a defect in the `case` regex, not in a
    backend. `pairs` are arm=survey-file, each surveyed with that arm's --target."""
    files = dict(p.split("=", 1) for p in pairs)
    bad = 0
    total = set()
    for arm, src in BACKENDS:
        if arm not in files:
            print("repl-arch-gap self-check: no survey for %s -- it measured nothing" % arm,
                  file=sys.stderr)
            return 1
        rows = demand(files[arm])
        if not rows:
            print("repl-arch-gap self-check: the %s survey listed no ICs -- it measured nothing" % arm,
                  file=sys.stderr)
            return 1
        names = sorted({n for n, _ in rows} - NEUTRAL)
        total |= set(names)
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
    print("repl-arch-gap self-check: OK -- the `case` regex finds every IC each arm's own oracle "
          "corpus proves it lowers (%d distinct)" % len(total))
    return 0


def main():
    if sys.argv[1] == "--self-check":
        return self_check(sys.argv[2:])
    survey, basefile, unit = sys.argv[1], sys.argv[2], sys.argv[3]
    root = sys.argv[4] if len(sys.argv) > 4 else ""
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
    # ATTRIBUTION CAPS ("raw:<file>:<label> n", plan step A0). The occ: cap says how many
    # IC_RAW_RV words the image holds; these say WHOSE they are, so a migration shows up against
    # the file and label it touched. Same rule: each may fall, none may rise, and a (file, label)
    # with no row is a new block, which fails.
    raw_caps = {}
    for k, v in base.items():
        if k.startswith("raw:"):
            f, _, lab = k[4:].rpartition(":")
            raw_caps[(f, lab)] = v
    # THE GAP CAP ("gap:IC_RAW_RV n"). asm{} words in Kernel/Arch/<isa>/ are that ISA's OWN
    # implementation of an ASP function, and another arm's image includes its own Arch/<isa>/
    # instead, so they are not gap (the user, 2026-11-19: "it's fine to have functions and isa
    # specific implementations"). The words OUTSIDE Kernel/Arch/ are in every arm's image, and
    # those are what this caps. Same rule: may fall, must never rise.
    gap_cap = base.get("gap:IC_RAW_RV")
    for k in list(base):
        if k.startswith("occ:") or k.startswith("raw:") or k.startswith("gap:"):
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

    # Keyed on the SURVEY, not on the baseline: with no raw: rows the per-label caps have
    # nothing to compare, but the image still holds IC_RAW_RV words that must be accounted for.
    want_total = dict(rows).get("IC_RAW_RV", 0)
    if raw_caps or want_total:
        attr = attribution(survey, root)
        got_total = sum(attr.values())
        print()
        # The property that makes the table mean anything: it must account for EVERY word. A
        # block the attribution misses, or words the optimizer drops after it counted them, both
        # show here -- and the run script feeds this a copy with one line removed to prove it can.
        if got_total != want_total:
            print("repl-arch-gap: raw-rv attribution sums to %d word(s) but the survey counts %d "
                  "IC_RAW_RV -- the per-label table does not account for the image" % (got_total, want_total))
            fail = 1
        byfile = {}
        for (f, lab), n in attr.items():
            byfile[f] = byfile.get(f, 0) + n
        print("  IC_RAW_RV by file (%d word(s), %d label(s)):" % (got_total, len(attr)))
        for f, n in sorted(byfile.items(), key=lambda x: (-x[1], x[0])):
            print("      %5d  %s" % (n, f))
        asp = sum(n for f, n in byfile.items() if f.startswith("Kernel/Arch/"))
        gap = got_total - asp
        print("  of which %d word(s) are in Kernel/Arch/ (the ASP: this ISA's own bodies, not gap)"
              " and %d outside it (in every arm's image: the gap)" % (asp, gap))
        if gap_cap is None:
            print("repl-arch-gap: no gap:IC_RAW_RV row -- add 'gap:IC_RAW_RV %d' to %s" % (gap, basefile))
            fail = 1
        elif gap > gap_cap:
            print("repl-arch-gap: IC_RAW_RV outside Kernel/Arch/ is %d, cap %d -- the gap GREW" % (gap, gap_cap))
            fail = 1
        elif gap < gap_cap:
            print("repl-arch-gap: IC_RAW_RV outside Kernel/Arch/ is %d, cap %d -- lower it in %s"
                  % (gap, gap_cap, basefile))
        else:
            print("repl-arch-gap: IC_RAW_RV outside Kernel/Arch/ is %d, at its cap" % gap)
        for k in sorted(set(attr) | set(raw_caps)):
            got, cap = attr.get(k, 0), raw_caps.get(k)
            name = "%s:%s" % k
            if cap is None:
                print("repl-arch-gap: raw:%s %d has NO ROW -- a new asm{} block (or a renamed label)" % (name, got))
                fail = 1
            elif got > cap:
                print("repl-arch-gap: raw:%s %d, cap %d -- GREW" % (name, got, cap))
                fail = 1
            elif got < cap:
                print("repl-arch-gap: raw:%s %d, cap %d -- lower it in %s%s"
                      % (name, got, cap, basefile, " (delete the row)" if got == 0 else ""))
    if not fail:
        print("repl-arch-gap: OK -- no arm's gap grew. A zero here would be P1, not a REPL:")
        print("  boot entry, linker script, UART/timer, the trap frame and the GUEST compiler")
        print("  (whose assembler is RISC-V only) are not measured here.")
    return fail


if __name__ == "__main__":
    sys.exit(main())
