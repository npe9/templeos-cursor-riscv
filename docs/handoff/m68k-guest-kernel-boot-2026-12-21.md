# m68k: the guest compiles its kernel and boots it (2026-12-21) — DONE

**Goal**: the m68k guest compiles Kernel_m68k with zero errors and a fresh QEMU boots the BIN it wrote.
Both hold, gated by `make m68k-guest-boot` (about 5 min).

**Done** (branch archive, not pushed):
- 513c8062 forward `_extern` aliases; d51f10be stack-arm bodies; b9b5aded `--*q`; dce08d55 LE .Z sizes.
- 2bb1324d the 7 run-time names a guest module imports (bs_fs_slot, bs_gs_slot, bs_try_top, bs_m68k_tsc,
  M68BsDivMod/I2F/F2I) live in the kernel (KRtPort.HC, Kernel/Arch/m68k/ArchRt.HC), user decision 2026-12-21;
  `&Fs`/`&Gs` in an AOT stack-arm module = the slot import (PrsExp.HC, BackStk.HC BSRtImport); bring-up +
  KernelEntry in Kernel/Arch/m68k/ArchBoot.HC.
- ca1cbbe6 the gate: tests/scripts/m68k_guest_boot.sh, tools/arc_expand.py, tools/m68k_link_bin.py,
  tests/m68k/kernel/kernel_guest_cmp.hc (driver), kernel_entry.hc (host twin).
- Green at ca1cbbe6's tree: m68k-guest-boot (from scratch, 308 s), m68k/x86/arm64-kernel-smoke, fmt-check,
  arch-neutral-check, asm-placement-check, arch-imports-check, syntax-sh, lint-sh, repl-holyc-smoke.

**What "boots" means here**: the BIN is linked ON THE HOST at the exec harness's 0x80000 (its own relocations and
self-imports only), KernelEntry runs bring-up + traps and prints the same 3 lines as the host twin. The 10
compiler/Adam imports (Lex, CmpCtrlNew, ExePrint, DocSave, U, Ui, ...) are bound to an `illegal` word. No prompt.

**Next** (none required for the goal):
1. Kernel `throw` on the stack arms Panics (KExcept.HC walks Fs->next_except; their try never fills it). See
   memory stk-kernel-throw-panics. KernelEntryCheck's try therefore never throws: bs_try_top's binding is unproven.
2. Red control (--break M68BsDivMod) double-faults QEMU: the trap message's number formatting (StrPrintJoin+0x30)
   divides through the same unbound helper, recursively. A red with a clean TRAP line would unbind a non-divide name.
3. A guest-written kernel that reaches the prompt needs the 10 compiler/Adam names: the compiler in the image.

**Decisions for the user**: none open. `m68k-guest-boot` runs in `make ci` via cross-exec-oracle, after m68k-kernel-smoke (2026-12-22); not in Actions (no m68k toolchain there).

**Running / where things are**: nothing running. Logs: /private/tmp/claude-501/s/370708622357/scratchpad/r13-*.log;
gate output build/m68k-guest-boot/. `--bin BIN.Z` boots a kept BIN without recompiling.

**Watch out**: guest warnings print an `ERROR:`-labelled file link; count errors from `GCMP DONE errs=`.
make runs /bin/bash 3.2: an empty array under `set -u` needs `${a[@]+"${a[@]}"}`.
