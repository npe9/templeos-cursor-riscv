/* THE STATUS-WORD PAIR: `_intern IC_GET_FLAGS` GetFlagsPrim and `_intern IC_SET_FLAGS`
 * SetFlagsPrim, the bodies GetRFlags/SetRFlags move to (docs/SELF_HOST_PER_ISA.md S0.2). One
 * source, five arms, one answer: 0x7F.
 *
 * The word is the one PUSHFD/POPFD park -- mstatus, RFLAGS, DAIF, CPSR, SR -- so its VALUE is
 * different on every arm and no row here prints or compares it against a constant. What is
 * common is what a Get and a Set DO, and every row compares two snapshots taken on the SAME code
 * path, because on x86, arm32 and m68k the condition codes share the word and any instruction
 * between two reads may move them. Probe and Restore each run one fixed instruction sequence;
 * Mode is the only thing that differs between their calls, and it runs BEFORE the snapshot.
 *
 *   0x01/0x02  Get is stable: two reads after the same Mode agree.
 *   0x04       Get sees the interrupt mask: after CLI and after STI it differs. (A Get that
 *              returned a constant fails here.)
 *   0x08/0x10  Set wins: Set(f) then Get answers the same whichever Mode ran first. (A Set that
 *              wrote nothing fails here -- Mode's change would show through.)
 *   0x20/0x40  Set is not a constant: Set(masked) and Set(unmasked) read back differently.
 *
 * x_sysops.hc remains the witness for WHICH bit CLI/STI move; this case only needs them to move
 * one. The entry word is restored before returning. */
public _intern IC_GET_FLAGS I64 GetFlagsPrim();
public _intern IC_SET_FLAGS U0 SetFlagsPrim(I64 f);
U0 Mode(I64 m)
{
  if (m)
    STI;
  else
    CLI;
}

I64 Probe(I64 m)
{
  Mode(m);
  return GetFlagsPrim();
}

I64 Restore(I64 f, I64 m)
{
  Mode(m);
  SetFlagsPrim(f);
  return GetFlagsPrim();
}

I64 main()
{
  I64 entry = GetFlagsPrim(), r = 0, p0, p0b, p1, p1b;
  p0 = Probe(0);
  p0b = Probe(0);
  p1 = Probe(1);
  p1b = Probe(1);
  if (p0 == p0b)
    r |= 0x01;
  if (p1 == p1b)
    r |= 0x02;
  if (p0 != p1)
    r |= 0x04;
  if (Restore(p0, 1) == Restore(p0, 0))
    r |= 0x08;
  if (Restore(p1, 0) == Restore(p1, 1))
    r |= 0x10;
  if (Restore(p0, 0) != Restore(p1, 0))
    r |= 0x20;
  if (Restore(p0, 1) != Restore(p1, 1))
    r |= 0x40;
  SetFlagsPrim(entry);
  return r;
}
