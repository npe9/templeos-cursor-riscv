// ASP (Kernel/Arch/riscv/): the debugger's register snapshot and restore. Moved verbatim from
// Kernel/RVWinSerial.HC: storing x1..x31 to MEM_REGS_SNAP is this ISA's register file, the same
// thing its trap frame is, so the words belong to its ASP and not to a file every arm's image
// includes (docs/SELF_HOST_PER_ISA.md section 2). Another arm writes its own snapshot of its own
// registers here, or leaves the names undefined -- never a stub.
// Soft GPR snap (same window as seed/csr.hc / gdbstub — not trap snap). Moved here from
// Kernel/RVWinSerial.HC with the asm below, whose lui/slli hard-codes the same 0x87000000 base.
#define MEM_REGS_SNAP 0x87000300
// Inline snap — must match seed/csr.hc RegsSnapOnly / gdbstub GdbSnapRegs
// (lui/slli → 0x87000000; xN at MEM_REGS_SNAP+N*8). No Hc*/HashFind.
U0 RVWinRegsSnapOnly()
{
  asm {
	addi	sp, sp, -16
	sd	t6, 0(sp)
	sd	t5, 8(sp)
	lui	t6, 0x10E00
	slli	t6, t6, 3
	sd	x1, 0x308(t6)
	addi	t5, sp, 16
	sd	t5, 0x310(t6)
	sd	x3, 0x318(t6)
	sd	x4, 0x320(t6)
	sd	x5, 0x328(t6)
	sd	x6, 0x330(t6)
	sd	x7, 0x338(t6)
	sd	x8, 0x340(t6)
	sd	x9, 0x348(t6)
	sd	x10, 0x350(t6)
	sd	x11, 0x358(t6)
	sd	x12, 0x360(t6)
	sd	x13, 0x368(t6)
	sd	x14, 0x370(t6)
	sd	x15, 0x378(t6)
	sd	x16, 0x380(t6)
	sd	x17, 0x388(t6)
	sd	x18, 0x390(t6)
	sd	x19, 0x398(t6)
	sd	x20, 0x3A0(t6)
	sd	x21, 0x3A8(t6)
	sd	x22, 0x3B0(t6)
	sd	x23, 0x3B8(t6)
	sd	x24, 0x3C0(t6)
	sd	x25, 0x3C8(t6)
	sd	x26, 0x3D0(t6)
	sd	x27, 0x3D8(t6)
	sd	x28, 0x3E0(t6)
	sd	x29, 0x3E8(t6)
	ld	t5, 8(sp)
	sd	t5, 0x3F0(t6)
	ld	t5, 0(sp)
	sd	t5, 0x3F8(t6)
	ld	t5, 8(sp)
	ld	t6, 0(sp)
	addi	sp, sp, 16
  }
  *(I64 *)MEM_REGS_SNAP = 0;
}

U0 RVWinRegsRestoreOnly()
{
  // Do not reload ra/sp/fp/s* — HolyC frames use them. Temps/args only.
  asm {
	lui	t6, 0x10E00
	slli	t6, t6, 3
	ld	x5, 0x328(t6)
	ld	x6, 0x330(t6)
	ld	x7, 0x338(t6)
	ld	x10, 0x350(t6)
	ld	x11, 0x358(t6)
	ld	x12, 0x360(t6)
	ld	x13, 0x368(t6)
	ld	x14, 0x370(t6)
	ld	x15, 0x378(t6)
	ld	x16, 0x380(t6)
	ld	x17, 0x388(t6)
	ld	x28, 0x3E0(t6)
	ld	x29, 0x3E8(t6)
	ld	x30, 0x3F0(t6)
	ld	t6, 0x3F8(t6)
  }
}
