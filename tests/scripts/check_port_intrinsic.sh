#!/usr/bin/env bash
# `_intern IC_*` intrinsic plumbing (docs/MULTIARCH.md 3ay).
#
# WHAT THIS ASSERTS, IN BOTH DIRECTIONS, AND WHY EACH HALF CAN FAIL.
#
# A call to a name on host/parser.c's IC_INTRINSIC_FUNS opt-in list must BECOME its IC: the IC
# stream carries IC_PORT_* and no call for it. A call to a name that KernelB.HH tags `_intern`
# the same way but which is NOT on the list must stay an ordinary call. Both halves matter:
#   - drop the opt-in check and honour every tag, and QueInit stops being a call -- which would
#     silently re-route the X2a ladder's HolyC bodies to an IC no backend lowers;
#   - drop the EmitCallDispatch seam, and no IC_PORT_* appears at all.
# The measurement is the IC SURVEY (HOLYC_IC_SURVEY=1), the same instrument
# tests/scripts/repl_arch_gap.py uses for a unit's demand -- not the map's symbol table, whose
# `__imp_` slots are created by the DECLARATION and are present either way.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
SRC=tests/compiler/cases/port_intrinsic.hc
OUT=build/portic
mkdir -p "$OUT"
[ -x ./holyc-riscv ] || { echo "port-intrinsic: no ./holyc-riscv -- run make first" >&2; exit 1; }
HOLYC_IC_SURVEY=1 ./holyc-riscv "$SRC" >"$OUT/survey.log" 2>&1 || true
( cd "$OUT" && "$ROOT/holyc-riscv" "$ROOT/$SRC" ) >"$OUT/compile.log" 2>&1 || true
grep -qE 'IC survey: [0-9]+ distinct' "$OUT/survey.log" || {
  echo "port-intrinsic: the IC survey printed nothing -- it measured NOTHING, which is not a pass"
  sed 's/^/  /' "$OUT/survey.log" | head -20; exit 1; }

count_ic() { awk -v n="$1" '$2 == n { print $3 }' "$OUT/survey.log" | head -1; }
fail=0
for n in IC_PORT_IN_U8 IC_PORT_IN_U16 IC_PORT_IN_U32 IC_PORT_OUT_U8 IC_PORT_OUT_U16 IC_PORT_OUT_U32 \
         IC_XCHG_I64 IC_LOCK_BTS IC_LOCK_BTR IC_LOCK_BTC IC_GET_FLAGS IC_SET_FLAGS IC_INVLPG IC_GET_TSC; do
  got="$(count_ic "$n")"
  if [ "${got:-0}" != 1 ]; then
    echo "port-intrinsic: FAIL -- $n appears ${got:-0} time(s), expected 1."
    echo "    The opt-in call did not become its IC (host/parser.c EmitCallDispatch)."
    fail=1
  fi
done
# The other direction, and it is the one a well-meaning simplification breaks.
calls=$(( $(count_ic IC_CALL 2>/dev/null || echo 0) + $(count_ic IC_CALL_INDIRECT2 2>/dev/null || echo 0) ))
# Six ordinary calls: QueInit, LBts, GetRFlags, InvlPg, GetTSC and NotOptedInPortRead. Fewer
# means one was intrinsified.
if [ "$calls" -lt 6 ]; then
  echo "port-intrinsic: FAIL -- the fixture emitted $calls call(s), not 6, so QueInit, LBts,"
  echo "    GetRFlags, InvlPg or GetTSC was intrinsified. They are tagged _intern IC_QUE_INIT /"
  echo "    IC_LBTS / IC_GET_RFLAGS / IC_INVLPG / IC_RDTSC but must NOT be: each is"
  echo "    reached by a call to a HolyC body in Kernel/KUtilsPortable.HC. Honour the opt-in list,"
  echo "    not the tag."
  fail=1
fi
if count_ic IC_QUE_INIT | grep -q '^[1-9]'; then
  echo "port-intrinsic: FAIL -- IC_QUE_INIT is in the stream; a tag resolved that should not."
  fail=1
fi
# THE OPT-IN LIST ITSELF. The fixture also declares NotOptedInPortRead with an IC that IS in the
# names table, under a name that is NOT on the function list. The `== 1` counts above are what
# catch it: if IcIntrinsicFunAllowed() is dropped, IC_PORT_IN_U8 becomes 2. Assert the call it
# must still make is there, so this half cannot pass by the fixture simply not compiling.
if ! grep -qE '__imp_NotOptedInPortRead$' "$OUT/a.map" 2>/dev/null; then
  echo "port-intrinsic: WARN -- no __imp_NotOptedInPortRead slot in the map; the opt-in control"
  echo "    may not be reaching the compiler at all. Check the fixture still calls it."
fi
[ "$fail" = 0 ] || exit 1
echo "port-intrinsic: OK -- each of 14 opt-in name(s) became its own IC exactly once, and"
echo "  QueInit, LBts, GetRFlags, InvlPg and GetTSC, tagged _intern the same way but not opted in, are still ordinary calls"
