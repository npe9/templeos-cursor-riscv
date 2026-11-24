#!/bin/bash
# guest-session-smoke: tools/guest/hc.py, the request/response driver the `templeos` skill and the
# templeos-guest agent are built on, still works against the product REPL image.
#
# Asserts, each on the guest's own words:
#   * `1+2;` answers ans=3, and a definition then a call answers ans=144;
#   * a top-level pointer global with an initialiser compiles and holds its value (`g_init+1` = 32);
#   * a null-pointer load in a function runs the trap debugger (mcause 5, mtval 0x10), which returns to the
#     prompt by itself after its 2 s key wait ("fault in that line"), inside the same `send`;
#   * the prompt still answers afterwards (the session survives a fault), including after the
#     debugger is answered with `q`, which must not leak into the next line;
#   * `sym AsmStep` equals the guest's own FnAddr("AsmStep") (the map is the image's);
#   * NEGATIVE: after `stop`, `send` must FAIL -- a driver that "answers" a dead guest is the
#     vacuous shape this gate exists to rule out.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ELF="${ELF:-$ROOT/build/repl-cmp.elf}"
[ -f "$ELF" ] || { echo "FAIL guest-session — no $ELF (make kernel-repl-exepubs-smoke)" >&2; exit 1; }
D="$(mktemp -d)"
HC() { python3 -I "$ROOT/tools/guest/hc.py" --dir "$D" "$@"; }
cleanup() { HC stop >/dev/null 2>&1; rm -rf "$D"; }
trap cleanup EXIT
fail=0
bad() { echo "FAIL guest-session — $1" >&2; fail=1; }

HC start --elf "$ELF" --gdb-port 0 --timeout 240 >/dev/null || { bad "no prompt after boot"; HC log --tail 30 >&2; exit 1; }

out="$(HC send '1+2;')"; [ "$out" = "ans=3" ] || bad "1+2; answered [$out]"
out="$(HC send 'I64 Sq(I64 x){return x*x;}' 'Sq(12);' | tail -1)"; [ "$out" = "ans=144" ] || bad "Sq(12); answered [$out]"
# A top-level pointer global WITH an initialiser. This faulted inside the guest compiler
# (PrsVarInit+0x4B4, mtval 0x55): the host compiler that builds it loaded through `(tmpc-1)` once
# more before `->raw_type` (host/parser.c, the `->` on a parenthesised value). The case
# tests/x86/exec/x_arrowparen.hc pins the codegen; this row pins the symptom a user sees.
out="$(HC send 'I64 *g_init=0x18;' 'g_init+1;' 2>&1 | tail -1)"; [ "$out" = "ans=32" ] || bad "I64 *g_init=0x18; g_init+1; answered [$out] (want ans=32: pointer scaling by 8)"

# Inside a function so the fault is the user's load, not the compiler's: at top level this line
# used to fault in the guest compiler itself (PrsVarInit+0x4b4, the row above; fixed 2026-11-24).
out="$(HC send 'I64 Bad(){I64 *p=0x10; return *p;}' 'Bad;' 2>&1)"; rc=$?
[ "$rc" = 0 ] || bad "a fault did not come back to the prompt (send exit $rc)"
printf '%s\n' "$out" | grep -q 'mcause  0000000000000005' || bad "fault: no mcause 5"
printf '%s\n' "$out" | grep -qE 'mtval( *=|  +)0*10\b|mtval=10\b' || { bad "fault: mtval is not 0x10"; printf '%s\n' "$out" | grep -naE 'mtval|mcause' | head -6 >&2; }
printf '%s\n' "$out" | grep -q 'fault in that line' || bad "fault: no 'fault in that line'"
printf '%s\n' "$out" | grep -q 'trap debugger ran' || bad "fault: hc did not report the debugger"
out="$(HC send '40+2;')"; [ "$out" = "ans=42" ] || bad "after the fault, 40+2; answered [$out]"
# The debugger's `q` must be CONSUMED: it used to be re-enqueued, and the next line read `q40+2;`.
HC send --dbg q 'Bad;' >/dev/null 2>&1
out="$(HC send '40+2;')"; [ "$out" = "ans=42" ] || bad "after a fault answered with q, 40+2; answered [$out] (q leaked into the REPL?)"

want="$(HC sym AsmStep | sed -n 's/^AsmStep = 0x//p')"
got="$(HC send 'FnAddr("AsmStep");' | sed -n 's/^ans=//p')"
if [ -z "$want" ] || [ -z "$got" ]; then bad "sym/FnAddr gave nothing (sym=[$want] guest=[$got])"
elif [ "$((16#$want))" != "$got" ]; then bad "sym AsmStep 0x$want != guest FnAddr $got (map is not this image's)"; fi

HC stop >/dev/null
if HC send '1+1;' >/dev/null 2>&1; then bad "send to a STOPPED session succeeded"; fi

[ "$fail" = 0 ] && echo "guest-session: OK (answer, define+call, fault -> debugger -> prompt, sym == FnAddr, dead session refused)"
exit $fail
