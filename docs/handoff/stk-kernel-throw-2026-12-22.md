# Stack arms: kernel throw in a guest-written kernel (2026-12-22) — DONE

**Goal**: a `throw` in a guest-compiled stack-arm kernel (x86-64/arm64/m68k) unwinds to its `try` instead of Panicking.
Item 1 of docs/handoff/m68k-guest-kernel-boot-2026-12-21.md.

**Done** (branch archive, not pushed):
- ee311d3b Kernel/KExcept.HC `throw`: under `#ifdef ThrowPrim`, `if (KTryTop) ThrowPrim;` before the
  Fs->next_except walk. KTryTop() is a forward function, defined in Kernel/KRtPort.HC (returns bs_try_top).
  Kernel/Arch/m68k/ArchBoot.HC KernelEntryCheck now throws 'Chk' from KernelEntryThrow and checks Fs->except_ch.
- Green on ee311d3b's tree: m68k-guest-boot (11111, twin agrees, GCMP DONE errs=0), m68k/x86/arm64-kernel-smoke,
  arch-imports-check, arch-neutral-check, fmt-check.
- Red control: with the two handoff lines removed the guest kernel prints `Except:Chk:...` (PutExcept/Panic path)
  and m68k-guest-boot FAILs on the twin diff.

**Next** (optional; carried from the 2026-12-21 handoff):
1. Red control `--break M68BsDivMod` double-faults QEMU: the trap message's number formatting
   (StrPrintJoin+0x30) divides through the same unbound helper, recursively. Make the red unbind a
   non-divide name (tests/scripts/m68k_guest_boot.sh) so it ends in a clean TRAP line.
2. A guest-written kernel that reaches the prompt needs the 10 compiler/Adam imports (Lex, CmpCtrlNew,
   ExePrint, DocSave, U, Ui, ...) bound: the compiler in the image. Large; plan before starting.
3. The x86-64 and arm64 guest-written kernels are not gated for throw; only m68k has a guest-boot gate.

**Decisions for the user**: none open. Recommend 1 next (small); 2 needs a plan agreed first.

**Running / where things are**: nothing running. Logs: /private/tmp/claude-501/s/629850190244/scratchpad/*-r2.log,
red-guest-boot.log. Gate output build/m68k-guest-boot/ (cmp.log = guest compile).

**Watch out**: a neutral kernel file cannot name a KRtPort.HC global (included later; the guest says "Invalid
lval") — use a forward function. KExcept.HC is outside the fmt roots and `--fmt` turns `T *p` into `T * p`:
hand-edit it. m68k-kernel-smoke takes ~20 min, m68k-guest-boot ~2–6 min.
