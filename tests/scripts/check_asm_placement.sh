#!/bin/bash
# asm{} belongs to the ASP. A block of assembly is per-ISA by definition, so in Kernel/ it may live
# only under Kernel/Arch/<arch_dir>/ (the directory `#include "Arch/Target/..."` resolves to for the
# compiler's --target; host/lexer.c, host/backend/target.h). Every other file that still carries
# one is a ROW in tests/asm_placement_allow.tsv: "<blocks> <path>".
#
# A RATCHET, like repl-arch-gap. It fails when
#   * a file outside Kernel/Arch/ has MORE blocks than its row (or has blocks and no row), or
#   * a file has FEWER blocks than its row -- lower the row, so a block moved into the ASP cannot
#     be quietly replaced by a new one somewhere else.
# The x86 upstream corpus (KStart*, KUtils.HC, MultiProc, ...) is in the list too: it is arch code
# that is not in the RISC-V build, and its eventual home is Kernel/Arch/x86_64/.
#
# VACUITY: the scan must see at least one block under Kernel/Arch/, or the block pattern below has
# stopped matching and every row would read as "0, lower it" -- which this gate reports, but the
# opposite failure (a pattern that matches nothing anywhere) would otherwise pass an empty tree.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ALLOW="${ASM_PLACEMENT_ALLOW:-$ROOT/tests/asm_placement_allow.tsv}"
cd "$ROOT" || exit 2
[ -f "$ALLOW" ] || { echo "asm-placement: missing $ALLOW" >&2; exit 2; }

SCAN="$(git ls-files 'Kernel/*.HC' 'Kernel/*.HH' 'Kernel/**/*.HC' 'Kernel/**/*.HH' | sort -u | while read -r f; do
  n=$(LC_ALL=C grep -a -c '^[[:space:]]*asm[[:space:]]*{' "$f")
  [ "$n" -gt 0 ] && printf '%s %s\n' "$n" "$f"
done)"

arch_blocks=$(printf '%s\n' "$SCAN" | awk '$2 ~ /^Kernel\/Arch\/[^\/]+\// {s += $1} END {print s+0}')
if [ "$arch_blocks" -eq 0 ]; then
  echo "asm-placement: FAIL -- no asm{} block found under Kernel/Arch/; the scan pattern is broken" >&2
  exit 1
fi

printf '%s\n' "$SCAN" | awk -v allow="$ALLOW" '
  BEGIN {
    while ((getline line < allow) > 0) {
      if (line ~ /^#/ || line ~ /^[[:space:]]*$/) continue
      split(line, a, /[ \t]+/); cap[a[2]] = a[1] + 0; listed[a[2]] = 1
    }
  }
  NF == 2 { have[$2] = $1 + 0 }
  END {
    bad = 0
    for (f in have) {
      if (f ~ /^Kernel\/Arch\/[^\/]+\//) { if (f in listed) { print "asm-placement: " f " is in the ASP; delete its row"; bad = 1 }; continue }
      if (!(f in listed)) { print "asm-placement: " f " has " have[f] " asm{} block(s) and no row -- assembly belongs in Kernel/Arch/<isa>/"; bad = 1; continue }
      if (have[f] > cap[f]) { print "asm-placement: " f " has " have[f] " asm{} block(s), cap " cap[f] " -- a NEW block outside Kernel/Arch/"; bad = 1 }
      if (have[f] < cap[f]) { print "asm-placement: " f " has " have[f] ", cap " cap[f] " -- lower its row"; bad = 1 }
    }
    for (f in listed) if (!(f in have)) { print "asm-placement: " f " has 0 asm{} blocks -- delete its row"; bad = 1 }
    n = 0; t = 0; for (f in have) if (f !~ /^Kernel\/Arch\//) { n++; t += have[f] }
    if (bad) exit 1
    printf "asm-placement: OK -- %d block(s) in %d file(s) outside Kernel/Arch/, none new\n", t, n
  }' || exit 1
echo "asm-placement: $arch_blocks block(s) inside Kernel/Arch/"
