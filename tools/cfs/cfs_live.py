#!/usr/bin/env python3
"""NASA's own source with the lines THIS configuration does not compile blanked out.

ONE COPY, because the second caller was about to be a second copy. `live_raw` was written for
check_members.py and check_defines.py now needs exactly the same thing -- so it moved here rather
than being duplicated, which is the shape cfs_text.py exists to prevent (four comment strippers
with three bugs between them).

The function is unchanged; its docstring below is the original and records why `cc -E` output is
NOT what this returns.
"""
import os
import re
import subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))


_DIRECTIVE = re.compile(r"^\s*#")
_LIVETOK = re.compile(r"__CFSLIVE_(\d+)__")


def live_raw(path, inc, cc):
    """NASA's own source with the lines this configuration does NOT compile blanked out.

    WHY NOT JUST `cc -E`. The obvious move is to preprocess and read the result, and the first
    version of this did -- but `cc -E` also EXPANDS MACROS, and that broke the reverse pass in a
    way worth recording. CFE_TIME_ToneData has TWO bodies behind
    `#ifdef CFE_PLATFORM_TIME_CFG_BIGENDIAN`: a byte-swapping one that assigns `.Seconds` and
    `.Subseconds` directly, and a CFE_TIME_Copy one. BIGENDIAN is not defined here, so the
    translation correctly took the second -- and the gate reported `.Seconds` missing anyway,
    because the expanded CFE_TIME_Copy contains `.Seconds` and the RAW text contains `.Seconds`
    in the DEAD branch. Two unrelated occurrences of one name, paired by a set intersection that
    could not see where either came from. That is the shape docs/ records as "a cross-check is
    worth only the inputs the two tools do not share".

    SO THIS PREPROCESSES FOR LINE LIVENESS ONLY. Every non-directive line is replaced by a unique
    marker and the directives are kept verbatim, so `#if` still evaluates against the real headers
    while nothing in the code can expand. The markers that survive name the live lines, and the
    ORIGINAL text of those lines is what comes back. Blanked lines keep their newline, so line
    numbers and brace matching are unaffected.
    """
    lines = open(path, errors="replace").read().split("\n")
    # A DIRECTIVE MAY CONTINUE ONTO THE NEXT LINE WITH A BACKSLASH, and replacing that
    # continuation with a marker breaks the directive -- mm_dump.c:263 is
    # `#if defined(A) || defined(B) \` over two lines, and clang answered "token is not a valid
    # binary operator in a preprocessor subexpression". Caught because this gate refuses to pass
    # when the preprocessor refuses it, which is the whole reason that check is there.
    keep = [False] * len(lines)
    cont = False
    for i, l in enumerate(lines):
        if _DIRECTIVE.match(l) or cont:
            keep[i] = True
            cont = l.rstrip().endswith("\\")
        else:
            cont = False
    probe = [l if keep[i] else ("__CFSLIVE_%d__" % i) for i, l in enumerate(lines)]
    tmp = os.path.join(ROOT, "build", "cfs", "members_liveprobe.c")
    os.makedirs(os.path.dirname(tmp), exist_ok=True)
    open(tmp, "w").write("\n".join(probe) + "\n")
    r = subprocess.run([cc, "-E", "-w"] + inc + [tmp], capture_output=True, text=True)
    if r.returncode:
        return None
    live = {int(m.group(1)) for m in _LIVETOK.finditer(r.stdout)}
    # A directive line is neither live nor dead code; keep it so brace matching sees the braces
    # a conditional body opens, and blank everything the configuration excluded.
    return "\n".join(l if (i in live or keep[i]) else "" for i, l in enumerate(lines))
