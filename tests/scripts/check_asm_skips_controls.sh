#!/bin/bash
# tests/scripts/check_asm_skips_controls.sh -- the negative controls for `make asm-skip-manifest`.
#
# A GATE THAT HAS NEVER FAILED IS NOT A GATE. This is the lesson the gate itself is built on:
# run_repl_unmatched_smoke.sh wired the drop registry into a smoke and then tested its output for
# a word that output has never contained, so it printed nothing and passed for six weeks. The
# only defence is to break the thing on purpose and watch the gate go red.
#
# Each control works on a SCRATCH COPY. Nothing in the tracked tree is edited, so a control that
# dies half way cannot leave the repository modified -- which matters here because this tree is
# shared with another session.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
GATE="$ROOT/tests/scripts/check_asm_skips.sh"
rc=0
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

run_gate() {    # runs the gate against a scratch manifest; echoes its exit status
  PIN_OVERRIDE="$1" bash -c 'exec "$0"' "$GATE" >"$T/out" 2>&1
  echo $?
}

expect() {      # <name> <want rc> <actual rc> <grep for>
  local name="$1" want="$2" got="$3" needle="$4"
  if [ "$got" != "$want" ]; then
    echo "asm-skip-controls: FAIL $name -- gate exited $got, expected $want" >&2
    sed 's/^/    /' "$T/out" >&2; rc=1; return
  fi
  if [ -n "$needle" ] && ! grep -q "$needle" "$T/out"; then
    echo "asm-skip-controls: FAIL $name -- gate exited $want but did not say \"$needle\"," >&2
    echo "  so it failed for some other reason and this control proved nothing" >&2
    sed 's/^/    /' "$T/out" >&2; rc=1; return
  fi
  echo "asm-skip-controls: ok $name -- the gate failed, and for the stated reason"
}

# ---- control 1: a NEW drop must fail (REGRESSION) ------------------------------------------
# A scratch unit with one extra WBINVD that the manifest does not list.
mkdir -p "$T/c1/tests/exec/cases" "$T/c1/tests/scripts"
cp "$ROOT/holyc-riscv" "$T/c1/holyc-riscv" 2>/dev/null
cat > "$T/c1/tests/exec/cases/ctl_unit.hc" <<'EOF'
U0 F()
{
  CLD
  WBINVD
}
I64 Main() { F; return 0; }
EOF
cp "$GATE" "$T/c1/tests/scripts/check_asm_skips.sh"
printf '# unit\tfile\tconstruct\tlabel\n' > "$T/c1/tests/asm_skips.tsv"
printf 'tests/exec/cases/ctl_unit.hc\t%s/tests/exec/cases/ctl_unit.hc\tCLD\t\n' "$T/c1" >> "$T/c1/tests/asm_skips.tsv"
( cd "$T/c1" && bash tests/scripts/check_asm_skips.sh >"$T/out" 2>&1 )
expect "new-drop-fails" 1 "$?" "REGRESSION"

# ---- control 2: a drop that STOPPED happening must fail (PROGRESS) -------------------------
# The same unit without the WBINVD, against a manifest that still lists it.
mkdir -p "$T/c2/tests/exec/cases" "$T/c2/tests/scripts"
cp "$ROOT/holyc-riscv" "$T/c2/holyc-riscv" 2>/dev/null
cat > "$T/c2/tests/exec/cases/ctl_unit.hc" <<'EOF'
U0 F()
{
  CLD
}
I64 Main() { F; return 0; }
EOF
cp "$GATE" "$T/c2/tests/scripts/check_asm_skips.sh"
printf '# unit\tfile\tconstruct\tlabel\n' > "$T/c2/tests/asm_skips.tsv"
printf 'tests/exec/cases/ctl_unit.hc\t%s/tests/exec/cases/ctl_unit.hc\tCLD\t\n' "$T/c2" >> "$T/c2/tests/asm_skips.tsv"
printf 'tests/exec/cases/ctl_unit.hc\t%s/tests/exec/cases/ctl_unit.hc\tWBINVD\t\n' "$T/c2" >> "$T/c2/tests/asm_skips.tsv"
( cd "$T/c2" && bash tests/scripts/check_asm_skips.sh >"$T/out" 2>&1 )
expect "fixed-drop-fails" 1 "$?" "PROGRESS"

# ---- control 3: a REWORDED note must fail the self-test, not pass silently ------------------
# This is the original bug, reproduced: a parser keyed on wording, and wording that moved. The
# gate's own sed is edited in the scratch copy so it no longer matches the note.
mkdir -p "$T/c3/tests/exec/cases" "$T/c3/tests/scripts"
cp "$ROOT/holyc-riscv" "$T/c3/holyc-riscv" 2>/dev/null
cp "$T/c2/tests/exec/cases/ctl_unit.hc" "$T/c3/tests/exec/cases/ctl_unit.hc"
sed 's/^  \\(\.\*\\):\\(\[0-9\]\[0-9\]\*\\): \\(\.\*\\)\$/^  XX\\(.*\\):\\([0-9][0-9]*\\): \\(.*\\)$/' \
  "$GATE" > "$T/c3/tests/scripts/check_asm_skips.sh" 2>/dev/null || cp "$GATE" "$T/c3/tests/scripts/check_asm_skips.sh"
# make the row parser unable to match, the way a reworded note would
sed -i.bak "s|sed -n 's/\^  |sed -n 's/^ZZ  |" "$T/c3/tests/scripts/check_asm_skips.sh"
head -1 "$T/c2/tests/asm_skips.tsv" > "$T/c3/tests/asm_skips.tsv"
( cd "$T/c3" && bash tests/scripts/check_asm_skips.sh >"$T/out" 2>&1 )
expect "reworded-note-fails" 1 "$?" "SELFTEST FAIL"

# ---- control 4: a unit that does NOT COMPILE must fail, not report zero drops ---------------
mkdir -p "$T/c4/tests/exec/cases" "$T/c4/tests/scripts"
cp "$ROOT/holyc-riscv" "$T/c4/holyc-riscv" 2>/dev/null
printf 'I64 Main() { this is not HolyC ((( }\n' > "$T/c4/tests/exec/cases/ctl_unit.hc"
cp "$GATE" "$T/c4/tests/scripts/check_asm_skips.sh"
printf '# unit\tfile\tconstruct\tlabel\n' > "$T/c4/tests/asm_skips.tsv"
printf 'tests/exec/cases/ctl_unit.hc\t%s/tests/exec/cases/ctl_unit.hc\tCLD\t\n' "$T/c4" >> "$T/c4/tests/asm_skips.tsv"
( cd "$T/c4" && bash tests/scripts/check_asm_skips.sh >"$T/out" 2>&1 )
expect "broken-unit-fails" 1 "$?" "did not compile"

if [ "$rc" = 0 ]; then
  echo "asm-skip-controls: OK -- 4 control(s); the gate fails on a new drop, on a drop that"
  echo "  stopped happening, on a note whose wording moved out from under its parser, and on a"
  echo "  unit that does not compile at all"
else
  echo "asm-skip-controls: FAIL -- a control did not make the gate fail" >&2
fi
exit $rc
