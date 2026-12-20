// NEGATIVE CONTROL for the m68k AOT check: the run-time helpers' addresses in the compiling image
// are put in the module, with no import. Every answer on the guest is still right, because the
// same image Loads it; only the host, reading the file, sees the imports missing.
#define BS_CTRL_AOT_RT 1
#include "kernel_aot.hc"
