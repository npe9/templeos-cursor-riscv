#!/bin/bash
# check_port_dispatch: the nine port/MMIO accessors in Kernel/KUtilsPortable.HC dispatch on
# `1 << 16` with an UNSIGNED compare, and route their low branch through the six `_intern
# IC_PORT_*` intrinsics.
#
# WHY THIS IS AN IC-STREAM GATE AND NOT AN EXEC ROW. There is no unsigned fused
# compare-and-branch IC in this compiler: the whole IC_BR_* family is signed. So dropping a
# `(U64)` turns `if ((U64)addr < 1 << 16)` into IC_BR_GREATER_EQU, which lowers to `bge`, and an
# address with bit 63 set then compares NEGATIVE and takes the PORT branch -- answering 0 for a
# high MMIO address. The correct behaviour for such an address is a real load at it, which
# faults and kills the reference arm, and tests/scripts/run_exec_oracle.sh `continue`s on a
# silent reference ("the REFERENCE is broken, not an arm"), so NO value row in any fixture can
# hold this. See docs/MULTIARCH.md 3bb.
#
# THREE PREDICATES, because one of them alone would pass the mutation it is aimed at:
#   * IC_ULESS == 9, one per accessor. A dropped cast makes it 8.
#   * IC_BR_GREATER_EQU no higher than its committed count. The same dropped cast moves one
#     compare INTO that family, so this catches it from the other side -- and it is a CAP, not
#     an equality, only because the other functions in this file own those branches.
#   * each IC_PORT_* at its exact multiplicity, which is what says the low branch still reaches
#     the instruction rather than returning a literal: In*/Out* once each, and the three
#     repeaters adding a second IN_U16, IN_U32 and OUT_U32.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HOLYC="$ROOT/holyc-riscv"
[ -x "$HOLYC" ] || { echo "port-dispatch: FAIL — no $HOLYC (run make first)" >&2; exit 1; }

PROBE="$(mktemp -t port_dispatch.XXXXXX)"
trap 'rm -f "$PROBE" "$PROBE.hc"' EXIT
mv "$PROBE" "$PROBE.hc"
printf '#include "/Kernel/KUtilsPortable"\nI64 main()\n{\n  return 1;\n}\n' > "$PROBE.hc"

SURVEY="$(HOLYC_IC_SURVEY=1 HOLYC_INCLUDE_ROOT="$ROOT" "$HOLYC" --target rv64 "$PROBE.hc" \
          -o /dev/null 2>&1)"

# A survey that printed nothing must never pass: every count below would read as 0.
case "$SURVEY" in
  *IC_ENTER*) ;;
  *) echo "port-dispatch: FAIL — the IC survey printed no histogram at all:" >&2
     printf '%s\n' "$SURVEY" | head -5 >&2; exit 1 ;;
esac

