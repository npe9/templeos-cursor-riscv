// ++ and -- : PRE versus POST, the WIDTH of the target, and the POINTER STEP.
//
// Pre and post differ only in which value the expression yields, so `x++;` as a statement
// cannot tell them apart -- every check below USES the value. The address arrives in the
// accumulator unpushed (IC_LEA leaves it there and the parser retracts the auto-deref), and
// the result is pushed like a dereference, so a missing push shows up as the next operator
// finding one operand short.
//
// Two more things carry a defect quietly:
//   - the WIDTH. `member++` on a U32 beside an I64 must be a 32-bit read-modify-write; the
//     64-bit one corrupts the neighbour, which is exactly what EmitIncDec's comment records
//     about CDoc's cur_bin_num and max_entries.
//   - the STEP. For a pointer, ++ advances by the pointee's SIZE, which the IC carries as
//     its data -- 8 for an I64*, 16 for a CPair*, and 1 only for a scalar.
class CPair
{
  U32 lo;
  I64 hi;
};

I64 main()
{
  I64 r = 0, a, t, i, k, got;
  I64 arr[4];
  CPair p;
  CPair pairs[2];
  I64 *q;
  CPair *pp;

  // POST-increment yields the OLD value and leaves the new one behind
  a = 5;
  t = a++;
  r = r + (t == 5) * 1;
  r = r + (a == 6) * 2;

  // PRE-increment yields the NEW value
  t = ++a;
  r = r + (t == 7) * 4;
  r = r + (a == 7) * 8;

  // POST-decrement yields the OLD value
  t = a--;
  r = r + (t == 7) * 0x10;
  r = r + (a == 6) * 0x20;

  // PRE-decrement yields the NEW value
  t = --a;
  r = r + (t == 5) * 0x40;
  r = r + (a == 5) * 0x80;

  // NARROW target with a live neighbour, and the wrap at the target's own width
  p.lo = 0xFFFFFFFF;
  p.hi = 0x1122334455667788;
  p.lo++;
  r = r + (p.lo == 0) * 0x100;
  r = r + (p.hi == 0x1122334455667788) * 0x200;

  // A POINTER steps by the size of what it points at: 8 bytes for an I64*
  arr[0] = 11;
  arr[1] = 22;
  arr[2] = 33;
  arr[3] = 44;
  q = &arr[0];
  q++;
  r = r + (*q == 22) * 0x400;
  q++;
  r = r + (*q == 33) * 0x800;

  // ... and by a whole CLASS for a class pointer, which is a different constant
  pairs[0].lo = 101;
  pairs[1].lo = 202;
  pp = &pairs[0];
  pp++;
  r = r + (pp->lo == 202) * 0x1000;

  // Inside an expression, twice, so the order of the two increments is visible
  i = 0;
  got = arr[i++] + arr[i++];
  r = r + (got == 33) * 0x2000;
  r = r + (i == 2) * 0x4000;

  // As a loop condition: post-decrement must yield the pre-decrement value, so this runs
  // three times and leaves k at -1
  k = 3;
  t = 0;
  while (k--)
    t++;
  r = r + (t == 3) * 0x8000;
  r = r + (k == -1) * 0x10000;

  return r;
}
