// K4 on AArch64: the ISA-NEUTRAL tests/kernel/k4_body.hc over this arm's hooks. The big stack
// is entered through ArmCallOnStack (Kernel/Arch/arm64/ArchTask.HC).
#include "kernel_up.hc"
#define K4_ARCH "AArch64"
U0 KCallOnStack(I64 top, U0 (*fn)(I64), I64 arg)
{
  ArmCallOnStack(top, fn, arg);
}
#include "/tests/kernel/k4_body.hc"
