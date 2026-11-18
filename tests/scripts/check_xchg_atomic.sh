#!/bin/bash
# xchg-atomic-check -- the ATOMIC intrinsics are atomic on every arm, asserted on the bytes.
# Three suites: IC_XCHG_I64 (tests/x86/exec/x_xchg.hc), IC_LOCK_BTS/BTR/BTC
# (tests/x86/exec/x_lbit.hc), and IC_HLT (tests/x86/form/hlt.hc), which is not atomic but has
# the same problem in a stronger form: a halt cannot run under the harness at all, so no value
# row can see whether it was emitted. IC_INVLPG (tests/x86/exec/x_invlpg.hc) is the fourth, for
# the same reason: no harness maps a page whose translation could change under it, so its value
# rows pass with the flush deleted. The name predates every suite after the first.
#
# The fixtures check every VALUE the operations produce, and none of their rows can see
# atomicity: on one hart a plain load-then-store passes them all. So this disassembles each
# fixture for each arm and requires the arm's atomic form ONCE PER CALL SITE -- not merely
# present, because a lowering that took the atomic path for one shape and a plain one for
# another would still show the instruction.
#
#   xchg  rv64 amoswap.d.aqrl | rv32 csrrci ..mstatus and NO amoswap (host/rv32_lift.c narrows
#         any .d AMO to .w without a word) | x86-64 xchg %rax,(%rdx) | arm64 ldaxr = stlxr |
#         arm32 ldrexd = strexd | m68k cas2l
#   lbit  rv64/rv32 lr.w.aqrl = sc.w.rl | x86-64 lock bt{s,r,c} | arm64 ldaxrb = stlxrb |
#         arm32 ldrexb = strexb | m68k casb
#   hlt   rv64/rv32 wfi | x86-64 hlt | arm64 wfi | arm32 wfi | m68k stop  (control: PAUSE)
#   invlpg rv64/rv32 sfence.vma | x86-64 invlpg (%rax) | arm64 ubfx #12,#44 = dsb ishst = tlbi
#         vaae1is = dsb ish = isb | arm32 dsb ishst = TLBIMVAAIS = dsb ish = isb | m68k save DFC =
#         DFC 5 = pflush = DFC 1 = pflush = restore (a 68040 pflush matches ONE function code)
#   tsc   rv64 rdtime | rv32 rdtimeh = rdtime = rdtimeh = bne (the torn-read retry) | x86-64
#         rdtsc = shl $32,%rdx = or %rdx,%rax | arm64 mrs cntvct_el0 | arm32 mrrc with lo r4 and
#         hi r5 | m68k the software counter's whole load/add/addx/store (tests/x86/exec/x_tsc.hc)
#         (a "=" is the NEXT instruction: the operand prep and barriers are counted, not only the
#         flush, since the harness's own startup flush would otherwise satisfy a bare match)
#
# THE PREDICATE MUST BE ABLE TO SAY NO. Each fixture is compiled a second time with its
# primitives as ordinary non-atomic HolyC bodies instead of intrinsics, and every arm's count
# must then be ZERO. A pattern that matched something else in the image (a prologue, the
# statement lock) would fail that half, which is the vacuous shape this gate exists to avoid.
#
# Needs the cross toolchains cross-exec-oracle needs; it runs as part of that target.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1
OUT=build/xchgatomic
rm -rf "$OUT"; mkdir -p "$OUT"
[ -x ./holyc-riscv ] || { echo "xchg-atomic: no ./holyc-riscv -- run make first" >&2; exit 1; }

