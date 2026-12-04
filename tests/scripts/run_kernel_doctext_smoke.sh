#!/bin/bash
# DolDoc-to-text renderer smoke (plan D-3): Kernel/RVDocText.HC walks a document's ENTRY STREAM
# and emits ANSI directly — no WinMgr cell grid in the path — while the window manager is left
# with only the rectangle (tiling).
#
# The assertions are the bandwidth properties the design rests on, same as the grid presenter's:
# an idle re-render must cost EXACTLY zero bytes, and appending one line must cost strictly less
# than the first full paint. Without them the renderer silently decays to full repaints and
# nobody notices until a real 115200 serial line.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HARNESS="$ROOT/tests/exec/harness"
OUTDIR="$ROOT/build/exec"
COMPILER="$ROOT/holyc-riscv"
SRC="$ROOT/tests/exec/cases/kernel_doctext_demo.hc"

GCC="${RISCV_GCC:-riscv64-unknown-elf-gcc}"
OBJCOPY="${RISCV_OBJCOPY:-riscv64-unknown-elf-objcopy}"
LD="${RISCV_LD:-riscv64-unknown-elf-ld}"
QEMU="${QEMU_SYSTEM:-qemu-system-riscv64}"
TIMEOUT="timeout"; command -v gtimeout >/dev/null 2>&1 && TIMEOUT="gtimeout"

for t in "$GCC" "$OBJCOPY" "$LD" "$QEMU"; do
  command -v "$t" >/dev/null 2>&1 || { echo "SKIP kernel-doctext smoke — missing $t" >&2; exit 0; }
done

mkdir -p "$OUTDIR"
if [ ! -f "$OUTDIR/crt0.o" ] || [ ! -f "$OUTDIR/oracle_out.o" ] || \
   [ "$HARNESS/crt0.S" -nt "$OUTDIR/crt0.o" ] || [ "$HARNESS/oracle_out.c" -nt "$OUTDIR/oracle_out.o" ] || \
   [ "$ROOT/bootstrap/holy_rt.h" -nt "$OUTDIR/oracle_out.o" ] || [ "$ROOT/bootstrap/holy_rt_names.h" -nt "$OUTDIR/oracle_out.o" ]; then
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/oracle_out.c" -o "$OUTDIR/oracle_out.o" || { echo "FAIL kernel-doctext smoke — harness compile" >&2; exit 1; }
  "$GCC" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -O2 -g -nostdlib -ffreestanding -fno-builtin \
    -c "$HARNESS/crt0.S" -o "$OUTDIR/crt0.o" || { echo "FAIL kernel-doctext smoke — crt0" >&2; exit 1; }
fi

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

if ! HOLYC_INCLUDE_ROOT="$ROOT" "$COMPILER" "$SRC" -o "$T/blob.bin" >/dev/null 2>&1; then
  echo "FAIL kernel-doctext smoke — compile error" >&2
  HOLYC_INCLUDE_ROOT="$ROOT" HOLYC_ALL_ERRORS=1 "$COMPILER" "$SRC" -o /dev/null 2>&1 | tail -20 >&2
  exit 1
fi
( cd "$T" && "$OBJCOPY" -I binary -O elf64-littleriscv blob.bin blob_in.o && \
  "$LD" -T "$HARNESS/link_exec.ld" -nostdlib --no-warn-mismatch -o vt.elf "$OUTDIR/crt0.o" "$OUTDIR/oracle_out.o" blob_in.o ) \
  >/dev/null 2>&1 || { echo "FAIL kernel-doctext smoke — link error" >&2; exit 1; }

cp "$T/vt.elf" "$OUTDIR/vt.elf"

out="$($TIMEOUT 60 "$QEMU" -M virt -m 128M -bios none -kernel "$T/vt.elf" -nographic </dev/null 2>&1 | LC_ALL=C tr -d '\r')"
clean="$(printf '%s\n' "$out" | grep -v 'import unresolved')"

