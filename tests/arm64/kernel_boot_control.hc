// NEGATIVE CONTROL for arm64-kernel-smoke: the same K2 unit, with the PL011 driver writing to
// RSR/ECR (+0x04), which transmits nothing, instead of DR. HolyC's console is dead, but the
// harness still prints its ORACLE line from assembly. So the smoke must go red ONLY because
// the HolyC banner is missing, which proves it reads the kernel's output and not the harness's.
#define PL011_DR 0x04
#include "kernel_boot.hc"
