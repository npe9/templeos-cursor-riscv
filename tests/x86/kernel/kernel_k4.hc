// K4 on x86-64: the ISA-NEUTRAL tests/kernel/k4_body.hc over this arm's hooks. The big stack
// is entered through X86CallOnStack (Kernel/Arch/x86_64/ArchTask.HC).
#include "kernel_up.hc"
#define K4_ARCH "x86-64"
U0 KCallOnStack(I64 top, U0 (*fn)(I64), I64 arg)
{
  X86CallOnStack(top, fn, arg);
}
#include "/tests/kernel/k4_body.hc"
