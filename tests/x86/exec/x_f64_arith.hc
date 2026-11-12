// F64 SUBTRACT, MULTIPLY AND DIVIDE: the rest of EmitF64Op's binary group.
//
// IC_FADD already runs on every arm, and these three differ from it only in the opcode -- so
// the thing worth testing is NOT the arithmetic, which one row would cover, but the two things
// an opcode-only change can still get wrong:
//
//   OPERAND ORDER. `a - b` and `b - a` differ, `a / b` and `b / a` differ, and a lowering that
//     pops left into the right register agrees with the reference on every COMMUTATIVE row.
//     IC_FADD and IC_FMUL cannot see it; FSUB and FDIV are the only rows in this tree that can.
//     Every operand pair below is asymmetric, and both orders are checked.
//   WHICH CONSUMER READS THE RESULT. An assignment to a GLOBAL, or one whose right-hand side
//     contains a CALL, gets the general [address, value] IC_ASSIGN, which refuses if the eval
//     stack is short; an assignment to a LOCAL with no call in the right-hand side gets
//     ICF_FRAME_SLOT, whose lowering pops only when the stack is non-empty and therefore HIDES
//     a missing push (3ag). Traced, not assumed: the `g = ...` rows below are data=0 flags=0,
//     the `a = a - b` rows are data=-16 flags=0x2. Either the global destination or the call
//     is enough on its own, so these rows do not separate the two causes -- x_f64_conv.hc's
//     note does. Each operator is also used once as a call ARGUMENT, which reads the stack
//     too but diagnoses nothing, so a lost push CRASHES there instead of refusing.
//
// Every operand is a power of two or a small integer, so every result is exact and the expected
// bits are the format's, not this compiler's: a decimal literal is NOT trustworthy here, because
// `scale /= 10.0` makes decimal F64 literals a ULP or two out (limit #35 in
// docs/HOLYC_STRUCT_LIMITS.md), and a row that asserted the bits of, say, 0.3 could fail on
// rv64 itself and look like a backend bug.
//
// FId() defeats the constant folder: the operands arrive from a call, so the arithmetic really
// happens at run time on the arm under test.
//
// A fully passing run returns 0x3FFF.
I64 Bits(F64 v);
F64 FId(F64 v);
F64 g;

I64 main()
{
  I64 r = 0;
  F64 a;
  F64 b;

  // ---- SUBTRACT. Both orders, so a lowering that pops the operands the wrong way round
  //      cannot pass by symmetry.
  g = FId(10.0) - FId(0.25);              // global destination: the [address, value] assign
  r = r + (Bits(g) == 0x4023800000000000) * 1;            // 9.75
  g = FId(0.25) - FId(10.0);
  r = r + (Bits(g) == 0xC023800000000000) * 2;            // -9.75

  a = FId(3.0);
  b = FId(0.5);
  a = a - b;                              // local, no call in the RHS: the frame-slot assign
  r = r + (Bits(a) == 0x4004000000000000) * 4;            // 2.5
  a = FId(0.5);
  b = FId(3.0);
  a = a - b;
  r = r + (Bits(a) == 0xC004000000000000) * 8;            // -2.5

  // ---- MULTIPLY. Commutative, so order cannot be tested here -- what IS tested is that the
  //      opcode is MUL and not something that happens to agree on this pair.
  g = FId(10.0) * FId(0.25);
  r = r + (Bits(g) == 0x4004000000000000) * 0x10;         // 2.5
  a = FId(3.0);
  b = FId(0.5);
  a = a * b;
  r = r + (Bits(a) == 0x3FF8000000000000) * 0x20;         // 1.5
  // 2.5 * 0.25 = 0.625: a different exponent from both operands, so a lowering that returned
  // one operand unchanged, or added instead of multiplying, fails here as well as above.
  g = FId(2.5) * FId(0.25);
  r = r + (Bits(g) == 0x3FE4000000000000) * 0x40;         // 0.625

  // ---- DIVIDE. Both orders again. MEASURED, not assumed: under the x86-divsd-is-mulsd
  //      control the `4.0 / 1.0` row below still PASSES, because dividing by one and
  //      multiplying by one give the same answer -- the whole weight of telling DIV from MUL
  //      rests on the `1.0 / 4.0` row and the two `3.0 / 0.5` ones. A file with only the
  //      first row would have had a green control.
  g = FId(4.0) / FId(1.0);
  r = r + (Bits(g) == 0x4010000000000000) * 0x80;         // 4.0
  g = FId(1.0) / FId(4.0);
  r = r + (Bits(g) == 0x3FD0000000000000) * 0x100;        // 0.25
  a = FId(3.0);
  b = FId(0.5);
  a = a / b;
  r = r + (Bits(a) == 0x4018000000000000) * 0x200;        // 6.0
  a = FId(0.5);
  b = FId(3.0);
  a = a / b;
  r = r + (Bits(a) == 0x3FC5555555555555) * 0x400;        // 1/6, correctly rounded

  // ---- consumed as a call ARGUMENT, which reads the eval stack like the general assign does
  //      but refuses nothing, so a lost push CRASHES here rather than being diagnosed.
  r = r + (Bits(FId(10.0) - FId(0.25)) == 0x4023800000000000) * 0x800;
  r = r + (Bits(FId(10.0) * FId(0.25)) == 0x4004000000000000) * 0x1000;
  r = r + (Bits(FId(1.0) / FId(4.0)) == 0x3FD0000000000000) * 0x2000;

  return r;
}

// The raw pattern, WITHOUT a conversion -- see x_float.hc's note.
I64 Bits(F64 v)
{
  F64 t;
  I64 *p;
  t = v;
  p = &t;
  return *p;
}

F64 FId(F64 v)
{
  return v;
}
