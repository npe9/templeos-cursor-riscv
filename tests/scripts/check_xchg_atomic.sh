#!/bin/bash
# xchg-atomic-check -- IC_XCHG_I64 is ATOMIC on every arm, asserted on the bytes.
#
# tests/x86/exec/x_xchg.hc checks every VALUE an exchange produces, and none of its rows can
# see atomicity: on one hart a plain load-then-store passes them all. So this disassembles the
# same fixture for each arm and requires the arm's atomic form ONCE PER CALL SITE -- not merely
# present, because a lowering that took the atomic path for one shape and a plain one for
# another would still show the instruction.
#
#   rv64    amoswap.d.aqrl
#   rv32    csrrci ..mstatus  (IRQs masked: rv32 has no 64-bit AMO) and NO amoswap at all,
#           because host/rv32_lift.c narrows any .d AMO to .w without a word
#   x86-64  xchg %rax,(%rdx)
#   arm64   ldaxr + stlxr
#   arm32   ldrexd + strexd
#   m68k    cas2l
#
# THE PREDICATE MUST BE ABLE TO SAY NO. The same fixture is compiled a second time with
# XchgPrimI64 as an ordinary HolyC load-then-store instead of the intrinsic, and every arm's
# count must then be ZERO. A pattern that matched something else in the image (a prologue, the
# statement lock) would fail that half, which is the vacuous shape this gate exists to avoid.
#
# Needs the cross toolchains cross-exec-oracle needs; it runs as part of that target.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1
SRC=tests/x86/exec/x_xchg.hc
OUT=build/xchgatomic
rm -rf "$OUT"; mkdir -p "$OUT"
[ -x ./holyc-riscv ] || { echo "xchg-atomic: no ./holyc-riscv -- run make first" >&2; exit 1; }

# One call site per `XchgPrimI64(` after the declaration line.
want=$(grep -v '^public _intern IC_XCHG_I64' "$SRC" | grep -o 'XchgPrimI64(' | wc -l | tr -d ' ')
[ "$want" -gt 0 ] || { echo "xchg-atomic: the fixture has no call sites -- it measures nothing"; exit 1; }

# The control fixture: the same calls, through a plain non-atomic HolyC body.
CTL="$OUT/x_xchg_plain.hc"
sed 's/^public _intern IC_XCHG_I64 I64 XchgPrimI64(I64 \*dst, I64 d);$/I64 XchgPrimI64(I64 *dst, I64 d)\
{\
  I64 o = *dst;\
  *dst = d;\
  return o;\
}/' "$SRC" > "$CTL"
grep -q '^public _intern IC_XCHG_I64' "$CTL" && { echo "xchg-atomic: the control rewrite did not apply"; exit 1; }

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
count() {  # arm disassembly-file -> number of atomic exchanges it holds
  local f="$2" a b
  case "$1" in
    rv64)   grep -cE '[[:space:]]amoswap\.d\.aqrl[[:space:]]' "$f" ;;
    rv32)   a=$(grep -cE '[[:space:]]csrrci[[:space:]].*mstatus' "$f")
            b=$(grep -cE '[[:space:]]amoswap' "$f")
            [ "$b" -eq 0 ] && echo "$a" || echo "NARROWED($b)" ;;
    x86-64) grep -cE '[[:space:]]xchg[[:space:]]+%rax,\(%rdx\)' "$f" ;;
    arm64)  a=$(grep -cE '[[:space:]]ldaxr[[:space:]]' "$f"); b=$(grep -cE '[[:space:]]stlxr[[:space:]]' "$f")
            [ "$a" -eq "$b" ] && echo "$a" || echo "UNPAIRED($a/$b)" ;;
    arm32)  a=$(grep -cE '[[:space:]]ldrexd[[:space:]]' "$f"); b=$(grep -cE '[[:space:]]strexd[[:space:]]' "$f")
            [ "$a" -eq "$b" ] && echo "$a" || echo "UNPAIRED($a/$b)" ;;
    m68k)   grep -cE '[[:space:]]cas2l[[:space:]]' "$f" ;;
  esac
}

fail=0
for arm in rv64 rv32 x86-64 arm64 arm32 m68k; do
  for kind in real plain; do
    s="$SRC"; [ "$kind" = plain ] && s="$CTL"
    if ! HOLYC_INCLUDE_ROOT="$ROOT" ./holyc-riscv --target "$arm" "$s" -o "$OUT/$arm.$kind.bin" \
         >"$OUT/$arm.$kind.log" 2>&1; then
      echo "xchg-atomic: FAIL $arm -- the $kind fixture did not compile"; sed 's/^/    /' "$OUT/$arm.$kind.log" | tail -3
      fail=1; continue
    fi
    dis "$arm" "$OUT/$arm.$kind.bin" > "$OUT/$arm.$kind.dis" 2>&1
    eval "got_$kind=\$(count \"\$arm\" \"\$OUT/\$arm.\$kind.dis\")"
  done
  # shellcheck disable=SC2154
  if [ "$got_real" != "$want" ]; then
    echo "xchg-atomic: FAIL $arm -- $got_real atomic exchange(s) for $want call site(s)"; fail=1
  elif [ "$got_plain" != 0 ]; then
    echo "xchg-atomic: FAIL $arm -- the predicate counts $got_plain in the NON-atomic control;"
    echo "    it is matching something other than the exchange, so its pass above means nothing"; fail=1
  else
    printf 'xchg-atomic: ok   %-7s %s atomic of %s call sites; 0 in the plain control\n' "$arm" "$got_real" "$want"
  fi
done
[ "$fail" = 0 ] || exit 1
echo "xchg-atomic: OK -- every call site is atomic on all six targets, and the predicate says no to a plain one"
