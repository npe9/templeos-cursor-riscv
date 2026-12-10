// `l && r` and `l || r` in VALUE position: assigned, returned, added to, passed as an argument,
// a whole statement. The host short-circuits everywhere; upstream TempleOS's IC_AND_AND/IC_OR_OR
// take both operands already evaluated, so only an if/while/for condition branched there. The
// guest front end now lowers a value-position operator as branches and a hidden frame temp
// (Compiler/PrsExp.HC, PrsShortCircuit). Every row whose right operand must NOT run has a side
// effect there (Bump counts into g_hits), so evaluating both sides is a wrong answer, not a
// lucky one; and the value rows use non-0/1 operands, so a result that is not normalised to
// 0/1 is wrong too. The operands are globals or calls so nothing folds at compile time.
//
// Expected: 0x1FFFFF
I64 g_hits;
I64 g_zero;
I64 g_one = 1;
I64 g_five = 5;
I64 g_seven = 7;
F64 g_fz;
F64 g_fh = 0.5;

I64 Bump(I64 v)
{
  g_hits = g_hits + 1;
  return v;
}

I64 Add2(I64 a, I64 b)
{
  return a * 10 + b;
}

I64 SumV(...)
{
  I64 i, s = 0;
  for (i = 0; i < argc; i++)
    s = s + argv[i];
  return s;
}

I64 RetAnd(I64 a)
{
  return a && Bump(9);
}

I64 RetOr(I64 a)
{
  return a || Bump(0);
}

I64 Pend(I64 n)
{
  return n + (g_five && g_seven) * 4;
}

I64 main()
{
  I64 r = 0, x, h;

  // ── && : the right side runs only when the left is true ───────────────────────────────
  g_hits = 0;
  x = g_zero && Bump(3);
  if (x == 0 && g_hits == 0)
    r |= 0x1;
  g_hits = 0;
  x = g_five && Bump(3);
  if (x == 1 && g_hits == 1)
    r |= 0x2;
  g_hits = 0;
  x = g_five && Bump(0);
  if (x == 0 && g_hits == 1)
    r |= 0x4;

  // ── || : the right side runs only when the left is false ──────────────────────────────
  g_hits = 0;
  x = g_seven || Bump(3);
  if (x == 1 && g_hits == 0)
    r |= 0x8;
  g_hits = 0;
  x = g_zero || Bump(3);
  if (x == 1 && g_hits == 1)
    r |= 0x10;
  g_hits = 0;
  x = g_zero || Bump(0);
  if (x == 0 && g_hits == 1)
    r |= 0x20;

  // ── returned, and an outer operand pending across the branch ──────────────────────────
  g_hits = 0;
  if (RetAnd(0) == 0 && RetAnd(2) == 1 && g_hits == 1)
    r |= 0x40;
  g_hits = 0;
  if (RetOr(4) == 1 && RetOr(0) == 0 && g_hits == 1)
    r |= 0x80;
  if (Pend(100) == 104)
    r |= 0x100;
  x = 1000 - (g_zero || g_seven) * 3 - (g_one && g_zero);
  if (x == 997)
    r |= 0x200;

  // ── call arguments, fixed and varargs ─────────────────────────────────────────────────
  g_hits = 0;
  x = Add2(g_zero && Bump(1), g_one || Bump(1));
  if (x == 1 && g_hits == 0)
    r |= 0x400;
  x = SumV(g_five && g_seven, 10, g_zero || g_zero, 100);
  if (x == 111)
    r |= 0x800;

  // ── chains and precedence: && binds tighter than || ───────────────────────────────────
  g_hits = 0;
  x = g_one && g_five && Bump(2) && g_zero && Bump(4);
  if (x == 0 && g_hits == 1)
    r |= 0x1000;
  g_hits = 0;
  x = g_zero && Bump(1) || g_one && Bump(6);    // (0 && ..) || (1 && 6)
  if (x == 1 && g_hits == 1)
    r |= 0x2000;
  g_hits = 0;
  x = g_one || Bump(1) && Bump(1);              // 1 || (..): nothing else runs
  if (x == 1 && g_hits == 0)
    r |= 0x4000;

  // ── a whole statement: only the side effect ───────────────────────────────────────────
  g_hits = 0;
  g_zero && Bump(1);
  g_one && Bump(1);
  g_one || Bump(1);
  g_zero || Bump(1);
  if (g_hits == 2)
    r |= 0x8000;

  // ── with ?: on either side, and comparisons as operands ───────────────────────────────
  x = (g_one && g_zero) ? 50 : 60;
  h = g_one ? g_zero || g_seven : 9;
  if (x == 60 && h == 1)
    r |= 0x10000;
  x = (g_one < g_five && g_five < g_seven) + (g_seven < g_five || g_one > g_five) * 2;
  if (x == 1)
    r |= 0x20000;

  // ── F64 LEFT operands ─────────────────────────────────────────────────────────────────
  g_hits = 0;
  x = g_fz && Bump(1);
  h = g_fh && g_one;
  if (x == 0 && h == 1 && g_hits == 0)
    r |= 0x40000;

  // ── F64 RIGHT operands: the result is still the I64 0/1. The host once kept the last
  // operand's F64 type for it and converted the integer 1 as F64 bits, answering 0 ─────────
  x = (g_one && 2.0) + (g_zero || g_fh) * 2 + (g_one && g_fz) * 4 + (g_zero || g_fz) * 8;
  if (x == 3)
    r |= 0x100000;

  // ── in a loop: no eval-stack leak per evaluation ──────────────────────────────────────
  x = 0;
  g_hits = 0;
  for (h = 0; h < 40; h++)
    x = x + ((h & 1) && Bump(1)) + ((h & 2) || g_zero);
  if (x == 40 && g_hits == 20)
    r |= 0x80000;

  return r;
}
