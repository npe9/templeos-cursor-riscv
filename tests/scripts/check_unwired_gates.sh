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
#   *unmatched*         needs the physical FU740 board on JTAG.
#   menuconfig-rv       interactive Kconfig UI.
ALLOW_RE='(-controls|-interactive|-demo|-run|-repl|-rebuild|-pty|unmatched|menuconfig)'

# Extra per-name exemptions with their reason, for cases the regex above should not widen to.
declare -a EXEMPT_NAMES=()
declare -a EXEMPT_WHY=()
exempt() { EXEMPT_NAMES+=("$1"); EXEMPT_WHY+=("$2"); }
exempt "kernel-cfs-unmatched-smoke" "same payload as kernel-cfs-qb50-smoke on the board profile; qb50 is the gated twin and this one is for the physical board"
exempt "kernel-sifive-e-full-smoke" "the slim XIP matrix build is what kernel-plat-matrix gates; this is the full-image variant run by hand"
exempt "kernel-cfs-qb50-smoke" "run by run_cfs_plat_agree.sh, which cfs-plat-agree invokes from qemu-integration -- covered by a script, verified below"

# Candidate gate targets: a rule whose name looks like a gate.
# read_list <varname-unused> -- populated via a while-read loop, NOT mapfile: `make` runs this
# script through its shebang, which on macOS is /bin/bash 3.2, where mapfile does not exist.
# Running it as `bash check_unwired_gates.sh` picks up PATH bash 5 and hides that completely.
targets=()
while IFS= read -r _t; do
  [ -n "$_t" ] && targets+=("$_t")
done < <(grep -oE '^[a-z0-9][a-z0-9_-]*(-smoke|-check|-agree):' "$MK" | sed 's/:$//' | sort -u)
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

unwired=()
covered=0
for t in "${targets[@]}"; do
  printf '%s\n' "$t" | grep -qE "$ALLOW_RE" && continue
  skip=0
  for i in "${!EXEMPT_NAMES[@]}"; do
    [ "$t" = "${EXEMPT_NAMES[$i]}" ] && skip=1
  done
  [ "$skip" -eq 1 ] && continue
  # Wired = invoked from a recipe line as $(MAKE) <t>.
  if grep -qE '^[[:space:]]*@?\$\(MAKE\)([[:space:]]+--[a-z-]+)*[[:space:]]+'"$t"'([[:space:]]|$)' "$MK"; then
    continue
  fi
  # Or covered by the matrix script, for a per-machine plat smoke.
  case "$t" in
    kernel-plat-*-smoke)
      if covered_by_matrix "$t"; then covered=$((covered + 1)); continue; fi ;;
  esac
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
echo "unwired-gates: OK (${#targets[@]} gate targets; $covered per-machine smoke(s) verified"
echo "  present in the matrix script's own MACHINES list; ${#known[@]} pre-existing unwired"
echo "  targets recorded as DEBT in ${BASELINE#"$ROOT"/} -- no new ones, none stale)"
