#!/bin/bash
# The OSAL backend (Kernel/Cfs/osalimpl/RVCfsOsal.HC): the 125 `OS_*_Impl` entry points the
# portable OSAL layer calls to reach the operating system. Every one is defined -- a
# declared-but-undefined HolyC function is a jalr to address 0 that nothing warns about -- and
# the ones with no kernel primitive behind them return OS_ERR_NOT_IMPLEMENTED, which
# `refusals_ok` checks is the documented -28 rather than a plausible OS_SUCCESS.
#
# `global_lock_ok` asserts the mstatus.MIE bit directly. Its first version required MIE to be
# SET before locking and failed with wrong=2, because this bare-metal harness never enables
# interrupts -- the test's assumption, not the lock's defect. It now asserts the property that
# holds either way: locking masks, and unlocking RESTORES WHAT IT WAS rather than forcing it on.
#
# Reuses build_kernel_plat.sh for all platform work (defconfig apply/restore, per-flag object
# names, link script, QEMU twin) via PLAT_SRC, so there is one implementation of that and not
# a third copy.
#
# Usage: run_kernel_osal_smoke.sh [machine]   (default virt)
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_SH="$SCRIPT_DIR/build_kernel_plat.sh"
QEMU="${QEMU_SYSTEM:-qemu-system-riscv64}"
TIMEOUT="timeout"; command -v gtimeout >/dev/null 2>&1 && TIMEOUT="gtimeout"
MACHINE_IN="${1:-virt}"

# The same three platforms the PSP smoke uses: this payload includes the PSP, so it needs a
# CFS_PSP_RESERVE region, and the other ten set CONFIG_CFS_PSP_RESERVE_BASE=0.
case "$MACHINE_IN" in
  virt)              DEFCONFIG=virt;             PROFILE=kernel;;
  qb50|QB50)         DEFCONFIG=qb50;             PROFILE=board;;
  hifive_unmatched)  DEFCONFIG=hifive_unmatched; PROFILE=board;;
  *)
    echo "usage: $0 [virt|qb50|hifive_unmatched]" >&2
    echo "  other platforms set CONFIG_CFS_PSP_RESERVE_BASE=0 and carry no PSP store." >&2
    exit 2 ;;
esac

OUT_BASE="$ROOT/build/kernels-osal"
KDIR="$OUT_BASE/$DEFCONFIG"
chmod +x "$BUILD_SH"
if ! bout="$(PLAT_SRC="$ROOT/tests/exec/cases/kernel_osal_demo.hc" \
             PLAT_OUT_BASE="$OUT_BASE" PLAT_PAYLOAD_SUFFIX="-osal" \
             "$BUILD_SH" "$DEFCONFIG" 2>&1)"; then
  printf '%s\n' "$bout" >&2
  echo "FAIL osal smoke ($DEFCONFIG) — build failed" >&2
  exit 1
fi

ELF="$KDIR/plat.elf"
BIN="$KDIR/plat.bin"
[ -f "$ELF" ] || { echo "FAIL osal smoke — missing $ELF" >&2; exit 1; }

if [ "$PROFILE" = board ]; then
  [ -f "$BIN" ] || { echo "FAIL osal smoke — missing $BIN" >&2; exit 1; }
  # -m MATTERS HERE, and the plat smoke does not need it. qb50 declares
  # CONFIG_DRAM_SIZE=16 GiB, which is true of the board, and places the PSP reserve
  # 256 MiB in at 0x90000000. QEMU's -M sifive_u does not emulate that much RAM by
  # default, so the first read of the retained signature at 0x9003fff8 took a
  # load-fault -- measured, mtval=0x9003fff8. check_psp_reserve.py validated the
  # address against CONFIG_DRAM_SIZE and was right about the BOARD; a configured DRAM
  # size cannot tell you what the emulator was actually given.
  out="$($TIMEOUT 180 "$QEMU" -M sifive_u -m 1G -bios none -smp 2 \
          -device "loader,file=$BIN,addr=0x80200000" \
          -device "loader,addr=0x80200000,cpu-num=1" -nographic </dev/null 2>&1)"
else
  out="$($TIMEOUT 180 "$QEMU" -M "$DEFCONFIG" -m 256M -bios none -kernel "$ELF" \
          -nographic </dev/null 2>&1)"
fi
out="$(printf '%s' "$out" | LC_ALL=C tr -cd '\11\12\15\40-\176')"
mkdir -p "$KDIR"
printf '%s\n' "$out" > "$KDIR/transcript.txt"

rc=0
for n in "osal-smoke: heap_ok" \
         "osal-smoke: heap_scale_ok" \
         "osal-smoke: monotonic_ok" \
         "osal-smoke: localtime_ok" \
         "osal-smoke: global_lock_ok" \
         "osal-smoke: taskid_stable_ok" \
         "osal-smoke: groups_linked_ok" \
         "osal-smoke: done"; do
  printf '%s\n' "$out" | grep -qF "$n" || { echo "FAIL osal smoke ($DEFCONFIG) — missing: $n" >&2; rc=1; }
done

if printf '%s\n' "$out" | grep -q '_FAIL'; then
  echo "FAIL osal smoke ($DEFCONFIG) — an assertion reported _FAIL" >&2
  printf '%s\n' "$out" | grep '_FAIL' | sed 's/^/  /' >&2
  rc=1
fi
if [ "$rc" != 0 ]; then
  printf '%s\n' "$out" | grep -vE 'import unresolved' | tail -20 | sed 's/^/  /' >&2
  exit 1
fi
printf '%s\n' "$out" | grep -E 'osal-smoke: (heap_free_mib|taskid)' | sed 's/^/  /'
echo "osal smoke ($DEFCONFIG): OK"
