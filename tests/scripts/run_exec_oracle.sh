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
#   arm      ACC     ARG0   RET0        eval slot        arg regs   notes
#   rv64     a0      a0     a0          8 bytes          8          one register is all three roles
#   x86-64   rax     rdi    rax         8 bytes          6          ACC == RET0
#   rv32     a0:a1   a0     a0:a1       8 {lo@+0,hi@+4}  8 pairs    an I64 is a PAIR, lifted per word
#   arm64    x9      x0     x0          16 bytes         8          all three differ; sp stays 16-aligned
#   arm32    r4      r0     r0:r1       8 bytes          4          an I64 is a PAIR, and nothing lifts it
#   m68k     d0      --     d0:d1       8 bytes          0          BIG-ENDIAN; pair HIGH first; split d/a files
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
# The floor is checked only on an UNFILTERED run -- see the note at the tally -- because a
# subset legitimately agrees on fewer cases than the whole corpus.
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
# EXEC_CASES points this at a DIFFERENT directory of x_*.hc cases. It exists so that an
# ad-hoc probe never has to be written into the tracked case directory: doing that once
# overwrote a COMMITTED case (x_probe.hc), and the resulting deletion sat in `git status`
# looking deliberate. A probe belongs in tests/scratch/ or the session scratchpad, and the
# floor check below is skipped whenever this is set, because a probe directory has no floor.
CASES="${EXEC_CASES:-$ROOT/tests/x86/exec}"
FLOOR="$ROOT/tests/exec_oracle_floor.tsv"
OUT="$ROOT/build/execoracle"

RH="$ROOT/tests/exec/harness"               # rv64 reference harness
XH="$ROOT/tests/x86/harness"
AH64="$ROOT/tests/arm64/harness"
AH32="$ROOT/tests/arm32/harness"
AHK="$ROOT/tests/m68k/harness"

ARMS="${ARMS:-x86-64 rv32 arm64 arm32 m68k}"
# `${VAR-default}`, NOT `${VAR:-default}`, and the difference is the point: an EMPTY prefix is
# a meaningful value -- it means "the native tools", which is how whichever arm matches the host
# is driven (x86-64 on an x86-64 CI runner uses plain gcc/objcopy/ld). With `:-` an empty value
# is silently replaced by the cross default, so that configuration could not be expressed at all
# and the suggested CI job in docs/CI.md would have looked for x86_64-elf-gcc anyway.
RPREFIX="${RISCV_PREFIX-riscv64-unknown-elf-}"
XPREFIX="${X86_PREFIX-x86_64-elf-}"
A64PREFIX="${ARM64_PREFIX-aarch64-elf-}"
A32PREFIX="${ARM32_PREFIX-arm-none-eabi-}"
KPREFIX="${M68K_PREFIX-m68k-elf-}"
QEMU_RV="${QEMU_SYSTEM_RISCV:-qemu-system-riscv64}"
QEMU_RV32="${QEMU_SYSTEM_RV32:-qemu-system-riscv32}"
QEMU_M68K="${QEMU_SYSTEM_M68K:-qemu-system-m68k}"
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
    rv32)   need "$QEMU_RV32" ;;   # same toolchain as rv64; only the emulator differs
    arm64)  need "${A64PREFIX}gcc" "brew install aarch64-elf-gcc"; need "$QEMU_A64" ;;
    arm32)  need "${A32PREFIX}gcc" "brew install arm-none-eabi-gcc"; need "$QEMU_A32" ;;
    m68k)   need "${KPREFIX}gcc" "brew install m68k-elf-gcc"; need "$QEMU_M68K" ;;
    *)      echo "exec-oracle: unknown arm '$a' (x86-64 rv32 arm64 arm32 m68k)" >&2; exit 1 ;;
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
    # rv32's harness already exists and already prints the PAIR: crt0_rv32.S reports
    # "ORACLE <a1><a0>", a1 being the high word. It predates this gate by months (see
    # tests/scripts/run_rv32_oracles.sh, the rv32 P1 progress meter).
    rv32)   "${RPREFIX}gcc" -march=rv32ima_zicsr -mabi=ilp32 -ffreestanding -nostdlib \
                   -c "$RH/crt0_rv32.S" -o "$OUT/crt0_rv32.o" || exit 1 ;;
    m68k)   "${KPREFIX}gcc" -ffreestanding -nostdlib -c "$AHK/exec_m68k.S" \
                   -o "$OUT/exec_m68k.o" || exit 1 ;;
  esac
done

