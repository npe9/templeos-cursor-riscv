# On-device learning, part 4: line editor at the HolyC prompt done — 2026-12-22

**Goal** (user): people learn assembly and HolyC directly ON the device, at the m68k prompt.

**Done** (branch archive, not pushed; follows docs/handoff/stk-asm-repl-3-2026-12-22.md):
- 0c252162: history, cursor keys, Ctrl-U/Ctrl-C and Tab at the `> ` prompt on m68k, x86-64 and arm64
  (Compiler/StkRepl.HC over Kernel/RVLineEd.HC). Tab completes from the symbol table
  (Kernel/RVComplete.HC); at `asm> ` it still completes mnemonics. Four bugs fixed in the shared
  editor and size probe, so on rv64 too (listed in docs/SELF_HOST_PER_ISA.md).
- Green: m68k/x86/arm64-kernel-smoke (new editor sessions + control `--lie`), m68k-guest-boot,
  k6-parity 63/66 on each arm (3 KNOWN), nine rv64 targets including asm-repl-ui-smoke,
  repl-holyc-regression, repl-unmatched-cpr-smoke; six static checks. kernel-win-interactive was only
  built. Full `make ci` not run. Not tried on a real serial terminal or board.

**Next**: nothing is assigned. Candidates, for the user to choose:
1. AsmRepl `p <class>` (practise a family), as in Kernel/RVAsmReplUi.HC. Recommended: small, and the
   arm's catalog already has classes.
2. Full `make ci` as a milestone check: not run since before deafb276.
3. The right-hand sidebar on wide terminals; needs printed output wrapped to a column.
4. PARKED: compiler in the guest-written m68k image (memory: guest-compiler-self-compile-blockers).

**Decisions for the user**: which of the above.

**Running**: nothing.

**Watch out**: the editor must send no escape code except in answer to an editing key, and must not
probe at boot: the smokes and tools/k6_parity.py read the prompt through a pipe. Typed lines take ASCII
only (a source block, STX ... ETX, carries any byte). Fast loop:
`bash tests/scripts/run_kernel_smoke.sh --arch m68k --build-repl` (35 s), then
`python3 tests/scripts/check_stk_asm_ui.py --show --holyc m68k <elf> -- <qemu args>` (7 s).
