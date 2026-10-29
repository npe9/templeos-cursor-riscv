#!/usr/bin/env python3
"""Which of an app's NASA functions did the exercise actually RUN?

APPLE'S gcov IGNORES -f, so there are no "function X called N returned" records to read. The
first version of this tool parsed for exactly those, found none, and reported "0 of 56 NASA
functions run" -- while the transcript plainly showed every one of them running. A measuring tool
that cannot find its subject and reports a number anyway is the blind-spot shape this whole suite
is built around, so: the count of parsed line records is printed, and zero is a hard failure.

PER-FUNCTION EXECUTION IS DERIVED FROM **LINE** COUNTS. Find each function's definition line in
NASA's source, then walk forward to the first line gcov marked executable (a count, or ##### for
zero) and read it. That line is the function's first statement, so its count is the function's
entry count.

The DENOMINATOR is NASA's own function list, taken from the source rather than from the gcov
output -- a function gcov dropped entirely must read as a miss, not vanish from the total.
"""
import glob
import os
import re
import sys

app = sys.argv[1]
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


def gcov_counts(path):
    """line number -> execution count, for the lines gcov considered executable."""
    out = {}
    for raw in open(path, errors="replace"):
        parts = raw.split(":", 2)
        if len(parts) < 3:
            continue
        cnt, ln = parts[0].strip(), parts[1].strip()
        if not ln.isdigit() or cnt == "-":
            continue
        out[int(ln)] = 0 if cnt[0] in "#=" else int(cnt.rstrip("*"))
    return out


# **THE NAME IS NOT REQUIRED TO CARRY THE APP'S PREFIX, AND IT USED TO BE.**
#
# This was `((?:%s|%s)_\w+)` % (app, app.upper()) -- a function had to be called DS_Something to
# be counted. Seven apps went by without that mattering, because MD, MM, CS, LC, HK, HS and SC
# name every one of their functions after themselves. DS does not: ds_table.c defines
# TableDestFileUpdate and TableFilterUpdate, which NASA declares at the top of the .c rather than
# in a header -- local in intent, external in linkage.
#
# THE FAILURE WAS SILENT AND IT WAS THE WORST KIND. The two functions vanished from the
# NUMERATOR *and* the DENOMINATOR together, so the gate printed a confident "23 of 23" for a file
# with 25 functions -- and would have gone on printing it had neither function ever run. A gate
# that cannot see a thing reports success about it; see docs/ on not-found passes.
#
# WIDENING IT COSTS NOTHING, WHICH WAS MEASURED RATHER THAN ASSUMED. Running both patterns over
# all eight apps' sources adds exactly these two names and no others -- MD 36, MM 46, CS 120,
# LC 56, HK 26, HS 52 and SC 69 are unchanged to the function. The guards that keep a CALL from
# matching are unchanged too: the match is anchored at column 0, and the loop below skips any
# line ending in `;`.
DEF = re.compile(r"^[A-Za-z_][\w \t\*]*?\b(\w+)\s*\(")

# **AND THE RETURN TYPE MAY BE ON ITS OWN LINE**, which is what clang-format does when the
# signature would not otherwise fit. DEF needs at least one character of return type BEFORE the
# name on the same line, so a definition written
#
#     CFE_Status_t
#     TO_LAB_EncodeOutputMessage(const CFE_SB_Buffer_t *SourceBuffer, ...)
#
# matched NOTHING: the name starts at column 0, and the `\b` in DEF cannot sit inside an
# identifier. to_lab_passthru_encode.c is written exactly that way, and this gate reported
#
#     OK   to_lab_passthru_encode.c  0/0
#
# **a vacuous PASS over a file whose one function it could not see** -- with six gcov line
# records right there proving the file had been compiled and run. Numerator and denominator
# vanished together, which is the same silent shape the DS note above records, and the same shape
# check_coverage.py was taught to handle for the C side. The two gates share the blind spot and
# neither covered the other, because both were written against the same assumption.
#
# TYPE_ONLY is the continuation test: a line that is nothing but an identifier (optionally with
# stars or `static`/`const`) is a candidate return type, and the NEXT line is where the name is.
# The loop below reports the definition at the TYPE's line, which is also where gcov puts the
# function's first executable record -- so the forward scan for a line count still works.
#
# MEASURED, AND THE MEASUREMENT CONTRADICTED THE GUESS. The first version of this comment said
# the fix "adds exactly one name and changes no other count". Running both patterns over all
# eleven apps says otherwise -- it adds FOUR names in apps this gate had already called 100%:
#
#     MD  36 -> 37   MD_ReadDwellTable
#     CS 120 -> 123  CS_RefreshTableHandleAndAddress, CS_ComputeEepromMemory, CS_TableInit
#     TO_lab          TO_LAB_EncodeOutputMessage
#
# All four DO run -- MD now reports 37 of 37 and CS 123 of 123 -- so no behaviour was unverified.
# But "36 of 36" and "120 of 120" were the wrong NUMBERS for months, counted over a denominator
# four functions short, and **had any of those four never run, this gate could not have said so**.
# A percentage is only as good as the denominator, and a denominator this tool computes from text
# it cannot fully read is the thing to distrust.
#
# The other seven are unchanged to the function: MM 46, LC 56, HK 26, HS 52, SC 69, DS 84, FM 68
# and CI_lab 14.
TYPE_ONLY = re.compile(r"^(?:static\s+|const\s+)*[A-Za-z_]\w*\s*\**\s*$")

