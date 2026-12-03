// HolyC limit #40: a chained relation whose links MIX F64 and integer operands, has a negative
// F64, or is 3-long, in a branch and as a value. Each link compares with its OWN types, as
// `a<b && b<c` does (b evaluated once). The answer is the bits below, in order, then the values.
I64 C1(F64 f);
I64 C2(F64 f);
I64 C3(F64 f);
I64 V(F64 f);
I64 Mi(I64 i);
I64 N(I64 x);
I64 Se();
I64 E(F64 f);
I64 cnt = 0;
I64 main()
{
  I64 r = 0;
  r = r * 2 + C1(-0.5);
  r = r * 2 + C1(0.5);
  r = r * 2 + C1(-3.0);
  r = r * 2 + C1(-1.5);
  r = r * 2 + C2(0.5);
  r = r * 2 + C2(3.0);
  r = r * 2 + C2(-1.0);
  r = r * 2 + C2(2.0);
  r = r * 2 + C3(3.0);
  r = r * 2 + C3(0.5);
  r = r * 2 + C3(9.0);
  r = r * 2 + C3(4.5);
  r = r * 2 + Mi(1);
  r = r * 2 + Mi(3);
  r = r * 2 + Mi(0);
  r = r * 2 + N(-1);
  r = r * 2 + N(1);
  r = r * 2 + N(-5);
  r = r * 1000 + V(-0.5);
  r = r * 1000 + V(3.0);
  r = r * 1000 + V(-1.5);
  r = r * 1000 + Se();
  r = r * 2 + E(2.0);
  r = r * 2 + E(4.0);
  r = r * 2 + E(-2.0);
  return r;
}

I64 C1(F64 f)
{
  if (-1.0 < f < 0.0 < f + 2.0)
    return 1;
  return 0;
}

I64 C2(F64 f)
{
  if (f < 2 < 9)
    return 1;
  return 0;
}

I64 C3(F64 f)
{
  if (1 < f < 5.0)
    return 1;
  return 0;
}

I64 V(F64 f)
{
  return (-1.0 < f < 0.0 < f + 2.0) * 100 + (f < 2 < 9) * 10 + (1 < f < 5.0);
}

I64 Mi(I64 i)
{
  if (0.5 < i < 2.5)
    return 1;
  return 0;
}

I64 N(I64 x)
{
  return -3 < x < 0 < 7;
}

I64 Bump()
{
  cnt++;
  return cnt;
}
// A middle operand runs ONCE (the temp holds it): cnt ends at 2.
I64 Se()
{
  I64 a, b;
  cnt = 0;
  a = 0 < Bump() < 5.0;
  b = 0.0 < Bump() < 9 < 10;
  return cnt * 100 + a * 10 + b;
}
// A chain nested in a middle operand keeps its own temp.
I64 E(F64 f)
{
  return 0.5 < (1.0 < f < 3.0) < 1.5;
}