oracle_line() {   # stdin: emulator output -> the hex after "ORACLE ", or empty
  # Matched ANYWHERE in the line, not anchored at the start. On x86 the image boots via
  # SeaBIOS, which leaves the cursor mid-line, so the marker arrives as
  # "Booting from ROM..ORACLE 0000000000001fff" -- a start-anchored match found nothing and
  # reported "printed no ORACLE line", which is indistinguishable from the guest crashing.
  # That cost a debugging detour on code that was already correct.
  LC_ALL=C tr -d '\r' | sed -n 's/.*ORACLE \([0-9a-f]\{16\}\).*/\1/p' | head -1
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
    rv32)
      ( cd "$OUT" && cp "$a.bin" blob.bin \
        && "${RPREFIX}objcopy" -I binary -O elf32-littleriscv blob.bin blob_in.o \
        && "${RPREFIX}ld" -m elf32lriscv -T "$RH/link_rv32.ld" -nostdlib --no-warn-mismatch \
             -o "$a.elf" crt0_rv32.o blob_in.o ) >"$OUT/$a.link" 2>&1 || return 1
      $TO "$TSEC" "$QEMU_RV32" -M virt -bios none -kernel "$OUT/$a.elf" -nographic \
          </dev/null 2>&1 | oracle_line ;;
    arm32)
      ( cd "$OUT" && cp "$a.bin" blob.bin \
        && "${A32PREFIX}objcopy" -I binary -O elf32-littlearm blob.bin blob_in.o \
        && "${A32PREFIX}ld" -T "$AH32/link_exec_arm32.ld" -nostdlib --no-warn-mismatch \
             -o "$a.elf" exec_arm32.o blob_in.o ) >"$OUT/$a.link" 2>&1 || return 1
      $TO "$TSEC" "$QEMU_A32" -M virt -cpu cortex-a15 -nographic \
          -kernel "$OUT/$a.elf" </dev/null 2>&1 | oracle_line ;;
    m68k)
      ( cd "$OUT" && cp "$a.bin" blob.bin \
        && "${KPREFIX}objcopy" -I binary -O elf32-m68k blob.bin blob_in.o \
        && "${KPREFIX}ld" -T "$AHK/link_exec_m68k.ld" -nostdlib --no-warn-mismatch \
             -o "$a.elf" exec_m68k.o blob_in.o ) >"$OUT/$a.link" 2>&1 || return 1
      $TO "$TSEC" "$QEMU_M68K" -M virt -cpu m68040 -nographic \
          -kernel "$OUT/$a.elf" </dev/null 2>&1 | oracle_line ;;
  esac
}

floor_for() {   # <arm> -> the committed lower bound, or 0 if the file does not list it
  [ -f "$FLOOR" ] || { echo 0; return; }
  n="$(grep -v '^#' "$FLOOR" | awk -v a="$1" '$1 == a { print $2 }' | head -1)"
  [ -n "$n" ] && echo "$n" || echo 0
}

# ── HARNESS SELF-TEST (HARNESS_SELFTEST=1, i.e. `make arm-harness-check`) ───────────────────
#
# Push a HAND-ASSEMBLED blob of known value through the SAME link-and-run recipe above, and
# require the harness to print it. For an arm whose backend refuses every IC, that recipe is
# otherwise never executed at all -- the gate reports `REFUSED` for every case and says nothing
# about whether the link map, the UART writes or the hex printer work. Then the first lowering
# to land would have two suspect halves at once, and a wrong ORACLE line could be any of four
# things.
#
# It reuses run_arm rather than repeating the recipe: a second copy of the link command is a
# second thing to keep correct, and the copy that is not under test is the one that rots.
if [ -n "${HARNESS_SELFTEST:-}" ]; then
  want="12345678deadbeef"
  st_fail=0; st_ran=0
  for a in $ARMS; do
    case "$a" in
      arm64) sdir="$AH64"; pfx="$A64PREFIX" ;;
      arm32) sdir="$AH32"; pfx="$A32PREFIX" ;;
      m68k)  sdir="$AHK";  pfx="$KPREFIX" ;;
      # x86-64 and rv32 lower real cases, so their recipes are exercised by the oracle itself;
      # a stand-in blob would add a second thing to maintain and check nothing new.
      *)     echo "exec-oracle selftest: $a has no stand-in blob (its recipe runs real cases)"; continue ;;
    esac
    [ -f "$sdir/selftest_blob.S" ] || { echo "exec-oracle selftest: FAIL — $sdir/selftest_blob.S missing" >&2; st_fail=1; continue; }
    st_ran=$((st_ran + 1))
    "${pfx}gcc" -ffreestanding -nostdlib -c "$sdir/selftest_blob.S" -o "$OUT/st_$a.o" || { st_fail=1; continue; }
    "${pfx}objcopy" -O binary "$OUT/st_$a.o" "$OUT/$a.bin" || { st_fail=1; continue; }
    hex="$(run_arm "$a")" || { echo "exec-oracle selftest: FAIL — $a link error:" >&2
                               sed 's/^/    /' "$OUT/$a.link" | head -4 >&2; st_fail=1; continue; }
    if [ "$hex" = "$want" ]; then
      echo "exec-oracle selftest: ok $a — harness printed ORACLE $hex from a hand-assembled blob"
    else
      echo "exec-oracle selftest: FAIL — $a printed '${hex:-<nothing>}', want $want" >&2
      st_fail=1
    fi
  done
  if [ "$st_ran" -eq 0 ]; then
    echo "exec-oracle selftest: FAIL — no arm had a stand-in blob (a check that runs nothing passes by never running)" >&2
    exit 1
  fi
  [ "$st_fail" -eq 0 ] || exit 1
  echo "exec-oracle selftest: OK — $st_ran harness(es) carry a blob end to end"
  exit 0
