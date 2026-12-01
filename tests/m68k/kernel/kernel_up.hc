// The kernel bring-up the m68k kernel tests share, the sibling of tests/arm64/kernel_up.hc: the
// Adam task, the arena and heap, the per-CPU block, then KBootRV's RVKernelInit (tables and the
// Goldfish TTY console). After this, Print is the kernel's own:
// Print -> KeyDev -> RVConsolePutS -> Drv/GoldfishTty.HC.
#include "/Kernel/Kernel_m68k.PRJ"
U0 M68kKernelUp()
{
  CTask *adam = CONFIG_ADAM_TASK_BASE;
  MemSet(adam, 0, sizeof(CTask));
  Fs = adam;
  adam_task = adam;
  MemSet(the_heap, 0, sizeof(CHeapCtrl));
  heap_next = CONFIG_HEAP_BASE + 0x400;
  heap_end = CONFIG_HEAP_END;
  CBlkPool *bp = CONFIG_BLKPOOL_BASE;
  BlkPoolInit(bp, 0x2000);
  sys_code_bp = bp;
  CHeapCtrl *ah = HeapCtrlInit(NULL, NULL, bp);
  adam->code_heap = ah;
  adam->data_heap = ah;
  MemSet(SYS_FIXED_AREA, 0, 8192);
  TaskInit(adam, 0);
  CCPU *gs = CONFIG_CPU_BASE;
  MemSet(gs, 0, sizeof(CCPU));
  gs->seth_task = adam;
  adam->gs = gs;
  Gs = gs;
  RVKernelInit();
  // The banner the smoke requires: only this console path can print it.
  Print("TempleOS/m68k: HolyC kernel up on %s, console is the Goldfish TTY\n", CONFIG_PLATFORM_NAME);
}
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
