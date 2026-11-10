#!/bin/bash
# tests/scripts/check_asm_skips_controls.sh -- the negative controls for `make asm-skip-manifest`.
#
# A GATE THAT HAS NEVER FAILED IS NOT A GATE, and this is the lesson the gate itself is built
# on: run_repl_unmatched_smoke.sh wired the drop registry into a smoke and then tested its
# output for a word that output has never contained, so it printed nothing and passed for six
# weeks. The only defence is to break the thing on purpose and watch it go red.
#
# AND A CONTROL THAT FAILS FOR THE WRONG REASON IS WORSE THAN NONE. The first version of this
# file wrote each scratch manifest with an ABSOLUTE path while the gate normalises paths against
# its own root, so NO row could ever match: a unit that agreed perfectly with its pin was
# reported as both REGRESSION and PROGRESS, and both controls "passed" on a mismatch that had
# nothing to do with what they claimed to test. That is why CONTROL 0 exists -- until a clean
# tree exits 0, no "the gate failed" result means anything at all.
#
# Every control works on a SCRATCH COPY. Nothing in the tracked tree is edited, so a control
# that dies half way cannot leave the repository modified -- which matters because this tree is
# shared with another session.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
GATE="$ROOT/tests/scripts/check_asm_skips.sh"
rc=0
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

if [ ! -x "$ROOT/holyc-riscv" ]; then
  echo "asm-skip-controls: FAIL -- no compiler at $ROOT/holyc-riscv" >&2
  exit 1
fi

# build a scratch tree: <dir> <unit body> <pinned constructs...>
# The pin uses the unit's path RELATIVE to the scratch root, which is what the gate's
# normalisation produces. Getting that wrong is what made the first version vacuous.
mk() {
  local d="$T/$1"; shift
  local body="$1"; shift
  mkdir -p "$d/tests/exec/cases" "$d/tests/scripts"
  cp "$ROOT/holyc-riscv" "$d/holyc-riscv"
  cp "$GATE" "$d/tests/scripts/check_asm_skips.sh"
  printf '%s' "$body" > "$d/tests/exec/cases/ctl_unit.hc"
  printf '# unit\tfile\tconstruct\tlabel\n' > "$d/tests/asm_skips.tsv"
  local c
  for c in "$@"; do
    printf 'tests/exec/cases/ctl_unit.hc\ttests/exec/cases/ctl_unit.hc\t%s\t\n' "$c" \
      >> "$d/tests/asm_skips.tsv"
  done
}

check() {   # <name> <dir> <want rc> <needle, or "" for none>
  local name="$1" d="$T/$2" want="$3" needle="$4" got
  ( cd "$d" && bash tests/scripts/check_asm_skips.sh >"$T/out" 2>&1 )
  got=$?
  if [ "$got" != "$want" ]; then
    echo "asm-skip-controls: FAIL $name -- gate exited $got, expected $want" >&2
    sed 's/^/    /' "$T/out" >&2; rc=1; return
  fi
  if [ -n "$needle" ] && ! grep -q "$needle" "$T/out"; then
    echo "asm-skip-controls: FAIL $name -- gate exited $want but never said \"$needle\"," >&2
    echo "  so it reached that status for some other reason and this control proved nothing" >&2
    sed 's/^/    /' "$T/out" >&2; rc=1; return
  fi
  if [ "$want" = 0 ]; then echo "asm-skip-controls: ok $name -- the gate PASSES a tree that agrees"
  else                     echo "asm-skip-controls: ok $name -- the gate failed, and for the stated reason"; fi
}

ONE='U0 F()
{
  CLD
}
I64 Main() { F; return 0; }
'
TWO='U0 F()
{
  CLD
  WBINVD
}
I64 Main() { F; return 0; }
'

# ---- CONTROL 0: the gate must PASS a tree that agrees -------------------------------------
# Not optional and not a formality. Every control below reads "the gate failed", which is also
# what a gate that cannot pass anything reports. This is the only row that distinguishes them.
mk c0 "$ONE" CLD
check "baseline-passes" c0 0 "all pinned"

# ---- CONTROL 1: a NEW drop must fail (REGRESSION) ------------------------------------------
mk c1 "$TWO" CLD
check "new-drop-fails" c1 1 "REGRESSION"

# ---- CONTROL 2: a drop that STOPPED happening must fail (PROGRESS) -------------------------
mk c2 "$ONE" CLD WBINVD
check "fixed-drop-fails" c2 1 "PROGRESS"

# ---- CONTROL 3: a REWORDED note must fail the SELF-TEST, not pass silently -----------------
# The original bug, reproduced: a parser keyed on wording, and wording that moved under it.
mk c3 "$ONE" CLD
sed -i.bak "s|sed -n 's/\^  |sed -n 's/^ZZ  |" "$T/c3/tests/scripts/check_asm_skips.sh"
check "reworded-note-fails" c3 1 "SELFTEST FAIL"

# ---- CONTROL 4: a unit that does NOT COMPILE must fail, not report zero drops --------------
mk c4 'I64 Main() { this is not HolyC ((( }
' CLD
check "broken-unit-fails" c4 1 "did not compile"

if [ "$rc" = 0 ]; then
  echo "asm-skip-controls: OK -- 5 control(s). The gate PASSES a tree that agrees, and fails on"
  echo "  a new drop, on a drop that stopped happening, on a note whose wording moved out from"
  echo "  under its parser, and on a unit that does not compile at all."
else
  echo "asm-skip-controls: FAIL -- a control did not behave as stated" >&2
fi
exit $rc
