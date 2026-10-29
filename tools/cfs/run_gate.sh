#!/bin/bash
# tools/cfs/run_gate.sh -- run ONE cFS gate with the smoke's own include path and source list.
#
#     tools/cfs/run_gate.sh check_defines.py [extra args...]
#
# WHY THIS EXISTS. Four of the gates REFUSE without arguments, by design:
#
#     $ python3 tools/cfs/check_defines.py
#     FAIL cfs-defines -- no gated sources were given, so the use-scoped check compared
#       nothing. Pass SRC_C the way the smoke does.
#
# That refusal is correct -- a gate that silently passes on an empty input set is worse than no
# gate, which is the whole argument of tools/cfs/check_coverage.py's own header. But it means
# measuring one gate meant either hand-assembling $INC and $SRC_C or running the 4-minute smoke,
# and three attempts at the former failed before this script existed. check_defines,
# check_coverage, check_signatures and check_constants all want them.
#
# The variables come from RUNNING the smoke's real prologue, sliced at the end of the INC
# assignment by the same `awk /^INC="/` form build_ref.sh uses -- NOT a hard-coded line count,
# which broke once before when the source list grew and sliced mid-string. The two lists are
# flattened with `tr` because their embedded newlines otherwise survive into the command string
# and every line after the first is run as a command.
#
# **THE ARGUMENT LIST IS READ OUT OF THE SMOKE, NOT GUESSED.** The gates take three different
# shapes -- `$INC $SRC_C` (check_defines), `$SRC_C` (check_coverage, check_signatures,
# check_formats) and nothing at all (the other seventeen, one of which takes `--cfe`) -- and a
# table here would be a fourth place that can drift from the real gate. So this finds the smoke's
# own invocation line for the named gate and reproduces its arguments. Passing $INC to a gate
# that does not want it is not harmless: check_coverage reads its arguments as FILENAMES and
# fails with `no such file: -I/...`.
#
# It proves nothing the smoke does not; it is the inner loop that makes a MEASUREMENT cheap, the
# way build_ref.sh and build_hc.sh are for the two transcript halves.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
GATE=${1:?usage: run_gate.sh <check_*.py> [args...]}
shift
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
cd "$ROOT"
END=$(awk '/^INC="/{f=1} f && /"[[:space:]]*$/{print NR; exit}' tests/scripts/run_cfs_xlat_smoke.sh)
head -"$END" tests/scripts/run_cfs_xlat_smoke.sh \
  | sed "s|^SCRIPT_DIR=.*|SCRIPT_DIR=\"$ROOT/tests/scripts\"|" > "$OUT/vars.sh"
{ echo "printf '%s' \"\$INC\"   > $OUT/inc"
  echo "printf '%s' \"\$SRC_C\" > $OUT/src"; } >> "$OUT/vars.sh"
bash "$OUT/vars.sh" >/dev/null
INC=$(tr '\n' ' ' < "$OUT/inc")
SRC_C=$(tr '\n' ' ' < "$OUT/src")
# REFUSE A GATE THE SMOKE DOES NOT CALL, rather than inventing an argument list for it. The first
# version of this test was `[ -n "$(grep -c ...)" ]`, which is vacuously TRUE: grep -c PRINTS the
# string "0". That is the shape this repository's own gates exist to refuse, so it is compared as
# a number.
HITS=$(grep -cF "tools/cfs/$GATE\"" tests/scripts/run_cfs_xlat_smoke.sh || true)
[ "${HITS:-0}" -gt 0 ] || {
  echo "run_gate: $GATE is not invoked by tests/scripts/run_cfs_xlat_smoke.sh, so there is no" >&2
  echo "  argument list to reproduce. Add it to the smoke first, or call it directly." >&2
  exit 2; }
# the smoke's own argument list for this gate, with the `; then` / `|| exit 1` tail removed
ARGS=$(grep -F "tools/cfs/$GATE\"" tests/scripts/run_cfs_xlat_smoke.sh | head -1 \
       | sed -e "s|.*tools/cfs/$GATE\"||" -e 's/; *then *$//' -e 's/|| *exit *1 *$//')
eval "python3 '$ROOT/tools/cfs/$GATE' $ARGS $*"
