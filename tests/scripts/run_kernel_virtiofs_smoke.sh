#!/bin/bash
# Kernel-virtiofs smoke: compile a program that #includes the real TempleOS kernel (Kernel_RV.PRJ) and
# mounts a virtio-blk disk as a RedSea drive with the kernel's own driver and file system
# (tests/kernel/files_body.hc, the same checks m68k-kernel-smoke runs). Booted twice: on an image the
# host seeded and on a blank one the kernel must format. After each, tests/kernel/redsea_img.py
# reads the image on the host and must find the exact tree, contents, dates and allocation bitmap.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HARNESS="$ROOT/tests/exec/harness"
OUTDIR="$ROOT/build/exec"
COMPILER="$ROOT/holyc-riscv"
SRC="$ROOT/tests/exec/cases/kernel_virtiofs_demo.hc"
EXPECT="virtio RedSea read-back OK"

GCC="${RISCV_GCC:-riscv64-unknown-elf-gcc}"
OBJCOPY="${RISCV_OBJCOPY:-riscv64-unknown-elf-objcopy}"
LD="${RISCV_LD:-riscv64-unknown-elf-ld}"
QEMU="${QEMU_SYSTEM:-qemu-system-riscv64}"
TIMEOUT="timeout"; command -v gtimeout >/dev/null 2>&1 && TIMEOUT="gtimeout"

for t in "$GCC" "$OBJCOPY" "$LD" "$QEMU"; do
  command -v "$t" >/dev/null 2>&1 || { echo "SKIP kernel-virtiofs smoke — missing $t" >&2; exit 0; }
done

mkdir -p "$OUTDIR"
if [ ! -f "$OUTDIR/crt0.o" ] || [ ! -f "$OUTDIR/oracle_out.o" ] || \
   [ "$HARNESS/crt0.S" -nt "$OUTDIR/crt0.o" ] || [ "$HARNESS/oracle_out.c" -nt "$OUTDIR/oracle_out.o" ] || \
   [ "$ROOT/bootstrap/holy_rt.h" -nt "$OUTDIR/oracle_out.o" ] || [ "$ROOT/bootstrap/holy_rt_names.h" -nt "$OUTDIR/oracle_out.o" ]; then
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/oracle_out.c" -o "$OUTDIR/oracle_out.o" || { echo "FAIL kernel-virtiofs smoke — harness compile" >&2; exit 1; }
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/crt0.S" -o "$OUTDIR/crt0.o" || { echo "FAIL kernel-virtiofs smoke — crt0" >&2; exit 1; }
fi

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

if ! HOLYC_INCLUDE_ROOT="$ROOT" "$COMPILER" "$SRC" -o "$T/blob.bin" >/dev/null 2>&1; then
  echo "FAIL kernel-virtiofs smoke — compile error" >&2; exit 1
fi
( cd "$T" && "$OBJCOPY" -I binary -O elf64-littleriscv blob.bin blob_in.o && \
  "$LD" -T "$HARNESS/link_exec.ld" -nostdlib --no-warn-mismatch -o kp.elf "$OUTDIR/crt0.o" "$OUTDIR/oracle_out.o" blob_in.o ) \
  >/dev/null 2>&1 || { echo "FAIL kernel-virtiofs smoke — link error" >&2; exit 1; }

for kind in seed blank; do
  python3 -I "$ROOT/tests/kernel/redsea_img.py" "$kind" "$T/$kind.img" >/dev/null \
    || { echo "FAIL kernel-virtiofs smoke — mkdisk $kind" >&2; exit 1; }
  saw=blank; [ "$kind" = seed ] && saw=seeded
  out="$($TIMEOUT 120 "$QEMU" -M virt -m 256M -bios none -kernel "$T/kp.elf" -nographic \
          -drive file="$T/$kind.img",if=none,format=raw,id=hd0 -device virtio-blk-device,drive=hd0 </dev/null 2>&1 | LC_ALL=C tr -d '\r')"
  if ! printf '%s\n' "$out" | grep -qF "$EXPECT" || ! printf '%s\n' "$out" | grep -qx "FILES: $saw disk"; then
    echo "FAIL kernel-virtiofs smoke ($kind) — expected lines not found:" >&2
    echo "  want: $EXPECT / FILES: $saw disk" >&2
    printf '%s\n' "$out" | grep -v 'import unresolved' | head -12 | sed 's/^/  got: /' >&2
    exit 1
  fi
  why="$(python3 -I "$ROOT/tests/kernel/redsea_img.py" "check-$kind" "$T/$kind.img" 2>&1)" \
    || { echo "FAIL kernel-virtiofs smoke ($kind) — the host reads the image back: $(tail -1 <<<"$why")" >&2; exit 1; }
done
echo "Kernel-virtiofs smoke: OK (seeded and blank disk, both read back by the host)"
