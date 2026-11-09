// COMPOUND ASSIGNMENT (`x op= v`) -- a read-modify-write, which is three chances to be wrong.
//
// The eval stack holds [lvalue address, rhs]: this reads through the address, applies the
// operation, writes back, and leaves the new value pushed because an assignment is an
// expression in HolyC. Three defect shapes, each with its own check below:
//
//   - the operand ORDER reversed, which is invisible for += and &= and fatal for -=, /= and
//     >>= -- so every non-commutative operator appears here.
//   - the WIDTH ignored. The RISC-V version was width-blind at first and a `+=` on a narrow
//     struct field became a 64-bit read-modify-write that wrote over the NEIGHBOURING field;
//     see CompoundStoreType in host/parser.c. CPair below is that shape: a U32 next to an
//     I64, with the neighbour given a value that cannot survive being clobbered.
//   - the shift count left where the arithmetic ops put their operand. x86 takes it only in
//     CL, and `>>=` is the ARITHMETIC shift (RISC-V emits sra), which differs from the
//     logical one only for a negative destination -- hence the negative case.
class CPair
{
  U32 lo;
  I64 hi;
};

I64 main()
{
  I64 r = 0, a, s, n;
  I64 arr[3];
  CPair p;

  // The ten operators in sequence, each checked before the next runs
  a = 10;
  a += 5;
  r = r + (a == 15) * 1;
  a -= 3;
  r = r + (a == 12) * 2;
  a *= 4;
  r = r + (a == 48) * 4;
  a /= 5;
  r = r + (a == 9) * 8;
  a %= 4;
  r = r + (a == 1) * 0x10;

  a = 0xF0;
  a &= 0x3C;
  r = r + (a == 0x30) * 0x20;
  a |= 0x03;
  r = r + (a == 0x33) * 0x40;
  a ^= 0x11;
  r = r + (a == 0x22) * 0x80;

  // Shift by a VARIABLE count, so the count has to be moved into CL rather than used in place
  s = 2;
  a <<= s;
  r = r + (a == 0x88) * 0x100;

  // Arithmetic right shift of a negative: a logical shift gives 0x3FFFFFFFFFFFFFFC
  n = -16;
  n >>= 2;
  r = r + (n == -4) * 0x200;

  // Signed /= and %= with a negative destination
  a = -17;
  a /= 5;
  r = r + (a == -3) * 0x400;
  a = -17;
  a %= 5;
  r = r + (a == -2) * 0x800;

  // NARROW destination with a live neighbour: a 64-bit read-modify-write on `lo` destroys
  // `hi`, and `hi` holds a value with bytes in every position so no partial write survives
  p.lo = 7;
  p.hi = 0x1122334455667788;
  p.lo += 1;
  r = r + (p.lo == 8) * 0x1000;
  r = r + (p.hi == 0x1122334455667788) * 0x2000;

  // ... and the narrow destination must WRAP at its own width, not at 64 bits
  p.lo = 0xFFFFFFFF;
  p.lo += 1;
  r = r + (p.lo == 0) * 0x4000;
  r = r + (p.hi == 0x1122334455667788) * 0x8000;

  // The result is the NEW value, and it is the value of the expression. Written as a
  // comparison INSIDE a larger expression on purpose: the obvious spelling for this check,
  // `got = (a += 5);`, is mis-lowered by the FRONTEND -- it applies the operation to `got`
  // and assigns the result to `a`, swapping the two lvalues. That is HolyC limit #33 in
  // docs/HOLYC_STRUCT_LIMITS.md, it is in host/parser.c and so affects BOTH targets, and
  // this differential cannot see it: rv64 and x86-64 agree about the same wrong answer.
  // It was found by this case asserting 25 and getting 104.
  a = 20;
  r = r + ((a += 5) == 25) * 0x10000;
  r = r + (a == 25) * 0x100000;

  // An array element, with both neighbours checked
  arr[0] = 1;
  arr[1] = 2;
  arr[2] = 3;
  arr[1] *= 10;
  r = r + (arr[1] == 20) * 0x20000;
  r = r + (arr[0] == 1) * 0x40000;
  r = r + (arr[2] == 3) * 0x80000;

  return r;
}
