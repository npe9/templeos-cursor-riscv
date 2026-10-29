#!/bin/bash
# Fetch NASA's cFS sources for the translation work. Pinned by commit so a transcript recorded
# today can be reproduced: the differential oracle compares against THESE bytes, and an upstream
# move would change the reference without changing anything in this tree.
set -eu
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
V="$ROOT/vendor"
CFE_SHA="546a002515be5a1e3b66f9ae2c14f948d9cec76f"
PSP_SHA="53df1d54c3d29fd23832c59df1104de07a043af2"
OSAL_SHA="dad0ee99c121f2ecc11f8c0798c1e836e41d8ab1"
# The first cFS APP. Pinned on the dev branch for the same reason cFE is: cFE here is
# 7.0.1+dev, a day later than this commit, and MD's v7.0.1 tag predates both.
MD_SHA="65eb7b3b0aa8acd05076128a623cd696582b6d7c"
# The second cFS APP, and the OTHER memory app: MM pokes and dumps arbitrary memory where MD
# only reads it, so it needs the WRITE half of the simulated window MD established.
MM_SHA="0a767de5bbb6da05d7b5705e75221495aca444f9"
# The THIRD cFS APP, and the one that COMPLETES THE MEMORY TRIO: MD reads memory, MM writes it,
# CS checksums it -- so CS is the app that notices when MM's damage was not intended. Pinned on
# the dev branch for the same reason as the other two: this commit is dated one day before the
# cFE pin, exactly as MD's is.
CS_SHA="795e387fce497c698c87a5a68f2a9014f13c3ce8"
# The FOURTH cFS APP. LC (Limit Checker) watches telemetry against limits and fires actions when
# one is breached -- so it is the first app whose INPUT is other apps' packets rather than memory,
# and the first that CAUSES something (it sends a stored command) instead of only reporting. Chosen
# over HS/SC/DS/FM because module_deps reports 34 cFE+OSAL calls and ZERO missing symbols: nothing
# new has to be simulated. Pinned one day before the cFE pin, exactly as MD, MM and CS are.
LC_SHA="32c76661dc339247d1c3b9250ed27dd18c34a344"
# The FIFTH cFS APP. HK (Housekeeping) subscribes to OTHER APPS' telemetry and copies selected
# fields into combined packets -- so it is the first app whose whole job is the four already
# translated: MD, MM, CS and LC each produce an HK packet, and HK is what collects them. 1,582
# lines over five sources, and module_deps reports ZERO missing functions: the only three names
# it needs that this port lacks are MACROS (CFE_ES_MEMADDRESS_C, CFE_ES_MEMADDRESS_TO_PTR --
# already written out for MM and CS -- and CFE_RESOURCEID_TO_ULONG).
#
# **SCH WAS THE OBVIOUS CANDIDATE AND IS NOT TRANSLATABLE AGAINST THIS cFE PIN.** The Scheduler
# is what sends LC its sample-actionpoint message, so it was the natural fifth -- 2,634 lines,
# four sources and NO call cycle at all, the cleanest dependency graph of any remaining app. But
# its newest release is v2.2.2 and it is written against the cFE **6.x** API: CFE_SB_InitMsg,
# CFE_SB_SendMsg, CFE_SB_RcvMsg, CFE_SB_GetMsgId, CFE_SB_GetCmdCode, CFE_SB_GetTotalMsgLength and
# CFE_ES_RegisterApp, none of which exist in Draco. There is no draco-integration branch. So SCH
# needs a cFE-6-to-7 shim layer before a line of it can be translated, which is a different job
# from translating it -- and it is a finding about the cFS ecosystem rather than about this port:
# the apps have NOT all moved to the current core API. HK and HS both have draco-integration
# branches and use CFE_MSG_*/CFE_SB_TransmitMsg; SCH, as of this pin, does not.
HK_SHA="766dab1591b95ff89d99baaab9b43d234de4e699"
# The SIXTH cFS APP, and the first that needs SIMULATED HARDWARE RATHER THAN SIMULATED MEMORY.
# HS (Health & Safety) is the watchdog app: it pets the hardware watchdog, watches that the other
# applications are still checking in, watches the event stream for a configured pattern, and reads
# CPU utilisation. module_deps reports SEVEN sources with **NO CALL CYCLE AT ALL** -- the cleanest
# dependency graph of any app in this port -- and eight missing symbols, every one of them PSP:
#
#   CFE_PSP_WatchdogEnable / WatchdogService / WatchdogSet      a watchdog timer
#   CFE_PSP_IODriver_FindByName / IODriver_Command              an I/O driver abstraction
#   CFE_PSP_IODriver_CONST_STR / U32ARG / VPARG                 header `static inline`s, which
#                                                               travel with their caller
#
# So two devices have to be simulated where MD, MM and CS needed only a memory window. Pinned on
# the dev-merge commit for the same reason as the five before it.
HS_SHA="947b903174bca0878210e7fbc53104cff8e7b335"
# The SEVENTH cFS APP, and the one chosen because it needs NO new simulated device at all.
# SC (Stored Command) is the onboard sequencer: it holds Absolute Time Sequences and Relative Time
# Sequences uploaded from the ground and releases their commands onto the software bus when their
# time arrives. So it is the app that CLOSES THE LOOP on LC -- LC fires an RTS request when a limit
# breaks, and SC is what actually runs that RTS.
#
# **CHOSEN BY MEASURING NEW SIMULATION SURFACE, which is this project's real selection criterion.**
# Five apps remained translatable (DS, FM, SC, CI_lab, TO_lab) with ZERO cFE-6.x legacy calls, so
# none is blocked the way SCH is. What separates them is what has to be invented before a line can
# be gated:
#
#   SC      ~4545 lines, 20 sources   NOTHING new            34 distinct CFE/OS calls
#   DS      ~4626 lines, 14 sources   a filesystem           53
#   FM      ~4256 lines, 19 sources   filesystem + dirs      68
#   CI_lab  ~1003 lines, 11 sources   sockets / UDP          39
#   TO_lab  ~1075 lines, 11 sources   sockets / UDP          42
#
# **TWO CLAIMS IN THAT PARAGRAPH WENT STALE AND ARE CORRECTED ABOVE AND BELOW (2026-10-28).**
#
# It used to say all five "have draco-integration branches". **None of them does any more.**
# `git ls-remote` shows DS, FM and SC with only dev/gh-pages/main, and CI_lab/TO_lab with
# 2.4.x/dev/main. The branches were MERGED and deleted: SC's pinned 8d69410 is now reachable from
# both origin/dev and origin/main. The substance survives -- the Draco work is in dev -- but the
# test to apply to a new app is "does it call the cFE-6.x API", not "does it have that branch".
#
# A LOCAL CLONE WILL LIE ABOUT THIS. vendor/SC still carries a remote-tracking
# `remotes/origin/draco-integration` from when it was cloned, so `git branch -a` shows the branch
# as if it existed. Only `git ls-remote` (or a fetch --prune) sees that it is gone.
#
# The DS row's source and line counts are also wrong, and the real ones are measured below.
# SC's 34 matches LC's documented 34 BY THE SAME GREP METHOD -- calibrated against a finished app
# rather than counted in isolation, which is the mistake that would make the number meaningless.
# Zero missing symbols against this pin: the only grep hit, CFE_MSG_PTR, is a false positive (it is
# in cFE/modules/msg/option_inc/default_cfe_msg_hdr_pri.h and is already translated three times).
#
# **ITS ONE REAL COST IS A CONTROLLABLE CLOCK.** SC schedules on absolute and relative time and
# calls CFE_TIME_GetTime/GetUTC/GetTAI/Compare/Add/Print. TIME is already gated, so nothing new is
# simulated -- but the exercise has to ADVANCE time deterministically to make a stored sequence
# fire, which is the same shape of cost as HS's simulated watchdog and not a blocker. Like LC, SC
# is woken by a scheduler message the exercise injects directly; SCH itself stays blocked.
#
# **PINNED DIFFERENTLY FROM THE SIX BEFORE IT, and the difference is worth stating.** MD, MM, CS,
# LC, HK and HS are each pinned one day before the cFE pin, on a dev branch that was moving. SC's
# draco-integration branch has NOT moved since 2026-01-23 -- eight months before the cFE pin -- so
# this SHA is that branch's HEAD rather than a date-matched commit. That is a fact about SC's
# maintenance rather than a choice here, and it means SC is the first app in this port whose
# sources are materially older than the core it is being compiled against.
SC_SHA="8d6941096ae21be8f8be7f0977a31a244cadd236"

