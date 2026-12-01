// K3 on the 68040: the ISA-neutral tests/kernel/k3_body.hc over this arm's hooks. The vector
// table and recovery are Kernel/Arch/m68k/ArchTrap.HC, the switches ArchTask.HC.
//
// The control (kernel_k3_control.hc) must print KTRAP vec=4: an illegal instruction reached
// M68kTrapPanic through the image's own table.
#include "kernel_up.hc"
#define K3_ARCH "m68k"
// The harness runs with no MMU, so there is no translation fault to take. Instead, a read of an
// address nothing on the board decodes (RAM ends at 512 MiB, the devices start at 0xff000000):
// an ACCESS FAULT, vector 2, whose format 7 frame names this address as the fault address.
#define K3_UNMAPPED 0x60000000
asm {
	M68kBrk::
	ISA m68k;
	illegal
	rts
}
_extern M68kBrk U0 M68kBrk();
I64 KTrapVecCheck()
{
  //VBR is the image's table: entry 0 the state, every vector the entry.
  U32 *v = M68kGetVbr;
  if (v != m68k_trap_state.vec_base || v[0] != &m68k_trap_state)
    return 1;
  if (v[2] != &M68kTrapEntry || v[4] != &M68kTrapEntry || v[255] != &M68kTrapEntry)
    return 1;
  return 0;
}

U0 KBreak()
{
  M68kBrk;
}

Bool KBreakOk(I64 cause, I64 epc)
{
  //A format 0 frame for vector 4 (illegal instruction), and the PC is the illegal itself.
  return cause == 0x0010 && epc == &M68kBrk;
}

Bool KFaultOk(I64 cause, I64 fa)
{
  //A format 7 frame for vector 2 (access fault), with the read address as FA.
  return cause == 0x7008 && fa == K3_UNMAPPED;
}

I64 KTrapTaken()
{
  return m68k_trap_state.traps;
}

Bool KTrapArmed()
{
  return m68k_trap_state.armed != 0;
}
#include "/tests/kernel/k3_body.hc"
