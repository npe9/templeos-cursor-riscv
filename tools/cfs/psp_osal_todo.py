#!/usr/bin/env python3
"""Which PSP / OSAL backend functions does a cFS-in-kernel image CALL but not DEFINE?

WHY THIS HAS TO EXIST. Measured 2026-10-30: the HolyC compiler gives you NO link-time
safety net for this. A function that is declared and never defined

  * compiles with no error and no warning,
  * emits an indirect call through an import slot,
  * leaves that slot ZERO, and
  * does NOT appear in the blob's HOFYIMP1 import trailer at all.

Disassembled, the call site is:

    li   a0,7                  # the argument
    auipc t0,0x1
    addi t0,t0,-1768           # -> slot at 0x9a8
    ld   t0,0(t0)              # slot contains 0x0000000000000000
    jalr t0                    # jump to address 0

So the entire cFE can be linked into a kernel image, compile clean, and every missing
backend function is a jump to zero that only shows up as a trap with mepc=0 when that
path happens to run. The import trailer -- which docs and this tree's own notes treat as
the witness for a missing symbol -- does not list it, because the name was never even
recorded as an import.

That makes a STATIC list the only warning available, which is what this prints.

SCOPE, stated because the success line used to overclaim it: this is a TREE check. It
proves every called backend symbol has a definition somewhere under Kernel/. It does NOT
prove the image you build links one -- and it cannot, because an undefined HolyC function
compiles clean, so function presence is not probe-able by compiling at all. Only data
symbols and classes error out, which is why OS_console_table failed loudly during this
work and 125 missing functions never would have.

The image-level proof is `groups_linked_ok` in tests/exec/cases/kernel_osal_demo.hc: one
real call per group, where a defined stub returns OS_ERR_NOT_IMPLEMENTED. A missing one does
NOT reliably trap -- deleting OS_QueueCreate_Impl and running it, the image compiled clean and
the call returned a wrong value instead of faulting, because address 0 in the exec harness is
the start of the loaded blob and is executable. So the detector is the RETURN VALUE; a trap
would have been the easy case.
"""
import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CFS = ROOT / "Kernel" / "Cfs"

# A definition is `<type> name(args)` with NO trailing semicolon; a declaration has one.
DEF_RE = re.compile(
    r"^[A-Za-z_]\w*[ \t]+\**([A-Za-z_]\w*)[ \t]*\([^;{]*\)[ \t]*$", re.M)
CALL_PSP = re.compile(r"\b(CFE_PSP_[A-Za-z0-9_]+)\s*\(")
CALL_IMPL = re.compile(r"\b(OS_[A-Za-z0-9_]+_Impl)\s*\(")
# Definitions only (no trailing semicolon), for the orphan scan above.
DECL_OR_DEF_ALL = re.compile(
    r"^[A-Za-z_]\w*[ \t]+\**(\w+)[ \t]*\([^;{]*\)[ \t]*$", re.M)


def strip_noncode(t: str) -> str:
    """Only CODE counts as a call site. Three things that look like calls and are not,
    each found by this tool getting them wrong first:

      //  a comment naming the symbol               (prose)
      "   a FORMAT STRING naming it -- CFE_PSP_ExceptionGetSummary appears ONLY inside
          cfe_es_erlog.HC's "...CFE_PSP_ExceptionGetSummary() error %ld", so it was
          reported as a missing function that is not a function at all
      #define NAME (expr)  -- the macro NAME is followed by " (", so the call regex
          matched CFE_PSP_IODriver_ANALOG_IO_READ_CHANNELS, a constant

    Over-reporting here is not harmless: it inflates the size of the P2 backend and the
    two bogus names cannot be implemented, so anyone working the list stalls on them.
    """
    t = re.sub(r"//.*", "", t)              # comments
    t = re.sub(r'"(?:[^"\\]|\\.)*"', '""', t)  # string literals
    t = re.sub(r"^[ \t]*#define[^\n]*", "", t, flags=re.M)  # macro definitions
    return t


