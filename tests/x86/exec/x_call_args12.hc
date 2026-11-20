// NINE TO THIRTEEN ARGUMENTS -- the second parameter block.
//
// The frontend gives parameters 0-7 one frame slot each and lays argument 9 onward in a SECOND
// block at POSITIVE fp offsets: argument 9 at fp+0, argument 10 at fp+8, and so on, where the
// caller left them (host/compiler.c EmitPrepareGt8CallArgs puts argument 9 at 0(sp) at the
// call). rv64 and rv32 compile that today. x86-64, arm64, arm32 and m68k refuse n > 8 by name,
// and the REPL image needs it: 35 of its functions take 9 to 13 parameters (GrLine3 is the
// first an arm meets), so this case is what each arm must pass to get past that refusal.
//
// THIS FILE REFUSES WHOLE on an arm that does not lower the block, which is the point: it is
// the boundary x_call_args8.hc stops at.
//
// EVERY STACK POSITION HOLDS A DISTINCT VALUE AND EVERY ROW COUNTS POSITIONS, never sums
// them, so a block read one slot off, backwards, or from the wrong base fails a row instead
// of cancelling. The narrow values have low bytes distinct from their sign fill, because a
// big-endian arm that addresses a narrow stack parameter in place reads the slot's TOP byte,
// which is 0 for a small positive number.
//
// A fully passing run returns 0x1FFF.
I64 Nine(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i);
I64 Thirteen(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i, I64 j, I64 k,
             I64 l, I64 m);
I64 NarrowStack(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, U8 i, I16 j, I32 k,
                U32 l, I8 m);
I64 F64Stack(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, F64 x, I64 j);
I64 WriteStack(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i, U8 j);
I64 AddrStack(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i, I64 j);
I64 Defaults(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i = 0x5A09,
             I64 j = 0x5A0A);
I64 LocalAddr();

I64 main()
{
  I64 r = 0, k, before, after;
  I64 (*fp)();

  // One stack argument, then the most the REPL image uses (13).
  r = r + (Nine(1, 2, 3, 4, 5, 6, 7, 8, 0x5A09) == 9) * 0x1;
  r = r + (Thirteen(1, 2, 3, 4, 5, 6, 7, 8, 0x5A09, 0x5A0A, 0x5A0B, 0x5A0C, 0x5A0D) == 13) * 0x2;

  // Narrow stack parameters at four widths and both signs.
  r = r + (NarrowStack(1, 2, 3, 4, 5, 6, 7, 8, 0x5A, -0x5A5A, -0x5A5A5A5A, 0xA5A5A5A5, -0x5A) ==
           5) * 0x4;

  // An I64 above 2^32 in a stack slot: the pair arms carry it in two halves.
  r = r + (Nine(1, 2, 3, 4, 5, 6, 7, 8, 0x1122334455667788) == 8) * 0x8;

  // An F64 in a stack slot, with an integer after it.
  r = r + (F64Stack(1, 2, 3, 4, 5, 6, 7, 8, 2.5, 0x5A0A) == 2) * 0x10;

  // A stack parameter WRITTEN by the body (++ on an I64, and on a narrow one that wraps).
  r = r + (WriteStack(1, 2, 3, 4, 5, 6, 7, 8, 0xFFFFFFFF, 0xFF) == 2) * 0x20;

  // A stack parameter whose ADDRESS is taken, read and written through it.
  r = r + (AddrStack(1, 2, 3, 4, 5, 6, 7, 8, 0x5A09, 0x5A0A) == 3) * 0x40;

  // Called with live values on the eval stack, on both sides of a binary operator.
  r = r + (1000 + Nine(1, 2, 3, 4, 5, 6, 7, 8, 0x5A09) - Nine(1, 2, 3, 4, 5, 6, 7, 8, 0x5A09) ==
           1000) * 0x80;

  // Through a pointer.
  fp = &Thirteen;
  r = r + (fp(1, 2, 3, 4, 5, 6, 7, 8, 0x5A09, 0x5A0A, 0x5A0B, 0x5A0C, 0x5A0D) == 13) * 0x100;

  // Nested: a nine-argument call as the ninth argument of another.
  r = r + (Nine(1, 2, 3, 4, 5, 6, 7, 8, Nine(1, 2, 3, 4, 5, 6, 7, 8, 0x5A09) + 0x5A00) == 9) *
      0x200;

  // Default values in stack positions (GrLine3's shape: step=1, start=0 are its 8th and 9th).
  r = r + (Defaults(1, 2, 3, 4, 5, 6, 7, 8) == 10) * 0x400;
  r = r + (Defaults(1, 2, 3, 4, 5, 6, 7, 8, 0x5A09, 0x5A0A) == 10) * 0x800;

  // THE CALLER'S CLEANUP. A wrong pop size drifts sp by a constant per call, which every value
  // row above is blind to; a local's address after many calls shows it.
  before = LocalAddr;
  for (k = 0; k < 64; k++)
    Thirteen(1, 2, 3, 4, 5, 6, 7, 8, 0x5A09, 0x5A0A, 0x5A0B, 0x5A0C, 0x5A0D);
  after = LocalAddr;
  r = r + (before == after) * 0x1000;

  return r;
}

