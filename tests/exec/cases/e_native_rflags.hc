// The kernel's status-word pair: GetRFlags and SetRFlags.
//
// These are two asm{} blocks in Kernel/Arch/riscv/ArchUtils.HC, `csrr a0,mstatus` and `csrw mstatus,a0`.
// Rows 0x01-0x40 are tests/x86/exec/x_rflags.hc's, through the KERNEL's own functions: every
// row compares two snapshots taken on the same code path, never a raw word. Row 0x80 is the one
// this arm can say and the others cannot: the word IS mstatus, so CLI and STI move exactly its
// MIE bit (bit 3) and nothing else.
//
// THE BEFORE/AFTER MEASUREMENT: this hex was recorded against the ASSEMBLY, before either body
// moved, and the move to per-backend intrinsics must reproduce it exactly on rv64.
//
// Expected: 0xFF
#include "/Kernel/Kernel_RV.PRJ"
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
  return GetRFlags;
}

I64 Restore(I64 f, I64 m)
{
  Mode(m);
  SetRFlags(f);
  return GetRFlags;
}

I64 main()
{
  I64 entry = GetRFlags, r = 0, p0, p0b, p1, p1b;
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
  if ((p0 ^ p1) == 8)
    r |= 0x80;
  SetRFlags(entry);
  return r;
  // 0xFF
}