def collect(globs, pattern):
    out = {}
    for g in globs:
        for f in g:
            t = strip_noncode(f.read_text(errors="ignore"))
            for m in pattern.finditer(t):
                out.setdefault(m.group(1), set()).add(
                    str(f.relative_to(ROOT)))
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--gate", action="store_true",
                    help="exit non-zero if any called backend symbol is undefined")
    args = ap.parse_args()

    # BACKEND SEAMS BY CONTRACT, not by naming convention. Anything DECLARED in
    # Kernel/Cfs/osal (a prototype, ending in `;`) and DEFINED nowhere under Kernel/ is a
    # function the portable layer expects the backend to supply. This catches what the
    # `OS_*_Impl` suffix misses: OS_API_Impl_Init is spelled `_Impl_Init`, is called once per
    # object type from OS_API_Init (osapi_common.HC:191), and was absent from this port's
    # backend until a built image's import trailer named it. A convention is not a contract.
    seam_decl, seam_def = {}, set()
    DECL_OR_DEF = re.compile(r"^[A-Za-z_]\w*[ \t]+\**(\w+)[ \t]*\([^;{]*\)[ \t]*(;?)[ \t]*$")
    for f in sorted((CFS / "osal").glob("*.HC")):
        for ln, line in enumerate(f.read_text(errors="ignore").split("\n"), 1):
            m = DECL_OR_DEF.match(line)
            if not m:
                continue
            if m.group(2):
                seam_decl.setdefault(m.group(1), f"{f.name}:{ln}")
            else:
                seam_def.add(m.group(1))
    for f in ROOT.glob("Kernel/**/*.HC"):
        t = re.sub(r"//.*", "", f.read_text(errors="ignore"))
        seam_def |= set(DECL_OR_DEF_ALL.findall(t))
    orphan = sorted(n for n in seam_decl if n not in seam_def)


    # Called: by the cFE core and the OSAL shared layer (what a P2 image links).
    called = collect([(CFS / "cfe").glob("*.HC"), (CFS / "osal").glob("*.HC")],
                     CALL_PSP)
    called_impl = collect([(CFS / "osal").glob("*.HC")], CALL_IMPL)

    # Defined: anywhere under Kernel/ (a real backend would live there, not in the
    # differential driver, which is a host-side C/HolyC oracle and never on the board).
    defined = set()
    for f in ROOT.glob("Kernel/**/*.HC"):
        t = strip_noncode(f.read_text(errors="ignore"))
        defined |= set(DEF_RE.findall(t))

    rc = 0
    for label, group in (("CFE_PSP_*", called), ("OS_*_Impl", called_impl)):
        missing = sorted(n for n in group if n not in defined)
        have = sorted(n for n in group if n in defined)
        print(f"== {label}: {len(group)} called, {len(have)} defined in Kernel/, "
              f"{len(missing)} MISSING ==")
        # The full defined list is the WORK LIST's useful half when something is missing; in
        # --gate mode with nothing missing it is 125 names of noise in every ci run.
        if have and not args.gate:
            print("   defined : " + ", ".join(have))
        for n in missing:
            where = sorted(group[n])[0]
            print(f"   MISSING {n:46s} (first call: {where})")
        print()
        if missing:
            rc = 1

    print(f"== backend seams declared in Kernel/Cfs/osal and defined NOWHERE: "
          f"{len(orphan)} ==")
    for n in orphan:
        print(f"   ORPHAN {n:44s} (declared {seam_decl[n]})")
        rc = 1
    if not orphan:
        print("   none -- every prototype in the OSAL has a definition")
    print()

    if args.gate:
        if rc:
            print("FAIL psp-osal-wired - the symbols above are CALLED and never DEFINED.",
                  file=sys.stderr)
            print("  The compiler will not tell you: each becomes `jalr` through an import",
                  file=sys.stderr)
            print("  slot left at 0, absent from the HOFYIMP1 trailer. Define it -- even as",
                  file=sys.stderr)
            print("  a stub returning an honest error -- before linking a cFS kernel image.",
                  file=sys.stderr)
        else:
            n_psp = len(called)
            n_osl = len(called_impl)
            print(f"psp-osal-wired: OK ({n_psp} CFE_PSP_* and {n_osl} OS_*_Impl called by the "
                  f"portable layers, every one DEFINED somewhere under Kernel/)")
            print("  This is a TREE check, not an image check: it cannot tell whether the")
            print("  image you build actually links the backend. An image that includes the")
            print("  portable layer and forgets RVCfsOsal.HC passes this and jumps to 0.")
            print("  The image-level proof is `groups_linked_ok` in kernel-osal-smoke, which")
            print("  CALLS one per group and checks the RETURN VALUE -- a missing one does not")
            print("  reliably trap: address 0 is the loaded blob's start and is executable.")
        return rc
    return 0


if __name__ == "__main__":
    sys.exit(main())