I64 Nine(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i)
{
  I64 n = 0;
  n = n + (a == 1);
  n = n + (b == 2);
  n = n + (c == 3);
  n = n + (d == 4);
  n = n + (e == 5);
  n = n + (f == 6);
  n = n + (g == 7);
  n = n + (h == 8);
  n = n + (i == 0x5A09);
  return n;
}

I64 Thirteen(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i, I64 j, I64 k,
             I64 l, I64 m)
{
  I64 n = 0;
  n = n + (a == 1);
  n = n + (b == 2);
  n = n + (c == 3);
  n = n + (d == 4);
  n = n + (e == 5);
  n = n + (f == 6);
  n = n + (g == 7);
  n = n + (h == 8);
  n = n + (i == 0x5A09);
  n = n + (j == 0x5A0A);
  n = n + (k == 0x5A0B);
  n = n + (l == 0x5A0C);
  n = n + (m == 0x5A0D);
  return n;
}

I64 NarrowStack(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, U8 i, I16 j, I32 k,
                U32 l, I8 m)
{
  I64 n = 0;
  n = n + (i == 0x5A);
  n = n + (j == -0x5A5A);
  n = n + (k == -0x5A5A5A5A);
  n = n + (l == 0xA5A5A5A5);
  n = n + (m == -0x5A);
  return n;
}

I64 F64Stack(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, F64 x, I64 j)
{
  I64 n = 0;
  n = n + (x * 2.0 == 5.0);
  n = n + (j == 0x5A0A);
  return n;
}

I64 WriteStack(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i, U8 j)
{
  I64 n = 0;
  i++;
  j++;
  n = n + (i == 0x100000000);
  n = n + (j == 0);
  return n;
}

I64 AddrStack(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i, I64 j)
{
  I64 n = 0;
  I64 *p;
  p = &j;
  n = n + (*p == 0x5A0A);
  *p = 0x77;
  n = n + (j == 0x77);
  n = n + (i == 0x5A09);
  return n;
}

I64 Defaults(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i = 0x5A09,
             I64 j = 0x5A0A)
{
  I64 n = 0;
  n = n + (a == 1);
  n = n + (b == 2);
  n = n + (c == 3);
  n = n + (d == 4);
  n = n + (e == 5);
  n = n + (f == 6);
  n = n + (g == 7);
  n = n + (h == 8);
  n = n + (i == 0x5A09);
  n = n + (j == 0x5A0A);
  return n;
}

I64 LocalAddr()
{
  I64 x = 0;
  return &x;
}
