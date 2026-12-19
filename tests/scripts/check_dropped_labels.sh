#!/bin/bash
# S0.0 (docs/SELF_HOST_PER_ISA.md section 3): which CALLED names a dropped asm{} block left to the
# loader.
#
# A block the host assembler cannot read is dropped (`HOLYC_ASM_SKIPS=1` lists it) and the build
# still succeeds. When the block held `_X::` and something declared `_extern _X ... Name(...)`,
# Name becomes an unresolved import, and every harness that links the C runtime fills it by name.
# Behaviour cannot see that. This gate ratchets the set of such names that the kernel image
# actually CALLS: the compiler reports each `dropped-label import: Name -> _X` (Name never got a
# body of its own), and tools/blob_imports.py says which names are in the HOFYIMP1 trailer.
#
# EXPECTED is today's set, measured 2026-12-19 (Yield left it: Kernel/Arch/riscv/ArchYield.HC). Each one is an x86 routine whose name the C
# runtime provides on purpose (bootstrap/holy_rt_names.h). A NEW name here is an asm routine the
# image silently does not contain; a name LEAVING the set means a body arrived, so shrink the list.
# (TakeExcept, TaskContextRestore, StrNICmp are also bound to dropped labels but nothing in this
# image calls them, so they are not imports and are not listed.)
#
# The other half of S0.0 lives in the compiler: a dropped block that names a RISC-V register is
# a hard error, not a drop. The self-check below proves both, so neither can rot into a pass.
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
HOLYC="$ROOT/holyc-riscv"
EXPECTED=(FarCall32 SaveExceptRegs TaskEndNow)
# DATA aliases (`_extern L T var;`) of labels in dropped blocks. These never become imports: each
# is an ordinary zeroed global, so code reads 0 where the asm's storage was. Ratcheted as DECLARED
# (globals carry no reference count). Today: the x86 PCI-BIOS block's register mailbox only.
EXPECTED_DATA=(c32_eax c32_ebx c32_ecx c32_edi c32_edx c32_eflags c32_esi sys_pci_services)
SRC="$ROOT/tests/exec/cases/e_kernel_fabs.hc"
[ -x "$HOLYC" ] || make -C "$ROOT" holyc-riscv >/dev/null
T="$(mktemp -d -t dropped_labels.XXXXXX)"
trap 'rm -rf "$T"' EXIT

# called_dropped SRC OUT -> prints the sorted names, one per line; returns 1 if SRC did not compile
called_dropped() {
  if ! HOLYC_ASM_SKIPS=1 HOLYC_INCLUDE_ROOT="$ROOT" "$HOLYC" "$1" -o "$2" >/dev/null 2>"$2.err"; then
    return 1
  fi
  sed -n 's/^ *dropped-label import: \([A-Za-z0-9_]*\) -> .*/\1/p' "$2.err" | sort -u > "$2.bound"
  python3 "$ROOT/tools/blob_imports.py" "$2" | sort -u > "$2.imps"
  comm -12 "$2.bound" "$2.imps"
}

# ---- self-check 1: the join finds a called name bound to a dropped label, and ONLY while it is
# unbodied. Without this, an empty report (the grep stopped matching) would pass as "nothing new".
cat > "$T/p1.hc" <<'HC'
asm {
PROBE_TSC::
  RDTSC
  SHL RDX,32
  OR RAX,RDX
  RET
}
_extern PROBE_TSC I64 ProbeTsc();
I64 x = ProbeTsc();
HC
got="$(called_dropped "$T/p1.hc" "$T/p1.bin")" || { echo "FAIL dropped-labels self-check: probe 1 did not compile" >&2; cat "$T/p1.bin.err" >&2; exit 1; }
if [ "$got" != "ProbeTsc" ]; then
  echo "FAIL dropped-labels self-check: an x86 block's _extern alias that is CALLED was not reported" >&2
  echo "  expected: ProbeTsc   got: '${got}'" >&2
  exit 1
fi
# Same, but a HolyC body arrives later: the name is defined, so it must NOT be reported.
{ cat "$T/p1.hc"; printf 'I64 ProbeTsc()\n{\n  return 7;\n}\n'; } > "$T/p2.hc"
got="$(called_dropped "$T/p2.hc" "$T/p2.bin")" || { echo "FAIL dropped-labels self-check: probe 2 did not compile" >&2; cat "$T/p2.bin.err" >&2; exit 1; }
if [ -n "$got" ]; then
  echo "FAIL dropped-labels self-check: a name WITH a body was reported as dropped: '$got'" >&2
  exit 1