# **WHICH SOURCES ARE GATED, READ FROM THE SMOKE'S OWN SRC_C.**
#
# The first six apps were gated and exercised in one commit each, so every source under
# fsw/src was in the build and a missing .gcov could only mean the measurement had failed --
# which is what the exit below is for, and it has fired.
#
# SC is being gated source by source. Globbing fsw/src then demanded a .gcov for sc_app.c,
# sc_cmds.c and sc_dispatch.c, which are not compiled yet, and the gate refused to run at all.
# Deleting the exit would have been the wrong repair: it is the only thing standing between this
# tool and the "0 of 56 functions" it once printed from no data.
#
# So the denominator is now the sources the smoke actually COMPILES, and the ones it does not are
# listed by name. A gated source with no .gcov is still a hard failure; an ungated one is reported
# as ungated, and the printed total says which of the two it was.
def gated_sources(app):
    smoke = os.path.join(ROOT, "tests", "scripts", "run_cfs_xlat_smoke.sh")
    txt = open(smoke, errors="replace").read()
    return set(re.findall(r"\$%s/fsw/src/(\w+\.c)" % app.upper(), txt))


GATED = gated_sources(app)
if not GATED:
    sys.exit("FAIL exercised -- the smoke names no $%s/fsw/src source, so there is nothing to"
             " measure and a number here would be from no data" % app.upper())

tot = run = 0
nrecords = 0
ungated = []
for src in sorted(glob.glob("%s/vendor/%s/fsw/src/*.c" % (ROOT, app))):
    base = os.path.basename(src)
    if base.endswith("_eds_dispatch.c"):
        continue  # excluded by the build: CFE_EDS_ENABLED is off
    if base not in GATED:
        ungated.append(base)
        continue
    gcov = base + ".gcov"
    if not os.path.exists(gcov):
        sys.exit("FAIL exercised -- no %s, so %s measured NOTHING" % (gcov, base))
    counts = gcov_counts(gcov)
    nrecords += len(counts)
    lines = open(src, errors="replace").read().split("\n")
    names, miss = [], []
    for i, l in enumerate(lines):
        m = DEF.match(l)
        if not m and TYPE_ONLY.match(l) and i + 1 < len(lines):
            # a lone return type: the name is on the next line, so match the pair joined
            nxt = lines[i + 1]
            if not nxt.rstrip().endswith(";"):
                m = DEF.match(l.rstrip() + " " + nxt.lstrip())
        if not m or l.rstrip().endswith(";"):
            continue
        names.append(m.group(1))
        hit = None
        for j in range(i + 1, min(i + 120, len(lines))):
            if (j + 1) in counts:
                hit = counts[j + 1]
                break
        if not hit:
            miss.append(m.group(1))
    tot += len(names)
    run += len(names) - len(miss)
    print("  %s %-22s %2d/%-2d %s" % ("OK  " if not miss else "MISS", base,
                                      len(names) - len(miss), len(names), " ".join(miss)))
if nrecords == 0:
    sys.exit("FAIL exercised -- parsed no line records at all; this measured nothing")
print("%s-exercised: %d of %d NASA functions run by the exercise (%d gcov line records%s)"
      % (app.lower(), run, tot, nrecords,
         "" if not ungated else "; NOT GATED and so NOT counted: " + " ".join(sorted(ungated))))
