#!/bin/bash
# Byte oracle for the generated x86 encoder (host/backend/x86/). See docs/MULTIARCH.md §3.
#
# Standalone, like relax-test: the encoder is NOT in COMPILER_SOURCES yet (wiring it behind
# the TargetBackend vtable needs M4c-core). This gate checks the encoder itself.
#
# Two legs:
#   1. tests/x86/x86_oracle.py — our bytes and clang's bytes are both disassembled by the
#      SAME disassembler and the decoded text compared, so equal-length alternate encodings
#      are not false failures.
#   2. tests/x86/cases/golden.txt — exact bytes pinned by hand, so a systematic
#      clang+objdump agreement failure cannot pass silently.
#
# Requires clang and objdump from the Xcode Command Line Tools. llvm-mc is NOT required
# (it is not installed on the dev host).
set -euo pipefail
cd "$(dirname "$0")/.."/..
ROOT=$(pwd)
OUT=${TMPDIR:-/tmp}/holyc-x86-stress.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

: "${DEVELOPER_DIR:=/Library/Developer/CommandLineTools}"
export DEVELOPER_DIR

for t in clang objdump python3; do
  command -v "$t" >/dev/null 2>&1 || { echo "x86-asm-stress: SKIP-BLOCKER: $t not found" >&2; exit 1; }
done

echo "== regenerating the table from Compiler/OpCodes.DD =="
python3 tools/x86/gen_x86_tab.py Compiler/OpCodes.DD "$OUT/x86_tab.inc"
if ! diff -u host/backend/x86/x86_tab.inc "$OUT/x86_tab.inc" > "$OUT/tab.diff"; then
  echo "x86-asm-stress: FAIL: host/backend/x86/x86_tab.inc is stale or hand-edited." >&2
  echo "  Regenerate: python3 tools/x86/gen_x86_tab.py Compiler/OpCodes.DD host/backend/x86/x86_tab.inc" >&2
  head -40 "$OUT/tab.diff" >&2
  exit 1
fi
echo "   committed table matches the generator"

echo "== building the encoder driver =="
cc -std=c11 -Wall -Wextra -Werror -O1 -o "$OUT/x86enc" \
   tests/x86/enc_main.c host/backend/x86/x86_enc.c host/backend/x86/x86_asm.c \
   host/backend/relax.c
"$OUT/x86enc" --counts

echo "== oracle =="
# All three legs. Leaving one off is a silent weakening -- the negatives leg reported
# "0 refused as required" and looked green the first time it was added but not passed here.
python3 tests/x86/x86_oracle.py "$OUT/x86enc" \
  tests/x86/cases/integer64.txt tests/x86/cases/golden.txt tests/x86/cases/negatives.txt \
  tests/x86/cases/blocks.txt tests/x86/cases/blocks_negative.txt
echo "✓ x86-asm-stress"
