// The board timer on a PC: the TSC, calibrated against the PIT. The board-timer functions
// Drv/RVTimer.HC provides on RISC-V, as Drv/Arm64GenTimer.HC does on AArch64.
//
// GetTSC: a monotonic tick count in units of CONFIG_TIMEBASE_FREQ (the RVTimer.HC contract). Here
// it is rdtsc, edx:eax joined. raw-bytes-check holds the bytes to `x86_64-elf-as`.
asm {
	GetTSC::
	ISA x86-64;
	rdtsc
	shl rdx, 32
	or rax, rdx
	ret
}
// X86TscCalibrate: count TSC ticks across a PIT channel-2 one-shot of X86_PIT_CAL_TICKS (50 ms at
// the PIT's fixed 1193182 Hz), store the rate in x86_tsc_freq (= CONFIG_TIMEBASE_FREQ, see
// Drv/X86PcConf.HH) and return it. Channel 2 is the one whose output a program can READ (port
// 0x61 bit 5) without an interrupt, which is why TempleOS and Linux calibrate on it too.
//
// The rate is the MINIMUM of X86_TSC_CAL_RUNS one-shots. A one-shot measures LONG when the CPU (a
// virtual one, routinely) is taken away between t0 and the count's start or between terminal
// count and t1: on QEMU TCG, often 1.3x-5x, sometimes most of a run of five (a median read 2.18
// GHz for a 1.0 GHz TSC). It used to measure SHORT too, once 16x (61 MHz), because t0 was read
// after the count had already started; t0 now comes first, so every error is an over-count and
// the floor is the measurement. The window is 50 ms (the 16-bit count's limit is 54.9), not 10:
// a host that takes the CPU away in slices near the window's length once over-counted all eight
// 10 ms samples of one calibration by 12%.
#define X86_PIT_HZ         1193182
#define X86_PIT_CAL_TICKS  59659
#define X86_TSC_CAL_RUNS   4
I64 X86TscOneShot()
{
  //TSC ticks across one channel-2 one-shot of X86_PIT_CAL_TICKS. The gate is raised FIRST and
  //t0 read BEFORE the high byte, the write that starts the count: whatever delays the CPU after
  //t0 (until the count starts, or after terminal count) can only make the sample LONG.
  I64 v, t0, t1;
  v = PortInU8(0x61) & ~0x02;
  PortOutU8(0x61, v | 0x01);
  // channel 2, lobyte/hibyte, mode 0 (interrupt on terminal count), binary
  PortOutU8(0x43, 0xB0);
  PortOutU8(0x42, X86_PIT_CAL_TICKS & 0xFF);
  t0 = GetTSC;
  PortOutU8(0x42, X86_PIT_CAL_TICKS >> 8);
  while (!(PortInU8(0x61) & 0x20))
    ;
  t1 = GetTSC;
  return t1 - t0;
}

I64 X86TscCalibrate()
{
  I64 i, t, best = 0;
  for (i = 0; i < X86_TSC_CAL_RUNS; i++) {
    t = X86TscOneShot;
    if (!best || t < best)
      best = t;
  }
  x86_tsc_freq = best * X86_PIT_HZ / X86_PIT_CAL_TICKS;
  return x86_tsc_freq;
}
