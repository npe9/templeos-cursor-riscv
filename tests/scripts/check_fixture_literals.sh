#!/bin/bash
# EVERY DECIMAL F64 LITERAL IN A GATED EXEC FIXTURE MUST BE ONE THE LEXER REPRODUCES EXACTLY.
#
# host/lexer.c builds a decimal fraction by adding `digit * scale` with `scale` starting at an
# inexact 0.1 and re-rounded at every division, so a literal that IS exactly representable can
# still arrive off by an ULP. That is limit #35 in docs/HOLYC_STRUCT_LIMITS.md and it is not
# hypothetical here: x_f64_mod.hc's first run returned 0x3E7FF instead of 0x3FFFF with ALL
# FIVE ARMS AGREEING, because `0.75` and `0.375` each lexed +1 ULP high. The arms were right;
# the fixture's operands were not what it said they were.
#
# A FIXTURE WHOSE OPERAND IS WRONG TESTS SOMETHING OTHER THAN WHAT IT CLAIMS, and the oracle
# cannot see it: the defect is in the shared frontend, so every arm gets the same wrong
# constant and agrees. Only a check against correct rounding finds it. `0.25` and `0.5` are
# exact while `0.75` is not, so there is no digit-count rule to apply -- each literal has to
# be checked.
#
# What to do when this fails: build the value by exact arithmetic on literals that pass
# (`FId(3.0) / FId(4.0)` for 0.75), or pick a different operand. Do NOT record the lexer's
# value as expected -- that pins the defect into the corpus.
#
# WHAT THIS DOES NOT COVER, stated so the count below is not mistaken for more than it is: the
# scan matches `digits.digits` only, so it sees F64 literals and NOT plain decimal integers.
# Limit #34 -- a decimal integer whose digits exceed I64 range wraps -- is therefore ungated
# here, and a fixture using such a constant would be wrong in the same invisible, all-arms-
# agree way. Nothing in the corpus does today; this is not a claim that nothing could.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1

python3 -I - "$ROOT" <<'PYEOF'
import re, struct, sys, os, glob
root = sys.argv[1]
def bits(x): return struct.unpack('<Q', struct.pack('<d', x))[0]
def lexer(ip, fr):
    f = float(ip); scale = 0.1
    for d in fr:
        f += int(d) * scale; scale /= 10.0
    return f

paths = sorted(glob.glob(os.path.join(root, 'tests/x86/exec/x_*.hc')))
bad, n_lit, n_file = [], 0, 0
for path in paths:
    src = open(path).read()
    src = re.sub(r'//[^\n]*', '', src)            # a literal in a comment is prose
    hits = set()
    for m in re.finditer(r'(?<![\w.])(\d+)\.(\d+)(?![\w.])', src):
        hits.add((m.group(1), m.group(2)))
    if hits: n_file += 1
    for ip, fr in sorted(hits):
        n_lit += 1
        got, exact = lexer(ip, fr), float('%s.%s' % (ip, fr))
        if bits(got) != bits(exact):
            bad.append((os.path.relpath(path, root), '%s.%s' % (ip, fr),
                        '0x%016X' % bits(got), '0x%016X' % bits(exact)))
for p, lit, g, e in bad:
    print('fixture-literals: %s: `%s` lexes as %s, correctly rounded is %s' % (p, lit, g, e))
if bad:
    print('fixture-literals: FAIL -- %d literal(s) in %d file(s) are not what the source says'
          % (len(bad), len(set(b[0] for b in bad))))
    sys.exit(1)
print('fixture-literals: OK -- %d distinct decimal literal(s) across %d file(s) lex exactly'
      % (n_lit, n_file))
PYEOF
