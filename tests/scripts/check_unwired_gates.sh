#!/bin/bash
# Every gate target must be reachable from an aggregate target.
#
# WHY. The Makefile already carries this comment, in qemu-integration:
#   "Three gates that existed for weeks in no aggregate target at all, so their properties
#    held only when someone typed them. Found by grepping every *-smoke rule for a second
#    mention."
# That grep was run once, by hand, and the problem came straight back: three targets added in
# a single session (fu740-siblings-check among them) were defined, listed in .PHONY, and
# invoked by nothing. A gate nobody runs asserts nothing, and it fails silently -- by being
# green in a suite that never called it. So the grep is a gate now.
#
# A target counts as wired if some RECIPE LINE invokes it ($(MAKE) <t>). Being named in
# .PHONY or in a help string is not wiring: that is exactly the state the three were in.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
MK="$ROOT/Makefile"
rc=0

# Targets that are legitimately typed by hand, each with the reason. Anything not here must be
# reachable. Keep the reasons: a bare list rots into "whatever was failing when someone looked".
#   *-controls          negative controls -- they PROVE a gate can fail by breaking it on
#                       purpose, so running them inside a normal suite would report failures
#                       as the suite's own. Invoked by the matching gate's documentation.
#   *-interactive/-run/-demo/-repl   human-driven, need a terminal or a person.
#   menuconfig-rv       interactive Kconfig UI.
#
# `unmatched` was in this regex, for "needs the physical FU740 board on JTAG". It is gone,
# because a SUBSTRING cannot tell a target that needs the board from one merely named after
# it: it also matched kernel-cfs-unmatched-smoke and kernel-plat-hifive-unmatched-smoke,
# which run entirely under QEMU. The damage was not that they were skipped -- it was that
# removing hifive_unmatched from the cfs-plat-agree recipe then FAILED TO FAIL this check,
# because the target fell through to a regex that welcomed it. The board-only targets are
# named individually below instead; there are four and they do not change often.
ALLOW_RE='(-controls|-interactive|-demo|-run|-repl|-rebuild|-record|-pty|menuconfig)'

# Extra per-name exemptions with their reason, for cases the regex above should not widen to.
declare -a EXEMPT_NAMES=()
declare -a EXEMPT_WHY=()
exempt() { EXEMPT_NAMES+=("$1"); EXEMPT_WHY+=("$2"); }
exempt "kernel-sifive-e-full-smoke" "the slim XIP matrix build is what kernel-plat-matrix gates; this is the full-image variant run by hand"
# Board-only: these drive the physical FU740 over JTAG/serial and cannot run in CI. Named
# individually rather than by an `unmatched` substring -- see the ALLOW_RE note above.
exempt "repl-unmatched-smoke"        "drives the physical FU740 REPL over serial"
exempt "repl-unmatched-cpr-smoke"    "physical FU740: cursor-position report over the board's UART"
exempt "repl-unmatched-ctrlc-smoke"  "physical FU740: needs the board's UART0 IRQ 39 to deliver the break"
exempt "unmatched-takeover-smoke"    "physical FU740: OpenOCD/JTAG takeover of a running hart"
exempt "hello-unmatched-smoke"       "physical FU740: minimal image loaded over JTAG"
# A TOMBSTONE, not a gate: the recipe prints "retired" and exits 2 on purpose (the
# worry_dream C guest was deleted). Wiring it would make every suite fail by design.
exempt "repl-regression"             "retired tombstone -- the recipe deliberately exits 2; use repl-holyc-regression"
# kernel-cfs-<machine>-smoke is NOT exempted by name: it is VERIFIED below against the
# machine list cfs-plat-agree actually passes. An earlier version of this file exempted
# kernel-cfs-unmatched-smoke as "for the physical board", which was simply false -- that
# target takes the same QEMU -device loader path as qb50 and touches no hardware. A wrong
# reason rots worse than no reason, so neither of these is taken on trust.

# Candidate gate targets: a rule whose name looks like a gate.
# read_list <varname-unused> -- populated via a while-read loop, NOT mapfile: `make` runs this
# script through its shebang, which on macOS is /bin/bash 3.2, where mapfile does not exist.
# Running it as `bash check_unwired_gates.sh` picks up PATH bash 5 and hides that completely.
targets=()
while IFS= read -r _t; do
  [ -n "$_t" ] && targets+=("$_t")
