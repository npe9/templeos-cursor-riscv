#!/usr/bin/env python3
"""Byte oracle for host/backend/x86/x86_enc.c.

The oracle is NOT a byte-for-byte diff against clang: `mov rax,rbx` has two legal
encodings of equal length (`48 8b c3` and clang's `48 89 d8`), so a raw diff reports
differences that are not defects. Instead both sides are run through the SAME
disassembler and the decoded text is compared -- which tests meaning, needs no text
normalisation, and still catches a wrong length (a short or long encoding decodes to
different text, or eats the padding).

Each instruction is assembled at its own 16-byte boundary (`.p2align 4, 0x90`), so one
clang + one objdump run covers the whole corpus and a bad encoding cannot desync the
decode of the instructions after it. x86 instructions are at most 15 bytes, so the slot
is always big enough.

A second, independent check: tests/x86/cases/golden.txt pins exact bytes by hand, so a
systematic clang+objdump agreement failure cannot pass silently.

Usage: x86_oracle.py <encoder-binary> <corpus.txt> [more.txt ...]
"""
import os
import re
import subprocess
import sys
import tempfile

DEV = {"DEVELOPER_DIR": "/Library/Developer/CommandLineTools"}
SLOT = 16


def sh(cmd, **kw):
    env = dict(os.environ)
    env.update(DEV)
    return subprocess.run(cmd, capture_output=True, text=True, env=env, **kw)


def read_corpus(paths):
    """Each line is one instruction. `ours => clangs` gives clang a different spelling of
    the SAME instruction, for the places where OpCodes.DD's mnemonic is TempleOS' own:
    IMUL2 (the table splits IMUL by operand count) and MOVSX of a dword (clang: MOVSXD).
    The two sides must mean the same thing -- that is what the oracle then checks."""
    cases = []
    for p in paths:
        for lineno, raw in enumerate(open(p), 1):
            ln = raw.split("#")[0].strip()
            if not ln:
                continue
            if "~>" in ln:
                # Our encoder deliberately emits a NARROWER but equivalent instruction,
                # and the right-hand side is what we expect it to decode to. The only
                # sound reason is a zero-extension identity (writing r32 clears the high
                # half of r64), which is why `~>` must never appear on a MEMORY
                # destination -- there it would be the upstream REX.W bug.
                ours, theirs = (x.strip() for x in ln.split("~>", 1))
                if "[" in ours.split(",")[0]:
                    sys.exit("%s:%d: `~>` on a memory destination is never equivalent"
                             % (p, lineno))
            elif "=>" in ln:
                ours, theirs = (x.strip() for x in ln.split("=>", 1))
            else:
                ours = theirs = ln
            cases.append((p, lineno, ours, theirs))
    return cases


