// THE FOUR F64 COMPOUND ASSIGNMENTS -- `+=`, `-=`, `*=`, `/=` on a double.
//
// These are NOT in EmitF64Op. They have their own emitter with a different shape: it consumes
// an ADDRESS and a right-hand side, reads the old value THROUGH that address, operates, stores
// the result BACK through it, and then PUSHES the result as well, because an assignment is an
// expression. So three things have to be right that the binary group never had to get right:
//
//   THE ORDER IS `*addr OP rhs`, not the other way round. `+=` and `*=` cannot see a swap;
//     `-=` and `/=` are the only ICs here that can, and each is used in BOTH directions below
//     (10 -= 0.25 and 0.25 -= 10, 3 /= 0.5 and 0.5 /= 4).
//   THE MEMORY MUST ACTUALLY BE WRITTEN. A lowering that computes the right answer and pushes
//     it, but never stores through the address, passes every row that reads the EXPRESSION's
//     value and fails every row that reads the VARIABLE afterwards. Both are checked for each
//     operator, and separately: the store and the push are independent.
//   AND THE PUSH IS PART OF IT. The result is tested as a call ARGUMENT rather than with
//     `e = (d -= x)`, which is limit #33 in docs/HOLYC_STRUCT_LIMITS.md -- that shape swaps
//     the two lvalues and would make this file assert the wrong thing for a reason that has
//     nothing to do with floating point. The control a64-fequ-store-dropped is what shows
//     those two are really separate: with the store deleted this file returns 0x4451,
//     exactly the five rows that read the expression, and those five can only be reading
//     the PUSHED result because the variables they name are stale.
//
// WHAT THE FOUR ARMS ACTUALLY ADDED FOR THIS IS THE OPERATION AND NOTHING ELSE. Each one
// routes these ICs into the compound assignment it already had for `+=` on an integer, so the
// address handling, the typed load and store, the eval-stack bookkeeping and the final push
// are the SAME CODE that x_compound.hc has been exercising -- only the instructions in the
// middle are new. arm32 and m68k go further and re-enter the plain IC_FADD/FSUB/FMUL/FDIV, so
// on those two arms `f op= g` and `f = f op g` are the identical instruction sequence by
// construction.
//
// The one place the arms do NOT simply inherit the integer path is the WIDTH. The frontend
// emits these ICs with RT_F64 and then overwrites that field with CompoundStoreType's answer,
// which is derived from the lvalue; for every F64 destination it lands on RT_F64 or RT_I64,
// both eight bytes, but by coincidence rather than by anything stating that an F64 store is
// eight bytes. All four arms therefore pin RT_F64 for these four ICs, matching the
// reference's unconditional 8-byte fld/fsd by declaration.
//
// On the entry depth, nothing here is settled and nothing new is risked. The reference
// emitter has a second path for a right-hand side still in the accumulator, and
// HOLYC_IC_TRACE finds no shape that reaches it (a call, a literal, a sum, inside a
// condition, as an argument -- every one arrives at depth >= 2). Each arm does what it
// already does for the integer forms: arm64 and x86-64 tolerate the accumulator form, arm32
// and m68k refuse below depth 2. That is not a claim the accumulator branch is tested --
// since the two arms that refuse have a green corpus, it has apparently never run for an
// INTEGER either. It is only a claim that no NEW untested branch was written for this.
//
// Every operand is exact in binary, so the expected bits are the format's.
//
// A fully passing run returns 0x1FFFFF.
I64 Bits(F64 v);
F64 FId(F64 v);
F64 Acc(F64 x);
F64 g;

I64 main()
{
  I64 r = 0;
  F64 a;

  // ---- += : the expression's value AND the variable afterwards
  a = FId(10.0);
  r = r + (Bits(a += FId(0.25)) == 0x4024800000000000) * 1;        // 10.25, as an ARGUMENT
  r = r + (Bits(a) == 0x4024800000000000) * 2;                     // ... and it was STORED

  // ---- -= : both directions, because this is one of the two that can see a swapped order
  a = FId(10.0);
  a -= FId(0.25);
  r = r + (Bits(a) == 0x4023800000000000) * 4;                     // 9.75
  a = FId(0.25);
  a -= FId(10.0);
  r = r + (Bits(a) == 0xC023800000000000) * 8;                     // -9.75
  a = FId(10.0);
  r = r + (Bits(a -= FId(0.25)) == 0x4023800000000000) * 0x10;     // the pushed result

  // ---- *= : commutative, so what is tested is the opcode and the store
  a = FId(3.0);
  a *= FId(0.5);
  r = r + (Bits(a) == 0x3FF8000000000000) * 0x20;                  // 1.5
  a = FId(10.0);
  r = r + (Bits(a *= FId(0.25)) == 0x4004000000000000) * 0x40;     // 2.5
  r = r + (Bits(a) == 0x4004000000000000) * 0x80;                  // ... and stored

  // ---- /= : both directions again
  a = FId(3.0);
  a /= FId(0.5);
  r = r + (Bits(a) == 0x4018000000000000) * 0x100;                 // 6.0
  a = FId(0.5);
  a /= FId(4.0);
  r = r + (Bits(a) == 0x3FC0000000000000) * 0x200;                 // 0.125
  a = FId(10.0);
  r = r + (Bits(a /= FId(0.25)) == 0x4044000000000000) * 0x400;    // 40.0, pushed
  r = r + (Bits(a) == 0x4044000000000000) * 0x800;                 // ... and stored

  // ---- a GLOBAL destination, whose address is computed rather than a frame offset
  g = FId(10.0);
  g -= FId(0.25);
  r = r + (Bits(g) == 0x4023800000000000) * 0x1000;                // 9.75
  g = FId(3.0);
  g /= FId(0.5);
  r = r + (Bits(g) == 0x4018000000000000) * 0x2000;                // 6.0
  g = FId(2.0);
  r = r + (Bits(g *= FId(0.25)) == 0x3FE0000000000000) * 0x4000;   // 0.5, pushed
  r = r + (Bits(g) == 0x3FE0000000000000) * 0x8000;                // ... and stored

  // ---- a LITERAL right-hand side, which reaches the IC by a different route from a call
  a = FId(3.0);
  a -= 1.0;
  r = r + (Bits(a) == 0x4000000000000000) * 0x10000;               // 2.0
  a = FId(1.0);
  a -= 3.0;
  r = r + (Bits(a) == 0xC000000000000000) * 0x20000;               // -2.0

  // ---- chained, so the SECOND one reads what the first stored
  a = FId(10.0);
  a -= FId(0.25);
  a /= FId(0.25);
  r = r + (Bits(a) == 0x4043800000000000) * 0x40000;               // (10 - 0.25) / 0.25 = 39.0

  // ---- and applied twice to a global, for the same reason
  g = FId(4.0);
  g *= FId(0.25);
  g *= FId(0.25);
  r = r + (Bits(g) == 0x3FD0000000000000) * 0x80000;               // 4 * 0.25 * 0.25 = 0.25

  // ---- a PARAMETER as the destination. m68k is the arm this row is for: a parameter's slot
  // is rewritten by the prologue at the width the body reads it, and that width comes from a
  // walk over the ICs that address the slot. The F64 compound assignments had to be added to
  // that walk's list -- without this row nothing would have reached it.
  r = r + (Bits(Acc(FId(10.0))) == 0x4023800000000000) * 0x100000;  // 10 - 0.25 = 9.75

  return r;
}

F64 Acc(F64 x)
{
  x -= 0.25;
  return x;
}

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
