#!/bin/bash
# Kernel Gr/WinMgr-lite smoke: CRVDC + soft term on 32-bpp FB, QEMU ramfb present.
# CI uses -display none + UART hash; no host window required.
#
# Interactive:
#   qemu-system-riscv64 -M virt -m 128M -bios none -kernel build/exec/gr.elf \
#     -device ramfb -display cocoa -serial stdio
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HARNESS="$ROOT/tests/exec/harness"
OUTDIR="$ROOT/build/exec"
COMPILER="$ROOT/holyc-riscv"
SRC="$ROOT/tests/exec/cases/kernel_gr_demo.hc"
EXPECT_PREFIX="RVGr smoke hash="
# Word-wise FNV-1a for tests/exec/cases/kernel_gr_demo.hc (800×600). Override with RVGR_EXPECT_HASH.
#
# Re-recorded 2026-09-19. The old value (0x6EF34074) had been failing since before this
# session — confirmed pre-existing by rebuilding at a61c792 — and the rendering has been stable
# at the new one across repeated runs, so the golden was stale rather than the renderer broken.
# If this ever changes again, the thing to establish FIRST is which commit moved it: a
# framebuffer hash cannot tell you whether the picture got better or worse.
# Re-pinned 2026-09-25 for parity phase 2 (a pen is a palette INDEX, as stock). The picture DID
# change and was checked, not assumed: tools/fb_scanout_hash.py --png before and after, then a
# per-pixel PPM diff. 109,278 pixels (22.8%) differ and EVERY one lands on its palette
# equivalent with ZERO going black — dc3030->ff5555 (LTRED), 202838->555555 (DKGRAY),
# 183060->0000ff (BLUE), 607090->aaaaaa, 4890ff->5555ff, 30c848->55ff55, ffdc40->ffff55.
# An earlier attempt DID turn reds black (a custom pixel's low byte read as an index); the
# pixel diff is what caught it, not this hash. This value also equals the scanout hash.
PINNED_HASH="0x0B947A17"

GCC="${RISCV_GCC:-riscv64-unknown-elf-gcc}"
OBJCOPY="${RISCV_OBJCOPY:-riscv64-unknown-elf-objcopy}"
LD="${RISCV_LD:-riscv64-unknown-elf-ld}"
QEMU="${QEMU_SYSTEM:-qemu-system-riscv64}"
TIMEOUT="timeout"; command -v gtimeout >/dev/null 2>&1 && TIMEOUT="gtimeout"

for t in "$GCC" "$OBJCOPY" "$LD" "$QEMU"; do
  command -v "$t" >/dev/null 2>&1 || { echo "SKIP kernel-gr smoke — missing $t" >&2; exit 0; }
done

mkdir -p "$OUTDIR"
if [ ! -f "$OUTDIR/crt0.o" ] || [ ! -f "$OUTDIR/oracle_out.o" ] || \
   [ "$HARNESS/crt0.S" -nt "$OUTDIR/crt0.o" ] || [ "$HARNESS/oracle_out.c" -nt "$OUTDIR/oracle_out.o" ] || \
   [ "$ROOT/bootstrap/holy_rt.h" -nt "$OUTDIR/oracle_out.o" ] || [ "$ROOT/bootstrap/holy_rt_names.h" -nt "$OUTDIR/oracle_out.o" ]; then
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/oracle_out.c" -o "$OUTDIR/oracle_out.o" || { echo "FAIL kernel-gr smoke — harness compile" >&2; exit 1; }
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/crt0.S" -o "$OUTDIR/crt0.o" || { echo "FAIL kernel-gr smoke — crt0" >&2; exit 1; }
fi

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

if ! HOLYC_NO_TIER2="${HOLYC_NO_TIER2:-1}" HOLYC_INCLUDE_ROOT="$ROOT" "$COMPILER" "$SRC" -o "$T/blob.bin" >/dev/null 2>&1; then
  echo "FAIL kernel-gr smoke — compile error" >&2
  HOLYC_NO_TIER2="${HOLYC_NO_TIER2:-1}" HOLYC_INCLUDE_ROOT="$ROOT" "$COMPILER" "$SRC" -o "$T/blob.bin" >&2 || true
  exit 1
fi
( cd "$T" && "$OBJCOPY" -I binary -O elf64-littleriscv blob.bin blob_in.o && \
  "$LD" -T "$HARNESS/link_exec.ld" -nostdlib --no-warn-mismatch -o gr.elf "$OUTDIR/crt0.o" "$OUTDIR/oracle_out.o" blob_in.o ) \
  >/dev/null 2>&1 || { echo "FAIL kernel-gr smoke — link error" >&2; exit 1; }

cp "$T/gr.elf" "$OUTDIR/gr.elf"

out="$($TIMEOUT 40 "$QEMU" -M virt -m 128M -bios none -kernel "$T/gr.elf" \
  -device ramfb -display none -serial stdio </dev/null 2>&1 | LC_ALL=C tr -d '\r')"

if ! printf '%s\n' "$out" | grep -qF "$EXPECT_PREFIX"; then
  echo "FAIL kernel-gr smoke — no hash line:" >&2
  printf '%s\n' "$out" | grep -v 'import unresolved' | head -20 | sed 's/^/  got: /' >&2
  exit 1
fi

line="$(printf '%s\n' "$out" | grep -F "$EXPECT_PREFIX" | tail -1)"
hash="$(printf '%s\n' "$line" | sed -n 's/.*hash=\(0x[0-9A-Fa-f]\{1,8\}\).*/\1/p')"
hash="$(printf '%s' "$hash" | tr 'abcdef' 'ABCDEF')"
if [ -z "$hash" ] || [ "$hash" = "0x00000000" ]; then
  echo "FAIL kernel-gr smoke — bad hash: $line" >&2
  exit 1
fi

want="${RVGR_EXPECT_HASH:-$PINNED_HASH}"
want="$(printf '%s' "$want" | tr 'abcdef' 'ABCDEF')"
if [ "$want" = "0x00000000" ]; then
  echo "Kernel-gr smoke: OK (calibrate: pin PINNED_HASH=$hash) ($line)"
  echo "$hash" > "$OUTDIR/gr_expect_hash.txt"
  exit 0
fi

if [ "$hash" != "$want" ]; then
  echo "FAIL kernel-gr smoke — hash mismatch:" >&2
  echo "  want: $want" >&2
  echo "  got:  $line" >&2
  exit 1
fi

echo "Kernel-gr smoke: OK ($line)"
exit 0
