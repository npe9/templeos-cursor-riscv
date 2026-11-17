#!/bin/bash
# xchg-atomic-check -- the ATOMIC intrinsics are atomic on every arm, asserted on the bytes.
# Three suites: IC_XCHG_I64 (tests/x86/exec/x_xchg.hc), IC_LOCK_BTS/BTR/BTC
# (tests/x86/exec/x_lbit.hc), and IC_HLT (tests/x86/form/hlt.hc), which is not atomic but has
# the same problem in a stronger form: a halt cannot run under the harness at all, so no value
# row can see whether it was emitted. The name predates the second and third suites.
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
  esac
}

fail=0
for suite in xchg lbit hlt; do
  case "$suite" in
    xchg) SRC=tests/x86/exec/x_xchg.hc; DECL='^public _intern IC_XCHG_I64'; CALL='XchgPrimI64[(]' ;;
    lbit) SRC=tests/x86/exec/x_lbit.hc; DECL='^public _intern IC_LOCK_BT[SRC]'; CALL='LBt[src]Prim[(]' ;;
    hlt)  SRC=tests/x86/form/hlt.hc; DECL='^ \* '; CALL='^ +HLT;' ;;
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
  esac
  [ "$suite" = hlt ] && grep -qE "$CALL" "$CTL" && { echo "xchg-atomic: $suite: the control rewrite did not apply"; exit 1; }
  [ "$suite" != hlt ] && grep -qE "$DECL" "$CTL" && { echo "xchg-atomic: $suite: the control rewrite did not apply"; exit 1; }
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
      noun=atomic; [ "$suite" = hlt ] && noun=halt
    printf 'xchg-atomic: ok   %-4s %-7s %s %s of %s call sites; 0 in the plain control\n' \
        "$suite" "$arm" "$got_real" "$noun" "$want"
    fi
  done
done
[ "$fail" = 0 ] || exit 1
echo "xchg-atomic: OK -- every call site is atomic (and every HLT a halt) on all six targets, and the predicate says no to a plain one"
