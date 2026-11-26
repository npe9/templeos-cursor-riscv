#!/bin/bash
# arm64-kernel-smoke: K2 and K3 of the per-arm self-hosted REPL ladder (docs/SELF_HOST_PER_ISA.md 5.3).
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
# K3: tests/arm64/kernel_k3.hc runs on the image's OWN runtime -- the exception vector and fault
# recovery (Kernel/Arch/arm64/ArchTrap.HC), the context switches (ArchTask.HC), Yield and the
# jiffy clock (Kernel/KRtPort.HC). PASS needs "K3: fails=0", ORACLE 4b33, no TRAP and no KTRAP.
# Its CONTROL (kernel_k3_control.hc) leaves the first fault unarmed, and must go red with
# exactly "KTRAP vec=4": the kernel's vector caught a synchronous fault and did not recover it.
# The harness's own vector prints "TRAP", so that verdict also proves the vector is the image's.
#
# K4: tests/arm64/kernel_k4.hc links the guest compiler's front end (Compiler/CompilerFront.PRJ),
# runs CInit, parses `1+2*3<<2;` and runs OptPass012-6 on a 1 MiB stack of its own. PASS needs
# "K4: fails=0" (the passes folded it to HolyC's 25, the stack's guard 4 KiB is untouched),
# ORACLE 4b34, and its `parsed:` / `passes:` lines EQUAL to tests/arm64/kernel_k4_ic.txt, the
# lines the rv64 twin (kernel_k4_rv64.hc, the product REPL's compiler) prints. Its CONTROL skips
# the passes and must go red for the missing ORACLE alone. `--record-k4` rebuilds the golden from
# the rv64 twin; that needs the riscv64 toolchain and build/exec's harness objects.
#
# A missing toolchain or QEMU is a FAILURE, never a skip.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/build/arm64-kernel"
PFX="${A64PREFIX:-aarch64-elf-}"
QEMU="${QEMU_SYSTEM_ARM64:-qemu-system-aarch64}"
BANNER='TempleOS/AArch64: HolyC kernel up on arm64-virt, console is the PL011'
make -C "$ROOT" -s holyc-riscv >/dev/null || { echo "arm64-kernel-smoke: compiler build FAILED" >&2; exit 1; }
K4IC="$ROOT/tests/arm64/kernel_k4_ic.txt"
k4lines() { LC_ALL=C tr -d '\r' <"$1" | LC_ALL=C grep -a '^parsed:\|^passes:'; }
if [ "${1:-}" = "--record-k4" ]; then
  # The golden comes from the rv64 image, never from the arm64 run it judges.
  R="$ROOT/build/arm64-kernel-k4rv"; RV="${RISCV_PREFIX:-riscv64-unknown-elf-}"
  rm -rf "$R" && mkdir -p "$R" || exit 1
  [ -f "$ROOT/build/exec/crt0.o" ] && [ -f "$ROOT/build/exec/oracle_out.o" ] \
    || { echo "record-k4: build/exec/{crt0,oracle_out}.o missing (run make kernel-exepubs-smoke)" >&2; exit 1; }
  ( cd "$ROOT" && HOLYC_QUIET=1 HOLYC_INCLUDE_ROOT="$ROOT" ./holyc-riscv tests/arm64/kernel_k4_rv64.hc \
      -o "$R/blob.bin" ) >"$R/compile.log" 2>&1 || { echo "record-k4: rv64 compile FAILED" >&2; exit 1; }
  ( cd "$R" && "${RV}objcopy" -I binary -O elf64-littleriscv \
      --rename-section .data=.data,alloc,load,code,contents,readonly blob.bin blob_in.o \
      && "${RV}ld" -T "$ROOT/tests/exec/harness/link_exepubs.ld" -nostdlib --no-warn-mismatch \
           -o kp.elf "$ROOT/build/exec/crt0.o" "$ROOT/build/exec/oracle_out.o" blob_in.o ) \
    >"$R/link.log" 2>&1 || { echo "record-k4: rv64 link FAILED" >&2; exit 1; }
  qemu-system-riscv64 -M virt -m 128M -bios none -kernel "$R/kp.elf" -nographic </dev/null >"$R/log" 2>&1 &
  p=$!
  for _ in $(seq 1 240); do LC_ALL=C grep -aq 'ORACLE \|TRAP' "$R/log" && break; sleep 0.25; done
  kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
  LC_ALL=C grep -aq '^K4rv64: fails=0' "$R/log" || { echo "record-k4: the rv64 twin did not pass:" >&2; tail -5 "$R/log" >&2; exit 1; }
  { echo "# The K4 front-end walk's lines from the rv64 twin (tests/arm64/kernel_k4_rv64.hc), recorded by"
    echo "# tests/scripts/run_arm64_kernel_smoke.sh --record-k4. The arm64 run must print exactly these."
    k4lines "$R/log"; } >"$K4IC"
  echo "record-k4: wrote $K4IC"; sed 's/^/  /' "$K4IC"; exit 0
fi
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
    LC_ALL=C grep -aq 'ORACLE \|TRAP halted\|^KTRAP ' "$OUT/$n.log" && break
    sleep 0.25
  done
  kill "$p" 2>/dev/null; wait "$p" 2>/dev/null
  return 0
}

