#!/usr/bin/env bash
# x86-64 HolyC exec oracle — a CROSS-ISA DIFFERENTIAL, not a second expectations file.
#
# For each case: compile the SAME HolyC source twice, once `--target rv64` and once
# `--target x86-64`; run each under its own emulator with its own bare-metal harness; and
# require the two `ORACLE <hex>` lines to be IDENTICAL.
#
# WHY A DIFFERENTIAL. rv64 is the trusted side: 981 byte-identical codegen outputs across the
# optimizer-env matrix (`make codegen-bytediff`) and a full behavioural exec oracle. Writing
# expected values by hand for x86 would mean a second set of constants to keep correct, and a
# wrong constant that happens to match a wrong result is invisible. Comparing against rv64
# means the only way to pass is to agree with a backend that is already gated.
#
# WHAT IT CANNOT CATCH. A defect in the SHARED part -- the parser, the IC stream, the
# optimizer -- produces the same wrong answer on both sides and agrees. This gate is scoped to
# the BACKEND, which is the part that differs. Nor does agreement extend past what is
# PRINTED: these cases return one I64, so a case must make its result depend on the behaviour
# under test or it asserts nothing.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HOLYC="$ROOT/holyc-riscv"
XH="$ROOT/tests/x86/harness"
RH="$ROOT/tests/exec/harness"
CASES="$ROOT/tests/x86/exec"
OUT="$ROOT/build/x86exec"

XGCC="${X86_PREFIX:-x86_64-elf-}gcc"
XLD="${X86_PREFIX:-x86_64-elf-}ld"
XOBJCOPY="${X86_PREFIX:-x86_64-elf-}objcopy"
RPREFIX="${RISCV_PREFIX:-riscv64-unknown-elf-}"
QEMU_X86="${QEMU_SYSTEM_X86:-qemu-system-x86_64}"
QEMU_RV="${QEMU_SYSTEM_RISCV:-qemu-system-riscv64}"
TO=timeout; command -v gtimeout >/dev/null 2>&1 && TO=gtimeout
TSEC="${QEMU_TIMEOUT_SEC:-10}"

for t in "$XGCC" "$XLD" "$XOBJCOPY" "$QEMU_X86" "$QEMU_RV" "${RPREFIX}gcc"; do
  command -v "$t" >/dev/null 2>&1 || { echo "x86-exec-oracle: missing $t" >&2; exit 1; }
done
# ALWAYS rebuild, never `[ -x $HOLYC ] || make`. That conditional form silently tests a STALE
# compiler: during this gate's own negative controls I restored be_x86.c, re-ran the gate
# without rebuilding, and spent a detour diagnosing "clean code fails" against a binary that
# still had the mutation compiled in. A gate whose subject is the compiler must build the
# compiler. It is incremental and costs nothing when nothing changed.
make -C "$ROOT" holyc-riscv >/dev/null || exit 1

# ... AND make's mtime comparison is not enough. `make` treats a prerequisite as up to date
# when its mtime EQUALS the target's, and mtimes have one-second granularity: writing a source
# and building it inside the same second leaves the old object in place, silently. That cost a
# round of debugging here -- a mutation was "restored", make said nothing, and the mutated
# compiler went on to fail two cases, which read exactly like the restore having been wrong.
# So verify the binary is STRICTLY newer than every compiler source, and heal it if not.
stale=$(python3 - "$HOLYC" "$ROOT/host" <<'EOF'
import os, sys
bin_path, root = sys.argv[1], sys.argv[2]
try: bt = os.stat(bin_path).st_mtime
except OSError: sys.exit(0)
out = []
for d, _, fs in os.walk(root):
    for f in fs:
        if f.endswith(('.c', '.h', '.inc')):
            q = os.path.join(d, f)
            if os.stat(q).st_mtime >= bt: out.append(q)
print('\n'.join(out))
EOF
)
if [ -n "$stale" ]; then
  echo "x86-exec-oracle: compiler not strictly newer than its sources -- forcing a rebuild:" >&2
  echo "$stale" | sed 's/^/    /' >&2
  touch $stale && make -C "$ROOT" holyc-riscv >/dev/null || exit 1
fi

