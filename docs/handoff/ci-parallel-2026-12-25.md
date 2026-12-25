# `make ci-parallel`, and the first full CI run since asm-placement went red — 2026-12-25

**Goal** (user): people learn assembly and HolyC directly ON the device, at the m68k prompt. This session did item 2 of
stk-asm-repl-9-2026-12-25.md: a tracked parallel CI runner, and one full run with it.
User's rule: training wheels by default, but let people destroy things if they feel like it. Never refuse a line.

**Done** (branch archive, pushed to `github` up to 9786bb7c on the user's word):
- afa9ac4a, 32ee1271: tools/ci_parallel.py, `make ci-parallel` (docs/CI.md). Gates come from the Makefile recipes, four clean
  worktrees at HEAD, a red does not stop the rest. cross-exec-oracle is opened into its sub-gates; its last two steps are the new
  target exec-oracle-corpus. ci-parallel-check (in `make ci`) holds the grouping to the recipes.
- Full run at 32ee1271: 139 of 140 green in 105 min. The red, cfs-xlat-smoke, came from bfb07467.
- 9786bb7c: tools/cfs/check_struct_copy.py reads declarations from Compiler/ as well as Kernel/. Whole cfs-xlat-smoke green with it.
  It is the only file that differs from the tested commit. syntax-sh and lint-sh also green.
- build/execoracle/.answer.* in the main tree are now that run's. x86-64, arm64 and m68k (the arms k6-parity uses) were unchanged;
  arm32 and rv32 differed from the old files, and why was not looked at (the gate itself is green on both).

**Next** (the user picks):
1. The right-hand sidebar of AsmRepl on wide terminals (Compiler/StkAsmReplUi.HC); needs printed output wrapped to a column.
2. `n` over a call that prints: look at it on the full screen; so far only plain mode was tried.
3. PARKED: compiler in the guest-written m68k image (memory: guest-compiler-self-compile-blockers).

**Decisions for the user**: which of 1-2. Recommended: 2 first, it is short and could show a bug in what was just pushed; then 1.

**Running / where things are**: nothing is running. Logs and results.tsv of the full run: build/ci-parallel/.

**Watch out**: a change anywhere under Kernel/ needs cfs-xlat-smoke, as some of its checkers scan all of Kernel/.
`make ci-parallel` tests HEAD only: commit first. Nothing here was tried on a board.
