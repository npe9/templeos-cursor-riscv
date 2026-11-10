#!/bin/bash
# NEGATIVE CONTROLS FOR THE TWO 32-BIT (PAIR) ARMS' INTEGER LOWERINGS.
#
# `make cross-exec-oracle` says the arms AGREE with rv64. It cannot say that agreement is
# load-bearing: a lowering that is right by accident, or a corpus that cannot see a register,
# both read as green. Each control below breaks ONE thing on purpose and requires the named
# case to go RED on the named arm.
#
# THREE THINGS THIS SCRIPT EXISTS TO GET RIGHT, each learned by getting it wrong first:
#
#  1. CONTROL 0 MUST PASS. A suite of "it failed" controls is equally consistent with a runner
#     that can only ever report failure. The first control here breaks nothing and requires a
#     PASS; if it is red, every verdict below it is void.
#  2. THE VERDICT IS READ FROM THE NAMED CASE'S LINE, NOT FROM THE FIRST LINE OF THE RUN. The
#     oracle's CASE filter is a PREFIX glob: `params` also selects x_params_addr.hc, which m68k
#     refuses for an unrelated and intended reason. Reading `head -1` reported RED for two
#     parameter-width mutations before either had been shown to matter.
#  3. THE MUTATION MUST BE SHOWN TO HAVE APPLIED. A `str.replace` whose anchor has drifted
#     changes nothing, the suite then runs on clean code, and it comes back GREEN -- which
#     reads exactly like "the control did not fire".
#
# The backends are snapshotted to a temp directory and restored from it, NOT from git: an
# earlier version restored with `git checkout --` and deleted an entire uncommitted lowering
# between the first control and the second.
#
# Hand-run (it is slow, and it is SUPPOSED to print failures):  make pair-arm-controls
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$ROOT" || exit 1
A=host/backend/arm32/be_arm32.c
K=host/backend/m68k/be_m68k.c
SNAP="$(mktemp -d "${TMPDIR:-/tmp}/pairctl.XXXXXX")" || exit 1
cleanup() { cp "$SNAP/be_arm32.c" "$A"; cp "$SNAP/be_m68k.c" "$K"; rm -rf "$SNAP"; make -s >/dev/null 2>&1; }
trap cleanup EXIT INT TERM
cp "$A" "$SNAP/be_arm32.c"; cp "$K" "$SNAP/be_m68k.c"

fail=0; ran=0
changed() { { diff "$SNAP/be_arm32.c" "$A"; diff "$SNAP/be_m68k.c" "$K"; } | grep -c '^[<>]'; }

# run <want: pass|fire> <name> <arm> <case-glob> <case-file>
run() {
  local want="$1" name="$2" arm="$3" sel="$4" file="$5" n all line verdict
  n=$(changed)
  if [ "$want" = fire ] && [ "$n" -eq 0 ]; then
    printf '%-26s MUTATION DID NOT APPLY -- the anchor has drifted\n' "$name"; fail=1; return
  fi
  if [ "$want" = pass ] && [ "$n" -ne 0 ]; then
    printf '%-26s CONTROL 0 RAN ON A MUTATED TREE (%s changed lines)\n' "$name" "$n"; fail=1; return
  fi
  if ! make -s >/dev/null 2>&1; then
    printf '%-26s did not build\n' "$name"; fail=1
    cp "$SNAP/be_arm32.c" "$A"; cp "$SNAP/be_m68k.c" "$K"; return
  fi
  rm -rf build/execoracle
  all=$(ARMS="$arm" tests/scripts/run_exec_oracle.sh "$sel" 2>&1)
  line=$(printf '%s\n' "$all" | grep -E "(^| )${file}" | head -1)
  ran=$((ran + 1))
  if [ -z "$line" ]; then
    printf '%-26s NO %s LINE -- this control measured nothing\n' "$name" "$file"; fail=1
  else
    case "$line" in *"$arm ok"*) verdict=pass ;; *) verdict=fire ;; esac
    if [ "$verdict" = "$want" ]; then
      printf '%-26s %s (as required)\n' "$name" "$([ "$want" = fire ] && echo RED || echo GREEN)"
    else
      printf '%-26s WRONG WAY: wanted %s, got %s\n' "$name" "$want" "$verdict"; fail=1
    fi
    printf '      %s\n' "$line"
  fi
  cp "$SNAP/be_arm32.c" "$A"; cp "$SNAP/be_m68k.c" "$K"
}

