// NEGATIVE CONTROL for the x86-64 kernel smoke: the same K2 unit with the 16550 driver writing its
// bytes to the scratch register (+7), which transmits nothing, instead of THR. HolyC's console is
// dead, but the harness still prints its ORACLE line from assembly, so the smoke must go red ONLY
// for the missing banner.
#define UART16550_THR 7
#include "kernel_boot.hc"
