#!/usr/bin/env python3
"""Every NASA #define the translation needs must exist in the translation.

TWO PASSES, AND THE SECOND EXISTS BECAUSE THE FIRST COVERS ABOUT HALF.

PASS ONE pairs a translated file with the NASA header of the SAME BASENAME (plus a small ALIASES
map and the `default_` spelling) and demands every #define that header carries. It is precise
about WHO should carry what, and it is blind to consolidation: the translation routinely folds
several NASA headers into one file -- `sc_cfg.HC` alone carries five -- so 137 app headers paired
with nothing and demanded nothing, while this gate's summary read "all defined somewhere".

PASS TWO asks the question that actually matters: **a #define the compiled code never mentions
does not need translating; one it DOES mention must exist.** So the demand is derived from the
gated sources -- every NASA #define appearing on a LIVE line of a source in SRC_C, whatever
header it came from. 1,486 constants against pass one's 875, with no per-header bookkeeping.

THE DESIGN THAT WAS TRIED FIRST AND MEASURED AWAY. The obvious repair is a declared mapping: each
translated file carries a `// NASA-HEADERS:` line naming what it consolidates, and the gate
refuses any NASA header no file claims. It was built far enough to measure and then removed.
Claiming every header demands 1,529 constants, and most are CONFIGURATION THE PORT LEGITIMATELY
DOES NOT USE -- `cfe_es_internal_cfg.h` alone is 80 defines with nothing in the translation
referencing any of them -- so it needed an exemption list bigger than the rule. Use beats
membership, and it cannot rot.

LIVENESS IS LOAD-BEARING. A raw token scan reported `CFE_TIME_OUT_OF_RANGE` absent; its three
uses are all inside `#if CFE_PLATFORM_TIME_CFG_SRC_*` arms this configuration excludes.
`cfs_live.live_raw` blanks the lines the configuration does not compile -- the same machinery
check_members uses, moved into a shared module rather than copied, which is what `cfs_text.py`
exists to prevent.

WHAT IT CANNOT SEE, SAID PLAINLY

  * A constant the translation spells as something other than a `#define` -- a C compound literal
    becomes a function, a struct constant becomes a global. Those are in USED_NOT_DEFINED with
    the form each takes, and an entry that becomes untrue FAILS: the gate refuses an exemption
    for a name the translation now defines.
  * A #define used only through a macro that expands to it. The scan is of identifiers in the
    live text, so a name that only ever appears inside another macro's body in a header is not
    counted as used.
  * WHETHER THE VALUE IS RIGHT. That is check_constants, which compares values through its own
    probe-header list. This gate only answers "is it there at all".

    tools/cfs/check_defines.py $INC $SRC_C      # both passes
    tools/cfs/check_defines.py                  # pass one only; pass two REFUSES and says so
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cfs_dirs import HCDIRS, app_dirs  # noqa: E402  -- one copy of these lists
from cfs_live import live_raw         # noqa: E402  -- shared with check_members
from cfs_text import strip_comments   # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# Where NASA's headers are. The same set check_structs searches, because the question is the same:
# which file is this translated one's counterpart.
NASA_DIRS = app_dirs() + [
    os.path.join(ROOT, "vendor", "osal", "src", "os", "inc"),
    os.path.join(ROOT, "vendor", "osal", "src", "os", "shared", "inc"),
    os.path.join(ROOT, "vendor", "PSP", "fsw", "inc"),
]
for pat in ("fsw/inc", "fsw/src", "config", "option_inc", "private_inc"):
    base = os.path.join(ROOT, "vendor", "cFE", "modules")
    if os.path.isdir(base):
        for m in sorted(os.listdir(base)):
            d = os.path.join(base, m, *pat.split("/"))
            if os.path.isdir(d):
                NASA_DIRS.append(d)
base = os.path.join(ROOT, "vendor", "PSP", "fsw", "modules")
if os.path.isdir(base):
    for m in sorted(os.listdir(base)):
        d = os.path.join(base, m, "inc")
        if os.path.isdir(d):
            NASA_DIRS.append(d)

# An object-like #define: a name NOT followed immediately by `(`.
OBJ = re.compile(r"^[ \t]*#[ \t]*define[ \t]+([A-Za-z_]\w*)(?![\w(])")
# A function-like one, for the skip count.
FUN = re.compile(r"^[ \t]*#[ \t]*define[ \t]+([A-Za-z_]\w*)\(")
GUARD = re.compile(r"^[ \t]*#[ \t]*ifndef[ \t]+([A-Za-z_]\w*)")
# A definition whose BODY is a call to a macro -- the token-paste shape. `X CFGVAL(Y)` and
# `X MIDVAL(Y)` are the two cFS uses; anything of that form is a call site, not a value.
PASTE = re.compile(r"^[ \t]*#[ \t]*define[ \t]+[A-Za-z_]\w*[ \t]+[A-Za-z_]\w*\([^)]*\)[ \t]*$")

# TRANSLATED FILES WHOSE NAME DOES NOT MATCH THE NASA HEADER THEY CARRY.
#
# The pairing above is by BASENAME, so a translated file called something else is UNPAIRED -- and
# an unpaired file generates no requirement at all, which means the gate reports green on a header
# whose constants are nowhere. That is not hypothetical:
#
# Every app in this port puts its global's TYPES in `*_global.HC` while NASA declares them in
# `*_app.h`. For MD, MM, CS, LC, HK and HS that gap is closed BY ACCIDENT -- each has an
# `*_app.HC` (the translation of *_app.c) which pairs with `*_app.h` by basename and makes its
# constants required. SC's sc_app.c had not been translated yet, so sc_app.h was unpaired, and
# sc_global.HC shipped with ELEVEN of its fifteen object-like defines. Deleting SC_BYTES_IN_WORD
# produced no complaint; the omission surfaced two commits later as a compile failure in
# sc_loads.c, which needed SC_INVALID_CMD_NUMBER.
#
# So the pairing is made EXPLICIT rather than left to depend on which sources happen to be gated.
# `*_global.HC` is checked against `*_app.h` directly, for every app, which also means the
# requirement does not silently disappear if an `*_app.HC` is ever renamed or split.
# A VALUE MAY BE A LIST, and four of them are. The pairing is otherwise one NASA header per
# translated file, which left both of CI_lab's, DS's, FM's and HK's EVENT headers paired with
# nothing -- `fm_events.HC` vs `fm_eventids.h` is the same basename mismatch `*_global.HC` vs
# `*_app.h` was, and it was never noticed because the use-scoped pass covers every event id a
# gated source actually REFERENCES. The hole is exactly the ids nothing sends.
#
# **IT WAS FOUND BY A FALSE CLAIM IN A COMMENT.** ci_lab_events.HC said "check_defines will pair
# it and nothing will exercise it" about CI_LAB_INGEST_INF_EID, the one event id no gated source
# sends. Deleting that #define and re-running this gate came back GREEN -- so the comment was a
# false statement about a gate, which is the failure mode check_defines' own PARTIAL_OK notes are
# written to avoid. The measurement is what settled it; reading the code had not.
#
# MD needs the list form for a second reason: it carries its event ids in md_app.HC, which already
# pairs with md_app.h, so md_eventids.h was demanded of nobody. Pairing it found a real gap --
# MD_MSG_LEN_ERR_EID (22), which NASA defines and no MD source sends, was absent from the
# translation. Now translated.
#
# **sc_eventids.h IS DELIBERATELY NOT LISTED.** SC ships TWO event headers, sc_events.h (118
# defines) and sc_eventids.h (59), and **nothing in SC includes sc_eventids.h** -- grep the whole
# repository. It is a dead duplicate upstream, the second of the two duplicate-header findings SC
# produced, and demanding its 59 ids would make this gate insist on 53 constants that no cFS build
# can ever reach. Listing it was tried and measured; this is the measurement.
ALIASES = {
    "md_global":  "md_app",
    "mm_global":  "mm_app",
    "cs_global":  "cs_app",
    "lc_global":  "lc_app",
    "hk_global":  "hk_app",
    "hs_global":  "hs_app",
    "sc_global":  "sc_app",
    "ds_global":  "ds_app",
    "fm_global":  "fm_app",
    "ci_lab_global": "ci_lab_app",
    "to_lab_global":  "to_lab_app",
    # the event headers whose basenames do not match
    "hk_eventids":    "hk_events",
    "ds_events":      "ds_eventids",
    "fm_events":      "fm_eventids",
    "ci_lab_events":  "ci_lab_eventids",
    "to_lab_events":  "to_lab_eventids",
    # one translated file, two NASA headers
    "md_app":    ["md_app", "md_eventids"],
}

# Pairs where a translated file deliberately carries only part of NASA's header, each with the
# reason. An entry is a CLAIM and a stale one fails, because the names are listed explicitly.
PARTIAL_OK = {}

# NASA headers that no translated file claims, each with the reason it contributes nothing.
# **AN ENTRY IS A CLAIM AND A STALE ONE SHOULD FAIL**, so each names the header exactly; a header
# that later grows a #define still has to be dealt with, because the reverse check reads the file.
# NASA #defines that a gated source USES and the translation deliberately does not spell as a
# #define. Two kinds, and the difference is whether there is anything to check.
#
# **AN ENTRY USED TO BE A SENTENCE AND IS NOW A CHECK, WHERE ONE IS POSSIBLE.** The first version
# said things like "the translation provides it as a global" and verified only that it was NOT a
# #define -- so a genuinely missing constant could sit here wearing a plausible explanation. Two
# of the eight named a form that a grep then disagreed with.
#
# RENAMED: the constant exists in the translation under a different spelling, which is named here
# and MUST be present. The gate fails if it is not, so the sentence is now enforced.
USED_RENAMED = {
    "CFE_SB_DEFAULT_QOS": "CFE_SB_DEFAULT_QOS",
    # a C compound literal; HolyC has none, so cfe_sbr_route_unsorted.HC makes it a FUNCTION
    "CFE_SBR_INVALID_ROUTE_ID": "CFE_SBR_InvalidRouteId",
}

# ABSENT: the construct does not survive translation at all, and correctly so. There is no symbol
# to check, so each entry says what happened to it instead -- and a grep confirmed that none of
# these four appears anywhere in the translation's CODE, only in the comments that explain them.
USED_ABSENT = {
    "CFE_TIME_ZERO_VALUE":
        "a C compound literal `(CFE_TIME_SysTime_t){0, 0}`; cfe_tbl_internal.HC and"
        " cfe_tbl_load.HC each zero the two fields at the site, so no name survives",
    "CFE_ES_TASK_STACK_ALLOCATE":
        "NULL -- 'let ES allocate the stack'. The translation passes NULL directly, noted at"
        " cfe_es_backgroundtask.HC and cfe_time_task.HC",
    "CFE_PSP_RST_SUBTYPE_PUSH_BUTTON":
        "one of the PSP reset subtypes. This port never raises it; cfe_es_start.HC lists it in"
        " the comment enumerating the set, and no code mentions it",
    "MM_INTERNAL_OPT_CODE_MEM8_MEMTYPE":
        "a DEFINED-or-not configuration SWITCH, not a value. It is defined in NASA's default"
        " configuration, so mm_mem8.HC is live code with the guard resolved by hand -- HolyC"
        " limit #19 makes `#if <expr>` unconditionally true, which would make the guard agree"
        " by accident",
    "MM_INTERNAL_OPT_CODE_MEM16_MEMTYPE": "as MEM8 above, for mm_mem16.HC",
    "MM_INTERNAL_OPT_CODE_MEM32_MEMTYPE": "as MEM8 above, for mm_mem32.HC",
}

USED_NOT_DEFINED = dict(USED_ABSENT)
USED_NOT_DEFINED.update({k: v for k, v in USED_RENAMED.items()})

TOKEN = re.compile(r"\b[A-Za-z_]\w*\b")


def nasa_defines(path):
    """(object-like names, function-like count, paste-call count) in one NASA header."""
    names, funs, pastes = set(), 0, 0
    prev_guard = None
    try:
        lines = open(path, errors="replace").read().split("\n")
    except OSError:
        return names, 0, 0
    for i, line in enumerate(lines):
        g = GUARD.match(line)
        if g:
            prev_guard = g.group(1)
            continue
        if FUN.match(line):
            funs += 1
            continue
        if PASTE.match(line):
            pastes += 1
            continue
        m = OBJ.match(line)
        if not m:
            continue
        if m.group(1) == prev_guard:
            continue                     # the include guard itself
        names.add(m.group(1))
    return names, funs, pastes


def hc_defines(path):
    """Every name the translation #defines, object-like or not."""
    out = set()
    for line in open(path, errors="replace").read().split("\n"):
        m = re.match(r"^[ \t]*#[ \t]*define[ \t]+([A-Za-z_]\w*)", line)
        if m:
            out.add(m.group(1))
    return out


