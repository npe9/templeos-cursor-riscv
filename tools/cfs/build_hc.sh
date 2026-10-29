#!/bin/bash
# tools/cfs/build_hc.sh -- the FAST INNER LOOP for the HOLYC half of the cFS differential.
#
# The mirror of build_ref.sh. Compile, link and RUN only the translated half, reusing the smoke's
# own variable block so the toolchain and the harness cannot drift from the real gate's.
# IT IS NOT A SUBSTITUTE FOR THE SMOKE: it proves the HolyC compiles and runs, never that the two
# halves agree. Pair it with build_ref.sh and diff the two transcripts yourself for a ~20 second
# loop instead of the smoke's four minutes.
#
# WHY IT EXISTS. build_ref.sh gave a fast loop for the C side only, so every question about the
# TRANSLATION's behaviour -- which is where the interesting bugs are -- cost a full smoke run.
# The first thing it was used for was an uninitialised HolyC global reading as poison, which took
# three four-minute runs to corner and would have taken three twenty-second ones.
#
#   tools/cfs/build_hc.sh [outdir] [source.hc]
set -e
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT=${1:-/tmp/hconly}
mkdir -p "$OUT"
cd "$ROOT"
# The smoke's prologue, run rather than guessed -- see build_ref.sh's note on why a line count is
# not used. The toolchain variables sit a few lines past the end of the INC block, so the slice
# runs to the SRC_HC assignment instead.
END=$(awk '/^TIMEOUT=/{print NR; exit}' tests/scripts/run_cfs_xlat_smoke.sh)
head -"$END" tests/scripts/run_cfs_xlat_smoke.sh \
  | sed "s|^SCRIPT_DIR=.*|SCRIPT_DIR=\"$ROOT/tests/scripts\"|" > "$OUT/vars.sh"
{ echo "printf '%s' \"\$HARNESS\"  > $OUT/harness"
  echo "printf '%s' \"\$OUTDIR\"   > $OUT/outdir"
  echo "printf '%s' \"\$COMPILER\" > $OUT/compiler"
  echo "printf '%s' \"\$GCC\"      > $OUT/gcc"
  echo "printf '%s' \"\$OBJCOPY\"  > $OUT/objcopy"
  echo "printf '%s' \"\$LD\"       > $OUT/ld"
  echo "printf '%s' \"\$QEMU\"     > $OUT/qemu"
  echo "printf '%s' \"\$TIMEOUT\"  > $OUT/timeout"; } >> "$OUT/vars.sh"
bash "$OUT/vars.sh" >/dev/null
HARNESS=$(cat "$OUT/harness"); OUTDIR=$(cat "$OUT/outdir"); COMPILER=$(cat "$OUT/compiler")
GCC=$(cat "$OUT/gcc"); OBJCOPY=$(cat "$OUT/objcopy"); LD=$(cat "$OUT/ld")
QEMU=$(cat "$OUT/qemu"); TIMEOUT=$(cat "$OUT/timeout")
SRC_HC=${2:-$ROOT/tests/exec/cases/cfs_xlat_ccsdspri.hc}

mkdir -p "$OUTDIR"
if [ ! -f "$OUTDIR/crt0.o" ] || [ ! -f "$OUTDIR/oracle_out.o" ]; then
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/oracle_out.c" -o "$OUTDIR/oracle_out.o"
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/crt0.S" -o "$OUTDIR/crt0.o"
fi
HOLYC_INCLUDE_ROOT="$ROOT" "$COMPILER" "$SRC_HC" -o "$OUT/blob.bin"
( cd "$OUT" && "$OBJCOPY" -I binary -O elf64-littleriscv blob.bin blob_in.o && \
  "$LD" -T "$HARNESS/link_exec.ld" -nostdlib --no-warn-mismatch -o k.elf \
    "$OUTDIR/crt0.o" "$OUTDIR/oracle_out.o" blob_in.o ) >/dev/null
$TIMEOUT 60 "$QEMU" -M virt -m 256M -bios none -kernel "$OUT/k.elf" -nographic </dev/null 2>&1 \
  | tr -d '\r' | grep -vE '^ORACLE|terminating on signal' > "$OUT/hc.txt"
echo "hc lines: $(wc -l < "$OUT/hc.txt")"
