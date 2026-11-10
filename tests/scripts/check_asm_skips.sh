#!/bin/bash
# tests/scripts/check_asm_skips.sh -- X0 of docs/MULTIARCH.md §3v: the registry of DROPPED
# constructs becomes a gate.
#
# WHY THIS EXISTS, AND WHY IT IS NOT "ADD A REPORT". The report already existed.
# `HOLYC_ASM_SKIPS=1` has printed file, line and construct for every dropped x86 construct
# since host/main_stub.c grew the registry. What did not exist was anything that FAILS. The
# one consumer -- run_repl_unmatched_smoke.sh -- printed the listing only `if grep -qi 'skip'`,
# and no line of the output contains the word "skip": the header says "dropped" and the rows
# say "asm{} block", "CLD", "MOV_RAX_CR2". It could never have matched. The note was reworded
# from "skipped" to "dropped" in 3dfe519f at 06:50 on 2026-09-26 and that predicate was
# written in 3fefabc3 at 19:00 the SAME DAY -- it was copied from a world that had ended that
# morning, which is why it reads plausibly. See docs/MULTIARCH.md §3u/§3v.
#
# A DROPPED CONSTRUCT IS CODE THAT IS NOT IN THE IMAGE. `MOV_CR3_RAX` is an address-space
# switch; dropping it means the kernel does not switch and nothing says so. Adam/Gr/GrAsm.HC is
# 410 lines and 121 x86 mnemonics: including it "compiles clean", adds 40 bytes, and defines no
# symbols. Silence about dropped code is this port's central risk, because compiling is not
# working.
#
# IT PINS THE SET, NOT A COUNT. A count ceiling passes when one drop is fixed and another
# appears on the same day, which is exactly the regression this is for. Rows are keyed on
# UNIT + FILE + CONSTRUCT + LABEL and deliberately NOT on line number, which rots on every
# edit above it.
#
# BOTH DIRECTIONS FAIL, and they are named differently:
#   * a row that is here and not pinned  -> REGRESSION: new code is being dropped.
#   * a row that is pinned and not here  -> PROGRESS: that drop is fixed, delete its row.
# The second failing is the point. A manifest that silently keeps rows for drops that no
# longer happen rots into a list that would welcome the drop back.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
COMPILER="${COMPILER:-$ROOT/holyc-riscv}"
PIN="$ROOT/tests/asm_skips.tsv"
rc=0
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

if [ ! -x "$COMPILER" ]; then
  echo "asm-skips: FAIL -- no compiler at $COMPILER (run make first)" >&2
  exit 1
fi

# ---- the parser, used by BOTH the self-test and the units ---------------------------------
# Rows look like "  FILE:LINE: CONSTRUCT[ LABEL]". The header carries the count the compiler
# itself believes, which is what makes a reworded note detectable instead of silent.
hdr_n=0
parse_skips() {            # <stderr file> <rows out>; sets $hdr_n
  local err="$1" out="$2"
  hdr_n="$(sed -n 's/^note: \([0-9][0-9]*\) x86 construct(s) dropped.*/\1/p' "$err" | head -1)"
  [ -n "$hdr_n" ] || hdr_n=0
  # FILE is greedy to the LAST ":<digits>:", so a path containing a colon still splits right.
  #
  # AND THE PATH IS NORMALISED, because the compiler prints it as the lexer knew it: relative to
  # the include root. Running from the tree with HOLYC_INCLUDE_ROOT=. gives "./Kernel/StrA.HC"
  # and running with an absolute root gives "/Users/.../Kernel/StrA.HC" -- the same drop, two
  # spellings, and a manifest pinned in either one would fail for everybody else. Stripping the
  # root and a leading "./" makes the row mean the FILE rather than the invocation.
  sed -n 's/^  \(.*\):\([0-9][0-9]*\): \(.*\)$/\1'$'\t''\3/p' "$err" \
    | sed "s|^$ROOT/||; s|^\./||" > "$out"
}

# `grep -c . f` EXITS 1 on an empty file, so a `|| echo 0` fallback appends a SECOND zero and
# every comparison then sees "0\n0". wc -l is 0 on an empty file and needs no fallback at all.
count_rows() { wc -l < "$1" | tr -d ' '; }

# "asm{} block FOO" -> construct "asm{} block", label "FOO"; "CLD" -> construct "CLD", no label.
split_construct() {        # <rest> -> prints "construct<TAB>label"
  case "$1" in
    "asm{} block"*) printf '%s\t%s\n' "asm{} block" "$(echo "${1#asm\{\} block}" | sed 's/^ *//;s/ *$//')" ;;
    *)              printf '%s\t\n' "$1" ;;
  esac
}

# ---- 0. SELF-TEST FIRST, as the exec oracle does -------------------------------------------
# On a tree where every unit's drops happen to match the pin, this gate's output is "all units
# agree", which is equally consistent with a parser that matches nothing. Three fixtures with
# KNOWN drop counts make every later agreement attributable to the compiler.
selftest_fail=0
st_case() {                # <name> <expected rows> <source>
  local name="$1" want="$2" src="$3"
  printf '%s' "$src" > "$T/st_$name.hc"
  HOLYC_ASM_SKIPS=1 "$COMPILER" "$T/st_$name.hc" -o "$T/st_$name.o" 2>"$T/st_$name.err" >/dev/null
  parse_skips "$T/st_$name.err" "$T/st_$name.rows"
  local got; got="$(count_rows "$T/st_$name.rows")"
  if [ "$got" != "$want" ] || [ "$hdr_n" != "$want" ]; then
    echo "asm-skips: SELFTEST FAIL $name -- expected $want row(s); the compiler's header says" >&2
    echo "  $hdr_n and the row parser found $got. If those two disagree, the note's wording" >&2
    echo "  changed and this script's sed no longer matches it -- which is the exact bug X0" >&2
    echo "  exists to stop repeating." >&2
    sed 's/^/    /' "$T/st_$name.err" >&2
    selftest_fail=1
  fi
}
st_case none 0 'I64 Main() { return 0; }
'
st_case one 1 'U0 F()
{
  CLD
}
I64 Main() { F; return 0; }
'
st_case two 2 'U0 F()
{
  CLD
  WBINVD
}
I64 Main() { F; return 0; }
'
if [ "$selftest_fail" != 0 ]; then
  echo "asm-skips: FAIL -- the self-test did not hold; no unit was checked" >&2
  exit 1
