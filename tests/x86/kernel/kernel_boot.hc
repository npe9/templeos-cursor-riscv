// K2 on x86-64: the kernel boots on QEMU `-M q35` and HolyC drives COM1. The harness boot
// (tests/x86/harness/exec_x86_64.S) enters long mode, installs its IDT and calls main(); the checks
// are the ISA-neutral tests/kernel/k2_body.hc, over this arm's hooks in kernel_up.hc.
#include "kernel_up.hc"
#include "/tests/kernel/k2_body.hc"
