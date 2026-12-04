#!/bin/bash
# The simulated spacecraft on a REAL BOARD PROFILE, not on the virt harness.
#
# run_kernel_cfs_smoke.sh builds the same demo against whatever Kernel/RVAutoConf.HH is on
# disk and runs it on -M virt. This one builds it for a named Kconfig machine -- its UART, its
# CLINT/PLIC offsets, its link address, its boot hart -- and runs it the way that board is
# actually entered. For qb50 and hifive_unmatched that means the real 0x80200000 image placed
# at 0x80200000 by -device loader on hart 1, because -kernel on -M sifive_u enters at DRAM
# base and a 0x80200000 image would load and never run.
#
# All of the platform work is build_kernel_plat.sh's: the defconfig apply/restore, the
# per-flag CRT_OBJ/ORACLE_OBJ names, the link script and the QEMU twin. This script only
# selects the payload (PLAT_SRC) and a separate artifact tree (PLAT_OUT_BASE), so there is
# one implementation of the board logic and not a second copy that drifts.
#
# Usage: run_kernel_cfs_plat_smoke.sh [machine]   (default qb50)
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
BUILD_SH="$SCRIPT_DIR/build_kernel_plat.sh"
QEMU="${QEMU_SYSTEM:-qemu-system-riscv64}"
TIMEOUT="timeout"; command -v gtimeout >/dev/null 2>&1 && TIMEOUT="gtimeout"
MACHINE_IN="${1:-qb50}"

# shellcheck source=tests/scripts/cfs_sim_needles.sh
. "$SCRIPT_DIR/cfs_sim_needles.sh"

# Only machines that can actually host the demo. This is a whitelist and not a "try it and
# see" because the two exclusions below fail for reasons that look like the demo's fault:
#   sifive_e   16 KiB DTIM; the full image does not fit, and the plat demo only fits because
#              it is a slim XIP variant. A link failure here would be read as a cFS bug.
#   opentitan  RV32, and its plat target is hand-written assembly, not this HolyC payload.
PLAT_NAME=""
case "$MACHINE_IN" in
  virt)              DEFCONFIG=virt;             PLAT_NAME=virt;             PROFILE=kernel ;;
  sifive_u)          DEFCONFIG=sifive_u;         PLAT_NAME=sifive_u;         PROFILE=kernel ;;
  spike)             DEFCONFIG=spike;            PLAT_NAME=spike;            PROFILE=kernel ;;
  qb50|QB50)         DEFCONFIG=qb50;             PLAT_NAME=qb50;             PROFILE=board ;;
  hifive_unmatched)  DEFCONFIG=hifive_unmatched; PLAT_NAME=hifive-unmatched; PROFILE=board ;;
  sifive_e|opentitan)
    echo "FAIL cfs plat smoke — $MACHINE_IN cannot host this payload (see the whitelist" >&2
    echo "  comment in $0: 16 KiB DTIM / RV32 asm target). Not a skip: pick another machine." >&2
    exit 1 ;;
  *)
    echo "usage: $0 [virt|sifive_u|spike|qb50|hifive_unmatched]" >&2
    exit 2 ;;
esac

OUT_BASE="$ROOT/build/kernels-cfs"
KDIR="$OUT_BASE/$DEFCONFIG"

chmod +x "$BUILD_SH"
if ! bout="$(PLAT_SRC="$ROOT/tests/exec/cases/kernel_cfs_demo.hc" \
             PLAT_OUT_BASE="$OUT_BASE" \
             PLAT_PAYLOAD_SUFFIX="-cfs" \
             "$BUILD_SH" "$DEFCONFIG" 2>&1)"; then
  printf '%s\n' "$bout" >&2
  echo "FAIL cfs plat smoke ($DEFCONFIG) — build failed" >&2
  exit 1
fi
if printf '%s\n' "$bout" | grep -q '^SKIP '; then
  echo "FAIL cfs plat smoke ($DEFCONFIG) — build printed SKIP (skips not allowed)" >&2
  printf '%s\n' "$bout" >&2
  exit 1
fi

ELF="$KDIR/plat.elf"
BIN="$KDIR/plat.bin"
[ -f "$ELF" ] || { echo "FAIL cfs plat smoke — missing $ELF" >&2; exit 1; }

