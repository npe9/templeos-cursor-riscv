#!/bin/bash
# Differential oracle for the NASA cFS -> HolyC translation.
#
# Compiles the UNMODIFIED vendor/cFE/modules/msg/fsw/src/cfe_msg_ccsdspri.c natively and runs it;
# compiles the 1:1 HolyC translation for RISC-V and runs it under QEMU; requires the two
# transcripts to be IDENTICAL. That is the only way to tell a translation bug from a compiler bug,
# because from the outside they look the same.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HARNESS="$ROOT/tests/exec/harness"
OUTDIR="$ROOT/build/exec"
COMPILER="$ROOT/holyc-riscv"
CFE="$ROOT/vendor/cFE"
OSAL="$ROOT/vendor/osal"
SHIM="$ROOT/vendor/shim"
PSP="$ROOT/vendor/PSP"
# The first cFS APP. An app is a repository of its own, laid out like a cFE module but one
# level up: fsw/src, fsw/inc and config.
MD="$ROOT/vendor/MD"
# The second. MM is the other memory app: MD only ever READS memory, MM pokes it, fills it,
# loads it from a file and dumps it to one -- so it needs the WRITE half of the simulated
# window MD established, plus a second simulated region for EEPROM.
MM="$ROOT/vendor/MM"
# The third. CS is the integrity app: it walks EEPROM, memory, the cFE core and the OS code
# segments, every registered table and every running app, CRCs each one and shouts when a
# checksum moves. It is the first app whose call graph is a CYCLE -- cs_utils calls into
# cs_compute and cs_table_processing and both call back -- so its sources gate in groups.
CS="$ROOT/vendor/CS"
# The fourth. LC is the first app whose INPUT is other apps' telemetry rather than memory, and the
# first that CAUSES something: it watches values pulled out of subscribed packets against limits,
# evaluates reverse-Polish expressions over the results, and sends Stored Command an RTS request
# when one fails. It is also the first to need something the LANGUAGE does not have -- 32-bit
# floats -- which no symbol scan could predict.
LC="$ROOT/vendor/LC"
HK="$ROOT/vendor/HK"
HS="$ROOT/vendor/HS"
# The SEVENTH cFS APP. SC (Stored Command) is the onboard sequencer -- it holds ATS and RTS
# sequences uploaded from the ground and releases their commands when their time arrives, which
# makes it the app that CLOSES THE LOOP on LC. Chosen because it needs no new simulated device at
# all; tools/cfs/fetch.sh records the measurement that picked it over DS, FM, CI_lab and TO_lab.
#
# **`-I$SC/fsw/inc` COMES BEFORE `-I$SC/config` ON PURPOSE.** SC ships a sc_perfids.h in BOTH, with
# SC_APPMAIN_PERF_ID = 38 in fsw/inc and 35 in config, behind the SAME include guard -- so one of
# the two is silently discarded and the include ORDER is what chooses. This port takes 38, the
# value SC's pinned commit deliberately wrote; docs/CFS_PLAN.md has the history and
# Kernel/Cfs/sc/sc_cfg.HC states that no gate pins it.
SC="$ROOT/vendor/SC"
# The EIGHTH cFS APP. DS (Data Storage) writes software-bus packets into files on board: a packet
# arrives, DS looks its MessageID up in a filter table, and appends it to whichever of sixteen
# destination files that filter names. It is the first app in this port that needs a FILESYSTEM --
# but only in ds_file.c. ds_table.c, gated first, has ZERO file-I/O calls, so the differential's
# file store does not have to grow until the second source. tools/cfs/fetch.sh records the
# measurement that picked DS, and the measurement of what the store has to become.
DS="$ROOT/vendor/DS"
# The NINTH cFS APP, and the first that reads a DIRECTORY. FM (File Manager) is the ground's
# filesystem: copy, move, rename, delete, concatenate, make and remove directories, list a
# directory to a packet or to a file, and poll volumes for free space. Everything it does is
# through OSAL, so it needed fifteen simulated calls the fixture did not have -- see fsd_block in
# both driver files. All seven sources are gated; tools/cfs/fetch.sh records the recon.
FM="$ROOT/vendor/FM"
# The TENTH cFS APP, and the first that needs a NETWORK SOCKET. CI_lab (Command Ingest, lab
# version) listens on a UDP port, takes whatever CCSDS message arrives, sanity-checks its length
# and puts it straight on the software bus -- it is how the ground gets a command into a cFS
# system. Six simulated OSAL calls were added for it (OS_SocketOpen/Bind/AddrInit/AddrSetPort/
# RecvFrom and OS_TaskInstallDeleteHandler); see ci_block in both driver files.
#
# It is a "lab" app, not flight software, and it is the cleanest app in the port: ZERO instances
# of every hazard shape the nine before it hit -- no pointer compound assignment, no `sizeof`
# through a pointer, no widening cast of a narrow lvalue, no function-like macro, no shift, no
# `fn(scalar)->member`, no by-value class parameter. tools/cfs/fetch.sh records that measurement.
CI_LAB="$ROOT/vendor/CI_lab"
# The ELEVENTH cFS APP, and the LAST one with a NASA repository to pin. TO_lab (Telemetry Output,
# lab version) is CI_lab's twin in the other direction: it subscribes to message ids the ground
# names, takes those packets off the software bus and writes them to a UDP socket. Only TWO new
# simulated OSAL calls were needed on top of CI_lab's six -- OS_SocketAddrFromString and
# OS_SocketSendTo -- which is the cheapest new surface since SC.
#
# What it has that CI_lab does not is a cFE TABLE: a 50-entry subscription table the ground loads.
# And its dominant hazard is new -- 25 error events begin "L%d" and pass `__LINE__`, which HolyC
# does not have, so each becomes NASA's own line number as a literal in text the differential
# compares. tools/cfs/fetch.sh records the recon and the four measured hazards.
TO_LAB="$ROOT/vendor/TO_lab"
# The config module's key set is generated by CMake in a real build. Do that job here, from
# NASA's own id lists and NASA's own templates, before the source list or the include path
# mention the results. The script also refreshes the HolyC half, so the two sides cannot drift
# apart about which ids exist -- a disagreement the transcript could not see, because a missing
# id simply prints nothing on both sides.
GENDIR="$ROOT/build/cfs"
# osconfig.h too. The OSAL gates also generate it, but they run AFTER this one: on a clean build/
# this gate fell back to vendor/shim's stand-in (no OS_MAX_RWLOCKS) and failed; on a used one it
# read whatever copy an earlier run had left.
python3 "$ROOT/tools/cfs/gen_osconfig.py" "$GENDIR" >/dev/null || {
  echo "FAIL cfs-xlat — could not generate osconfig.h" >&2; exit 1; }
