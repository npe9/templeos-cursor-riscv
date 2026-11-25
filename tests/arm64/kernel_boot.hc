// K2 (docs/SELF_HOST_PER_ISA.md 5.3): the AArch64 kernel boots on QEMU `-M virt` and HolyC
// drives the console. The harness boot (tests/arm64/harness/exec_arm64.S) turns the MMU on
// and calls main(). Everything after that is the kernel: the Adam task, the arena and heap,
// KBootRV's console over Drv/Pl011.HC, and Print/StrPrint/MAlloc/hash tables from the core.
// main()'s return is the harness's ORACLE line, and the smoke requires it to be K2_PASS.
#include "/Kernel/Kernel_arm64.PRJ"
#define K2_PASS 0x4B32
I64 main()
{
  I64 fails = 0;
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
  // From here on, output is the kernel's own: Print -> KeyDev -> RVConsolePutS -> PL011.
  Print("TempleOS/AArch64: HolyC kernel up on %s, console is the PL011\n", CONFIG_PLATFORM_NAME);
  // The timer: the board header's frequency is the hardware's, and the counter advances.
  if (ArmTimerFreq != CONFIG_TIMEBASE_FREQ)
    fails |= 32;
  I64 t0 = GetTSC, t1;
  for (t1 = GetTSC; t1 == t0; t1 = GetTSC)
    ;
  if (t1 < t0)
    fails |= 64;
  Print("Timer: %d Hz, TSC %d -> %d\n", ArmTimerFreq, t0, t1);
  // The heap: two allocations do not overlap, and MSize sees at least what was asked.
  // Two declarations, not `U8 *a = .., *b = ..;`: the second declarator of that form gets the
  // wrong pointee (HolyC limit #32), and b + 200 would scale by 8.
  U8 *a = MAlloc(100);
  U8 *b = MAlloc(200);
  if (!a || !b || (a < b && a + 100 > b) || (b < a && b + 200 > a))
    fails |= 1;
  if (MSize(a) < 100 || MSize(b) < 200)
    fails |= 2;
  // StrPrint: integer, hex, string and F64 conversions.
  U8 buf[128];
  StrPrint(buf, "%d %X %s %5.2f", -42, 0xBEEF, "ok", 3.25);
  if (StrCmp(buf, "-42 BEEF ok  3.25"))
    fails |= 4;
  Print("StrPrint: [%s]\n", buf);
  // A hash table: add, find, and miss.
  CHashTable *ht = HashTableNew(64);
  CHashGeneric *h = CAlloc(sizeof(CHashGeneric));
  h->str = StrNew("Arm64Key");
  h->type = HTT_FRAME_PTR;
  h->user_data0 = 0x1234;
  HashAdd(h, ht);
  CHashGeneric *g = HashFind("Arm64Key", ht, HTT_FRAME_PTR);
  if (!g || g->user_data0 != 0x1234)
    fails |= 8;
  if (HashFind("NoSuchKey", ht, HTT_FRAME_PTR))
    fails |= 16;
  Free(a);
  Free(b);
  Print("K2: fails=%X\n", fails);
  if (fails)
    return fails;
  return K2_PASS;
}