if [ "$PROFILE" = board ]; then
  [ -f "$BIN" ] || { echo "FAIL cfs plat smoke — missing $BIN" >&2; exit 1; }
  # The link address is a property of the artifact. Read it out of the ELF rather than
  # trusting a literal here, so a re-linked image fails loudly instead of being loaded at an
  # address it is never entered at.
  ENTRY="$(riscv64-unknown-elf-readelf -h "$ELF" 2>/dev/null | sed -n 's/.*Entry point address: *//p')"
  [ -n "$ENTRY" ] || { echo "FAIL cfs plat smoke — could not read ELF entry from $ELF" >&2; exit 1; }
  if [ "$((ENTRY))" -ne "$((0x80200000))" ]; then
    echo "FAIL cfs plat smoke ($DEFCONFIG) — ELF entry $ENTRY != 0x80200000" >&2
    exit 1
  fi
  out="$($TIMEOUT 240 "$QEMU" -M sifive_u -bios none -smp 2 \
          -device "loader,file=$BIN,addr=0x80200000" \
          -device "loader,addr=0x80200000,cpu-num=1" -nographic </dev/null 2>&1 | LC_ALL=C tr -d '\r')"
else
  out="$($TIMEOUT 240 "$QEMU" -M "$DEFCONFIG" -m 256M -bios none -kernel "$ELF" -nographic \
          </dev/null 2>&1 | LC_ALL=C tr -d '\r')"
fi

mkdir -p "$KDIR"
printf '%s\n' "$out" > "$KDIR/transcript.txt"

rc=0
# The platform line FIRST. Everything after it is only meaningful if the image under test is
# the one this script asked for: the demo compiles against Kernel/RVAutoConf.HH, which is
# generated, so a stale one silently retargets the whole run. A virt-flavoured image on
# -M sifive_u writes its console bytes to 0x10000000 -- PRCI on this map, not a UART -- and
# prints nothing at all, which otherwise reads as a hang.
if ! printf '%s\n' "$out" | grep -qF "${CFS_PLATFORM_PREFIX}${PLAT_NAME}"; then
  echo "FAIL cfs plat smoke ($DEFCONFIG) — no '${CFS_PLATFORM_PREFIX}${PLAT_NAME}' line." >&2
  echo "  Either the image was built for another board profile, or its console bytes went" >&2
  echo "  to a device that is not a UART on this machine's map." >&2
  printf '%s\n' "$out" | grep -F "$CFS_PLATFORM_PREFIX" | sed 's/^/  got: /' >&2
  printf '%s\n' "$out" | grep -v 'import unresolved' | tail -15 | sed 's/^/  log: /' >&2
  exit 1
fi

cfs_check "cfs plat smoke ($DEFCONFIG)" "$out" "${CFS_NEEDLES_CHAIN[@]}"    || rc=1
cfs_check "cfs plat smoke ($DEFCONFIG) timing" "$out" "${CFS_NEEDLES_TIMING[@]}"   || rc=1
cfs_check "cfs plat smoke ($DEFCONFIG)" "$out" "${CFS_NEEDLES_DERIVED[@]}"  || rc=1
cfs_check "cfs plat smoke ($DEFCONFIG) counters" "$out" "${CFS_NEEDLES_CAPTURED[@]}" || rc=1

if printf '%s\n' "$out" | grep -q '_FAIL'; then
  echo "FAIL cfs plat smoke ($DEFCONFIG) — a phase reported _FAIL" >&2
  printf '%s\n' "$out" | grep '_FAIL' | sed 's/^/  /' >&2
  rc=1
fi

if [ "$rc" != 0 ]; then
  printf '%s\n' "$out" | grep -vE 'import unresolved' | tail -25 | sed 's/^/  /' >&2
  exit 1
fi

printf '%s\n' "$out" | grep -E "cfs-sim: (platform|imu_runs|nav_runs|sb_sent|ds_records)" | sed 's/^/  /'
echo "cfs plat smoke ($DEFCONFIG): OK  [transcript: ${KDIR#"$ROOT"/}/transcript.txt]"
