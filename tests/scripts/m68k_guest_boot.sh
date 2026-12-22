#!/bin/bash
# m68k_guest_boot.sh: the m68k guest compiles its own kernel, and a fresh QEMU boots the BIN it wrote.
#
#  1. The guest (tests/m68k/kernel/kernel_guest_cmp.hc, host-built) runs Cmp("A:/Kernel/Kernel_m68k")
#     over a RedSea disk of the tracked Kernel/Compiler/Adam sources. It must finish with errs=0 and
#     write A:/Kernel/Kernel_m68k.BIN.Z.
#  2. The host reads that file off the disk (tests/kernel/redsea_img.py), expands it
#     (tools/arc_expand.py) and links it at the harness's fixed address (tools/m68k_link_bin.py):
#     the module's own relocations and its imports of its own exports, nothing else. Names the
#     kernel cannot supply (the compiler's and Adam's) are bound to an `illegal` word.
#  3. A fresh QEMU runs those bytes: KernelEntry (Kernel/Arch/m68k/ArchBoot.HC) must print the same
#     lines as the HOST-built kernel's KernelEntry (tests/m68k/kernel/kernel_entry.hc), the twin.
#  4. Red control: the same BIN linked with M68BsI2F (KernelEntryCheck's `f = n`) bound to the stop
#     must print the kernel's own TRAP line and no KernelEntry line -- so the green run did use the
#     module's own helper. Not M68BsDivMod: the trap message's number formatting divides through
#     it, so the handler faulted again and QEMU died with its register dump instead.
#
# Usage: m68k_guest_boot.sh [--bin BIN.Z]   (--bin skips steps 1's compile and boots a kept BIN)
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OUT="$ROOT/build/m68k-guest-boot"
H="$ROOT/tests/m68k/harness"
NAME=m68k-guest-boot
BIN_Z=""
[ "${1:-}" = "--bin" ] && BIN_Z="$2"
fail() { echo "$NAME: FAIL $*" >&2; exit 1; }
mkdir -p "$OUT"

# elf UNIT DIR: host-compile a unit into DIR/kernel.elf with the exec harness.
elf() {
  mkdir -p "$2"
  m68k-elf-gcc -ffreestanding -nostdlib -c "$H/exec_m68k.S" -o "$2/h.o" || return 1
  (cd "$ROOT" && HOLYC_QUIET=1 HOLYC_INCLUDE_ROOT="$ROOT" ./holyc-riscv "$1" --target m68k -o "$2/blob.bin") \
    > "$2/compile.log" 2>&1 || { grep -ai error "$2/compile.log" | head -5 >&2; return 1; }
  blob "$2"
}
# blob DIR: DIR/blob.bin -> DIR/kernel.elf
blob() {
  (cd "$1" && m68k-elf-objcopy -I binary -O elf32-m68k blob.bin blob_in.o \
    && m68k-elf-ld -T "$H/link_exec_m68k.ld" -nostdlib -o kernel.elf h.o blob_in.o 2>/dev/null)
}
# boot ELF LOG CAP [DISK]: run until ORACLE, a trap, CAP seconds, or 300 s of silence.
boot() {
  local d=() p t0 last=-1 q n
  [ -n "${4:-}" ] && d=(-drive "file=$4,if=none,format=raw,id=d0" -device virtio-blk-device,drive=d0)
  qemu-system-m68k -M virt -cpu m68040 -m 512M -nographic -kernel "$1" ${d[@]+"${d[@]}"} </dev/null > "$2.raw" 2>&1 &
  p=$!; t0=$SECONDS; q=$SECONDS
  while kill -0 $p 2>/dev/null; do
    LC_ALL=C tail -c 3000 "$2.raw" | LC_ALL=C grep -aq '^ORACLE \|TRAP halted\|TRAP vec\|^KTRAP ' && break
    n=$(stat -f %z "$2.raw" 2>/dev/null || stat -c %s "$2.raw"); [ "$n" != "$last" ] && { last=$n; q=$SECONDS; }
    [ $((SECONDS - q)) -gt 300 ] || [ $((SECONDS - t0)) -gt "$3" ] && break
    sleep 1
  done
  kill $p 2>/dev/null; wait $p 2>/dev/null
  LC_ALL=C sed $'s/\x1b\\[[0-9;?]*[A-Za-z]//g' "$2.raw" | LC_ALL=C tr -d '\r' > "$2"
}
# lines LOG: what the twin and the guest-written kernel must agree on.
lines() { LC_ALL=C grep -aE '^(TempleOS/m68k: |KernelEntry: |ORACLE )' "$1"; }

