# AsmRepl on the device, part 2: m68k encoder breadth done, full-screen next — 2026-12-22

**Goal** (user): people learn assembly and HolyC directly ON the device, at the m68k prompt.

**Done** (branch archive, not pushed; follows docs/handoff/stk-asm-repl-2026-12-22.md):
- Item 1, encoder breadth. One effective-address encoder, host `M68AsmEaForms` (host/backend/m68k/
  be_m68k.c) and guest `M68AsEaForms` (Compiler/AsmStk_m68k.HC): cmp*, add*/sub*, logic, mul/div,
  shifts, bit ops, move/movem, link/unlk, pea, swap, exg, dbcc, every size and addressing mode.
- New gates: `make m68k-ea-check` (host vs GNU as, 40,479 forms, seconds) and `make m68k-ea-guest`
  (guest vs host on the 68040, about 1 min); both run before cross-exec-oracle.
- tests/isa/m68k.tsv: 90 docs, 294 enc rows. tests/tether/m68k.script: 17 new behaviour steps.

**Next**, in order:
1. Full-screen AsmRepl on the stack arms: port Kernel/RVAsmReplUi.HC's panes + line editor. It
   depends on RVLineEd (365 lines), RVDocVT (731), RVDocText, RVDolAnsi, RVRegPane (584), RVDbgView
   (596). Try including the UART/ANSI ones in tests/m68k/kernel/kernel_repl.hc first; the register
   pane needs a neutral version fed by ASM_STK_NAMES. Keep the plain mode for dumb terminals and
   the smoke.
2. PARKED (user chose "plan first"): compiler in the guest-written m68k image. Memory:
   guest-compiler-self-compile-blockers.

**Not done**: x86-64 and arm64 encoders are still only what their back ends emit. BCD, bit fields,
movep, chk, rte/rtr/rtd have no m68k encoder (refused by name).

**Decisions for the user**: none open.

**Watch out**: sizes are mandatory (`add` alone is refused; GNU reads it as .w). A tether script value
that depends on sp must be `@sp-N` (hex): the native prompt's stack is elsewhere. k6_parity.py needs
`> ` right after the `HolyC prompt:` banner. m68k-kernel-smoke takes ~10 min; run it beside others.

**Running**: nothing.
