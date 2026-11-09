// FUNCTION CALLS: argument count, argument ORDER, nesting and recursion.
//
// This case exists because the suite had a hole exactly here: every earlier case was a single
// `main()` that called nothing, so the whole call path was ungated while the gate reported 6/6.
// Four defects were waiting in it, all from one fact -- on RISC-V `a0` is simultaneously the
// accumulator, the first argument register and the return register, so the reference backend
// cannot distinguish those three roles, and on x86-64 ACC is RAX while ARG0 is RDI.
//
// Argument order is checked with ASYMMETRIC arguments, because a direction error in "load
// argument k from slot n-1-k" is invisible whenever the arguments are interchangeable.
I64 Id(I64 a);
I64 Zero();
I64 Sub2(I64 a, I64 b);
I64 Weigh3(I64 a, I64 b, I64 c);
I64 Weigh6(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f);
I64 Fact(I64 n);
I64 Fib(I64 n);

I64 main()
{
  I64 r = 0, t;

  // ONE argument -- the defect: the backend dropped the eval slot and passed whatever RDI
  // happened to hold, because RISC-V's comment there reads "arg is already in a0"
  t = Id(1234);
  r = r + (t == 1234) * 1;

  // ... and with a COMPUTED argument, so the value cannot have come from a stale register
  t = Id(600 + 34);
  r = r + (t == 634) * 2;

  // ZERO arguments
  t = Zero();
  r = r + (t == 77) * 4;

  // TWO arguments, non-commutative, both orders: an order error cannot hide
  t = Sub2(10, 3);
  r = r + (t == 7) * 8;
  t = Sub2(3, 10);
  r = r + (t == -7) * 16;

  // THREE and SIX, weighted by position so every permutation gives a different answer.
  // Six is the last argument that still travels in a register under SysV.
  t = Weigh3(1, 2, 3);
  r = r + (t == 123) * 32;
  t = Weigh3(3, 2, 1);
  r = r + (t == 321) * 64;
  t = Weigh6(1, 2, 3, 4, 5, 6);
  r = r + (t == 123456) * 128;
  t = Weigh6(6, 5, 4, 3, 2, 1);
  r = r + (t == 654321) * 256;

  // A NESTED call as an argument, and a call RESULT feeding an expression. These are the
  // shapes that need IC_CALL to publish its result on the eval stack: `return f(x)` does not,
  // because the return register and the accumulator are the same register on both ISAs.
  t = Sub2(Id(20), Id(5));
  r = r + (t == 15) * 512;
  t = Id(Sub2(9, 4)) + Id(1);
  r = r + (t == 6) * 1024;

  // RECURSION: frame save/restore at real depth, and in Fib a call on BOTH sides of a binary
  // operator -- the case that arrived at IC_ADD with an empty eval stack
  t = Fact(6);
  r = r + (t == 720) * 2048;
  t = Fib(10);
  r = r + (t == 55) * 4096;

  // expect 0x1fff
  return r;
}

I64 Id(I64 a)
{
  return a;
}

I64 Zero()
{
  return 77;
}

I64 Sub2(I64 a, I64 b)
{
  return a - b;
}

I64 Weigh3(I64 a, I64 b, I64 c)
{
  return a * 100 + b * 10 + c;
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

I64 Fib(I64 n)
{
  if (n < 2)
    return n;
  return Fib(n - 1) + Fib(n - 2);
}