python3 "$ROOT/tools/cfs/gen_configid_table.py" "$GENDIR" || {
  echo "FAIL cfs-xlat — could not generate the config id table" >&2; exit 1; }
# cFE's target configuration -- GLOBAL_CONFIGDATA and GLOBAL_CFE_CONFIGDATA -- is emitted per
# target by CMake in a real build and is not in the source tree at all. Do that job from one set
# of recorded port decisions, which produces BOTH the C the oracle links and the HolyC the
# translation uses, so the two cannot disagree about a mount point.
python3 "$ROOT/tools/cfs/gen_target_config.py" "$GENDIR" >/dev/null || {
  echo "FAIL cfs-xlat — could not generate the target config" >&2; exit 1; }
# CFE_Config_SetupPlatformConfigInfo is declared in cfe_config_external.h and DEFINED NOWHERE in
# the tree -- cFE's build emits it per target. cFE ships the generator for it, a native C tool
# under modules/config/tool, so this compiles and runs NASA's own tool rather than guessing at
# what it would have produced; the HolyC half carries the same values as resolved integers.
python3 "$ROOT/tools/cfs/gen_platform_config.py" "$GENDIR" >/dev/null || {
  echo "FAIL cfs-xlat — could not generate the platform config" >&2; exit 1; }
# Every cFE source under test. Growing this list and the transcript together is how a translation
# advances: one file, one set of transcript lines, one diff.
SRC_C="$CFE/modules/msg/fsw/src/cfe_msg_ccsdspri.c
       $CFE/modules/msg/fsw/src/cfe_msg_msgid_v1.c
       $CFE/modules/sb/fsw/src/cfe_sb_msg_id_util.c
       $CFE/modules/msg/fsw/src/cfe_msg_sechdr_fc.c
       $CFE/modules/msg/fsw/src/cfe_msg_sechdr_time.c
       $CFE/modules/msg/fsw/src/cfe_msg_sechdr_checksum.c
       $CFE/modules/msg/fsw/src/cfe_msg_msgid_shared.c
       $CFE/modules/msg/fsw/src/cfe_msg_initdefaulthdr_pri.c
       $CFE/modules/msg/fsw/src/cfe_msg_init.c
       $CFE/modules/msg/fsw/src/cfe_msg_integrity.c
       $CFE/modules/msg/fsw/src/cfe_msg_objtab.c
       $CFE/modules/resourceid/fsw/src/cfe_resourceid_api.c
       $CFE/modules/resourceid/fsw/src/cfe_resourceid_objtab.c
       $CFE/modules/sb/fsw/src/cfe_sb_util.c
       $CFE/modules/sbr/fsw/src/cfe_sbr_map_hash.c
       $CFE/modules/sbr/fsw/src/cfe_sbr_route_unsorted.c
       $CFE/modules/sbr/fsw/src/cfe_sbr_objtab.c
       $CFE/modules/config/fsw/src/cfe_config_lookup.c
       $CFE/modules/config/fsw/src/cfe_config_get.c
       $CFE/modules/config/fsw/src/cfe_config_set.c
       $CFE/modules/config/fsw/src/cfe_config_eds_disabled.c
       $CFE/modules/fs/fsw/src/cfe_fs_api.c
       $CFE/modules/fs/fsw/src/cfe_fs_priv.c
       $CFE/modules/fs/fsw/src/cfe_fs_objtab.c
       $CFE/modules/config/fsw/src/cfe_config_init.c
       $CFE/modules/config/fsw/src/cfe_config_objtab.c
       $CFE/modules/ta/fsw/src/cfe_ta_task.c
       $CFE/modules/ta/fsw/src/cfe_ta_dispatch.c
       $CFE/modules/ta/fsw/src/cfe_ta_objtab.c
       $CFE/modules/evs/fsw/src/cfe_evs_utils.c
       $CFE/modules/evs/fsw/src/cfe_evs_log.c
       $CFE/modules/evs/fsw/src/cfe_evs.c
       $CFE/modules/evs/fsw/src/cfe_evs_task.c
       $CFE/modules/evs/fsw/src/cfe_evs_dispatch.c
       $CFE/modules/evs/fsw/src/cfe_evs_objtab.c
       $CFE/modules/time/fsw/src/cfe_time_utils.c
       $CFE/modules/time/fsw/src/cfe_time_api.c
       $CFE/modules/time/fsw/src/cfe_time_tone.c
       $CFE/modules/time/fsw/src/cfe_time_task.c
       $CFE/modules/time/fsw/src/cfe_time_dispatch.c
       $CFE/modules/time/fsw/src/cfe_time_objtab.c
       $CFE/modules/sb/fsw/src/cfe_sb_buf.c
       $CFE/modules/sb/fsw/src/cfe_sb_init.c
       $CFE/modules/sb/fsw/src/cfe_sb_priv.c
       $CFE/modules/sb/fsw/src/cfe_sb_api.c
       $CFE/modules/sb/fsw/src/cfe_sb_task.c
       $CFE/modules/sb/fsw/src/cfe_sb_dispatch.c
       $CFE/modules/sb/fsw/src/cfe_sb_objtab.c
       $CFE/modules/es/fsw/src/cfe_es_crc.c
       $CFE/modules/es/fsw/src/cfe_es_generic_pool.c
       $CFE/modules/es/fsw/src/cfe_es_syslog.c
       $CFE/modules/es/fsw/src/cfe_es_mempool.c
       $CFE/modules/es/fsw/src/cfe_es_resource.c
       $CFE/modules/es/fsw/src/cfe_es_api.c
       $CFE/modules/es/fsw/src/cfe_es_task.c
       $CFE/modules/es/fsw/src/cfe_es_erlog.c
       $CFE/modules/es/fsw/src/cfe_es_backgroundtask.c
       $CFE/modules/es/fsw/src/cfe_es_objtab.c
       $CFE/modules/es/fsw/src/cfe_es_perf.c
       $CFE/modules/es/fsw/src/cfe_es_dispatch.c
       $CFE/modules/es/fsw/src/cfe_es_appctrl.c
       $CFE/modules/es/fsw/src/cfe_es_apps.c
       $CFE/modules/es/fsw/src/cfe_es_cds.c
       $CFE/modules/es/fsw/src/cfe_es_cds_mempool.c
       $CFE/modules/es/fsw/src/cfe_es_startupscript.c
       $CFE/modules/es/fsw/src/cfe_es_start.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_handlelink.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_dumpctl.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_objtab.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_accdesc.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_loadbuff.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_regrec.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_valresult.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_passthru_codec.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_transaction.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_internal.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_registry.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_task.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_dump.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_load.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_api.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_task_cmds.c
       $CFE/modules/tbl/fsw/src/cfe_tbl_dispatch.c
       $MD/fsw/src/md_utils.c
       $MD/fsw/src/md_dwell_pkt.c
       $MD/fsw/src/md_dwell_tbl.c
       $MD/fsw/src/md_cmds.c
       $MD/fsw/src/md_app.c
       $MD/fsw/src/md_dispatch.c
       $MM/fsw/src/mm_utils.c
       $MM/fsw/src/mm_mem8.c
       $MM/fsw/src/mm_mem16.c
       $MM/fsw/src/mm_mem32.c
       $MM/fsw/src/mm_dump.c
       $MM/fsw/src/mm_load.c
       $MM/fsw/src/mm_cmds.c
       $MM/fsw/src/mm_dispatch.c
       $MM/fsw/src/mm_app.c
       $CS/fsw/src/cs_utils.c
       $CS/fsw/src/cs_compute.c
       $CS/fsw/src/cs_table_processing.c
       $CS/fsw/src/cs_init.c
       $CS/fsw/src/cs_cmds.c
       $CS/fsw/src/cs_eeprom_cmds.c
       $CS/fsw/src/cs_memory_cmds.c
       $CS/fsw/src/cs_table_cmds.c
       $CS/fsw/src/cs_app_cmds.c
       $CS/fsw/src/cs_app.c
       $CS/fsw/src/cs_dispatch.c
       $LC/fsw/src/lc_custom.c
       $LC/fsw/src/lc_action.c
       $LC/fsw/src/lc_watch.c
       $LC/fsw/src/lc_utils.c
       $LC/fsw/src/lc_cmds.c
       $LC/fsw/src/lc_dispatch.c
       $LC/fsw/src/lc_app.c
       $HK/fsw/src/hk_utils.c
       $HK/fsw/src/hk_app.c
       $HK/fsw/src/hk_cmds.c
       $HK/fsw/src/hk_dispatch.c
       $HS/fsw/src/hs_utils.c
       $HS/fsw/src/hs_sysmon.c
       $HS/fsw/src/hs_monitors.c
       $HS/fsw/src/hs_cmds.c
       $HS/fsw/src/hs_dispatch.c
       $HS/fsw/src/hs_app.c
       $SC/fsw/src/sc_utils.c
       $SC/fsw/src/sc_rtsrq.c
       $SC/fsw/src/sc_atsrq.c
       $SC/fsw/src/sc_loads.c
       $SC/fsw/src/sc_state.c
       $SC/fsw/src/sc_cmds.c
       $SC/fsw/src/sc_dispatch.c
       $SC/fsw/src/sc_app.c
       $DS/fsw/src/ds_table.c
       $DS/fsw/src/ds_file.c
       $DS/fsw/src/ds_cmds.c
       $DS/fsw/src/ds_dispatch.c
       $DS/fsw/src/ds_app.c
       $FM/fsw/src/fm_compression_none.c
       $FM/fsw/src/fm_table_utils.c
       $FM/fsw/src/fm_cmd_utils.c
       $FM/fsw/src/fm_cmds.c
       $FM/fsw/src/fm_child.c
       $FM/fsw/src/fm_dispatch.c
       $FM/fsw/src/fm_app.c
       $CI_LAB/fsw/src/ci_lab_passthru_decode.c
       $CI_LAB/fsw/src/ci_lab_app.c
       $CI_LAB/fsw/src/ci_lab_cmds.c
       $CI_LAB/fsw/src/ci_lab_dispatch.c
       $TO_LAB/fsw/src/to_lab_passthru_encode.c
       $TO_LAB/fsw/src/to_lab_app.c
       $TO_LAB/fsw/src/to_lab_cmds.c
       $TO_LAB/fsw/src/to_lab_dispatch.c"
