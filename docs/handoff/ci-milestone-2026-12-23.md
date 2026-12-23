# Full `make ci` milestone at ce8a620a — 2026-12-23

**Goal** (user): on-device assembly and HolyC learning at the m68k prompt. This session was the milestone
check of that work (deafb276, 0c252162, 296455bc).

**Done** (branch archive, not pushed; follows docs/handoff/stk-asm-repl-5-2026-12-22.md):
- All 125 gates of `make ci` + `qemu-integration` were run one by one at ce8a620a: 124 green.
- The red was cfs-xlat-smoke, only on a clean `build/`: it used an `osconfig.h` that later gates generate.
  Fixed in 16c4edd6; passes from an empty build/cfs (7358 transcript lines identical).
- da17f0f5: regenerated Kernel/RVCmpRtPatch.HH, stale by a uniform 0xfa0. kernel-phase3-smoke wrote it.
- After both: fmt-check, syntax-sh, unwired-gates-check and arch-neutral-check are green. The full set was not rerun.

**Next**: nothing is assigned. Candidates, for the user to choose:
1. Practice examples that are safe to type as printed: some use address registers that hold 0 at reset
   (`tst.b (%a0)+`), and `p system` shows `stop`. First find out what `stop`/`hlt`/`wfi` do at `asm> `. Recommended.
2. `u` (disassemble) and `t` (trace) in AsmRepl on the stack arms, as on rv64.
3. The right-hand sidebar on wide terminals; needs printed output wrapped to a column.
4. The parallel CI runner as a tracked tool (`make ci-local`); the method is in memory, ci-in-worktrees.
5. PARKED: compiler in the guest-written m68k image (memory: guest-compiler-self-compile-blockers).

**Decisions for the user**: which of the above; whether to push archive.

**Running**: nothing. The three CI worktrees are removed.

**Watch out**: a `p` page must fit below the panes at 25x80. Fast loop:
`bash tests/scripts/run_kernel_smoke.sh --arch m68k --build-repl`, then
`python3 tests/scripts/check_stk_asm_ui.py --show m68k <elf> -- qemu-system-m68k -M virt -cpu m68040 -m 512M -nographic`.
The full m68k-kernel-smoke takes about 13 minutes.
