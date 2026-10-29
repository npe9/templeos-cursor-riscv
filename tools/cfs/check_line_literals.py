#!/usr/bin/env python3
"""cfs-linelits -- every __LINE__ NASA prints must be NASA's own line number in the translation.

    tools/cfs/check_line_literals.py <NASA .c files...>

WHY THIS GATE EXISTS. TO_lab is the first app in this port whose error events carry `__LINE__`:
twenty-five sites across its four gated sources, every one of them inside a format string that
begins "L%d" and so every one of them PRINTED into text the differential compares.

HolyC has no `__LINE__` -- it is a TempleOS `#exe` block this compiler skips, docs/
HOLYC_STRUCT_LIMITS.md #15 -- so each becomes a literal, and **the number is the line the
`__LINE__` TOKEN sits on, not the line the CFE_EVS_SendEvent call starts on.** In TO_lab's own
formatting those differ by four to six lines at every site, so the natural transcription mistake
produces "L201" where NASA produces "L205": still plausible, still four characters, and visible
only if an exercise happens to drive that exact arm.

**NOTHING ELSE COVERS THESE NUMBERS.** check_strings compares the format STRING and not the
arguments -- verified by mutation: changing a translated literal from 201 to 205 fails this gate
and leaves check_strings green. check_lock_sites checks __func__/__LINE__ pairs, but only at
shared-data lock calls -- `CFE_SB_LockSharedData` and friends -- and these are event sends.
check_members, check_signatures and check_constants have no opinion about a call's literal
arguments. An exercise that drives the arm is the only other witness, and of TO_lab's twenty-five,
driving all twenty-five means reaching every error path in the app.

AND TO_lab REALLY IS THE FIRST, WHICH WAS MEASURED. 173 `__LINE__` tokens appear across eleven
gated cFE sources -- and every one of them is an argument to `CFE_ES_LockSharedData`,
`CFE_SB_UnlockSharedData` or a sibling, which check_lock_sites already compares. No cFE or OSAL
call to CFE_EVS_SendEvent, CFE_ES_WriteToSysLog or OS_printf passes __LINE__ at all. So the 14
this gate reports today is the complete printed set, and it grows to 25 when to_lab_cmds.c and
to_lab_dispatch.c are gated.

HOW IT PAIRS. For each NASA call that passes `__LINE__`, the FORMAT STRING is the key -- which is
sound because check_strings already pins every translated format string verbatim against NASA's.
The gate finds the translated call carrying the same string, splits both argument lists at
paren-depth zero, and compares the argument in `__LINE__`'s position against the line number.
Position rather than "the first argument", because NASA is free to put it anywhere and in
to_lab_cmds.c the `L%d` is sometimes not the first conversion.

WHAT IT REFUSES. A NASA `__LINE__` whose format string appears in no translated file, or appears
with a different argument count, is a FAILURE and not a skip: a gate that passes on what it
cannot find is the failure mode this repository has recorded twenty times.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cfs_dirs import HCDIRS, ROOT  # noqa: E402
from cfs_text import strip_comments  # noqa: E402

# THE FOUR CALLS THAT PRINT. OS_printf is here for the next app rather than for this one: no
# gated source passes __LINE__ to it today, and including it costs nothing.
CALL = re.compile(r'\b(CFE_EVS_SendEvent|CFE_EVS_SendEventWithAppID|CFE_ES_WriteToSysLog'
                  r'|OS_printf)\s*\(')
STR = re.compile(r'"((?:[^"\\]|\\.)*)"')


def call_at(src, start):
    """The text inside the parens of the call whose '(' is at or after `start`, and its end."""
    i = src.index("(", start)
    depth = 0
    j = i
    while j < len(src):
        if src[j] == "(":
            depth += 1
        elif src[j] == ")":
            depth -= 1
            if depth == 0:
                return src[i + 1:j], j
        j += 1
    return None, len(src)


def split_args(text):
    """Split an argument list at paren/bracket depth zero, honouring string literals."""
    out = []
    depth = 0
    cur = []
    k = 0
    while k < len(text):
        c = text[k]
        if c == '"':
            m = STR.match(text, k)
            if m:
                cur.append(m.group(0))
                k = m.end()
                continue
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        if c == "," and depth == 0:
            out.append("".join(cur).strip())
            cur = []
        else:
            cur.append(c)
        k += 1
    if "".join(cur).strip():
        out.append("".join(cur).strip())
    return out


def fmt_of(args):
    """The concatenated string literal among a call's arguments, and its index."""
    for n, a in enumerate(args):
        parts = STR.findall(a)
        if parts and a.strip().startswith('"'):
            return "".join(parts), n
    return None, -1


