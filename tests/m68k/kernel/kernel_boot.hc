// K2 on m68k: the kernel boots on QEMU `-M virt -cpu m68040` and HolyC drives the Goldfish TTY.
// The harness boot (tests/m68k/harness/exec_m68k.S) installs its vector table, sets the FPU's
// rounding precision and calls main(); the checks are the ISA-neutral tests/kernel/k2_body.hc,
// over this arm's hooks in kernel_up.hc.
#include "kernel_up.hc"
#include "/tests/kernel/k2_body.hc"
