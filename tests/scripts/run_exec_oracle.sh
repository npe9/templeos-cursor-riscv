#!/usr/bin/env bash
# run_exec_oracle.sh — the HolyC exec oracle: ONE source, EVERY arm, compared against rv64.
#
# For each case: compile the SAME HolyC source once per arm (`--target rv64`, then each arm
# under test); run each under its own emulator with its own bare-metal harness; and require
# every arm's `ORACLE <hex>` line to be IDENTICAL to rv64's.
#
# WHY A DIFFERENTIAL. rv64 is the trusted side: 981 byte-identical codegen outputs across the
# optimizer-env matrix (`make codegen-bytediff`) and a full behavioural exec oracle. Writing
# expected values by hand for a new arm would mean a second set of constants to keep correct,
# and a wrong constant that happens to match a wrong result is invisible. Comparing against
# rv64 means the only way to pass is to agree with a backend that is already gated.
#
# WHY EVERY ARM AT ONCE, rather than finishing one and starting the next. A lowering written
# against a single ISA can be that ISA's shape without anyone noticing, and the shared code
# can grow an `if (arch == ...)` escape that looks local -- one already had (docs/MULTIARCH.md
# section 3m). Arms with different register files turn a convenient assumption into a failing
# case on at least one of them. They disagree on purpose about which register is the
# accumulator, which is the return value, how wide an eval-stack slot is, and whether an I64
# fits in a register at all:
#
#   arm      ACC   ARG0   RET0        eval slot   arg regs   notes
#   rv64     a0    a0     a0          8 bytes     8          one register is all three roles
#   x86-64   rax   rdi    rax         8 bytes     6          ACC == RET0
#   arm64    x9    x0     x0          16 bytes    8          all three differ; sp stays 16-aligned
#   arm32    r4    r0     r0:r1       8 bytes     4          an I64 is a register PAIR
#
# WHAT IT CANNOT CATCH. A defect in the SHARED part -- the parser, the IC stream, the
# optimizer -- produces the same wrong answer on every arm and agrees. That is not
# theoretical: it is how HolyC limit #33 survived this gate (docs/HOLYC_STRUCT_LIMITS.md).
# This gate is scoped to the BACKEND, which is the part that differs. Nor does agreement
# extend past what is PRINTED: these cases return one I64, so a case must make its result
# depend on the behaviour under test or it asserts nothing.
#
# REFUSALS ARE NOT FAILURES, AND THE FLOOR IS WHY THAT IS SAFE. arm64 and arm32 are
# registered skeletons that refuse every IC by name, so they agree on 0 cases today and the
# gate must not be red for the next month on that account. A refusal is reported and counted.
# What the gate enforces instead is tests/exec_oracle_floor.tsv: a per-arm LOWER BOUND on the
# number of agreeing cases, which may rise and must never fall. That makes a lowering that
# stops working -- from agreeing to refusing, the quiet direction -- a failure, while a
# lowering that has not been written yet is merely reported. A pinned exact count would rot
# every time a case is added; a floor does not.
#
# ONE CASE AT A TIME with `make cross-exec-oracle CASE=call` (or `run_exec_oracle.sh call`), and one
# arm at a time with `ARMS=arm64 make cross-exec-oracle`: a negative control has to be run once per
# mutation, and every case against every arm is minutes per control, which is how controls
# quietly stop being run. The unfiltered default is what CI uses; a filter that matched
# nothing would silently pass, so the zero-case guard at the end covers that.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HOLYC="$ROOT/holyc-riscv"
CASES="$ROOT/tests/x86/exec"
FLOOR="$ROOT/tests/exec_oracle_floor.tsv"
OUT="$ROOT/build/execoracle"

RH="$ROOT/tests/exec/harness"               # rv64 reference harness
XH="$ROOT/tests/x86/harness"
AH64="$ROOT/tests/arm64/harness"
AH32="$ROOT/tests/arm32/harness"