SRC_HC="$ROOT/tests/exec/cases/cfs_xlat_ccsdspri.hc"

GCC="${RISCV_GCC:-riscv64-unknown-elf-gcc}"
OBJCOPY="${RISCV_OBJCOPY:-riscv64-unknown-elf-objcopy}"
LD="${RISCV_LD:-riscv64-unknown-elf-ld}"
QEMU="${QEMU_SYSTEM:-qemu-system-riscv64}"
HOSTCC="${HOSTCC:-cc}"
TIMEOUT="timeout"; command -v gtimeout >/dev/null 2>&1 && TIMEOUT="gtimeout"

for t in "$GCC" "$OBJCOPY" "$LD" "$QEMU" "$HOSTCC"; do
  command -v "$t" >/dev/null 2>&1 || { echo "FAIL cfs-xlat — missing $t" >&2; exit 1; }
done
# FAIL, not SKIP: a translation gate that quietly passes when the thing it compares against is
# absent is worse than no gate.
for f in $SRC_C; do
  [ -f "$f" ] || { echo "FAIL cfs-xlat — NASA sources absent ($f). Run tools/cfs/fetch.sh" >&2; exit 1; }
done

# The include set it takes to compile ONE cFE file. This list IS a finding: cFE's headers are
# largely generated by CMake, so a port has to stand them up before a line of code is translated.
INC="-I$CFE/modules/core_api/fsw/inc -I$CFE/modules/core_api/config
     -I$CFE/modules/msg/fsw/inc -I$CFE/modules/msg/fsw/src -I$CFE/modules/msg/option_inc
     -I$CFE/modules/es/config -I$CFE/modules/es/fsw/inc -I$CFE/modules/es/fsw/src
     -I$CFE/modules/sb/config -I$CFE/modules/sb/fsw/inc -I$CFE/modules/sb/fsw/src
     -I$CFE/modules/evs/config -I$CFE/modules/evs/fsw/inc -I$CFE/modules/evs/fsw/src
     -I$CFE/modules/tbl/config -I$CFE/modules/tbl/fsw/inc -I$CFE/modules/tbl/fsw/src
     -I$CFE/modules/time/config -I$CFE/modules/time/fsw/inc
     -I$CFE/modules/fs/config -I$CFE/modules/fs/fsw/inc -I$CFE/modules/fs/fsw/src
     -I$CFE/modules/ta/config -I$CFE/modules/ta/fsw/inc -I$CFE/modules/ta/fsw/src
     -I$CFE/modules/resourceid/fsw/inc -I$CFE/modules/resourceid/config
     -I$CFE/modules/resourceid/option_inc
     -I$CFE/modules/config/fsw/inc
     -I$CFE/modules/core_private/fsw/inc -I$CFE/modules/core_private/config
     -I$CFE/modules/sbr/fsw/src -I$CFE/modules/sbr/private_inc
     -I$CFE/modules/config/fsw/src -I$GENDIR
     -I$CFE/modules/time/fsw/src -I$CFE/modules/time/fsw/inc -I$CFE/modules/time/config
     -I$MD/fsw/src -I$MD/fsw/inc -I$MD/config
     -I$MM/fsw/src -I$MM/fsw/inc -I$MM/config
     -I$CS/fsw/src -I$CS/fsw/inc -I$CS/config
     -I$OSAL/src/os/inc -I$PSP/fsw/inc -I$CFE/cmake/sample_defs -I$CFE/cmake/target/inc -I$SHIM -I$LC/fsw/src -I$LC/fsw/inc -I$LC/config
     -I$HK/fsw/src -I$HK/fsw/inc -I$HK/config
     -I$HS/fsw/src -I$HS/fsw/inc -I$HS/config
     -I$SC/fsw/src -I$SC/fsw/inc -I$SC/config
     -I$DS/fsw/src -I$DS/fsw/inc -I$DS/config
     -I$FM/fsw/src -I$FM/fsw/inc -I$FM/config
     -I$CI_LAB/fsw/src -I$CI_LAB/fsw/inc -I$CI_LAB/config
     -I$TO_LAB/fsw/src -I$TO_LAB/fsw/inc -I$TO_LAB/config
     -I$PSP/fsw/modules/iodriver/inc"

