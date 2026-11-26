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
// X86TscCalibrate: count TSC ticks across a PIT channel-2 one-shot of X86_PIT_CAL_TICKS (10 ms at
// the PIT's fixed 1193182 Hz), store the rate in x86_tsc_freq (= CONFIG_TIMEBASE_FREQ, see
// Drv/X86PcConf.HH) and return it. Channel 2 is the one whose output a program can READ (port
// 0x61 bit 5) without an interrupt, which is why TempleOS and Linux calibrate on it too.
#define X86_PIT_HZ         1193182
#define X86_PIT_CAL_TICKS  11932
I64 X86TscCalibrate()
{
  I64 v, t0, t1;
  v = PortInU8(0x61) & ~0x02;
  PortOutU8(0x61, v | 0x01);
  // channel 2, lobyte/hibyte, mode 0 (interrupt on terminal count), binary
  PortOutU8(0x43, 0xB0);
  PortOutU8(0x42, X86_PIT_CAL_TICKS & 0xFF);
  PortOutU8(0x42, X86_PIT_CAL_TICKS >> 8);
  // A rising edge on the gate (re)starts mode 0.
  PortOutU8(0x61, v & ~0x01);
  PortOutU8(0x61, v | 0x01);
  t0 = GetTSC;
  while (!(PortInU8(0x61) & 0x20))
    ;
  t1 = GetTSC;
  x86_tsc_freq = (t1 - t0) * X86_PIT_HZ / X86_PIT_CAL_TICKS;
  return x86_tsc_freq;
}
