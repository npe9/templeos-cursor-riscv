// ASP (Kernel/Arch/riscv/): the RISC-V CSR readers behind the register explorer (Kernel/RVExplore.HC)
// and the deliberate illegal instruction behind `fault`. Moved verbatim from Kernel/RVWinSerial.HC:
// reading a named CSR is this ISA's own operation, so the words belong to its ASP and not to a
// file every arm's image includes (docs/SELF_HOST_PER_ISA.md section 2, the gap metric). Another
// arm supplies its own Kernel/Arch/<isa>/ArchCsr.HC, or leaves the names undefined -- never a stub
// that reads 0.
asm {
	RVWinCsrrMstatus::
	csrr	a0, 0x300
	ret
	RVWinCsrrFcsr::
	csrr	a0, 0x003
	ret
	#ifdef CONFIG_HAS_PMP
	// PMP is optional in the ISA: reading pmpcfg/pmpaddr on a hart without it raises an illegal
	// instruction, so whether these stubs exist at all is a configuration question (CONFIG_HAS_PMP,
	// templeos-riscv/Kconfig). QEMU virt implements 16 entries.
	RVWinCsrrPmpcfg0::
	csrr	a0, 0x3A0
	ret
	RVWinCsrrPmpcfg2::
	csrr	a0, 0x3A2
	ret
	RVWinCsrrPmpaddr0::
	csrr	a0, 0x3B0
	ret
	RVWinCsrrPmpaddr1::
	csrr	a0, 0x3B1
	ret
	RVWinCsrrPmpaddr2::
	csrr	a0, 0x3B2
	ret
	RVWinCsrrPmpaddr3::
	csrr	a0, 0x3B3
	ret
	RVWinCsrrPmpaddr4::
	csrr	a0, 0x3B4
	ret
	RVWinCsrrPmpaddr5::
	csrr	a0, 0x3B5
	ret
	RVWinCsrrPmpaddr6::
	csrr	a0, 0x3B6
	ret
	RVWinCsrrPmpaddr7::
	csrr	a0, 0x3B7
	ret
	RVWinCsrrPmpaddr8::
	csrr	a0, 0x3B8
	ret
	RVWinCsrrPmpaddr9::
	csrr	a0, 0x3B9
	ret
	RVWinCsrrPmpaddr10::
	csrr	a0, 0x3BA
	ret
	RVWinCsrrPmpaddr11::
	csrr	a0, 0x3BB
	ret
	RVWinCsrrPmpaddr12::
	csrr	a0, 0x3BC
	ret
	RVWinCsrrPmpaddr13::
	csrr	a0, 0x3BD
	ret
	RVWinCsrrPmpaddr14::
	csrr	a0, 0x3BE
	ret
	RVWinCsrrPmpaddr15::
	csrr	a0, 0x3BF
	ret
	#endif
	RVWinCsrrMcycle::
	csrr	a0, 0xB00
	ret
	RVWinCsrrMinstret::
	csrr	a0, 0xB02
	ret
	RVWinCsrrMie::
	csrr	a0, 0x304
	ret
	RVWinCsrrMip::
	csrr	a0, 0x344
	ret
	RVWinCsrrMepc::
	csrr	a0, 0x341
	ret
	RVWinCsrrMcause::
	csrr	a0, 0x342
	ret
	RVWinCsrrMtval::
	csrr	a0, 0x343
	ret
	RVWinCsrrMtvec::
	csrr	a0, 0x305
	ret
	RVWinCsrrMscratch::
	csrr	a0, 0x340
	ret
	RVWinCsrrMisa::
	csrr	a0, 0x301
	ret
	RVWinCsrrMhartid::
	csrr	a0, 0xF14
	ret
	RVWinCsrrMedeleg::
	csrr	a0, 0x302
	ret
	RVWinCsrrMideleg::
	csrr	a0, 0x303
	ret
	RVWinCsrrMcounteren::
	csrr	a0, 0x306
	ret
	RVWinCsrrSstatus::
	csrr	a0, 0x100
	ret
	RVWinCsrrSie::
	csrr	a0, 0x104
	ret
	RVWinCsrrSip::
	csrr	a0, 0x144
	ret
	RVWinCsrrStvec::
	csrr	a0, 0x105
	ret
	RVWinCsrrSepc::
	csrr	a0, 0x141
	ret
	RVWinCsrrScause::
	csrr	a0, 0x142
	ret
	RVWinCsrrStval::
	csrr	a0, 0x143
	ret
	RVWinCsrrSatp::
	csrr	a0, 0x180
	ret
	RVWinCsrrCycle::
	csrr	a0, 0xC00
	ret
	RVWinCsrrTime::
	csrr	a0, 0xC01
	ret
	RVWinCsrrInstret::
	csrr	a0, 0xC02
	ret
	// Deliberate illegal insn for `fault` → UART crash>. Encodes as
	// csrrw x0,cycle,x0 (0xC0001073) — RO CSR write. Not GetTSC/IC_RDTSC.
	RVWinSerialFaultAsm::
	unimp
	ret
}
// mcycle for Clk()'s core-clock measurement (Kernel/RVClkUi.HC). Moved verbatim from there.
asm {
	RVClkRdMCycle::
	csrr	a0, 0xB00
	ret
}