# The EIGHTH cFS APP. DS (Data Storage) writes software-bus packets into files on board: a packet
# arrives, DS looks it up in a filter table, and appends it to whichever of its destination files
# that filter names. It is the first app in this port that needs a FILESYSTEM.
#
# **THE MEASURED SURFACE, because the table above was wrong about two of its three numbers.**
# At this pin DS is SIX sources and 4,894 lines, not fourteen and 4,626 -- and one of the six,
# ds_eds_dispatch.c, is excluded by CFE_EDS_ENABLED, so five are live. That is SMALLER than SC's
# eight and the simplest app since HK.
#
#   measured                         table said
#   6 sources (5 live)               14
#   4,894 lines                      ~4,626
#   53 distinct CFE_*/OS_* calls     53        <- the one that was right
#
# **AND THE FILESYSTEM IS SIX CALLS, NOT A FILESYSTEM.** DS reaches the OS through exactly
# OS_OpenCreate, OS_write, OS_lseek, OS_close, OS_mv and OS_ObjectIdDefined. Every one of the 53
# already exists in the translation or the differential's fixture -- there are no missing symbols
# at this pin. What has to grow is the fixture's file STORE: it is one buffer with one descriptor
# today, and DS keeps several destination files open at once and renames them.
#
# **THE STORE'S REDESIGN WAS MEASURED BEFORE IT WAS DESIGNED, and two guesses were wrong.** An
# instrumented copy of the oracle (scratch only, never committed) counted what the EXISTING suite
# does to the file stubs, and answered three questions in one run:
#
#   114 opens, max 30 concurrent, 29 never closed   <- "one file at a time" is FALSE
#   writes/reads/seeks to a non-latest live fd: 0   <- but the 29 are DEAD; nothing touches them
#   38 distinct paths
#
# The first number says a free-list or "is slot 0 free" rule would decay permanently after the
# first leaked descriptor. The second says the existing suite really does use one file at a time,
# so keying slots BY PATH and pointing the legacy names at the most recently opened slot keeps
# every existing line. The third sizes the table from data rather than from a guess.
#
# **AND THE fd VALUE IS OBSERVABLE AFTER ALL -- THIS PARAGRAPH SAID OTHERWISE AND WAS WRONG.**
# The probe handed out 7, 8, 9, ... instead of a constant 7 and the transcript stayed
# byte-identical at 5,777 lines, which was recorded here as "the fd value is not observable".
# Building the store proved that too strong: with handles based at 0x201 the line
#
#     fs_run0 more=1 fd=7 ...  ->  fs_run0 more=1 fd=513 ...
#
# moved, because the fs module's own exercise PRINTS the handle it was given. The probe agreed
# only because the FIRST file opened still got 7. The true statement is narrower and still
# useful: a SEQUENCE STARTING AT 7 is invisible, an arbitrary base is not. So the store hands out
# 7, 8, 9, ... and the literal-handle exercises survive for a different reason -- OS_close clears
# its slot's handle, so a 7 belonging to a closed file matches nothing and falls through to the
# current slot.
#
# The lesson is the one docs/ already records about renderings: a probe agrees only while the
# values cannot tell two answers apart. Varying the base, not just the increment, is what would
# have caught it the first time.
#
# **ds_table.c NEEDS NONE OF IT.** The file I/O is in ds_file.c alone (7 calls); ds_table.c,
# ds_cmds.c, ds_app.c and ds_dispatch.c have ZERO between them. So the store grows between the
# first source and the second, not before the app.
#
# PINNED 2026-09-24, the newest commit on or before the cFE pin's date, which is the same rule MD,
# CS and LC follow. DS's dev branch is active -- it moved on 2026-10-27 -- so unlike SC this is a
# date match rather than a branch HEAD.
DS_SHA="9e5fb922f63e84d9a4507e36568f51fd90375bdb"

