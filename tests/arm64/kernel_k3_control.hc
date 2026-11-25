// NEGATIVE CONTROL for arm64-kernel-smoke K3: the same unit, with the first fault NOT armed.
// It must reach ArmTrapPanic through the image's own vector and print KTRAP vec=4 (the exec
// harness's vector would print "TRAP" instead), and main must never return.
#define K3_CTRL_NO_ARM 1
#include "kernel_k3.hc"
