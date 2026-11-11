// I64 <-> F64 CONVERSION: IC_TO_F64, IC_TO_I64, and one IC_FADD to reach eval slot 1.
//
// The F64 contract is that a double travels as its RAW 64-BIT PATTERN in integer registers and
// eval slots. These two ICs are the only places that pattern is BUILT or TAKEN APART, and they
// are the most common FP ICs in the REPL image by a distance (IC_TO_F64 331, IC_TO_I64 149, of
// 1241 in the whole group).
//
// NOT EVERY ARM CAN DO THIS IN AN INSTRUCTION, which is the point of running it on five:
//
//   rv64     fcvt.d.l / fcvt.l.d (rtz)       one instruction each
//   x86-64   cvtsi2sd / cvttsd2si            one instruction each
//   arm64    scvtf / fcvtzs                  one instruction each
//   arm32    VFP converts 32-BIT integers only. int->double is assembled from halves;
//   m68k     the 68881 family likewise (fmove.l is a LONG), and it has no unsigned form.
//
// So two arms run hardware and two run software over the SAME rows, which is a far better test
// than five hardware paths agreeing. The rows below are chosen where those differ:
//
//   >= 2^32 both ways      a 32-bit convert is one REX.W / `sf` bit away from a 64-bit one
//   low half bit 31 set    the pair arms must treat the low half as UNSIGNED
//   2^53+1, 2^53+3         ONE rounding, ties-to-even: assembling a double from two halves
//                          that each round is the classic way to get these two wrong
//   2.7 and -2.7           2.5 cannot tell truncation from round-to-nearest-even
//   0.5 and -0.5           |x| < 1 truncates to zero, and -0.5 must not become -1
//   low half bit 31 set    in BOTH directions -- the first version of this file had it only
//                          going to F64, so a SIGNED convert for the low half passed all of it
//   -2^63                  in range for I64, and the one value whose HIGH half is 2^31, which
//                          does not fit a signed 32-bit convert on the arms that have no other
//   g = -FId(2.7)          an IC_FNEG whose result is consumed by the GENERAL form of
//                          IC_ASSIGN, which demands [address, value] -- a CALL in the RHS is
//                          what makes the frontend evaluate the destination address first.
//                          x_float.hc assigns negations too (`a = -a`), but those go through
//                          ICF_FRAME_SLOT, which pops only when the stack is non-empty and so
//                          tolerates a lost push (see 3ag)
//
// Out of range and NaN are deliberately ABSENT: fcvt.l.d saturates, cvttsd2si yields
// 0x8000000000000000, and a shift count of 64 is undefined on most of these arms. Those are
// per-ISA answers, so they do not belong in rows that demand agreement.
//
// A fully passing run returns 0x1FFFFF.
I64 Bits(F64 v);
I64 Id(I64 v);
F64 FId(F64 v);

I64 main()
{
  I64 r = 0;
  I64 n;
  F64 g;

  // ---- I64 -> F64, exact small values -------------------------------------------------
  r = r + (Bits(Id(0)) == 0) * 1;
  r = r + (Bits(Id(1)) == 0x3FF0000000000000) * 2;
  r = r + (Bits(Id(-1)) == 0xBFF0000000000000) * 4;

  // ---- past 2^32, and a low half with bit 31 set --------------------------------------
  r = r + (Bits(Id(4294967296)) == 0x41F0000000000000) * 8;
  r = r + (Bits(Id(4294967295)) == 0x41EFFFFFFFE00000) * 0x10;
  r = r + (Bits(Id(-2147483648)) == 0xC1E0000000000000) * 0x20;

  // ---- one rounding, ties to even ------------------------------------------------------
  r = r + (Bits(Id(9007199254740993)) == 0x4340000000000000) * 0x40;
  r = r + (Bits(Id(9007199254740995)) == 0x4340000000000002) * 0x80;

  // ---- F64 -> I64, truncation toward zero ----------------------------------------------
  r = r + (Id(FId(2.7)) == 2) * 0x100;
  r = r + (Id(FId(-2.7)) == -2) * 0x200;
  r = r + (Id(FId(0.5)) == 0) * 0x400;
  r = r + (Id(FId(-0.5)) == 0) * 0x800;

  // ---- F64 -> I64 past 2^32, both signs --------------------------------------------------
  r = r + (Id(FId(4294967296.0)) == 4294967296) * 0x1000;
  r = r + (Id(FId(-1234567890123.0)) == -1234567890123) * 0x2000;

  // ---- eval SLOT 1: the int is on the LEFT of a binary F op, so the conversion addresses
  //      a slot that is not the top of the eval stack. The only site in the frontend that
  //      emits IC_TO_F64 with ic_data = 1 is this shape.
  n = Id(3);
  r = r + (Bits(n + 0.5) == 0x400C000000000000) * 0x4000;

  // ---- IC_FNEG, whose result must be ON THE STACK: see the header ----
  r = r + (Id(-FId(2.7)) == -2) * 0x8000;
  g = -FId(2.7);
  r = r + (Bits(g) == 0xC00599999999999A) * 0x10000;

  // ---- the LOW HALF with bit 31 set, in the F64 -> I64 direction. The rows above only have
  //      it set going the OTHER way, so a signed convert for the low half passed all sixteen.
  r = r + (Id(FId(6442450944.0)) == 6442450944) * 0x20000;
  r = r + (Id(-FId(6442450944.0)) == -6442450944) * 0x40000;

  // ---- -2^63, the one in-range value whose HIGH half is 2^31 and so does not fit a signed
  //      32-bit convert either. In range for I64, so it must work, not saturate.
  r = r + (Bits(Id(-9223372036854775807 - 1)) == 0xC3E0000000000000) * 0x80000;
  // -2^63 as a DOUBLE has to be built, not written: an F64 literal whose integer part is
  // outside I64 range wraps -- `9223372036854775808.0` compiles to -2^63 on every arm, because
  // the lexer reads the digits into an I64 first (limit #34 in docs/HOLYC_STRUCT_LIMITS.md;
  // e-notation is NOT a way round it -- see #35, decimal literals are not correctly rounded). -2^62 + -2^62 is exact and needs no literal
  // the frontend cannot hold. (Measured: the bad literal sent this row into the OUT-OF-RANGE
  // region the header excludes, where x86-64 answers 0x8000000000000000 and rv64 saturates to
  // INT64_MAX -- a real per-ISA difference, and not one this file is entitled to demand.)
  r = r + (Id(-FId(4611686018427387904.0) + -FId(4611686018427387904.0))
           == -9223372036854775807 - 1) * 0x100000;

  return r;
}

I64 Bits(F64 v)
{
  F64 t;
  I64 *p;
  t = v;
  p = &t;
  return *p;
}

I64 Id(I64 v)
{
  return v;
}

F64 FId(F64 v)
{
  return v;
}
