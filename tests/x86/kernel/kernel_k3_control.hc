// NEGATIVE CONTROL for x86-kernel-smoke K3: the same unit, with the first fault NOT armed.
// It must reach X86TrapPanic through the image's own IDT and print KTRAP vec=6 (the exec
// harness's IDT would print "TRAP" instead), and main must never return.
#define K3_CTRL_NO_ARM 1
#include "kernel_k3.hc"
