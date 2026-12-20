// RedSea on the m68k disk: the ISA-neutral tests/kernel/files_body.hc over DskVirtioMmio2.HC.
#include "kernel_up.hc"
#include "/tests/kernel/files_body.hc"
I64 main()
{
  KUp;
  RVMountVirtioDisk('A');
  return FilesRun;
}