T="${CFS_XLAT_KEEP_DIR:-$(mktemp -d)}"
mkdir -p "$T"
[ -n "${CFS_XLAT_KEEP_DIR:-}" ] || trap 'rm -rf "$T"' EXIT

# --- the shared comment stripper's own control ------------------------------------------------
# Four gates used to carry their own strip_comments and three of them removed BLOCK comments
# first, which makes a `/*` inside a `//` comment a real opener. This driver has had
# `// Kernel/Cfs/**.HC` at line 562 for months; it was harmless only because no `*/` followed it,
# and the first exercise to add one blanked six thousand lines. check_variadic then compared 36
# declarations instead of 177 AND PASSED, because a declaration it cannot see cannot disagree.
# The only symptom was a count going down. This runs the three properties of the one surviving
# implementation.
python3 "$ROOT/tools/cfs/cfs_text.py" || exit 1

# --- and the ONE C integer-expression evaluator ----------------------------------------------
# Two gates ended in Python's `int(eval(...))`, where `/` is TRUE division -- so NASA's round-up
# idiom `((N + 15) / 16) * 4` evaluated to 47 where C gives 44, and LC's bit-packed housekeeping
# packet was reported as a 162-byte layout mismatch while being exactly right. Nine array bounds
# in the tree already divide and every one was correct BY LUCK: for a bare `X / N` with
# non-negative operands, int(x/n) and C agree. The self-test below drives the divide-then-multiply
# shape and five refusals.
python3 "$ROOT/tools/cfs/cfs_expr.py" || exit 1

# --- completeness: every NASA function must EXIST in the translation -----------------------
# The transcript below compares behaviour, so it only sees functions the driver calls. A
# function nobody calls is invisible to it -- the C side links it from NASA's source, the HolyC
# side simply lacks it, and the diff stays empty. CFE_MSG_GetNextSequenceCount was missing that
# way for four commits while two commit messages called the module complete.
# shellcheck disable=SC2086
if ! python3 "$ROOT/tools/cfs/check_coverage.py" $SRC_C; then
  exit 1
fi

