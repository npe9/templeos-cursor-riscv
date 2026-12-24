# On-device learning, part 7: training wheels — 2026-12-23

**Goal** (user): people learn assembly and HolyC directly ON the device, at the m68k prompt.
User's rule: training wheels by default, but let people destroy things if they feel like it. Never refuse a line.

**Done** (branch archive, not pushed; follows stk-asm-repl-6-2026-12-23.md, item 1, with exceptions and not refusal):
- 1a7d92c0: at `asm> ` on m68k, x86-64 and arm64, a line that halts or loops is stopped after 1 s by a timer
  interrupt and reported as a FAULT; `eret`, and on m68k a bare `rts`, fault at once. `wheels off` / `wheels on`.
  Kernel/Drv/{GoldfishDog,Arm64GicDog,X86HpetDog}.HC; design in docs/SELF_HOST_PER_ISA.md ("Training wheels").
- Green: the three kernel smokes, m68k-guest-boot, k6-parity (host answers of Dec 21), encoder-check,
  xchg-atomic-check, isa-table, arch-neutral, raw-bytes, arch-imports, fmt-check, syntax-sh.
  Not run: rv64 gates, full `make ci`. Not tried on a board.

**Next** (the user picks):
1. `u` (disassemble) and `t` (trace) in AsmRepl on the stack arms, as on rv64.
2. The right-hand sidebar on wide terminals; needs printed output wrapped to a column.
3. The parallel CI runner as a tracked tool (memory: ci-in-worktrees).
4. PARKED: compiler in the guest-written m68k image (memory: guest-compiler-self-compile-blockers).

**Decisions for the user**: which of 1-3 (recommended: 1); whether to push archive.

**Running**: nothing.

**Watch out**: still able to end a session with the wheels on: masking interrupts and then looping (m68k, arm64),
a jump into real kernel code, a store over the kernel, sp at no memory. The timer covers asm> lines only, not a
HolyC line or asm{} at `> `.
Fast loop: `run_kernel_smoke.sh --arch m68k --build-repl`, then check_stk_asm_examples.py (KILLERS).
