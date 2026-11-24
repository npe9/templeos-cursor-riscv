#!/bin/bash
# NEGATIVE CONTROLS FOR THE NON-REFERENCE BACKENDS' LOWERINGS.
#
# rv64 is the oracle's reference and is covered by the rest of the suite; these controls are
# for the four arms that have to AGREE with it -- today arm32, m68k and x86-64, which are the
# three whose lowerings have cost a real bug. An arm with no section here is not exempt, only
# not yet written up.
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
# NOT COVERED HERE, AND SAID SO RATHER THAN LEFT TO BE NOTICED: the frontend half of m68k's
# parameter widths (`CHashFun.param_raw_type[]`, filled in host/parser.c) has no control,
# because this script snapshots and rebuilds only the three backend files and parser.c is
# shared with other work. The two `k-declared-width-*` controls below break the BACKEND's
# reading of that array, which is the half this file owns; a wrong value written INTO it
# would be caught by the cross-check those controls exercise, but only the cross-check is
# tested here, not the writer.
#
# The backends are snapshotted to a temp directory and restored from it, NOT from git: an
# earlier version restored with `git checkout --` and deleted an entire uncommitted lowering
# between the first control and the second.
#
# Hand-run (it is slow, and it is SUPPOSED to print failures):  make backend-controls
#
# An optional argument runs only the controls whose NAME contains it -- `run_backend_controls.sh
# x86` while writing one. The baselines always run, because a subset of a suite that can only
# report failure has the same defect as the whole of one. A filtered run says so in its last
# line and is not a substitute for the unfiltered one.
set -u
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
cd "$ROOT" || exit 1
A=host/backend/arm32/be_arm32.c
K=host/backend/m68k/be_m68k.c
X=host/backend/x86/be_x86.c
B=host/backend/arm64/be_arm64.c
# host/compiler.c IS SNAPSHOTTED. The neutral IC walk now carries one thing
# every backend depends on and no backend can see -- FlagParkGuard, which withdraws the frame
# size for a function that parks interrupt flags. Leaving it outside this file would have left
# the single most load-bearing line of the system-op group with no control at all.
C=host/compiler.c
# host/parser.c is too, for ONE line: the IC_ENTER snapshot of a function's parameter types,
# which only the big-endian prologue reads and only a function defined twice can get wrong.
P=host/parser.c
# The per-ISA GetRSP/GetRBP bodies (Kernel/Arch/<isa>/ArchStack.HC): raw bytes no backend reads,
# so a wrong one is invisible to every control above. Four files share one BASENAME, which is
# why the snapshot below is keyed by the whole path.
G=Kernel/Arch/x86_64/ArchStack.HC
H=Kernel/Arch/arm64/ArchStack.HC
I=Kernel/Arch/arm32/ArchStack.HC
J=Kernel/Arch/m68k/ArchStack.HC
L=Kernel/Arch/x86_64/ArchCall.HC
M=Kernel/Arch/arm64/ArchCall.HC
N=Kernel/Arch/arm32/ArchCall.HC
O=Kernel/Arch/m68k/ArchCall.HC
# rv32's own bodies (Kernel/Arch/riscv32/): RISC-V assembly, but a pair arm.
Q=Kernel/Arch/riscv32/ArchStack.HC
R=Kernel/Arch/riscv32/ArchCall.HC
S=Kernel/Arch/x86_64/ArchF64.HC
T=Kernel/Arch/arm64/ArchF64.HC
U=Kernel/Arch/arm32/ArchF64.HC
V=Kernel/Arch/m68k/ArchF64.HC
W=Kernel/Arch/riscv32/ArchF64.HC
FILES="$A $K $X $B $C $P $G $H $I $J $L $M $N $O $Q $R $S $T $U $V $W"
SNAP="$(mktemp -d "${TMPDIR:-/tmp}/bectl.XXXXXX")" || exit 1
snapname() { printf '%s' "$1" | tr / _; }
restore() { local f; for f in $FILES; do cp "$SNAP/$(snapname "$f")" "$f"; done; }
cleanup() { restore; rm -rf "$SNAP"; make -s >/dev/null 2>&1; }
trap cleanup EXIT INT TERM
for f in $FILES; do cp "$f" "$SNAP/$(snapname "$f")"; done

SEL="${1:-}"
fail=0; ran=0; skipped=0
changed() { local f n=0; for f in $FILES; do
    n=$((n + $(diff "$SNAP/$(snapname "$f")" "$f" | grep -c '^[<>]'))); done; echo "$n"; }

# run <want: pass|fire> <name> <arm> <case-glob> <case-file>
run() {
  local want="$1" name="$2" arm="$3" sel="$4" file="$5" n all line verdict
  if [ -n "$SEL" ] && [ "$want" = fire ]; then
    case "$name" in
      *"$SEL"*) ;;
      *) skipped=$((skipped + 1)); restore; return ;;
    esac
  fi
  n=$(changed)
  if [ "$want" = fire ] && [ "$n" -eq 0 ]; then
    printf '%-26s MUTATION DID NOT APPLY -- the anchor has drifted\n' "$name"; fail=1; return
  fi
  if [ "$want" = pass ] && [ "$n" -ne 0 ]; then
    printf '%-26s CONTROL 0 RAN ON A MUTATED TREE (%s changed lines)\n' "$name" "$n"; fail=1; return
  fi
  if ! make -s >/dev/null 2>&1; then
    printf '%-26s did not build\n' "$name"; fail=1
    restore; return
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
  restore
}

mut() { python3 -I -c '
import sys
p, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
t = open(p).read()
if t.count(old) < 1:
    sys.exit(0)          # run() reports the no-op; exiting nonzero here would hide which one
open(p, "w").write(t.replace(old, new, 1))
' "$@"; }

# ── PREFLIGHT: EVERY ANCHOR MUST MATCH EXACTLY ONCE ────────────────────────────────────────
#
# mut() replaces only the FIRST occurrence and is satisfied by a count of one OR MORE, so an
# anchor that matches twice silently mutates whichever site comes first in the FILE rather
# than the site its comment names.
#
# That is not hypothetical. Hoisting the I64<->F64 conversion into A32ConvertSlot put its
# `(v ^ m) - m` sign fixup ABOVE `case IC_FNEG:`, and a32-fneg-wrong-half's anchor was that
# one line -- so it would have mutated the CONVERSION. It would still have gone RED, because
# the case it checks converts as well, and the suite would have stayed green while the control
# measured something else. A control that cannot fail for its own reason is worse than no
# control, so this refuses to run until every anchor is unique.
if ! python3 -I - "$ROOT" <<'PYEOF'
import sys, os
root = sys.argv[1]
files = {'A': 'host/backend/arm32/be_arm32.c', 'K': 'host/backend/m68k/be_m68k.c',
         'X': 'host/backend/x86/be_x86.c',     'B': 'host/backend/arm64/be_arm64.c',
         'C': 'host/compiler.c',               'P': 'host/parser.c',
         'G': 'Kernel/Arch/x86_64/ArchStack.HC', 'H': 'Kernel/Arch/arm64/ArchStack.HC',
         'I': 'Kernel/Arch/arm32/ArchStack.HC',  'J': 'Kernel/Arch/m68k/ArchStack.HC',
         'L': 'Kernel/Arch/x86_64/ArchCall.HC',  'M': 'Kernel/Arch/arm64/ArchCall.HC',
         'N': 'Kernel/Arch/arm32/ArchCall.HC',   'O': 'Kernel/Arch/m68k/ArchCall.HC',
         'Q': 'Kernel/Arch/riscv32/ArchStack.HC', 'R': 'Kernel/Arch/riscv32/ArchCall.HC',
         'S': 'Kernel/Arch/x86_64/ArchF64.HC',   'T': 'Kernel/Arch/arm64/ArchF64.HC',
         'U': 'Kernel/Arch/arm32/ArchF64.HC',    'V': 'Kernel/Arch/m68k/ArchF64.HC',
         'W': 'Kernel/Arch/riscv32/ArchF64.HC'}
text = {k: open(os.path.join(root, v), encoding='latin-1').read() for k, v in files.items()}
src = open(os.path.join(root, 'tests/scripts/run_backend_controls.sh')).read()

def read_sq(s, i):            # s[i] is the opening quote; shell spells an inner quote '\''
    i += 1; out = []
    while True:
        j = s.index("'", i); out.append(s[i:j])
        if s[j:j+4] == "'\\''":
            out.append("'"); i = j + 4; continue
        return ''.join(out), j + 1

i = 0; bad = []; n = 0
while True:
    # A REAL NEWLINE, so this scan cannot match its own source: the two characters in this
    # file are a backslash and an n, not the newline a `mut` call is preceded by. Without it
    # the preflight found the literal below, read the next character as an arm letter, and
    # died with KeyError: "'" -- a checker whose first victim was itself.
    k = src.find('\nmut "$', i)
    if k < 0: break
    var = src[k+7]
    q = src.index("'", k)
    old, q = read_sq(src, q)
    while src[q] == ' ': q += 1
    _new, q = read_sq(src, q)
    rl = src.index('\nrun ', q)
    name = src[rl+1:src.index('\n', rl+1)].split('"')[1]
    c = text[var].count(old); n += 1
    if c != 1:
        bad.append((name, files[var], c, old.split('\n')[0].strip()[:62]))
    i = q
for name, path, c, first in bad:
    print('backend-controls: ANCHOR NOT UNIQUE  %-26s matches %d time(s) in %s' % (name, c, path))
    print('backend-controls:   first line: %s' % first)
if bad:
    print('backend-controls: %d of %d anchors would mutate an unintended site -- refusing to run' % (len(bad), n))
    sys.exit(1)
print('backend-controls: preflight OK -- all %d anchors match exactly once' % n)
PYEOF
then
  echo "backend-controls: FAIL (anchor preflight)"
  exit 1
fi

echo "backend-controls: control 0 first -- if it is RED, nothing below it means anything"
run pass "0-baseline-arm32"  arm32 div      "x_div\.hc"
run pass "0-baseline-m68k"   m68k  params   "x_params\.hc"
run pass "0-baseline-x86"    x86-64 call    "x_call_args8\.hc"
run pass "0-baseline-arm64"  arm64 float    "x_float\.hc"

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
# An UNREFERENCED narrow parameter: "nothing read it" is not a width, so the declared one must
# answer it. Restoring the old RT_I64 default makes x_params.hc's unused-U8 rows refuse again.
mut "$K" '  return any ? seen : K_PW_UNREF;' '  return any ? seen : RT_I64;'
run fire "k-unref-param-as-i64"  m68k  params "x_params\.hc"
# The DECLARED width, which answers the three shapes the scan above cannot. x_params_addr.hc
# is the file made of exactly those shapes, so it is the one that must go red.
mut "$K" '  if (!f || !f->param_typed || i < 0 || i >= 16) return K_PW_UNKNOWN;' '  if (!f || !f->param_typed || i < 0 || i >= 16) return K_PW_UNKNOWN;
  if (f) return K_PW_UNKNOWN;'
run fire "k-declared-width-unused" m68k params_addr "x_params_addr\.hc"
mut "$K" '      return f->param_raw_type[i];' '      return RT_I32;'
run fire "k-declared-width-wrong"  m68k params_addr "x_params_addr\.hc"

# ── x86-64's stack arguments ────────────────────────────────────────────────────────────────
#
# Arguments seven and eight do not fit SysV's six integer registers, so this arm alone moves
# part of the block. The first of these is a mistake that WAS made and that the corpus caught;
# the rest are the other ways to get the same window wrong, including the frame-sizing bug
# that was latent behind the refusal this increment removed.
mut "$X" 'AddRegImm(b, p, r, X_SP, nreg * 8, 0);' 'AddRegImm(b, p, r, X_SP, X86_NARG * 8, 0);'
run fire "x86-frees-six-not-nreg"  x86-64 call "x_call\.hc"
mut "$X" 'LoadMem(b, p, r, X_SCR0, X_SP, (argc - 1 - (nreg + j)) * 8, RT_I64);' 'LoadMem(b, p, r, X_SCR0, X_SP, (nreg + j) * 8, RT_I64);'
run fire "x86-stack-args-reversed" x86-64 call_args8 "x_call_args8\.hc"
mut "$X" 'LoadMem(b, p, r, X_SCR0, X_BP, 8 + (i - X86_NARG) * 8, RT_I64);' 'LoadMem(b, p, r, X_SCR0, X_BP, (i - X86_NARG) * 8, RT_I64);'
run fire "x86-callee-skips-retaddr" x86-64 call_args8 "x_call_args8\.hc"
mut "$X" 'CallReg(b, p, r, argc > X86_NARG ? X_SCR1 : X_SCR0);' 'CallReg(b, p, r, X_SCR0);'
run fire "x86-indirect-tgt-clobber" x86-64 call_args8 "x_call_args8\.hc"
mut "$X" '  I64 rp = n > 8 ? 8 : n;' '  I64 rp = n > X86_NARG ? X86_NARG : n;'
run fire "x86-frame-sized-for-six" x86-64 call_args8 "x_call_args8\.hc"
# Arguments 9 and up (x_call_args12.hc). The callee reads them past the return address AND
# past arguments 7 and 8; the caller, at thirteen or more, must reverse the block before
# raising it, and raise it from the top down.
mut "$X" 'static I64 X86FpOff(I64 off) { return off >= 0 ? off + 8 + 2 * 8 : off; }' 'static I64 X86FpOff(I64 off) { return off >= 0 ? off + 2 * 8 : off; }'
run fire "x86-arg9-skips-retaddr"  x86-64 call_args12 "x_call_args12\.hc"
mut "$X" '    for (j = 0; j < nstack / 2; j++) {' '    for (j = 0; j < 0; j++) {'
run fire "x86-arg13-not-reversed"  x86-64 call_args12 "x_call_args12\.hc"
mut "$X" '    for (j = nstack - 1; j >= 0; j--) {' '    for (j = 0; j < nstack; j++) {'
run fire "x86-arg13-raised-upward" x86-64 call_args12 "x_call_args12\.hc"
# arm64 passes arguments 9 and up PACKED at an 8-byte stride (the frontend's offsets), not at
# its 16-byte eval slot, read from the right slot, and dropped after the call. The last is the
# one no value row sees: only row 0x1000's sp check after 64 calls carries it.
mut "$B" '    if (A64MemImm(b, p, r, A_SCR1, A_SP, argc * g_slot - blk + j * 8, 0)) return -1;' '    if (A64MemImm(b, p, r, A_SCR1, A_SP, argc * g_slot - blk + j * g_slot, 0)) return -1;'
run fire "a64-arg9-unpacked-stride" arm64 call_args12 "x_call_args12\.hc"
mut "$B" '    if (A64MemImm(b, p, r, A_SCR1, A_SP, (argc - 9 - j) * g_slot, 1)) return -1;' '    if (A64MemImm(b, p, r, A_SCR1, A_SP, (argc - 8 - j) * g_slot, 1)) return -1;'
run fire "a64-arg9-wrong-source"    arm64 call_args12 "x_call_args12\.hc"
mut "$B" '                                                : "call beyond +-128 MiB", ic->ic_code); }
      if (g_a64_drop) A64AddSubImm(b, p, r, A_SP, A_SP, g_a64_drop, 0);' '                                                : "call beyond +-128 MiB", ic->ic_code); }'