fi

SEL="${1:-}"
ran=0; fail=0
# Per-arm tallies kept in files: /bin/bash is 3.2 and `make` runs scripts through the shebang,
# so associative arrays are not available (they pass by hand under PATH bash 5 and die under
# make -- a split this tree has been bitten by before).
# ── A CASE WHOSE ANSWER DEPENDS ON THE ARM ──────────────────────────────────────────────────
# `tests/exec_oracle_differs.tsv` names, per case and arm, an expected value that is NOT
# rv64's -- because the answer is a property of the ARM rather than of the lowering. See that
# file for why that is not the same as a waiver, and for the one case that needs it.
DIFFERS="$ROOT/tests/exec_oracle_differs.tsv"
expect_for() {            # <case> <arm> -> the stated hex, or nothing
  [ -f "$DIFFERS" ] || return 0
  awk -F'\t' -v c="$1" -v a="$2" '$1 == c && $2 == a { print $3; exit }' "$DIFFERS"
}

# .answer.<arm>: "<case> <hex>" for every case the arm printed an answer for -- the HOST's
# `--target <arm>` answer, which K6 (tests/scripts/run_k6_parity.sh) holds the guest compiler to.
for a in $ARMS; do : > "$OUT/.agree.$a"; : > "$OUT/.refuse.$a"; : > "$OUT/.answer.$a"; done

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
    [ -n "$hex" ] && echo "${name%.hc} $hex" >> "$OUT/.answer.$a"
    stated="$(expect_for "$name" "$a")"
    want="$rv_hex"
    if [ -n "$stated" ]; then
      if [ "$stated" = "$rv_hex" ]; then
        echo "FAIL $name — the exec_oracle_differs row for $a states rv64's OWN answer ($stated):"
        echo "     the case changed under the row, or this arm no longer differs. A row that"
        echo "     claims a difference must state a different value."
        fail=$((fail + 1)); line="$line | $a STALE-ROW"; continue
      fi
      want="$stated"
    fi
    if [ -z "$hex" ]; then
      # A compile that produced a blob and then printed nothing is a FAILURE, never a skip:
      # that is the shape of a blob with a hole in it.
      echo "FAIL $name — $a compiled but printed no ORACLE line (expected $want)"
      fail=$((fail + 1)); line="$line | $a SILENT"
    elif [ "$hex" != "$want" ]; then
      if [ -n "$stated" ]; then
        echo "FAIL $name — $a $hex != $want, its STATED per-arm answer (rv64 says $rv_hex)"
      else
        echo "FAIL $name — $a $hex != rv64 $rv_hex"
      fi
      fail=$((fail + 1)); line="$line | $a $hex"
    elif [ -n "$stated" ]; then
      line="$line | $a ok*"            # agrees with its own stated answer, not with rv64
      echo "$name" >> "$OUT/.agree.$a"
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
  # THE FLOOR ONLY MEANS ANYTHING OVER THE WHOLE CORPUS. With CASE= set, `agree` counts the
  # cases that MATCHED, so `CASE=call` gave 1/1 against a floor of 14 and the gate failed with
  # "BELOW FLOOR: a lowering that used to agree no longer does" on perfectly good code. That
  # is the form this script's own header recommends for negative controls, so the ratchet
  # would have spuriously failed every control run and been worked around within a day.
  if [ -n "${EXEC_CASES:-}" ]; then
    # A probe directory is not the corpus and has no floor; checking one here would fail
    # every ad-hoc run and teach the next person to set the floor to 0.
    note="  (floor not checked: EXEC_CASES points at $CASES)"
  elif [ -n "$SEL" ]; then
    note="  (floor $fl not checked: CASE=$SEL selects a subset)"
  elif [ "$agree" -lt "$fl" ]; then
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
echo "exec-oracle: OK — $ran case(s), every non-refused arm agrees hex for hex with rv64, or"
echo "  (marked ok*) with the per-arm answer tests/exec_oracle_differs.tsv states for it"