# The NINTH cFS APP. FM (File Manager) is the ground's hands on the onboard filesystem: copy,
# move, rename, delete, concatenate, list a directory, report free space, and write any of those
# listings to a file. DS WROTE files; FM MANAGES them, and it is the first app that needs
# DIRECTORIES rather than just paths.
#
# **CHOSEN BECAUSE DS BUILT MOST OF WHAT IT NEEDS.** The differential's file store went
# path-keyed and per-handle for DS (tests/cfs/oracle_ccsdspri.c), which is the hard half of FM's
# simulation; what FM adds is directory enumeration (OS_DirectoryOpen/Read/Close), a stat-like
# query and OS_cp/OS_mv/OS_remove. Sockets -- CI_lab and TO_lab -- are a whole new device, so FM
# is the cheaper ninth.
#
# PINNED 2026-09-24, the newest commit on or before the cFE pin's 2026-09-25, which is the rule
# MD, CS, LC and DS follow. NOTE WHAT THAT EXCLUDES: FM's static-analysis cleanup c091c0c
# ("removed assignments that are never used") is dated 2026-09-11 but was not MERGED until
# bae2d5b on 2026-10-27, so it is NOT an ancestor of this pin -- `git log --date` order is not
# ancestry, and `git merge-base --is-ancestor` is what settles it. The translation therefore
# carries those useless assignments, which is correct: it matches the pin.
#
# **THE MEASURED SURFACE, because the table above was wrong about FM too.** Ten sources and 4,496
# lines in the tree, but the BUILD compiles SEVEN of them for 4,263 lines -- not the nineteen and
# ~4,256 the row claims. What CMakeLists.txt excludes:
#
#   fm_eds_dispatch.c        121    CFE_EDS_ENABLED is off
#   fm_compression_zlib.c     46    } FM_INCLUDE_COMPRESSION defaults to FALSE, so the else()
#   fm_compression_fslib.c    69    } arm picks fm_compression_none.c and neither adapter builds
#
# **THAT COMPRESSION SET IS A THREE-WAY CONDITIONAL AND IT BROKE module_deps.** The tool's
# preference for an "unconditional" definer assumes one plain member and one variant, which every
# EDS and _v1/_v2 pair satisfies; all THREE of FM's adapters live inside FM_OPTION_SRC_FILES, so
# none is unconditional and it fell through to alphabetical and credited the symbols to
# fm_compression_fslib.c -- a file this configuration does not build. Fixed by a
# CONDITIONAL_DEFAULT table in module_deps.py; the order below is the corrected one.
#
# THE ORDER, with no call cycles at all -- simpler than DS's:
#
#   fm_compression_none.c   46     the compression seam, three functions
#   fm_table_utils.c       193
#   fm_cmd_utils.c         660
#   fm_cmds.c             1115
#   fm_child.c            1729     the largest single source in this port
#   fm_dispatch.c          268
#   fm_app.c               259
#
# Calibrated the same way DS's was: `--fresh DS` reproduces exactly the order DS was gated in.
#
# **ZERO MISSING SYMBOLS AND ALMOST NO HAZARDS.** All seven pass `cc -fsyntax-only` against the
# pinned cFE on the smoke's own include path. Of 70 distinct CFE_*/OS_* calls, four are absent
# from the translation and all four are OSAL MACROS -- OS_DIRENTRY_NAME, OS_FILESTAT_ISDIR,
# OS_FILESTAT_MODE, OS_FILESTAT_TIME. Every live source has zero casts on members, zero
# `fn(...)->m`, zero shifts, and the only `#if` in any of them is fm_child.c's
# `#ifndef OS_DIRENTRY_NAME` fallback.
#
# **THAT FALLBACK IS A TRAP WORTH NAMING.** It is `#define OS_DIRENTRY_NAME(x) ((x).d_name)`,
# while OSAL's real one (osapi-dir.h:38) is `((x).FileName)`. OSAL defines it, so in C the
# fallback is never taken -- but if the TRANSLATION omits the macro, HolyC takes the fallback and
# references a member that does not exist.
#
# CFE_ES_CalculateCRC looks like a cFE 6.x call and is not: it is in Draco's cfe_es.h:1003.
#
# WHAT FM ADDS TO SIMULATE, on top of the path-keyed file store DS built: DIRECTORIES
# (OS_DirectoryOpen/Read/Close/Rewind, ten/five/five/one uses), OS_cp, OS_remove, OS_rmdir,
# OS_mkdir, and the three OS_FILESTAT_* accessors over OS_stat, which the fixture already has.
#
# AND FM'S CHILD TASK IS CREATED BUT NEVER RUNS. cfe_es_api.c is gated so the real
# CFE_ES_CreateChildTask executes, but the simulated OS_TaskCreate registers an id and prints a
# line without invoking the entry point -- so fm_child.c, the largest source here, has to be
# driven function by function rather than through the task.
#
# FM's perf ids are 39 (main) and 44 (child), and FM ships perfids ONLY in config -- no fsw/inc
# duplicate, so none of SC's and DS's collision at 38. Measured across every app: HK 25, MD 26,
# LC 28, CS 29, MM 30, SC 38, DS 38, FM 39, HS 40, FM_CHILD 44.
FM_SHA="71386a5929368592f8e55009c5b60a9eb3e97206"

