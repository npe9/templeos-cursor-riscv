// K5 on x86-64: the ISA-NEUTRAL tests/kernel/k5_body.hc over the x86-64 guest back end
// (Compiler/BackStk_x86_64.HC under the neutral Compiler/BackStk.HC).
#include "kernel_up.hc"
#define K5_ARCH "x86-64"
#define CMP_ARCH_DIR "x86_64"
U0 KCallOnStack(I64 top, U0 (*fn)(I64), I64 arg)
{
  X86CallOnStack(top, fn, arg);
}
#include "/Compiler/StkRegs.HH"
#include "/Compiler/CompilerFront.PRJ"
#include "/Compiler/BackStk_x86_64.HC"
#include "/Compiler/BackStk.HC"
#include "/Kernel/Arch/x86_64/ArchAsmDoc.HC"
#include "/tests/kernel/k5_body.hc"
