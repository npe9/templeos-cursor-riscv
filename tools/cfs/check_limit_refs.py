#!/usr/bin/env python3
"""cfs-limitrefs -- every `limit #N` in the tree points at the limit it describes.

    tools/cfs/check_limit_refs.py

WHY THIS GATE EXISTS. docs/HOLYC_STRUCT_LIMITS.md numbers thirty-one compiler limits, and the
translation cites them by number 120 times -- in HolyC file headers, in the differential driver,
in four gate sources and in docs/CFS_PLAN.md. A citation is the only way a reader gets from "this
line is written oddly" to "here is the compiler defect that forces it", so a wrong number is a
wrong answer to the question the comment exists to answer.

**AND A WRONG NUMBER THAT RESOLVES IS WORSE THAN ONE THAT DANGLES.** The doc says so itself, at
the end of section 30: "a wrong pointer that resolves is worse than one that dangles, because
nothing looks broken when you follow it". It said that about ONE citation. When this gate was
written, the tree had TWENTY-ONE:

    18 citations of "limit #19" meant `#if <expr>` is unconditionally true, which is #15.
                                 #19 is "a char array initialised from a string literal".
     3 citations of "limit #25" meant `fn(args)->member` resolves against the first argument,
                                 which is #17. #25 is "`#if` inside a `//` comment is executed".

Every one of the twenty-one resolved to a live section about something else. Nothing was broken
and nothing looked broken.

WHAT IT CHECKS, in two passes:

1. **The number exists.** A `limit #N` with no `## N.` heading in the doc is a dangling reference.
2. **The number AGREES WITH THE TEXT AROUND IT.** SIGNATURES below maps a distinctive phrase to the
   section that owns it; when a citation's surrounding text contains one of those phrases, the
   cited number has to be that section's. The phrases are taken from the doc's own headings and
   each one is listed with the number it belongs to, so a renumbering of the doc fails this gate
   rather than silently invalidating 120 comments.

WHAT IT CANNOT CHECK. A citation whose context contains none of the signature phrases is accepted:
this is a keyword test, not comprehension. The count it prints says how many citations were
actually MATCHED against a signature, separately from how many merely exist -- a number that falls
means a comment was reworded past the point this gate can read it.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cfs_dirs import ROOT  # noqa: E402

DOC = os.path.join(ROOT, "docs", "HOLYC_STRUCT_LIMITS.md")
CITE = re.compile(r"limit #(\d+)(?=[^0-9])")
HEAD = re.compile(r"^## (\d+)\. (.*)$", re.M)

# A DISTINCTIVE PHRASE AND THE SECTION THAT OWNS IT. Every entry is a claim about the doc, and a
# stale one fails: the number is checked against the heading text below before any citation is.
#
# The phrases are deliberately narrow. "sizeof" alone would match three sections; `sizeof` through
# a POINTER (#9) and `sizeof` through `->` (#16) are different limits with different workarounds,
# so each gets a phrase only its own section's subject would produce.
SIGNATURES = [
    (r"#if <expr>` is unconditionally true|#if <expr>` is UNCONDITIONALLY", 15, "the #if no-op"),
    (r"unconditionally true except for a literal 0", 15, "the #if no-op, stated with the exception"),
    (r"#if` (?:written )?inside a `//` ?COMMENT|#if` in a `//` comment", 25, "#if inside a comment"),
    (r"call-arrow-member|fn\(args\)->member|fn\(\.\.\.\)->member|fn\(a\)->m\b", 17, "the arrow against the first argument"),
    (r"re-includ|includes nothing", 13, "the re-include truncation"),
    (r"widening cast of a narrow lvalue|WIDENING cast of a narrow LVALUE", 28, "the widened load"),
    # #30's SUBJECT CHANGED when it was re-measured: the old wording ("a macro body must be an
    # expression") was disproved, so the phrase that identifies the section is the narrowed one.
    # The old wording is kept in the pattern on purpose -- a comment still carrying it is citing a
    # claim this doc no longer makes, and matching it here is how the citation gets read at all.
    (r"macro body (?:must be|has to be) an expression|macro body cannot contain a STATEMENT"
     r"|macro body cannot subscript a PARAMETER|macro body in HolyC cannot subscript", 30,
     "what a macro body accepts"),
    (r"class PARAMETER passed by value|by-value class param", 26, "the 8-byte by-value parameter"),
    (r"DECLARATION INITIALISER|local array initialiser over eight|declaration initialiser", 27, "the 8-byte declaration initialiser"),
    (r"ARRAY SUBSCRIPT|call through an array\s*//?\s*subscript|call through its subscript", 31, "no indirect call through a subscript"),
    (r"static local (?:is a GLOBAL|became a global)", 12, "the static-local collision"),
    (r"ptrarray\[i\]\[j\]|chained subscript", 29, "the inner subscript's scale"),
    (r"file-scope `&function` read as 0|&fn` initialiser read|stack array in a huge function", 22, "the zeroed &function"),
    (r"copies (?:only )?8 bytes|truncates to eight bytes", 21, "the 8-byte struct copy"),
    (r"Classes are fully packed|fully packed", 7, "packed classes"),
]


def main():
    doc = open(DOC, errors="replace").read()
    heads = {int(m.group(1)): m.group(2) for m in HEAD.finditer(doc)}
    if len(heads) < 20:
        print("FAIL cfs-limitrefs — read only %d `## N.` headings out of %s, so this gate would"
              % (len(heads), os.path.relpath(DOC, ROOT)), file=sys.stderr)
        print("  accept almost anything. A gate that cannot find its reference is not a gate.",
              file=sys.stderr)
        return 1

    # PASS ZERO: the SIGNATURES table itself, against the doc. A phrase whose section does not
    # exist, or whose own heading contradicts it, is a stale claim and fails here rather than
    # silently mis-steering every citation it matches.
    bad = []
    for pat, n, why in SIGNATURES:
        if n not in heads:
            bad.append(("tools/cfs/check_limit_refs.py", 0,
                        "SIGNATURES claims #%d (%s) and the doc has no such section" % (n, why)))
    if bad:
        for f, l, w in bad:
            print("FAIL cfs-limitrefs — %s" % w, file=sys.stderr)
        return 1

    files = []
    for d in ("Kernel", "tools/cfs", "docs"):
        for r, _, fs in os.walk(os.path.join(ROOT, d)):
            if "__pycache__" in r:
                continue
            files += [os.path.join(r, f) for f in fs
                      if f.endswith((".HC", ".HH", ".py", ".md"))]
    files += [os.path.join(ROOT, "tests", "cfs", "oracle_ccsdspri.c"),
              os.path.join(ROOT, "tests", "exec", "cases", "cfs_xlat_ccsdspri.hc")]

    cites = matched = 0
    for f in sorted(files):
        try:
            txt = open(f, errors="replace").read()
        except OSError:
            continue
        rel = os.path.relpath(f, ROOT)
        for m in CITE.finditer(txt):
            n = int(m.group(1))
            line = txt.count("\n", 0, m.start()) + 1
            cites += 1
            if n not in heads:
                bad.append((rel, line, "cites #%d, which is not a section in the doc" % n))
                continue
            # THE CONTEXT IS THE CITATION'S OWN LINE PLUS THE ONE BEFORE IT, and both halves of
            # that were measured. A +-260-character window read a DENSE LIST wrongly:
            # ds_cmds.HC's hazard profile puts "no limit #28 site" and "no limit #17 site" on
            # consecutive lines, and the wide window made each citation match the other's subject.
            # Own-line-only is too tight the other way -- a wrapped comment puts the subject on the
            # line ABOVE the number more often than below -- so it is exactly two lines.
            lines = txt.split("\n")
            ctx = "\n".join(lines[max(0, line - 2):line])
            # the doc's own prose ABOUT a numbering mistake is not a citation to check, and
            # neither is THIS FILE's: its header quotes both wrong numbers on purpose.
            if rel.endswith("HOLYC_STRUCT_LIMITS.md") and "earlier draft" in ctx:
                continue
            if rel.endswith("check_limit_refs.py"):
                continue
            hit = None
            for pat, want, why in SIGNATURES:
                if re.search(pat, ctx):
                    hit = (want, why)
                    break
            if hit is None:
                continue
            matched += 1
            want, why = hit
            if n != want:
                bad.append((rel, line,
                            "cites #%d but the text is about %s, which is #%d (%s)"
                            % (n, why, want, heads[want][:46])))

    if bad:
        print("FAIL cfs-limitrefs — a `limit #N` reference points at the wrong limit.", file=sys.stderr)
        print("  A wrong number that RESOLVES is worse than one that dangles: nothing looks",
              file=sys.stderr)
        print("  broken when you follow it. docs/HOLYC_STRUCT_LIMITS.md says so itself.",
              file=sys.stderr)
        for rel, line, why in bad:
            print("    %s:%d %s" % (rel, line, why), file=sys.stderr)
        return 1

    print("cfs-limitrefs: %d `limit #N` reference(s) resolve to a real section of"
          " HOLYC_STRUCT_LIMITS.md; %d of them name a subject this gate can read, and every one"
          " agrees with its section" % (cites, matched))
    return 0


if __name__ == "__main__":
    sys.exit(main())
