// The K5 control: the same unit, with every emitted code buffer overwritten by ud2 before it
// runs (BS_CTRL_TRAP_FILL). The first Call must raise #UD through the image's own IDT, so the
// verdict is exactly "KTRAP vec=6": the answers come from executing what the back end emitted.
#define BS_CTRL_TRAP_FILL 1
#include "kernel_k5.hc"
