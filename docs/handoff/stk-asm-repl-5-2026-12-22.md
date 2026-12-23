# On-device learning, part 5: `p` practises a family — 2026-12-22

**Goal** (user): people learn assembly and HolyC directly ON the device, at the m68k prompt.

**Done** (branch archive, not pushed; follows docs/handoff/stk-asm-repl-4-2026-12-22.md):
- 296455bc: `p`, `p FAMILY`, `p` in AsmRepl on m68k, x86-64 and arm64 (Compiler/StkAsmRepl.HC over
  helpers in Compiler/StkAsmDoc.HC), Tab over families, docs, and `practise()` in
  tests/scripts/check_stk_asm_ui.py (control: ignoring the class went red).
- Green: m68k/x86/arm64-kernel-smoke, k6-parity 63/66 on each arm (3 KNOWN), m68k-guest-boot, fmt-check,
  arch-neutral-check, isa-table-check, syntax-sh. No rv64 file changed; rv64 gates not run.
  Full `make ci` not run. Not tried on a real serial terminal or board.

**Next**: nothing is assigned. Candidates, for the user to choose:
1. Full `make ci` as a milestone check: not run since before deafb276. Recommended.
2. Examples that are safe to type as printed: they are the encoder table's rows, so some use address
   registers that hold 0 at reset (`tst.b (%a0)+`), and `p system` shows `stop`. What typing
   `stop`/`hlt`/`wfi` at `asm> ` does has not been tried.
3. `u` (disassemble) and `t` (trace) in AsmRepl, as on rv64.
4. The right-hand sidebar on wide terminals; needs printed output wrapped to a column.
5. PARKED: compiler in the guest-written m68k image (memory: guest-compiler-self-compile-blockers).

**Decisions for the user**: which of the above.

**Running**: nothing.

**Watch out**: a `p` page must fit below the panes at 25x80. Fast loop:
`bash tests/scripts/run_kernel_smoke.sh --arch m68k --build-repl`, then
`python3 tests/scripts/check_stk_asm_ui.py --show m68k <elf> -- qemu-system-m68k -M virt -cpu m68040 -m 512M -nographic`.