if [ -z "$BIN_Z" ]; then
  elf tests/m68k/kernel/kernel_guest_cmp.hc "$OUT/cmp" || fail "the guest-compile unit did not build"
  (cd "$ROOT" && { git ls-files Kernel Compiler Adam; git ls-files -o --exclude-standard Kernel Compiler Adam; } \
    | LC_ALL=C grep -aiE '\.(HC|HH|PRJ|IN)(\.Z)?$' | sort -u | awk '{print $0"="$0}' > "$OUT/src.lst")
  rm -f "$OUT/disk.img"
  (cd "$ROOT" && tr '\n' '\0' < "$OUT/src.lst" | xargs -0 python3 -I tools/mk_redsea_seed_img.py "$OUT/disk.img" --sects 65536) \
    > "$OUT/mkdisk.log" 2>&1 || fail "the source disk was not made ($OUT/mkdisk.log)"
  boot "$OUT/cmp/kernel.elf" "$OUT/cmp.log" 2400 "$OUT/disk.img"
  LC_ALL=C grep -aq '^GCMP DONE errs=0$' "$OUT/cmp.log" \
    || fail "the guest compile did not finish with errs=0: $(LC_ALL=C grep -aE '^GCMP|^Errs|TRAP' "$OUT/cmp.log" | tail -3 | tr '\n' ' ') ($OUT/cmp.log)"
  BIN_Z="$OUT/Kernel_m68k.BIN.Z"
  python3 -I - "$ROOT/tests/kernel/redsea_img.py" "$OUT/disk.img" "$BIN_Z" <<'EOF' || fail "no Kernel_m68k.BIN.Z on the disk"
import importlib.util, sys
sp = importlib.util.spec_from_file_location("r", sys.argv[1]); m = importlib.util.module_from_spec(sp)
sp.loader.exec_module(m); m.SECTS = 65536
files = m.read(open(sys.argv[2], "rb").read())[0]
k = [k for k in files if k.endswith("Kernel/Kernel_m68k.BIN.Z")]
if len(k) != 1: sys.exit("found %s" % k)
open(sys.argv[3], "wb").write(files[k[0]][0])
EOF
fi

python3 -I "$ROOT/tools/arc_expand.py" "$BIN_Z" "$OUT/Kernel_m68k.BIN" > /dev/null || fail "the BIN did not expand"
mkdir -p "$OUT/guest" "$OUT/red" "$OUT/twin"
python3 -I "$ROOT/tools/m68k_link_bin.py" "$OUT/Kernel_m68k.BIN" "$OUT/guest/blob.bin" > "$OUT/link.log" || fail "link ($OUT/link.log)"
python3 -I "$ROOT/tools/m68k_link_bin.py" "$OUT/Kernel_m68k.BIN" "$OUT/red/blob.bin" --break M68BsI2F > /dev/null || fail "red link"
for d in guest red; do
  m68k-elf-gcc -ffreestanding -nostdlib -c "$H/exec_m68k.S" -o "$OUT/$d/h.o" && blob "$OUT/$d" || fail "harness link ($d)"
done
elf tests/m68k/kernel/kernel_entry.hc "$OUT/twin" || fail "the twin did not build"

boot "$OUT/twin/kernel.elf" "$OUT/twin.log" 300
boot "$OUT/guest/kernel.elf" "$OUT/guest.log" 300
boot "$OUT/red/kernel.elf" "$OUT/red.log" 300

want="$(lines "$OUT/twin.log")"
[ "$(echo "$want" | wc -l)" -eq 3 ] && echo "$want" | grep -q '^KernelEntry: 11111 ' \
  || fail "the host-built twin is not green: $(echo "$want" | tr '\n' ' ') ($OUT/twin.log)"
got="$(lines "$OUT/guest.log")"
[ "$got" = "$want" ] || { echo "$NAME: FAIL the guest-written kernel's lines differ from the twin's (< twin, > guest):" >&2
  diff <(echo "$want") <(echo "$got") | grep '^[<>]' >&2; tail -5 "$OUT/guest.log" >&2; exit 1; }
LC_ALL=C grep -aq '^KernelEntry: ' "$OUT/red.log" && fail "red control: printed a KernelEntry line with M68BsI2F unbound ($OUT/red.log)"
# The stop word traps and the kernel's own handler (RVTrapInit has replaced the harness's table)
# reports it. A QEMU register dump means the handler itself faulted: that is red too.
LC_ALL=C grep -aqE '^MMUSR .*fault at' "$OUT/red.log" && fail "red control: the trap handler faulted (QEMU dump) with M68BsI2F unbound ($OUT/red.log)"
LC_ALL=C grep -aqE 'KTRAP|TRAP vec|TRAP halted' "$OUT/red.log" || fail "red control: no TRAP line with M68BsI2F unbound ($OUT/red.log)"

echo "$NAME: PASS -- the BIN the m68k guest wrote boots: $(sed -n 1p "$OUT/link.log" | sed 's/^m68k_link_bin: //')"
echo "  $(echo "$got" | sed -n 2p); twin agrees; red control (M68BsI2F unbound) traps cleanly"
