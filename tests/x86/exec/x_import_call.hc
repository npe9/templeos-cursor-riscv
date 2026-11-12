// IC_CALL_INDIRECT2 -- a call to a NAMED function this unit has no body for, which the parser
// routes through an import slot. 157 occurrences in the REPL image, the largest single IC the
// four arms did not lower.
//
// WHY THIS FILE CAN EXIST AT ALL. The previous increment recorded this IC as UNTESTABLE with
// this harness and lowered try/throw instead: the oracle links each blob with
// `objcopy -I binary`, so the image has no symbols and nothing can fill an import slot. That
// is true and it is beside the point. The slot is not a linker artifact -- it is AN ORDINARY
// GLOBAL named __imp_<Fn>, created and hash-added beside the function by host/parser.c, so
// SOURCE CAN NAME IT and a kernel-free fixture plants it itself. One assignment is the whole
// difference between "needs a new harness" and "needs a normal lowering".
//
// A fully passing run returns 0x3FFF.
//
// THE ARGUMENT COUNTS ARE NOT DECORATION. x86-64 passes six arguments in registers and the
// rest on the stack (X86_NARG), and above that boundary the backend has to MOVE THE TARGET
// out of SCR0, because SCR0 is what carries each stack argument. Rows 0x8/0x10/0x20 sit at 6,
// 7 and 8 deliberately: a lowering that forgets the move passes every row below six and calls
// through a stack argument above it. Every multi-argument row weights its parameters by
// distinct powers of two, so a permuted argument list is a wrong ANSWER and not a lucky sum.

extern I64 Zero();
extern I64 One(I64 a);
extern I64 Two(I64 a, I64 b);
extern I64 Six(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f);
extern I64 Seven(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g);
extern I64 Eight(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h);
extern I64 Swap();

I64 RZero()  { return 0x5A5A; }
I64 ROne(I64 a) { return a + 0x100; }
I64 RTwo(I64 a, I64 b) { return a * 2 + b; }
I64 RSix(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f)
{ return a + b * 2 + c * 4 + d * 8 + e * 16 + f * 32; }
I64 RSeven(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g)
{ return a + b * 2 + c * 4 + d * 8 + e * 16 + f * 32 + g * 64; }
I64 REight(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h)
{ return a + b * 2 + c * 4 + d * 8 + e * 16 + f * 32 + g * 64 + h * 128; }
I64 SwapA()  { return 0x11; }
I64 SwapB()  { return 0x22; }

I64 main()
{
  I64 r = 0;
  I64 i;
  I64 acc;
  I64 deep;

  __imp_Zero  = &RZero;
  __imp_One   = &ROne;
  __imp_Two   = &RTwo;
  __imp_Six   = &RSix;
  __imp_Seven = &RSeven;
  __imp_Eight = &REight;

  // ── the slot is read, and the call lands where it was pointed ─────────────────────────
  if (Zero() == 0x5A5A)                        r |= 0x0001;
  if (One(7) == 0x107)                         r |= 0x0002;
  if (Two(0x10, 3) == 0x23)                    r |= 0x0004;

  // ── the x86 register/stack boundary, from below it to two past it ─────────────────────
  if (Six(1, 1, 1, 1, 1, 1) == 63)             r |= 0x0008;
  if (Seven(1, 1, 1, 1, 1, 1, 1) == 127)       r |= 0x0010;
  if (Eight(1, 1, 1, 1, 1, 1, 1, 1) == 255)    r |= 0x0020;

  // ── and the same three with DISTINCT arguments, which is what catches a permutation ───
  // 1+2*2+3*4+4*8+5*16+6*32 = 1+4+12+32+80+192 = 321
  if (Six(1, 2, 3, 4, 5, 6) == 321)            r |= 0x0040;
  // ... + 7*64 = 321 + 448 = 769
  if (Seven(1, 2, 3, 4, 5, 6, 7) == 769)       r |= 0x0080;
  // ... + 8*128 = 769 + 1024 = 1793
  if (Eight(1, 2, 3, 4, 5, 6, 7, 8) == 1793)   r |= 0x0100;

  // ── the result is a VALUE, not just something to compare ──────────────────────────────
  acc = One(1) + Two(2, 3) * 2;                // 0x101 + (4+3)*2 = 257 + 14 = 271
  if (acc == 271)                              r |= 0x0200;

  // ── nested: an import call supplying an argument to an import call ────────────────────
  if (Two(One(0), Zero()) == 0x100 * 2 + 0x5A5A) r |= 0x0400;

  // ── the slot is re-read, not baked in: repoint it and call again ──────────────────────
  __imp_Swap = &SwapA;
  if (Swap() == 0x11) {
    __imp_Swap = &SwapB;
    if (Swap() == 0x22)                        r |= 0x0800;
  }

  // ── in a loop, where a lowering that leaks the eval stack per call runs away ──────────
  acc = 0;
  i = 0;
  while (i < 64) { acc = acc + One(0); i++; }
  if (acc == 0x100 * 64)                       r |= 0x1000;

  // ── and the eval stack still adds up afterwards ───────────────────────────────────────
  // Same shape x_try.hc uses: a lowering that mis-counts the argument block or forgets that
  // nothing was pushed for the target lands these on the wrong slots.
  deep = ((1 + 2) * (3 + 4)) + ((5 + 6) * (7 + 8)) + ((2 + 3) * (4 + 5));
  if (deep == 231)                             r |= 0x2000;

  return r;
}