run fire "a64-arg9-block-not-dropped" arm64 call_args12 "x_call_args12\.hc"
# arm64's far PC-relative form (A64AdrFar). Its high half and its sign extension are zero
# and irrelevant in every case a few KiB long; x_far_data.hc puts a global past 1 MiB and
# takes a function address backwards, so each half of the form carries a row.
mut "$B" '  A64W(b, p, r, 0xF2A00000u | ((U32)((d >> 16) & 0xFFFF) << 5) | (U32)A_X16);  /* movk lsl16 */
' ''
run fire "a64-adrfar-no-high-half" arm64 far_data "x_far_data\.hc"
mut "$B" '  A64W(b, p, r, 0x8B20C000u | ((U32)A_X16 << 16) | ((U32)rd << 5) | (U32)rd);  /* add sxtw   */' '  A64W(b, p, r, 0x8B204000u | ((U32)A_X16 << 16) | ((U32)rd << 5) | (U32)rd);  /* add uxtw   */'
run fire "a64-adrfar-zero-extends" arm64 far_data "x_far_data\.hc"
# arm32 and m68k read arguments 9 and up in the caller's block, which their callers push
# argument 0 first -- the REVERSE of the frontend's fp+0, fp+8, ... -- and m68k's starts past
# jsr's 4-byte return address. m68k is big-endian, so a narrow stack parameter is converted in
# place or the body reads the slot's top byte: that control loses exactly the two narrow rows.
mut "$A" 'static I64 A32FpOff(I64 off) { return off >= 0 ? (g_a32_nparam - 9) * 8 - off : off; }' 'static I64 A32FpOff(I64 off) { return off; }'
run fire "a32-arg9-rv64-order"       arm32 call_args12 "x_call_args12\.hc"
mut "$K" 'static I64 KFpOff(I64 off) { return off >= 0 ? 4 + (g_k_nparam - 9) * 8 - off : off; }' 'static I64 KFpOff(I64 off) { return off >= 0 ? (g_k_nparam - 9) * 8 - off : off; }'
run fire "k-arg9-skips-retaddr"      m68k call_args12 "x_call_args12\.hc"
mut "$K" '        w = (wd != K_PW_UNKNOWN) ? wd : ws;' '        w = i >= 8 ? RT_I64 : (wd != K_PW_UNKNOWN) ? wd : ws;'
run fire "k-arg9-narrow-unconverted" m68k call_args12 "x_call_args12\.hc"
# A function defined twice: IC_ENTER must carry THIS definition's parameter types, not the
# shared hash entry the second definition rewrote. And a parameter whose address is the VALUE
# of a store (`*qq = &b`) must not take the store's pointer width as its own; that control
# refuses the case, which is the false refusal the fix removed.
mut "$P" '    enter_ic->ic_fun = snap;' '    enter_ic->ic_fun = func_hash;'
run fire "parse-enter-shares-entry"  m68k redef_params "x_redef_params\.hc"
mut "$K" '        if (!pushed) return K_PW_UNKNOWN;' ''
run fire "k-lea-value-as-address"    m68k redef_params "x_redef_params\.hc"
# arm32 frame offsets past a form's reach (A32FarBase): the halfword class reaches only 255,
# and a far base with its sign flipped is invisible to every by-name row -- loads and stores
# agree with each other in the caller's frame -- so only x_big_frame.hc's &-crossing rows
# (0x400, 0x800) carry it.
mut "$A" '    case RT_I8: case RT_I16: case RT_U16: reach = 0xFF;      break;  /* the split-nibble class */' '    case RT_I8: case RT_I16: case RT_U16: reach = 0xFFF;     break;  /* the split-nibble class */'
run fire "a32-half-reach-as-word"    arm32 big_frame "x_big_frame\.hc"
mut "$A" '  A32FrameAdj(b, p, r, M_SCR2, *rn, *off, 0);' '  A32FrameAdj(b, p, r, M_SCR2, *rn, *off, 1);'
run fire "a32-far-base-sign-flipped" arm32 big_frame "x_big_frame\.hc"

# ── F64 as a raw 64-bit pattern: the constant and the sign flip ─────────────────────────────
#
# THE FIRST FLOATING POINT ON FOUR ARMS, AND NOT ONE FP INSTRUCTION. F64 travels as its raw
# pattern in integer registers, so `IC_IMM_F64` is `IC_IMM_I64` and `IC_FNEG` is a flip of bit
# 63. These controls exist because x_float.hc's rows were chosen against specific wrong
# lowerings, and a row that cannot fail is worth nothing: each mutation below is one of those
# wrong lowerings, written out.
#
# arm64 joins the suite here -- it had no section before, which the header said was "not yet
# written up" rather than exempt.

# SET bit 63 instead of FLIPPING it. Every row but the double-negation one accepts this, which
# is why that row is in the file.
mut "$X" 'AluRegReg(b, p, r, 0x31, X_ACC, X_SCR0);' 'AluRegReg(b, p, r, 0x09, X_ACC, X_SCR0);'
run fire "x86-fneg-sets-not-flips" x86-64 float "x_float\.hc"
mut "$B" 'A64Logic(b, p, r, A64_EOR, A_ACC, A_ACC, A_SCR0);' 'A64Logic(b, p, r, A64_ORR, A_ACC, A_ACC, A_SCR0);'
run fire "a64-fneg-sets-not-flips" arm64 float "x_float\.hc"

# THE WRONG HALF OF THE PAIR. Bit 63 is bit 31 of the HIGH half, and the two pair arms put the
# high half in opposite registers (AAPCS r5, m68k d0). This is the control that makes 0.1's
# two distinct 32-bit halves load-bearing: with 1.5 or 2.0 the low half is zero and flipping
# its bit 31 would still be visible, but a value whose halves are equal would hide a swap.
mut "$A" '      A32MovImm(b, p, r, M_SCR2, 0x80000000u);
      A32DpReg(b, p, r, A32_AL, A32_EOR, 0, M_ACCHI, M_ACCHI, M_SCR2);' '      A32MovImm(b, p, r, M_SCR2, 0x80000000u);
      A32DpReg(b, p, r, A32_AL, A32_EOR, 0, M_ACC, M_ACC, M_SCR2);'
run fire "a32-fneg-wrong-half"     arm32 float "x_float\.hc"
mut "$K" 'M68LogicDD(b, p, r, K_LOG_EOR, K_ACCHI, K_SCR1);' 'M68LogicDD(b, p, r, K_LOG_EOR, K_ACCLO, K_SCR1);'
run fire "k-fneg-wrong-half"       m68k  float "x_float\.hc"

# DO NOT POP. rv64's IC_FNEG pops its operand when the eval stack has one and pushes the
# flipped value back; skipping the pop leaves the stack one deeper at every negation.
#
# THIS CONTROL USED TO RUN AGAINST x_float.hc AND STOPPED FIRING when IC_FNEG was given its
# missing push (3ag): with the push in place a missing pop leaves ACC holding the right value,
# and every x_float.hc row reads the result from ACC -- so only the DEPTH is wrong and nothing
# there looks at it. x_f64_conv.hc's `g = -FId(2.7)` has a CALL in its right-hand side, so the
# frontend pushes the destination address first and emits the [address, value] form of
# IC_ASSIGN (data=0 flags=0x0), which reads the eval STACK -- that is what makes an unbalanced
# stack visible. Kept as a reminder that a control's case is part of the
# control: this one went quiet without anyone touching it.
mut "$K" '      if (*psd > 0) KPopPair(b, p, r, psd, K_ACCHI, K_ACCLO);
      M68MoveImmToD(b, p, r, K_SCR1, 0x80000000u);' '      M68MoveImmToD(b, p, r, K_SCR1, 0x80000000u);'
run fire "k-fneg-no-pop"           m68k  f64_conv "x_f64_conv\.hc"

# AN F64 SLOT IS NOT EIGHT BYTES. Dropping the width row makes the arm REFUSE rather than
# answer wrongly, which is the behaviour worth keeping: x86-64 reaches the same answer through
# a silent 64-bit `default:` and so has no equivalent row to break.
mut "$B" 'case 0: case RT_I64: case RT_U64: case RT_F64:' 'case 0: case RT_I64: case RT_U64:'
run fire "a64-f64-slot-not-8"      arm64 float "x_float\.hc"

# ── the frame that does not fit an immediate ────────────────────────────────────────────────
#
# x_frame.hc has three deep-frame functions: Hole() at 1032 bytes, which is a HOLE in arm32's
# rotated-immediate encoding (1024 and 1040 both fit, 1032 does not); Past12() at 4800, which
# is past arm64's 12-bit add/sub immediate and holds two slots EXACTLY 4096 bytes apart; and
# Deep(), which is 4800 bytes AND CALLS, because a too-small allocation is invisible in a leaf
# -- fp is still right, every access is fp-relative, and nothing touches the memory below sp.

