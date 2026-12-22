# AsmRepl on the device: m68k (and x86-64/arm64) — 2026-12-22

**Goal** (user): people learn assembly and HolyC directly ON the device, at the m68k prompt, as rv64's
`AsmRepl` already allows — not through the host tether. User asked for both steps below.

**Done** (branch archive, not pushed):
- 77b727ec step 1: `AsmRepl;` at the stack-arm HolyC prompt (Compiler/StkAsmRepl.HC; a MODE of
  Compiler/StkRepl.HC's loop). Changed registers by name, flags decoded, one-line assembler refusals,
  named faults, `r`, `d [ADDR [N]]`, `list`, `doc MN`, `reset`, `q`. Per arm: AsmStkCauseName and
  AsmStkFlagsPrint in Kernel/Arch/<isa>/ArchAsmStk.HC. Gate: run_kernel_smoke.sh repl session
  (`AsmRepl:` checks), green on m68k/x86/arm64 + asm-repl-tether-smoke; control (no reg print) went red.
- Try it: `make m68k-repl`, then `AsmRepl;` (Ctrl-A x quits QEMU).
- Earlier today: ee311d3b/003798c4 (kernel throw on stack arms), handoff stk-kernel-throw-2026-12-22.md.

**Next**, in order:
1. m68k encoder breadth for teaching: `cmp`/`cmpi`/`cmpa`, `divu`/`divs`/`muls`/`mulu` .w, `.b`/`.w` on
   ALU/move forms, `swap`, `exg`, `btst`/`bset`, `dbra`, `link`/`unlk`, `pea`, `movem`, `addi`. Guest
   Compiler/AsmStk_m68k.HC AND host M68AsmStmt must agree; each form = catalog row in tests/isa/m68k.tsv,
   checked by `make encoder-check isa-table-check raw-bytes-check` and the K5 on-arm parity row.
   Consider a general EA encoder (modes x sizes) over GNU `as` (`m68k-elf-as -m68040`) as the oracle.
2. Step 2, full-screen: port Kernel/RVAsmReplUi.HC's panes + line editor to the stack arms. It depends
   on RVLineEd (365 lines), RVDocVT (731), RVDocText, RVDolAnsi, RVRegPane (584), RVDbgView (596): try
   including the UART/ANSI ones in tests/m68k/kernel/kernel_repl.hc first; the register pane needs a
   neutral version fed by ASM_STK_NAMES. Keep the plain mode for dumb terminals and the smoke.
3. PARKED (user chose "plan first"): compiler in the guest-written m68k image. 4 blockers measured;
   see memory guest-compiler-self-compile-blockers; scratch at /private/tmp/claude-501/s/629850190244/scratchpad/cir/.

**Decisions for the user**: whether 1 (instructions people can type) goes before 2 (the screen). I recommend 1.

**Running**: nothing. Smoke logs: /private/tmp/claude-501/s/629850190244/scratchpad/*-ar.log.

**Watch out**: k6_parity.py needs `> ` right after the `HolyC prompt:` banner (no extra line);
m68k fault cause is format/offset (vector = (c & 0xFFF) >> 2); m68k-kernel-smoke takes ~10-20 min.
