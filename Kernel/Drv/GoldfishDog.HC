// A one-shot watchdog on m68k `-M virt`: the Goldfish RTC's alarm (Drv/GoldfishRtc.HC has its
// clock), through Goldfish PIC 6, which interrupts at level 6 (autovector 30). DogOn(ms) arms it
// and DogOff() disarms it: the same two names as Drv/Arm64GicDog.HC and Drv/X86HpetDog.HC. Nothing
// else in the kernel takes interrupts, so the mask is lowered only between the two calls.
// The interrupt lands in M68kTrapEntry (Arch/m68k/ArchTrap.HC), which recovers it like a fault.
// It leaves the mask at 6, so the still-raised line cannot fire again before DogOff.
// LIMIT: code that raises its own mask to 6 or 7 is out of reach.
#define GF_RTC_ALARM_LOW  (0x08 / 4)
#define GF_RTC_ALARM_HIGH (0x0C / 4)
#define GF_RTC_IRQ_ENABLE (0x10 / 4)
#define GF_RTC_CLEAR_ALARM (0x14 / 4)
#define GF_RTC_CLEAR_IRQ  (0x1C / 4)
#define GF_PIC_DISABLE    (0x0C / 4)
#define GF_PIC_ENABLE     (0x10 / 4)
asm {
	M68kIplDog::
	ISA m68k;
	move.w #0x2500,%sr
	rts
}

asm {
	M68kIplMask::
	ISA m68k;
	move.w #0x2700,%sr
	rts
}
_extern M68kIplDog U0 M68kIplDog();
_extern M68kIplMask U0 M68kIplMask();
I64 DogOn(I64 ms)
{
  //Interrupt in ms milliseconds unless DogOff comes first. Returns 1: this board has the timer.
  U32 *rtc = CONFIG_RTC_BASE;
  U32 *pic = CONFIG_RTC_PIC_BASE;
  I64 t = GetTSC + ms * (CONFIG_TIMEBASE_FREQ / 1000);
  rtc[GF_RTC_CLEAR_IRQ] = 1;
  rtc[GF_RTC_IRQ_ENABLE] = 1;
  rtc[GF_RTC_ALARM_HIGH] = t >> 32;
  rtc[GF_RTC_ALARM_LOW] = t;
  // the low half arms it, so it goes last
  pic[GF_PIC_ENABLE] = 1;
  M68kIplDog;
  return 1;
}

U0 DogOff()
{
  U32 *rtc = CONFIG_RTC_BASE;
  U32 *pic = CONFIG_RTC_PIC_BASE;
  M68kIplMask;
  rtc[GF_RTC_CLEAR_ALARM] = 1;
  rtc[GF_RTC_IRQ_ENABLE] = 0;
  rtc[GF_RTC_CLEAR_IRQ] = 1;
  pic[GF_PIC_DISABLE] = 1;
}