dis() {   # arm blob -> disassembly on stdout
  case "$1" in
    rv64)   riscv64-unknown-elf-objdump -D -b binary -m riscv:rv64 "$2" ;;
    rv32)   riscv64-unknown-elf-objdump -D -b binary -m riscv:rv32 "$2" ;;
    x86-64) x86_64-elf-objdump -D -b binary -m i386:x86-64 "$2" ;;
    arm64)  aarch64-elf-objdump -D -b binary -m aarch64 "$2" ;;
    arm32)  arm-none-eabi-objdump -D -b binary -m arm "$2" ;;
    m68k)   m68k-elf-objdump -D -b binary -m m68k:68040 "$2" ;;
  esac
}
pair() {  # file load-regex store-regex -> the count, or UNPAIRED(a/b)
  local a b
  a=$(grep -cE "[[:space:]]$2[[:space:]]" "$1"); b=$(grep -cE "[[:space:]]$3[[:space:]]" "$1")
  [ "$a" -eq "$b" ] && echo "$a" || echo "UNPAIRED($a/$b)"
}
seq() {   # file regex... -> how many times the regexes match CONSECUTIVE instruction lines.
          # awk -v strips backslash escapes, so write a literal ( or $ as [(] / [$], never \( / \$.
  local f="$1"; shift
  awk -v n="$#" -v pats="$(printf '%s\034' "$@")" '
    BEGIN { split(pats, P, "\034") }
    /^ *[0-9a-f]+:/ { L[++m] = $0 }
    END { c = 0
          for (i = 1; i + n - 1 <= m; i++) { ok = 1
            for (j = 1; j <= n; j++) if (L[i + j - 1] !~ P[j]) { ok = 0; break }
            c += ok }
          print c }' "$f"
}
count() {  # suite arm disassembly-file -> number of atomic operations it holds
  local f="$3" a b
  case "$1:$2" in
    xchg:rv64)   grep -cE '[[:space:]]amoswap\.d\.aqrl[[:space:]]' "$f" ;;
    xchg:rv32)   a=$(grep -cE '[[:space:]]csrrci[[:space:]].*mstatus' "$f")
                 b=$(grep -cE '[[:space:]]amoswap' "$f")
                 [ "$b" -eq 0 ] && echo "$a" || echo "NARROWED($b)" ;;
    xchg:x86-64) grep -cE '[[:space:]]xchg[[:space:]]+%rax,\(%rdx\)' "$f" ;;
    xchg:arm64)  pair "$f" ldaxr stlxr ;;
    xchg:arm32)  pair "$f" ldrexd strexd ;;
    xchg:m68k)   grep -cE '[[:space:]]cas2l[[:space:]]' "$f" ;;
    lbit:rv64|lbit:rv32) pair "$f" 'lr\.w\.aqrl' 'sc\.w\.rl' ;;
    lbit:x86-64) grep -cE '[[:space:]]lock[[:space:]]+bt[src]l?[[:space:]]' "$f" ;;
    lbit:arm64)  pair "$f" ldaxrb stlxrb ;;
    lbit:arm32)  pair "$f" ldrexb strexb ;;
    lbit:m68k)   grep -cE '[[:space:]]casb[[:space:]]' "$f" ;;
    hlt:x86-64)  grep -cE '[[:space:]]hlt[[:space:]]*$' "$f" ;;
    hlt:m68k)    grep -cE '[[:space:]]stop[[:space:]]' "$f" ;;
    hlt:*)       grep -cE '[[:space:]]wfi[[:space:]]*$' "$f" ;;
    invlpg:rv64|invlpg:rv32) grep -cE '[[:space:]]sfence\.vma[[:space:]]' "$f" ;;
    invlpg:x86-64) grep -cE '[[:space:]]invlpg[[:space:]]+\(%rax\)' "$f" ;;
    invlpg:arm64) seq "$f" 'ubfx[[:space:]]+x10, x10, #12, #44' 'dsb[[:space:]]+ishst' \
                    'tlbi[[:space:]]+vaae1is, x10' 'dsb[[:space:]]+ish$' 'isb' ;;
    invlpg:arm32) seq "$f" 'dsb[[:space:]]+ishst' 'mcr[[:space:]]+15, 0, r[0-9]+, cr8, cr3, [{]3[}]' \
                    'dsb[[:space:]]+ish$' 'isb' ;;
    tsc:rv64)    grep -cE '[[:space:]]rdtime[[:space:]]+a0$' "$f" ;;
    tsc:rv32)    seq "$f" 'rdtimeh[[:space:]]+a1$' 'rdtime[[:space:]]+a0$' 'rdtimeh[[:space:]]+t6$' 'bne[[:space:]]+t6,a1,' ;;
    tsc:x86-64)  seq "$f" '[[:space:]]rdtsc' 'shl[[:space:]]+[$]0x20,%rdx' 'or[[:space:]]+%rdx,%rax' ;;
    tsc:arm64)   grep -cE '[[:space:]]mrs[[:space:]]+x9, cntvct_el0' "$f" ;;
    tsc:arm32)   grep -cE '[[:space:]]mrrc[[:space:]]+15, 1, r4, r5, cr14' "$f" ;;
    tsc:m68k)    seq "$f" 'moveal[[:space:]]+#4718600,%a1' 'movel[[:space:]]+%a1@,%d0' 'movel[[:space:]]+%a1@[(]4[)],%d1' \
                   'moveq[[:space:]]+#0,%d2' 'moveq[[:space:]]+#1,%d3' 'addl[[:space:]]+%d3,%d1' 'addxl[[:space:]]+%d2,%d0' \
                   'movel[[:space:]]+%d0,%a1@$' 'movel[[:space:]]+%d1,%a1@[(]4[)]' ;;
    invlpg:m68k) seq "$f" 'movec[[:space:]]+%dfc,%d2' 'moveq[[:space:]]+#5,%d3' 'movec[[:space:]]+%d3,%dfc' \
                   'pflush[[:space:]]+%a1@' 'moveq[[:space:]]+#1,%d3' 'movec[[:space:]]+%d3,%dfc' \
                   'pflush[[:space:]]+%a1@' 'movec[[:space:]]+%d2,%dfc' ;;
  esac
}

