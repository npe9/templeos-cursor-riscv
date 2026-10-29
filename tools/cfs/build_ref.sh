#!/bin/bash
# tools/cfs/build_ref.sh -- the FAST INNER LOOP for the cFS differential.
#
# Build and run ONLY the C half of the cFS differential, reusing the smoke's own variable block
# so the include path and the source list cannot drift from the real gate's.
# IT IS NOT A SUBSTITUTE FOR THE SMOKE: it proves the C compiles and runs, never that the two
# halves agree.
#
# The variables are extracted by RUNNING the smoke's real prologue (head -248, its SCRIPT_DIR
# forced) rather than by eval'ing a guessed slice. The old `INC_END` heuristic sliced lines
# 11..INC_END and broke once the source list grew: SRC_C's embedded newlines survived into a
# `bash -c` string, so every line after the first was run as a COMMAND ("sc_app.c: Permission
# denied"). Hence the `tr '\n' ' '` below -- the list must be flattened before it is interpolated.
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT=${1:-/tmp/refonly}
mkdir -p "$OUT"
cd "$ROOT"
# Find the END of the INC assignment rather than hard-coding a line number: the block grows
# every time an app is added, and a stale count slices mid-string and yields an unmatched quote.
END=$(awk '/^INC="/{f=1} f && /"[[:space:]]*$/{print NR; exit}' tests/scripts/run_cfs_xlat_smoke.sh)
head -"$END" tests/scripts/run_cfs_xlat_smoke.sh \
  | sed "s|^SCRIPT_DIR=.*|SCRIPT_DIR=\"$ROOT/tests/scripts\"|" > "$OUT/vars.sh"
{ echo "printf '%s' \"\$INC\"    > $OUT/inc"
  echo "printf '%s' \"\$SRC_C\"  > $OUT/src"
  echo "printf '%s' \"\$GENDIR\" > $OUT/gendir"; } >> "$OUT/vars.sh"
bash "$OUT/vars.sh" >/dev/null
export DEVELOPER_DIR=/Library/Developer/CommandLineTools
G=$(cat "$OUT/gendir"); INC=$(tr '\n' ' ' < "$OUT/inc"); SRC=$(tr '\n' ' ' < "$OUT/src")
ORACLE=${2:-$ROOT/tests/cfs/oracle_ccsdspri.c}
bash -c "cc -O0 -w $INC -I$ROOT/tests/cfs -o $OUT/ref $ORACLE $SRC \
   $G/cfe_configid_nametable.c $G/cfe_target_config.c $G/cfe_platformcfg_tables.c"
"$OUT/ref" > "$OUT/ref.txt"
echo "ref lines: $(wc -l < "$OUT/ref.txt")  (floor $(head -1 "$ROOT/tests/cfs/transcript_floor.txt"))"