# `-stress` and `-test` were NOT in this list until 2026-11-08, and that was a blind spot of
# exactly the kind this script exists to stop: a gate suffixed `-test` was not even a
# CANDIDATE, so it could never be reported unwired. Closing it surfaced two pre-existing
# cases, relax-test among them -- M3's own gate, which docs/MULTIARCH.md describes as
# "unit-tested via `make relax-test`" while nothing ran it. Six targets match the two new
# suffixes; three were already wired.
# Then on 2026-11-09 the SAME blind spot bit again, one suffix over: `codegen-bytediff`
# -- the RV64 byte-identity gate the whole portable-backend refactor leans on -- was not
# a candidate either, and had been RED in-tree since 2026-10-09 with nobody told. Its
# golden was recorded from the pre-fix compiler and committed in the same commit as the
# codegen fix that moved those bytes (limit #29), so the gate shipped broken.
# The lesson is that enumerating suffixes one failure at a time IS the bug: so the
# candidate set was derived instead by listing every rule in the Makefile and reading
# off the gate-shaped names it did not already match (14 of them). `-record` joined
# ALLOW_RE at the same time: codegen-bytediff-record REWRITES the golden, so it is a
# deliberate update, not a gate -- wiring it into a suite would make the gate unfailable.
# `-gap` joined the list on 2026-11-10 with the first target to use it (repl-arch-gap, the
# per-arm ratchet on what the REPL image still demands). Added WITH the target rather than
# after the next miss, which is the whole point of the paragraph above -- and adding it
# surfaced no other target, which was checked rather than assumed.
done < <({ grep -oE '^[a-z0-9][a-z0-9_-]*(-smoke|-check|-agree|-stress|-test|-prop|-oracle|-diff|-bytediff|-regression|-cmp|-lint|-gap):' "$MK"; \
            grep -oE '^(compliance|compliance-exec|verify-p0):' "$MK"; } | sed 's/:$//' | sort -u)
[ "${#targets[@]}" -gt 0 ] || { echo "FAIL unwired-gates — found no gate targets in $MK at all" >&2; exit 1; }

# A kernel-plat-<machine>-smoke target is covered when the matrix SCRIPT runs that machine.
# This is checked, not asserted: the machine name must actually appear in that script's
# MACHINES list. The two lists being independent is a known trap in this tree, so "the matrix
# covers it" is exactly the claim that has to be verified rather than believed.
MATRIX="$SCRIPT_DIR/run_kernel_plat_matrix.sh"
covered_by_matrix() {
  local m="${1#kernel-plat-}"; m="${m%-smoke}"; m="$(printf '%s' "$m" | tr '-' '_')"
  [ -f "$MATRIX" ] || return 1
  sed -n '/^MACHINES=(/,/^)/p' "$MATRIX" | grep -qE "^[[:space:]]*${m}[[:space:]]*$"
}

# A kernel-cfs-<machine>-smoke target is covered when the cfs-plat-agree recipe actually
# passes that machine to run_cfs_plat_agree.sh. Verified, not asserted, for the same reason
# covered_by_matrix exists: the agree script defaults to its own machine list, the Makefile
# passes one explicitly, and either can change without the other noticing.
covered_by_agree() {
  local m="${1#kernel-cfs-}"; m="${m%-smoke}"
  # unmatched -> hifive_unmatched, as the smoke's own case statement spells it
  [ "$m" = unmatched ] && m=hifive_unmatched
  sed -n '/^cfs-plat-agree:/,/^$/p' "$MK" \
    | grep -E 'run_cfs_plat_agree\.sh' \
    | grep -qE "(^|[[:space:]])${m}([[:space:]]|$)"
}

