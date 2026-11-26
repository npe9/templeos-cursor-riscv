// The kernel bring-up the x86-64 kernel tests share, the sibling of tests/arm64/kernel_up.hc: the
// Adam task, the arena and heap, the per-CPU block, the TSC calibrated against the PIT, then
// KBootRV's RVKernelInit (tables and the COM1 console). After this, Print is the kernel's own:
// Print -> KeyDev -> RVConsolePutS -> Drv/Uart16550Pio.HC.
#include "/Kernel/Kernel_x86_64.PRJ"
U0 X86KernelUp()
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
  X86TscCalibrate;
  RVKernelInit();
  // The banner the smoke requires: only this console path can print it.
  Print("TempleOS/x86-64: HolyC kernel up on %s, console is COM1\n", CONFIG_PLATFORM_NAME);
}
// The K2 hooks (tests/kernel/k2_body.hc).
U0 KUp()
{
  X86KernelUp;
}

I64 KTimerCheck()
{
  //No register states the TSC's rate, so measure it twice (each the minimum of four 50 ms
  //one-shots). Agreement alone would pass a PIT that never gated (both runs equally wrong), so
  //each rate must also be one an x86-64 TSC can have, 50 MHz to 20 GHz. They must agree to 25%,
  //not tighter: under an emulator on a loaded host every sample of a run can over-count (12%
  //measured), and the check is that the calibration measures, not that the host is idle.
  I64 f1 = x86_tsc_freq, f2 = X86TscCalibrate;
  Print("TSC: %d Hz, then %d Hz against the PIT\n", f1, f2);
  if (f1 < 50000000 || f2 < 50000000 || f1 > 20000000000 || f2 > 20000000000)
    return 32;
  if (4 * (f1 - f2) > f1 || 4 * (f2 - f1) > f1)
    return 32;
  return 0;
}

I64 KCpuCheck()
{
  //CPUID leaf 0: the highest standard leaf (at least 1 on any x86-64) and a 12-character vendor
  //string in ebx:edx:ecx, every byte printable.
  CRAXRBCRCXRDX r;
  U8 v[13];
  I64 i;
  CPUId(0, &r);
  for (i = 0; i < 4; i++) {
    v[i] = r.rbx >> (8 * i) & 0xFF;
    v[i + 4] = r.rdx >> (8 * i) & 0xFF;
    v[i + 8] = r.rcx >> (8 * i) & 0xFF;
  }
  v[12] = 0;
  Print("CPUId: max leaf %d, vendor [%s]\n", r.rax, v);
  if (r.rax < 1)
    return 256;
  for (i = 0; i < 12; i++)
    if (v[i] < 0x20 || v[i] > 0x7E)
      return 256;
  return 0;
}
