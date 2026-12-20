// ASP (Kernel/Arch/riscv/): RVTaskSwitch(save, load), the switch under KBootRV's RVSpawn/RVYield.
// It was HolyRVTaskSwitch in the C runtime (bootstrap/holy_rt.h), which a kernel compiled on the guest
// does not have. The context is 14 words: ra, sp, s0..s11. A new task has ra = its entry and sp = the
// top of its stack, so its first switch-in starts there. The kernel's own CTask switch is ArchYield.HC.
#ifndef ARCH_RISCV_TASK_HC
#define ARCH_RISCV_TASK_HC
asm {
	RVTaskSwitch::
	sd	ra,0(a0)
	sd	sp,8(a0)
	sd	s0,16(a0)
	sd	s1,24(a0)
	sd	s2,32(a0)
	sd	s3,40(a0)
	sd	s4,48(a0)
	sd	s5,56(a0)
	sd	s6,64(a0)
	sd	s7,72(a0)
	sd	s8,80(a0)
	sd	s9,88(a0)
	sd	s10,96(a0)
	sd	s11,104(a0)
	ld	ra,0(a1)
	ld	sp,8(a1)
	ld	s0,16(a1)
	ld	s1,24(a1)
	ld	s2,32(a1)
	ld	s3,40(a1)
	ld	s4,48(a1)
	ld	s5,56(a1)
	ld	s6,64(a1)
	ld	s7,72(a1)
	ld	s8,80(a1)
	ld	s9,88(a1)
	ld	s10,96(a1)
	ld	s11,104(a1)
	ret
}
#endif
