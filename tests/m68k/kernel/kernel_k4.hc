// K4 on the 68040: the ISA-NEUTRAL tests/kernel/k4_body.hc over this arm's hooks. The big stack
// is entered through M68kCallOnStack (Kernel/Arch/m68k/ArchTask.HC).
#include "kernel_up.hc"
#define K4_ARCH "m68k"
U0 KCallOnStack(I64 top, U0 (*fn)(I64), I64 arg)
{
  M68kCallOnStack(top, fn, arg);
}
#include "/tests/kernel/k4_body.hc"
