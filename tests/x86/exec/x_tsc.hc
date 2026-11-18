/* THE TIME COUNTER: `_intern IC_GET_TSC` GetTSCPrim, the body GetTSC moves to
 * (docs/SELF_HOST_PER_ISA.md S0.2). One source, five arms, one answer: 0x1F.
 *
 * What each arm reads: rv64 rdtime | rv32 timeh/time/timeh with a retry | x86-64 rdtsc, edx:eax
 * joined | arm64 cntvct_el0 | arm32 mrrc CNTVCT | m68k a software counter (no ISA counter).
 *
 * The count's unit and origin are per-board, so every row is RELATIONAL. m68k passes them for a
 * reason that is not time: its counter advances by one per read. What no row can see is a high
 * half that was dropped or swapped while the low half has not yet wrapped; xchg-atomic-check's
 * tsc suite counts each arm's whole read, the join and the rv32 retry included. */
public _intern IC_GET_TSC I64 GetTSCPrim();
I64 main()
{
  I64 r = 0, a, b, i, x = 5;
  a = GetTSCPrim();
  b = GetTSCPrim();
  /* 0x01 two reads do not go backwards. */
  if (b >= a)
    r |= 0x01;
  /* 0x02 it advances: a bounded retry, not a fixed spin. A constant fails here. */
  for (i = 0; i < 100000000 && GetTSCPrim() == a; i++)
    ;
  if (GetTSCPrim() != a)
    r |= 0x02;
  /* 0x04 two nearby reads differ by less than 2^32: halves swapped after a low-half change
   * would not. */
  a = GetTSCPrim();
  b = GetTSCPrim();
  if (b - a >= 0 && b - a < 0x100000000)
    r |= 0x04;
  /* 0x08 a value live across the read survives it, and the read pushes exactly one value. */
  x = x * 3 + (GetTSCPrim() & 0);
  if (x == 15)
    r |= 0x08;
  /* 0x10 three reads in a row are ordered, through a call boundary. */
  a = GetTSCPrim();
  b = GetTSCPrim();
  if (a <= b && b <= GetTSCPrim())
    r |= 0x10;
  return r;
}
