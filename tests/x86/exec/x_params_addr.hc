// THE ADDRESS OF A PARAMETER, which is the shape that cannot be inferred.
//
// A parameter is an ordinary frame object, so `&p` is an ordinary address -- on four of the
// five arms. On the big-endian one it is the question the M8 prologue cannot answer: the
// caller pushed an 8-byte slot, the body addresses a narrow parameter at its own width, and
// the two do not overlap there, so m68k's prologue has to know each parameter's WIDTH. It
// reads that off the ICs that address the slot, and `&p` tells it nothing: the pointee width
// lives with the dereference, not with the address.
//
// SO THIS FILE IS EXPECTED TO BE REFUSED BY NAME ON m68k, and to run everywhere else. That is
// the honest shape of the limit -- not a wrong answer, and not a silent one. It lives apart
// from x_params.hc because a refusal is per COMPILATION UNIT: one function like these would
// take every other parameter row down with it on the one arm that needs them.
//
// The rows are chosen so a pointer that merely POINTS somewhere plausible is not enough: each
// writes through the pointer and then reads the parameter by name, so the two spellings must
// name the same storage.
I64 AddrOf(I64 v);
I64 AddrTwice(I64 a, I64 bb);
I64 AddrNarrow(U8 v);
I64 Bump(I64 *q);
I64 ViaCallee(I64 v);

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

  return r;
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