# --- signatures --------------------------------------------------------------------------------
# Coverage proves a NAME is present; it says nothing about arity or pointer-ness. Two generated
# OSAL semaphore signatures were wrong while passing coverage (OS_MutSemCreate lost `options`;
# OS_CondVarTimedWait took a relative delay where NASA takes an absolute wake time), and
# OS_StatusToString translated an int32 as I64. This makes that diff a command.
# shellcheck disable=SC2086
python3 "$ROOT/tools/cfs/check_signatures.py" $SRC_C || exit 1

# --- the backend seam ---------------------------------------------------------------------------
# The OS_*_Impl declarations are what the hand-written TempleOS backend will be built to, and
# neither check above can see a mistake in them: coverage looks at definitions in a .c, and
# check_signatures skips _Impl names and never compares return types at all. osapi_task.HC
# declared OS_TaskDetach_Impl returning U0 where NASA's header says int32.
python3 "$ROOT/tools/cfs/check_seam.py" || exit 1

# --- struct fields -----------------------------------------------------------------------------
# A translated class must have NASA's fields, in NASA's order. Nothing else here looks inside a
# struct: coverage compares names, check_signatures compares parameters, check_seam compares the
# seam, and the transcript sees a field only if something reads it. OS_SharedGlobalVars was
# missing CoresConfigured, and the mutex and rwlock records were missing last_owner and
# last_writer -- and with them the whole of the ownership tracking in Give/Take.
python3 "$ROOT/tools/cfs/check_structs.py" || exit 1

# --- struct LAYOUT -----------------------------------------------------------------------------
# check_structs above compares field names and order; this compares BYTES. HolyC classes are
# fully packed -- no inter-member padding, no alignment, no tail padding -- so wherever the C
# compiler aligns a member, the translation has to write the gap by hand. Nothing else could see
# it: both sides read the field they wrote, so the transcript agrees while the two structs
# describe different objects. Its first run found 17 of 53 classes wrong, including four at the
# wrong WIDTH -- OS_lock_mode_t is a C enum (4 bytes) that had been translated as I64, which made
# every token 24 bytes against NASA's 20.
python3 "$ROOT/tools/cfs/check_padding.py" || exit 1

# --- function-pointer MEMBERS -------------------------------------------------------------------
# The two checks above are both blind here by construction: check_structs compares field names and
# order, check_padding compares offsets and sizes, and a function pointer is eight bytes whatever
# it points at. check_signatures compares function PARAMETERS, not the types of class members. So
# CFE_TIME_SynchCallbackRegEntry_t.Ptr was `U0 (*Ptr)()` for three commits where NASA's typedef is
# `int32 (*)(void)`, with every gate green; the host C compiler refused it on the ORACLE's side the
# first time a driver assigned a real callback. This compares the RETURN KIND and the PARAMETER
# COUNT, and treats a member it cannot pair with NASA's as a FAILURE -- not finding the upstream
# declaration is the outcome that looks like success.
python3 "$ROOT/tools/cfs/check_fnptr_members.py" || exit 1

# --- the header inlines -------------------------------------------------------------------------
# check_coverage above compares NASA's .c files, and says so in its own comment: "`static inline`
# in a header is not our business". cFS puts real logic in header inlines -- cfe_tbl_regrec.h has
# twenty, cfe_es_resource.h twenty-four, 163 across the headers this port reads -- and until this
# gate existed every one of them was outside every gate. 92 were translated anyway, by whoever
# went and found them; the question a gate has to answer is what happens to the rest. What is
# REQUIRED is computed (the transitive closure of "a gated source calls it"), so gating a new .c
# makes its inlines required the same moment, with no list to remember to update.
python3 "$ROOT/tools/cfs/check_header_inlines.py" || exit 1

# --- the constants ------------------------------------------------------------------------------
# HolyC has no enum and no CMake, so the translation re-states hundreds of numbers by hand:
# event ids, message ids, bit masks, array bounds, error codes. Nothing above checks one. A
# wrong array BOUND shows up in check_padding because it sizes a struct; a wrong MESSAGE ID that
# nothing routes, or an event id no branch reaches, is invisible to every gate including the
# transcript. Its first run found five of ninety wrong in the EVS declarations -- three message
# ids, a buffer length, and CFE_MISSION_ES_MAX_APPLICATIONS confused with the PLATFORM one.
python3 "$ROOT/tools/cfs/check_constants.py" || exit 1

# EVERY #define NASA'S HEADER HAS, THE TRANSLATION HAS TOO. check_constants above compares the
# VALUE of every constant that IS translated; this one asks whether any are MISSING -- a question
# no other gate asked, and a #define that was never translated is simply not there to compare.
#
# Written after a case-sensitive grep silently dropped EIGHT of HS's 77 event ids (the four table
# validators' pairs, each with a lowercase "Val") and the file shipped with a comment asserting
# they were gaps where features had been removed. check_constants reported everything matching and
# was right about the ones that were there.
# **$INC AND $SRC_C, WHICH IT DID NOT USED TO TAKE.** check_defines pairs a translated file with
# the NASA header of the same BASENAME, and the translation consolidates -- sc_cfg.HC alone
# carries five headers -- so 137 app headers paired with nothing and their #defines were demanded
# of nobody. The second pass asks the question that matters instead: every NASA #define that
# appears on a LIVE line of a gated source must exist in the translation, whatever header it came
# from. That is 1,486 constants against the 875 the pairing reaches, and it needs no per-header
# bookkeeping to keep current.
#
# The include flags are the compiler's own. Rebuilding them inside the gate made the preprocessor
# refuse 133 of 134 sources, because the real path has 65 entries including the generated config
# directories; passing $INC means the two cannot drift. Liveness is why $INC is needed at all --
# a raw scan read CFE_TIME_OUT_OF_RANGE as used, and its three uses are all inside
# `#if CFE_PLATFORM_TIME_CFG_SRC_*` arms this configuration excludes.
python3 "$ROOT/tools/cfs/check_defines.py" $INC $SRC_C || exit 1