fi
# ---- self-check 2: a RISC-V block with one mnemonic the assembler lacks is an ERROR (rc!=0)
# naming that mnemonic -- not a drop with exit 0, which is what it was until S0.0.
printf 'asm {\nPROBE_CYC::\n  rdcycle a0\n  ret\n}\n_extern PROBE_CYC I64 ProbeCyc();\nI64 x = ProbeCyc();\n' > "$T/p3.hc"
if "$HOLYC" "$T/p3.hc" -o "$T/p3.bin" >/dev/null 2>"$T/p3.err"; then
  echo "FAIL dropped-labels self-check: 'rdcycle a0' compiled (rc=0) -- a RISC-V block was dropped silently" >&2
  exit 1
fi
if ! grep -q "stopped at 'rdcycle'" "$T/p3.err"; then
  echo "FAIL dropped-labels self-check: the error does not name the mnemonic 'rdcycle':" >&2
  cat "$T/p3.err" >&2
  exit 1
fi
# The same, for a block that fails AFTER its last token: `la` reaches only labels in its own
# block, so this parses completely and fails at resolution, leaving the skip loop nothing to scan.
# seed/csr.hc's RegSnapAddrFix was exactly this, silently missing from the REPL image.
printf 'I64 g_x;\nU0 F()\n{\n  asm {\n\tla\tt0, F\n\tla\tt1, g_x\n\tsd\tt0, 0(t1)\n  }\n}\nF;\n' > "$T/p4.hc"
if "$HOLYC" "$T/p4.hc" -o "$T/p4.bin" >/dev/null 2>"$T/p4.err"; then
  echo "FAIL dropped-labels self-check: an in-function 'la t0, F' block compiled (rc=0) -- dropped silently" >&2
  exit 1
fi
if ! grep -q "label 'F' did not resolve" "$T/p4.err"; then
  echo "FAIL dropped-labels self-check: the error does not name the unresolved label 'F':" >&2
  cat "$T/p4.err" >&2
  exit 1
fi

# A DATA alias of a dropped label is reported as one.
printf 'asm {\n  USE64\nPROBE_BOX::\n  DU32 0;\n}\n_extern PROBE_BOX U32 probe_box;\nI64 x = probe_box;\n' > "$T/p5.hc"
HOLYC_ASM_SKIPS=1 "$HOLYC" "$T/p5.hc" -o "$T/p5.bin" >/dev/null 2>"$T/p5.err"
if ! grep -q 'dropped-label data alias: probe_box -> PROBE_BOX' "$T/p5.err"; then
  echo "FAIL dropped-labels self-check: a data alias of a dropped label was not reported:" >&2
  cat "$T/p5.err" >&2
  exit 1
fi

# ---- the gate
got="$(called_dropped "$SRC" "$T/k.bin")" || { echo "FAIL dropped-labels: $SRC did not compile" >&2; tail -5 "$T/k.bin.err" >&2; exit 1; }
want="$(printf '%s\n' "${EXPECTED[@]}" | sort -u)"
if [ "$got" != "$want" ]; then
  echo "FAIL dropped-labels: the called names bound to a DROPPED asm{} label changed" >&2
  echo "  new (an asm routine the image silently lacks -- give it a body):" >&2
  comm -13 <(printf '%s\n' "$want") <(printf '%s\n' "$got") | sed 's/^/    /' >&2
  echo "  gone (a body arrived -- remove it from EXPECTED in $0):" >&2
  comm -23 <(printf '%s\n' "$want") <(printf '%s\n' "$got") | sed 's/^/    /' >&2
  echo "  where each one comes from: HOLYC_ASM_SKIPS=1 holyc-riscv $SRC" >&2
  exit 1
fi
gotd="$(sed -n 's/^ *dropped-label data alias: \([A-Za-z0-9_]*\) -> .*/\1/p' "$T/k.bin.err" | sort -u)"
wantd="$(printf '%s\n' "${EXPECTED_DATA[@]}" | sort -u)"
if [ "$gotd" != "$wantd" ]; then
  echo "FAIL dropped-labels: the DATA aliases of dropped asm{} labels changed" >&2
  echo "  new (a global that reads 0 where asm storage was -- give it real storage):" >&2
  comm -13 <(printf '%s\n' "$wantd") <(printf '%s\n' "$gotd") | sed 's/^/    /' >&2
  echo "  gone (remove from EXPECTED_DATA in $0):" >&2
  comm -23 <(printf '%s\n' "$wantd") <(printf '%s\n' "$gotd") | sed 's/^/    /' >&2
  exit 1
fi
n="$(printf '%s\n' "$got" | grep -c .)"
echo "dropped-labels: $n called name(s) and ${#EXPECTED_DATA[@]} data alias(es) bound to a dropped asm{} label, as ratcheted; self-checks OK"
