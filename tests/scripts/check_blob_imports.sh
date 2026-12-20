#!/bin/bash
# Names that must be RESOLVED INSIDE the kernel blob, not left to the C runtime.
#
# Why this exists: a dropped asm{} block does not fail a build. The symbol simply becomes an
# unresolved host-import, and every gate that links tests/exec/harness/oracle_out.c fills it from
# bootstrap/holy_rt_names.h. `Abs` was in that state — Kernel/Arch/riscv/ArchUtils.HC's block used the `fabsd`
# PSEUDO-instruction, the assembler rejected the block, and the C Abs answered every test
# correctly. Behaviour cannot see this. The blob's HOFYIMP1 trailer can.
#
# This list is deliberately short: only names proven to have been silently substituted. Adding a
# name that a multi-module link resolves across units would make the gate fail for no reason.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

# Abs/Sqr/Floor/Trunc/Round: the fabs.d asm-block drop. Sin/Cos/Tan/ATan/Ceil: the libm five, which
# had no HolyC body at all until Kernel/Arch/riscv/ArchUtils.HC grew one — their behavioural test passes either
# way, because C libm is also correct, so this list is the only thing that can tell them apart.
# MemCmp/StrCat/MinI64: the strmem three, native RISC-V asm in Arch/riscv/ArchUtils.HC beside the nine that
# were already there. Same situation as the libm five — C also computes them correctly, so only
# this list can tell whose code is in the image.
# Call/SysHlt: tier 1 of the platform seam. Call is load-bearing — KLoad.HC:183 enters a freshly
# loaded module through it — and its fence.i is what makes just-written bytes fetchable.
# StrCpy/StrCmp/StrNCmp/StrICmp/StrMatch/StrIMatch: the `_extern` string group, moved OUT of
# Arch/riscv/ArchUtils.HC's assembly into portable HolyC on 2026-11-13 (MULTIARCH 3ar). They are here because
# that move is exactly the situation this list exists for: each name has a C-runtime definition in
# bootstrap/holy_rt.h published through holy_rt_names.h, so if a HolyC body ever stops being
# compiled into the image the runtime answers and every behavioural case still passes. Since the
# runtime was corrected to stock semantics in the same increment (3ao), not even the empty-needle
# row can tell the two apart any more -- only this list can.
# Exp/Ln: RV64D asm until 2026-11-19, now portable HolyC in KUtilsPortable.HC. The C runtime
# defines both (rt_exp/rt_ln, the same algorithm), so if the body drops out nothing else notices.
# The `_intern IC_*` primitives (PortInU8.., XchgPrimI64, LB*Prim, Get/SetFlagsPrim, InvlPgPrim):
# a primitive the parser fails to bind is compiled as an ordinary call to a function nothing
# defines, i.e. an IMPORT, and every caller jumps through an empty slot. InvlPgPrim was exactly
# that from 122d6e88 until the fix: Kernel_RV.PRJ includes Compiler/CompilerA.HH, whose
# `#define IC_INVLPG 0x65` hid the symbol's name. The xchg-atomic suite's probe does not include
# that header, so it stayed green; this source does.
# RUNTIME18: the trap, timer, RX-interrupt and task-switch names, HolyC since 2026-12-19
# (Kernel/Arch/riscv/ArchTrap.HC, ArchYield.HC, ArchTask.HC, Kernel/Drv/RVUartIrq.HC, RVCrashMon.HC).
# bootstrap/holy_rt.h still has all of them, for the thin loader and the cases without a kernel.
# RUNTIME_SHARED are the names that use the same state: an image that took one of THESE from the C
# would read a tick count, a ring or a hook that nothing writes. The kernel does not call them, so
# their absence from the trailer says nothing; both lists must also be in the blob's map.
RUNTIME18=(RVCrashMon RVCrashMonInit RVJiffies RVJiffiesInit RVPreemptReal RVTaskSwitch RVTrapInit
           RVTrapRecoverArm RVTrapRecoverCause RVTrapRecoverDisarm RVTrapRecoverEpc RVTrapRecoverRa
           RVTrapRecoverTval RVUartGetBuffered RVUartIrqInit RVUartIrqOff RVVirtioPciIsrReg RVYieldInit)
RUNTIME_SHARED=(RVTimerArm RVGetTicks RVSetDbgHook RVSetRxSink RVUartHasInput RVVirtioIrqs
                RVPreemptInit RVPreemptSpawn RVPreemptExit RVSleep)
MUST_BE_IN_BLOB=("${RUNTIME18[@]}" "${RUNTIME_SHARED[@]}" Abs Sqr Floor Trunc Round Sin Cos Tan ATan Ceil Exp Ln MemCmp StrCat MinI64 Call SysHlt
                 StrCpy StrCmp StrNCmp StrICmp StrMatch StrIMatch
                 MemSet MemCpy StrLen MemSetI64
                 ToUpper AbsI64 MaxI64 ClampI64 SqrI64 SwapI64 ModU64
                 Bt Bts Btr BEqu Bsf Bsr BFieldExtU32 BFieldOrU32
                 QueInit QueIns QueInsRev QueRem LXchgI64
                 LBts LBtr LBtc LBEqu GetRFlags SetRFlags InvlPg GetTSC
                 InU8 InU16 InU32 OutU8 OutU16 OutU32 RepInU16 RepInU32 RepOutU32
                 PortInU8 PortInU16 PortInU32 PortOutU8 PortOutU16 PortOutU32
                 XchgPrimI64 LBtsPrim LBtrPrim LBtcPrim GetFlagsPrim SetFlagsPrim InvlPgPrim)

SRC="$ROOT/tests/exec/cases/e_kernel_fabs.hc"
OUT="$ROOT/build/exec/blob_imports_check.bin"
mkdir -p "$ROOT/build/exec"
[ -x "$ROOT/holyc-riscv" ] || make -C "$ROOT" holyc-riscv >/dev/null

if ! HOLYC_INCLUDE_ROOT="$ROOT" "$ROOT/holyc-riscv" "$SRC" -o "$OUT" >/dev/null 2>&1; then
  echo "FAIL blob-imports — $SRC did not compile" >&2
  exit 1
fi

if ! python3 "$ROOT/tools/blob_imports.py" "$OUT" --absent "${MUST_BE_IN_BLOB[@]}"; then
  echo "" >&2
  echo "Each name above is CALLED by the kernel and PROVIDED by no unit in the blob. Usually the" >&2
  echo "asm{} block that defines it was dropped: HOLYC_ASM_SKIPS=1 holyc-riscv <src> names the file" >&2
  echo "and line. Full inventory: tools/blob_imports.py $OUT" >&2
  exit 1
fi

MAP="${OUT%.bin}.map"
missing=0
for n in "${RUNTIME18[@]}" "${RUNTIME_SHARED[@]}"; do
  grep -q " $n\$" "$MAP" || { echo "FAIL blob-imports — $n has no body in the blob ($MAP)" >&2; missing=1; }
done
[ "$missing" = 0 ] || exit 1

echo "blob-imports: ${#MUST_BE_IN_BLOB[@]} name(s) resolved inside the blob  OK"