mkdir -p "$OUT"
rm -f "$OUT"/*.elf "$OUT"/*.o "$OUT"/*.bin 2>/dev/null

# ── harness objects (built once) ────────────────────────────────────────────────────────────
# -m32: the whole boot shim is 32-bit/mode-transition code. See exec_x86_64.S.
"$XGCC" -m32 -ffreestanding -nostdlib -c "$XH/exec_x86_64.S" -o "$OUT/exec_boot.o" || exit 1
"${RPREFIX}gcc" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -ffreestanding -nostdlib \
        -c "$RH/oracle_out.c" -o "$OUT/oracle_out_rv.o" >/dev/null 2>&1 || exit 1
"${RPREFIX}gcc" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -ffreestanding -nostdlib \
        -c "$RH/crt0.S" -o "$OUT/crt0_rv.o" >/dev/null 2>&1 || exit 1

oracle_line() {   # stdin: emulator output -> the hex after "ORACLE ", or empty
  # Matched ANYWHERE in the line, not anchored at the start. On x86 the image boots via
  # SeaBIOS, which leaves the cursor mid-line, so the marker arrives as
  # "Booting from ROM..ORACLE 0000000000001fff" -- a start-anchored match found nothing and
  # reported "printed no ORACLE line", which is indistinguishable from the guest crashing.
  # That cost a debugging detour on code that was already correct.
  tr -d '\r' | sed -n 's/.*ORACLE \([0-9a-f]\{16\}\).*/\1/p' | head -1
}

pass=0; fail=0; ran=0
# ONE case at a time with `make x86-exec-oracle CASE=call` (or run_x86_exec_oracle.sh call):
# a negative control has to be run once per mutation, and 7 cases x 2 emulator boots each is
# minutes per control, which is how controls quietly stop being run. The unfiltered default is
# what CI uses; a filter that matched nothing would silently pass, so the zero-case guard at
# the end of this script covers that.
SEL="${1:-}"
for f in "$CASES"/x_${SEL:+${SEL}}*.hc; do
  [ -f "$f" ] || continue
  name="$(basename "$f")"
  ran=$((ran + 1))

  # ── rv64 reference ───────────────────────────────────────────────────────────────────────
  if ! HOLYC_INCLUDE_ROOT="$ROOT" "$HOLYC" --target rv64 "$f" -o "$OUT/rv.bin" >/dev/null 2>&1; then
    echo "FAIL $name — rv64 compile error"; fail=$((fail + 1)); continue
  fi
  ( cd "$OUT" && cp rv.bin blob.bin \
    && "${RPREFIX}objcopy" -I binary -O elf64-littleriscv blob.bin blob_in.o \
    && "${RPREFIX}ld" -T "$RH/link_exec.ld" -nostdlib --no-warn-mismatch \
         -o rv.elf crt0_rv.o oracle_out_rv.o blob_in.o ) >/dev/null 2>&1 || {
    echo "FAIL $name — rv64 link error"; fail=$((fail + 1)); continue; }
  rv_hex="$($TO "$TSEC" "$QEMU_RV" -M virt -bios none -kernel "$OUT/rv.elf" -nographic \
            </dev/null 2>&1 | oracle_line)"

  # ── x86-64 under test ────────────────────────────────────────────────────────────────────
  if ! HOLYC_INCLUDE_ROOT="$ROOT" "$HOLYC" --target x86-64 "$f" -o "$OUT/x86.bin" 2>"$OUT/x86.err"; then
    echo "FAIL $name — x86-64 compile refused:"; sed 's/^/    /' "$OUT/x86.err" | head -3
    fail=$((fail + 1)); continue
  fi
  ( cd "$OUT" && cp x86.bin blob.bin \
    && "$XOBJCOPY" -I binary -O elf32-i386 blob.bin blob_in.o \
    && "$XLD" -m elf_i386 -T "$XH/link_exec_x86_64.ld" -nostdlib \
         -o x86.elf exec_boot.o blob_in.o ) >"$OUT/x86.link" 2>&1 || {
    echo "FAIL $name — x86-64 link error:"; sed 's/^/    /' "$OUT/x86.link" | head -4
    fail=$((fail + 1)); continue; }
  x86_hex="$($TO "$TSEC" "$QEMU_X86" -M q35 -cpu max -m 256 -kernel "$OUT/x86.elf" \
             -nographic -serial mon:stdio -display none </dev/null 2>&1 | oracle_line)"

  if [ -z "$rv_hex" ]; then
    echo "FAIL $name — rv64 printed no ORACLE line (the REFERENCE is broken, not x86)"
    fail=$((fail + 1))
  elif [ -z "$x86_hex" ]; then
    echo "FAIL $name — x86-64 printed no ORACLE line (expected $rv_hex)"
    fail=$((fail + 1))
  elif [ "$rv_hex" != "$x86_hex" ]; then
    echo "FAIL $name — rv64 $rv_hex != x86-64 $x86_hex"
    fail=$((fail + 1))
  else
    echo "  ok $name  $x86_hex"
    pass=$((pass + 1))
  fi
done

if [ "$ran" -eq 0 ]; then
  echo "x86-exec-oracle: FAIL — no cases found in $CASES (a gate that runs nothing is green by never running)" >&2
  exit 1
fi
if [ "$fail" -ne 0 ]; then
  echo "x86-exec-oracle: FAIL — $fail of $ran case(s) disagree with rv64" >&2
  exit 1
fi
echo "x86-exec-oracle: OK — $pass/$ran case(s) agree with the rv64 reference, hex for hex"
