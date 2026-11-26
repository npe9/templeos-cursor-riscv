// The kernel bring-up both arm64 kernel tests share: the Adam task, the arena and heap, the
// per-CPU block, then KBootRV's RVKernelInit (tables and the PL011 console). After this,
// Print is the kernel's own: Print -> KeyDev -> RVConsolePutS -> Drv/Pl011.HC.
#include "/Kernel/Kernel_arm64.PRJ"
U0 Arm64KernelUp()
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
  Print("TempleOS/AArch64: HolyC kernel up on %s, console is the PL011\n", CONFIG_PLATFORM_NAME);
}
// The K2 hooks (tests/kernel/k2_body.hc).
U0 KUp()
{
  Arm64KernelUp;
}

I64 KTimerCheck()
{
  //The board header's frequency must be CNTFRQ_EL0's.
  Print("CNTFRQ_EL0: %d Hz\n", ArmTimerFreq);
  if (ArmTimerFreq != CONFIG_TIMEBASE_FREQ)
    return 32;
  return 0;
}

I64 KCpuCheck()
{
  //CPUId fills MIDR_EL1 first: its implementer byte (bits 31:24) is never 0 on a real core.
  CRAXRBCRCXRDX r;
  CPUId(0, &r);
  Print("CPUId: MIDR_EL1=%X\n", r.rax);
  if (!(r.rax >> 24 & 0xFF))
    return 256;
  return 0;
}