mut() { python3 -I -c '
import sys
p, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
t = open(p).read()
if t.count(old) < 1:
    sys.exit(0)          # run() reports the no-op; exiting nonzero here would hide which one
open(p, "w").write(t.replace(old, new, 1))
' "$@"; }

echo "pair-arm-controls: control 0 first -- if it is RED, nothing below it means anything"
run pass "0-baseline-arm32"  arm32 div      "x_div\.hc"
run pass "0-baseline-m68k"   m68k  params   "x_params\.hc"

# ── the 64-bit divide ───────────────────────────────────────────────────────────────────────
mut "$A" '                    ic->ic_code == IC_DIV || ic->ic_code == IC_MOD))' '                    0))'
run fire "a32-divide-unsigned"  arm32 div "x_div\.hc"
mut "$A" 'A32MemImm(b, p, r, M_SCR3, M_SP, want_rem ? 0 : 4, 1);' 'A32MemImm(b, p, r, M_SCR3, M_SP, 4, 1);'
run fire "a32-rem-sign-of-quot"  arm32 div "x_div\.hc"
mut "$A" 'A32AddSubReg(b, p, r, M_R1,    M_R1,    M_R1,    0, 1, 1);' 'A32AddSubReg(b, p, r, M_R1,    M_R1,    M_R1,    0, 1, 0);'
run fire "a32-rem-hi-carry-lost" arm32 div "x_div\.hc"
mut "$K" 'M68ShiftL(b, p, r, K_SH_ROX, 1, 1, 1, K_SCR3HI);' 'M68ShiftL(b, p, r, K_SH_LS, 1, 1, 1, K_SCR3HI);'
run fire "k-rem-hi-roxl-to-lsl"  m68k  div "x_div\.hc"
mut "$K" 'M68AddSubDD(b, p, r, K_SCR3LO, K_SCR0LO, 0);      /* add.l  d3,d6 -- put it back         */
  M68AddSubXDD(b, p, r, K_SCR3HI, K_SCR0HI, 0);     /* addx.l d2,d5                        */' 'M68TstL(b, p, r, K_D7);
  M68TstL(b, p, r, K_D7);'
run fire "k-divide-no-add-back"  m68k  div "x_div\.hc"
mut "$K" '                  ic->ic_code == IC_DIV || ic->ic_code == IC_MOD))' '                  0))'
run fire "k-divide-unsigned"     m68k  div "x_div\.hc"

# ── ++ and -- ───────────────────────────────────────────────────────────────────────────────
mut "$A" '      int post = (ic->ic_code == IC__PP || ic->ic_code == IC__MM);' '      int post = !(ic->ic_code == IC__PP || ic->ic_code == IC__MM);'
run fire "a32-post-pre-swapped"  arm32 incdec "x_incdec\.hc"
mut "$K" '      int post = (ic->ic_code == IC__PP || ic->ic_code == IC__MM);' '      int post = !(ic->ic_code == IC__PP || ic->ic_code == IC__MM);'
run fire "k-post-pre-swapped"    m68k  incdec "x_incdec\.hc"

# ── compound assignment ─────────────────────────────────────────────────────────────────────
mut "$A" '      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);          /* [addr, rhs, value]          */
      A32MemImm(b, p, r, M_SCR0, M_SP, g_slot, 1);        /* the rhs, copied up          */
      A32MemImm(b, p, r, M_SCR1, M_SP, g_slot + 4, 1);
      A32PushPair(b, p, r, psd, M_SCR0, M_SCR1);          /* [addr, rhs, value, rhs]     */' '      A32MemImm(b, p, r, M_SCR0, M_SP, 0, 1);
      A32MemImm(b, p, r, M_SCR1, M_SP, 4, 1);
      A32PushPair(b, p, r, psd, M_SCR0, M_SCR1);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);'
run fire "a32-compound-reversed" arm32 compound "x_compound\.hc"
mut "$A" '      A32MemImm(b, p, r, M_SCR2, M_SP, g_slot, 1);        /* the address AGAIN           */' '      /* MUTATION: the lvalue address is held across the operation instead of re-read. */'
run fire "a32-lvalue-addr-held"  arm32 compound "x_compound\.hc"

# ── m68k's parameter width ──────────────────────────────────────────────────────────────────
mut "$K" '            KTypedStore(b, p, r, K_SCR0LO, K_SCR0HI, K_FP, dst, w))' '            KTypedStore(b, p, r, K_SCR0LO, K_SCR0HI, K_FP, dst, RT_I64))'
run fire "k-blind-8-byte-copy"   m68k  params "x_params\.hc"
mut "$K" 'static U8 KLeaConsumerWidth(CIntermediateCode *lea) {' 'static U8 KLeaConsumerWidth(CIntermediateCode *lea) {
  if (lea) return RT_I64;'
run fire "k-lea-width-always-i64" m68k params "x_params\.hc"

echo "pair-arm-controls: $ran control(s) ran"
if [ "$(changed)" -ne 0 ]; then echo "pair-arm-controls: TREE NOT RESTORED"; fail=1; fi
[ "$fail" -eq 0 ] && echo "pair-arm-controls: OK — every control behaved as required" \
                  || echo "pair-arm-controls: FAIL"
exit "$fail"
