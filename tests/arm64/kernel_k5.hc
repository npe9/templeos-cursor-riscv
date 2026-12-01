// K5 on arm64: the ISA-NEUTRAL tests/kernel/k5_body.hc over the arm64 guest back end
// (Compiler/BackStk_arm64.HC under the neutral Compiler/BackStk.HC).
#include "kernel_up.hc"
#define K5_ARCH "arm64"
#define CMP_ARCH_DIR "arm64"
U0 KCallOnStack(I64 top, U0 (*fn)(I64), I64 arg)
{
  ArmCallOnStack(top, fn, arg);
}
#include "/Compiler/StkRegs.HH"
#include "/Compiler/CompilerFront.PRJ"
#include "/Compiler/BackStk_arm64.HC"
#include "/Compiler/BackStk.HC"
#include "/Kernel/Arch/arm64/ArchAsmDoc.HC"
#include "/tests/kernel/k5_body.hc"
