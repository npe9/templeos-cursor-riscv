// K2 on AArch64: the kernel boots on QEMU `-M virt` and HolyC drives the PL011. The harness boot
// (tests/arm64/harness/exec_arm64.S) turns the MMU on and calls main(); the checks are the
// ISA-neutral tests/kernel/k2_body.hc, over this arm's hooks in kernel_up.hc.
#include "kernel_up.hc"
#include "/tests/kernel/k2_body.hc"
