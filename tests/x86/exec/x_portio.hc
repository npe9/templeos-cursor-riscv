/* THE PORT-I/O GROUP: PortInU8/U16/U32 and PortOutU8/U16/U32, the six `_intern IC_PORT_*`
 * intrinsics. ONE SOURCE, TWO CORRECT ANSWERS -- and that is the whole point of the case.
 *
 * x86-64 is the only arm with a second address space, so there these six become a real
 * `in`/`out`. RISC-V, arm64, arm32 and m68k have no port space at all, and they lower the
 * same six ICs to the answer the assembly in Kernel/Arch/riscv/ArchUtils.HC already gives below its
 * `1 << 16` threshold: a read of ZERO, a write DROPPED. The difference is stated per arm in
 * tests/exec_oracle_differs.tsv, which compares x86's value exactly -- it is not a waiver.
 *
 * EVERY PER-ARM ROW IS A PAIR, one bit for each expectation, never a single bit that is set
 * on four arms and clear on the fifth. A bit that merely asks "did the read come back 0"
 * would also be set by an x86 backend that emitted NOTHING, so x86's own answer has to be a
 * positive claim of its own: row 0x200 says the read is 0 and row 0x400 says it is 0x5A, and
 * an arm that returns garbage sets NEITHER.
 *
 * THE DECLARATIONS BELOW RETURN I64, AND Kernel/KernelB.HH's RETURN U8/U16/U32/U0. That is
 * deliberate and it is the only divergence in this file. A narrow declaration invites the
 * frontend to insert its own conversion on the result, and then the upper-bit rows would be
 * measuring that conversion rather than the instruction -- 0x40/0x80/0x100 exist precisely
 * because `in al,dx` and `in ax,dx` leave the REST of RAX untouched, so without a zero-extend
 * the caller reads whatever ACC held, which on this path is the PORT NUMBER itself (the eval
 * stack's copy was popped into dx from a value IC_IMM_I64 also left in ACC). The narrowing
 * path is not skipped: rows 0x800, 0x8000 and 0x20000 funnel the result through a U8, U16 and
 * U32 LOCAL, which is exactly what the accessors in KUtilsPortable.HC will do with it.
 *
 * WHY A U0 CALL'S VALUE HAS ROWS AT ALL (0x1/0x2/0x4). The frontend emits these ICs where a
 * CALL stood, and IC_CALL pushes its result unconditionally -- U0 callee or not. So each of
 * the six must push, or the eval depth differs from a call's in any expression context. What
 * it pushes is ZEROED on x86 as well, where the value written is sitting right there in al:
 * pushing it would be a silent cross-arm difference in a slot nobody should read, and these
 * three rows are what make the choice checkable instead of merely stated.
 *
 * THE PORTS ARE THE HARNESS'S OWN AND WERE MEASURED, NOT REMEMBERED. 0x3FF is COM1's SCRATCH
 * register: a real read/write byte in QEMU's 16550 that no part of the console path reads, so
 * writing it cannot disturb the ORACLE line this case has to print. 0x3FE is the modem status
 * register, read-only, which is why the 16-bit rows assert only on the HIGH byte -- a 16-bit
 * access at 0x3FE spans 0x3FE and 0x3FF, so the write's high byte lands in the scratch and the
 * read's high byte comes back out of it. That pins the 16-bit width AND its little-endian
 * operand placement without depending on a modem-status value that the MCR can change. 0xCF8
 * is the PCI configuration ADDRESS register, which round-trips a full 32 bits exactly; nothing
 * here ever reads 0xCFC, so selecting a config address has no effect. Deliberately untouched:
 * 0x3F8 (transmit), 0x3FD (line status) and 0x3FC (modem control, whose bit 4 is loopback).
 *
 * WHAT THIS CASE DOES NOT CHECK. There is no row for a port ABOVE 0xFFFF, because no caller
 * reaches these names with one: the accessors' `1 << 16` dispatch is in HolyC source above
 * them and is the subject of its own case. The register form of `in`/`out` uses dx, so a
 * larger argument's upper bits are simply ignored by the hardware -- which is the reason the
 * threshold has to stay in source and must not become the instruction, as 326 MMIO call
 * sites in this tree already prove (docs/MULTIARCH.md 3ay).
 *
 * Expected: 0x2ABFF on rv64, rv32, arm64, arm32 and m68k; 0x555FF on x86-64.
 */

public _intern IC_PORT_IN_U8   I64 PortInU8(I64 port);
public _intern IC_PORT_IN_U16  I64 PortInU16(I64 port);
public _intern IC_PORT_IN_U32  I64 PortInU32(I64 port);
public _intern IC_PORT_OUT_U8  I64 PortOutU8(I64 port, I64 val);
public _intern IC_PORT_OUT_U16 I64 PortOutU16(I64 port, I64 val);
public _intern IC_PORT_OUT_U32 I64 PortOutU32(I64 port, I64 val);

#define P_SCR   0x3FF   /* COM1 scratch: a real read/write byte, read by nothing else */
#define P_MSR   0x3FE   /* COM1 modem status: read-only, and the byte below the scratch */
#define P_CFADD 0xCF8   /* PCI config address: round-trips 32 bits */

I64 g_keep;

