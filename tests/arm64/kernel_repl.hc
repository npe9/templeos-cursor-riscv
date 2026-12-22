// The HolyC prompt on arm64 (K5 of docs/SELF_HOST_PER_ISA.md 5.3): the guest compiler (front end,
// Compiler/BackStk.HC over Compiler/BackStk_arm64.HC) behind a UART line loop
// (Compiler/StkRepl.HC), with the kernel functions of Compiler/StkPubs.HC callable. Each line is
// compiled to arm64 machine code and run; a fault in a line returns to the prompt.
// Boot it with: make arm64-repl. Gate: the repl check in tests/scripts/run_kernel_smoke.sh.
#include "kernel_up.hc"
#define CMP_ARCH_DIR "arm64"
#include "/Compiler/StkRegs.HH"
#include "/Compiler/CompilerFront.PRJ"
#include "/Compiler/BackStk_arm64.HC"
#include "/Compiler/BackStk.HC"
#include "/Compiler/StkPubs.HC"
#include "/Compiler/StkAsmStep.HC"
#include "/Compiler/StkAsmDoc.HC"
#include "/Compiler/StkAsmRepl.HC"
#include "/Compiler/StkRepl.HC"
#define REPL_STACK 0x100000
I64 main()
{
  U8 *stk;
  KUp;
  RVTrapInit;
  stk = MAlloc(REPL_STACK);
  ArmCallOnStack ((stk(I64) + REPL_STACK) & ~15, &BSReplMain, 0);
  return 0;
}