# --- `<<` IS THE TIGHTEST BINARY OPERATOR IN HolyC AND NEARLY THE LOOSEST IN C ------------------
# host/parser.c:2729 states it in ParseExp's own comment, after TempleOS's Compiler/CInit.HC. So
# one line of text means two different things:
#
#     1 << i % 32        C: 1 << (i % 32)        HolyC: (1 << i) % 32
#     a + b << c         C: (a + b) << c         HolyC: a + (b << c)
#
# NASA's HS_AppMonStatusRefresh writes `(1 << (i % 32))`, where the inner parentheses are
# redundant IN C. I removed them as noise, in two files. For i = 0 both readings give 1 -- which
# is the index any exercise drives first -- and for i = 31 the C reading is 0x80000000 and the
# HolyC reading is 0x80000000 %% 32 = 0, so an application monitor was silently never enabled.
# It surfaced only because HS's exercise drives monitor 31 deliberately, as a ONE-LINE transcript
# divergence that could as easily have been read as a shift-codegen bug.
#
# It covers the TRANSLATION (Kernel/Cfs) and not the two HolyC driver files, which is stated in
# the gate rather than implied here.
#
# No other gate can see an operator precedence: check_strings and check_members compare the two
# sides' TEXT, and the compiler is entitled to its own table.
python3 "$ROOT/tools/cfs/check_shift_parens.py" || exit 1

# --- two more places the compiler does not do what the C says -----------------------------------
#
# Both were found by RUNNING SC, after five of its sources had been gated with every static check
# green, and both are shapes where the translation's text is faithful to NASA's:
#
#   1. A WIDENING CAST OF A NARROW LVALUE WIDENS THE LOAD. HolyC's cast is a postfix relabel, so
#      `(rec->Offset)(U32)` on a `U16` reads FOUR bytes -- the record and its neighbour. NASA's
#      `#define SC_IDX_AS_UINT(arg) ((unsigned int)(arg))` translated to `((arg)(U32))` is exactly
#      this, 83 uses between it and its sibling, invisible whenever the adjacent halfword is zero.
#      The fix is `& 0xFFFF`, which forces a load of the declared width.
#
#   2. `ptrarray[i][j]` SCALED THE INNER SUBSCRIPT BY THE OUTER ELEMENT'S SIZE -- eight bytes for
#      an array of pointers, whatever the pointee is. Three sc_global.HC accessors had it, and
#      SC_LoadAts walked the ATS at twice the stride and reported 2 commands where C reported 4.
#      **That one is FIXED in host/parser.c**, so the gate counts the sites and refuses nothing;
#      NASA's one-expression accessors are restored and
#      tests/exec/cases/e_ptrarray_chained_subscript.hc pins ten forms against a C twin.
#
# Only the first is still a prohibition. Neither was visible to any other gate: the types match,
# the layouts match, the strings match, and the functions have addresses. The first is pinned by
# tests/exec/cases/e_widening_cast_lvalue.hc, whose expected values are the DEFECT's and will have
# to be rewritten the day it is fixed too -- which is the cost of pinning a compiler's mistake and
# the reason the second one is now pinned the other way round.
python3 "$ROOT/tools/cfs/check_narrow_cast.py" || exit 1

# --- is it even compiled? -----------------------------------------------------------------------
# Every gate above this line is driven from SRC_C, so each one measures the translation only
# where the C half names a counterpart. A .HC file that is complete, parses, and is included by
# NOBODY is invisible to all of them -- it cannot fail a gate, so the tree stays green while the
# thing it claims to translate is never run. cfe_sb_api.HC landed in exactly that state. This
# names the condition: reachable from a driver, or listed with a reason. Its own first run found
# two files I did not know were unwired, because the roots were hardcoded and there are three
# drivers, not two -- so it reads the roots out of the scripts now.
python3 "$ROOT/tools/cfs/check_wired.py" || exit 1
# --- the oracle must not define a global a GATED NASA source also defines ---------------
# A tentative definition in two translation units MERGES silently in C, so the link succeeds
# and nothing says which object the exercise is reading. Five of cFE's module state globals
# were in exactly that state -- CFE_ES_Global, CFE_SB_Global, CFE_EVS_Global, CFE_TBL_Global
# and CFE_TIME_Global, each with a comment promising it would go away when its source was
# gated. Every one of those sources is gated. A comment is not a gate; this is.
python3 "$ROOT/tools/cfs/check_oracle_globals.py" || exit 1

# --- the manifest ------------------------------------------------------------------------------
# What NASA's build contains per cFE module, and how much of it is gated -- parsed from each
# module's CMakeLists by if()-DEPTH, so a source inside a branch is reported with its guard
# rather than counted as if it were always built. The denominator here has been wrong before.
python3 "$ROOT/tools/cfs/check_manifest.py" --cfe || exit 1

# --- the variadic seam -------------------------------------------------------------------------
# A HolyC variadic function receives an implicit (argc, argv) pair and THE CALL SITE builds it,
# so a call compiled before the compiler has seen a `...` declaration packs nothing and the
# callee reads whatever the ABI left behind -- with no diagnostic at either end. Its first run
# found both shapes live at once: EVS_SendEvent called from four places above its own definition
# (which reached StrPrintNV as nargs=1, args=NULL and faulted on a load from address 0), and
# CFE_EVS_SendEvent declared NON-VARIADIC in cfe_ta_task.HC while cfe_evs.HC defines the variadic
# one. The second is invisible to check_signatures, which compares DEFINITIONS, and both
# definitions were right.
python3 "$ROOT/tools/cfs/check_variadic.py" || exit 1

