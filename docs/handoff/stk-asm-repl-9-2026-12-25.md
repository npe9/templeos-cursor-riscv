# On-device learning, part 9: `n` steps over a call — 2026-12-25

**Goal** (user): people learn assembly and HolyC directly ON the device, at the m68k prompt.
User's rule: training wheels by default, but let people destroy things if they feel like it. Never refuse a line.

**Done** (branch archive, not pushed; items 1 and 2 of stk-asm-repl-8-2026-12-25.md):
- da407e15: the line timers' asm{} moved from Kernel/Drv/*Dog.HC into Kernel/Arch/<isa>/. asm-placement-check is green.
- cd7f1a88: arch-imports-check compiles its four arms at once: 3.5 min, was 11.
- bfb07467: `n` at `asm> ` on m68k, x86-64 and arm64: as `t`, but a call runs to its end at full speed. Compiler/StkAsmDis.HC
  (AsmTraceOver); design and limits in docs/SELF_HOST_PER_ISA.md, "`u` (disassemble), `t` (trace) and `n`".
- Green on the final code: the three kernel smokes, m68k-guest-boot, k6-parity (63 agree, 3 known, on each arm), arch-imports, raw-bytes,
  asm-placement, isa-table, arch-neutral, fmt-check, syntax-sh, lint-sh.
  Not run: rv64 gates, full `make ci`. Not tried on a board.
  k6-parity compared with host answers of Dec 21 (build/execoracle/.answer.*); host/ last changed Dec 23, so they are
  due a refresh by cross-exec-oracle. `n` over a call that prints was not looked at on the full screen, only in plain mode.

**Next** (the user picks):
1. The right-hand sidebar on wide terminals; needs printed output wrapped to a column.
2. The parallel CI runner as a tracked tool (memory: ci-in-worktrees), then one full `make ci` with it: none has run since
   1a7d92c0 turned asm-placement-check red.
3. PARKED: compiler in the guest-written m68k image (memory: guest-compiler-self-compile-blockers).

**Decisions for the user**: which of 1-2 (recommended: 2, as `make ci` is overdue); whether to push archive.

**Running**: nothing.

**Watch out**: `n` does not catch a callee whose recursion outgrows the stepper's 8 KB stack; it writes over kernel memory.
k6-parity needs build/execoracle/.answer.* from cross-exec-oracle, so it fails at once in a fresh worktree; run it in the main
tree. The m68k smoke takes about 20 min on a loaded machine, the other two 9.
Fast loop: `run_kernel_smoke.sh --arch m68k --build-repl`, then check_stk_asm_dis.py ARCH kernel.elf map.txt -- QEMU...
