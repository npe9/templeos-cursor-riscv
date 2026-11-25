#!/bin/bash
# Each backend's encoders, checked BYTE FOR BYTE against the ISA's own assembler.
#
# WHY. Three encoders -- AArch64, ARM32 and m68k -- are being written at once, from memory of
# the architecture manuals. A wrong opcode bit and a wrong LOWERING are indistinguishable once
# a blob fails to print: both look like "the arm does not work". GNU `as` is the only oracle
# available here that is independent of this compiler, which is the role tests/asm/ already
# plays for the RISC-V assembler (docs/MULTIARCH.md: "a GNU-toolchain cross-check is the
# natural oracle").
#
# HOW. `holyc-riscv --encoder-catalog <arm>` prints one row per line:
#
#     <hex bytes><TAB><GNU as source>
#
# where the bytes are what the backend's own encoder produced and the text is the same
# instruction as the assembler spells it. A row's text may hold several instructions separated
# by "; " -- they are written on separate lines and the comparison is the concatenation, which
# is how a multi-word immediate sequence is checked.
#
# A MISSING CATALOG IS A FAILURE, not a skip, for the same reason a missing toolchain is in
# run_exec_oracle.sh: an arm that quietly drops out is an arm nobody is checking.
#
# ON A MISMATCH the script prints both byte strings AND disassembles the assembler's own
# output, because the useful question is never "do they differ" but "what did `as` think I
# meant".
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HOLYC="$ROOT/holyc-riscv"
OUT="$ROOT/build/enccat"
ARMS="${ARMS:-arm64 arm32 m68k x86-64}"

A64PREFIX="${ARM64_PREFIX-aarch64-elf-}"
A32PREFIX="${ARM32_PREFIX-arm-none-eabi-}"
KPREFIX="${M68K_PREFIX-m68k-elf-}"
XPREFIX="${X86_PREFIX-x86_64-elf-}"

mkdir -p "$OUT"
( cd "$ROOT" && make -s holyc-riscv >/dev/null ) || { echo "encoder-catalog: compiler build FAILED" >&2; exit 1; }

need() { command -v "$1" >/dev/null 2>&1 || { echo "encoder-catalog: missing $1" >&2; exit 1; }; }

arm_prefix() {
  case "$1" in
    arm64) echo "$A64PREFIX" ;;
    arm32) echo "$A32PREFIX" ;;
    m68k)  echo "$KPREFIX" ;;
    x86-64) echo "$XPREFIX" ;;
    *) echo "encoder-catalog: unknown arm '$1' (arm64 arm32 m68k x86-64)" >&2; exit 1 ;;
  esac
}

# The directive every row's source needs for that arm: the CPU the encoders target. Without it
# `as` picks its default (armv4 for arm-none-eabi, 68000 for m68k-elf) and rejects or re-encodes
# instructions the backend emits -- which would read as an encoder bug.
#
# arm32 needs a .fpu line as well, and it must name the SAME unit the exec harness declares
# (tests/arm32/harness/exec_arm32.S): without it every VFP row is rejected for its TEXT, which
# looks like fourteen encoder bugs at once. A row checked against a wider FPU than the harness
# enables would be the opposite mistake -- checked here, impossible there.
arm_header() {
  case "$1" in
    arm64) echo "" ;;
    arm32) printf '.arch armv7-a\n.fpu vfpv3-d16\n' ;;   # the FPU the exec harness declares
    m68k)  echo ".cpu 68040" ;;
    x86-64) echo ".intel_syntax noprefix" ;;   # the catalog's rows are Intel syntax (X1)
  esac
}