# CI_lab -- the TENTH app, and the first that needs SOCKETS. Command ingest: it binds a UDP port,
# reads raw CCSDS packets from the ground and publishes them on the software bus.
#
# **THERE IS NO draco-integration BRANCH, FOR THIS APP OR FOR to_lab.** docs/ and the project
# memory both said all four remaining apps had one; `git ls-remote --heads` says ci_lab and to_lab
# have exactly `main`, `dev` and `2.4.x`. The claim was true of DS and FM and was generalised
# without being checked.
#
# `main` IS THE DRACO-ERA ONE and `dev` is identical in shape: 17 config/default_* headers, 11
# fsw/src files, CFE_Status_t throughout, and the EDS/non-EDS source pair. `2.4.x` is the
# pre-Draco layout -- no config/ directory at all, 5 sources, no CFE_Status_t -- so it is the
# wrong one despite sounding like a release. Shape, not branch name, is what says which.
#
# ONLY FOUR OF THE SIX SOURCES ARE BUILT: CFE_EDS_ENABLED picks ci_lab_eds_dispatch.c +
# ci_lab_eds_decode.c, and the else branch picks ci_lab_dispatch.c + ci_lab_passthru_decode.c.
# This port builds the else, so the gated set is 656 of the 1,065 lines.
CI_LAB_SHA="6d8ef339b787544a94e960dda106d0fcc254bc3c"

