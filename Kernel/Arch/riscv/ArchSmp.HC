// ASP (Kernel/Arch/riscv/): the three ISA operations the SMP driver needs -- read mhartid, an
// A-extension amoadd.d, and set mie.MSIE. Moved verbatim from Kernel/Drv/RVSmp.HC, which now
// includes this file at the spot the blocks stood (so the image's emission order is unchanged).
// The driver is the BSP (CLINT msip, the mailbox); these words are the ISA's (docs/SELF_HOST_PER_ISA.md).
#ifndef ARCH_RISCV_SMP_HC
#define ARCH_RISCV_SMP_HC
// RVHartId -- RVHartId()
// NAME
//   RVHartId - read mhartid
// SYNOPSIS
//   I64 RVHartId();
// DESCRIPTION
//   Hardware thread id (CSR mhartid). Hart 0 is the master (UART REPL / OS);
//   secondaries park then run Seth-style work via RVSmpWake.
// SEE ALSO
//   RVSmpWake  RVSmpAlive  GetMHartId  SMP
asm {
	RVHartId::
	csrr	a0,0xF14
	ret
}
// RVAmoAddI64 -- RVAmoAddI64(dst,inc)
// NAME
//   RVAmoAddI64 - atomic *dst += inc (amoadd.d), return old value
// SYNOPSIS
//   I64 RVAmoAddI64(I64 *dst,I64 inc);
// DESCRIPTION
//   A-extension amoadd.d. Use for shared counters across harts.
// SEE ALSO
//   LXchgI64  LBts  lock
asm {
	RVAmoAddI64::
	amoadd.d	a0,a1,(a0)
	ret
}
// RVSmpMsieEnable -- RVSmpMsieEnable()
// NAME
//   RVSmpMsieEnable - set mie.MSIE so MSIP can wake WFI
// SYNOPSIS
//   U0 RVSmpMsieEnable();
// DESCRIPTION
//   crt0_smp enables this on secondaries at park time; call on hart 0 if needed.
asm {
	RVSmpMsieEnable::
	li	t0,8
	csrs	mie,t0
	ret
}
#endif
