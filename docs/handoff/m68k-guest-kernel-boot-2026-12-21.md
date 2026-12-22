# m68k: boot the kernel the guest compiled (2026-12-21)

**Goal**: the m68k guest compiles Kernel_m68k (DONE, Errs:0) and a fresh QEMU boots the BIN it wrote,
reaching the same marker as a host-built twin, with a red control (NOT started).

**Done** (branch archive, not pushed):
- 513c8062 guest binds forward `_extern SYM F` aliases (PrsStmt + AsmResolve), as host BindForwardAliases.
- d51f10be stack-arm bodies: Virtio9p*/RVAotLibSync/RVCmpWireAsmHash (KRtPort.HC), loud m68k
  _TEST_EXCEPT/_TAKE_EXCEPT (ArchTrap.HC); 5 names removed from 14 tests/*/kernel*_imports.txt pins.
- b9b5aded `--*q`/`++*q` = C semantics in guest PrsExp; smoke line Pd ans=11111 (negative control 11000).
- dce08d55 CArcCompress sizes little-endian (LEPut64; ArcCompressedSize/ArcExpandedSize at every reader).
- Green on the final tree: x86/arm64/m68k-kernel-smoke, repl-holyc-smoke, repl-holyc-regression,
  kernel-plat-smoke, fmt-check, arch-neutral-check.
- Run11 guest Cmp (probe config, pre-dce08d55): Errs:0, 356 s, wrote Kernel_m68k.BIN.Z (718384 B, 1029 exports).

**Next**:
1. Get the user's answer below; do not start loader work before it.
2. Re-run the guest Cmp from a CLEAN HEAD disk with the tracked heap (0x04000000-0x10000000); if it runs out
   of heap say so, do not silently keep the probe's 2G heap. Confirm the .Z header now reads little-endian
   (tools: scratch expand_z.py, tools/read_tosb.py; see memory tosb-bin-readback).
3. Read the rv64 precedents first: Kernel/RVThinLoader.HC (export-only LoadBuf of an import-free Kernel.BIN via
   KernelEntry), Kernel/KLoad.HC, `make tos`.
4. Kernel_m68k.PRJ has no bring-up: M68kKernelUp lives in tests/m68k/kernel/kernel_up.hc, which mkdisk does not
   put on the disk. Give Kernel/ a KernelEntry for m68k.
5. Resolve the 19 SELF imports inside the module; bind the 7 CompilerB (Lex, CmpCtrlNew, ExePrint..) and 3 Adam
   (DocSave, U, Ui) imports to loud stops.
6. Thin host-built loader that embeds the guest BIN, relocates it (org INVALID, 5 ABS_ADDR), calls the entry;
   fresh QEMU; gate = marker equal to the host twin + a red control (e.g. corrupt one patch site).

**Decisions for the user**: where the 8 compiler runtime imports live (bs_fs_slot, bs_gs_slot, bs_try_top,
bs_m68k_tsc, M68BsDivMod, M68BsF2I, M68BsI2F; now in Compiler/BackStk_m68k.HC / BackStk.HC / StkPubs.HC).
Recommended: in the m68k kernel itself (Plan 9 keeps division helpers in libc), so the BIN is self-contained.

**Running / where things are**: nothing running. Logs: /private/tmp/claude-501/s/370708622357/scratchpad/r2-*.log.
Run11 BIN + dumps: same scratchpad (Kernel_m68k.BIN, tosb.txt, imp.txt). Probe worktree + scripts:
/private/tmp/claude-501/s/675720523922/scratchpad/wt-p2 and rm7/ (mkdisk.sh, runcmp.sh, post.sh, errs.py).

**Watch out**: never `--fmt` BackStk*.HC / StkPubs.HC (fmt glues #endif). Defining a former import makes the
kernel smokes fail on the import PIN (kernel_*_imports.txt), not on an answer: update the pins.