# TO_lab -- the ELEVENTH app and the LAST one with a NASA repository to pin. Telemetry output: the
# downlink twin of CI_lab. It takes packets off the software bus and writes them to a UDP socket,
# where CI_lab reads them off a socket and puts them on the bus.
#
# **main AND dev ARE THE DRACO SHAPE; 2.4.x IS NOT, AND THIS WAS MEASURED, NOT INFERRED FROM
# CI_lab.** `git ls-remote --heads` gives to_lab exactly 2.4.x, dev and main -- the same three
# CI_lab has, and still no draco-integration branch. Checking each one out:
#
#   main    22 config/ headers   11 fsw/src files   40 CFE_Status_t   2 EDS sources
#   dev     22                   11                 40                2
#   2.4.x    0                    5                  0                0
#
# So 2.4.x is the pre-Draco layout with no config/ directory, exactly as for CI_lab, and the pin
# is `main` for the same reason CI_lab's is: it is the branch whose shape matches the cFE pin.
#
# FOUR OF THE SIX SOURCES ARE BUILT. CFE_EDS_ENABLED picks to_lab_eds_dispatch.c +
# to_lab_eds_encode.c; the else branch picks to_lab_dispatch.c + to_lab_passthru_encode.c. This
# port builds the else, so the gated set is 1,093 of the 1,441 source lines:
#
#   to_lab_app.c             593
#   to_lab_cmds.c            327
#   to_lab_dispatch.c        121
#   to_lab_passthru_encode.c  52
#
# **IT HAS A TABLE AND CI_lab DID NOT.** config/default_to_lab_tbl.h, _tbldefs.h and _tblstruct.h
# carry a SUBSCRIPTION table -- the list of message ids TO_lab downlinks -- so this app needs
# cFE Table Services the way DS, FM, CS, LC, HK, HS and SC did and CI_lab did not. That is the
# one piece of new surface over its twin, and all of it is already gated.
TO_LAB_SHA="769607896c90d4c62d7c4987daa11cdd6e681e99"
mkdir -p "$V"
fetch() {
  name="$1"; url="$2"; sha="$3"
  if [ -d "$V/$name/.git" ]; then
    have="$(cd "$V/$name" && git rev-parse HEAD)"
    [ "$have" = "$sha" ] && { echo "$name: already at $sha"; return; }
    echo "$name: at $have, want $sha — fetching"
  else
    git clone -q "$url" "$V/$name"
  fi
  ( cd "$V/$name" && git fetch -q origin "$sha" 2>/dev/null || git fetch -q origin; git checkout -q "$sha" )
  echo "$name: $sha"
}
fetch cFE  https://github.com/nasa/cFE.git  "$CFE_SHA"
fetch osal https://github.com/nasa/osal.git "$OSAL_SHA"
fetch PSP  https://github.com/nasa/PSP.git  "$PSP_SHA"
fetch MD   https://github.com/nasa/MD.git   "$MD_SHA"
fetch MM   https://github.com/nasa/MM.git   "$MM_SHA"
fetch CS   https://github.com/nasa/CS.git   "$CS_SHA"
fetch LC   https://github.com/nasa/LC.git   "$LC_SHA"
fetch HK   https://github.com/nasa/HK.git   "$HK_SHA"
fetch HS   https://github.com/nasa/HS.git   "$HS_SHA"
fetch SC   https://github.com/nasa/SC.git   "$SC_SHA"
fetch DS   https://github.com/nasa/DS.git   "$DS_SHA"
fetch FM   https://github.com/nasa/FM.git   "$FM_SHA"
fetch CI_lab https://github.com/nasa/ci_lab.git "$CI_LAB_SHA"
fetch TO_lab https://github.com/nasa/to_lab.git "$TO_LAB_SHA"
echo "vendor/shim is committed in this repo: it stands in for the headers CMake would generate."
