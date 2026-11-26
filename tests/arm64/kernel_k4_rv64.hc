// The rv64 twin of kernel_k4.hc: the same front-end walk (k4_front.hc) in the rv64 kernel image,
// whose guest compiler is the one the product REPL runs. Its `parsed:` / `passes:` lines are the
// golden in kernel_k4_ic.txt, which the arm64 smoke compares with. Regenerate them with
//   tests/scripts/run_arm64_kernel_smoke.sh --record-k4
// after a front-end change; never edit kernel_k4_ic.txt by hand.
#include "/Kernel/Kernel_RV.PRJ"
#include "/Compiler/RISCVRegs.HH"
#include "/Compiler/CompilerFront.PRJ"
#include "/tests/arm64/k4_front.hc"
I64 main()
{
  CTask *adam = 0x86900000;
  MemSet(adam, 0, sizeof(CTask));
  Fs = adam;
  adam_task = adam;
  MemSet(the_heap, 0, sizeof(CHeapCtrl));
  heap_next = 0x82000400;
  heap_end = 0x86000000;
  CBlkPool *bp = 0x86800000;
  BlkPoolInit(bp, 0x2000);
  sys_code_bp = bp;
  CHeapCtrl *ah = HeapCtrlInit(NULL, NULL, bp);
  adam->code_heap = ah;
  adam->data_heap = ah;
  MemSet(SYS_FIXED_AREA, 0, 8192);
  TaskInit(adam, 0);
  CCPU *gs = 0x86A00000;
  MemSet(gs, 0, sizeof(CCPU));
  gs->seth_task = adam;
  adam->gs = gs;
  Gs = gs;
  RVKernelInit();
  CInit;
  K4Front(K4_LINE, TRUE);
  Print("K4rv64: fails=%X\n", k4_fails);
  return 0x4B34;
}
