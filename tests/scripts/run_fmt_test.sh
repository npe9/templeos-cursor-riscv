#!/usr/bin/env bash
# Golden tests for holyc-riscv --fmt (AST/CST formatter).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
BIN="${HOLYC_BIN:-$ROOT/holyc-riscv}"
CASES="$ROOT/tests/fmt/cases"
GOLDEN="$ROOT/tests/fmt/golden"
BROKEN="$ROOT/tests/fmt/broken"
TMP="${TMPDIR:-/tmp}/holyc_fmt_test_$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

if [[ ! -x "$BIN" ]]; then
  echo "Building holyc-riscv..." >&2
  make -C "$ROOT" holyc-riscv >/dev/null || {
    echo "error: missing $BIN (run make holyc-riscv)" >&2
    exit 1
  }
fi

fail=0
found=0
for src in "$CASES"/*; do
  [[ -f "$src" ]] || continue
  found=1
  base="$(basename "$src")"
  g="$GOLDEN/$base"
  if [[ ! -f "$g" ]]; then
    echo "FAIL $base (missing golden $g)" >&2
    fail=1
    continue
  fi
  out="$TMP/$base"
  "$BIN" --fmt --stdout "$src" >"$out"
  if ! diff -u "$g" "$out"; then
    echo "FAIL $base (differs from golden)" >&2
    fail=1
    continue
  fi
  out2="$TMP/${base}.2"
  "$BIN" --fmt --stdout "$out" >"$out2"
  if ! diff -q "$out" "$out2" >/dev/null; then
    echo "FAIL $base (not idempotent)" >&2
    diff -u "$out" "$out2" || true
    fail=1
    continue
  fi
  echo "OK $base"
done

if [[ "$found" -eq 0 ]]; then
  echo "error: no fixtures in $CASES" >&2
  exit 1
fi
# Shapes the formatter gets WRONG, asserted to STILL get them wrong. See tests/fmt/broken/
# README.md: each fixture has a .defect file holding a literal string from the broken output,
# and this loop fails when that string STOPS appearing -- i.e. when someone fixes the
# formatter and the matching entry in holyc_fmt_paths.sh's denylist can come out. A golden
# would record the wrong output as correct; this records it as wrong, with an expiry.
broken=0
if [[ -d "$BROKEN" ]]; then
  for src in "$BROKEN"/*.hc; do
    [[ -f "$src" ]] || continue
    base="$(basename "$src")"
    d="$src.defect"
    if [[ ! -f "$d" ]]; then
      echo "FAIL $base (missing $d: a broken fixture must say WHAT is broken)" >&2
      fail=1
      continue
    fi
    broken=$((broken + 1))
    out="$TMP/broken_$base"
    "$BIN" --fmt --stdout "$src" >"$out" 2>/dev/null || true
    missing=0
    while IFS= read -r want; do
      [[ -n "$want" ]] || continue
      if ! grep -qF -- "$want" "$out"; then
        echo "FAIL $base (the recorded defect no longer reproduces: $want)" >&2
        echo "  -> if --fmt is fixed, move this fixture to tests/fmt/cases/ with a golden" >&2
        echo "     and drop its entry from tests/scripts/holyc_fmt_paths.sh" >&2
        missing=1
      fi
    done <"$d"
    if [[ "$missing" -ne 0 ]]; then
      fail=1
      continue
    fi
    echo "OK $base (defect still reproduces, as recorded)"
  done
fi

if [[ "$fail" -ne 0 ]]; then
  echo "fmt-test: FAILED" >&2
  exit 1
fi
echo "✓ fmt-test ($broken known-broken shape(s) still reproduce)"
