// F64 WITHOUT ANY FLOATING-POINT ARITHMETIC: the constant and the sign flip.
//
// F64 travels through this compiler as its RAW 64-BIT PATTERN in integer registers and eval
// slots (host/compiler.c EmitF64Op / EmitF64Convert). So the first two ICs an arm needs for
// floating point need no FP unit at all: `IC_IMM_F64` is `IC_IMM_I64` with a different name,
// and `IC_FNEG` is a flip of bit 63. They are split out from the arithmetic for that reason --
// a refusal is per COMPILATION UNIT, so an arm that can do these and not `FADD` says so by
// passing this file and refusing the next one, which is more information than one file
// refusing.
//
// A fully passing run returns 0x1F.
//
// THE ROWS ARE WEIGHTED SEPARATELY ON PURPOSE. The obvious test -- `Bits(a) ^ Bits(-a) ==
// 0x8000000000000000` -- cancels every bit of the constant, so a garbage or half-swapped
// `IC_IMM_F64` passes it. Each row below compares a WHOLE pattern.
//
// 0.1 is chosen over the usual 1.5 or 2.0: its two 32-bit halves are DIFFERENT
// (0x3FB99999 / 0x9999999A) and the low half's bit 31 is set, so on the two arms that carry an
// I64 as a register pair (arm32 r0:r1, m68k d0:d1) a dropped, swapped or sign-extended half
// cannot agree by luck. Every F64 constant the harnesses themselves use has a zero low word.
I64 Bits(F64 v);
F64 Tenth();
F64 Zero();

I64 main()
{
  I64 r = 0;
  F64 a;

  // The constant, straight into a call -- IC_IMM_F64 and nothing else
  r = r + (Bits(0.1) == 0x3FB999999999999A) * 1;

  // ... and through a local, which is a different path: the slot is written and read back
  a = Tenth();
  r = r + (Bits(a) == 0x3FB999999999999A) * 2;

  // IC_FNEG on a value the constant folder cannot see, because it came from a call
  a = Tenth();
  a = -a;
  r = r + (Bits(a) == 0xBFB999999999999A) * 4;

  // -0.0. An INTEGER negate of zero is zero, so this is the row that separates a sign-bit
  // flip from `sub acc, 0, acc` -- the natural wrong lowering, and one every other row here
  // would accept.
  a = Zero();
  a = -a;
  r = r + (Bits(a) == 0x8000000000000000) * 8;

  // Twice is identity: a lowering that SETS bit 63 rather than flipping it fails only here
  a = Tenth();
  a = -a;
  a = -a;
  r = r + (Bits(a) == 0x3FB999999999999A) * 0x10;

  return r;
}

F64 Tenth()
{
  return 0.1;
}

F64 Zero()
{
  return 0.0;
}

// The raw pattern, WITHOUT a conversion: `(I64)v` would emit IC_TO_I64, which converts the
// value and belongs to a later slice. An address and a load of the same storage at a
// different type is the one way to see the bits an arm actually put there.
I64 Bits(F64 v)
{
  F64 t;
  I64 *p;
  t = v;
  p = &t;
  return *p;
}
