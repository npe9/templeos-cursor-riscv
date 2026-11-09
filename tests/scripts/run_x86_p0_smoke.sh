#!/bin/bash
# x86-64 P0: a UART hello whose 64-bit body was emitted by our own encoder.
#
# P0 is the first per-ISA phase in docs/MULTIARCH.md §4: boot far enough to put a marker on
# the console. What makes this more than a toolchain check is that the 64-bit payload bytes
# come from host/backend/x86/x86_enc.c (via tests/x86/p0_emit.c) rather than from
# x86_64-elf-gcc; the assembler builds only the multiboot + long-mode shim, because the
# encoder has no coverage for 32-bit mode (§3e).
#
# Machine is FROZEN at q35 per §7. x86's console is port I/O on COM1 0x3F8, not a MEM_UART.
set -euo pipefail
cd "$(dirname "$0")/.."/..
ROOT=$(pwd)
B=build/x86
mkdir -p "$B"

MARKER=${X86_P0_MARKER:-HOLYC-X86-64-P0-OK}

for t in x86_64-elf-gcc x86_64-elf-ld qemu-system-x86_64; do
  command -v "$t" >/dev/null 2>&1 || { echo "x86-p0-smoke: BLOCKER: $t not found (brew install x86_64-elf-gcc qemu)" >&2; exit 1; }
done

echo "== emitting the payload with our encoder =="
cc -std=c11 -Wall -Wextra -Werror -O1 -o "$B/p0_emit" \
   tests/x86/p0_emit.c host/backend/x86/x86_enc.c host/backend/x86/x86_asm.c \
   host/backend/relax.c
"$B/p0_emit" "$B/p0_payload.bin"

echo "== assembling the multiboot + long-mode shim =="
x86_64-elf-gcc -m32 -c tests/x86/harness/boot_x86_64.S -o "$B/boot.o" \
  "-DX86_P0_PAYLOAD=\"$ROOT/$B/p0_payload.bin\"" \
  "-DX86_P0_MARKER=\"$MARKER\""
x86_64-elf-ld -m elf_i386 -T tests/x86/harness/link_x86_64.ld "$B/boot.o" -o "$B/p0.elf"

# The multiboot header must be 4-byte aligned in the first 8 KiB of the FILE, or QEMU
# silently falls through to PXE instead of loading anything -- which looks like a hang.
python3 - "$B/p0.elf" <<'PY'
import struct, sys
d = open(sys.argv[1], "rb").read()
off = d.find(struct.pack("<I", 0x1BADB002))
if off < 0 or off >= 8192 or off % 4:
    sys.exit("x86-p0-smoke: FAIL: multiboot magic at offset %d (need <8192 and 4-aligned)" % off)
# The checksum matters as much as the magic, and gets no diagnostic from QEMU: a wrong one
# makes it fall through to PXE, which reads downstream as "the marker never appeared".
magic, flags, csum = struct.unpack_from("<III", d, off)
if (magic + flags + csum) & 0xFFFFFFFF:
    sys.exit("x86-p0-smoke: FAIL: multiboot checksum %#x does not zero "
             "magic+flags+checksum (got %#x)" % (csum, (magic + flags + csum) & 0xFFFFFFFF))
print("   multiboot header OK at file offset %d (flags %#x)" % (off, flags))
PY

echo "== booting qemu-system-x86_64 -M q35 =="
LOG=$B/p0.log
set +e
timeout 20 qemu-system-x86_64 -M q35 -kernel "$B/p0.elf" \
  -nographic -no-reboot -serial mon:stdio > "$LOG" 2>&1
set -e

if grep -q "$MARKER" "$LOG"; then
  echo "   serial carried: $MARKER"
else
  echo "x86-p0-smoke: FAIL: marker '$MARKER' not on serial. Last lines:" >&2
  tail -20 "$LOG" >&2
  exit 1
fi

# A marker is not enough on its own: a payload that never ran would also leave the BIOS
# banner, so assert the handoff happened too.
grep -q "Booting from ROM" "$LOG" || { echo "x86-p0-smoke: FAIL: no multiboot handoff" >&2; exit 1; }
echo "✓ x86-p0-smoke (payload $(wc -c < "$B/p0_payload.bin" | tr -d ' ') bytes from our encoder)"