ARMS="${ARMS:-x86-64 arm64 arm32}"
RPREFIX="${RISCV_PREFIX:-riscv64-unknown-elf-}"
XPREFIX="${X86_PREFIX:-x86_64-elf-}"
A64PREFIX="${ARM64_PREFIX:-aarch64-elf-}"
A32PREFIX="${ARM32_PREFIX:-arm-none-eabi-}"
QEMU_RV="${QEMU_SYSTEM_RISCV:-qemu-system-riscv64}"
QEMU_X86="${QEMU_SYSTEM_X86:-qemu-system-x86_64}"
QEMU_A64="${QEMU_SYSTEM_ARM64:-qemu-system-aarch64}"
QEMU_A32="${QEMU_SYSTEM_ARM32:-qemu-system-arm}"
TO=timeout; command -v gtimeout >/dev/null 2>&1 && TO=gtimeout
TSEC="${QEMU_TIMEOUT_SEC:-10}"

# A MISSING TOOLCHAIN IS A FAILURE, NOT A SKIP. An arm that silently drops out of the
# differential is an arm nobody is checking, and "skips are not allowed as a success outcome"
# is this tree's rule for platform gates (AGENTS.md). Run with ARMS= to choose explicitly.
need() { command -v "$1" >/dev/null 2>&1 || { echo "exec-oracle: missing $1 ${2:+($2)}" >&2; exit 1; }; }
need "${RPREFIX}gcc"; need "$QEMU_RV"
for a in $ARMS; do
  case "$a" in
    x86-64) need "${XPREFIX}gcc" "brew install x86_64-elf-gcc"; need "$QEMU_X86" ;;
    arm64)  need "${A64PREFIX}gcc" "brew install aarch64-elf-gcc"; need "$QEMU_A64" ;;
    arm32)  need "${A32PREFIX}gcc" "brew install arm-none-eabi-gcc"; need "$QEMU_A32" ;;
    *)      echo "exec-oracle: unknown arm '$a' (x86-64 arm64 arm32)" >&2; exit 1 ;;
  esac
done

# ALWAYS rebuild, never `[ -x $HOLYC ] || make`. That conditional form silently tests a STALE
# compiler: during this gate's own negative controls I restored be_x86.c, re-ran the gate
# without rebuilding, and spent a detour diagnosing "clean code fails" against a binary that
# still had the mutation compiled in. A gate whose subject is the compiler must build the
# compiler. It is incremental and costs nothing when nothing changed.
make -C "$ROOT" holyc-riscv >/dev/null || exit 1
# ... AND make's mtime comparison is not enough: an equal mtime counts as up to date and
# mtimes are one-second granular, so a same-second edit+build keeps the stale object. The
# shared guard explains the class and heals it; it covers codegen-bytediff too.
"$SCRIPT_DIR/assert_compiler_fresh.sh" exec-oracle "$ROOT" "$HOLYC" || exit 1

mkdir -p "$OUT"
# ${OUT:?} rather than $OUT: an unset or empty variable here would make this `rm -f /*.elf`.
rm -f "${OUT:?}"/*.elf "${OUT:?}"/*.o "${OUT:?}"/*.bin 2>/dev/null

# ── harness objects (built once per run) ────────────────────────────────────────────────────
"${RPREFIX}gcc" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -ffreestanding -nostdlib \
        -c "$RH/oracle_out.c" -o "$OUT/oracle_out_rv.o" >/dev/null 2>&1 || exit 1
"${RPREFIX}gcc" -march=rv64imafdc -mabi=lp64d -mcmodel=medany -ffreestanding -nostdlib \
        -c "$RH/crt0.S" -o "$OUT/crt0_rv.o" >/dev/null 2>&1 || exit 1
for a in $ARMS; do
  case "$a" in
    # -m32: the whole x86 boot shim is 32-bit/mode-transition code. See exec_x86_64.S.
    x86-64) "${XPREFIX}gcc" -m32 -ffreestanding -nostdlib -c "$XH/exec_x86_64.S" \
                   -o "$OUT/exec_x86.o" || exit 1 ;;
    arm64)  "${A64PREFIX}gcc" -ffreestanding -nostdlib -c "$AH64/exec_arm64.S" \
                   -o "$OUT/exec_arm64.o" || exit 1 ;;
    arm32)  "${A32PREFIX}gcc" -ffreestanding -nostdlib -c "$AH32/exec_arm32.S" \
                   -o "$OUT/exec_arm32.o" || exit 1 ;;
  esac
done

oracle_line() {   # stdin: emulator output -> the hex after "ORACLE ", or empty
  # Matched ANYWHERE in the line, not anchored at the start. On x86 the image boots via
  # SeaBIOS, which leaves the cursor mid-line, so the marker arrives as
  # "Booting from ROM..ORACLE 0000000000001fff" -- a start-anchored match found nothing and
  # reported "printed no ORACLE line", which is indistinguishable from the guest crashing.
  # That cost a debugging detour on code that was already correct.
  tr -d '\r' | sed -n 's/.*ORACLE \([0-9a-f]\{16\}\).*/\1/p' | head -1
}