# --- the printf conversions the formatter implements -------------------------------------------
# Kernel/Cfs/CfsStr.HC's StrPrintNV handles a fixed set of conversions and emits anything else
# LITERALLY -- deliberately, so an unhandled case shows up in a transcript. But that only holds
# for a format string some exercise reaches. MM arrived with "%p" in six of mm_utils.c's events,
# no earlier gated source used it, and an unhandled conversion DOES NOT CONSUME ITS ARGUMENT --
# so every argument after it shifts by one, the same way cfe_sb_api.c's "%zu" once did. This is
# the static half of the formatter's contract; the transcript below is the dynamic half, and
# neither sees what the other sees.
# shellcheck disable=SC2086
python3 "$ROOT/tools/cfs/check_formats.py" $SRC_C || exit 1
# cfs-linelits: TO_lab is the first app whose error events print __LINE__, and HolyC has none --
# so each is a literal, and the number is the line the TOKEN sits on rather than the line the call
# starts on (four to six lines apart at every TO_lab site). check_strings compares the format
# string and not the arguments, and check_lock_sites only covers shared-data lock calls, so
# nothing else looks at these numbers.
python3 "$ROOT/tools/cfs/check_line_literals.py" $SRC_C || exit 1
# cfs-limitrefs: the translation cites docs/HOLYC_STRUCT_LIMITS.md by number 121 times, and a
# wrong number that RESOLVES is worse than one that dangles -- the doc says so itself. When this
# gate was written the tree had TWENTY-ONE such citations, all pointing at live sections about
# something else. Takes no arguments: it reads the doc and the tree.
python3 "$ROOT/tools/cfs/check_limit_refs.py" || exit 1

# cfs-doccounts: docs/BENCHTOP_SAT_BOM.md is a PROCUREMENT document -- somebody spends money
# against it -- and it quotes six numbers about this tree. All six were stale at once on
# 2026-10-30: ten apps when eleven were done, "TO_lab is the one app still untranslated" after
# it landed, 41/75 simulated PSP/OSAL calls against a measured 42/80, and 7,160 lines across 21
# gates against 7,358 and 24. Every one had been true when written, and a stale count reads
# exactly like a fresh one. Derived from the tree, never from a second copy of the number; a
# claim the gate cannot FIND fails, because a reworded sentence is how this would go quiet.
# Takes no arguments.
python3 "$ROOT/tools/cfs/check_doc_counts.py" || exit 1

# --- the MEMBERS each function touches -----------------------------------------------------------
# Members are the one part of this translation that is never renamed, which makes a per-FUNCTION
# comparison against NASA's own body possible -- and it is the gate that was missing when a
# one-line defect got through every other one. cs_app_cmds.HC was generated from its twin
# cs_table_cmds.HC by a name map, the map did not know the word RecomputeTablesEntryPtr, and CS's
# app recompute command stored its child task's pointer in the WRONG member of CS_AppData. The
# HolyC compiler accepted it because a cast there relabels rather than converts; the C compiler
# never saw it, because the oracle compiles NASA's C and not the translation. Only the transcript
# caught it, and only because that line happened to print the pointer as a comparison.
# AND THE REVERSE DIRECTION TOO, as of the same day: a member NASA's LIVE body touches and the
# translation's does not is a DROPPED assignment, and nothing else here looks for one. "Live" means
# the lines this configuration compiles, decided by preprocessing a copy of NASA's source in which
# every non-directive line is a marker -- so `#if` evaluates for real while nothing can
# macro-expand. Two earlier designs read `cc -E`'s output directly and were wrong for the same
# reason in two different ways; the gate's docstring records both, because the second was a set
# intersection pairing two unrelated occurrences of one member name.
python3 "$ROOT/tools/cfs/check_members.py" || exit 1

# --- the TEXT around those conversions -------------------------------------------------------
# check_formats above reads the CONVERSIONS out of a format string. It says nothing about the
# rest of the string, which is most of it and is the part a ground display greps. A retyped event
# text passes every gate above AND the transcript below, because the oracle and the translation
# are compared to EACH OTHER and both print the translation's wording -- so NASA's own text is
# never consulted. This gate consults it: every literal must appear verbatim in the NASA source
# it was translated from. Its first full run found mm_mem32.HC printing "Reducing from %u to %u"
# where NASA prints "%d to %d", because the twin mm_mem16.c uses %u and I had quietly made two
# inconsistent NASA siblings consistent.
python3 "$ROOT/tools/cfs/check_strings.py" || exit 1

# --- the shared-data lock sites ----------------------------------------------------------------
# NASA writes CFE_ES_LockSharedData(__func__, __LINE__) and BOTH arguments reach the transcript
# when the mutex take fails. HolyC has neither, so the translation writes them out as literals
# -- which makes them constants, and a constant nobody compares drifts. With every ES line
# number written as 0, the FS mutex-failure probe printed Line=748 on NASA's side and Line=0 on
# the translation's; no other gate could see it, because a literal at a call site is neither a
# type nor a #define.
python3 "$ROOT/tools/cfs/check_lock_sites.py" || exit 1

# --- is the code actually THERE? --------------------------------------------------------------
# Every gate above this line reads SOURCE TEXT. A translated file can be included, parse
# cleanly, pass all of them, and contribute NOTHING to the binary -- which is
# docs/HOLYC_STRUCT_LIMITS.md #13, and it has now happened twice: cfe_time_api.HC lost all
# forty-six of its functions and cfe_es_task.HC lost all twenty-eight. Both times what noticed
# was luck. This opens the binary and asks for an address.
python3 "$ROOT/tools/cfs/check_in_blob.py" || exit 1

# --- a struct copy that loses twelve bytes of a twelve-byte struct ----------------------------
# docs/HOLYC_STRUCT_LIMITS.md #21: `arr[i] = s` and `*p = s` copy only the first EIGHT BYTES of
# a class, silently, where `var = s` and `ptr->member = s` are whole. cfe_es_perf.c's capture
# path lost the hardware timestamp from every performance log entry that way, and only the
# transcript saw it -- the layout, the signatures and the blob were all correct.
python3 "$ROOT/tools/cfs/check_struct_copy.py" || exit 1

