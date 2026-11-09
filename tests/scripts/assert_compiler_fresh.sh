#!/bin/bash
# Assert that holyc-riscv is STRICTLY NEWER than every compiler source, and rebuild it if not.
#
# `make` is not enough on its own. It treats a prerequisite as up to date when its mtime
# EQUALS the target's, and mtimes have one-second granularity -- so writing a source and
# building it inside the same second silently leaves the old object in place. That cost a round
# of debugging on 2026-11-09: a mutation was "restored", the file verified, `make` re-run with
# no error, and the MUTATED compiler went on to fail two cases, which reads exactly like the
# restore having been wrong or the test being broken. `ls -lT` showing the binary and the source
# sharing one second is what ended it.
#
# This is why "always rebuild, never `[ -x $BIN ] || make`" does NOT cover the class: that rule
# guards against not invoking make, and here make was invoked and believed it was finished.
#
# Used by every gate whose SUBJECT is the compiler -- x86-exec-oracle and codegen-bytediff --
# because a gate that tests a stale binary reports on code that is not in the tree. For
# codegen-bytediff the exposure is worse than for the oracle: it is the rv64 byte-identity gate
# the whole portable-backend refactor leans on, and a stale binary would compare the OLD bytes
# against the golden and pass.
#
# Usage: assert_compiler_fresh.sh <gate-name> <repo-root> [compiler-path]
set -u
GATE="${1:?gate name}"
ROOT="${2:?repo root}"
BIN="${3:-$ROOT/holyc-riscv}"

[ -e "$BIN" ] || { echo "$GATE: $BIN does not exist" >&2; exit 1; }

stale=$(python3 - "$BIN" "$ROOT/host" <<'EOF'
import os, sys
bin_path, root = sys.argv[1], sys.argv[2]
try:
    bt = os.stat(bin_path).st_mtime
except OSError:
    sys.exit(0)
out = []
for d, _, fs in os.walk(root):
    for f in fs:
        if f.endswith(('.c', '.h', '.inc')):
            q = os.path.join(d, f)
            try:
                if os.stat(q).st_mtime >= bt:
                    out.append(q)
            except OSError:
                pass
print('\n'.join(out))
EOF
) || { echo "$GATE: freshness check could not run" >&2; exit 1; }

if [ -n "$stale" ]; then
  echo "$GATE: compiler is not strictly newer than its sources -- forcing a rebuild:" >&2
  echo "$stale" | sed 's/^/    /' >&2
  # shellcheck disable=SC2086
  touch $stale || exit 1
  make -C "$ROOT" holyc-riscv >/dev/null || exit 1
fi
