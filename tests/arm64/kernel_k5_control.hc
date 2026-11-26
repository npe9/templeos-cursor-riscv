// The K5 control: the same unit, with every emitted code buffer overwritten by brk #0 before it
// runs (BS_CTRL_TRAP_FILL). The first Call must take a synchronous exception through the image's own vector, so the
// verdict is exactly "KTRAP vec=4": the answers come from executing what the back end emitted.
#define BS_CTRL_TRAP_FILL 1
#include "kernel_k5.hc"
