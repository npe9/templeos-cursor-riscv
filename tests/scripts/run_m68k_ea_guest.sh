#!/bin/bash
# m68k-ea-guest: the GUEST m68k assembler (Compiler/AsmStk_m68k.HC), on the emulated 68040, gives
# the HOST's answer for every form tests/scripts/check_m68k_ea.py generates: the same bytes, or a
# refusal where the host refuses. m68k-ea-check holds the host to GNU as, so the two together hold
# the guest to it. PASS needs both counts equal to the rows file's.
# CONTROL: one byte of one row is changed; the run must report exactly that one difference. It
# uses the first 3000 rows and boots beside the sweep, so the whole gate is one sweep long.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/build/m68k-ea"; PFX="${M68K_PREFIX:-m68k-elf-}"; QEMU="${QEMU_SYSTEM_M68K:-qemu-system-m68k}"
die() { echo "m68k-ea-guest: FAIL -- $*" >&2; exit 1; }
for t in "${PFX}gcc" "${PFX}objcopy" "${PFX}ld" "$QEMU"; do
  command -v "$t" >/dev/null || die "$t not found (a missing tool is not a skip)"
done
rm -rf "$OUT" && mkdir -p "$OUT" || exit 1
python3 -I "$ROOT/tests/scripts/check_m68k_ea.py" --rows "$OUT/rows" || exit 1
( cd "$ROOT" && HOLYC_QUIET=1 HOLYC_INCLUDE_ROOT="$ROOT" ./holyc-riscv tests/m68k/kernel/kernel_ea_sweep.hc \
    --target m68k -o "$OUT/blob.bin" ) >"$OUT/compile.log" 2>&1 || { tail -5 "$OUT/compile.log" >&2; die "compile"; }
"${PFX}gcc" -ffreestanding -nostdlib -c "$ROOT/tests/m68k/harness/exec_m68k.S" -o "$OUT/harness.o" || die "harness"
( cd "$OUT" && "${PFX}objcopy" -I binary -O elf32-m68k blob.bin blob_in.o \
    && "${PFX}ld" -T "$ROOT/tests/m68k/harness/link_exec_m68k.ld" -nostdlib -o kernel.elf harness.o blob_in.o ) || die "link"
# run <name> <rows file>: the serial log is $OUT/<name>.log. The rows end in a NUL.
run() {
  { cat "$2"; printf '\0'; } >"$OUT/$1.bin"
  "$QEMU" -M virt -cpu m68040 -m 512M -nographic -kernel "$OUT/kernel.elf" \
    -device "loader,file=$OUT/$1.bin,addr=0x1C000000,force-raw=on" </dev/null >"$OUT/$1.log" 2>&1 &
  local p=$! _
  for _ in $(seq 1 1200); do
    LC_ALL=C grep -aq 'ORACLE \|TRAP halted\|^KTRAP ' "$OUT/$1.log" && break
    kill -0 "$p" 2>/dev/null || break
    sleep 0.25
  done
  kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
}
yes="$(grep -vc '^-|' "$OUT/rows")"; no="$(grep -c '^-|' "$OUT/rows")"
{ [ "$yes" -gt 0 ] && [ "$no" -gt 0 ]; } || die "the rows file has $yes accepted and $no refused forms"
awk -F'|' 'BEGIN{OFS="|"} !d && $1 != "-" {$1 = "ff" substr($1, 3); d = 1} {print} NR == 3000 {exit}' "$OUT/rows" >"$OUT/bad.rows"
cyes="$(grep -vc '^-|' "$OUT/bad.rows")"; cno="$(grep -c '^-|' "$OUT/bad.rows")"
run sweep "$OUT/rows" & ps=$!
run control "$OUT/bad.rows" & pc=$!
wait "$ps" "$pc"
if ! LC_ALL=C tr -d '\r' <"$OUT/sweep.log" | LC_ALL=C grep -aqx "EA sweep: equal=$yes refused=$no differ=0"; then
  LC_ALL=C tr -d '\r' <"$OUT/sweep.log" | LC_ALL=C grep -a 'ea DIFFER\|EA sweep\|TRAP' | head -45 >&2
  die "want 'EA sweep: equal=$yes refused=$no differ=0' ($OUT/sweep.log)"
fi
LC_ALL=C tr -d '\r' <"$OUT/control.log" | LC_ALL=C grep -aqx "EA sweep: equal=$((cyes - 1)) refused=$cno differ=1" \
  || die "CONTROL: one changed byte did not read as exactly one difference ($OUT/control.log)"
echo "m68k-ea-guest: OK -- on the 68040 the guest assembler gives the host's bytes for all $yes accepted forms and refuses the $no it refuses; one changed byte goes red"
