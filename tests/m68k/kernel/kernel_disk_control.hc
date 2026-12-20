// NEGATIVE CONTROL for the m68k disk check: the request header's sector number goes out in the
// CPU's byte order. Sector 0 is the same either way, so the first failure must be sector 1, refused
// by the device (status 1), and the image must come back unchanged.
#define VIOB_CPU_ORDER_SECTOR 1
#include "kernel_disk.hc"