# compile_arm <arm> <source>: writes $OUT/<arm>.bin, or the refusal to $OUT/<arm>.err
compile_arm() {
  HOLYC_INCLUDE_ROOT="$ROOT" "$HOLYC" --target "$1" "$2" -o "$OUT/$1.bin" 2>"$OUT/$1.err"
}

# run_arm <arm>: prints the ORACLE hex (empty on no output); link errors land in <arm>.link
run_arm() {
  a="$1"
  case "$a" in
    x86-64)
      ( cd "$OUT" && cp "$a.bin" blob.bin \
        && "${XPREFIX}objcopy" -I binary -O elf32-i386 blob.bin blob_in.o \
        && "${XPREFIX}ld" -m elf_i386 -T "$XH/link_exec_x86_64.ld" -nostdlib \
             -o "$a.elf" exec_x86.o blob_in.o ) >"$OUT/$a.link" 2>&1 || return 1
      $TO "$TSEC" "$QEMU_X86" -M q35 -cpu max -m 256 -kernel "$OUT/$a.elf" \
          -nographic -serial mon:stdio -display none </dev/null 2>&1 | oracle_line ;;
    arm64)
      ( cd "$OUT" && cp "$a.bin" blob.bin \
        && "${A64PREFIX}objcopy" -I binary -O elf64-littleaarch64 blob.bin blob_in.o \
        && "${A64PREFIX}ld" -T "$AH64/link_exec_arm64.ld" -nostdlib --no-warn-mismatch \
             -o "$a.elf" exec_arm64.o blob_in.o ) >"$OUT/$a.link" 2>&1 || return 1
      $TO "$TSEC" "$QEMU_A64" -M virt -cpu cortex-a57 -nographic \
          -kernel "$OUT/$a.elf" </dev/null 2>&1 | oracle_line ;;
    arm32)
      ( cd "$OUT" && cp "$a.bin" blob.bin \
        && "${A32PREFIX}objcopy" -I binary -O elf32-littlearm blob.bin blob_in.o \
        && "${A32PREFIX}ld" -T "$AH32/link_exec_arm32.ld" -nostdlib --no-warn-mismatch \
             -o "$a.elf" exec_arm32.o blob_in.o ) >"$OUT/$a.link" 2>&1 || return 1
      $TO "$TSEC" "$QEMU_A32" -M virt -cpu cortex-a15 -nographic \
          -kernel "$OUT/$a.elf" </dev/null 2>&1 | oracle_line ;;
  esac
}

floor_for() {   # <arm> -> the committed lower bound, or 0 if the file does not list it
  [ -f "$FLOOR" ] || { echo 0; return; }
  n="$(grep -v '^#' "$FLOOR" | awk -v a="$1" '$1 == a { print $2 }' | head -1)"
  [ -n "$n" ] && echo "$n" || echo 0
}

SEL="${1:-}"
ran=0; fail=0
# Per-arm tallies kept in files: /bin/bash is 3.2 and `make` runs scripts through the shebang,
# so associative arrays are not available (they pass by hand under PATH bash 5 and die under
# make -- a split this tree has been bitten by before).
for a in $ARMS; do : > "$OUT/.agree.$a"; : > "$OUT/.refuse.$a"; done

