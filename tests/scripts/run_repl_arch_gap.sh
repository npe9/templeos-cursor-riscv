#!/bin/bash
# WHAT STANDS BETWEEN EACH ARM AND A SELF-HOSTED REPL IMAGE, counted rather than guessed.
#
# The cross-ISA exec oracle answers "does this arm agree with rv64 on the test corpus". That is
# a 23-case corpus. The REPL image is the product: `tests/exec/cases/kernel_repl_exepubs_demo.hc`
# pulls in the kernel and the guest compiler and demands 104 distinct ICs over half a million
# occurrences. An arm can be 23/23 on the corpus and still be nowhere near compiling that.
#
# So this asks the image what it DEMANDS (`HOLYC_IC_SURVEY=1`, which walks the IC stream and
# emits nothing) and asks each backend what it HANDLES, and prints the difference per arm,
# grouped, with occurrence counts so the groups can be ordered by weight.
#
# WHY NOT JUST COMPILE IT FOR EACH TARGET. Because a refusal aborts the unit, so compiling
# answers "what is the FIRST IC this arm cannot lower" -- you implement it and learn the next
# one. The same argument host/compiler.c makes for the survey existing at all.
#
# THREE THINGS IT CANNOT SEE, so that a zero here is not mistaken for a finished arm:
#
#   1. A REFUSAL INSIDE A HANDLED IC. A `case IC_X:` that calls Refuse() for some shapes still
#      counts as handled here, exactly as an IC survey cannot see a refusal inside a handled IC
#      (docs/MULTIARCH.md 3u). So every number below is a LOWER BOUND on the gap.
#   2. ANYTHING THIS UNIT DOES NOT EXERCISE. The demand side is one image's IC stream.
#   3. EVERYTHING THAT IS NOT CODEGEN: boot entry, linker script, UART and timer drivers, the
#      trap frame, and -- for SELF-hosting rather than cross-compiling -- the guest compiler,
#      whose assembler is RISC-V only. A zero in this table is P1 complete, not a REPL.
#
# It is a RATCHET, like tests/exec_oracle_floor.tsv: the per-arm missing count may fall and
# must not rise. The baseline is tests/repl_arch_gap_baseline.tsv.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$ROOT" || exit 1
UNIT="${1:-tests/exec/cases/kernel_repl_exepubs_demo.hc}"
BASE="tests/repl_arch_gap_baseline.tsv"
COMPILER="$ROOT/holyc-riscv"

make -s holyc-riscv >/dev/null 2>&1 || { echo "repl-arch-gap: host compiler did not build" >&2; exit 1; }
[ -f "$UNIT" ] || { echo "repl-arch-gap: no such unit: $UNIT" >&2; exit 1; }

SURVEY="$(mktemp "${TMPDIR:-/tmp}/replgap.XXXXXX")" || exit 1
trap 'rm -f "$SURVEY"' EXIT INT TERM
HOLYC_IC_SURVEY=1 HOLYC_RAW_ATTRIB=1 HOLYC_INCLUDE_ROOT="$ROOT" "$COMPILER" "$UNIT" --target rv64 \
  -o /dev/null >/dev/null 2>"$SURVEY"
# The survey ABORTS the compile by design, so a nonzero exit is expected; an empty report is not.
grep -q 'IC survey:' "$SURVEY" || {
  echo "repl-arch-gap: the IC survey printed nothing -- the unit did not parse" >&2
  tail -5 "$SURVEY" >&2; exit 1; }

# THE DETECTOR CHECKS ITSELF FIRST, against evidence it does not share with the gap above.
# "Missing" here means "no `case IC_X:` in that backend's source", which is a regex over C and
# could under-report -- and an under-reporting regex inflates every number in the table while
# looking exactly like a correct one. So: survey each of the cross-ISA oracle's own cases,
# union their demand, and require that EVERY IC in that union is found in all four backends.
# Those arms compile and RUN all 23 cases (tests/exec_oracle_floor.tsv), so an IC in the union
# that the regex cannot find in a backend is a defect in the regex, proven by execution rather
# than argued about.
CASES="$ROOT/tests/x86/exec"
if [ -d "$CASES" ]; then
  # Surveyed with EACH ARM'S OWN --target, not rv64's: a case that includes `Arch/Target/`
  # (x_getrsp.hc) is a different IC stream per arm by design -- rv64 gets its ASP's IC_RAW_RV
  # words, the others their own IC_RAW_BYTES -- so rv64's demand is not what another arm ran.
  UDIR="$(mktemp -d "${TMPDIR:-/tmp}/replgapu.XXXXXX")" || exit 1
  trap 'rm -f "$SURVEY"; rm -rf "$UDIR"' EXIT INT TERM
  UARGS=""
  for arm in x86-64 arm64 arm32 m68k; do
    for c in "$CASES"/*.hc; do
      HOLYC_IC_SURVEY=1 HOLYC_INCLUDE_ROOT="$ROOT" "$COMPILER" "$c" --target "$arm" -o /dev/null \
        >/dev/null 2>>"$UDIR/$arm"
    done
    UARGS="$UARGS $arm=$UDIR/$arm"
  done
  python3 -I "$SCRIPT_DIR/repl_arch_gap.py" --self-check $UARGS || exit 1
fi

# NEGATIVE CONTROL for the attribution sum (plan step A0): the same survey with ONE raw-rv line
# removed must fail. Without it, a sum check that could never see a mismatch would read as OK.
if grep -qE '^ +0x[0-9a-f]+ +IC_RAW_RV ' "$SURVEY"; then
  DROP="$(mktemp "${TMPDIR:-/tmp}/replgapd.XXXXXX")" || exit 1
  awk '/^raw-rv: / && !d {d=1; next} {print}' "$SURVEY" > "$DROP"
  if python3 -I "$SCRIPT_DIR/repl_arch_gap.py" "$DROP" "$BASE" "$UNIT" "$ROOT" 2>&1 \
       | grep -q 'attribution sums to'; then
    echo "repl-arch-gap: attribution control OK -- one dropped block is caught"
  else
    echo "repl-arch-gap: attribution control FAILED -- a missing block went unseen" >&2
    rm -f "$DROP"; exit 1
  fi
  rm -f "$DROP"
fi

# NEGATIVE CONTROL for the gap cap: relabel ONE Kernel/Arch/ block as a neutral file. The total
# and the sum are unchanged, so only the inside/outside split can catch it -- and must.
if grep -qE '^raw-rv: .*Kernel/Arch/' "$SURVEY"; then
  MOVE="$(mktemp "${TMPDIR:-/tmp}/replgapm.XXXXXX")" || exit 1
  awk '/^raw-rv: .*Kernel\/Arch\// && !d {d=1; sub(/Kernel\/Arch\/[^:]*:/, "Kernel/NotArch.HC:")} {print}' \
    "$SURVEY" > "$MOVE"
  if python3 -I "$SCRIPT_DIR/repl_arch_gap.py" "$MOVE" "$BASE" "$UNIT" "$ROOT" 2>&1 \
       | grep -q 'outside Kernel/Arch/ is .* the gap GREW'; then
    echo "repl-arch-gap: gap control OK -- one ASP block relabelled neutral is caught"
  else
    echo "repl-arch-gap: gap control FAILED -- a neutral block went unseen" >&2
    rm -f "$MOVE"; exit 1
  fi
  rm -f "$MOVE"
fi

python3 -I "$SCRIPT_DIR/repl_arch_gap.py" "$SURVEY" "$BASE" "$UNIT" "$ROOT"
