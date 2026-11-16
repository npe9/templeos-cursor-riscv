// The nine port/MMIO accessors as portable HolyC, on all five arms: InU8/InU16/InU32,
// OutU8/OutU16/OutU32 and the repeaters RepInU16/RepInU32/RepOutU32 (docs/MULTIARCH.md 3bb).
//
// THE SHAPE OF THIS FIXTURE IS THE POINT. These nine were asm{} blocks holding ONE dispatch,
// `bltu a0, 1<<16, skip`, because RISC-V has no port space: above the threshold the argument is
// an MMIO address and the block did a real load or store, below it the argument is a legacy x86
// port number and the block did NOTHING. So the two halves are gated differently here:
//
//   * THE MEMORY HALF (0x1..0x2000) is identical on all five arms, because a load and a store
//     at a named width is something every ISA has. It is the pure-conversion half, and
//     tests/exec/cases/e_native_port.hc pins rv64's whole answer at 0x3FFFF against the
//     ASSEMBLY, recorded before any of it moved.
//   * THE PORT HALF (0x4000..0x200000) is FOUR PAIRS, and the pairing is what makes it a test.
//     Four arms have no port space and answer zero, exactly as the assembly did; x86-64 emits a
//     real `in`/`out` and round-trips the value. A lone "did the read come back zero" bit would
//     also be set by a backend that emitted NOTHING AT ALL, so each pair has a bit for the zero
//     and a bit for the round trip, and EXACTLY ONE of the two can be set on any arm.
//     tests/exec_oracle_differs.tsv carries x86-64's answer, so both directions are claims.
//
// EVERY BYTE WRITTEN IN A WIDTH ROW IS THE SAME BYTE. OutU32 writes 0x55555555, so InU8 must
// see 0x55 and InU16 0x5555 whatever the byte order -- otherwise the row would be an endian
// claim and m68k, the one big-endian arm here, would need a differs entry to say the same thing.
//
// Expected: 0x157FFF on the four arms with no port space, 0x2ABFFF on x86-64.
#include "/Kernel/KUtilsPortable"

#define P_SCR 0x3FF             /* 8250 scratch: the one byte of real, writable port state */
#define P_MSR 0x3FE             /* modem status, read-only; a U16 write here lands in SCR */
#define P_CFADD 0xCF8           /* PCI config address: 32 bits, round-trips under QEMU */

U8 g_buf[48];
U8 g_pad[8];
U8 g_sink[32];
I64 g_sentinel;

