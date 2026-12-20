// NEGATIVE CONTROL for the m68k AOT check: a store to a module's global uses the module offset as
// an absolute address. The module still compiles and loads; its global, read here, must be wrong.
#define BS_CTRL_AOT_ABS 1
#include "kernel_aot.hc"
