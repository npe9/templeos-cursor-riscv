// A PARAMETER THAT IS WRITTEN, and the one place M8 left unmeasured.
//
// x_call_args.hc proves a parameter ARRIVES correctly. Nothing proved what happens when the
// body then MODIFIES it -- every other case in this suite does its read-modify-write on a
// local in `main()`, so a backend could reach the whole corpus while refusing, or silently
// mangling, every function that writes to its own parameter. That is not a hypothetical gap:
// on the big-endian arm the incoming 8-byte argument slot and the narrow parameter object the
// body addresses DO NOT OVERLAP, so the prologue has to convert, and the conversion needs the
// parameter's width (be_m68k.c, KParamWidth).
//
// EVERY NARROW VALUE HERE HAS A LOW BYTE DISTINCT FROM ITS SIGN FILL. A big-endian prologue
// that copies the slot blind hands the body the slot's TOP byte, which is 0 for every small
// positive number -- so a corpus of 1, 2 and 3 passes it. 0x5A, 0x5A5A and 0x5A5A5A5A do not.
//
// THE ADDRESS-TAKEN SHAPE IS IN x_params_addr.hc AND NOT HERE, on purpose. A prologue that
// infers a width from the IC stream cannot resolve `&param`, and it refuses the WHOLE
// COMPILATION UNIT when it cannot -- so one such function in this file would leave everything
// above unmeasured on the only arm that needs it measured. Two files, one refusal.
//
// AND THE I64 ROWS CROSS 2^32 UPWARD. The pair arms carry an I64 in two registers and the
// corpus's existing `k--` only ever reached -1, which exercises the borrow; `0xFFFFFFFF + 1`
// is the carry in the other direction, and a `++` that forgets it prints 0 for the high half.
I64 IncU8(U8 v);
I64 IncU8Wrap(U8 v);
I64 DecI8(I8 v);
I64 AddI16(I16 v, I64 d);
I64 SubI32(I32 v, I64 d);
I64 AddU32(U32 v, I64 d);
I64 BigInc(I64 v);
I64 BigAdd(I64 v, I64 d);
I64 Reassign(I64 a, I64 b);
I64 SetU8(U8 v);
I64 Mix(U8 a, I64 b, I16 c);
I64 TruncU8(U8 v);
I64 CountDown(U8 n);
I64 SkipU8(U8 unused, I64 v);
U0 EmptyU8(U8 n, I64 c = 1);

I64 main()
{
  I64 r = 0;

  // ++ and -- on a narrow parameter, including both wraps at the parameter's OWN width
  r = r + (IncU8(0x5A) == 0x5B) * 1;
  r = r + (IncU8Wrap(0xFF) == 0) * 2;
  r = r + (DecI8(-128) == 127) * 4;

  // op= on a narrow parameter, at three widths, each with a 0x5A pattern
  r = r + (AddI16(0x5A5A, 1) == 0x5A5B) * 8;
  r = r + (SubI32(-2147483648, 1) == 2147483647) * 0x10;
  r = r + (AddU32(0x5A5A5A5A, 1) == 0x5A5A5A5B) * 0x20;

  // The 64-bit carry, upward, through both spellings
  r = r + (BigInc(0xFFFFFFFF) == 0x100000000) * 0x40;
  r = r + (BigAdd(0xFFFFFFFF, 1) == 0x100000000) * 0x80;

  // A plain assignment to a parameter -- a different IC from the two above, and the one the
  // optimiser does NOT fuse, so it is the shape that reads the frame slot directly
  r = r + (Reassign(1, 41) == 42) * 0x100;
  r = r + (SetU8(7) == 0xAB) * 0x200;

  // THREE WIDTHS IN ONE FUNCTION, so a prologue that picks one width for the whole frame is
  // wrong about two of them
  r = r + (Mix(0x5A, 0x100000000, 0x1234) == 0x10000128E) * 0x400;

  // A narrow parameter handed a value too wide for it: the callee sees it TRUNCATED
  r = r + (TruncU8(0x1FF) == 0xFF) * 0x800;

  // Post-decrement of a narrow parameter as a loop condition: it runs three times and the
  // last decrement wraps 0 to 255 at the parameter's own width
  r = r + (CountDown(3) == 3) * 0x1000;

  // A narrow parameter the body NEVER READS. The scan has no access to measure, so only the
  // declaration speaks; m68k used to compare its "nothing read it, copy 8" default against
  // the declared U8 as if the body had read it at 8 bytes, and refuse the unit (the kernel's
  // empty `MPInt(U8 num, ...)`). The live parameter after it must still arrive intact.
  EmptyU8(0x5A);
  r = r + (SkipU8(0x5A, 0x77) == 0x77) * 0x2000;

  return r;
}

I64 IncU8(U8 v)
{
  v++;
  return v;
}

I64 IncU8Wrap(U8 v)
{
  v++;
  return v;
}

I64 DecI8(I8 v)
{
  v--;
  return v;
}

I64 AddI16(I16 v, I64 d)
{
  v += d;
  return v;
}

I64 SubI32(I32 v, I64 d)
{
  v -= d;
  return v;
}

I64 AddU32(U32 v, I64 d)
{
  v += d;
  return v;
}

I64 BigInc(I64 v)
{
  v++;
  return v;
}

I64 BigAdd(I64 v, I64 d)
{
  v += d;
  return v;
}

I64 Reassign(I64 a, I64 b)
{
  a = b + 1;
  return a;
}

I64 SetU8(U8 v)
{
  v = 0xAB;
  return v;
}

I64 Mix(U8 a, I64 b, I16 c)
{
  return a + b + c;
}

I64 TruncU8(U8 v)
{
  return v;
}

I64 CountDown(U8 n)
{
  I64 t;
  t = 0;
  while (n--)
    t++;
  return t;
}

I64 SkipU8(U8 unused, I64 v)
{
  return v;
}

U0 EmptyU8(U8 n, I64 c = 1)
{
}