count() { printf '%s\n' "$SURVEY" | awk -v n="$1" '$2 == n { print $3; found = 1 }
                                                   END { if (!found) print 0 }'; }

WANT_ULESS=9
# 10 from the integer helpers, +3 from Exp/Ln (2026-11-19): their I64 loop conditions `i < 30`,
# `i < 60` and `k < 0`, signed on purpose (k is a signed exponent). Measured by surveying the two
# bodies alone; their F64 compares are IC_FLESS*/IC_FGREATER, not fused branches.
CAP_SIGNED=13
fail=0

got="$(count IC_ULESS)"
if [ "$got" != "$WANT_ULESS" ]; then
  echo "port-dispatch: FAIL — IC_ULESS is $got, want $WANT_ULESS (one per accessor)." >&2
  echo "  A dropped (U64) cast makes the dispatch SIGNED and moves one into IC_BR_*." >&2
  fail=1
fi

got="$(count IC_BR_GREATER_EQU)"
if [ "$got" -gt "$CAP_SIGNED" ]; then
  echo "port-dispatch: FAIL — IC_BR_GREATER_EQU is $got, above its cap of $CAP_SIGNED." >&2
  echo "  A signed fused branch appeared where an unsigned compare belongs." >&2
  fail=1
fi

# name want  -- In*/Out* once each; the repeaters add a second IN_U16, IN_U32 and OUT_U32.
for pair in IC_PORT_IN_U8:1 IC_PORT_IN_U16:2 IC_PORT_IN_U32:2 \
            IC_PORT_OUT_U8:1 IC_PORT_OUT_U16:1 IC_PORT_OUT_U32:2; do
  name="${pair%%:*}"; want="${pair##*:}"
  got="$(count "$name")"
  if [ "$got" != "$want" ]; then
    echo "port-dispatch: FAIL — $name occurs $got time(s), want $want." >&2
    echo "  The low branch of an accessor no longer reaches the intrinsic." >&2
    fail=1
  fi
done

# ── SELF-CHECK: the predicates must be able to FAIL for their own reason ─────────────────────
#
# Pinned counts read like evidence even when nothing can move them, so this re-runs the survey
# against the REAL FILE with ONE `(U64)` removed. Nothing in the worktree is touched: the mutated
# copy goes in a temp include root (`KUtilsPortable.HC` is import-free by design and includes
# nothing, so a root holding only it is enough), and HOLYC_INCLUDE_ROOT points there. This is the
# real file's own text, not a local reproduction of its shape -- a reproduction would be paired
# with nothing and could drift from the file it stands in for.
ROOTDIR="$(mktemp -d -t port_dispatch_root.XXXXXX)"
trap 'rm -rf "$ROOTDIR"; rm -f "$PROBE" "$PROBE.hc"' EXIT
mkdir -p "$ROOTDIR/Kernel"
python3 -I -c '
import io, sys
src, dst = sys.argv[1], sys.argv[2]
t = io.open(src).read()
old = "U8 InU8(I64 addr)\n{\n  if ((U64)addr < 1 << 16)"
if t.count(old) != 1:
    sys.exit(3)
io.open(dst, "w").write(t.replace(old, "U8 InU8(I64 addr)\n{\n  if (addr < 1 << 16)"))
' "$ROOT/Kernel/KUtilsPortable.HC" "$ROOTDIR/Kernel/KUtilsPortable.HC"
rc=$?
if [ "$rc" -eq 3 ]; then
  echo "port-dispatch: FAIL — the self-check could not find InU8's dispatch to mutate." >&2
  echo "  The gate's own fail-on-purpose is therefore unproven; fix the anchor." >&2
  exit 1
fi

MUT="$(HOLYC_IC_SURVEY=1 HOLYC_INCLUDE_ROOT="$ROOTDIR" "$HOLYC" --target rv64 "$PROBE.hc" \
       -o /dev/null 2>&1)"
mcount() { printf '%s\n' "$MUT" | awk -v n="$1" '$2 == n { print $3; found = 1 }
                                                  END { if (!found) print 0 }'; }
mu="$(mcount IC_ULESS)"; mb="$(mcount IC_BR_GREATER_EQU)"
if [ "$mu" != "$((WANT_ULESS - 1))" ] || [ "$mb" -le "$CAP_SIGNED" ]; then
  echo "port-dispatch: FAIL — self-check: removing one (U64) did NOT move the counts" >&2
  echo "  (IC_ULESS $mu, want $((WANT_ULESS - 1)); IC_BR_GREATER_EQU $mb, want > $CAP_SIGNED)." >&2
  echo "  Both predicates above are then insensitive to the mutation they exist to catch." >&2
  exit 1
fi

[ "$fail" -eq 0 ] || exit 1
echo "port-dispatch: OK -- 9 accessors dispatch with IC_ULESS (no signed fused branch above"
echo "  the cap of $CAP_SIGNED), and all six IC_PORT_* appear at their exact multiplicity;"
echo "  self-check: dropping one (U64) moves IC_ULESS $WANT_ULESS->$mu and IC_BR_GREATER_EQU"
echo "  $CAP_SIGNED->$mb, so both predicates can fail for their own reason"
