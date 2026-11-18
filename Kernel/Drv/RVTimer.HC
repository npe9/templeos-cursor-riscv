// CLINT machine timer — include Kconfig-selected implementation.
#include "RVTimerSelected.HH"
// GetTSC: a monotonic tick count, replacing x86 RDTSC; FileSysRedSea unique_id and Mouse/Keyboard
// timing read it. It is a BOARD function, not an ISA one, so it lives here over the selected
// driver's RVClintMtime: CLINT mtime, the Ibex timer's hi/lo/hi pair, or the Xps Timer0.
//
// Not `rdtime`: SiFive U cores do not implement the time CSR (it traps; firmware emulates it for
// S-mode, and this kernel is M-mode with its own mtvec), and a board with no CLINT has nothing
// behind the CSR either. The unit is CONFIG_TIMEBASE_FREQ and the origin is board reset.
//
// OPEN: the Xps Timer0 is 32 bits, so on amd_microblaze_v (100 MHz) GetTSC wraps every ~43 s and
// a `GetTSC > stamp + delta` wait that spans the wrap ends early or never. The Stub driver returns
// 0; no matrix board selects it. kernel_plat_demo.hc checks GetTSC advances on every matrix board.
I64 GetTSC()
{
  return RVClintMtime();
}
