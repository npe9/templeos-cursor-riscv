// ASP (Kernel/Arch/riscv/): set mie.MEIE, the external-interrupt enable every virtio driver's
// IrqInit calls. Moved verbatim from Kernel/Drv/VirtioPci.HC, which includes this file at the spot
// the block stood. The CSR is the ISA's; the drivers are the BSP (docs/SELF_HOST_PER_ISA.md).
#ifndef ARCH_RISCV_IRQ_HC
#define ARCH_RISCV_IRQ_HC
// mie.MEIE (bit 11). Global mstatus.MIE comes from RVTrapInit. Shared by mmio + PCI IrqInit.
extern U0 RvSetMEIE();
asm {
	RvSetMEIE::
	li	t0,1
	slli	t0,t0,11
	csrs	0x304,t0
	ret
}
#endif
