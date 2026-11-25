#!/bin/bash
# asm-repl-tether-smoke: the tethered asm REPL on every non-RISC-V port (docs/SELF_HOST_PER_ISA.md
# section 9, T3). For each arm, tools/asm_tether.py boots tests/tether/tether_<arm>.S in that arm's
# exec harness under QEMU and runs tests/tether/<arm>.script: load an immediate, add, store and
# load through memory, branch over one instruction, set flags, move the line's own sp, one
# deliberate fault, and one step after it. Every step asserts the EXACT set of registers it
# changes, so a step that changes nothing asserts something too.
#
# CONTROL, per arm: the stub rebuilt with -DCONTROL_SKIP_STORE drops one register on store, and
# the same script must go red NAMING that register. A control that went red for another reason
# (a build error, a hang) is a failure of this gate, not a pass.
#
# A missing toolchain or QEMU is a FAILURE, never a skip.
#
#   tests/scripts/run_asm_tether_smoke.sh            all four arms
#   ARMS="arm64 m68k" tests/scripts/run_asm_tether_smoke.sh
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ARMS="${ARMS:-arm64 arm32 m68k x86-64}"
OUT="$ROOT/build/tether"
make -C "$ROOT" -s holyc-riscv >/dev/null || { echo "asm-tether-smoke: compiler build FAILED" >&2; exit 1; }
mkdir -p "$OUT"

dropped() {   # the register each stub's CONTROL_SKIP_STORE loses
  case "$1" in arm64) echo x1 ;; arm32) echo r1 ;; m68k) echo d1 ;; x86-64) echo rcx ;; esac
}

rc=0
for a in $ARMS; do
  reg="$(dropped "$a")"
  if [ -z "$reg" ]; then echo "asm-tether-smoke: unknown arm '$a'" >&2; rc=1; continue; fi
  if python3 -I "$ROOT/tools/asm_tether.py" "$a" --script "$ROOT/tests/tether/$a.script" \
       --out "$OUT/$a" >"$OUT/$a.log" 2>&1; then
    tail -1 "$OUT/$a.log"
  else
    echo "asm-tether-smoke: $a FAILED:" >&2; sed 's/^/    /' "$OUT/$a.log" >&2; rc=1; continue
  fi
  python3 -I "$ROOT/tools/asm_tether.py" "$a" --script "$ROOT/tests/tether/$a.script" --control \
    --out "$OUT/$a" >"$OUT/$a.control.log" 2>&1
  crc=$?
  if [ $crc -eq 0 ]; then
    echo "asm-tether-smoke: $a CONTROL STAYED GREEN -- a stub that drops $reg passes the script" >&2; rc=1
  elif grep -q "FAIL .*expected .*\\b$reg=" "$OUT/$a.control.log"; then
    echo "asm-tether-smoke: $a control OK -- dropping $reg on store goes red ($(grep -c 'FAIL ' "$OUT/$a.control.log") step(s))"
  else
    echo "asm-tether-smoke: $a control went red WITHOUT naming $reg -- for the wrong reason:" >&2
    sed 's/^/    /' "$OUT/$a.control.log" >&2; rc=1
  fi
done
[ $rc -eq 0 ] && echo "asm-tether-smoke: OK ($ARMS)"
exit $rc
