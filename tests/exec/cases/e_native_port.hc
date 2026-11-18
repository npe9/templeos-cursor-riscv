// The kernel's port/MMIO accessors: InU8/InU16/InU32, OutU8/OutU16/OutU32 and the three
// repeaters RepInU16/RepInU32/RepOutU32.
//
// These were nine asm{} blocks in Kernel/Arch/riscv/ArchUtils.HC. Every one of them opens the same
// dispatch -- `li t0,1; slli t0,t0,16; bltu a0,t0,<skip>` -- because RISC-V has no port space:
// below 1<<16 the argument is a legacy x86 port number and the block does nothing (reads
// answer 0, writes are dropped, RepIn* zero-fill), while above it the argument is an MMIO
// address and the block does a real load or store. 326 call sites in this tree pass an MMIO
// address through these names and 126 pass a low port, which is why the threshold has to stay
// in source (docs/MULTIARCH.md 3ay).
//
// WHAT THIS CASE IS FOR that tests/x86/exec/x_portgroup.hc is not: it runs against the kernel's
// own closure, so it says the bodies bind for the real declarations in Kernel/KernelB.HH --
// `U8 InU8(I64 port)`, and `U0 RepInU16(U8 *buf, I64 cnt, I64 port)` whose buf is a U8 POINTER
// even for 16- and 32-bit elements -- and not only for a fixture's copy of their shape.
//
// IT IS ALSO THE BEFORE/AFTER MEASUREMENT. This hex was recorded against the ASSEMBLY, with
// every block still in Arch/riscv/ArchUtils.HC, and the conversion must reproduce it exactly on rv64. That
// is what makes the memory half a PURE CONVERSION. The low branch is deliberately NOT pure: it
// routes through the six `_intern IC_PORT_*` intrinsics, which answer zero on the four arms
// with no port space -- the same as the assembly -- and do REAL port I/O on x86-64, which is
// the capability the exercise exists to add. Here, on rv64, that difference is invisible.
//
// EVERY BYTE WRITTEN IS THE SAME BYTE, which is how the width rows avoid being endian claims:
// OutU32 writes 0x55555555, so InU8 must see 0x55, InU16 0x5555 and InU32 0x55555555 whatever
// the byte order. A cross-width row with distinguishable bytes would need an m68k entry in
// tests/exec_oracle_differs.tsv to say the same thing.
//
// Expected: 0x3FFFF
#include "/Kernel/Kernel_RV.PRJ"
U8 g_pad0[8];
U8 g_buf[32];
U8 g_pad1[8];
U8 g_sink[32];
I64 g_sentinel;
#define LOW_PORT 0x3FF          /* below 1<<16: a legacy port, no device on any board here */
#define LOW_PORT2 0x3FE
I64 main()
{
  I64 r = 0;
  I64 i;
  I64 same;
  /* 0x20000 FIRST, because every memory row below depends on it: a global must sit ABOVE the
   * threshold, or its address goes down the PORT branch and the row measures nothing. Every
   * exec harness links above 1<<16 (m68k lowest, at exactly 0x00010000 with the blob at
   * 0x80000), but it is a premise of the fixture and so it gets a row. */
  if ((U64)(&g_buf[0]) >= 1 << 16)
    r |= 0x20000;
  /* ── the MEMORY branch: a real load and store at the width named ─────────────────────── */
  OutU8(&g_buf[4], 0xA5);
  if (InU8(&g_buf[4]) == 0xA5)
    r |= 0x1;
  OutU16(&g_buf[8], 0xBEEF);
  if (InU16(&g_buf[8]) == 0xBEEF)
    r |= 0x2;
  OutU32(&g_buf[12], 0xDEADBEEF);
  if (InU32(&g_buf[12]) == 0xDEADBEEF)
    r |= 0x4;
  /* 0x8/0x10 — the WIDTH each accessor reads, with identical bytes so no row is an endian
   * claim. OutU32 put four 0x55s down; a read that took too much or too little cannot give
   * 0x55 and 0x5555 and 0x55555555 all three. */
  OutU32(&g_buf[16], 0x55555555);
  if (InU8(&g_buf[16]) == 0x55)
    r |= 0x8;
  if (InU16(&g_buf[16]) == 0x5555)
    r |= 0x10;
  /* 0x20/0x40/0x80 — and the WIDTH each accessor WRITES, observed on the neighbours. The
   * bytes either side are set first, so a store that is too wide is caught by the byte it
   * overwrote rather than by the one it was asked to write. */
  g_buf[23] = 0x11;
  g_buf[25] = 0x22;
  OutU8(&g_buf[24], 0x99);
  if (g_buf[23] == 0x11 && g_buf[24] == 0x99 && g_buf[25] == 0x22)
    r |= 0x20;
  g_buf[27] = 0x33;
  g_buf[30] = 0x44;
  OutU16(&g_buf[28], 0x7788);
  if (g_buf[27] == 0x33 && g_buf[30] == 0x44)
    r |= 0x40;
  g_pad1[0] = 0x66;
  OutU32(&g_sink[0], 0xFFFFFFFF);
  if (g_pad1[0] == 0x66 && InU32(&g_sink[0]) == 0xFFFFFFFF)
    r |= 0x80;
  /* ── the PORT branch: below the threshold nothing is read and nothing is written ─────── */
  if (InU8(LOW_PORT) == 0)
    r |= 0x100;
  if (InU16(LOW_PORT) == 0 && InU32(LOW_PORT) == 0)
    r |= 0x200;
  /* 0x400 — a WRITE below the threshold reaches no memory. The sentinel is a real global, and
   * HolyC re-loads a global on every reference, so this is a load-and-compare at runtime. */
  g_sentinel = 0x5A5A;
  OutU8(LOW_PORT, 0xFF);
  OutU16(LOW_PORT, 0xFFFF);
  OutU32(LOW_PORT, 0xFFFFFFFF);
  if (g_sentinel == 0x5A5A)
    r |= 0x400;
  /* ── the three REPEATERS. The port is the THIRD argument and stays fixed; buf advances by
   * the element width, and the loop test in the assembly is `cnt != 0`, not `cnt > 0`. ─── */
  i = 0;
  while (i < 32) {
    g_buf[i] = 0;
    g_sink[i] = 0;
    i = i + 1;
  }
  OutU16(&g_sink[0], 0x1234);
  RepInU16(&g_buf[0], 3, &g_sink[0]);
  if (InU16(&g_buf[0]) == 0x1234 && InU16(&g_buf[2]) == 0x1234 && InU16(&g_buf[4]) == 0x1234 && InU16(&g_buf[6]) == 0)
    r |= 0x800;
  OutU32(&g_sink[8], 0x89ABCDEF);
  RepInU32(&g_buf[8], 2, &g_sink[8]);
  if (InU32(&g_buf[8]) == 0x89ABCDEF && InU32(&g_buf[12]) == 0x89ABCDEF && InU32(&g_buf[16]) == 0)
    r |= 0x1000;
  /* 0x2000 — RepOutU32 the other way: buf advances, the destination does NOT, so the LAST
   * element is what remains there. That asymmetry is the whole shape of a repeater. */
  OutU32(&g_buf[20], 0x01010101);
  OutU32(&g_buf[24], 0x02020202);
  OutU32(&g_sink[20], 0);
  RepOutU32(&g_buf[20], 2, &g_sink[20]);
  if (InU32(&g_sink[20]) == 0x02020202)
    r |= 0x2000;
  /* 0x4000 — cnt of ZERO copies nothing. The assembly tests the count BEFORE the first
   * element, on both branches, so this row is about the loop's shape and not its body. */
  OutU32(&g_sink[24], 0x77777777);
  RepInU32(&g_sink[24], 0, &g_buf[8]);
  if (InU32(&g_sink[24]) == 0x77777777)
    r |= 0x4000;
  /* 0x8000 — a repeater below the threshold ZERO-FILLS its destination, which is the one
   * place the low branch does something rather than nothing. */
  OutU32(&g_buf[0], 0xFFFFFFFF);
  OutU32(&g_buf[4], 0xFFFFFFFF);
  RepInU16(&g_buf[0], 4, LOW_PORT2);
  same = 0;
  i = 0;
  while (i < 4) {
    if (InU16(&g_buf[i * 2]) == 0)
      same = same + 1;
    i = i + 1;
  }
  if (same == 4)
    r |= 0x8000;
  /* 0x10000 — and RepOutU32 below the threshold drops its writes, observed on a neighbour
   * that a stray store would have reached. */
  OutU32(&g_sink[28], 0x3C3C3C3C);
  g_sentinel = 0x1234;
  RepOutU32(&g_buf[20], 2, LOW_PORT);
  if (g_sentinel == 0x1234 && InU32(&g_sink[28]) == 0x3C3C3C3C)
    r |= 0x10000;
  return r;
}