# --- reference: NASA's C, unmodified -------------------------------------------------------
# shellcheck disable=SC2086
if ! "$HOSTCC" -O0 -w $INC -I"$ROOT/tests/cfs" -o "$T/ref" "$ROOT/tests/cfs/oracle_ccsdspri.c" $SRC_C "$GENDIR/cfe_configid_nametable.c" "$GENDIR/cfe_target_config.c" \
     "$GENDIR/cfe_platformcfg_tables.c" 2>"$T/cc.log"; then
  echo "FAIL cfs-xlat — the C reference did not build" >&2
  tail -40 "$T/cc.log" | sed 's/^/  /' >&2
  exit 1
fi
"$T/ref" > "$T/ref.txt" || { echo "FAIL cfs-xlat — the C reference did not run" >&2; exit 1; }

# --- translation: HolyC for RISC-V ----------------------------------------------------------
mkdir -p "$OUTDIR"
if [ ! -f "$OUTDIR/crt0.o" ] || [ ! -f "$OUTDIR/oracle_out.o" ]; then
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/oracle_out.c" -o "$OUTDIR/oracle_out.o" || { echo "FAIL cfs-xlat — harness" >&2; exit 1; }
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/crt0.S" -o "$OUTDIR/crt0.o" || { echo "FAIL cfs-xlat — crt0" >&2; exit 1; }
fi
if ! HOLYC_INCLUDE_ROOT="$ROOT" "$COMPILER" "$SRC_HC" -o "$T/blob.bin" >/dev/null 2>&1; then
  echo "FAIL cfs-xlat — HolyC compile error" >&2
  HOLYC_INCLUDE_ROOT="$ROOT" "$COMPILER" "$SRC_HC" -o "$T/blob.bin" 2>&1 | tail -20 >&2
  exit 1
fi
# NO UNRESOLVED IMPORTS. A HolyC prototype with no definition compiles clean and becomes an
# import for whoever links the blob to fill. Two outcomes, and only one of them is visible:
#   - a name the C runtime knows (bootstrap/holy_rt_names.h, 86 of them: Print, Abs, Free, Puts,
#     Exec...) BINDS SILENTLY to the runtime's version. Measured: declaring `I64 Abs(I64 x);`
#     without defining it and calling it leaves this gate reporting 88 identical lines and OK,
#     while the call runs C code instead of the port's.
#   - any other name prints "[unresolved import]" at runtime, which does reach the transcript.
# So the transcript covers the second case by accident and cannot see the first at all. The
# HOFYIMP1 trailer sees both (tools/blob_imports.py).
#
# This matters more the moment the translated units are included from the kernel rather than
# from this driver: cfe_msg_integrity.HC DECLARES CFE_TIME_GetTime and the body lives in the
# driver beside it, so the first kernel include without a definition is exactly this hazard.
if [ -f "$ROOT/tools/blob_imports.py" ]; then
  unres=$(python3 "$ROOT/tools/blob_imports.py" "$T/blob.bin" 2>/dev/null)
  if [ -n "$unres" ]; then
    echo "FAIL cfs-xlat — the blob has unresolved imports. Whoever links it fills these, and a" >&2
    echo "                name the C runtime knows binds silently with the transcript still" >&2
    echo "                passing. Define them or link them:" >&2
    echo "$unres" | sed 's/^/  /' >&2
    exit 1
  fi
fi
( cd "$T" && "$OBJCOPY" -I binary -O elf64-littleriscv blob.bin blob_in.o && \
  "$LD" -T "$HARNESS/link_exec.ld" -nostdlib --no-warn-mismatch -o k.elf \
    "$OUTDIR/crt0.o" "$OUTDIR/oracle_out.o" blob_in.o ) >/dev/null 2>&1 \
  || { echo "FAIL cfs-xlat — link error" >&2; exit 1; }
$TIMEOUT 60 "$QEMU" -M virt -m 256M -bios none -kernel "$T/k.elf" -nographic </dev/null 2>&1 \
  | LC_ALL=C tr -d '\r' | grep -vE '^ORACLE|terminating on signal' > "$T/hc.txt"

# --- the property -----------------------------------------------------------------------
if ! diff -u "$T/ref.txt" "$T/hc.txt" > "$T/diff.txt"; then
  echo "FAIL cfs-xlat — transcripts differ (- = NASA's C, + = HolyC translation)" >&2
  head -30 "$T/diff.txt" | sed 's/^/  /' >&2
  exit 1
fi
n=$(grep -c '' "$T/ref.txt")
echo "cfs-xlat: $n transcript lines identical between NASA's C and the HolyC translation"

# --- and it must not be SMALLER than it was -----------------------------------------------
# The diff above asserts that the two halves agree. It cannot notice that they agree about
# LESS than they used to: both sides change together, the diff stays empty, and the only
# evidence is this count. Removing a stub took it from 1,226 to 1,224 and left three committed
# probes asserting a zero against a zero -- see tests/cfs/transcript_floor.txt.
FLOOR_FILE="$ROOT/tests/cfs/transcript_floor.txt"
floor=$(head -1 "$FLOOR_FILE" 2>/dev/null)
case "$floor" in
  ''|*[!0-9]*)
    echo "FAIL cfs-xlat — $FLOOR_FILE does not start with a number, so the floor is not being" >&2
    echo "  applied at all, which is the shape it exists to refuse." >&2
    exit 1 ;;
esac
if [ "$n" -lt "$floor" ]; then
  echo "FAIL cfs-xlat — the transcript SHRANK: $n lines against a floor of $floor." >&2
  echo "  The two halves still agree, so the diff is empty; they agree about less. Something" >&2
  echo "  stopped printing. Find out what, and if it was deliberate -- a stub whose source is" >&2
  echo "  now gated usually is -- check what was WITNESSING it and move the witness before" >&2
  echo "  lowering the number. Three probes went dead that way once already." >&2
  exit 1
fi
if [ "$n" -gt "$floor" ]; then
  echo "cfs-xlat: the floor is $floor and can be raised to $n in the commit that earned it"
fi
echo "cfs-xlat smoke: OK"