I64 main()
{
  I64 r;
  I64 v;
  I64 w;
  I64 y;
  U8 n8;
  U16 n16;
  U32 n32;
  r = 0;

  /* 0x0001/0x0002/0x0004 — a write's own expression value, which every arm pushes as 0. */
  if (PortOutU8(P_SCR, 0x11) == 0)            r |= 0x0001;
  if (PortOutU16(P_MSR, 0x2200) == 0)         r |= 0x0002;
  if (PortOutU32(P_CFADD, 0x33) == 0)         r |= 0x0004;

  /* 0x0008 — A WRITE POPS BOTH ITS ARGUMENTS, measured by putting an operand UNDERNEATH it
   * and adding across. g_keep is pushed first, then the port, then the value; the IC must
   * leave exactly one slot in their place. Pop one instead of two and the add finds the PORT
   * where g_keep should be, giving 0x3FF + 0 and not 0x33.
   *
   * IT HAS TO BE ONE EXPRESSION, and an sp probe in a later statement cannot replace it:
   * IC_END_EXP restores sp from the FRAME POINTER (`lea sp,[bp-cf]`), not by popping the
   * counter, so a slot leaked inside a statement is HEALED before the next statement runs.
   * An earlier version of these two rows took SpProbe() either side of a read and of a loop
   * of 64 writes, and neither could fail for that reason -- the frame heal is also why
   * x_sysops.hc's probes work only for PUSHFD, which parks on the MACHINE stack where no
   * frame restore reaches it. This row is in the ASSIGNMENT form on purpose: `IC_LEA;
   * IC_PUSH_ARG; <rhs>; IC_ASSIGN` is the shape IcNetStack's FRAME_SLOT matcher reads, and a
   * write is the one IC in this group whose net is not zero. */
  g_keep = 0x33;
  w = g_keep + PortOutU8(P_SCR, 0x11);
  if (w == 0x33)                              r |= 0x0008;

  /* 0x0010 — THE SAME ARITY WITH A READ NESTED INSIDE THE WRITE, and the operand still
   * underneath: three intrinsics' worth of stack traffic in one expression, where getting
   * any one of the pop counts wrong moves the surviving operand. Writing back what was just
   * read leaves the port where it was on every arm, which is what keeps the row shared. */
  if ((g_keep + PortOutU8(P_SCR, PortInU8(P_SCR))) == 0x33)   r |= 0x0010;

  /* 0x0020 — AND A READ POPS ITS ONE ARGUMENT, the same measurement one arity down: a read
   * that popped nothing would leave the port under its result and the add would find it
   * instead of g_keep. Stated as a DIFFERENCE so it holds on every arm -- both reads answer
   * the same thing wherever they run, whatever that is. g_keep is a global and HolyC
   * re-loads one on every reference, so this is a real add at runtime. */
  g_keep = 0x33;
  v = PortInU8(P_SCR);
  y = g_keep + PortInU8(P_SCR);
  if (y - v == 0x33)                          r |= 0x0020;

  /* 0x0040/0x0080/0x0100 — NO BITS ABOVE THE WIDTH READ. Each port is first filled with all
   * ones, so a sign-extending read gives 0xFFFF...FF and a read that leaves ACC's upper bits
   * alone gives the port number back in them. On the four arms with no port space the read
   * is 0 and these rows pass trivially; on x86 they are the zero-extension itself. */
  PortOutU8(P_SCR, 0xFF);
  if ((PortInU8(P_SCR) >> 8) == 0)            r |= 0x0040;
  if ((PortInU16(P_MSR) >> 16) == 0)          r |= 0x0080;
  PortOutU32(P_CFADD, 0xFFFFFFFF);
  if ((PortInU32(P_CFADD) >> 32) == 0)        r |= 0x0100;

  /* 0x0200/0x0400 — the U8 round trip. */
  PortOutU8(P_SCR, 0x5A);
  v = PortInU8(P_SCR);
  if (v == 0)                                 r |= 0x0200;
  if (v == 0x5A)                              r |= 0x0400;

  /* 0x0800/0x1000 — A SECOND VALUE, so an arm answering with a constant fails one of the
   * two, and through a U8 LOCAL, which is the narrowing the accessors will do. */
  PortOutU8(P_SCR, 0xA7);
  n8 = PortInU8(P_SCR);
  if (n8 == 0)                                r |= 0x0800;
  if (n8 == 0xA7)                              r |= 0x1000;

  /* 0x2000/0x4000 — a 16-BIT WRITE's width and operand order: its HIGH byte must land in
   * the scratch one port up, which an 8-bit read then recovers. */
  PortOutU16(P_MSR, 0x77B0);
  v = PortInU8(P_SCR);
  if (v == 0)                                 r |= 0x2000;
  if (v == 0x77)                              r |= 0x4000;

  /* 0x8000/0x10000 — and a 16-BIT READ spanning the same two ports, through a U16 local.
   * Only the high byte is asserted: the low one is the read-only modem status. */
  n16 = PortInU16(P_MSR);
  if ((n16 >> 8) == 0)                        r |= 0x8000;
  if ((n16 >> 8) == 0x77)                     r |= 0x10000;

  /* 0x20000/0x40000 — the full 32-bit round trip, through a U32 local. */
  PortOutU32(P_CFADD, 0x8ABCDE54);
  n32 = PortInU32(P_CFADD);
  w = n32;
  if (w == 0)                                 r |= 0x20000;
  if (w == 0x8ABCDE54)                        r |= 0x40000;

  return r;
}
