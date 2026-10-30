#!/bin/bash
# The cFS PSP (Kernel/Cfs/psp/RVCfsPsp.HC) on a named board profile.
#
# The PSP is the layer cFE calls to reach the board, so its correctness is per-platform by
# definition. OS_time_t.ticks is in 100 ns units while the CLINT runs at CONFIG_TIMEBASE_FREQ,
# 10 MHz on virt against 1 MHz on the FU740.
#
# `time_scale_ok` is an ARITHMETIC property, not a delay measurement, and the first version of
# it was a tautology: Busy() on RISC-V derives its wait from CONFIG_TIMEBASE_FREQ and GetTSC,
# the same constant and clock the conversion divides by, so "wait 10 ms, expect 100,000 ticks"
# holds for any scale factor whatsoever. It passed on both boards while proving nothing. The
# assertion now is that one second of raw ticks converts to exactly OS_TIME_TICKS_PER_SECOND,
# which no wrong scale satisfies. `time_advances_ok` is the monotonicity check, kept but named
# for what it is worth.
#
# Reuses build_kernel_plat.sh for all platform work (defconfig apply/restore, per-flag object
# names, link script, QEMU twin) via PLAT_SRC, so there is one implementation of that and not
# a third copy.
#
# Usage: run_kernel_psp_smoke.sh [machine]   (default virt)
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_SH="$SCRIPT_DIR/build_kernel_plat.sh"
QEMU="${QEMU_SYSTEM:-qemu-system-riscv64}"
TIMEOUT="timeout"; command -v gtimeout >/dev/null 2>&1 && TIMEOUT="gtimeout"
MACHINE_IN="${1:-virt}"

# Only platforms that declare a CFS_PSP_RESERVE region; the others would exercise the
# "no store, refuse" path, which is a different (and much weaker) test.
case "$MACHINE_IN" in
  virt)              DEFCONFIG=virt;             PROFILE=kernel; TPS=10000000 ;;
  qb50|QB50)         DEFCONFIG=qb50;             PROFILE=board;  TPS=1000000 ;;
  hifive_unmatched)  DEFCONFIG=hifive_unmatched; PROFILE=board;  TPS=1000000 ;;
  *)
    echo "usage: $0 [virt|qb50|hifive_unmatched]" >&2
    echo "  other platforms set CONFIG_CFS_PSP_RESERVE_BASE=0 and carry no PSP store." >&2
    exit 2 ;;
esac

OUT_BASE="$ROOT/build/kernels-psp"
KDIR="$OUT_BASE/$DEFCONFIG"
chmod +x "$BUILD_SH"
if ! bout="$(PLAT_SRC="$ROOT/tests/exec/cases/kernel_psp_demo.hc" \
             PLAT_OUT_BASE="$OUT_BASE" PLAT_PAYLOAD_SUFFIX="-psp" \
             "$BUILD_SH" "$DEFCONFIG" 2>&1)"; then
  printf '%s\n' "$bout" >&2
  echo "FAIL psp smoke ($DEFCONFIG) — build failed" >&2
  exit 1
fi

ELF="$KDIR/plat.elf"
BIN="$KDIR/plat.bin"
[ -f "$ELF" ] || { echo "FAIL psp smoke — missing $ELF" >&2; exit 1; }

if [ "$PROFILE" = board ]; then
  [ -f "$BIN" ] || { echo "FAIL psp smoke — missing $BIN" >&2; exit 1; }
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
for n in "psp-smoke: poweron_ok" \
         "psp-smoke: warmreset_ok" \
         "psp-smoke: resetarea_ok" \
         "psp-smoke: ramdisk_ok" \
         "psp-smoke: cdssize_ok" \
         "psp-smoke: cds_roundtrip_ok" \
         "psp-smoke: cds_bounds_ok" \
         "psp-smoke: memvalidate_ok" \
         "psp-smoke: time_scale_ok" \
         "psp-smoke: time_advances_ok" \
         "psp-smoke: done"; do
  printf '%s\n' "$out" | grep -qF "$n" || { echo "FAIL psp smoke ($DEFCONFIG) — missing: $n" >&2; rc=1; }
done

# The board's own tick rate must be REPORTED, not assumed: this is what proves the time
# scaling above was exercised against this platform's clock and not a constant.
if ! printf '%s\n' "$out" | grep -qF "psp-smoke: ticks_per_sec=$TPS"; then
  echo "FAIL psp smoke ($DEFCONFIG) — expected ticks_per_sec=$TPS" >&2
  printf '%s\n' "$out" | grep -F 'ticks_per_sec' | sed 's/^/  got: /' >&2
  rc=1
fi
if printf '%s\n' "$out" | grep -q '_FAIL'; then
  echo "FAIL psp smoke ($DEFCONFIG) — an assertion reported _FAIL" >&2
  printf '%s\n' "$out" | grep '_FAIL' | sed 's/^/  /' >&2
  rc=1
fi
if [ "$rc" != 0 ]; then
  printf '%s\n' "$out" | grep -vE 'import unresolved' | tail -20 | sed 's/^/  /' >&2
  exit 1
fi
printf '%s\n' "$out" | grep -E 'psp-smoke: (ticks_per_sec|spacecraft_id)' | sed 's/^/  /'
echo "psp smoke ($DEFCONFIG): OK"
