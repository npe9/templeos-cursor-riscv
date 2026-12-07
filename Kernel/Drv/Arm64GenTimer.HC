// The AArch64 generic timer: the board-timer functions Drv/RVTimer.HC provides on RISC-V, over
// the architected counter instead of a CLINT.
//
// GetTSC: a monotonic tick count from board reset, in units of CONFIG_TIMEBASE_FREQ, which is
// the contract RVTimer.HC states. Here it is CNTVCT_EL0, readable at EL1 with no setup, ticking
// at CNTFRQ_EL0. ArmTimerFreq returns that register so a smoke can check the board header's
// CONFIG_TIMEBASE_FREQ against the hardware rather than trusting it.
// Both are in Kernel/Arch/arm64/ArchTimer.HC, the ASP, included by Kernel_arm64.PRJ before this
// file; the declaration stays here with the driver.
_extern ArmTimerFreq I64 ArmTimerFreq();