def main(argv):
    verbose = "-v" in argv
    # The gated sources, the same list the smoke hands check_coverage. The use-scoped pass below
    # needs them; without them it would compare nothing and says so rather than passing.
    srcs = [a for a in argv if a.endswith(".c") and os.path.exists(a)]
    # **THE INCLUDE PATH COMES FROM THE CALLER, NOT FROM A SECOND COPY OF IT.** The first version
    # rebuilt it from NASA_DIRS and the preprocessor refused 133 of the 134 sources: the real path
    # has 65 entries including the GENERATED config directories, which no list in tools/cfs knows
    # about. The smoke already computes it as $INC for the compiler, so it passes the same flags
    # here and the two cannot drift.
    inc = [a for a in argv if a.startswith("-I")]
    cc = os.environ.get("CC", "cc")
    # NASA header basename -> path. First match wins, and the directory order above is the same
    # one check_structs uses, so a name that exists twice resolves the same way in both.
    index = {}
    for d in NASA_DIRS:
        if not os.path.isdir(d):
            continue
        for f in sorted(os.listdir(d)):
            if f.endswith(".h") and not f.startswith("eds_") and f not in index:
                index[f] = os.path.join(d, f)

    # Every name the TRANSLATION defines, across every translated directory, collected once.
    ALL_HC = set()
    for d in HCDIRS:
        if not os.path.isdir(d):
            continue
        for f in sorted(os.listdir(d)):
            if f.endswith(".HC"):
                ALL_HC |= hc_defines(os.path.join(d, f))

    pairs = 0
    compared = 0
    skipped_fun = 0
    skipped_paste = 0
    missing = []
    unpaired = 0
    pairset = set()

    for d in HCDIRS:
        if not os.path.isdir(d):
            continue
        for f in sorted(os.listdir(d)):
            if not f.endswith(".HC"):
                continue
            hc = os.path.join(d, f)
            # hs_eventids.HC <-> hs_eventids.h, and also the config/default_ spelling. An ALIASES
            # value may be a LIST, for a translated file that carries two NASA headers.
            stem = f[:-3]
            alias = ALIASES.get(stem, stem)
            names = [alias] if isinstance(alias, str) else list(alias)
            cands = [index[n + ".h"] for n in names if (n + ".h") in index]
            if not cands:
                cands = [c for c in (index.get(stem + ".h"),
                                     index.get("default_" + stem + ".h")) if c]
            if not cands:
                unpaired += 1
                continue
            key = os.path.relpath(hc, ROOT)
            allowed = PARTIAL_OK.get(key, set())
            for cand in cands:
                pairs += 1
                want, funs, pastes = nasa_defines(cand)
                skipped_fun += funs
                skipped_paste += pastes
                compared += len(want)
                pairset |= want
                # ALL_HC, not this file's own defines -- see the module docstring.
                gone = sorted(n for n in want if n not in ALL_HC and n not in allowed)
                if gone:
                    missing.append((key, os.path.relpath(cand, ROOT), gone))
                if verbose:
                    print("  %-44s <- %-44s %d compared" % (key, os.path.relpath(cand, ROOT),
                                                            len(want)))

    if missing:
        print("FAIL cfs-defines — NASA defines a constant the translation does not. A #define", file=sys.stderr)
        print("  that was never translated is not there for check_constants to compare, so every", file=sys.stderr)
        print("  other gate passes. Translate it, or add it to PARTIAL_OK with the reason.", file=sys.stderr)
        for hc, nasa, gone in missing:
            print("    %s (vs %s) is missing %d:" % (hc, nasa, len(gone)), file=sys.stderr)
            for n in gone:
                print("        %s" % n, file=sys.stderr)
        return 1

    # ---- THE SECOND QUESTION, AND THE ONE THAT CLOSES THE HOLE --------------------------------
    #
    # Everything above pairs a translated file with the NASA header of the SAME BASENAME. The
    # translation CONSOLIDATES -- sc_cfg.HC alone carries five NASA headers -- so 137 app headers
    # paired with nothing and their #defines were demanded of nobody, while this gate reported
    # "all defined somewhere" over roughly half the headers.
    #
    # The first repair attempted was a declared `// NASA-HEADERS:` mapping per file. Measuring it
    # killed it: claiming every header demands 1,529 constants, most of which are CONFIGURATION
    # THE PORT LEGITIMATELY DOES NOT USE -- cfe_es_internal_cfg.h alone is 80 defines the
    # translation has no reason to carry -- so it would have needed an exemption list bigger than
    # the gate.
    #
    # **THE QUESTION THAT MATTERS IS USE, NOT MEMBERSHIP.** A #define the compiled code never
    # mentions does not need translating; one it DOES mention must exist. So the demand is derived
    # from the gated sources themselves: every NASA #define that appears on a LIVE line of a
    # source in SRC_C. That needs no per-header bookkeeping, cannot rot, and covers 1,486
    # constants against the 875 the pairing above reaches.
    #
    # LIVENESS IS NOT OPTIONAL HERE. A raw token scan reported CFE_TIME_OUT_OF_RANGE missing; its
    # three uses are all inside `#if CFE_PLATFORM_TIME_CFG_SRC_*` arms this configuration
    # excludes. cfs_live.live_raw blanks the lines the configuration does not compile, which is
    # the same machinery check_members uses and for the same reason.
    if srcs and not inc:
        print("FAIL cfs-defines — gated sources were given with no -I flags, so the preprocessor"
              " cannot resolve their #if conditions and the use-scoped pass would read dead code"
              " as live. Pass $INC alongside $SRC_C.", file=sys.stderr)
        return 1

    if srcs:
        used = set()
        refused = []
        for sp in srcs:
            raw = live_raw(sp, inc, cc)
            if raw is None:
                refused.append(sp)
                continue
            used |= set(TOKEN.findall(raw))
        if refused:
            print("FAIL cfs-defines — the preprocessor refused %d gated source(s), so the"
                  " use-scoped check below saw less than the whole program." % len(refused),
                  file=sys.stderr)
            for sp in refused[:5]:
                print("    %s" % os.path.relpath(sp, ROOT), file=sys.stderr)
            return 1

        # A replacement symbol is a GLOBAL or a FUNCTION, not a #define, so ALL_HC (which is
        # #defines only) cannot see it. This is every identifier the translation's own text
        # contains -- deliberately generous, because the question here is "is the name present
        # at all", and a name that appears nowhere is the failure worth catching.
        ALL_HC_SYMS = set()
        for d in HCDIRS:
            if not os.path.isdir(d):
                continue
            for f in sorted(os.listdir(d)):
                if f.endswith(".HC"):
                    ALL_HC_SYMS |= set(TOKEN.findall(
                        strip_comments(open(os.path.join(d, f), errors="replace").read())))

        every = {}
        for d in NASA_DIRS:
            if not os.path.isdir(d):
                continue
            for f in sorted(os.listdir(d)):
                if f.endswith(".h") and not f.startswith("eds_"):
                    w, _, _ = nasa_defines(os.path.join(d, f))
                    for n in w:
                        every.setdefault(n, f)
        demanded = {n: h for n, h in every.items() if n in used}
        absent = sorted(n for n in demanded
                        if n not in ALL_HC and n not in USED_NOT_DEFINED)
        stale = sorted(n for n in USED_NOT_DEFINED if n in ALL_HC)
        if absent:
            print("FAIL cfs-defines — %d NASA #define(s) are USED on a live line of a gated"
                  " source and do not exist in the translation." % len(absent), file=sys.stderr)
            print("  These are the ones basename pairing cannot see: the header they come from"
                  " has no translated file of the same name.", file=sys.stderr)
            print("  Translate them, or add a USED_NOT_DEFINED entry naming the form the"
                  " translation uses instead.", file=sys.stderr)
            for n in absent:
                print("    %-46s (%s)" % (n, demanded[n]), file=sys.stderr)
            return 1
        unfulfilled = sorted(k for k, sym in USED_RENAMED.items() if sym not in ALL_HC_SYMS)
        if unfulfilled:
            print("FAIL cfs-defines — USED_RENAMED promises a replacement symbol that the"
                  " translation does not contain. An exemption naming a form that is not there"
                  " is the explanation a missing constant would wear.", file=sys.stderr)
            for k in unfulfilled:
                print("    %s -> %s (not found)" % (k, USED_RENAMED[k]), file=sys.stderr)
            return 1
        if stale:
            print("FAIL cfs-defines — USED_NOT_DEFINED names %d constant(s) the translation DOES"
                  " define. An exemption that is no longer true is a false claim." % len(stale),
                  file=sys.stderr)
            for n in stale:
                print("    %s" % n, file=sys.stderr)
            return 1
        used_scoped = len(demanded)
        usedset = set(demanded)
    else:
        print("FAIL cfs-defines — no gated sources were given, so the use-scoped check compared"
              " nothing. Pass SRC_C the way the smoke does.", file=sys.stderr)
        return 1

    if pairs == 0:
        print("FAIL cfs-defines — no translated file was paired with a NASA header, so this", file=sys.stderr)
        print("  compared NOTHING. The pairing is by basename; check the search path.", file=sys.stderr)
        return 1

    # **THE TWO PASSES OVERLAP AND THE SUMMARY SAYS SO.** An earlier version printed both totals
    # side by side, which reads as independent coverage and invites adding them: 725 of pass
    # one's constants are also used by the code, so "875 and 1,486" is not 2,361. What pass one
    # uniquely adds is the 61 a paired header defines and the gated code never references -- the
    # translation does not strictly need them by this gate's own argument, and demanding them
    # anyway is deliberate extra strictness for the headers a file explicitly owns.
    both = pairset | usedset
    print("cfs-defines: %d distinct NASA constants are all defined somewhere in the translation"
          " -- %d because a gated source USES them on a live line, plus %d a paired header"
          " defines that the code never references (%d of the two sets overlap)"
          % (len(both), len(usedset), len(both - usedset), len(pairset & usedset)))
    print("  pairing: %d NASA headers matched a translated file by basename; %d translated files"
          " have no NASA header of that name, and the use-scoped pass is what covers what they"
          " carry" % (pairs, unpaired))
    print("  not compared: %d function-like and %d token-paste macros; %d used constants the"
          " translation spells as something other than a #define (%d renamed and checked, %d"
          " absent by construction)"
          % (skipped_fun, skipped_paste, len(USED_NOT_DEFINED), len(USED_RENAMED),
             len(USED_ABSENT)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