fi
echo "asm-skips: selftest ok -- 0, 1 and 2 dropped constructs parse as 0, 1 and 2 rows,"
echo "  and the compiler's own header agrees with the row count in each"

# ---- 1. the pinned units -------------------------------------------------------------------
if [ ! -f "$PIN" ]; then
  echo "asm-skips: FAIL -- no manifest at $PIN" >&2
  exit 1
fi
units="$(grep -v '^#' "$PIN" | grep -v '^[[:space:]]*$' | cut -f1 | sort -u)"
if [ -z "$units" ]; then
  echo "asm-skips: FAIL -- $PIN lists no unit; an empty manifest demands nothing" >&2
  exit 1
fi

total_now=0
for unit in $units; do
  src="$ROOT/$unit"
  if [ ! -f "$src" ]; then
    echo "asm-skips: FAIL -- $unit is in the manifest and not in the tree" >&2
    rc=1; continue
  fi
  ( cd "$ROOT" && HOLYC_ASM_SKIPS=1 HOLYC_PRINT_SIZE=1 HOLYC_INCLUDE_ROOT="$ROOT" \
      "$COMPILER" "$src" -o "$T/u.o" >"$T/u.out" 2>"$T/u.err" )
  crc=$?
  # A FAILED COMPILE DROPS NOTHING, so "0 rows" would read as a clean unit. Both the exit
  # status and real emitted code are asserted before the rows are believed at all.
  if [ "$crc" != 0 ]; then
    echo "asm-skips: FAIL -- $unit did not compile (rc=$crc); its drop count means nothing" >&2
    tail -5 "$T/u.err" | sed 's/^/    /' >&2
    rc=1; continue
  fi
  size="$(sed -n 's/^Code size: \([0-9][0-9]*\) bytes/\1/p' "$T/u.out" | head -1)"
  if [ -z "$size" ] || [ "$size" -le 0 ] 2>/dev/null; then
    echo "asm-skips: FAIL -- $unit emitted no code, so it dropped nothing for a second reason" >&2
    rc=1; continue
  fi

  parse_skips "$T/u.err" "$T/u.rows"
  nrows="$(count_rows "$T/u.rows")"
  if [ "$hdr_n" != "$nrows" ]; then
    echo "asm-skips: FAIL -- $unit: the compiler says $hdr_n dropped construct(s) and this" >&2
    echo "  script parsed $nrows row(s). The report's wording and this parser have diverged." >&2
    rc=1; continue
  fi
  total_now=$((total_now + nrows))

  # the set as it is now, keyed without line numbers
  : > "$T/now.tsv"
  while IFS=$'\t' read -r f rest; do
    [ -n "$f" ] || continue
    printf '%s\t%s\n' "$f" "$(split_construct "$rest")" >> "$T/now.tsv"
  done < "$T/u.rows"
  sort "$T/now.tsv" > "$T/now.sorted"
  awk -F'\t' -v u="$unit" '$1==u {print $2"\t"$3"\t"$4}' "$PIN" | sort > "$T/pin.sorted"

  newrows="$(comm -23 "$T/now.sorted" "$T/pin.sorted")"
  gone="$(comm -13 "$T/now.sorted" "$T/pin.sorted")"
  npin="$(count_rows "$T/pin.sorted")"
  if [ -n "$newrows" ]; then
    echo "asm-skips: FAIL -- $unit: REGRESSION, construct(s) dropped that the manifest does not list:" >&2
    echo "$newrows" | sed 's/^/    /' >&2
    echo "  That code is NOT in the image. Fix it, or -- if the drop is intended -- add the row" >&2
    echo "  to tests/asm_skips.tsv in the same commit, so the next reader sees it was a choice." >&2
    rc=1
  fi
  if [ -n "$gone" ]; then
    echo "asm-skips: FAIL -- $unit: PROGRESS, the manifest lists construct(s) no longer dropped:" >&2
    echo "$gone" | sed 's/^/    /' >&2
    echo "  Delete those rows from tests/asm_skips.tsv. This fails on purpose: a manifest that" >&2
    echo "  keeps rows for drops that stopped happening would welcome them back in silence." >&2
    rc=1
  fi
  if [ -z "$newrows" ] && [ -z "$gone" ]; then
    printf 'asm-skips: ok %-46s %2d dropped construct(s), all pinned\n' "$unit" "$nrows"
  fi
  [ "$npin" = "$nrows" ] || true
done

if [ "$rc" = 0 ]; then
  echo "asm-skips: OK -- $total_now dropped construct(s) across the pinned units, every one"
  echo "  of them named in tests/asm_skips.tsv. The number may go DOWN; a row that appears or"
  echo "  disappears without the manifest changing with it is a failure either way."
else
  echo "asm-skips: FAIL" >&2
fi
exit $rc
