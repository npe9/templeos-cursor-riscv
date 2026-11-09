// FUNCTION POINTERS, CHAINED COMPARISON, and `$$`.
//
// Three ICs that the REPL image needs heavily and that nothing earlier in this suite reached:
// IC_FN_ADDR (491 occurrences in the REPL unit), IC_CALL_INDIRECT (149) and IC_CHAIN_CMP (190).
//
// The indirect call is where the a0 coincidence bites for the FIFTH time. RISC-V pops the
// target pointer into t1 and then, for a one-argument call, pops the argument into a0 --
// noting that "the pointer load above clobbered a0". On x86 ACC, ARG0 and the target are three
// different registers, so the pointer has to be popped somewhere that setting up the arguments
// will not destroy. Hence the argument counts below: 0, 1, 2 (non-commutative, both orders)
// and 6 (position-weighted), the same ladder x_call.hc uses for direct calls, because a target
// register clobbered by argument setup looks exactly like a wrong argument.
//
// `$$` is the one value in this suite that CANNOT be compared across ISAs: it is an address,
// and the two harnesses load their blobs at different places. Only RELATIONS are asserted --
// that it is nonzero, and that a later `$$` is greater than an earlier one.
//
// The chained-comparison expectations were MEASURED on rv64 before being written here, not
// derived from what C would do: `a < b < c` is (a<b)&&(b<c) in HolyC and ((a<b)<c) in C, so
// an assertion copied from C reasoning would be wrong in a way this differential cannot see
// (it would be wrong on both sides -- see HolyC limit #33 for that happening for real).
I64 Seven();
I64 Inc(I64 x);
I64 Sub2(I64 a, I64 b);
I64 Weigh6(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f);
I64 Fact(I64 n);
I64 CallIt(I64 (*f)(), I64 x);
I64 CallTwice(I64 (*f)(), I64 x);

I64 main()
{
  I64 r = 0, flag, p1, p2;
  I64 (*fp)();
  I64 (*g)();
  I64 tbl[2];

  // ZERO arguments through a pointer
  fp = &Seven;
  r = r + ((*fp)() == 7) * 1;

  // ONE argument -- the shape where RISC-V's comment is about a register it does not have to
  // share. `fp(5)` and `(*fp)(5)` are the same call; both spellings are exercised.
  fp = &Inc;
  r = r + (fp(5) == 6) * 2;
  r = r + ((*fp)(41) == 42) * 4;

  // TWO arguments, non-commutative, both orders
  fp = &Sub2;
  r = r + (fp(10, 3) == 7) * 8;
  r = r + (fp(3, 10) == -7) * 0x10;

  // SIX arguments: every argument register, with a position-weighted result
  fp = &Weigh6;
  r = r + (fp(1, 2, 3, 4, 5, 6) == 123456) * 0x20;

  // The target chosen at RUNTIME, so nothing can fold the call to a direct one
  flag = 1;
  if (flag)
    fp = &Inc;
  else
    fp = &Seven;
  r = r + (fp(99) == 100) * 0x40;

  // A pointer PASSED AS AN ARGUMENT and called by the callee -- the address has to survive
  // being handed through a register and a frame slot
  r = r + (CallIt(&Inc, 9) == 10) * 0x80;
  r = r + (CallTwice(&Inc, 9) == 11) * 0x100;

  // A pointer stored in memory, loaded back, then called
  tbl[0] = &Seven;
  tbl[1] = &Inc;
  g = tbl[1];
  r = r + (g(7) == 8) * 0x200;
  g = tbl[0];
  r = r + (g() == 7) * 0x400;

  // RECURSION through a pointer: the callee calls itself by name, reached indirectly
  fp = &Fact;
  r = r + (fp(6) == 720) * 0x800;

  // CHAINED comparison: (a<b)&&(b<c), with the middle operand used twice
  r = r + ((1 < 2 < 3) == 1) * 0x1000;
  r = r + ((5 < 2 < 3) == 0) * 0x2000;
  r = r + ((1 < 2 < 1) == 0) * 0x4000;
  r = r + ((2 <= 2 <= 2) == 1) * 0x8000;
  r = r + ((2 < 2 <= 2) == 0) * 0x10000;

  // `$$` -- relations only, never the value
  p1 = $$;
  p2 = $$;
  r = r + (p1 != 0) * 0x20000;
  r = r + (p2 > p1) * 0x40000;

  return r;
}

I64 Seven()
{
  return 7;
}

I64 Inc(I64 x)
{
  return x + 1;
}

I64 Sub2(I64 a, I64 b)
{
  return a - b;
}

I64 Weigh6(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f)
{
  return a * 100000 + b * 10000 + c * 1000 + d * 100 + e * 10 + f;
}

I64 Fact(I64 n)
{
  if (n <= 1)
    return 1;
  return n * Fact(n - 1);
}

I64 CallIt(I64 (*f)(), I64 x)
{
  return (*f)(x);
}

I64 CallTwice(I64 (*f)(), I64 x)
{
  return (*f)((*f)(x));
}
