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
// The one-shot timer of Drv/Arm64GicDog.HC. ArmDogArm(ticks): start the virtual timer and let IRQs in;
// ArmDogStop(): mask them and stop it.
asm {
	ArmDogArm::
	ISA arm64;
	msr cntv_tval_el0, x0
	movz x0, #1
	msr cntv_ctl_el0, x0
	isb
	msr daifclr, #0x2
	ret
}

asm {
	ArmDogStop::
	ISA arm64;
	msr daifset, #0x2
	movz x0, #0
	msr cntv_ctl_el0, x0
	isb
	ret
}