I64 main()
{
  I64 r = 0;
  I64 i;
  I64 same;
  I64 v;

  /* 0x1 — the PREMISE every memory row below rests on: a global sits ABOVE the threshold, so
   * its address takes the memory branch. If it did not, those rows would measure the port
   * branch instead and still look like passes. m68k links lowest of the five, at 0x00010000. */
  if ((U64)(&g_buf[0]) >= 1 << 16)
    r |= 0x1;

  /* ── the memory half: identical on all five arms ─────────────────────────────────────── */
  OutU8(&g_buf[4], 0xA5);
  if (InU8(&g_buf[4]) == 0xA5)
    r |= 0x2;
  OutU16(&g_buf[8], 0xBEEF);
  if (InU16(&g_buf[8]) == 0xBEEF)
    r |= 0x4;
  OutU32(&g_buf[12], 0xDEADBEEF);
  if (InU32(&g_buf[12]) == 0xDEADBEEF)
    r |= 0x8;

  OutU32(&g_buf[16], 0x55555555);
  if (InU8(&g_buf[16]) == 0x55)
    r |= 0x10;
  if (InU16(&g_buf[16]) == 0x5555)
    r |= 0x20;

  /* 0x40/0x80 — the width each accessor WRITES, observed on the neighbours that were set
   * first, so a too-wide store is caught by the byte it destroyed. */
  g_buf[23] = 0x11;
  g_buf[25] = 0x22;
  OutU8(&g_buf[24], 0x99);
  if (g_buf[23] == 0x11 && g_buf[24] == 0x99 && g_buf[25] == 0x22)
    r |= 0x40;
  g_buf[27] = 0x33;
  g_buf[30] = 0x44;
  OutU16(&g_buf[28], 0x7788);
  if (g_buf[27] == 0x33 && g_buf[30] == 0x44 && InU16(&g_buf[28]) == 0x7788)
    r |= 0x80;

  /* 0x100/0x200/0x400 — the repeaters, above the threshold. The PORT is the THIRD argument and
   * does not advance; only buf does, by the element width. */
  i = 0;
  while (i < 32) {
    g_buf[i] = 0;
    g_sink[i] = 0;
    i = i + 1;
  }
  OutU16(&g_sink[0], 0x1234);
  RepInU16(&g_buf[0], 3, &g_sink[0]);
  if (InU16(&g_buf[0]) == 0x1234 && InU16(&g_buf[2]) == 0x1234 &&
      InU16(&g_buf[4]) == 0x1234 && InU16(&g_buf[6]) == 0)
    r |= 0x100;

  OutU32(&g_sink[8], 0x89ABCDEF);
  RepInU32(&g_buf[8], 2, &g_sink[8]);
  if (InU32(&g_buf[8]) == 0x89ABCDEF && InU32(&g_buf[12]) == 0x89ABCDEF &&
      InU32(&g_buf[16]) == 0)
    r |= 0x200;

  /* RepOutU32 the other way: buf advances, the destination does NOT, so the LAST element is
   * what remains there. That asymmetry is the whole shape of a repeater. */
  OutU32(&g_buf[20], 0x01010101);
  OutU32(&g_buf[24], 0x02020202);
  RepOutU32(&g_buf[20], 2, &g_sink[20]);
  if (InU32(&g_sink[20]) == 0x02020202)
    r |= 0x400;

  /* 0x800 — a count of ZERO copies nothing, on both branches, because the assembly tested the
   * count before the first element. */
  OutU32(&g_sink[24], 0x77777777);
  RepInU32(&g_sink[24], 0, &g_buf[8]);
  if (InU32(&g_sink[24]) == 0x77777777)
    r |= 0x800;

  /* ── the port half. SCR is the one byte of an 8250 that holds what you put in it, and on
   * the four arms with no port space every write below goes nowhere at all. SCR is planted
   * HERE because row 0x1000 compares against a pre-fill: if x86-64 read an SCR the firmware
   * happened to leave at 0xFF, that row's no-op detector would fire on a working backend. ── */
  OutU8(P_SCR, 0x5A);
  /* 0x1000 — SHARED, and the only row that spans both kinds of arm: a repeater below the
   * threshold fills every element with the SAME value. Zero on four arms (the assembly's
   * zero-fill); the same real port read on x86-64. What the value IS belongs to the pairs. */
  OutU32(&g_buf[32], 0xFFFFFFFF);
  OutU32(&g_buf[36], 0xFFFFFFFF);
  RepInU16(&g_buf[32], 4, P_MSR);
  v = InU16(&g_buf[32]);
  same = 0;
  i = 0;
  while (i < 4) {
    if (InU16(&g_buf[32 + i * 2]) == v)
      same = same + 1;
    i = i + 1;
  }
  if (same == 4 && v != 0xFFFF)
    r |= 0x1000;                /* != the PRE-FILL, or a repeater that stores nothing passes */

  /* 0x2000 — SHARED: a port write reaches no MEMORY on any arm. On x86-64 it reaches a port,
   * which is not memory; the sentinel and its neighbour say the store did not land in RAM. */
  g_sentinel = 0x5A5A;
  g_pad[0] = 0x66;
  OutU8(P_SCR, 0xFF);
  if (g_sentinel == 0x5A5A && g_pad[0] == 0x66)
    r |= 0x2000;

  /* ── PAIR 1 (0x4000 / 0x8000): the U8 port round trip. The write is HERE, after the row
   * above clobbered SCR, so this pair cannot be reading a value some earlier row left. ─── */
  OutU8(P_SCR, 0x5A);
  if (InU8(P_SCR) == 0)
    r |= 0x4000;                /* no port space: the read answers zero, as the asm did */
  if (InU8(P_SCR) == 0x5A)
    r |= 0x8000;                /* x86-64: a real `in` sees what the real `out` wrote */

  /* ── PAIR 2 (0x10000 / 0x20000): the U16 port write. MSR is read-only, so a 16-bit write
   * at 0x3FE puts its HIGH byte into SCR at 0x3FF and the low byte nowhere. ─────────────── */
  OutU16(P_MSR, 0x77AA);
  if (InU8(P_SCR) == 0)
    r |= 0x10000;
  if (InU8(P_SCR) == 0x77)
    r |= 0x20000;

  /* ── PAIR 3 (0x40000 / 0x80000): the repeater's low branch, whose value row 0x1000 above
   * deliberately left open. SCR gets 0x33, so every U16 read at MSR has 0x33 on top. ──── */
  OutU8(P_SCR, 0x33);
  OutU16(&g_buf[40], 0xFFFF);   /* pre-fill: BSS is already zero, so the zero bit below would
                                 * hold for a repeater that never stored anything */
  OutU16(&g_buf[42], 0xFFFF);
  RepInU16(&g_buf[40], 2, P_MSR);
  if ((InU16(&g_buf[40]) >> 8) == 0 && (InU16(&g_buf[42]) >> 8) == 0)
    r |= 0x40000;
  if ((InU16(&g_buf[40]) >> 8) == 0x33 && (InU16(&g_buf[42]) >> 8) == 0x33)
    r |= 0x80000;

  /* ── PAIR 4 (0x100000 / 0x200000): RepInU32's low branch, which no row above reaches --
   * RepInU16 and RepOutU32 each had one, and this one was missing. 0xCF8 is the PCI config
   * ADDRESS register: 32 bits wide and the one low port that round-trips a full word. ──── */
  OutU32(P_CFADD, 0x8ABCDE54);
  OutU32(&g_buf[44], 0xFFFFFFFF);
  RepInU32(&g_buf[44], 1, P_CFADD);
  if (InU32(&g_buf[44]) == 0)
    r |= 0x100000;
  if (InU32(&g_buf[44]) == 0x8ABCDE54)
    r |= 0x200000;

  return r;
}
