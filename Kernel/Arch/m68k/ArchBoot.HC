// The m68k kernel's bring-up and entry, in the kernel so a kernel the GUEST compiler writes has
// them too (the tests' kernel_up.hc used to hold the bring-up). The Adam task, the arena and heap,
// the per-CPU block, then KBootRV's RVKernelInit (tables and the Goldfish TTY console). After
// this, Print is the kernel's own: Print -> KeyDev -> RVConsolePutS -> Drv/GoldfishTty.HC.
//
// Fs and Gs are set by storing through &Fs and &Gs, which both compilers read as the slot Fs
// reads: the host's own global in a host-built image, bs_fs_slot/bs_gs_slot (KRtPort.HC) in a
// guest-written one. `Fs = t` is refused by the guest front end.
U0 M68kKernelUp()
{
  CTask *adam = CONFIG_ADAM_TASK_BASE, **fs_slot = &Fs;
  CCPU *gs = CONFIG_CPU_BASE, **gs_slot = &Gs;
  CBlkPool *bp = CONFIG_BLKPOOL_BASE;
  CHeapCtrl *ah;
  MemSet(adam, 0, sizeof(CTask));
  *fs_slot = adam;
  adam_task = adam;
  MemSet(the_heap, 0, sizeof(CHeapCtrl));
  heap_next = CONFIG_HEAP_BASE + 0x400;
  heap_end = CONFIG_HEAP_END;
  BlkPoolInit(bp, 0x2000);
  sys_code_bp = bp;
  ah = HeapCtrlInit(NULL, NULL, bp);
  adam->code_heap = ah;
  adam->data_heap = ah;
  MemSet(SYS_FIXED_AREA, 0, 8192);
  TaskInit(adam, 0);
  MemSet(gs, 0, sizeof(CCPU));
  gs->seth_task = adam;
  adam->gs = gs;
  *gs_slot = gs;
  RVKernelInit();
  // The banner the smoke requires: only this console path can print it.
  Print("TempleOS/m68k: HolyC kernel up on %s, console is the Goldfish TTY\n", CONFIG_PLATFORM_NAME);
}

U0 KernelEntryThrow(I64 ch)
{
  throw(ch);
}

I64 KernelEntryCheck(I64 n, I64 d)
{
  //One answer from each run-time name the stack back end's code reaches (ArchRt.HC, KRtPort.HC):
  //Fs and Gs (through Fs-> and Gs->, not by comparing the slots), the divide helper, both F64
  //conversions, the TSC word, and the try chain. Each digit is 1 when its part holds.
  I64 r = 0, t0, t1;
  F64 f;
  r += (Fs == adam_task && Fs->gs == Gs && Gs->seth_task == Fs) * 1;
  r += (n / d == 142857 && n % d == 4 && -n / d == -142857 && -n % d == -4) * 10;
  f = n;
  f = f / 2;
  r += (ToI64(f * 4) == 2 * n) * 100;
  t0 = GetTSC;
  t1 = GetTSC;
  r += (t1 > t0) * 1000;
  //A throw from a called function, caught here: the unwind crosses a frame and lands on the
  //catch with this frame's sp and fp. In a guest-written kernel the try is a bs_try_top record
  //and throw is KExcept.HC's (which hands it to ThrowPrim); in a host-built one both are the
  //host's own. The code must arrive through Fs.
  try {
    KernelEntryThrow('Chk');
    r = -1;
  } catch
    if (Fs->except_ch == 'Chk')
      r += 10000;
  return r;
}

I64 KernelEntry()
{
  //The entry a loader calls: bring-up, traps, then one marker line. 0x4B43 is the smokes' ORACLE.
  M68kKernelUp;
  RVTrapInit;
  Print("KernelEntry: %d (want 11111)\n", KernelEntryCheck(1000003, 7));
  return 0x4B43;
}
