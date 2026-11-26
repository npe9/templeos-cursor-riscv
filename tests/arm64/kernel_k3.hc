// K3 on AArch64: the ISA-neutral tests/kernel/k3_body.hc over this arm's hooks. The vector and
// recovery are Kernel/Arch/arm64/ArchTrap.HC, the switches ArchTask.HC.
//
// The control (kernel_k3_control.hc) must print KTRAP vec=4: a synchronous exception at EL1
// reached ArmTrapPanic through the image's own vector.
#include "kernel_up.hc"
#define K3_ARCH "AArch64"
// A fault address in the 39-bit VA range that the harness's 4 GiB identity map leaves
// unmapped: a translation fault at EL1, with FAR = this address.
#define K3_UNMAPPED 0x4000000000
asm {
	ArmBrk::
	ISA arm64;
	brk #0
	ret
}
_extern ArmBrk U0 ArmBrk();
I64 KTrapVecCheck()
{
  //VBAR_EL1 is the image's 2 KiB-aligned vector.
  I64 vbar = ArmGetVbar;
  if (vbar != arm64_trap_state.vec_base || vbar & 2047)
    return 1;
  return 0;
}

U0 KBreak()
{
  ArmBrk;
}

Bool KBreakOk(I64 esr, I64 elr)
{
  //ESR's EC 0x3C is a BRK, and ELR is the brk itself.
  return esr >> 26 == 0x3C && elr == &ArmBrk;
}

Bool KFaultOk(I64 esr, I64 far)
{
  //EC 0x25: a data abort taken without a change of EL, FAR the address.
  return esr >> 26 == 0x25 && far == K3_UNMAPPED;
}

I64 KTrapTaken()
{
  return arm64_trap_state.traps;
}

Bool KTrapArmed()
{
  return arm64_trap_state.armed != 0;
}
#include "/tests/kernel/k3_body.hc"
