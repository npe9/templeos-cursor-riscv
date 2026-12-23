# AsmRepl on the device, part 3: full screen done — 2026-12-22

**Goal** (user): people learn assembly and HolyC directly ON the device, at the m68k prompt.

**Done** (branch archive, not pushed; follows docs/handoff/stk-asm-repl-2-2026-12-22.md):
- deafb276: AsmRepl full screen on m68k, x86-64 and arm64 (Compiler/StkAsmReplUi.HC). Registers and
  memory on top, changes in red, asm prompt below with history and Tab. `AsmRepl(0);` = plain, and
  a terminal that does not answer the size probe gets plain by itself.
- Kernel/RVVtWire.HC split out of Kernel/RVDocVT.HC (shared with rv64); Kernel/Drv/UartBack.HC.
- Green: m68k/x86/arm64-kernel-smoke (new asm-ui sessions + control), m68k-guest-boot, 12 rv64
  targets including asm-repl-ui-smoke, kernel-vt-smoke, kernel-win-interactive, repl-unmatched-smoke.
  kernel-vt-demo / -repl / -holyc were only built, not run (interactive). repl-unmatched-cpr-smoke green (the probe answered, on rv64); the asm-ui sessions
  passed 120/120 in a loop. Full `make ci` and `make k6-parity` not run.

**Next**: nothing is assigned. Candidates, for the user to choose:
1. The same line editor (history, Tab) at the HolyC `> ` prompt on the stack arms. Recommended: it
   serves the goal most. Compiler/StkRepl.HC BSReplMain; keep the STX block path and plain mode.
2. AsmRepl `p <class>` (practise a family), as in Kernel/RVAsmReplUi.HC; the catalog has classes.
3. The right-hand sidebar on wide terminals; needs printed output wrapped to a column.
4. PARKED: compiler in the guest-written m68k image (memory: guest-compiler-self-compile-blockers).

**Decisions for the user**: which of the above.

**Running**: nothing.

**Watch out**: k6_parity.py needs `> ` right after the `HolyC prompt:` banner, so never probe at boot.
There is one fault recovery point: code that arms and disarms it inside a HolyC line works (AsmStkStep
does), but the rest of that line then runs unprotected. Fast loop:
`bash tests/scripts/run_kernel_smoke.sh --arch m68k --build-repl`, then
`python3 tests/scripts/check_stk_asm_ui.py --show m68k <elf> -- <qemu args>`.
