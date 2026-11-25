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
