// ASP (Kernel/Arch/arm64/): the generic-timer register reads, moved verbatim out of
// Kernel/Drv/Arm64GenTimer.HC. raw-bytes-check holds the bytes to `aarch64-elf-as`.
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