# THE REGISTER FORM CANNOT NAME SP. This is the bug these controls exist for, restored
# verbatim: `sub sp, sp, x10` through the shifted-register form assembles as `neg xzr, x10`,
# because register 31 is XZR in that form. It is silent -- the blob compiles, the other 24
# oracle cases still agree, and only the deep frame returns through a zero link register.
mut "$B" '  rt = rd == A_SP && hi && lo ? A_SCR1 : rd;' '  rt = rd;
  if (!A64AddSubImm(b, p, r, rd, rn, m, sub)) return 0;
  A64MovImm(b, p, r, A_SCR0, m);
  A64AddSubReg(b, p, r, rd, rn, A_SCR0, sub);
  return 0;'
run fire "a64-frame-sp-is-not-xzr" arm64 frame "x_frame\.hc"

# ONE IMMEDIATE IS NOT ENOUGH. Dropping the `LSL #12` half leaves the low 12 bits only, so a
# 4848-byte frame is allocated as 752 -- and it truncates the allocation and the addressing
# TOGETHER, which makes it self-consistent and very nearly invisible. Measured against five
# versions of x_frame.hc: two leaves checking the ENDS of their pads did not see it; adding a
# slot exactly 4096 bytes from pad[0] did not see it; adding a deep frame that CALLS did not
# see it. What sees it is Deep() WRITING AND SUMMING ALL 600 ELEMENTS -- and the sweep WITHOUT
# the call sees it too, so the sweep is the whole witness. An element index never enters the
# frame offset (the array base is computed, then index*8 is added as an integer), so truncation
# shifts the whole array uniformly and only a wide sweep walks off the end of the frame. Do not
# trim that loop to the two ends.
mut "$B" '  hi = m & ~(I64)0xFFF;' '  hi = 0;'
run fire "a64-frame-no-lsl12"      arm64 frame "x_frame\.hc"

# A LOCAL AT A NEGATIVE OFFSET IS THE NARROWEST ACCESS arm64 HAS. `stur`/`ldur` reach -256..255 and
# the scaled form is unsigned, so every local past a 256-byte frame needs its address
# computed. Removing that fallback refuses instead of answering, which is still RED.
mut "$B" '  if (A64FrameAdj(b, p, r, A_SCR1, A_FP, off, 0)) return 1;
  return A64TypedMem(b, p, r, rt, A_SCR1, 0, load, pty);' '  return 1;'
run fire "a64-framemem-no-addr"    arm64 frame "x_frame\.hc"

# THE arm32 HOLE, not a boundary: an A32 immediate is an 8-bit value rotated by an even amount,
# so 1032 is unrepresentable while 1024 and 1040 are. Without the register-form fallback
# A32AddSubImm emits NOTHING and reports it, and the frame is simply never allocated -- on
# this arm the register form is legal, because r13 is an ordinary data-processing register.
mut "$A" '  if (!A32AddSubImm(b, p, r, rd, rn, imm, sub)) return;
  A32MovImm(b, p, r, M_SCR2, (U32)(imm < 0 ? -imm : imm));
  A32AddSubReg(b, p, r, rd, rn, M_SCR2, imm < 0 ? !sub : sub, 0, 0);' '  A32AddSubImm(b, p, r, rd, rn, imm, sub);'
run fire "a32-frame-imm-only"      arm32 frame "x_frame\.hc"

# ── I64 <-> F64 conversion ──────────────────────────────────────────────────────────────────
#
# x_f64_conv.hc is the only case that reaches these, and its rows were chosen against exactly
# the mistakes below. Two arms run a hardware instruction and two assemble the answer out of
# 32-bit pieces, so the same rows test two quite different lowerings.

# THE SLOT STRIDE IS NOT EIGHT ON THIS ARM. arm64 pushes 16 bytes a slot; the reference
# lowering hard-codes `slot * 8`. Only a conversion addressing slot 1 can see it, which the
# frontend emits at ONE site -- the left operand of an F64 binary op.
mut "$B" '      I64 off = ic->ic_data * g_slot;' '      I64 off = ic->ic_data * 8;'
run fire "a64-slot-stride-8"       arm64 f64_conv "x_f64_conv\.hc"

# ROUND-TO-NEAREST INSTEAD OF TOWARD ZERO. FCVTNS differs from FCVTZS only in `rmode`, and
# only on values with a fractional part -- which is why 2.7 and -2.7 are rows and 2.5 is not.
mut "$B" '#define A64_FCVTZS   0x9E780000u' '#define A64_FCVTZS   0x9E600000u'
run fire "a64-cvt-rounds"          arm64 f64_conv "x_f64_conv\.hc"

# A 32-BIT CONVERT. Clearing `sf` leaves a legal instruction that agrees on every value below
# 2^31, which is most of what a casual test would contain.
mut "$B" '#define A64_SCVTF    0x9E620000u' '#define A64_SCVTF    0x1E620000u'
run fire "a64-cvt-32-bit"          arm64 f64_conv "x_f64_conv\.hc"

# THE SAME MISTAKE ON x86-64, WHERE IT IS A PREFIX: without REX.W, cvtsi2sd converts a 32-bit
# integer. There is no encoder catalog for this arm, so running is the only check it has.
mut "$X" 'static void Cvtsi2sd(U8 *b, U8 **p, I64 *r, int x, int g)   { SseRegReg(b, p, r, 0xF2, 0x2A, 1, x, g); }' 'static void Cvtsi2sd(U8 *b, U8 **p, I64 *r, int x, int g)   { SseRegReg(b, p, r, 0xF2, 0x2A, 0, x, g); }'
run fire "x86-cvt-no-rexw"         x86-64 f64_conv "x_f64_conv\.hc"

# cvtsd2si WITHOUT THE EXTRA t ROUNDS. One opcode byte apart.
mut "$X" 'SseRegReg(b, p, r, 0xF2, 0x2C, 1, g, x); }' 'SseRegReg(b, p, r, 0xF2, 0x2D, 1, g, x); }'
run fire "x86-cvt-rounds"          x86-64 f64_conv "x_f64_conv\.hc"

# THE LOW HALF IS UNSIGNED. Converting it as signed subtracts 2^32 whenever bit 31 is set,
# which no value below 2^31 can show -- hence the 0xFFFFFFFF and -2147483648 rows.
mut "$A" '    A32VcvtF64Int(b, p, r, 2, 8, 0);                      /* d2 = (double)(u32)lo */' '    A32VcvtF64Int(b, p, r, 2, 8, 1);                      /* d2 = (double)(u32)lo */'
run fire "a32-lo-half-signed"      arm32 f64_conv "x_f64_conv\.hc"

# VCVTR ROUNDS, VCVT TRUNCATES: one bit apart on this arm too.
mut "$A" '  A32W(b, p, r, 0xEEBC0BC0u | (((U32)sd >> 1) << 12)' '  A32W(b, p, r, 0xEEBC0B40u | (((U32)sd >> 1) << 12)'
run fire "a32-cvt-rounds"          arm32 f64_conv "x_f64_conv\.hc"

# AND THE OTHER DIRECTION IS UNSIGNED TOO. a32-lo-half-signed above covers I64 -> F64; this is
# F64 -> I64, where BOTH extractions go through vcvt.U32.f64 (opc2 = 100). The signed form is
# one bit away (opc2 = 101, 0xEEBD), and it saturates instead of wrapping, so it loses every
# row whose low half has bit 31 set -- and -2^63, whose HIGH half is 2^31. Predicted before
# running and then measured: exactly 0x20000, 0x40000 and 0x100000 drop, for 0x09FFFF.
mut "$A" '  A32W(b, p, r, 0xEEBC0BC0u | (((U32)sd >> 1) << 12)' '  A32W(b, p, r, 0xEEBD0BC0u | (((U32)sd >> 1) << 12)'
run fire "a32-cvt-signed-i64"      arm32 f64_conv "x_f64_conv\.hc"

# THE 68k HAS NO UNSIGNED CONVERT AT ALL, so its low half goes through two 16-bit pieces.
# Doing it in one signed piece is the shortcut that looks right and loses bit 31.
mut "$K" '    M68MoveDD(b, p, r, K_SCR0LO, K_ACCLO);
    M68MoveImmToD(b, p, r, K_SCR1, 16);' '    M68MoveDD(b, p, r, K_SCR0LO, K_ACCLO);
    M68MoveImmToD(b, p, r, K_SCR1, 0);'
run fire "k-lo-half-one-piece"     m68k  f64_conv "x_f64_conv\.hc"

# AND THE HIGH HALF PEELS TOO, for the same reason one power of two further up: `fmove.l` is
# signed, so a high half of 2^31 does not fit either. This mutation is the OBVIOUS shape --
# take the whole high half in one signed piece -- which is right for every value whose
# magnitude is below 2^63 and wrong for exactly one that is not. It should therefore drop the
# 0x100000 row and NOTHING else; a fire that drops more rows means the peel is broken, not
# that this row guards the high half, so the expected value is recorded here: 0x0FFFFF.
mut "$K" '    M68FpRR(b, p, r, K_FOP_MOVE, 0, 1);
    M68FpScale(b, p, r, 1, -48);
    M68FpToEa(b, p, r, K_FMT_L, 1, EA_D(K_ACCHI));           /* c3, at most 2^15 */
    M68FpFromEa(b, p, r, K_FMT_L, K_FOP_MOVE, 1, EA_D(K_ACCHI));
    M68FpScale(b, p, r, 1, 48);
    M68FpRR(b, p, r, K_FOP_SUB, 1, 0);
    M68FpRR(b, p, r, K_FOP_MOVE, 0, 1);
    M68FpScale(b, p, r, 1, -32);
    M68FpToEa(b, p, r, K_FMT_L, 1, EA_D(K_SCR0LO));          /* c2 */
    M68FpFromEa(b, p, r, K_FMT_L, K_FOP_MOVE, 1, EA_D(K_SCR0LO));
    M68FpScale(b, p, r, 1, 32);
    M68FpRR(b, p, r, K_FOP_SUB, 1, 0);
    M68MoveImmToD(b, p, r, K_SCR1, 16);
    M68ShiftL(b, p, r, K_SH_LS, 1, 0, K_SCR1, K_ACCHI);      /* lsl.l d4,d0 */
    M68LogicDD(b, p, r, K_LOG_OR, K_ACCHI, K_SCR0LO);        /* hi = c3:c2 */' '    M68FpRR(b, p, r, K_FOP_MOVE, 0, 1);
    M68FpScale(b, p, r, 1, -32);
    M68FpToEa(b, p, r, K_FMT_L, 1, EA_D(K_ACCHI));
    M68FpFromEa(b, p, r, K_FMT_L, K_FOP_MOVE, 1, EA_D(K_ACCHI));
    M68FpScale(b, p, r, 1, 32);
    M68FpRR(b, p, r, K_FOP_SUB, 1, 0);
    M68MoveImmToD(b, p, r, K_SCR1, 16);'
run fire "k-hi-half-one-piece"     m68k  f64_conv "x_f64_conv\.hc"

# THE ROUNDING MODE IS THE INSTRUCTION HERE. Without the FPCR change, `fmove.l fpN,Dn` rounds
# to nearest, because this arm has no truncating form that a 68040 implements in hardware.
mut "$K" 'M68FpSetRound(b, p, r, K_FPCR_RZ);                       /* truncate toward zero */' '/* control: no RZ */'
run fire "k-cvt-rounds"            m68k  f64_conv "x_f64_conv\.hc"

# THE SIGN IS READ BEFORE THE HIGH HALF IS REUSED. Moving that load after the result is built
# reads the RESULT's high half instead of the operand's.
mut "$K" '    M68LoadDFromDisp(b, p, r, K_SCR0HI, K_A7, off);          /* the sign, BEFORE it is reused */
    M68MoveImmToD(b, p, r, K_SCR1, 31);
    M68ShiftL(b, p, r, K_SH_AS, 0, 0, K_SCR1, K_SCR0HI);     /* asr.l d4,d2 -> mask */
    M68FpRR(b, p, r, K_FOP_ABS, 0, 0);' '    M68FpRR(b, p, r, K_FOP_ABS, 0, 0);
    M68MoveImmToD(b, p, r, K_SCR1, 31);'
run fire "k-sign-read-too-late"    m68k  f64_conv "x_f64_conv\.hc"