# Reconstruct the terminal from the escape stream: the renderer only sends CHANGED cells, so
# pane text is not contiguous in the byte stream and grepping raw output fails on correct
# behaviour. (Same replay the asm-repl smoke uses.)
screen() {
  printf '%s' "$clean" | python3 -c '
import sys
# binary + replace: a boot line can carry a non-UTF-8 byte, and sys.stdin.read() would raise
# UnicodeDecodeError — which silently produced an EMPTY screen and failed every assertion.
d = sys.stdin.buffer.read().decode("utf-8", "replace")
scr = [[" "]*100 for _ in range(32)]
r = c = 0
i = 0
while i < len(d):
    if d[i] == "\x1b" and i+1 < len(d) and d[i+1] == "[":
        j = i+2
        while j < len(d) and not d[j].isalpha():
            j += 1
        if j < len(d):
            if d[j] == "J" and d[i+2:j] in ("2", "3"):
                scr = [[" "]*100 for _ in range(len(scr))]
                r = c = 0
            if d[j] == "H":
                a = d[i+2:j].split(";")
                try:
                    r = int(a[0])-1 if a[0] else 0
                    c = int(a[1])-1 if len(a) > 1 and a[1] else 0
                except ValueError:
                    pass
            i = j+1
            continue
    ch = d[i]
    if ch == "\n":
        r += 1; c = 0
    elif ch == "\r":
        c = 0
    elif ch >= " " and 0 <= r < 32 and 0 <= c < 100:
        scr[r][c] = ch; c += 1
    i += 1
for row in scr:
    line = "".join(row).rstrip()
    if line:
        print(line)
'
}

fail=0
need() {
  printf '%s\n' "$clean" | grep -qF -- "$1" || { echo "FAIL kernel-doctext smoke — missing: $1" >&2; fail=1; }
}

need "doctext: PASS"
# Chrome on screen: RVVtPutGlyph renders the font's box glyphs 0x02..0x0D as -, | and + in ASCII
# mode (RVDocVT.HC), so a framed titled tile is a "+-doc---...---+" top edge with | sides; the
# title starts two cells in, where RVDocTextFrame puts it.
if ! screen | grep -qE '^\+-doc-+\+$'; then
  echo "FAIL kernel-doctext smoke — no framed/titled tile on screen" >&2
  fail=1
fi

# The guest already asserts the two cost properties and prints its own FAIL lines;
# surface them here rather than only relying on the absence of "VT: OK".
if printf '%s\n' "$clean" | grep -qF "doctext: FAIL idle re-render was not free"; then
  echo "FAIL kernel-doctext smoke — idle present emitted bytes (shadow diff broken)" >&2
  fail=1
fi
if printf '%s\n' "$clean" | grep -qF "doctext: FAIL incremental render not cheaper"; then
  echo "FAIL kernel-doctext smoke — incremental present not cheaper than full paint" >&2
  fail=1
fi

# Border glyphs must have been translated out of the 0x02..0x0D font range into the
# ASCII fallback: a raw control byte here would mean RVVtPutGlyph let one through.
# Via `cat -v` so this is portable (macOS grep has no -P, and a silently-skipped
# check is worse than none). ^A-^H = 0x01-0x08, ^K/^L = 0x0b/0x0c, ^N-^Z = 0x0e-0x1a.
# Deliberately excluded: ^I/^J/^M (tab, LF, CR) and ^[ (ESC), which every ANSI
# sequence this presenter emits begins with.
if printf '%s\n' "$clean" | LC_ALL=C cat -v | grep -q '\^[A-HKLN-Z]'; then
  echo "FAIL kernel-doctext smoke — raw control byte in output (glyph translation leaked)" >&2
  fail=1
fi

if [ "$fail" -ne 0 ]; then
  echo "---- output ----" >&2
  printf '%s\n' "$clean" | head -30 | cat -v | sed 's/^/  /' >&2
  exit 1
fi

printf '%s\n' "$clean" | grep -E 'doctext: (first|pane_first)=' | sed 's/^/  /'
echo "Kernel-doctext smoke: OK (entry stream → ANSI, no cell grid; idle re-render free, incremental < full, tiled render works)"
exit 0
