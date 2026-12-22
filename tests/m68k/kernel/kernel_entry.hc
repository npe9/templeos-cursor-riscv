// The host-built twin of a guest-written m68k kernel: the same KernelEntry (Kernel/Arch/m68k/ArchBoot.HC),
// compiled by the host. tests/scripts/m68k_guest_boot.sh boots both and compares their lines.
#include "kernel_up.hc"
I64 main()
{
  return KernelEntry;
}
