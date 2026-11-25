#!/bin/bash
# arm64-kernel-smoke: K2 of the per-arm self-hosted REPL ladder (docs/SELF_HOST_PER_ISA.md 5.3).
# Kernel/Kernel_arm64.PRJ (the neutral core, the PL011 and generic-timer BSP, KBootRV) is compiled
# with --target arm64 and booted on qemu-system-aarch64 -M virt. The boot is the exec harness's
# (MMU on, then main). tests/arm64/kernel_boot.hc then brings the kernel up and checks the
# timer, heap, StrPrint and a hash table from HolyC.
#
# PASS needs ALL of:
#   * the banner line, which only HolyC's own console path (Print -> KeyDev -> Drv/Pl011.HC)
#     can print;
#   * HolyC's "K2: fails=0";
#   * the harness's "ORACLE 0000000000004b32" (main returned K2_PASS);
#   * no TRAP.
#
# CONTROL: tests/arm64/kernel_boot_control.hc is the same unit with the PL011 data register moved
# to one that transmits nothing. The harness still prints ORACLE 4b32 from assembly, so the
# control must go red, and red ONLY for a missing banner. A control that goes red for another
# reason (a compile error, a trap, no ORACLE) fails this gate.
#
# A missing toolchain or QEMU is a FAILURE, never a skip.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/build/arm64-kernel"
PFX="${A64PREFIX:-aarch64-elf-}"
QEMU="${QEMU_SYSTEM_ARM64:-qemu-system-aarch64}"
BANNER='TempleOS/AArch64: HolyC kernel up on arm64-virt, console is the PL011'
make -C "$ROOT" -s holyc-riscv >/dev/null || { echo "arm64-kernel-smoke: compiler build FAILED" >&2; exit 1; }
for t in "${PFX}gcc" "${PFX}objcopy" "${PFX}ld" "$QEMU"; do
  command -v "$t" >/dev/null || { echo "arm64-kernel-smoke: FAIL -- $t not found (a missing tool is not a skip)" >&2; exit 1; }
done
rm -rf "$OUT" && mkdir -p "$OUT" || exit 1
"${PFX}gcc" -ffreestanding -nostdlib -c "$ROOT/tests/arm64/harness/exec_arm64.S" -o "$OUT/exec_arm64.o" \
  || { echo "arm64-kernel-smoke: harness build FAILED" >&2; exit 1; }

# boot <name> <unit>: compile, link, run; the serial log lands in $OUT/<name>.log.
boot() {
  local n="$1" u="$2" d="$OUT/$1"
  mkdir -p "$d"
  ( cd "$ROOT" && HOLYC_QUIET=1 HOLYC_INCLUDE_ROOT="$ROOT" ./holyc-riscv "$u" --target arm64 \
      -o "$d/blob.bin" ) >"$d/compile.log" 2>&1 || { echo "COMPILE FAILED" >"$OUT/$n.log"; return 1; }
  ( cd "$d" && "${PFX}objcopy" -I binary -O elf64-littleaarch64 blob.bin blob_in.o \
      && "${PFX}ld" -T "$ROOT/tests/arm64/harness/link_exec_arm64.ld" -nostdlib --no-warn-mismatch \
           -o kernel.elf "$OUT/exec_arm64.o" blob_in.o ) >"$d/link.log" 2>&1 \
    || { echo "LINK FAILED" >"$OUT/$n.log"; return 1; }
  # The harness halts after ORACLE or TRAP; QEMU is stopped by the timeout, so the exit code
  # says nothing and only the log is read.
  perl -e 'alarm shift; exec @ARGV' 30 "$QEMU" -M virt -cpu cortex-a57 -m 512M -nographic \
    -kernel "$d/kernel.elf" </dev/null >"$OUT/$n.log" 2>&1 &
  local p=$! _
  for _ in $(seq 1 120); do
    LC_ALL=C grep -aq 'ORACLE \|TRAP halted' "$OUT/$n.log" && break
    sleep 0.25
  done
  kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
  return 0
}

# verdict <log>: prints the first missing property, or nothing if all hold.
verdict() {
  local l="$1"
  LC_ALL=C grep -aq '^COMPILE FAILED\|^LINK FAILED' "$l" && { head -1 "$l"; return; }
  LC_ALL=C grep -aq '^TRAP ' "$l" && { echo "TRAP: $(LC_ALL=C grep -a '^TRAP ' "$l" | head -1)"; return; }
  LC_ALL=C grep -aq '^ORACLE 0000000000004b32' "$l" || { echo "no ORACLE 4b32 (main did not return K2_PASS)"; return; }
  LC_ALL=C grep -aqF "$BANNER" "$l" || { echo "banner missing"; return; }
  LC_ALL=C grep -aq '^K2: fails=0' "$l" || { echo "no 'K2: fails=0'"; return; }
}

rc=0
boot k2 tests/arm64/kernel_boot.hc
v="$(verdict "$OUT/k2.log")"
if [ -n "$v" ]; then
  echo "arm64-kernel-smoke: FAIL -- $v" >&2; sed 's/^/    /' "$OUT/k2.log" >&2
  [ -f "$OUT/k2/compile.log" ] && sed 's/^/    compile: /' "$OUT/k2/compile.log" | head -20 >&2
  rc=1
fi
boot control tests/arm64/kernel_boot_control.hc
cv="$(verdict "$OUT/control.log")"
if [ "$cv" != "banner missing" ]; then
  echo "arm64-kernel-smoke: CONTROL FAIL -- wanted red for 'banner missing', got '${cv:-a pass}'" >&2
  sed 's/^/    /' "$OUT/control.log" >&2
  rc=1
fi
if [ "$rc" = 0 ]; then
  echo "arm64-kernel-smoke: OK -- the HolyC kernel boots on qemu-system-aarch64 -M virt; its own PL011"
  echo "  console printed the banner, and timer, heap, StrPrint and hash checks passed (ORACLE 4b32);"
  echo "  the control (console moved off DR) went red for the banner alone"
fi
exit "$rc"
