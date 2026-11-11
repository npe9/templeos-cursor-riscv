// THE PARAMETER SHAPES AN IC SCAN CANNOT INFER, AND A DECLARED TYPE CAN.
//
// A parameter is an ordinary frame object, so `&p` is an ordinary address -- on four of the
// five arms. On the big-endian one it is a question the M8 prologue has to answer: the caller
// pushed an 8-byte slot, the body addresses a narrow parameter at its own width, and the two
// do not overlap there, so m68k's prologue has to know each parameter's WIDTH.
//
// IT USED TO READ THAT OFF THE ICs THAT ADDRESS THE SLOT, and this file was the limit that
// came with it: `&p` tells a scan nothing, because the pointee width lives with the
// dereference and not with the address. m68k refused the whole file by name. It now reads
// the width the frontend DECLARED (`CHashFun.param_raw_type[]`, reached through `IC_ENTER`),
// so every row here runs on all five arms -- and the scan is kept as a second route that
// must agree with it.
//
// The rows below are the shapes that separate the two: each is answered by a declaration and
// by no access in the body. The file stays separate from x_params.hc because that is where it
// started, and because a refusal is per COMPILATION UNIT -- if a sixth arm arrives that can
// only do the easy shapes, one file refusing and the other not is more information than one
// file refusing.
//
// A fully passing run returns 0x1F.
//
// The rows are chosen so a pointer that merely POINTS somewhere plausible is not enough: each
// writes through the pointer and then reads the parameter by name, so the two spellings must
// name the same storage.
I64 AddrOf(I64 v);
I64 AddrTwice(I64 a, I64 bb);
I64 AddrNarrow(U8 v);
I64 Bump(I64 *q);
I64 ViaCallee(I64 v);
U8 NarrowCompound(U8 v, U8 a, U8 b);

I64 main()
{
  I64 r = 0;

  // Written through the pointer, read by name
  r = r + (AddrOf(10) == 15) * 1;

  // TWO parameters, so a pointer that always lands on the first one is visible. Both get
  // 100 added through the pointer, so the sum is 200 + 107 -- an arithmetic slip here read as
  // 0x0D instead of 0x0F and arm32 AGREED with it, which is what a differential cannot catch.
  r = r + (AddrTwice(100, 7) == 307) * 2;

  // A NARROW parameter's address: the pointee width is the dereference's, and the object is
  // one byte, so writing 0x1FF through it must leave 0xFF behind
  r = r + (AddrNarrow(1) == 0xFF) * 4;

  // The address handed to ANOTHER function, which writes through it -- the frame slot has to
  // outlive the call and be the same storage the caller reads back
  r = r + (ViaCallee(41) == 42) * 8;

  // A NARROW PARAMETER READ-MODIFY-WRITTEN BY A COMPOUND EXPRESSION. No `&` in sight: the
  // scan refused this one too, because the right-hand side `a + b` sits between the address
  // and the access that carries the width, and the scan ends at the first IC it cannot
  // classify. A declaration answers it. 0xF0 + 0x30 + 0x40 wraps to 0x60 in one byte, so a
  // slot that is secretly wider than a byte returns 0x160 and fails.
  r = r + (NarrowCompound(0xF0, 0x30, 0x40) == 0x60) * 0x10;

  return r;
}

U8 NarrowCompound(U8 v, U8 a, U8 b)
{
  v += a + b;
  return v;
}

I64 AddrOf(I64 v)
{
  I64 *q;
  q = &v;
  *q = *q + 5;
  return v;
}

I64 AddrTwice(I64 a, I64 bb)
{
  I64 *q;
  q = &bb;
  *q = *q + 100;
  q = &a;
  *q = *q + 100;
  return a + bb;
}

I64 AddrNarrow(U8 v)
{
  U8 *q;
  q = &v;
  *q = 0x1FF;
  return v;
}

I64 Bump(I64 *q)
{
  *q = *q + 1;
  return 0;
}

I64 ViaCallee(I64 v)
{
  Bump(&v);
  return v;
}
