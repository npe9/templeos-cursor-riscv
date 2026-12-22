// The kernel bring-up the m68k kernel tests share, the sibling of tests/arm64/kernel_up.hc. The
// bring-up itself is the kernel's (Kernel/Arch/m68k/ArchBoot.HC M68kKernelUp), so a kernel the guest
// compiler writes has it too.
#include "/Kernel/Kernel_m68k.PRJ"
// The K2 hooks (tests/kernel/k2_body.hc).
U0 KUp()
{
  M68kKernelUp;
}

I64 KTimerCheck()
{
  //The Goldfish RTC has no rate register: it counts NANOSECONDS since the Unix epoch, which is
  //what makes CONFIG_TIMEBASE_FREQ 1 GHz. A reading in any other unit lands far from today, so the
  //unit is checked by the date: between 2020-01-01 and 2100-01-01 in nanoseconds. A driver reading
  //the wrong register, or the words in the wrong order, fails it.
  I64 t = GetTSC;
  Print("RTC: %d ns since the epoch\n", t);
  if (t < 1577836800000000000 || t > 4102444800000000000)
    return 32;
  return 0;
}

I64 KCpuCheck()
{
  //CPUId on m68k is the mask of CACR bits the CPU implements (Kernel/Arch/m68k/ArchUtils.HC).
  //The smoke runs `-cpu m68040`, whose CACR has exactly two bits, DE (31) and IE (15); a 68020
  //keeps 0x3, a 68030 0x3F1F and a 68060 0xF8E0E000. A CPUId that never reached CACR (or wrote
  //its result somewhere else) leaves another value.
  CRAXRBCRCXRDX r;
  r.rax = 0;
  CPUId(0, &r);
  Print("CPUId: CACR implemented bits %X (68040: 80008000)\n", r.rax);
  if (r.rax != 0x80008000)
    return 256;
  return 0;
}
