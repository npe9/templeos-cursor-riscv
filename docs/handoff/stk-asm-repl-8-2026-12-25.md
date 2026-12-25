# On-device learning, part 8: `u` and `t` — 2026-12-25

**Goal** (user): people learn assembly and HolyC directly ON the device, at the m68k prompt.
User's rule: training wheels by default, but let people destroy things if they feel like it. Never refuse a line.

**Done** (branch archive, not pushed; item 1 of stk-asm-repl-7-2026-12-23.md):
- 33d6aa89: `u WHERE [N]` disassembles and `t WHERE [ARGS]` / `t` traces at `asm> ` on m68k, x86-64 and arm64.
  Compiler/StkAsmDis.HC (neutral), Kernel/Arch/<isa>/ArchAsmDis.HC (decoder) and ArchAsmTrace.HC (the CPU's own
  single step). Design and limits: docs/SELF_HOST_PER_ISA.md, "`u` (disassemble) and `t` (trace)".
- 6d3f2ba3: t puts sp back however a trace ends; extra arguments are left off with a note (`wheels off`: passed).
- Green on the final code: the three kernel smokes (with check_stk_asm_dis.py and its control), fmt-check, syntax-sh,
  lint-sh, isa-table, encoder-check. Green on 33d6aa89 or just before it, not rerun since: m68k-guest-boot, k6-parity
  (63/63/63), raw-bytes, arch-imports, xchg-atomic; repl-arch-gap and arch-neutral ran between the two commits.
  Not run: rv64 gates, full `make ci`. Not tried on a board.

**Next** (the user picks 2-5):
1. `make asm-placement-check` is RED, since 1a7d92c0 (not since 33d6aa89), so `make ci` is too: the asm{} blocks in
   Kernel/Drv/{GoldfishDog,Arm64GicDog,X86HpetDog}.HC must move under Kernel/Arch/<isa>/, as d0d0d3d0 did for the
   timers. Never raise a row in tests/asm_placement_allow.tsv. Then rerun the three smokes and arch-imports-check.
2. `n` in AsmRepl: step OVER a call. `t` only steps into, so a function that calls Print is tedious to finish.
3. The right-hand sidebar on wide terminals; needs printed output wrapped to a column.
4. The parallel CI runner as a tracked tool (memory: ci-in-worktrees).
5. PARKED: compiler in the guest-written m68k image (memory: guest-compiler-self-compile-blockers).

**Decisions for the user**: which of 2-4 after 1 (recommended: 2); whether to push archive.

**Running**: nothing.

**Watch out**: run_k6_parity.sh wipes build/k6 at its start: run one copy, or give each arm its own OUT (81 s for all
three side by side). Run the three smokes at once: 6 to 12 min.
Fast loop: `run_kernel_smoke.sh --arch m68k --build-repl` (about 30 s), then check_stk_asm_dis.py ARCH kernel.elf map.txt -- QEMU...
