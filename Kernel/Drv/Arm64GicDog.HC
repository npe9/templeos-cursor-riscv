// A one-shot watchdog on AArch64 `-M virt`: the virtual timer (PPI 27) through the GICv2.
// DogOn(ms) arms it and DogOff() disarms it: the same two names as Drv/GoldfishDog.HC and
// Drv/X86HpetDog.HC. Nothing else in the kernel takes interrupts, so PSTATE.I is clear only
// between the two calls. The interrupt lands in ArmTrapEntry (Arch/arm64/ArchTrap.HC), which stops
// the timer and recovers it like a fault. The GIC is never acknowledged: the timer's line is level
// triggered, so stopping the timer withdraws the interrupt.
// LIMIT: code that sets PSTATE.I and loops is out of reach (a masked `wfi` still wakes).
#define GICD_CTLR       0
#define GICD_ISENABLER0 (0x100 / 4)
#define GICC_CTLR       0
#define GICC_PMR        (4 / 4)
#define GIC_VTIMER_PPI  27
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
_extern ArmDogArm U0 ArmDogArm(I64 ticks);
_extern ArmDogStop U0 ArmDogStop();
I64 DogOn(I64 ms)
{
  //Interrupt in ms milliseconds unless DogOff comes first. Returns 1: this board has the timer.
  U32 *gicd = CONFIG_GICD_BASE;
  U32 *gicc = CONFIG_GICC_BASE;
  gicd[GICD_CTLR] = 1;
  gicd[GICD_ISENABLER0] = 1 << GIC_VTIMER_PPI;
  gicc[GICC_PMR] = 0xFF;
  gicc[GICC_CTLR] = 1;
  ArmDogArm(ms * (ArmTimerFreq / 1000));
  return 1;
}

U0 DogOff()
{
  ArmDogStop;
}