unwired=()
covered=0
# ORDER MATTERS. Verified coverage is tested BEFORE the hand-run allowlist, because
# ALLOW_RE contains `unmatched` -- meant for targets that need the physical FU740 on JTAG --
# and that substring also matches kernel-cfs-unmatched-smoke and
# kernel-plat-hifive-unmatched-smoke, which run entirely under QEMU and ARE covered by a
# script. Checking the allowlist first silently re-created the exact false exemption this
# file was just corrected for, and the only visible symptom was a covered-count of 6 where
# 7 was expected. A skip is not a pass: prove coverage first, and let the allowlist handle
# only what nothing covers.
for t in "${targets[@]}"; do
  # 1. Wired = invoked from a recipe line as $(MAKE) <t>.
  if grep -qE '^[[:space:]]*@?\$\(MAKE\)([[:space:]]+--[a-z-]+)*[[:space:]]+'"$t"'([[:space:]]|$)' "$MK"; then
    continue
  fi
  # 2. Or covered by a script that demonstrably runs this machine.
  case "$t" in
    kernel-plat-*-smoke)
      if covered_by_matrix "$t"; then covered=$((covered + 1)); continue; fi ;;
    kernel-cfs-*-smoke)
      if covered_by_agree "$t"; then covered=$((covered + 1)); continue; fi ;;
  esac
  # 3. Or legitimately hand-run.
  printf '%s\n' "$t" | grep -qE "$ALLOW_RE" && continue
  skip=0
  for i in "${!EXEMPT_NAMES[@]}"; do
    [ "$t" = "${EXEMPT_NAMES[$i]}" ] && skip=1
  done
  [ "$skip" -eq 1 ] && continue
  unwired+=("$t")
done

# --- ratchet against the recorded debt list --------------------------------------------
# The 22 pre-existing unwired targets are recorded in unwired_gates_baseline.txt rather than
# accepted: a NEW one fails here immediately, and a baseline entry that has since been wired
# (or deleted) also fails, so the list can only shrink and cannot rot into a false claim.
BASELINE="$SCRIPT_DIR/unwired_gates_baseline.txt"
if [ ! -f "$BASELINE" ]; then
  echo "FAIL unwired-gates — missing $BASELINE; without it every pre-existing unwired" >&2
  echo "  target would be reported as new and this check would be ignored." >&2
  exit 1
fi
known=()
while IFS= read -r _k; do
  [ -n "$_k" ] && known+=("$_k")
done < <(grep -vE '^[[:space:]]*(#|$)' "$BASELINE" | sed 's/[[:space:]]*$//' | sort -u)
[ "${#known[@]}" -gt 0 ] || { echo "FAIL unwired-gates — $BASELINE lists no names" >&2; exit 1; }

printf '%s\n' "${unwired[@]}" | grep -vE '^$' | sort -u > /tmp/.unwired.$$ || true
printf '%s\n' "${known[@]}" > /tmp/.known.$$
trap 'rm -f /tmp/.unwired.$$ /tmp/.known.$$' EXIT

new_debt="$(comm -23 /tmp/.unwired.$$ /tmp/.known.$$)"
if [ -n "$new_debt" ]; then
  echo "FAIL unwired-gates — NEW gate target(s) that no recipe invokes:" >&2
  printf '%s\n' "$new_debt" | sed 's/^/    /' >&2
  echo "  Each asserts nothing until someone types it, and it cannot fail a suite --" >&2
  echo "  it is green by never running. Add it to an aggregate target (qemu-integration," >&2
  echo "  ci, kernel-plat-matrix), or exempt it in $0 WITH the reason it is hand-run." >&2
  rc=1
fi

fixed="$(comm -13 /tmp/.unwired.$$ /tmp/.known.$$)"
if [ -n "$fixed" ]; then
  echo "FAIL unwired-gates — $BASELINE lists target(s) that are no longer unwired:" >&2
  printf '%s\n' "$fixed" | sed 's/^/    /' >&2
  echo "  Good news, but delete them from the baseline: a debt list that still names a" >&2
  echo "  fixed target is a false claim about this tree, and it hides the next regression" >&2
  echo "  behind a line everyone has learned to ignore." >&2
  rc=1
fi

# The check must be able to SEE an unwired target: if the wiring regex matched everything,
# this gate would pass on any Makefile. Prove it by testing a name that cannot be wired.
if grep -qE '^[[:space:]]*@?\$\(MAKE\)[[:space:]]+__no_such_target__([[:space:]]|$)' "$MK"; then
  echo "FAIL unwired-gates — the wiring probe matched a target that does not exist," >&2
  echo "  so the regex matches anything and every target would look wired." >&2
  rc=1
fi

[ "$rc" = 0 ] || exit 1
echo "unwired-gates: OK (${#targets[@]} gate targets; $covered per-machine smoke(s) whose"
echo "  machine was found in the list the covering script is actually given; ${#known[@]}"
echo "  pre-existing unwired targets recorded as DEBT in ${BASELINE#"$ROOT"/} --"
echo "  no new ones, none stale)"