# IC_FNEG PUSHES -- the push is in EmitF64Op's shared tail, after the if/else. A version that
# stops at the flip is MEASURED to leave x_float.hc green at 0x1F: every negation there is
# `a = -a`, assigned through ICF_FRAME_SLOT, whose lowering pops the value only if the stack is
# non-empty and otherwise uses ACC -- it is written to tolerate exactly this. It REFUSES on
# x_f64_conv.hc's `g = -FId(2.7)`, whose RHS contains a CALL, so the frontend evaluates the
# destination address first and the general form demands [address, value].
mut "$B" '      A64Push(b, p, r, psd, A_ACC);
      break;

    /* THE CONVERSION ADDRESSES AN EVAL SLOT' '      break;

    /* THE CONVERSION ADDRESSES AN EVAL SLOT'
run fire "a64-fneg-does-not-push"  arm64 f64_conv "x_f64_conv\.hc"

# ── the rest of the binary group, and the six comparisons ───────────────────────────────────

# OPERAND ORDER. FADD and FMUL cannot see this at all; FSUB and FDIV are the only ICs in the
# corpus that can, which is why x_f64_arith.hc checks BOTH orders of every pair. Predicted
# before running: the four FSUB rows, the four FDIV rows and the two non-commutative argument
# rows drop, leaving the FADD and FMUL rows -- 0x1070 of 0x3FFF.
mut "$B" '      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD0, A_ACC);
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD1, A_SCR1);
      A64FpBin(b, p, r, fop, A_FD0, A_FD0, A_FD1);' '      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD1, A_ACC);
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD0, A_SCR1);
      A64FpBin(b, p, r, fop, A_FD0, A_FD0, A_FD1);'
run fire "a64-fsub-operands-swapped" arm64 f64_arith "x_f64_arith\.hc"

# THE SSE2 SCALAR-DOUBLE OPCODES ARE ONE BYTE APART and this arm has NO encoder catalog, so
# these two controls are the only thing standing between a typo and a silently wrong answer.
mut "$X" 'static void Subsd(U8 *b, U8 **p, I64 *r, int xd, int xs)    { SseRegReg(b, p, r, 0xF2, 0x5C, 0, xd, xs); }' 'static void Subsd(U8 *b, U8 **p, I64 *r, int xd, int xs)    { SseRegReg(b, p, r, 0xF2, 0x58, 0, xd, xs); }'
run fire "x86-subsd-is-addsd"      x86-64 f64_arith "x_f64_arith\.hc"
mut "$X" 'static void Divsd(U8 *b, U8 **p, I64 *r, int xd, int xs)    { SseRegReg(b, p, r, 0xF2, 0x5E, 0, xd, xs); }' 'static void Divsd(U8 *b, U8 **p, I64 *r, int xd, int xs)    { SseRegReg(b, p, r, 0xF2, 0x59, 0, xd, xs); }'
run fire "x86-divsd-is-mulsd"      x86-64 f64_arith "x_f64_arith\.hc"

# THE CONDITION THAT IS TRUE FOR A NaN. On both ARM arms, unordered sets N=0 Z=0 C=1 V=1, so LT
# (`N != V`) and LE are TRUE for a NaN while MI and LS are false. Swapping them is the single
# most plausible mistake in the whole comparison group -- the mnemonic even reads correctly --
# and it is invisible to every ordered row. Predicted: ONLY the two NaN rows of that operator
# drop, 0x3FFFFFFE7 for `<` and 0x3FFFFFCFF for `<=`.
mut "$B" '      int cc = ic->ic_code == IC_FLESS        ? A64_MI' '      int cc = ic->ic_code == IC_FLESS        ? A64_LT'
run fire "a64-fcmp-lt-not-mi"      arm64 f64_cmp "x_f64_cmp\.hc"
mut "$B" 'ic->ic_code == IC_FLESS_EQU    ? A64_LS' 'ic->ic_code == IC_FLESS_EQU    ? A64_LE'
run fire "a64-fcmp-le-not-ls"      arm64 f64_cmp "x_f64_cmp\.hc"
mut "$A" '      int cc = ic->ic_code == IC_FLESS        ? A32_CC_MI' '      int cc = ic->ic_code == IC_FLESS        ? 11'
run fire "a32-fcmp-lt-not-mi"      arm32 f64_cmp "x_f64_cmp\.hc"

# THE 68k SPELLS IT A THIRD WAY: the predicate, not the condition code. 0x04 is OLT (ordered,
# false for a NaN) and 0x0C is ULT (unordered OR less, TRUE for a NaN) -- adjacent values in
# the same table. Note that the SIGNALLING half (0x14, "LT") would NOT make a good control: it
# has the same truth table as OLT and differs only in raising BSUN, which nothing here reads.
mut "$K" '#define K_FPCC_OLT  0x04' '#define K_FPCC_OLT  0x0C'
run fire "k-fcmp-unordered-pred"   m68k  f64_cmp "x_f64_cmp\.hc"

# A COMPARISON RETURNS AN INTEGER 0 OR 1, and three arms can get that wrong in ways no amount
# of comparing is responsible for: FScc writes 0xFF into a BYTE, cmpsd writes a 64-bit MASK of
# all ones, and the two pair arms must zero the high half rather than leave the left operand's
# there. Every row in x_f64_cmp.hc compares against an exact 0 or 1 so that all three show up.
mut "$K" '      M68AndiL(b, p, r, K_ACCLO, 1);                   /* 0xFF -> 1, and the stale high bits go */' '      /* control: no narrowing */'
run fire "k-fscc-no-andi"          m68k  f64_cmp "x_f64_cmp\.hc"
mut "$K" '      M68MoveImmToD(b, p, r, K_ACCHI, 0);
      if (M68StoreDToDisp(b, p, r, K_ACCHI, K_A7, 0) ||' '      if (M68StoreDToDisp(b, p, r, K_ACCHI, K_A7, 0) ||'
run fire "k-cmp-high-half-dirty"   m68k  f64_cmp "x_f64_cmp\.hc"
mut "$X" '      AndAccOne(b, p, r);' '      /* control: the mask is not narrowed */'
run fire "x86-cmpsd-mask-not-1"    x86-64 f64_cmp "x_f64_cmp\.hc"
mut "$A" '      A32MovImmCond(b, p, r, cc, M_ACC, 1);
      A32MovImm(b, p, r, M_ACCHI, 0);' '      A32MovImmCond(b, p, r, cc, M_ACC, 1);'
run fire "a32-cmp-high-half-dirty" arm32 f64_cmp "x_f64_cmp\.hc"

# ── the four F64 compound assignments ───────────────────────────────────────────────────────
#
# Each arm routes these ICs into the compound assignment it ALREADY had for `i += 1`, so most
# of what could go wrong here is covered by a32-compound-reversed and a32-lvalue-addr-held
# above. What is new is the operation in the middle and the fact that `-=` and `/=` are not
# commutative -- so these controls aim at the operand order, at whether the F mapping is
# reached at all, and at the one claim x_f64_equ.hc makes that no other fixture makes: that
# the STORE and the PUSH are separate events.

# OPERAND ORDER, ARM64. The pair that feeds the fpu is written in the obvious order and reads
# correctly either way round; `+=` and `*=` cannot tell. Predicted: every `-=` and `/=` row
# drops and only the eight commutative ones survive -- 0x8C0E3 of 0xFFFFF.
mut "$B" '      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD0, A_ACC);      /* the OLD value, just loaded    */
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD1, A_SCR1);     /* the rhs                       */' '      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD1, A_ACC);
      A64FpXfer(b, p, r, A64_FMOV_X2F, A_FD0, A_SCR1);'
run fire "a64-fequ-operands-swapped" arm64 f64_equ "x_f64_equ\.hc"

# THE STORE AND THE PUSH ARE SEPARATE EVENTS, and this is the control that says so. Deleting
# the store leaves a lowering that computes the right answer and hands it back as the
# expression's value while never writing the variable. Predicted: the five rows that read the
# EXPRESSION survive and every row that reads the VARIABLE afterwards drops -- 0x4451. That
# those five still pass is also the proof that the push is real: they can only be reading the
# pushed result, because the variable they name is stale.
mut "$B" '  if (A64TypedMem(b, p, r, A_ACC, A_SCR0, 0, 0, pty)) return 1;
  A64Push(b, p, r, psd, A_ACC);' '  A64Push(b, p, r, psd, A_ACC);'
run fire "a64-fequ-store-dropped"   arm64 f64_equ "x_f64_equ\.hc"

# x86-64 CALLS Subsd FROM TWO PLACES now -- the binary group and this one. x86-subsd-is-addsd
# above mutates the HELPER and so hits both; this one mutates only the call site inside
# X86CompoundAssign, so its RED is what says that site is reached at all. Predicted: the seven
# `-=` rows drop, 0x8EFE3.
mut "$X" '      else if (ic_code == IC_FSUB_EQU) Subsd(b, p, r, X_XMM0, X_XMM1);' '      else if (ic_code == IC_FSUB_EQU) Addsd(b, p, r, X_XMM0, X_XMM1);'
run fire "x86-fequ-sub-is-add"     x86-64 f64_equ "x_f64_equ\.hc"

# THE SAME ORDER MUTATION AS a32-compound-reversed, re-aimed at the F64 fixture. The two
# controls share a mutation on purpose: that one says x_compound.hc sees a reversed integer
# `-=`, this one says the new fixture sees a reversed F64 one, and neither claim covers the
# other. Predicted: the same 0x8C0E3 as the arm64 swap -- the same rows, a different arm and
# a different mechanism.
mut "$A" '      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);          /* [addr, rhs, value]          */
      A32MemImm(b, p, r, M_SCR0, M_SP, g_slot, 1);        /* the rhs, copied up          */
      A32MemImm(b, p, r, M_SCR1, M_SP, g_slot + 4, 1);
      A32PushPair(b, p, r, psd, M_SCR0, M_SCR1);          /* [addr, rhs, value, rhs]     */' '      A32MemImm(b, p, r, M_SCR0, M_SP, 0, 1);
      A32MemImm(b, p, r, M_SCR1, M_SP, 4, 1);
      A32PushPair(b, p, r, psd, M_SCR0, M_SCR1);
      A32PushPair(b, p, r, psd, M_ACC, M_ACCHI);'
run fire "a32-fequ-order-reversed"  arm32 f64_equ "x_f64_equ\.hc"

# THE RE-ENTERED IC IS THE WHOLE IMPLEMENTATION on the two pair arms, so mis-mapping one line
# of that switch is the entire failure mode they have. Predicted: 0x8EFE3 for arm32's `-=`
# becoming `+=`, and 0xBD0FF for m68k's `/=` becoming `*=`.
mut "$A" '        case IC_FSUB_EQU: bin.ic_code = IC_FSUB; break;' '        case IC_FSUB_EQU: bin.ic_code = IC_FADD; break;'
run fire "a32-fequ-not-reentered"   arm32 f64_equ "x_f64_equ\.hc"
mut "$K" '        case IC_FDIV_EQU: bin.ic_code = IC_FDIV; break;' '        case IC_FDIV_EQU: bin.ic_code = IC_FMUL; break;'
run fire "k-fequ-not-reentered"     m68k  f64_equ "x_f64_equ\.hc"

# ── F64 modulo ──────────────────────────────────────────────────────────────────────────────
#
# IC_FMOD is the one F64 operation that is not an instruction on any of these arms, so what
# the controls have to pin is not an encoding -- it is that the five-step lowering was copied
# from the reference rather than improved on. Two of them do exactly that, and their masks are
# the two claims x_f64_mod.hc makes in its header.

# THE NATIVE INSTRUCTION IS A DIFFERENT FUNCTION. m68k has an FMOD opmode; using it computes
# the EXACT remainder instead of `a - trunc(a/b)*b`, and the two disagree in exactly three
# places: 1e17 % 3.0 (exact 1.0, reference 0.0) and the two rows whose result is a zero whose
# sign IEEE subtraction makes positive and a real fmod takes from the dividend. Predicted:
# 0x3FC7F -- those three rows and nothing else.
mut "$K" '      M68FpRR(b, p, r, K_FOP_MUL, 1, 2);                   /* fp2 = t*right                */
      M68FpRR(b, p, r, K_FOP_SUB, 2, 0);                   /* fp0 = left - t*right         */' '      M68FpRR(b, p, r, K_FOP_FMOD, 1, 0);'