# verdict <log> <rung> <oracle>: prints the first missing property, or nothing if all hold.
verdict() {
  local l="$1" k="$2" o="$3"
  LC_ALL=C grep -aq '^COMPILE FAILED\|^LINK FAILED' "$l" && { head -1 "$l"; return; }
  LC_ALL=C grep -aq '^TRAP ' "$l" && { echo "TRAP: $(LC_ALL=C grep -a '^TRAP ' "$l" | head -1)"; return; }
  LC_ALL=C grep -aq '^KTRAP ' "$l" && { LC_ALL=C grep -a '^KTRAP ' "$l" | head -1 | cut -d' ' -f1-2; return; }
  LC_ALL=C grep -aq "^ORACLE 000000000000$o" "$l" || { echo "no ORACLE $o (main did not return ${k}_PASS)"; return; }
  LC_ALL=C grep -aqF "$BANNER" "$l" || { echo "banner missing"; return; }
  LC_ALL=C grep -aq "^$k: fails=0" "$l" || { echo "no '$k: fails=0'"; return; }
}

# check <name> <unit> <rung> <oracle> <wanted verdict, empty for a pass>
check() {
  local v
  boot "$1" "$2"
  v="$(verdict "$OUT/$1.log" "$3" "$4")"
  [ "$v" = "$5" ] && return 0
  if [ -z "$5" ]; then echo "arm64-kernel-smoke: FAIL $1 -- $v" >&2
  else echo "arm64-kernel-smoke: CONTROL FAIL $1 -- wanted red for '$5', got '${v:-a pass}'" >&2; fi
  sed 's/^/    /' "$OUT/$1.log" >&2
  [ -f "$OUT/$1/compile.log" ] && sed 's/^/    compile: /' "$OUT/$1/compile.log" | head -20 >&2
  return 1
}

rc=0
check k2 tests/arm64/kernel_boot.hc K2 4b32 "" || rc=1
check control tests/arm64/kernel_boot_control.hc K2 4b32 "banner missing" || rc=1
check k3 tests/arm64/kernel_k3.hc K3 4b33 "" || rc=1
check k3control tests/arm64/kernel_k3_control.hc K3 4b33 "KTRAP vec=4" || rc=1
check k4 tests/arm64/kernel_k4.hc K4 4b34 "" || rc=1
check k4control tests/arm64/kernel_k4_control.hc K4 4b34 "no ORACLE 4b34 (main did not return K4_PASS)" || rc=1
# K4's IC lines must equal the rv64 twin's: the same front end, two ISAs, one answer.
if [ "$(k4lines "$OUT/k4.log")" != "$(LC_ALL=C grep -v '^#' "$K4IC")" ]; then
  echo "arm64-kernel-smoke: FAIL k4 IC lines differ from the rv64 golden $K4IC:" >&2
  diff <(LC_ALL=C grep -v '^#' "$K4IC") <(k4lines "$OUT/k4.log") | sed 's/^/    /' >&2
  rc=1
fi

# pin <name>: the image's import trailer must equal tests/arm64/kernel_<name>_imports.txt, in both
# directions. A boot proves only the names it CALLS; this catches the rest.
pin() {
  local f="$ROOT/tests/arm64/kernel_$1_imports.txt" got want
  [ -f "$OUT/$1/blob.bin" ] || { echo "arm64-kernel-smoke: FAIL $1 left no blob.bin to read imports from" >&2; return 1; }
  got="$(python3 -I "$ROOT/tools/blob_imports.py" "$OUT/$1/blob.bin" | tr ' ' '\n' | sed '/^$/d' | sort -u)"
  want="$(LC_ALL=C grep -v '^#' "$f" | sed '/^$/d' | sort -u)"
  [ "$got" = "$want" ] && return 0
  echo "arm64-kernel-smoke: FAIL $1 imports differ from $f (< pinned, > image):" >&2
  diff <(echo "$want") <(echo "$got") | LC_ALL=C grep '^[<>]' | sed 's/^/    /' >&2
  return 1
}
pin k3 || rc=1
pin k4 || rc=1
if [ "$rc" = 0 ]; then
  echo "arm64-kernel-smoke: OK -- the HolyC kernel boots on qemu-system-aarch64 -M virt; its own PL011"
  echo "  console printed the banner, and timer, heap, StrPrint and hash checks passed (ORACLE 4b32);"
  echo "  the control (console moved off DR) went red for the banner alone"
  echo "  K3: the image's own vector recovered brk and a translation fault, jiffies tick, RVTaskSwitch"
  echo "  and the kernel Yield switch tasks, throw/catch lands (ORACLE 4b33); its control (first fault"
  echo "  unarmed) went red for KTRAP vec=4 from that vector; its imports equal the pin"
  echo "  K4: the guest front end parsed and folded 1+2*3<<2 to 25 on its own stack, IC for IC as on"
  echo "  rv64 (ORACLE 4b34); its control (passes skipped) went red for the ORACLE alone; both"
  echo "  K3 and K4 import lists equal their pins"
fi
exit "$rc"
