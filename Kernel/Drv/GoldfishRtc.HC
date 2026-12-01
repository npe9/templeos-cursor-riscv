// The board timer on m68k `-M virt`: the Goldfish RTC at CONFIG_RTC_BASE, the board-timer
// functions Drv/RVTimer.HC provides on RISC-V, as Drv/Arm64GenTimer.HC does on AArch64.
//
// GetTSC: a monotonic tick count in units of CONFIG_TIMEBASE_FREQ (the RVTimer.HC contract). Here
// it is the RTC's nanoseconds since the Unix epoch. Reading TIME_LOW (+0x00) latches TIME_HIGH
// (+0x04), so the low word is read FIRST; the other order can pair a stale high word with a low
// word that has just wrapped.
#define GOLDFISH_RTC_TIME_LOW  0x00
#define GOLDFISH_RTC_TIME_HIGH 0x04
I64 GetTSC()
{
  U32 *rtc = CONFIG_RTC_BASE;
  I64 lo = rtc[GOLDFISH_RTC_TIME_LOW / 4];
  I64 hi = rtc[GOLDFISH_RTC_TIME_HIGH / 4];
  return hi << 32 | lo;
}