run fire "k-fmod-native"           m68k  f64_mod "x_f64_mod\.hc"

# AND TRUNCATING IN THE FP UNIT IS A DIFFERENT FUNCTION TOO, in exactly one place. FINTRZ
# keeps the sign of a zero; the reference's round trip through a signed 64-bit integer loses
# it, so -0.0 % 3.0 is -0.0 one way and +0.0 the other. Predicted: 0x3FFEF -- ONE row. That
# number is the justification for that row existing: nothing else in the fixture, and nothing
# that could be added to it, separates these two lowerings.
mut "$K" '      if (KConvertSlot(b, p, r, 0, 0) ||                   /* q -> trunc(q) as a signed i64 */
          KConvertSlot(b, p, r, 0, 1))                     /* ... and back to a double      */
        return KRefuse("F64 modulo: the quotient slot is beyond a 16-bit displacement", ic->ic_code);' '      M68FpRR(b, p, r, K_FOP_INTRZ, 2, 2);
      if (M68FpMemD(b, p, r, 2, K_A7, 0, 1))
        return KRefuse("F64 modulo: the quotient slot is beyond a 16-bit displacement", ic->ic_code);'
run fire "k-fmod-fintrz"           m68k  f64_mod "x_f64_mod\.hc"

# THE TRUNCATION IS LOAD-BEARING, which is worth a row on both of the arms that do it in one
# instruction and on one that does it in a sequence. Without it the result is `a - (a/b)*b`,
# which is 0 whenever the quotient is exact -- so the five rows that EXPECT 0 still pass and
# every other row drops. Predicted 0x003E0 on each.
mut "$B" '      A64FpXfer(b, p, r, A64_FCVTZS, A_ACC, A_FD2);        /* trunc, VIA a signed i64      */
      A64FpXfer(b, p, r, A64_SCVTF,  A_FD2, A_ACC);        /* ... and back                 */' ''
run fire "a64-fmod-no-trunc"       arm64 f64_mod "x_f64_mod\.hc"
mut "$A" '      if (A32ConvertSlot(b, p, r, 0, 0) ||                 /* q -> trunc(q) as a signed i64 */
          A32ConvertSlot(b, p, r, 0, 1))                   /* ... and back to a double      */
        return A32Refuse("F64 modulo: the quotient slot is beyond +-4095 from sp", ic->ic_code);' ''
run fire "a32-fmod-no-trunc"       arm32 f64_mod "x_f64_mod\.hc"

# TOWARD ZERO, NOT TO NEAREST. cvttsd2si and cvtsd2si differ by ONE BYTE (0x2C vs 0x2D) and
# the wrong one rounds the quotient to nearest, which changes the answer wherever the
# quotient's fraction is at least a half. Predicted 0x047F0.
mut "$X" '      Cvttsd2si(b, p, r, X_ACC, X_XMM2);                   /* trunc, VIA a signed i64      */' '      SseRegReg(b, p, r, 0xF2, 0x2D, 1, X_ACC, X_XMM2);'
run fire "x86-fmod-cvt-rounds"     x86-64 f64_mod "x_f64_mod\.hc"

# ══ UNWINDING: try{} catch{} and throw() ═════════════════════════════════════════════
#
# EVERY NAME HERE CONTAINS `unw`, so `run_backend_controls.sh unw` selects the whole group.
# That is not cosmetic: the filter matches the control's NAME, and the first version of this
# group was named after the IC each one breaks (-throw-, -leave-, -try-), so a run filtered
# on `try` silently executed ONE of the eleven and still printed "OK -- every control behaved
# as required". The line that saved it was the FILTERED warning, which reports how many were
# skipped; without reading that number the run looks like a pass.
#
# PREDICTIONS ARE WRITTEN HERE BEFORE THE RUN. Nine of these are now exact hex values; the
# four that corrupt the frame pointer or re-aim sp at garbage do not produce an arithmetically
# predictable answer, so for those the honest prediction is the MECHANISM and a direction. For
# those the assertion is that the run goes RED, and for the two
# stale-handler controls specifically that x_try.hc's own WRONG-PATH markers (0x100000 and
# above, which a passing run leaves clear) appear in the measured value. That is a stronger
# check than "a bit went missing": it says the unwind reached a handler it had already left.
#
# FIVE OF THIS GROUP'S ELEVEN CONTROLS PASSED ON THEIR FIRST RUN (it holds thirteen now),
# which is the group earning its keep: five of
# my eleven mechanisms were not tested by the fixture at all. Both causes were in x_try.hc, not
# in the lowerings, and both are now fixed there:
#
#   * The two half-drop controls were masked because IC_THROW's two stores hit ONE CELL
#     kernel-free (except_ch is __task's first field and the entry chunk emits Fs = &__task),
#     so each store repaired the other's missing half in either direction. The fixture's last
#     row now separates them: it keeps a handle on __task (t0 = Fs, taken BEFORE Fs moves),
#     repoints Fs at a local CTask, and reads the code back through EACH pointer.
#
#     I FIRST CONCLUDED THE __task STORE WAS UNREACHABLE kernel-free and said so in the commit
#     and the docs -- that nothing could name the planted block, so no control aimed at it
#     could ever fire. It was wrong, in the direction that costs coverage: Fs already holds
#     the pointer, and a fixture only has to keep it. Measured 0xFFFFF with both reads. There
#     are now FOUR half-drop controls, one per store per pair arm, where I had argued myself
#     down to two.
#   * The three stack-leak controls were masked because a constant stack offset is HARMLESS:
#     the eval stack stays self-consistent and every local is reached through fp, so every
#     expression after the catch still computes the right answer. The fixture now READS sp --
#     a callee's frame starts at whatever sp held at the call, so the address of a local inside
#     one moves exactly as sp does, and one leaked unwind is enough.
#
#     THE FIRST ATTEMPT AT THAT FIX FAILED and the reason is the useful part: it threw 4096
#     times to exhaust the stack, and NONE OF THE FOUR IMAGES HAS A GUARD PAGE. Each stack is a
#     16 KiB `.space` in .bss (all four -- the 4 KiB regions in those harnesses are page tables
#     and trap stacks, not the main stack), and below it is simply more RAM. m68k's 4-byte
#     `jsr` drift landed 16 KiB down, exactly on the trap stack, and nothing read it. A bigger
#     count only moves the scribble into the harness's own .text and can hang rather than
#     answer. A leak is a difference in sp, so the fixture reads sp instead of waiting for it
#     to collide with something.
#
# Both fixes are mutations of the TEST, found by a control going the wrong way -- not changes
# to the thing under test. The lowerings were right the whole time; the evidence was not.

# THE SHARPEST FOUR, because they are exact: one per STORE per PAIR ARM. except_ch is an I64,
# and x_try.hc's last row reads an eight-character code's two 32-bit halves back through BOTH
# pointers -- ct (which only the Fs store can write) and t0 (which only the __task store can
# write). Feeding the low half to the high slot on a pair arm therefore loses a named bit.
#
# EACH IS A ONE-REGISTER SUBSTITUTION, not a deleted store, on purpose: both arms branch over
# the Fs stores when Fs is null and compute that branch's displacement from the stores' own
# measured size, so deleting one would ALSO mis-aim the null skip. That second break is
# unreachable here (Fs is never null in this fixture) and therefore worse than useless -- a
# change the fixture cannot see, inside a control whose whole job is to be seen.

# THE Fs STORE, the cell a HolyC catcher reads. Predicted 0xEFFFE: bit 0x10000 (ct's high
# half) goes, and so does row 0x0001 -- which reads Fs->except_ch while Fs STILL POINTS AT
# __task, where both stores land, and the Fs store runs SECOND, so its mutated low half
# overwrites the correct high half the __task store had just written. That ordering was
# measured, not designed; an earlier run predicted 0xFFFF here and got 0xFFFE for this reason.
mut "$A" '          if (A32MemImm(b, p, r, M_ACCHI, M_SCR1, m->offset + 4, 0))' '          if (A32MemImm(b, p, r, M_ACC, M_SCR1, m->offset + 4, 0))'
run fire "a32-unw-fs-high-dropped" arm32 try "x_try\.hc"
mut "$K" '          if (M68StoreDToDisp(b, p, r, K_ACCHI, K_A0, m->offset) ||' '          if (M68StoreDToDisp(b, p, r, K_ACCLO, K_A0, m->offset) ||'
run fire "k-unw-fs-high-dropped" m68k try "x_try\.hc"

# THE __task STORE -- the two controls I argued myself out of writing. Predicted 0xBFFFF: bit
# 0x40000 (t0's high half) goes and NOTHING ELSE does, because row 0x0001 reads the same cell
# through Fs and the unmutated Fs store writes it correctly afterwards. The asymmetry with the
# pair above is the ordering again, from the other side.
mut "$A" '      if (A32TypedStore(b, p, r, M_ACC, M_ACCHI, M_SCR0, 0, RT_I64))' '      if (A32TypedStore(b, p, r, M_ACC, M_ACC, M_SCR0, 0, RT_I64))'
run fire "a32-unw-task-high-dropped" arm32 try "x_try\.hc"
mut "$K" '      if (M68StoreDToDisp(b, p, r, K_ACCHI, K_SCR2, 0) ||     /* high half FIRST: big-endian  */' '      if (M68StoreDToDisp(b, p, r, K_ACCLO, K_SCR2, 0) ||     /* high half FIRST: big-endian  */'
run fire "k-unw-task-high-dropped" m68k try "x_try\.hc"

# THE TWO PER-ARM TRAPS THIS GROUP EXISTS TO CATCH.
# arm64: register 31 is XZR in the register forms, so `mov scr, sp` stores ZERO and the throw
# re-aims sp at 0. Predicted: no ORACLE line -- it faults rather than answering wrongly.
mut "$B" '      A64AddSubImm(b, p, r, A_SCR0, A_SP, 0, 0);               /* scr0 = sp, NOT a mov       */' '      A64MovReg(b, p, r, A_SCR0, A_SP);'
run fire "a64-unw-sp-is-xzr"       arm64 try "x_try\.hc"
# m68k: big-endian, so a 32-bit pointer in an 8-byte field is at +4 and the zero at +0. Reading
# sp from +8 instead of +12 reads the ZERO half. Predicted: no ORACLE line.
mut "$K" '      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_A0, 12)) return KRefuse("ctx->sp load", ic->ic_code);' '      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_A0, 8)) return KRefuse("ctx->sp load", ic->ic_code);'
run fire "k-unw-sp-from-high-half" m68k try "x_try\.hc"

# THE STALE HANDLER. TRY_LEAVE stops popping __try_top, so a try that COMPLETED is still the
# innermost handler and the next throw unwinds into a catch it had already left. Predicted
# RED with 0x100000 and/or 0x400000 SET -- the fixture's markers for exactly this.
# Predicted 0x5FFFFF on both: the whole pass value plus both stale-handler markers.
mut "$B" '      if (A64MemImm(b, p, r, A_SCR0, A_SCR1, 0, 0)) return A64Refuse("__try_top store (leave)", ic->ic_code);' '      /* control: the record is never popped */'
run fire "a64-unw-leave-no-pop"        arm64 try "x_try\.hc"
mut "$X" '      StoreMem(b, p, r, X_SCR0, 0, X_SCR1, RT_I64);            /* __try_top = prev          */' '      /* control: the record is never popped */'
run fire "x86-unw-leave-no-pop"        x86-64 try "x_try\.hc"

# THE FRAME POINTER. Row 0x0004 reads a local of main AFTER a throw two frames down; without
# the fp restore it is read off the frame that threw. Predicted RED.
mut "$B" '      if (A64MemImm(b, p, r, A_FP, A_SCR2, 16, 1))   return A64Refuse("ctx->fp load", ic->ic_code);' '      /* control: fp is not restored */'
run fire "a64-unw-no-fp-restore"         arm64 try "x_try\.hc"
mut "$X" '      LoadMem(b, p, r, X_BP,  X_SCR1, 16, RT_I64);             /* fp                        */' '      /* control: fp is not restored */'
run fire "x86-unw-no-fp-restore"         x86-64 try "x_try\.hc"

