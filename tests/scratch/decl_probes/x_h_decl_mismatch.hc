// Unit H: does a HolyC body whose RETURN TYPE or ARITY differs from its `_extern` declaration
// still claim the name and behave?
//
// 3ap measured declaration KIND (_extern / _intern / none) and found it makes no difference.
// It did not measure a body that DISAGREES with its declaration, which is exactly what the next
// X2a conversions need: Kernel/StrA.HC declares
//     _extern _STRCPY   U0 StrCpy(U8 *dst, U8 *src);          <- U0, but the asm returns dst
//     _extern _STRMATCH U8 *StrMatch(U8 *needle, U8 *hay);    <- 2 params, every call passes 3
// and bootstrap/seed/str.hc's bodies (the source being copied) return U8* and take a third
// `I64 flags = 0`. Either the declarations get edited or the mismatch is harmless; this says which.
//
// 0x7 = a body overrides its declaration's return type AND its arity, both call forms working.
_extern _PROBE1 U0 P1(U8 *a);
_extern _PROBE2 U8 *P2(U8 *x, U8 *y);

U8 *P1(U8 *a)
{
  return a;
}

U8 *P2(U8 *x, U8 *y, I64 f = 0)
{
  f = f;
  x = x;
  return y;
}

I64 main()
{
  U8 buf[8];
  I64 res;

  buf[0] = 'z';
  res = 0;

  // 0x1 the body's U8* return survives a U0 declaration
  if (P1(buf) == buf)
    res = res + 1;
  // 0x2 a 2-argument call, as the declaration describes, into a 3-parameter body
  if (P2(buf, buf + 1) == buf + 1)
    res = res + 2;
  // 0x4 and a 3-argument call, as every real call site writes it
  if (P2(buf, buf + 1, 7) == buf + 1)
    res = res + 4;
  return res;
}
