// THE SIX F64 COMPARISONS, and the three things that make them harder than they look.
//
//   1. THEY RETURN AN INTEGER, not a double. The reference writes 0 or 1 into the integer
//      accumulator and the shared tail pushes that, so on the two arms that carry an I64 as a
//      register PAIR the high half must be zeroed, and on m68k FScc writes a BYTE (0x00/0xFF)
//      into the low 8 bits of a register and leaves the other 24 alone. Every row below
//      compares against an exact 0 or 1 rather than testing truthiness, so 0xFF and a dirty
//      high half both fail.
//   2. NaN IS UNORDERED, and that is where the arms differ most. The reference returns 0 for
//      five of the six and 1 for `!=`. On AArch64 and A32 the natural-looking condition is
//      WRONG: after a FP compare, unordered sets N=0 Z=0 C=1 V=1, so LT (N!=V) and LE are
//      TRUE for NaN -- MI and LS are the conditions that are false. On m68k the predicate must
//      come from the NON-signalling half of the table (OLT/OLE/OGT/OGE/EQ/NE), not GT/GE/LT/LE.
//      On x86 `ucomisd` sets ZF=PF=CF=1 for unordered, so `setb`/`sete` alone are wrong and the
//      ordered `cmpsd` predicates are used instead.
//   3. A DOUBLE TRAVELS AS ITS INTEGER PATTERN here, so an integer compare is the tempting
//      wrong lowering -- and it agrees on every POSITIVE ordering row. The last four rows are
//      the ones that catch it: -0.0 == 0.0 is TRUE though the patterns differ, and -3.0 < -2.0
//      is TRUE though the unsigned patterns say the opposite.
//
// The five outcomes per operator -- less, equal, greater, NaN left, NaN right -- give each of
// the six a DISTINCT five-bit signature, so a lowering that confuses two of them, or swaps its
// operands, changes the checksum rather than cancelling out.
//
// The NaN is built FROM AN INTEGER PATTERN through a pointer, never from 0.0/0.0: the default
// NaN an arm produces for an invalid operation is not the same pattern everywhere, and this
// file must not depend on which one it is.
//
// A fully passing run returns 0x3FFFFFFFF.
F64 FromBits(I64 v);
F64 FId(F64 v);

I64 main()
{
  I64 r = 0;
  F64 nan;
  F64 one;
  F64 two;
  F64 three;
  F64 zero;
  F64 neg_zero;
  F64 neg_two;
  F64 neg_three;

  nan       = FromBits(0x7FF8000000000001);
  one       = FId(1.0);
  two       = FId(2.0);
  three     = FId(3.0);
  zero      = FId(0.0);
  neg_zero  = FromBits(0x8000000000000000);
  neg_two   = FId(0.0) - FId(2.0);
  neg_three = FId(0.0) - FId(3.0);

  // ---- <  (IC_FLESS)
  r = r + ((one < two) == 1) * 0x1;            // less
  r = r + ((two < two) == 0) * 0x2;            // equal
  r = r + ((three < two) == 0) * 0x4;          // greater
  r = r + ((nan < two) == 0) * 0x8;            // NaN on the LEFT
  r = r + ((two < nan) == 0) * 0x10;           // NaN on the RIGHT

  // ---- <=  (IC_FLESS_EQU)
  r = r + ((one <= two) == 1) * 0x20;          // less
  r = r + ((two <= two) == 1) * 0x40;          // equal
  r = r + ((three <= two) == 0) * 0x80;        // greater
  r = r + ((nan <= two) == 0) * 0x100;         // NaN on the LEFT
  r = r + ((two <= nan) == 0) * 0x200;         // NaN on the RIGHT

  // ---- >  (IC_FGREATER)
  r = r + ((one > two) == 0) * 0x400;          // less
  r = r + ((two > two) == 0) * 0x800;          // equal
  r = r + ((three > two) == 1) * 0x1000;       // greater
  r = r + ((nan > two) == 0) * 0x2000;         // NaN on the LEFT
  r = r + ((two > nan) == 0) * 0x4000;         // NaN on the RIGHT

  // ---- >=  (IC_FGREATER_EQU)
  r = r + ((one >= two) == 0) * 0x8000;        // less
  r = r + ((two >= two) == 1) * 0x10000;       // equal
  r = r + ((three >= two) == 1) * 0x20000;     // greater
  r = r + ((nan >= two) == 0) * 0x40000;       // NaN on the LEFT
  r = r + ((two >= nan) == 0) * 0x80000;       // NaN on the RIGHT

  // ---- ==  (IC_FEQU_EQU)
  r = r + ((one == two) == 0) * 0x100000;      // less
  r = r + ((two == two) == 1) * 0x200000;      // equal
  r = r + ((three == two) == 0) * 0x400000;    // greater
  r = r + ((nan == two) == 0) * 0x800000;      // NaN on the LEFT
  r = r + ((two == nan) == 0) * 0x1000000;     // NaN on the RIGHT

  // ---- !=  (IC_FNOT_EQU)
  r = r + ((one != two) == 1) * 0x2000000;     // less
  r = r + ((two != two) == 0) * 0x4000000;     // equal
  r = r + ((three != two) == 1) * 0x8000000;   // greater
  r = r + ((nan != two) == 1) * 0x10000000;    // NaN on the LEFT
  r = r + ((two != nan) == 1) * 0x20000000;    // NaN on the RIGHT

  // ---- SIGNED ZERO AND NEGATIVE ORDERING: the rows an INTEGER compare fails
  r = r + ((neg_zero == zero) == 1) * 0x40000000; // -0.0 == 0.0: TRUE, though the bit patterns differ
  r = r + ((neg_zero < zero) == 0) * 0x80000000; // -0.0 < 0.0: FALSE, though 0x8000.. > 0x0000.. unsigned
  r = r + ((neg_three < neg_two) == 1) * 0x100000000; // -3.0 < -2.0: an integer compare of the patterns says NO
  r = r + ((neg_three > neg_two) == 0) * 0x200000000; // -3.0 > -2.0: and the same the other way
  return r;
}

// The inverse of x_float.hc's Bits(): an exact pattern INTO a double, so a NaN (and a negative
// zero) enters this file as the bits the format defines rather than as whatever an arm's
// invalid-operation default happens to be.
F64 FromBits(I64 v)
{
  I64 t;
  F64 *p;
  t = v;
  p = &t;
  return *p;
}

F64 FId(F64 v)
{
  return v;
}