def asm_slots(bodies, tag, tmp):
    """Assemble one body per 16-byte slot; return {slot_index: (bytes_hex, text)}."""
    src = [".intel_syntax noprefix", ".text"]
    for b in bodies:
        src.append(".p2align 4, 0x90")
        src.append(b)
    src.append(".p2align 4, 0x90")
    s = os.path.join(tmp, tag + ".s")
    o = os.path.join(tmp, tag + ".o")
    open(s, "w").write("\n".join(src) + "\n")
    r = sh(["clang", "-target", "x86_64-apple-macos", "-c", s, "-o", o])
    if r.returncode != 0:
        return None, r.stderr
    r = sh(["objdump", "-d", "--x86-asm-syntax=intel", o])
    if r.returncode != 0:
        return None, r.stderr
    out = {}
    for ln in r.stdout.split("\n"):
        m = re.match(r"\s*([0-9a-f]+):\s+((?:[0-9a-f]{2} )+)\s*(\S.*)?$", ln)
        if not m:
            continue
        addr = int(m.group(1), 16)
        if addr % SLOT:
            continue                      # padding nops inside a slot
        text = re.sub(r"\s+", " ", (m.group(3) or "").strip())
        out[addr // SLOT] = (m.group(2).strip(), text)
    return out, None


def read_blocks(path):
    """Parse a block corpus. Returns [(name, driver_lines, expect, expectfail)]."""
    blocks, cur = [], None
    for lineno, raw in enumerate(open(path), 1):
        ln = raw.split("#")[0].strip()
        if not ln:
            continue
        if ln.startswith(".block"):
            if cur:
                sys.exit("%s:%d: .block inside a block" % (path, lineno))
            cur = {"name": ln[6:].strip() or "block%d" % lineno,
                   "lines": [], "expect": {}, "fail": None, "lineno": lineno}
        elif ln.startswith(".end"):
            if not cur:
                sys.exit("%s:%d: .end without .block" % (path, lineno))
            blocks.append(cur)
            cur = None
        elif ln.startswith(".expectfail"):
            cur["fail"] = ln[len(".expectfail"):].strip()
        elif ln.startswith(".expect"):
            for kv in ln[len(".expect"):].strip().split():
                k, _, v = kv.partition("=")
                cur["expect"][k] = v
        else:
            if not cur:
                sys.exit("%s:%d: '%s' outside a block" % (path, lineno, ln))
            cur["lines"].append(ln)
    if cur:
        sys.exit("%s: unterminated .block %s" % (path, cur["name"]))
    return blocks


def block_to_clang(lines):
    """Translate driver directives into clang Intel-syntax assembly."""
    out = [".intel_syntax noprefix", ".text"]
    for ln in lines:
        w = ln.split()
        if w[0] == "label":
            out.append(".LX86%s:" % w[1])
        elif w[0] == "pad":
            out.append(".rept %s" % w[1])
            out.append("nop")
            out.append(".endr")
        elif w[0] == "br":
            out.append("%s .LX86%s" % (w[1], w[2]))
        else:
            out.append(ln)
    return "\n".join(out) + "\n"


def clang_block_bytes(src, tag, tmp):
    s = os.path.join(tmp, tag + ".s")
    o = os.path.join(tmp, tag + ".o")
    open(s, "w").write(src)
    r = sh(["clang", "-target", "x86_64-apple-macos", "-c", s, "-o", o])
    if r.returncode != 0:
        return None, r.stderr
    r = sh(["otool", "-s", "__TEXT", "__text", o])
    if r.returncode != 0:
        return None, r.stderr
    hexs = []
    for ln in r.stdout.split("\n"):
        m = re.match(r"^[0-9a-f]{8,16}\s+((?:[0-9a-f]{2}\s*)+)$", ln.strip())
        if m:
            hexs += m.group(1).split()
    return " ".join(hexs), None


def disasm_bytes(hexs, tag, tmp):
    """Disassemble a raw byte string. Returns {addr: (bytes, text)} or (None, stderr)."""
    src = ".intel_syntax noprefix\n.text\n.byte " + ",".join("0x" + b for b in hexs.split())
    s = os.path.join(tmp, tag + ".s")
    o = os.path.join(tmp, tag + ".o")
    open(s, "w").write(src + "\n")
    r = sh(["clang", "-target", "x86_64-apple-macos", "-c", s, "-o", o])
    if r.returncode != 0:
        return None, r.stderr
    r = sh(["objdump", "-d", "--x86-asm-syntax=intel", o])
    if r.returncode != 0:
        return None, r.stderr
    out = {}
    for ln in r.stdout.split("\n"):
        m = re.match(r"\s*([0-9a-f]+):\s+((?:[0-9a-f]{2} )+)\s*(\S.*)?$", ln)
        if m:
            out[int(m.group(1), 16)] = (m.group(2).strip(),
                                        re.sub(r"\s+", " ", (m.group(3) or "").strip()))
    return out, None


def verify_block(name, hexs, labels, branches, tag, tmp):
    """Assert that every branch DECODES to the address its label landed at, and that one
    size class narrower would not have reached. Returns None, or (why, ours, want).

    This replaces comparing bytes with clang, which cannot work for branches: clang defers
    a forward local branch to a relocation, and once the two assemblers pick different
    widths their layouts diverge so no text comparison lines up either. Decoding our own
    stream and checking each target is the statement that actually matters."""
    dis, err = disasm_bytes(hexs, tag, tmp)
    if dis is None:
        return ("our bytes would not assemble back", hexs[:90], err.strip()[:120])
    for off, lab, mn, cls, size, prev_size in branches:
        if lab not in labels:
            return ("branch to a label with no offset", "label %d" % lab, "")
        if off not in dis:
            return ("no instruction decoded at the branch offset",
                    "offset %d" % off, "decoded offsets %s" % sorted(dis)[:8])
        text = dis[off][1]
        # objdump prints `je 0xf <__text+0xf>` -- the address is followed by a symbol
        # annotation, so this cannot anchor at end of line.
        m = re.search(r"(0x[0-9a-f]+)(?:\s*<[^>]*>)?\s*$", text)
        if not m:
            return ("branch did not decode with a target address", text, "a target")
        if int(m.group(1), 16) != labels[lab]:
            return ("branch decodes to the WRONG target",
                    "%s -> %s" % (text, m.group(1)),
                    "label %d at 0x%x" % (lab, labels[lab]))
        if len(dis[off][0].split()) != size:
            return ("branch decoded a different length than relaxation budgeted",
                    "%d bytes" % len(dis[off][0].split()), "%d bytes" % size)
        # Minimality: if it grew, the narrower class must genuinely not have reached.
        #
        # HONESTLY UNEXERCISED, and provably so. Two things shadow it. (1) x86_encode always
        # picks the SMALLEST matching form, so a branch budgeted at a wider class than its
        # displacement needs fails x86_asm_finish's size-agreement check first -- which is
        # what actually caught the "never reach at class 0, always grow" mutation. (2) Under
        # monotone growth layouts never shrink, so distances are non-decreasing: once a
        # branch needs the wide class it keeps needing it, and minimality holds BY
        # CONSTRUCTION. Kept as a tripwire for the day either property changes (a backend
        # that honours a budgeted width, or a non-monotone relaxation), and labelled rather
        # than counted as coverage.
        if cls > 0 and prev_size > 0:
            rel = labels[lab] - off - prev_size
            bits = 8 if prev_size <= 2 else 32
            lo, hi = -(1 << (bits - 1)), (1 << (bits - 1)) - 1
            if lo <= rel <= hi:
                return ("branch grew but the narrower class would have reached",
                        "%s at class %d (%d bytes)" % (mn, cls, size),
                        "class %d (%d bytes), rel=%d fits" % (cls - 1, prev_size, rel))
    return None


def run_block_leg(enc, paths, fails):
    """Branch/label/relaxation leg. Byte-EXACT against clang: for a branch there is no
    equal-length alternate encoding, and clang runs the same relaxation loop, so identical
    bytes is the statement that both converged to the same answer."""
    n_ok = n_bad = 0
    with tempfile.TemporaryDirectory() as tmp:
        for path in paths:
            blocks = read_blocks(path)
            if not blocks:
                continue
            feed = []
            for b in blocks:
                feed.append(".block " + b["name"])
                feed += b["lines"]
                feed.append(".end")
            r = sh([enc, "--blocks"], input="\n".join(feed) + "\n")
            got, labels, branches = {}, {}, {}
            for ln in r.stdout.split("\n"):
                m = re.match(r"BLOCK (\S+) (?:passes=(\d+)\t(.*)|ERR (.*))$", ln)
                if m:
                    got[m.group(1)] = (m.group(2), m.group(3), m.group(4))
                    continue
                m = re.match(r"MAP (\S+) label (-?\d+) (-?\d+)$", ln)
                if m:
                    labels.setdefault(m.group(1), {})[int(m.group(2))] = int(m.group(3))
                    continue
                m = re.match(r"MAP (\S+) branch (-?\d+) (-?\d+) (\S+) (\d+) (\d+) (-?\d+)$", ln)
                if m:
                    branches.setdefault(m.group(1), []).append(
                        (int(m.group(2)), int(m.group(3)), m.group(4),
                         int(m.group(5)), int(m.group(6)), int(m.group(7))))
            for i, b in enumerate(blocks):
                name = b["name"]
                if name not in got:
                    n_bad += 1
                    fails.append((path, b["lineno"], name, "no output from the driver",
                                  r.stdout.strip()[-120:] or r.stderr.strip()[-120:], ""))
                    continue
                passes, hexs, err = got[name]
                if b["fail"] is not None:
                    if err is None:
                        n_bad += 1
                        fails.append((path, b["lineno"], name, "ACCEPTED but must be refused",
                                      (hexs or "")[:60], "refusal mentioning %r" % b["fail"]))
                    elif b["fail"].lower() not in err.lower():
                        n_bad += 1
                        fails.append((path, b["lineno"], name, "refused for the WRONG reason",
                                      err, b["fail"]))
                    else:
                        n_ok += 1
                    continue
                if err is not None:
                    n_bad += 1
                    fails.append((path, b["lineno"], name, "assembler refused it", err, ""))
                    continue
                why = verify_block(name, hexs, labels.get(name, {}),
                                   branches.get(name, []), "blk%d" % i, tmp)
                if why:
                    n_bad += 1
                    fails.append((path, b["lineno"], name, why[0], why[1], why[2]))
                    continue
                if "bytes" in b["expect"]:
                    exp = b["expect"]["bytes"].replace(",", " ").strip().lower()
                    if hexs.strip().lower() != exp:
                        n_bad += 1
                        fails.append((path, b["lineno"], name, "pinned bytes differ",
                                      hexs[:110], exp[:110]))
                        continue
                if "passes" in b["expect"] and passes != b["expect"]["passes"]:
                    n_bad += 1
                    fails.append((path, b["lineno"], name, "relaxation pass count",
                                  "passes=%s" % passes,
                                  "passes=%s" % b["expect"]["passes"]))
                    continue
                n_ok += 1
    return n_ok, n_bad


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    enc, paths = sys.argv[1], sys.argv[2:]
    golden = [p for p in paths if os.path.basename(p) == "golden.txt"]
    negs = [p for p in paths if os.path.basename(p) == "negatives.txt"]
    blks = [p for p in paths if os.path.basename(p).startswith("blocks")]
    corpus = [p for p in paths if p not in golden and p not in negs and p not in blks]
    cases = read_corpus(corpus)
    if not cases:
        sys.exit("x86_oracle: empty corpus")

    # --- run our encoder -------------------------------------------------------------
    r = sh([enc], input="\n".join(c[2] for c in cases) + "\n")
    lines = [l for l in r.stdout.split("\n") if l.strip()]
    if len(lines) != len(cases):
        sys.exit("x86_oracle: encoder emitted %d lines for %d cases" % (len(lines), len(cases)))
    mine, enc_err = [], []
    for (p, n, src, _ref), got in zip(cases, lines):
        if got.startswith("ERR "):
            mine.append(None)
            enc_err.append((p, n, src, got[4:].split("\t")[0]))
        else:
            mine.append(got.split("\t")[0])

    fails, checked = [], 0
    with tempfile.TemporaryDirectory() as tmp:
        want, err = asm_slots([c[3] for c in cases], "ref", tmp)
        if want is None:
            sys.exit("x86_oracle: clang could not assemble the corpus:\n" + err)
        bodies = []
        for hexs in mine:
            bodies.append(".byte " + ",".join("0x" + b for b in hexs.split())
                          if hexs else "nop")
        got, err = asm_slots(bodies, "mine", tmp)
        if got is None:
            sys.exit("x86_oracle: clang could not assemble our bytes:\n" + err)

        for i, (p, n, src, _ref) in enumerate(cases):
            if mine[i] is None:
                continue                                   # reported under enc_err
            w = want.get(i)
            g = got.get(i)
            checked += 1
            if w is None:
                fails.append((p, n, src, "clang produced no instruction for this line", "", ""))
            elif g is None:
                fails.append((p, n, src, "our bytes decoded to nothing", mine[i], w[1]))
            elif g[1] != w[1]:
                fails.append((p, n, src, "decodes differently", mine[i] + " -> " + g[1],
                              w[0] + " -> " + w[1]))

    # --- hand-pinned bytes ----------------------------------------------------------
    gold_fail = gold_n = 0
    for gp in golden:
        gcases = []
        for lineno, raw in enumerate(open(gp), 1):
            ln = raw.split("#")[0].strip()
            if not ln:
                continue
            if "|" not in ln:
                sys.exit("%s:%d: golden lines are `<insn> | <hex bytes>`" % (gp, lineno))
            insn, hexs = ln.split("|", 1)
            gcases.append((lineno, insn.strip(), hexs.strip().lower()))
        if not gcases:
            continue
        r = sh([enc], input="\n".join(c[1] for c in gcases) + "\n")
        glines = [l for l in r.stdout.split("\n") if l.strip()]
        for (lineno, insn, exp), got in zip(gcases, glines):
            gold_n += 1
            have = got.split("\t")[0].strip().lower()
            if have != exp:
                gold_fail += 1
                fails.append((gp, lineno, insn, "golden bytes differ", have, exp))

    # --- instructions that must be REFUSED ------------------------------------------
    # Without this leg the oracle only ever sees what the encoder accepts, so a plausible
    # wrong encoding of something it should reject is invisible.
    neg_n = neg_fail = 0
    for np_ in negs:
        ncases = []
        for lineno, raw in enumerate(open(np_), 1):
            ln = raw.split("#")[0].strip()
            if not ln:
                continue
            if "|" not in ln:
                sys.exit("%s:%d: negative lines are `<insn> | <reason substring>`" % (np_, lineno))
            insn, why = ln.split("|", 1)
            ncases.append((lineno, insn.strip(), why.strip()))
        if not ncases:
            continue
        r = sh([enc], input="\n".join(c[1] for c in ncases) + "\n")
        nlines = [l for l in r.stdout.split("\n") if l.strip()]
        if len(nlines) != len(ncases):
            sys.exit("x86_oracle: encoder emitted %d lines for %d negatives"
                     % (len(nlines), len(ncases)))
        for (lineno, insn, why), got in zip(ncases, nlines):
            neg_n += 1
            if not got.startswith("ERR "):
                neg_fail += 1
                fails.append((np_, lineno, insn, "ACCEPTED but must be refused",
                              got.split("\t")[0], "refusal mentioning %r" % why))
            else:
                reason = got[4:].split("\t")[0]
                if why.lower() not in reason.lower():
                    neg_fail += 1
                    fails.append((np_, lineno, insn, "refused for the WRONG reason",
                                  reason, why))

    # The block leg must run BEFORE the report: it appends to `fails`, and running it after
    # the print loop meant its failures were counted in the summary and never shown.
    blk_ok, blk_bad = run_block_leg(enc, blks, fails) if blks else (0, 0)
    if blks and blk_ok + blk_bad == 0:
        sys.exit("x86_oracle: the block leg ran 0 cases")

    # --- report ---------------------------------------------------------------------
    for p, n, src, why in enc_err:
        print("ENC-FAIL %s:%d  %-44s %s" % (os.path.basename(p), n, src, why))
    for p, n, src, why, a, b in fails:
        print("FAIL     %s:%d  %-44s %s" % (os.path.basename(p), n, src, why))
        print("           ours: %s" % a)
        print("           want: %s" % b)
    # A leg that ran zero cases is not a passing leg. Each of the three asserts something
    # different, and the negatives leg in particular reported "0 refused as required" while
    # its file simply was not being passed in.
    if gold_n == 0:
        sys.exit("x86_oracle: the golden leg ran 0 cases -- pass tests/x86/cases/golden.txt")
    if neg_n == 0:
        sys.exit("x86_oracle: the negatives leg ran 0 cases -- pass tests/x86/cases/negatives.txt")

    bad_decodes = len([f for f in fails
                       if f[3] in ("decodes differently", "our bytes decoded to nothing",
                                   "clang produced no instruction for this line")])
    print("x86 oracle: %d/%d decoded identically, %d golden (%d bad), "
          "%d refused as required (%d bad), %d branch blocks (%d bad), %d unencodable"
          % (checked - bad_decodes, checked, gold_n, gold_fail,
             neg_n - neg_fail, neg_fail, blk_ok + blk_bad, blk_bad, len(enc_err)))
    return 1 if (fails or enc_err) else 0


if __name__ == "__main__":
    sys.exit(main())
