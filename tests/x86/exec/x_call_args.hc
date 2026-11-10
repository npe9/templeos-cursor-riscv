// PASSING ARGUMENTS ON A 32-BIT ARM: the layout M8 introduces, and the two ways it goes wrong.
//
// `x_call.hc` already covers calls with arguments -- and it refused on arm32 and m68k at
// IC_ENTER, so on those arms NONE of it ran. This case exists because the convention M8 adds
// has two failure modes that a corpus of small positive I64 arguments cannot see:
//
//   1. THE BLOCK READ BACKWARDS. The eval stack pushes argument 0 first and grows down, so
//      argument i is the (n-1-i)th slot up from fp. Swap that and every call with
//      interchangeable arguments still passes. So every multi-argument row here is ASYMMETRIC:
//      `a - b - c`, never `a + b + c`.
//
//   2. THE SLOT COPIED BLIND. The caller pushes 8 bytes per argument; the body reads a NARROW
//      parameter with a typed access at the slot's own address. Little-endian puts the low byte
//      there, so arm32 copies 8 bytes for every width. BIG-ENDIAN PUTS THE TOP BYTE THERE, so
//      m68k's prologue must store at the parameter's own width. The narrow rows below are what
//      tells those two apart -- and they use values whose LOW BYTE DIFFERS FROM THE FILL
//      (-128, 0x5A, 0x5A5A), never -1: every byte of -1 is 0xFF, so a blind copy on a
//      big-endian arm returns -1 correctly and proves nothing.
//
// NOT IN THIS CASE, ON PURPOSE: a parameter whose ADDRESS IS TAKEN. m68k's prologue refuses it
// by name, because the width it would need lives in the pointee type and the IC that takes the
// address does not carry it -- correct for an 8-byte parameter, silently wrong for a narrow
// one, and nothing in the IC stream distinguishes them. A refusal inside a shared case would
// cost the other sixteen rows on that arm, so it is checked by hand instead. The same goes for
// nine parameters, which refuses by name on both pair arms (the frontend lays argument 9 in a
// second block at positive fp offsets).
//
// A fully passing run returns 0xFFFF.
I64 Id1(I64 a);
I64 Sub2(I64 a, I64 b);
I64 Weigh3(I64 a, I64 b, I64 c);
I64 N8(I8 a);
I64 N8u(U8 a);
I64 N16(I16 a);
I64 N16u(U16 a);
I64 N32(I32 a);
I64 N32u(U32 a);
I64 Mixed(I8 a, I64 b, U16 c, I32 d);
I64 WithLocals(I64 a, I64 b);
I64 Six(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f);
I64 Rec2(I64 n, I64 acc);
I64 Assigned(U8 a, I64 b);
I64 SecondOnly(I64 a, I64 b);

I64 main()
{
  I64 r = 0;

  // ONE argument, BOTH HALVES significant: a pair arm that moves only the low register
  // returns a plausible small number for every value under 2^32.
  r = r + (Id1(0x1122334455667788) == 0x1122334455667788) * 0x1;

  // TWO, asymmetric: a reversed block gives 7 - 100 = -93.
  r = r + (Sub2(100, 7) == 93) * 0x2;

  // THREE, asymmetric AND with a wide first argument, so order and width fail differently.
  r = r + (Weigh3(0x1122334455667788, 2, 3) == 0x1122334455667783) * 0x4;

  // NARROW PARAMETERS, each with its type's sign bit set or its low byte distinct from the
  // fill. -128 is 0xFFFFFFFFFFFFFF80: the low byte is 0x80 and every other byte is 0xFF, so
  // a copy that lands the WRONG byte returns -1, not -128.
  r = r + (N8(-128) == -128) * 0x8;
  r = r + (N8u(0x5A) == 0x5A) * 0x10;
  r = r + (N16(-32768) == -32768) * 0x20;
  r = r + (N16u(0x5A5A) == 0x5A5A) * 0x40;
  r = r + (N32(-2147483648) == -2147483648) * 0x80;
  r = r + (N32u(0x5A5A5A5A) == 0x5A5A5A5A) * 0x100;

  // MIXED WIDTHS IN ONE CALL: every parameter is a different width, so a prologue that picks
  // ONE width for the whole block -- the easiest wrong fix -- fails here and nowhere else.
  r = r + (Mixed(-128, 0x1122334455667788, 0x5A5A, -2147483648) == 1) * 0x200;

  // A CALLEE WITH LOCALS: the parameter slots and the locals share one frame, and an offset
  // computed against the wrong frame size lands a parameter on top of a local.
  r = r + (WithLocals(1000, 7) == 1993) * 0x400;

  // SIX, asymmetric throughout. Six and not eight because x86-64's SysV ABI has six
  // argument registers and this port's x86 backend refuses a seventh BY NAME -- a refusal
  // inside a shared case would cost that arm all sixteen rows, so seven and eight live in
  // x_call_args8.hc, which x86-64 refuses and the other four run.
  r = r + (Six(100000000, 7000000, 600000, 50000, 4000, 300) == 92345700) * 0x800;

  // RECURSION WITH TWO ARGUMENTS: the block must be popped by the CALLER, or the eval stack
  // drifts one slot per level and the fourth call reads a parameter from nowhere.
  r = r + (Rec2(10, 0) == 55) * 0x1000;

  // A CALL AS AN ARGUMENT: the inner call pushes and pops inside the outer call's own block.
  r = r + (Sub2(Sub2(100, 7), 3) == 90) * 0x2000;

  // A NARROW PARAMETER WRITTEN BEFORE IT IS READ: the body's own store, not the prologue's,
  // decides the final value, and both must agree about where the byte lives.
  r = r + (Assigned(0x5A, 9) == 0x5A37) * 0x4000;

  // A PARAMETER THAT IS NEVER READ: unobservable on its own, so the row observes the OTHER
  // one. A prologue that writes parameter 0 to the wrong slot overwrites parameter 1.
  r = r + (SecondOnly(0x1122334455667788, 42) == 42) * 0x8000;

  return r;
}

I64 Id1(I64 a)
{
  return a;
}

I64 Sub2(I64 a, I64 b)
{
  return a - b;
}

I64 Weigh3(I64 a, I64 b, I64 c)
{
  return a - b - c;
}

I64 N8(I8 a)
{
  return a;
}

I64 N8u(U8 a)
{
  return a;
}

I64 N16(I16 a)
{
  return a;
}

I64 N16u(U16 a)
{
  return a;
}

I64 N32(I32 a)
{
  return a;
}

I64 N32u(U32 a)
{
  return a;
}

I64 Mixed(I8 a, I64 b, U16 c, I32 d)
{
  // Each term is 1 only when that parameter arrived whole, so the sum is 4 and the row is 1.
  // Written as four comparisons rather than one arithmetic combination, because a sum lets two
  // wrong parameters cancel.
  I64 n = 0;
  n = n + (a == -128);
  n = n + (b == 0x1122334455667788);
  n = n + (c == 0x5A5A);
  n = n + (d == -2147483648);
  return n == 4;
}

I64 WithLocals(I64 a, I64 b)
{
  I64 x, y, z;
  x = a + 1000;
  y = b - 7;
  z = x + y;
  return z - b;
}

I64 Six(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f)
{
  return a - b - c - d - e - f;
}

I64 Rec2(I64 n, I64 acc)
{
  if (n <= 0)
    return acc;
  return Rec2(n - 1, acc + n);
}

I64 Assigned(U8 a, I64 b)
{
  I64 seen = a;
  a = 0x2E;
  return seen * 0x100 + a + b;
}

I64 SecondOnly(I64 a, I64 b)
{
  return b;
}
