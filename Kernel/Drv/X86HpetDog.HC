// A one-shot watchdog on a PC: HPET timer 0 through the I/O APIC, delivered as an NMI, because the
// kernel runs with IF = 0 and only an NMI ends a `hlt` then. DogOn(ms) arms it and DogOff() disarms
// it: the same two names as Drv/GoldfishDog.HC and Drv/Arm64GicDog.HC. The NMI lands in
// X86TrapEntry (Arch/x86_64/ArchTrap.HC), which recovers it like a fault, through iretq: until an
// iretq the CPU holds back the next NMI.
//
// The boot maps the low 1 GiB only. DogOn adds the one 2 MiB page both devices are in, uncached.
#define X86_IOAPIC_BASE 0xFEC00000
#define X86_HPET_BASE   0xFED00000
#define X86_DEV_PDE     0xFEC0009B
// present, writable, write-through, cache-disabled, 2 MiB
#define HPET_CONFIG     (0x10 / 8)
#define HPET_COUNTER    (0xF0 / 8)
#define HPET_T0_CONFIG  (0x100 / 8)
#define HPET_T0_COMPARE (0x108 / 8)
#define IOAPIC_WINDOW   (0x10 / 4)
#define IOAPIC_VERSION  1
#define IOAPIC_REDIR    0x10
#define IOAPIC_NMI      0x400
#define IOAPIC_MASKED   0x10000
asm {
	X86GetCr3::
	ISA x86-64;
	mov rax, cr3
	ret
}
_extern X86GetCr3 I64 X86GetCr3();
I64 x86_dog_pin = -1;
// the I/O APIC input HPET timer 0 is routed to: -1 not looked for yet, -2 there is none
U0 X86DogMap()
{
  I64 *t = X86GetCr3 & ~0xFFF;
  I64 *pd;
  I64 i;
  t = t[0] & 0xFFFFFFFFFF000;
  // the page directory pointers of the low 512 GiB; entry 3 is 3..4 GiB
  if (!(t[3] & 1)) {
    pd = MAlloc(8192);
    pd = (pd(I64) + 4095) & ~4095;
    for (i = 0; i < 512; i++)
      pd[i] = 0;
    t[3] = pd(I64) | 3;
  }
  if (t[3] & 0x80)
    return;
  // a 1 GiB page: mapped already
  pd = t[3] & 0xFFFFFFFFFF000;
  i = (X86_IOAPIC_BASE >> 21) & 511;
  if (!(pd[i] & 1))
    pd[i] = X86_DEV_PDE;
}

U0 X86IoApicSet(I64 r, I64 v)
{
  U32 *io = X86_IOAPIC_BASE;
  io[0] = r;
  io[IOAPIC_WINDOW] = v;
}

U0 X86DogFind()
{
  //Choose the highest I/O APIC input timer 0 can drive: the low ones are the ISA devices'.
  I64 *h = X86_HPET_BASE;
  U32 *io = X86_IOAPIC_BASE;
  I64 can, top;
  X86DogMap;
  x86_dog_pin = -2;
  if (!(h[0] & 0xFFFFFFFF) || (h[0] & 0xFFFFFFFF) == 0xFFFFFFFF)
    return;
  io[0] = IOAPIC_VERSION;
  top = (io[IOAPIC_WINDOW] >> 16) & 0xFF;
  can = (h[HPET_T0_CONFIG] >> 32) & 0xFFFFFFFF;
  if (top > 31)
    top = 31;
  while (top >= 0) {
    if ((can >> top) & 1) {
      x86_dog_pin = top;
      return;
    }
    top--;
  }
}

I64 DogOn(I64 ms)
{
  //NMI in ms milliseconds unless DogOff comes first. Returns 0 if this PC has no usable HPET.
  I64 *h = X86_HPET_BASE;
  if (x86_dog_pin == -1)
    X86DogFind;
  if (x86_dog_pin < 0)
    return 0;
  X86IoApicSet(IOAPIC_REDIR + 2 * x86_dog_pin, IOAPIC_MASKED);
  X86IoApicSet(IOAPIC_REDIR + 2 * x86_dog_pin + 1, 0);
  h[HPET_CONFIG] = 0;
  h[HPET_T0_CONFIG] = (x86_dog_pin << 9) | 4;
  // edge triggered, one-shot, interrupt enabled
  h[HPET_COUNTER] = 0;
  h[HPET_T0_COMPARE] = ms * 1000000000000 / ((h[0] >> 32) & 0xFFFFFFFF);
  // the capability register's high half is the tick length in femtoseconds
  X86IoApicSet(IOAPIC_REDIR + 2 * x86_dog_pin, IOAPIC_NMI);
  h[HPET_CONFIG] = 1;
  return 1;
}

U0 DogOff()
{
  I64 *h = X86_HPET_BASE;
  if (x86_dog_pin < 0)
    return;
  X86IoApicSet(IOAPIC_REDIR + 2 * x86_dog_pin, IOAPIC_MASKED);
  h[HPET_CONFIG] = 0;
}