total=0; bad=0; arms_done=0
for a in $ARMS; do
  pfx="$(arm_prefix "$a")"
  need "${pfx}as"; need "${pfx}objcopy"; need "${pfx}objdump"
  rows="$OUT/$a.rows"
  if ! "$HOLYC" --encoder-catalog "$a" > "$rows" 2>"$OUT/$a.err"; then
    echo "encoder-catalog: FAIL $a -- the backend has no catalog:" >&2
    sed 's/^/    /' "$OUT/$a.err" >&2
    bad=$((bad + 1)); continue
  fi
  n=0; nbad=0
  while IFS=$'\t' read -r hex text; do
    [ -n "${hex:-}" ] || continue
    n=$((n + 1)); total=$((total + 1))
    src="$OUT/row.s"
    { h="$(arm_header "$a")"; [ -n "$h" ] && printf '%s\n' "$h"; printf '%s\n' "$text" | tr ';' '\n'; } > "$src"
    if ! "${pfx}as" "$src" -o "$OUT/row.o" 2>"$OUT/row.err"; then
      echo "encoder-catalog: FAIL $a -- \`as\` rejected the row's own text: $text" >&2
      sed 's/^/    /' "$OUT/row.err" >&2
      nbad=$((nbad + 1)); continue
    fi
    "${pfx}objcopy" -O binary "$OUT/row.o" "$OUT/row.bin" 2>/dev/null
    got="$(hexdump -ve '1/1 "%02x"' "$OUT/row.bin")"
    if [ "$got" != "$hex" ]; then
      echo "encoder-catalog: FAIL $a -- $text" >&2
      echo "    encoder: $hex" >&2
      echo "    as     : $got" >&2
      "${pfx}objdump" -d "$OUT/row.o" 2>/dev/null | sed -n '/>:/,$p' | sed 's/^/    as:  /' >&2
      nbad=$((nbad + 1))
    fi
  done < "$rows"
  if [ "$n" -eq 0 ]; then
    echo "encoder-catalog: FAIL $a -- the catalog is EMPTY (a gate with no rows passes by having nothing to say)" >&2
    nbad=$((nbad + 1))
  fi
  bad=$((bad + nbad))
  arms_done=$((arms_done + 1))
  if [ "$nbad" -eq 0 ]; then echo "encoder-catalog: ok $a — $n row(s) byte-identical to ${pfx}as"; fi
done

# ── AND EVERY INSTRUCTION WORD MUST COME FROM A FUNCTION THAT HAS A ROW ─────────────────────
#
# The byte comparison above checks what the catalog DECLARES, which is not the same as what the
# backend can emit. A word the catalog never reaches is unchecked, and that is not hypothetical:
# the first draft of the arm32 `~x` lowering packed an opcode word INLINE IN THE IC CASE, where
# no row could reach it.
#
# So the rule is about the word, not about a signature: wherever a backend calls its raw word
# writer (A64W, A32W, M68W, M68L), the FUNCTION CONTAINING that call must be named in that
# backend's catalog. That covers the encoders -- and it also covers `*EmitOneIC`, which an
# earlier version of this check did not, because it walked functions whose first parameter is
# `U8 *b` and the IC switch's is `Compiler *cc`. An inline word in a switch case was exactly
# the bug this gate was built for, and the gate could not see it.
#
# A helper that only CALLS other encoders packs nothing and needs no row of its own; its bytes
# are pinned by their rows. Several such composites have rows anyway, because a row is the only
# place a sequence's intended ORDER is written down in text -- that is a reason to add one, not
# a reason to demand one.
ALLOW='A64W|A32W|M68W|M68L|Eb|CatBegin|CatEnd'
WRITERS='A64W|A32W|M68W|M68L|Eb'
for f in "$ROOT"/host/backend/arm64/be_arm64.c "$ROOT"/host/backend/arm32/be_arm32.c \
         "$ROOT"/host/backend/m68k/be_m68k.c "$ROOT"/host/backend/x86/be_x86.c; do
  [ -f "$f" ] || continue
  cat_body="$OUT/catbody.txt"
  sed -n '/^static int [A-Za-z0-9_]*Catalog(void)/,/^}/p' "$f" > "$cat_body"
  if [ ! -s "$cat_body" ]; then
    echo "encoder-catalog: FAIL $(basename "$f") -- no catalog function found" >&2
    bad=$((bad + 1)); continue
  fi
  # every function that packs a word, with the line of its first such call
  awk -v writers="$WRITERS" '
    index($0, "static ") == 1 && index($0, "(") > 0 {
      sig = substr($0, 1, index($0, "(") - 1)
      n = split(sig, w, /[ \t*]+/)
      fn = w[n]
    }
    fn != "" && $0 ~ ("(^|[^A-Za-z0-9_])(" writers ")\\(") {
      if (!(fn in seen)) { seen[fn] = 1; print fn "\t" FNR }
    }
  ' "$f" > "$OUT/packers.txt"
  while IFS="$(printf '\t')" read -r fn line; do
    [ -n "$fn" ] || continue
    printf '%s' "$fn" | grep -qE "^($ALLOW)$" && continue
    if ! grep -q "$fn(" "$cat_body"; then
      echo "encoder-catalog: FAIL $(basename "$f") -- $fn() packs an instruction word (line $line)" >&2
      echo "    but has NO catalog row, so nothing compares its bytes with the assembler's" >&2
      bad=$((bad + 1))
    fi
  done < "$OUT/packers.txt"
done

if [ "$bad" -ne 0 ]; then
  echo "encoder-catalog: FAIL — $bad of $total row(s) disagree with the ISA's assembler" >&2
  exit 1
fi
echo "encoder-catalog: OK — $total row(s) across $arms_done arm(s) match the ISA's own assembler,"
echo "  and every WORD-PACKING encoder in those backends has a row (a helper that only calls"
echo "  other encoders may have one, and several do, but is not required to)"
