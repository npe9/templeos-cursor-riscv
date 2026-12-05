#!/usr/bin/env python3
"""Numbers quoted in the docs must match what the tree actually measures.

WHY. docs/BENCHTOP_SAT_BOM.md is a procurement document: somebody spends money against it.
On 2026-10-30 it carried SIX stale figures at once -- "all ten cFS apps" when eleven were
done, "TO_lab is the one app still untranslated" when it had landed, "41 simulated CFE_PSP_*
and 75 OS_*" against a measured 42 and 80, "7,160 lines across 21 static gates" against 7,358
and 23. Every one had been true when written. None was wrong in a way a reader could detect,
which is the whole problem: a stale count reads exactly like a fresh one.

This is the counterpart to the limit-loudness lesson in docs/HOLYC_STRUCT_LIMITS.md -- a
claim about the tree rots faster than the prose around it, so the claim gets a gate and the
prose does not.

Each check below is DERIVED from the tree, never from a second copy of the number.
"""
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BOM = ROOT / "docs" / "BENCHTOP_SAT_BOM.md"

WORDS = {
    10: "ten", 11: "eleven", 12: "twelve", 13: "thirteen",
}


NOT_APPS = ("cfe", "osal", "psp", "osalimpl")


def measured_apps() -> int:
    d = ROOT / "Kernel" / "Cfs"
    # Not apps: NASA's cFE core and OSAL, and this port's own PSP and OSAL backend (psp/,
    # osalimpl/). Counting the last two made "eleven apps" measure as thirteen.
    return len([p for p in d.iterdir() if p.is_dir() and p.name not in NOT_APPS])


def measured_gates() -> int:
    return len(list((ROOT / "tools" / "cfs").glob("check_*.py")))


def measured_transcript() -> int:
    return int((ROOT / "tests" / "cfs" / "transcript_floor.txt").read_text().split()[0])


def measured_sim_defs() -> tuple[int, int]:
    """Simulated CFE_PSP_* / OS_* function DEFINITIONS in the differential oracle.

    Definitions, not references: a reference count is a different number that happens to
    look like this one, and substituting it would 'fix' the doc with a wrong figure.
    """
    src = (ROOT / "tests" / "cfs" / "oracle_ccsdspri.c").read_text()
    names = re.findall(
        r"^\s*(?:static\s+)?[A-Za-z_][\w \t\*]*?\b(CFE_PSP_\w+|OS_\w+)\s*\([^;]*?\)\s*\{",
        src, re.M)
    psp = {n for n in names if n.startswith("CFE_PSP_")}
    osl = {n for n in names if n.startswith("OS_")}
    return len(psp), len(osl)


def main() -> int:
    if not BOM.is_file():
        print(f"FAIL doc-counts - missing {BOM}", file=sys.stderr)
        return 1
    text = BOM.read_text()
    rc = 0
    checked = 0

    apps = measured_apps()
    gates = measured_gates()
    lines = measured_transcript()
    psp, osl = measured_sim_defs()

    # (human label, regex that must appear, what it must say, the measured source)
    want = [
        ("app count (word)",
         re.compile(r"all (\w+) cFS apps", re.I),
         WORDS.get(apps, str(apps)),
         f"{apps} dirs under Kernel/Cfs (excluding cfe/, osal/, psp/, osalimpl/)"),
        ("CDS customers phrasing",
         re.compile(r"four of the (\w+) apps now call `CFE_ES_RegisterCDS`"),
         WORDS.get(apps, str(apps)),
         f"{apps} app directories"),
        ("simulated CFE_PSP_* count",
         re.compile(r"\*\*(\d+) simulated\s*\n?`CFE_PSP_\*` functions"),
         str(psp),
         "CFE_PSP_* definitions in tests/cfs/oracle_ccsdspri.c"),
        ("simulated OS_* count",
         re.compile(r"and (\d+) simulated `OS_\*` functions\*\*"),
         str(osl),
         "OS_* definitions in tests/cfs/oracle_ccsdspri.c"),
        ("transcript line count",
         re.compile(r"transcript of \*\*([\d,]+) lines"),
         f"{lines:,}",
         "line 1 of tests/cfs/transcript_floor.txt"),
        ("static gate count",
         re.compile(r"lines across (\d+) static gates\*\*"),
         str(gates),
         "tools/cfs/check_*.py"),
    ]

    for label, rx, expect, source in want:
        m = rx.search(text)
        if not m:
            print(f"FAIL doc-counts - {label}: no line in {BOM.name} matches "
                  f"{rx.pattern!r}.", file=sys.stderr)
            print(f"       A claim this gate cannot FIND is a claim it cannot check, so "
                  f"this is a failure and not a pass.", file=sys.stderr)
            rc = 1
            continue
        checked += 1
        got = m.group(1)
        if got != expect:
            print(f"FAIL doc-counts - {label}: {BOM.name} says {got!r}, tree measures "
                  f"{expect!r}", file=sys.stderr)
            print(f"       measured from: {source}", file=sys.stderr)
            rc = 1

    # A pass is only meaningful if every claim was located. Without this the gate would go
    # green the moment someone reworded a sentence out of reach of its regex -- the exact
    # not-found-passes shape these checkers keep falling into.
    if checked != len(want):
        print(f"FAIL doc-counts - located only {checked} of {len(want)} claims", file=sys.stderr)
        rc = 1

    # And the "still untranslated" sentence must not come back for an app that is done.
    for m in re.finditer(r"(\w+) is the one app still untranslated", text):
        print(f"FAIL doc-counts - {BOM.name} still says {m.group(1)!r} is untranslated, "
              f"but all {apps} app directories exist.", file=sys.stderr)
        rc = 1

    if rc == 0:
        print(f"doc-counts: OK ({checked} claims in {BOM.name} match the tree: "
              f"{apps} apps, {psp} PSP + {osl} OS_ sims, {lines:,} transcript lines, "
              f"{gates} gates)")
    return rc


if __name__ == "__main__":
    sys.exit(main())
