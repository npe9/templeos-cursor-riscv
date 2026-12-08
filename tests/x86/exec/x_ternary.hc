// `c ? a : b` in value position. The guest front end lowers it as a branch and a hidden frame
// temp (Compiler/PrsExp.HC, PrsTernaryRef): these rows hold what that lowering must keep -- an
// outer operand pending across the branch, call and varargs arguments, the arm NOT taken never
// running, nesting, an assignment's lval pending, F64 and mixed arms, and a condition made of
// operators that bind tighter than an assignment.
I64 g_hits;
I64 Bump(I64 by)
{
  g_hits = g_hits + by;
  return by;
}

I64 Sub3(I64 a, I64 b, I64 c)
{
  return a * 100 + b * 10 + c;
}

I64 SumV(...)
{
  I64 i, s = 0;
  for (i = 0; i < argc; i++)
    s = s + argv[i];
  return s;
}

I64 Pend(I64 n, I64 c)
{
  return n + (c ? 3 : 5) * 2;
}

I64 Args(I64 c)
{
  return Sub3(1, c ? 2 : 3, c ? 4 : 5);
}

I64 Vargs(I64 c)
{
  return SumV(1, c ? 10 : 20, 100);
}

I64 Lazy(I64 c)
{
  g_hits = 0;
  c ? Bump(1) : Bump(10);
  return g_hits;
}

I64 Chain(I64 c1, I64 c2)
{
  return c1 ? 1 : c2 ? 2 : 3;
}

I64 Inner(I64 c1, I64 c2)
{
  return c1 ? (c2 ? 4 : 5) : 6;
}

I64 Assign(I64 c)
{
  I64 x = 7;
  x = c ? x + 1 : x - 1;
  return x;
}

I64 Cond(I64 a, I64 b)
{
  return a > 2 && b < 5 ? 0x11 : 0x22;
}

F64 FArm(I64 c)
{
  return c ? 1.5 : 2.25;
}

I64 InIf(I64 c, I64 a, I64 b)
{
  if (c ? a : b)
    return 1;
  return 2;
}

I64 main()
{
  I64 n = 0;
  F64 f;
  n = n + (Pend(1, 1) == 7) * 1;
  n = n + (Pend(1, 0) == 11) * 2;
  n = n + (Args(1) == 124) * 4;
  n = n + (Args(0) == 135) * 8;
  n = n + (Vargs(1) == 111) * 0x10;
  n = n + (Vargs(0) == 121) * 0x20;
  n = n + (Lazy(1) == 1) * 0x40;
  n = n + (Lazy(0) == 10) * 0x80;
  n = n + (Chain(1, 0) == 1) * 0x100;
  n = n + (Chain(0, 1) == 2) * 0x200;
  n = n + (Chain(0, 0) == 3) * 0x400;
  n = n + (Inner(1, 0) == 5) * 0x800;
  n = n + (Inner(0, 1) == 6) * 0x1000;
  n = n + (Assign(1) == 8) * 0x2000;
  n = n + (Assign(0) == 6) * 0x4000;
  n = n + (Cond(3, 4) == 0x11) * 0x8000;
  n = n + (Cond(3, 9) == 0x22) * 0x10000;
  f = FArm(1);
  n = n + (f == 1.5) * 0x20000;
  f = FArm(0);
  n = n + (f == 2.25) * 0x40000;
  n = n + (InIf(1, 0, 1) == 2) * 0x80000;
  n = n + (InIf(0, 0, 1) == 1) * 0x100000;
  return n;
}
