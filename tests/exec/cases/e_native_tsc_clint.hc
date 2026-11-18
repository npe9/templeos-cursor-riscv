// The kernel's time counter: GetTSC, its relational rows and the CLINT row. The older
// e_native_tsc.hc (0xF) checks non-zero and advance-over-a-loop; this one adds what it does not.
//
// This is an asm{} block in Kernel/KUtilsRV.HC, `rdtime a0`. Rows 0x01-0x08 are
// tests/x86/exec/x_tsc.hc's relational rows through the KERNEL's own function: no row compares
// a raw count, because the count's unit and origin are per-board. Row 0x10 is the one this arm
// can say and the others cannot: on the virt board the counter IS the CLINT's mtime, so one
// mtime read lands between two GetTSC reads.
//
// THE BEFORE/AFTER MEASUREMENT: this hex was recorded against the ASSEMBLY, before the body
// moved, and the move to a per-backend intrinsic must reproduce it exactly on rv64.
//
// Expected: 0x1F
#include "/Kernel/Kernel_RV.PRJ"
I64 main()
{
  I64 r = 0, a, b, m, i, x = 5;
  a = GetTSC;
  b = GetTSC;
  // 0x01 two reads do not go backwards.
  if (b >= a)
    r |= 0x01;
  // 0x02 it advances: a bounded retry, not a fixed spin, so a fast host cannot flake it.
  for (i = 0; i < 100000000 && GetTSC == a; i++)
    ;
  if (GetTSC != a)
    r |= 0x02;
  // 0x04 two nearby reads differ by less than 2^32: swapped or torn halves would not.
  a = GetTSC;
  b = GetTSC;
  if (b - a >= 0 && b - a < 0x100000000)
    r |= 0x04;
  // 0x08 a value live across the read survives it.
  x = x * 3 + (GetTSC & 0);
  if (x == 15)
    r |= 0x08;
  // 0x10 the counter is mtime (CLINT, virt): a <= mtime <= b.
  a = GetTSC;
  m = *(0x0200BFF8)(I64 *);
  b = GetTSC;
  if (a <= m && m <= b)
    r |= 0x10;
  return r;
}