for f in "$CASES"/x_${SEL:+${SEL}}*.hc; do
  [ -f "$f" ] || continue
  name="$(basename "$f")"
  ran=$((ran + 1))

  # ── rv64 reference ───────────────────────────────────────────────────────────────────────
  if ! compile_arm rv64 "$f"; then
    echo "FAIL $name — rv64 compile error (the REFERENCE is broken, not an arm)"
    sed 's/^/    /' "$OUT/rv64.err" | head -3; fail=$((fail + 1)); continue
  fi
  ( cd "$OUT" && cp rv64.bin blob.bin \
    && "${RPREFIX}objcopy" -I binary -O elf64-littleriscv blob.bin blob_in.o \
    && "${RPREFIX}ld" -T "$RH/link_exec.ld" -nostdlib --no-warn-mismatch \
         -o rv64.elf crt0_rv.o oracle_out_rv.o blob_in.o ) >/dev/null 2>&1 || {
    echo "FAIL $name — rv64 link error"; fail=$((fail + 1)); continue; }
  rv_hex="$($TO "$TSEC" "$QEMU_RV" -M virt -bios none -kernel "$OUT/rv64.elf" -nographic \
            </dev/null 2>&1 | oracle_line)"
  if [ -z "$rv_hex" ]; then
    echo "FAIL $name — rv64 printed no ORACLE line (the REFERENCE is broken, not an arm)"
    fail=$((fail + 1)); continue
  fi

  line="  $name  rv64 $rv_hex"
  for a in $ARMS; do
    if ! compile_arm "$a" "$f"; then
      line="$line | $a REFUSED"
      echo "$name" >> "$OUT/.refuse.$a"
      continue
    fi
    hex="$(run_arm "$a")" || {
      echo "FAIL $name — $a link error:"; sed 's/^/    /' "$OUT/$a.link" | head -4
      fail=$((fail + 1)); line="$line | $a LINK"; continue; }
    if [ -z "$hex" ]; then
      # A compile that produced a blob and then printed nothing is a FAILURE, never a skip:
      # that is the shape of a blob with a hole in it.
      echo "FAIL $name — $a compiled but printed no ORACLE line (expected $rv_hex)"
      fail=$((fail + 1)); line="$line | $a SILENT"
    elif [ "$hex" != "$rv_hex" ]; then
      echo "FAIL $name — $a $hex != rv64 $rv_hex"
      fail=$((fail + 1)); line="$line | $a $hex"
    else
      line="$line | $a ok"
      echo "$name" >> "$OUT/.agree.$a"
    fi
  done
  echo "$line"
done

if [ "$ran" -eq 0 ]; then
  echo "exec-oracle: FAIL — no cases found in $CASES (a gate that runs nothing is green by never running)" >&2
  exit 1
fi

# ── per-arm tally against the floor ─────────────────────────────────────────────────────────
below=0
for a in $ARMS; do
  agree=$(wc -l < "$OUT/.agree.$a" | tr -d ' ')
  refuse=$(wc -l < "$OUT/.refuse.$a" | tr -d ' ')
  fl=$(floor_for "$a")
  note=""
  if [ "$agree" -lt "$fl" ]; then
    note="  <-- BELOW FLOOR $fl: a lowering that used to agree no longer does"
    below=1
  elif [ "$agree" -gt "$fl" ]; then
    note="  (floor $fl — raise it in tests/exec_oracle_floor.tsv)"
  fi
  printf "exec-oracle: %-8s %2d/%d agree, %d refused%s\n" "$a" "$agree" "$ran" "$refuse" "$note"
done

if [ "$fail" -ne 0 ]; then
  echo "exec-oracle: FAIL — $fail arm/case pair(s) disagree with rv64" >&2
  exit 1
fi
if [ "$below" -ne 0 ]; then
  echo "exec-oracle: FAIL — an arm agrees on fewer cases than its committed floor" >&2
  exit 1
fi
echo "exec-oracle: OK — $ran case(s), every non-refused arm agrees with rv64 hex for hex"