fail=0
for suite in xchg lbit hlt invlpg tsc; do
  case "$suite" in
    xchg) SRC=tests/x86/exec/x_xchg.hc; DECL='^public _intern IC_XCHG_I64'; CALL='XchgPrimI64[(]' ;;
    lbit) SRC=tests/x86/exec/x_lbit.hc; DECL='^public _intern IC_LOCK_BT[SRC]'; CALL='LBt[src]Prim[(]' ;;
    hlt)  SRC=tests/x86/form/hlt.hc; DECL='^ \* '; CALL='^ +HLT;' ;;
    tsc)  SRC=tests/x86/exec/x_tsc.hc; DECL='^public _intern IC_GET_TSC|^ \* |^/\* '; CALL='GetTSCPrim[(]' ;;
    invlpg) SRC=tests/x86/exec/x_invlpg.hc; DECL='^public _intern IC_INVLPG|^ \* |^/\* '; CALL='InvlPgPrim[(]' ;;
  esac
  # One call site per call after the declaration lines.
  want=$(grep -vE "$DECL" "$SRC" | grep -oE "$CALL" | wc -l | tr -d ' ')
  [ "$want" -gt 0 ] || { echo "xchg-atomic: $suite: the fixture has no call sites -- it measures nothing"; exit 1; }
  # The control fixture: the same calls, through plain non-atomic HolyC bodies.
  CTL="$OUT/$suite.plain.hc"
  case "$suite" in
    xchg) sed 's/^public _intern IC_XCHG_I64 I64 XchgPrimI64(I64 \*dst, I64 d);$/I64 XchgPrimI64(I64 *dst, I64 d)\
{\
  I64 o = *dst;\
  *dst = d;\
  return o;\
}/' "$SRC" > "$CTL" ;;
    lbit) plain() {   # op-letter HolyC-update -> sed expression for that one declaration
            printf '%s' "s/^public _intern IC_LOCK_BT$1 Bool LBt$2Prim(U8 \\*bit_field, I64 bit);\$/"
            printf '%s' "Bool LBt$2Prim(U8 *bit_field, I64 bit)\\
{\\
  U8 *q = bit_field + (bit >> 3);\\
  I64 m = 1 << (bit \\& 7), o = (*q \\& m) != 0;\\
  *q = $3;\\
  return o;\\
}/"
          }
          sed -e "$(plain S s '*q | m')" -e "$(plain R r '*q \& ~m')" -e "$(plain C c '*q ^ m')" \
            "$SRC" > "$CTL" ;;
    hlt) sed 's/^\( *\)HLT;$/\1PAUSE;/' "$SRC" > "$CTL" ;;
    tsc) sed 's/^public _intern IC_GET_TSC I64 GetTSCPrim();$/I64 GetTSCPrim()\
{\
  return 0;\
}/' "$SRC" > "$CTL" ;;
    invlpg) sed 's/^public _intern IC_INVLPG U0 InvlPgPrim(U8 \*a);$/U0 InvlPgPrim(U8 *a)\
{\
}/' "$SRC" > "$CTL" ;;
  esac
  [ "$suite" = hlt ] && grep -qE "$CALL" "$CTL" && { echo "xchg-atomic: $suite: the control rewrite did not apply"; exit 1; }
  [ "$suite" = tsc ] && grep -qE '^public _intern IC_GET_TSC' "$CTL" && { echo "xchg-atomic: $suite: the control rewrite did not apply"; exit 1; }
  [ "$suite" = invlpg ] && grep -qE '^public _intern IC_INVLPG' "$CTL" && { echo "xchg-atomic: $suite: the control rewrite did not apply"; exit 1; }
  [ "$suite" != hlt ] && [ "$suite" != invlpg ] && [ "$suite" != tsc ] && grep -qE "$DECL" "$CTL" && { echo "xchg-atomic: $suite: the control rewrite did not apply"; exit 1; }
  for arm in rv64 rv32 x86-64 arm64 arm32 m68k; do
    for kind in real plain; do
      s="$SRC"; [ "$kind" = plain ] && s="$CTL"
      if ! HOLYC_INCLUDE_ROOT="$ROOT" ./holyc-riscv --target "$arm" "$s" -o "$OUT/$suite.$arm.$kind.bin" \
           >"$OUT/$suite.$arm.$kind.log" 2>&1; then
        echo "xchg-atomic: FAIL $suite $arm -- the $kind fixture did not compile"
        sed 's/^/    /' "$OUT/$suite.$arm.$kind.log" | tail -3
        fail=1; eval "got_$kind=none"; continue
      fi
      dis "$arm" "$OUT/$suite.$arm.$kind.bin" > "$OUT/$suite.$arm.$kind.dis" 2>&1
      eval "got_$kind=\$(count \"\$suite\" \"\$arm\" \"\$OUT/\$suite.\$arm.\$kind.dis\")"
    done
    # shellcheck disable=SC2154
    if [ "$got_real" != "$want" ]; then
      echo "xchg-atomic: FAIL $suite $arm -- $got_real matching operation(s) for $want call site(s)"; fail=1
    elif [ "$got_plain" != 0 ]; then
      echo "xchg-atomic: FAIL $suite $arm -- the predicate counts $got_plain in the NON-atomic control;"
      echo "    it is matching something other than the operation, so its pass above means nothing"; fail=1
    else
      noun=atomic; [ "$suite" = hlt ] && noun=halt; [ "$suite" = invlpg ] && noun=flush; [ "$suite" = tsc ] && noun=read
    printf 'xchg-atomic: ok   %-4s %-7s %s %s of %s call sites; 0 in the plain control\n' \
        "$suite" "$arm" "$got_real" "$noun" "$want"
    fi
  done
done
[ "$fail" = 0 ] || exit 1
echo "xchg-atomic: OK -- every call site is atomic (every HLT a halt, every InvlPg a flush, every GetTSC a whole read) on all six targets, and the predicate says no to a plain one"