# THE STACK POINTER. Its first version cited the deep expression after a catch, which was
# WRONG: a constant offset leaves that expression correct, and this control passed. What
# catches it is the fixture's sp probe, which reads sp through the address of a callee's local
# either side of a throw. Predicted exactly 0xF7FFF -- bit 0x8000 (the throw FROM A CALLEE,
# which discards a frame) goes, and bit 0x80000 (the throw in main's OWN frame) SURVIVES,
# because once the code is popped sp there already equals the sp the record saved, so there is
# nothing for the missing restore to get wrong. This control is what MEASURES that sentence;
# it was reasoning when the fixture had only the callee row, and the two rows exist to make
# the difference between the two faults visible rather than asserted.
mut "$A" '      if (A32MemImm(b, p, r, M_SP, M_SCR1, 8, 1))    return A32Refuse("ctx->sp load", ic->ic_code);' '      /* control: sp is not restored */'
run fire "a32-unw-no-sp-restore"         arm32 try "x_try\.hc"

# THE NON-LINKING JUMP. Using the CALL form instead pushes a return address past the sp the
# throw has just restored -- 8 bytes on x86, 4 on 32-bit m68k -- which no value in this fixture
# depends on until sp itself is read. Predicted exactly 0x77FFF on both -- BOTH sp bits go,
# unlike the control above, because a pushed return address does not care whether the throw
# discarded a frame. That difference is the point of having two sp rows.
#
# x86 HAS NO ENCODER CATALOG AT ALL (0 rows; check_encoder_catalog.sh scans only arm64, arm32
# and m68k), so the /2 vs /4 reg field is checked by nothing but this control. m68k's pair has
# rows -- `jmp (%a0)` and `jsr (%a0)`, both assembled by GNU as -- which gates the ENCODER;
# this control gates the CALL SITE, that IC_THROW reaches for the non-linking one. They are
# different claims and both are wanted.
mut "$X" '  o[n++] = (U8)(0xC0 | (4 << 3) | (rd & 7));' '  o[n++] = (U8)(0xC0 | (2 << 3) | (rd & 7));'
run fire "x86-unw-jmp-is-call"   x86-64 try "x_try\.hc"
mut "$K" '  M68W(b, p, r, 0x4EC0u | (U32)EA_AIND(an));' '  M68W(b, p, r, 0x4E80u | (U32)EA_AIND(an));'
run fire "k-unw-jmp-is-jsr"      m68k try "x_try\.hc"

# ══ IMPORT CALLS: IC_CALL_INDIRECT2 ══════════════════════════════════════════════════
#
# EVERY NAME HERE CONTAINS `imp`, for the reason the unwinding group's header gives: the
# filter matches the NAME, and a group named after the IC it breaks selects one member.
#
# The fixture is tests/x86/exec/x_import_call.hc, 14 rows, 0x3FFF. Predictions below are
# written before the run. Three of these break WHERE THE TARGET COMES FROM, which produces a
# jump to a wrong address rather than a wrong number, so the honest prediction is "no ORACLE
# line" -- the harness prints that distinctly from a mismatch, and it is the direction a bad
# code address fails in. The other three predict exact hex.

# THE HALF OF THE SLOT THAT HOLDS THE TARGET, which the two 32-bit arms disagree about: the
# slot is 8 bytes, an address is 4, and the live half is at +0 on little-endian arm32 and +4
# on big-endian m68k. Swapping each arm's offset for the other's reads the half that is ZERO
# and calls through a null. Predicted: no ORACLE line on both.
mut "$A" '      if (A32MemImm(b, p, r, M_SCR0, M_SCR0, 0, 1))   /* LOW half at +0: little-endian */' '      if (A32MemImm(b, p, r, M_SCR0, M_SCR0, 4, 1))   /* control: m68k'"'"'s offset */'
run fire "a32-imp-slot-high-half" arm32 import_call "x_import_call\.hc"
mut "$K" '      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_SCR2, 4))   /* LOW half at +4: BIG-endian */' '      if (M68LoadDFromDisp(b, p, r, K_SCR0LO, K_SCR2, 0))   /* control: arm32'"'"'s offset */'
run fire "k-imp-slot-high-half" m68k import_call "x_import_call\.hc"

# THE LOAD ITSELF. Dropping it calls the slot's ADDRESS instead of its CONTENTS -- a jump into
# the data section. This is the one-character difference between an import slot and a function
# pointer, and nothing else in the fixture can see it. Predicted: no ORACLE line.
mut "$B" '      if (A64MemImm(b, p, r, A_SCR0, A_SCR0, 0, 1))      /* scr0 = *slot, the code address   */
        return A64Refuse("import slot load", ic->ic_code);' '      /* control: the slot ADDRESS is called, not its contents */'
run fire "a64-imp-no-slot-load" arm64 import_call "x_import_call\.hc"