def collect(path, is_nasa):
    """(format string, argument list, line of each argument) for every event-ish call."""
    raw = open(path, errors="replace").read()
    src = strip_comments(raw)
    out = []
    for m in CALL.finditer(src):
        inner, end = call_at(src, m.start())
        if inner is None:
            continue
        args = split_args(inner)
        fmt, fi = fmt_of(args)
        if fmt is None:
            continue
        # the line each argument starts on, for NASA's __LINE__ substitution
        base = src.count("\n", 0, src.index("(", m.start())) + 1
        lines = []
        off = 0
        for a in args:
            idx = inner.find(a, off)
            lines.append(base + inner.count("\n", 0, max(idx, 0)))
            off = max(idx, 0) + len(a)
        out.append((fmt, args, lines))
    return out


def main(argv):
    if not argv:
        print(__doc__)
        return 2

    # every translated call, keyed by format string
    xlat = {}
    for d in HCDIRS:
        if not os.path.isdir(d):
            continue
        for f in sorted(os.listdir(d)):
            if not f.endswith(".HC"):
                continue
            p = os.path.join(d, f)
            for fmt, args, _ in collect(p, False):
                xlat.setdefault(fmt, []).append((os.path.relpath(p, ROOT), args))

    # ONE FORMAT STRING CAN BE USED MORE THAN ONCE, and comparing site by site got that wrong on
    # the gate's first run. to_lab_app.c sends "L%d TO Can't subscribe to stream 0x%x status %i"
    # from BOTH TO_LAB_CmdSubscribe (line 268) and TO_LAB_UpdateSubscriptionsFromTable (line 510),
    # so a format-string key maps to two calls on each side and every NASA site was compared
    # against every translated one -- two correct translations reported as two failures.
    #
    # So the comparison is between MULTISETS: for a given format string and argument position, the
    # line numbers NASA passes must be exactly the literals the translation passes, with
    # multiplicity. That is the strongest claim the format string can support as a key, and it
    # still catches a swap (two sites whose numbers are exchanged) only as a set -- which is why
    # the FAILURE message prints both sides rather than a verdict.
    nasa = {}
    for c in argv:
        if not c.endswith(".c"):
            continue
        for fmt, args, lines in collect(c, True):
            for n, a in enumerate(args):
                if "__LINE__" in a:
                    nasa.setdefault((fmt, n, len(args)), []).append((lines[n], c))

    bad = []
    checked = 0
    for (fmt, n, nargs), sites in sorted(nasa.items()):
        want = sorted(l for l, _ in sites)
        cands = [(p, a) for p, a in xlat.get(fmt, []) if len(a) == nargs]
        if not cands:
            bad.append((sites[0][1], want[0], fmt,
                        "no translated call carries this format string with %d arguments" % nargs))
            continue
        got = sorted(a[n].strip() for _, a in cands)
        checked += len(want)
        if got != [str(w) for w in want]:
            bad.append((sites[0][1], want[0], fmt,
                        "%s passes %s where NASA's __LINE__ values are %s"
                        % (cands[0][0], got, [str(w) for w in want])))

    if bad:
        print("FAIL cfs-linelits — a translated event prints the wrong line number.", file=sys.stderr)
        print("  HolyC has no __LINE__, so each one is a literal -- and the number is the line", file=sys.stderr)
        print("  the __LINE__ TOKEN sits on, not the line the call starts on. Nothing else", file=sys.stderr)
        print("  compares these: check_strings reads the format string and not the arguments.", file=sys.stderr)
        for c, want, fmt, why in bad:
            print("    %s:%d  %s" % (os.path.relpath(c, ROOT), want, why), file=sys.stderr)
            print("        %r" % fmt[:70], file=sys.stderr)
        return 1

    print("cfs-linelits: %d __LINE__ argument(s) are NASA's own line number in the translation"
          % checked)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
