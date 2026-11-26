// K3 on x86-64: the ISA-neutral tests/kernel/k3_body.hc over this arm's hooks. The IDT and
// recovery are Kernel/Arch/x86_64/ArchTrap.HC, the switches ArchTask.HC.
//
// The control (kernel_k3_control.hc) must print KTRAP vec=6: the unarmed ud2's #UD reached
// X86TrapPanic through the image's own IDT. The harness's IDT would print "TRAP" instead.
#include "kernel_up.hc"
#define K3_ARCH "x86-64"
// The harness identity-maps the low 1 GiB from PDPT entry 0; this address is PDPT entry 256,
// not present: a #PF with CR2 = this address and error code 0 (a read, page not present).
#define K3_UNMAPPED 0x4000000000
asm {
	X86Ud2::
	ISA x86-64;
	ud2
	ret
}
_extern X86Ud2 U0 X86Ud2();
I64 KTrapVecCheck()
{
  //IDTR is the image's table, limit 32 gates.
  if (X86TrapIdtBase != x86_trap_state.idt || X86TrapIdtLimit != X86_TRAP_VECS * 16 - 1)
    return 1;
  return 0;
}

U0 KBreak()
{
  X86Ud2;
}

Bool KBreakOk(I64 cause, I64 rip)
{
  //#UD (vector 6, no error code) at the ud2 itself.
  return cause == 6 && rip == &X86Ud2;
}

Bool KFaultOk(I64 cause, I64 cr2)
{
  //#PF (vector 14), error code 0, CR2 the address.
  return cause == 14 && cr2 == K3_UNMAPPED;
}

I64 KTrapTaken()
{
  return x86_trap_state.traps;
}

Bool KTrapArmed()
{
  return x86_trap_state.armed != 0;
}
#include "/tests/kernel/k3_body.hc"
