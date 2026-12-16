#!/usr/bin/env bash
# run_k6_parity.sh -- K6 of docs/SELF_HOST_PER_ISA.md: the GUEST compiler on each stack arm
# (x86-64, arm64, m68k) compiles every exec-oracle case (tests/x86/exec/x_*.hc) at its own
# prompt, runs main(), and the answer must equal the HOST compiler's `--target <arm>` answer for
# the same source.
#
# THE HOST ANSWERS COME FROM THE EXEC ORACLE'S LAST RUN (build/execoracle/.answer.<arm>), which
# `make cross-exec-oracle` runs just before this. Recompiling every case per arm here would
# double the gate's time for the same numbers. A missing answer file is a FAILURE, never a skip.
#
# Each case boots a FRESH prompt image (tools/k6_parity.py says why) and is sent as one block.
# Two rewrites, both reported per case: `#include "/Kernel/..."` is replaced by the file's text
# (the image has no file system), and a bare file-scope prototype becomes `extern` (the guest
# front end, like stock TempleOS, parses `T F(a);` as a DEFINITION with an empty body).
#
# CLASSES (tools/k6_parity.py): AGREE counts. DISAGREE, TRANSFER, NOANSWER and NOEXPECT always
# fail, except a DISAGREE that tests/k6_parity_differs.tsv gives a reason for (KNOWN; STALE, a
# failure, once that case agrees). REFUSED,
# FRONTEND and FAULT are reported per case and held by the FLOOR, tests/k6_parity_floor.tsv: a
# per-arm lower bound on AGREE that may rise and must never fall. A case that stops agreeing
# (a lowering that regressed to a refusal, the quiet direction) is a failure that way.
#
#   tests/scripts/run_k6_parity.sh             every stack arm, every case
#   ARMS=arm64 tests/scripts/run_k6_parity.sh  one arm
#   tests/scripts/run_k6_parity.sh x_call      cases whose name contains x_call (floor not checked)
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
# Only the STACK arms have a prompt image (Compiler/BackStk.HC). ARMS is shared with
# run_exec_oracle.sh, so `ARMS=arm32 make cross-exec-oracle` reaches here with none of them: K6
# has nothing to measure on that run, which is said, not failed.
want=""
for a in ${ARMS:-x86-64 arm64 m68k}; do
  case "$a" in x86-64|arm64|m68k) want="$want $a" ;; esac
done
ARMS="${want# }"
[ -n "$ARMS" ] || { echo "k6-parity: no stack arm in this run's ARMS -- K6 measures x86-64, arm64 and m68k only"; exit 0; }
SEL="${1:-}"
CASES="$ROOT/tests/x86/exec"
FLOOR="$ROOT/tests/k6_parity_floor.tsv"
DIFFERS="$ROOT/tests/k6_parity_differs.tsv"
ANS="$ROOT/build/execoracle"
OUT="$ROOT/build/k6"
rm -rf "$OUT" && mkdir -p "$OUT" || exit 1

files=()
for f in "$CASES"/x_*.hc; do
  [ -n "$SEL" ] && case "$(basename "$f")" in *"$SEL"*) ;; *) continue ;; esac
  files+=("$f")
done
[ "${#files[@]}" -gt 0 ] || { echo "k6-parity: FAIL -- no case matched '${SEL}' in $CASES" >&2; exit 1; }

rc=0
for a in $ARMS; do
  [ -s "$ANS/.answer.$a" ] || {
    echo "k6-parity: FAIL $a -- no host answers ($ANS/.answer.$a); run make cross-exec-oracle first" >&2
    rc=1; continue; }
  elf="$(/bin/bash "$ROOT/tests/scripts/run_kernel_smoke.sh" --arch "$a" --build-repl 2>"$OUT/$a.build.log" | tail -1)"
  [ -f "$elf" ] || { echo "k6-parity: FAIL $a -- prompt image build failed ($OUT/$a.build.log)" >&2; rc=1; continue; }
  python3 -I "$ROOT/tools/k6_parity.py" "$a" "$elf" "${files[@]}" --expect "$ANS/.answer.$a" \
    --extern-protos --log "$OUT/$a" >"$OUT/$a.txt" 2>&1
  # A DISAGREE whose guest answer is the one tests/k6_parity_differs.tsv states (with its reason) is
  # KNOWN; any other value stays a DISAGREE, and a stated case that AGREES is STALE. A row whose
  # answer is `FRONTEND:<text>` waives a FRONTEND line containing exactly that error text, nothing else.
  awk -F'\t' -v a="$a" 'FNR==NR { if ($0 !~ /^#/ && ($2==a || $2=="*")) d[$1]=$3; next }
       { split($0, f, " ") }
       f[2]=="DISAGREE" && (f[1] in d) && f[4]==d[f[1]] { sub(/DISAGREE/, "KNOWN   ") }
       f[2]=="FRONTEND" && (f[1] in d) && d[f[1]] ~ /^FRONTEND:/ &&
         index($0, substr(d[f[1]], 10)) { sub(/FRONTEND/, "KNOWN   ") }
       f[2]=="AGREE" && (f[1] in d) { sub(/AGREE/, "STALE") }
       { print }' "$DIFFERS" "$OUT/$a.txt" >"$OUT/$a.cls"
  mv "$OUT/$a.cls" "$OUT/$a.txt"
  # FAULT too: a guest crash is never an answer (a selected run used to print OK over one).
  bad="$(awk '$2=="DISAGREE"||$2=="FAULT"||$2=="TRANSFER"||$2=="NOANSWER"||$2=="NOEXPECT"||$2=="STALE"' "$OUT/$a.txt")"
  agree="$(awk '$2=="AGREE"' "$OUT/$a.txt" | wc -l | tr -d ' ')"
  if [ -n "$bad" ]; then
    echo "k6-parity: FAIL $a --" >&2
    echo "$bad" | sed 's/^/    /' >&2
    rc=1
  fi
  fl="$(awk -v a="$a" '$1==a{print $2}' "$FLOOR" 2>/dev/null)"
  if [ -z "$SEL" ]; then
    if [ -z "$fl" ]; then
      echo "k6-parity: FAIL $a -- no floor row in $FLOOR" >&2; rc=1
    elif [ "$agree" -lt "$fl" ]; then
      echo "k6-parity: FAIL $a -- $agree agree, BELOW the floor $fl: a case that agreed no longer does" >&2
      rc=1
    fi
  fi
  echo "k6 $a: ${#files[@]} cases:$(awk '$1!="k6"{print $2}' "$OUT/$a.txt" | sort | uniq -c | awk '{printf " %s=%s", $2, $1}')"
  awk '$2!="AGREE" && $1!="k6"' "$OUT/$a.txt" | sed 's/^/    /'
done
[ "$rc" -eq 0 ] && echo "k6-parity: OK -- the guest compiler agrees with the host on every case counted above (logs: $OUT)"
exit "$rc"
