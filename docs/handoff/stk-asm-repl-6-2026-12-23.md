# On-device learning, part 6: lines that are safe to type — 2026-12-23

**Goal** (user): people learn assembly and HolyC directly ON the device, at the m68k prompt.

**Done** (branch archive, not pushed; follows docs/handoff/ci-milestone-2026-12-23.md, item 1):
- 244dca5d: every line `p` and `doc` show at `asm> ` is safe to type as printed on m68k, x86-64 and arm64.
  `try` rows in tests/isa/<isa>.tsv, unsafe() in tools/isa_render.py, and the gate
  tests/scripts/check_stk_asm_examples.py (404 lines typed; control: the halt instruction).
- Measured: `stop`, `hlt` and `wfi` never return at the prompt; keys do not wake them, nor does `sti; hlt`.
- Green: m68k/x86/arm64 kernel smokes, isa-table-check, fmt-check, arch-neutral-check, syntax-sh.
  Not run: k6-parity, m68k-guest-boot, rv64 gates, full `make ci`. Not tried on a board.

**Next**:
1. If the user says yes (below): refuse those four in AsmReplStep (Compiler/StkAsmRepl.HC), with the
   reason already in the example table (field 4 of arch_asm_ex_raw), so no per-arch list is needed.
2. `u` (disassemble) and `t` (trace) in AsmRepl on the stack arms, as on rv64.
3. The right-hand sidebar on wide terminals; needs printed output wrapped to a column.
4. The parallel CI runner as a tracked tool (memory: ci-in-worktrees).
5. PARKED: compiler in the guest-written m68k image (memory: guest-compiler-self-compile-blockers).

**Decisions for the user**: should `asm> ` refuse `stop`, `hlt`, `wfi` and `eret` typed by hand? Recommended:
yes; asm{} still runs them. Also which of 2-4 comes next, and whether to push archive.

**Running**: nothing.

**Watch out**: if the refusal lands, the control of check_stk_asm_examples.py stops working: it types the
halt instruction and expects a dead guest, so it must then reach it through asm{}.
A `p` page must fit below the panes at 25x80. Fast loop: `run_kernel_smoke.sh --arch m68k --build-repl`,
then check_stk_asm_examples.py or check_stk_asm_ui.py (usage in each file).
