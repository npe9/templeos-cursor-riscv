// `(expr)->member`: a parenthesised pointer expression on the left of ->. The parens already
// yield the pointer VALUE; the arrow must add the member offset and load once. Before the fix the
// host parser loaded through `(p - 1)` a second time (it only skipped that load when the last IC
// happened to be an IC_DEREF), which is what made the guest compiler's PrsVarInit fault on
// `(tmpc-1)->raw_type` for every top-level `I64 *g = 0;`.
class CPair
{
  I64 a;
  U8 b;
};
CPair g_arr[3];
CPair *g_ptr;
I64 ArrowPlain(CPair *p)
{
  CPair *q = p - 1;
  return q->b;
}

I64 ArrowParen0(CPair *p)
{
  return (p)->b;
}

I64 ArrowParenSub(CPair *p)
{
  return (p - 1)->b;
}

I64 ArrowParenAdd(CPair *p)
{
  return (p + 1)->b;
}

I64 ArrowCast(I64 x)
{
  return ((CPair *)x)->b;
}

I64 ArrowStar(CPair **pp)
{
  return (*pp)->b;
}

I64 ArrowTernary(CPair *p, I64 c)
{
  return (c ? p - 1 : p + 1)->b;
}

I64 ArrowArray()
{
  return (g_arr)->b;
}

I64 ArrowStore(CPair *p)
{
  (p - 1)->b = 42;
  return g_arr[0].b;
}

I64 main()
{
  I64 n = 0;
  g_arr[0].a = 0x1111;
  g_arr[0].b = 7;
  g_arr[1].a = 0x2222;
  g_arr[1].b = 9;
  g_arr[2].a = 0x3333;
  g_arr[2].b = 11;
  g_ptr = &g_arr[1];
  n = n + (ArrowPlain(&g_arr[1]) == 7) * 1;
  n = n + (ArrowParen0(&g_arr[1]) == 9) * 2;
  n = n + (ArrowParenSub(&g_arr[1]) == 7) * 4;
  n = n + (ArrowParenAdd(&g_arr[1]) == 11) * 8;
  n = n + (ArrowCast(&g_arr[2]) == 11) * 0x10;
  n = n + (ArrowStar(&g_ptr) == 9) * 0x20;
  n = n + (ArrowTernary(&g_arr[1], 1) == 7) * 0x40;
  n = n + (ArrowTernary(&g_arr[1], 0) == 11) * 0x80;
  n = n + (ArrowArray == 7) * 0x100;
  n = n + (ArrowStore(&g_arr[1]) == 42) * 0x200;
  return n;
}
