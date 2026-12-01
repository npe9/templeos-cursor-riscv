// NEGATIVE CONTROL for m68k-kernel-smoke: the same K2 unit, with the Goldfish TTY driver writing
// its characters to BYTES_READY (+0x04), a read-only register, instead of PUT_CHAR. HolyC's
// console is dead, but the harness still prints its ORACLE line from assembly. So the smoke must
// go red ONLY because the HolyC banner is missing, which proves it reads the kernel's output and
// not the harness's.
#define GOLDFISH_TTY_PUT 0x04
#include "kernel_boot.hc"