# THE x86 REGISTER/STACK BOUNDARY. Above X86_NARG the target must move out of SCR0, because
# SCR0 is what X86CallArgs uses to carry each stack argument; without the move the call goes
# through whatever the last stack argument was. Rows 0x1 through 0x8 use six arguments or
# fewer and are untouched, so this is NOT a crash-everything control -- predicted RED with the
# 7- and 8-argument rows (0x10, 0x20, 0x80, 0x100) gone if it survives to print at all, and
# no ORACLE line if calling through the integer 8 faults first. Either way the four rows that
# cross the boundary are the ones that carry it.
mut "$X" '      if (argc > X86_NARG) MovRegReg(b, p, r, X_SCR1, X_SCR0);
      { I64 nstack = X86CallArgs(b, p, r, psd, argc);
        if (nstack < 0) return X86Refuse(ic, "import call passes more than 64 arguments");' '      { I64 nstack = X86CallArgs(b, p, r, psd, argc);
        if (nstack < 0) return X86Refuse(ic, "import call passes more than 64 arguments");'
run fire "x86-imp-target-clobbered" x86-64 import_call "x_import_call\.hc"

# THE EVAL-STACK DEPTH. Nothing is pushed for the target, so *psd must not be decremented for
# it the way IC_CALL_INDIRECT does. These two controls decrement it anyway. Predicted RED on
# both -- and the backends' comments claimed this was the SILENT way to get it wrong, so the
# prediction was a wrong value rather than a refusal.
#
# MEASURED: both REFUSE, with "assignment without [address, value] on the eval stack --
# IC_ASSIGN", before a byte is emitted. The eval-stack depth guards already catch it. The
# controls still fire, so they stay; what changed is four comments that called a loud failure
# a quiet one. Third claim this session where prose ran ahead of a measurement, and the
# cheapest of the three to have checked.
mut "$B" '        return A64Refuse("import slot load", ic->ic_code);' '        return A64Refuse("import slot load", ic->ic_code);
      (*psd)--;   /* control: as if the target had been popped off the eval stack */'
run fire "a64-imp-depth-off-by-one" arm64 import_call "x_import_call\.hc"
mut "$A" '        return A32Refuse("import slot load", ic->ic_code);' '        return A32Refuse("import slot load", ic->ic_code);
      (*psd)--;   /* control: as if the target had been popped off the eval stack */'
run fire "a32-imp-depth-off-by-one" arm32 import_call "x_import_call\.hc"

# ══ SYSTEM OPS: PUSHFD POPFD CLI STI PAUSE HLT INT ═══════════════════════════════════
#
# EVERY NAME HERE CONTAINS `sys`, so the filter selects the group.
#
# The fixture is tests/x86/exec/x_sysops.hc, 19 rows, 0x7FFFF. It reads the PUSHFD/POPFD
# pair's BALANCE with SpProbe, and -- since the two rows added after this group was first
# written -- the parked word's VALUE as well. Source cannot NAME that word's address, HolyC
# having no sp-reading IC, but SpProbe sits a FIXED distance below it, so a window above the
# probe can be compared across snapshots. An earlier version of this header said the value was
# unreachable and that swapping CLI and STI therefore had no control; both halves were wrong,
# and the first scan that "proved" them was confounded by its own source (MULTIARCH 3al).
#
# THE ROW NEEDED A FOURTH SNAPSHOT TO MEAN WHAT IT SAID. With three (entry, after CLI, after
# STI) a CLI that does NOTHING passes on every arm: the harness enters MASKED, so entry ==
# afterCLI holds whether or not the instruction has an effect, and the count stays 1. Only
# re-masking from the UNMASKED state demands the instruction do something, so a second CLI
# after the STI was added, with its own row (0x40000) and the two `-cli-noop` controls below.
#
# AND THE SNAPSHOTS NEEDED THE SAME FLAGS. The last compare before each one used to be
# `if (i == 2)`, whose outcome differs at exactly the STI snapshot -- and on arm32, x86 and
# m68k the CONDITION flags share the parked word with the interrupt bit, so the row could
# have been reporting the compare rather than STI. x86 was already cleared by its swap
# control; arm32 and m68k were not, which is what the two `-sti-noop` controls below settle.
# The fixture now ends every iteration with the same `g_zero == 0` compare.
#
# WHAT HAS NO CONTROL HERE, as a LIST rather than a count -- a count of these has been wrong
# five times in this group alone:
#
#   - a POPFD that pops its slot and never writes the status register. Detecting it needs
#     snapshots from DIFFERENT code paths, and the mask that isolates the interrupt bit from
#     the condition flags is per-arm -- which a single-reference differential cannot state.
#   - a dead PAUSE, or HLT and INT swapped: none of the three has a value row, because `wfi`
#     and `stop` would hang the harness and a breakpoint trap has no agreed answer to print.
#   - a CLI/STI pair that consistently masks the WRONG bit. The rows compare snapshots against
#     each other, so any bit masked at entry and toggled consistently scores as the right one
#     does. NOT MEASURED -- stated as expected.
#
# Listed in docs/MULTIARCH.md 3al and in each backend rather than left as an absence somebody
# later reads as coverage.
#
# Predictions are written before the run. The ones that say "no ORACLE line" break WHERE THE
# STACK ENDS UP rather than what a row computes, and a stack that walks into the frame does
# not produce a wrong number, it produces silence -- which is what the unguarded four arms
# did when this group was first run.

# THE GUARD ITSELF, and it is the finding of this increment. IC_END_EXP unwinds the eval
# stack from the frame pointer whenever one is live; that restore knows nothing about a
# parked flags slot and discards it, so a PUSHFD, any ordinary statement, then POPFD pops the
# wrong word and leaves sp one slot high. The reference has guarded this since Spawn/TaskExe
# hit it; the other four arms never had a copy. MEASURED, before the guard was shared: x86-64,
# arm64, arm32 and m68k ALL went silent -- not a wrong value, no ORACLE line on any of them.
# Predicted: no ORACLE line.
mut "$C" '  if (ic->ic_code == IC_ENTER && FnParksFlags(ic)) *pcf = -1;' '  (void)ic; (void)pcf;   /* control: the four arms that never had this all went silent */'
run fire "c-sys-guard-dropped" arm64 sysops "x_sysops\.hc"

# THE PARK'"'"'S SP ADJUSTMENT. Without it the mask word is stored ON TOP of the eval stack
# instead of below it, and POPFD still adds a slot -- so every pair climbs 16 bytes on this
# arm and the 64-iteration loop row climbs a kilobyte. Predicted: no ORACLE line.
mut "$B" '      if (A64AddSubImm(b, p, r, A_SP, A_SP, g_slot, 1))
        return A64Refuse("flag park: sp adjust", ic->ic_code);' '      /* control: the word is stored on top of the eval stack, not below it */'
run fire "a64-sys-park-no-sp-adjust" arm64 sysops "x_sysops\.hc"

# THE SLOT SIZE, WHICH IS 16 ON THIS ARM AND 8 ON EVERY OTHER. Unparking 8 against a park of
# 16 leaks 8 bytes per pair and leaves sp 8-mod-16. A backend author porting the reference's 8
# would write exactly this.
#
# PREDICTED: no ORACLE line, on the reasoning that the harness sets SCTLR.SA (exec_arm64.S:186,
# "keep stack-pointer alignment CHECKED") and a misaligned sp-relative access would fault.
# MEASURED: 0xFF34 -- it fired, but as an ordinary balance loss, the same value the two
# whole-slot controls give (0x7FF34 on the arm32 and x86 twins; see the next control for why
# those two keep the flag-tracking rows and this one does not). THE BIT IS SET AND QEMU DID NOT ENFORCE IT. That is worth more
# than the prediction was: a misaligned-sp bug passes this harness and would fault on real
# hardware, so SP alignment joins the list of things only a board can tell us. The prediction
# is left above rather than quietly rewritten.
mut "$B" '      if (A64AddSubImm(b, p, r, A_SP, A_SP, g_slot, 0))
        return A64Refuse("flag unpark: sp adjust", ic->ic_code);' '      if (A64AddSubImm(b, p, r, A_SP, A_SP, 8, 0))   /* control: the reference'"'"'s 8, not this arm'"'"'s slot */
        return A64Refuse("flag unpark: sp adjust", ic->ic_code);'
run fire "a64-sys-unpark-eight-not-slot" arm64 sysops "x_sysops\.hc"

# THE UNPARK'"'"'S SP ADJUSTMENT, dropped. sp sinks one slot per pair instead of returning, so
# every BALANCE row fails while every VALUE row still passes -- locals are reached through fp,
# which is untouched, and the epilogue restores sp from fp on the way out. This is the control
# that shows the fixture is reading the stack and not the arithmetic. Predicted: 0x7FF34,
# i.e. 0x7FFFF without the five balance rows. PREDICTED that the flag-reading rows would go
# too, since
# each Snap call's pair drifts; MEASURED that they go on arm64 (0xFF34) and SURVIVE on arm32
# and x86 (0x7FF34). The prediction missed why: a drift of a whole eval slot shifts all four
# snapshots EQUALLY, and the rows compare snapshots against each other, so a uniform shift
# cancels. arm64 loses them because unparking 8 against a 16-byte slot is a HALF-slot drift,
# which misaligns the window rather than translating it. The three counter-path rows
# (0x2000/0x4000/0x8000) survive everywhere, having no PUSHFD pair of their own.
mut "$A" '      if (A32AddSubImm(b, p, r, M_SP, M_SP, g_slot, 0))
        return A32Refuse("flag unpark: sp adjust", ic->ic_code);' '      /* control: sp sinks one slot per pair and never comes back */'
run fire "a32-sys-unpark-no-sp-adjust" arm32 sysops "x_sysops\.hc"

# THE PARK'"'"'S DIRECTION. A positive displacement moves sp UP before the store, so the mask
# word lands in the caller'"'"'s live data and sp climbs two slots per pair. The sign of a
# stack adjustment is the one bit of a push that no amount of balance arithmetic recovers.
# Predicted: no ORACLE line.
mut "$K" '      if (M68LeaDisp(b, p, r, K_A7, K_A7, -g_slot))
        return KRefuse("flag park: sp adjust", ic->ic_code);' '      if (M68LeaDisp(b, p, r, K_A7, K_A7, g_slot))   /* control: the stack grows DOWN here */
        return KRefuse("flag park: sp adjust", ic->ic_code);'
run fire "k-sys-park-sp-wrong-direction" m68k sysops "x_sysops\.hc"

# THE CLI/STI SWAP, which this group could NOT catch until the fixture learned to read the
# parked word. Rows 0x10000/0x20000 take three snapshots from one call site -- entry, after
# CLI, after STI -- and count the slots satisfying `entry == afterCLI && entry != afterSTI`.
# Swapping the two cases makes that count 0 and the reverse count 1. No bit index is named,
# so the same control works on an arm whose mask bit is in a different place and has the
# opposite sense. Predicted: 0xFFFF, i.e. 0x7FFFF without the three flag-reading rows, every other
# row untouched because nothing about the BALANCE changes.
mut "$B" '    case IC_CLI:   A64MsrDaifSet(b, p, r, 2); break;   /* mask IRQs   <- csrci mstatus,8 */
    case IC_STI:   A64MsrDaifClr(b, p, r, 2); break;   /* unmask IRQs <- csrsi mstatus,8 */' '    case IC_CLI:   A64MsrDaifClr(b, p, r, 2); break;   /* control: swapped */
    case IC_STI:   A64MsrDaifSet(b, p, r, 2); break;   /* control: swapped */'
run fire "a64-sys-cli-sti-swapped" arm64 sysops "x_sysops\.hc"
mut "$X" '    case IC_CLI:    Cli(b, p, r);    break;
    case IC_STI:    Sti(b, p, r);    break;' '    case IC_CLI:    Sti(b, p, r);    break;   /* control: swapped */
    case IC_STI:    Cli(b, p, r);    break;   /* control: swapped */'
run fire "x86-sys-cli-sti-swapped" x86-64 sysops "x_sysops\.hc"

# CLI THAT DOES NOTHING, which the first three snapshots could not catch for the reason in
# the group header. Row 0x40000 is the only one that demands CLI have an effect, so this is
# the control that proves the fourth snapshot earns its place.
# Predicted: 0x3FFFF -- 0x7FFFF without 0x40000, every other row untouched.
mut "$B" '    case IC_CLI:   A64MsrDaifSet(b, p, r, 2); break;   /* mask IRQs   <- csrci mstatus,8 */' '    case IC_CLI:   break;   /* control: CLI does nothing */'
run fire "a64-sys-cli-noop" arm64 sysops "x_sysops\.hc"
mut "$X" '    case IC_CLI:    Cli(b, p, r);    break;' '    case IC_CLI:    break;   /* control: CLI does nothing */'
run fire "x86-sys-cli-noop" x86-64 sysops "x_sysops\.hc"

# STI THAT DOES NOTHING, on the two arms whose CONDITION flags share the parked word and
# which have no swap control to clear them. This is the discriminator: if rows 0x10000 and
# 0x40000 are reading the INTERRUPT bit, a dead STI leaves all four snapshots equal and both
# rows fail while 0x20000 (which wants a count of zero) survives. If instead they were
# reading the `if (i == 2)` compare's flags, the value would come back 0xFFFF, because with
# the uniform `g_zero == 0` compare in place there would then be no signal at all.
# Predicted: 0x2FFFF on both -- rows 0x10000 and 0x40000 lost, 0x20000 kept because it asks
# for a count of ZERO. The DISCRIMINATOR is row 0x10000: if the loop's own compare were moving
# the slot, removing STI would leave it moving and that row would SURVIVE (0x3FFFF/0x7FFFF).
# MEASURED: 0x2FFFF on both -- so arm32's and m68k's rows read the INTERRUPT bit, not the
# condition flags that share the word with it. The confound is ruled out by experiment.
mut "$A" '    case IC_STI:   A32Cpsie(b, p, r, 0x80); break;   /* unmask IRQs <- csrsi mstatus,8 */' '    case IC_STI:   break;   /* control: STI does nothing */'
run fire "a32-sys-sti-noop" arm32 sysops "x_sysops\.hc"
mut "$K" '    case IC_STI:   M68AndiSr(b, p, r, 0xF8FF); break;  /* IPL <- 0        <- csrsi mstatus,8 */' '    case IC_STI:   break;   /* control: STI does nothing */'
run fire "k-sys-sti-noop" m68k sysops "x_sysops\.hc"

# THE POP, on the one arm where the whole unpark is a single byte. `pushfq` moves rsp by 8
# itself, so deleting `popfq` is the same damage as deleting the three other arms'"'"' sp
# adjustment and their load at once -- and it is a one-character edit, which is the argument
# for having the control. Predicted: 0x7FF34, the same rows as the arm32 control above.
mut "$X" '    case IC_POPFD:  Popfq(b, p, r);  break;' '    case IC_POPFD:  break;   /* control: the park is never unwound */'
run fire "x86-sys-popfd-no-pop" x86-64 sysops "x_sysops\.hc"

# ── THE `lock` STATEMENT, EIGHT CONTROLS: one per half of the pair, per arm ──────────────────
#
# This group is the one place in the system block where the fixture reads the STATE the
# instruction changes rather than a side effect of it: tgt->stmt_lock_addr is an address, so
# tests/x86/exec/x_lock.hc can load the lock word before, inside and after a locked region
# (host/backend/target.h records at length why it is an address and not a planted global --
# planted globals are laid out per UNIT, so `__stmt_lock` would be one lock per unit and the
# oracle, being one unit, could never see it).
#
# Each half therefore has a control, and the two predictions are different values rather than
# "it fails", which is the shape that would have caught the dead CLI four commits ago:
#
#   ENTER lowered to nothing -- the word is never taken. Rows 0x002, 0x010, 0x040 and 0x100
#     (the four that read the word from INSIDE a locked region) lose; 0x001, 0x004, 0x008,
#     0x020 and 0x080 survive, because a word that is never taken is trivially "clear after".
#     Predicted: 0x0AD.
#   LEAVE lowered to nothing -- the word is taken and stays taken. 0x002 and 0x008 survive,
#     0x004 fails, and every later row is SKIPPED BY THE FIXTURE'"'"'S OWN GUARD: each later
#     acquire is wrapped in `if (LockWord() == 0)` precisely so that a dead LEAVE fails as a
#     VALUE instead of spinning forever and arriving as a harness timeout, which would say
#     "something hung" and not which row. Predicted: 0x00B.
#
# A single pair of "it goes red" controls would have been satisfied by a lowering that takes
# the lock and never releases it -- and that is the half with no row at all on the other four
# system ops, so it is the half worth pinning here.
mut "$X" '      X86LockEnter(b, p, r, (I64)cc->tgt->stmt_lock_addr);' '      ;   /* control: lock acquire does nothing */'
run fire "x86-lock-enter-noop" x86-64 lock "x_lock\.hc"
mut "$X" '      X86LockLeave(b, p, r, (I64)cc->tgt->stmt_lock_addr);' '      ;   /* control: lock release does nothing */'
run fire "x86-lock-leave-noop" x86-64 lock "x_lock\.hc"
mut "$B" '      if (A64LockEnter(b, p, r, (I64)cc->tgt->stmt_lock_addr)) return A64Refuse("lock acquire: spin branch out of range", ic->ic_code);' '      ;   /* control: lock acquire does nothing */'
run fire "a64-lock-enter-noop" arm64 lock "x_lock\.hc"
mut "$B" '      A64LockLeave(b, p, r, (I64)cc->tgt->stmt_lock_addr);' '      ;   /* control: lock release does nothing */'
run fire "a64-lock-leave-noop" arm64 lock "x_lock\.hc"
mut "$A" '      if (A32LockEnter(b, p, r, (I64)cc->tgt->stmt_lock_addr)) return A32Refuse("lock acquire (spin branch or cmp immediate)", ic->ic_code);' '      ;   /* control: lock acquire does nothing */'
run fire "a32-lock-enter-noop" arm32 lock "x_lock\.hc"
mut "$A" '      if (A32LockLeave(b, p, r, (I64)cc->tgt->stmt_lock_addr)) return A32Refuse("lock release (store offset)", ic->ic_code);' '      ;   /* control: lock release does nothing */'
run fire "a32-lock-leave-noop" arm32 lock "x_lock\.hc"
mut "$K" '      if (M68LockEnter(b, p, r, (I64)cc->tgt->stmt_lock_addr)) return KRefuse("lock acquire: TAS spin branch out of range", ic->ic_code);' '      ;   /* control: lock acquire does nothing */'
run fire "k-lock-enter-noop" m68k lock "x_lock\.hc"
mut "$K" '      M68LockLeave(b, p, r, (I64)cc->tgt->stmt_lock_addr);' '      ;   /* control: lock release does nothing */'
run fire "k-lock-leave-noop" m68k lock "x_lock\.hc"

# AND THE REFERENCE'"'"'S OWN HALF, which is the control the other eight cannot replace: rv64 is
# what every arm is compared AGAINST, so a lowering that is wrong there is invisible to a
# differential by construction. Mutating host/compiler.c'"'"'s acquire moves the REFERENCE hex
# to 0x0AD while x86-64 keeps its own working lowering at 0x1FF, so the control fires as an
# arm MISMATCH -- which is the one direction a reference bug can show up in at all.
mut "$C" '        EmitLockEnter(buf, pptr, prip, (I64)cc->tgt->stmt_lock_addr);' '        ;   /* control: the reference acquire does nothing */'
run fire "c-lock-enter-noop" x86-64 lock "x_lock\.hc"

# ── PORT I/O (MULTIARCH 3ba) ────────────────────────────────────────────────────────────────
# x_portio.hc is the one case in the corpus with TWO correct answers -- 0x2ABFF where there is
# no port space and 0x555FF on x86-64, stated in tests/exec_oracle_differs.tsv -- so the arm a
# control is OBSERVED ON is part of the control here, not a detail.
#
# x86-64's three: each kills a DIFFERENT row set, which is what makes them three and not one.
#   no zero-extend on the BYTE read -- `in al,dx` leaves the rest of RAX alone, and on this
#     path what is in it is the PORT NUMBER, popped into dx from a copy IC_IMM_I64 also left
#     in ACC. Measured 0x511BF: it loses 0x40 (no bits above 8), 0x400 and 0x4000 -- the three
#     rows that read a byte through an I64 -- and 0x1000 SURVIVES, because that row stores into
#     a U8 LOCAL, whose truncation throws the stale upper bits away before the compare. Which
#     is the measured argument for the fixture declaring these I64: the narrow spelling MASKS
#     this bug, so a fixture written only that way would have passed a missing zero-extend.
#   operands swapped on a WRITE -- the value is on TOP of the eval stack and the port is under
#     it, so swapping writes the port number to the port named by the value. Measured 0xABFF:
#     every x86 round-trip row flips to its paired "no port space" bit.
#   a read that does not PUSH -- IC_CALL pushes unconditionally, so this one is about the
#     contract rather than the instruction. It does not lose rows: measured, x86-64 compiles
#     and prints NO ORACLE LINE at all, the depth being wrong for everything downstream.
mut "$X" '      if (ic->ic_code == IC_PORT_IN_U8)  { U8 z[3] = {0x0F, 0xB6, 0xC0}; Eb(b, p, r, z, 3); }' '      ;   /* control: the byte read is not zero-extended */'
run fire "x86-port-in-no-zeroext" x86-64 portio "x_portio\.hc"
mut "$X" '      PopVal(b, p, r, psd, X_ACC);                      /* val is on TOP: arg1             */' '      PopVal(b, p, r, psd, X_DX);   /* control: write operands swapped */'
mut "$X" '      PopVal(b, p, r, psd, X_DX);                       /* port is under it: arg0          */' '      PopVal(b, p, r, psd, X_ACC);  /* control: write operands swapped */'
run fire "x86-port-out-swapped" x86-64 portio "x_portio\.hc"
mut "$X" '      PushVal(b, p, r, psd, X_ACC);                     /* the value read                  */' '      ;   /* control: a port read does not push */'
run fire "x86-port-in-no-push" x86-64 portio "x_portio\.hc"

# The three no-port arms: DROP THE ARGUMENTS WITHOUT POPPING THEM AT ALL. The slots stay
# under the pushed result, so the very next pop in the same expression takes the wrong word
# and the value rows go with it -- an earlier version of this comment claimed no value row
# could see it, which was wrong twice over: the leak is also HEALED at the end of each
# statement, because IC_END_EXP restores sp from the frame pointer rather than popping the
# counter, so an sp probe in a later statement cannot see it either (3ba).
#
# THE SHARP ONE IS THE ARITY, not the absence: a write that pops ONE of its two arguments
# answers 0 exactly as it should and leaves a single slot behind, which rows 0x1/0x2/0x4 pass
# straight through -- they compare the pushed 0 against an immediate 0, both on top. Only
# rows 0x8 and 0x10, which put an operand UNDERNEATH the write inside ONE expression, can
# see it: measured 0x2ABE7 on arm64, exactly 0x2ABFF minus those two bits and nothing else.
mut "$B" '      for (i = 0; i < argc; i++) A64Pop(b, p, r, psd, A_SCR1);' '      ;   /* control: the arguments are not popped */'
run fire "a64-port-no-pop" arm64 portio "x_portio\.hc"
mut "$A" '      for (i = 0; i < argc; i++) A32PopPair(b, p, r, psd, M_SCR0, M_SCR1);' '      ;   /* control: the arguments are not popped */'
run fire "a32-port-no-pop" arm32 portio "x_portio\.hc"
mut "$K" '      for (i = 0; i < argc; i++) KPopPair(b, p, r, psd, K_SCR0HI, K_SCR0LO);' '      ;   /* control: the arguments are not popped */'
run fire "k-port-no-pop" m68k portio "x_portio\.hc"
mut "$B" '      int argc = (ic->ic_code == IC_PORT_OUT_U8 || ic->ic_code == IC_PORT_OUT_U16 ||' '      int argc = 1; if (0) argc = (ic->ic_code == IC_PORT_OUT_U8 || ic->ic_code == IC_PORT_OUT_U16 ||'
run fire "a64-port-write-arity" arm64 portio "x_portio\.hc"

# AND THE REFERENCE'"'"'S OWN HALF, OBSERVED ON arm64 AND NOT ON x86-64 -- WHICH IS THE POINT,
# AND WHICH WAS MEASURED BOTH WAYS BEFORE BEING WRITTEN DOWN. Withdrawing rv64'"'"'s `li a0,0`
# leaves the port number in a0, because a0 is ACC, ARG0 and RET0 at once there, and rv64 then
# answers 0x1A0 instead of 0x2ABFF. Run with ARMS=x86-64 that mutation prints `x86-64 ok*`:
# x86-64 has a STATED per-arm answer, so it keeps printing 0x555FF and matches its own row no
# matter what the reference does. The driver'"'"'s stale-row check does not help -- it fires only
# when the row equals rv64'"'"'s answer, and a broken reference prints something else. Run with
# ARMS=arm64 the same mutation FAILS. So an arm compared TO rv64 is the only one that reports
# it here, and tests/exec/oracle_manifest.tsv (pinning rv64'"'"'s own 0x2ABFF) is the only gate
# that catches it with no second arm at all. A differs row buys a per-arm answer and pays for
# it with that arm'"'"'s blindness to the reference.
mut "$C" '        EmitLoadImm64(buf, pptr, prip, RV_A0, 0);' '        ;   /* control: the reference leaves the port number in a0 */'
run fire "c-port-in-nonzero" arm64 portio "x_portio\.hc"

# ── RAW-BYTE BODIES (`BYTES;`, Kernel/Arch/<isa>/ArchStack.HC) ─────────────────────────────
# Each arm's GetRSP/GetRBP is that ISA's machine code, copied by the NEUTRAL loop and read by no
# backend. raw-bytes-check pins every byte against GNU as; these show x_getrsp.hc's RELATIONS
# also catch a wrong body when it RUNS, one arm and one row group at a time.
mut "$G" 'DU8	0x48, 0x8D, 0x44, 0x24, 0x08;' 'DU8	0x48, 0x89, 0xE8, 0x90, 0x90;'
run fire "rawbytes-x86-rsp-is-rbp"   x86-64 getrsp "x_getrsp\.hc"
mut "$H" 'DU8	0xE0, 0x03, 0x00, 0x91;' 'DU8	0xE0, 0x03, 0x1D, 0xAA;'
run fire "rawbytes-a64-sp-is-fp"     arm64 getrsp "x_getrsp\.hc"
mut "$I" 'DU8	0x00, 0x10, 0xA0, 0xE3;	// mov r1, #0  --' 'DU8	0x01, 0x10, 0xA0, 0xE3;	// mov r1, #0  --'
run fire "rawbytes-a32-high-half-set" arm32 getrsp "x_getrsp\.hc"
mut "$J" 'DU8	0x22, 0x0E;' 'DU8	0x22, 0x0F;'
run fire "rawbytes-k-fp-is-sp"       m68k getrsp "x_getrsp\.hc"
# An UNSET high half on each pair arm -- the defect rv32's shared rv64 body really had. Only a
# read made directly after a call returning -1 can see it (x_getrsp.hc's SpAfterOnes).
mut "$I" 'DU8	0x00, 0x10, 0xA0, 0xE3;	// mov r1, #0  --' 'DU8	0x00, 0x00, 0xA0, 0xE1;	// mov r0, r0  --'
run fire "rawbytes-a32-high-half-unset" arm32 getrsp "x_getrsp\.hc"
mut "$J" 'DU8	0x70, 0x00;		// moveq #0,d0  --' 'DU8	0x4E, 0x71;		// nop  --'
run fire "rawbytes-k-high-half-unset" m68k getrsp "x_getrsp\.hc"
mut "$Q" '	mv	a0,sp
	li	a1,0
' '	mv	a0,sp
'
run fire "rv32-asp-high-half-unset"  rv32 getrsp "x_getrsp\.hc"
# Call, one wrong body per arm (x_callptr.hc).
mut "$L" 'DU8	0xFF, 0xD7;' 'DU8	0x90, 0x90;'
run fire "rawbytes-x86-call-skipped" x86-64 callptr "x_callptr\.hc"
mut "$M" 'DU8	0x00, 0x00, 0x3F, 0xD6;' 'DU8	0x1F, 0x20, 0x03, 0xD5;'
run fire "rawbytes-a64-call-skipped" arm64 callptr "x_callptr\.hc"
mut "$N" 'DU8	0x00, 0x20, 0x9D, 0xE5;' 'DU8	0x04, 0x20, 0x9D, 0xE5;'
run fire "rawbytes-a32-reads-high-word" arm32 callptr "x_callptr\.hc"
mut "$O" 'DU8	0x22, 0x2F, 0x00, 0x08;' 'DU8	0x22, 0x2F, 0x00, 0x04;'
run fire "rawbytes-k-reads-high-word" m68k callptr "x_callptr\.hc"
mut "$R" '	lw	ra,12(sp)' '	lw	ra,8(sp)'
run fire "rv32-asp-call-wrong-ra"    rv32 callptr "x_callptr\.hc"
# Sqrt/Sqr/Abs, one wrong body per arm (x_f64contract.hc, whose rows are IEEE bit patterns).
mut "$S" 'DU8	0xF2, 0x0F, 0x51, 0xC0;' 'DU8	0xF2, 0x0F, 0x59, 0xC0;'
run fire "rawbytes-x86-sqrt-is-mul"  x86-64 f64contract "x_f64contract\.hc"
mut "$T" 'DU8	0x00, 0xC0, 0x60, 0x1E;' 'DU8	0x00, 0x40, 0x61, 0x1E;'
run fire "rawbytes-a64-abs-is-neg"   arm64 f64contract "x_f64contract\.hc"
mut "$U" 'DU8	0xC0, 0x0B, 0xB1, 0xEE;' 'DU8	0x00, 0x0B, 0x20, 0xEE;'
run fire "rawbytes-a32-sqrt-is-mul"  arm32 f64contract "x_f64contract\.hc"
mut "$V" 'DU8	0xF2, 0x00, 0x00, 0x04;' 'DU8	0xF2, 0x00, 0x00, 0x23;'
run fire "rawbytes-k-sqrt-is-mul"    m68k f64contract "x_f64contract\.hc"
# NOT `sw a1`: a single argument is evaluated into a0:a1 and reloaded as a0:s1, so a1 always
# equals s1 at the call and that mutation is EQUIVALENT in this backend (measured: it passed).
mut "$W" '	sw	s1,4(sp)
	fld	fa0,0(sp)
	fsqrtd' '	sw	a0,4(sp)
	fld	fa0,0(sp)
	fsqrtd'
run fire "rv32-asp-sqrt-wrong-high"  rv32 f64contract "x_f64contract\.hc"
# The neutral copy itself: bytes emitted in the wrong order within an 8-byte chunk.
mut "$C" '    if (buf) *(*pptr)++ = (U8)(((U64)ic->ic_data >> (8 * k)) & 0xFF);' '    if (buf) *(*pptr)++ = (U8)(((U64)ic->ic_data >> (8 * (n - 1 - k))) & 0xFF);'
run fire "rawbytes-copy-reversed"    x86-64 getrsp "x_getrsp\.hc"

echo "backend-controls: $ran control(s) ran"
if [ -n "$SEL" ]; then
  echo "backend-controls: FILTERED by '$SEL' -- $skipped control(s) NOT run; this is not a full run"
fi
if [ "$(changed)" -ne 0 ]; then echo "backend-controls: TREE NOT RESTORED"; fail=1; fi
[ "$fail" -eq 0 ] && echo "backend-controls: OK — every control behaved as required" \
                  || echo "backend-controls: FAIL"
exit "$fail"
