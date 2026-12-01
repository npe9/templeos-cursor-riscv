// K5 on the 68040: the ISA-NEUTRAL tests/kernel/k5_body.hc over the m68k guest back end
// (Compiler/BackStk_m68k.HC under the neutral Compiler/BackStk.HC).
#include "kernel_up.hc"
#define K5_ARCH "m68k"
#define CMP_ARCH_DIR "m68k"
U0 KCallOnStack(I64 top, U0 (*fn)(I64), I64 arg)
{
  M68kCallOnStack(top, fn, arg);
}
#include "/Compiler/StkRegs.HH"
#include "/Compiler/CompilerFront.PRJ"
#include "/Compiler/BackStk_m68k.HC"
#include "/Compiler/BackStk.HC"
#include "/Kernel/Arch/m68k/ArchAsmDoc.HC"
#include "/tests/kernel/k5_body.hc"
