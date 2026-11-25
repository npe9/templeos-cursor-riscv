// The AArch64 generic timer: the board-timer functions Drv/RVTimer.HC provides on RISC-V, over
// the architected counter instead of a CLINT. In the ISA's own assembly (`ISA arm64;`,
// host/asm_text.c). raw-bytes-check holds the bytes to `aarch64-elf-as`.
//
// GetTSC: a monotonic tick count from board reset, in units of CONFIG_TIMEBASE_FREQ, which is
// the contract RVTimer.HC states. Here it is CNTVCT_EL0, readable at EL1 with no setup, ticking
// at CNTFRQ_EL0. ArmTimerFreq returns that register so a smoke can check the board header's
// CONFIG_TIMEBASE_FREQ against the hardware rather than trusting it.
asm {
	GetTSC::
	ISA arm64;
	mrs x0, cntvct_el0
	ret
}

asm {
	ArmTimerFreq::
	ISA arm64;
	mrs x0, cntfrq_el0
	ret
}
_extern ArmTimerFreq I64 ArmTimerFreq();
