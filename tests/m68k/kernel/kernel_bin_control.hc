// NEGATIVE CONTROL for the m68k .BIN check: the header's integers in the CPU's byte order. Load must
// refuse the module, and the host must find the header's bytes wrong.
#define BIN_CPU_ORDER 1
#include "kernel_bin.hc"
