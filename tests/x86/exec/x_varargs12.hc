// VARIADIC CALLS WHOSE argc AND argv ARE STACK ARGUMENTS.
//
// The frontend lowers a variadic callee to its named parameters plus two synthetic ones, argc
// and argv, and the caller stores the extra values in a temp of its own (x_varargs.hc). So a
// callee with seven named parameters has nine, and argc and argv are arguments 8 and 9: the
// second parameter block, where four arms now read them since the >8 refusals went. A callee
// that found its arguments from a count other than the one the caller pushed would read argc
// and argv from the wrong slots, and only a variadic call can make those two counts differ.
//
// Each call site uses a different number of variadic values, because a block sized for one
// arity is right for every call with that arity. Rows count facts; the variadic values are
// weighted by position, so a block read backwards does not give the same number.
//
// A fully passing run returns 0x3F.
I64 Seven(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, ...);
I64 Nine(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i, ...);
I64 Weigh(I64 n, ...);

I64 main()
{
  I64 r = 0;
  // Named 1-7 right, argc 3, and argv weighted: 1*0x10 + 2*0x20 + 3*0x30 = 0xE0.
  r = r + (Seven(1, 2, 3, 4, 5, 6, 7, 0x10, 0x20, 0x30) == 7 + 1 + 0xE0 * 0x100) * 0x1;
  // The same callee with one variadic value, and with none.
  r = r + (Seven(1, 2, 3, 4, 5, 6, 7, 0x10) == 7 + 1 + 0x10 * 0x100) * 0x2;
  r = r + (Seven(1, 2, 3, 4, 5, 6, 7) == 7 + 1) * 0x4;
  // Nine named, so argc and argv are arguments 10 and 11.
  r = r + (Nine(1, 2, 3, 4, 5, 6, 7, 8, 9, 0x10, 0x20) == 9 + 1 + 0x50 * 0x100) * 0x8;
  // Print's shape: one named argument and many values, 14 parameters on the wire.
  r = r + (Weigh(12, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12) == 650) * 0x10;
  r = r + (Weigh(2, 5, 7) == 19) * 0x20;
  return r;
}

// Returns (named parameters that are right) + (argc == expected) + 0x100 * weighted argv.
I64 Seven(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, ...)
{
  I64 n = 0, k = 0, w = 0;
  n = n + (a == 1) + (b == 2) + (c == 3) + (d == 4) + (e == 5) + (f == 6) + (g == 7);
  while (k < argc) {
    w = w + argv[k] * (k + 1);
    k = k + 1;
  }
  n = n + (argc == 3 || argc == 1 || argc == 0);
  return n + w * 0x100;
}

I64 Nine(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, I64 i, ...)
{
  I64 n = 0, k = 0, w = 0;
  n = n + (a == 1) + (b == 2) + (c == 3) + (d == 4) + (e == 5) + (f == 6) + (g == 7) + (h == 8) +
      (i == 9);
  while (k < argc) {
    w = w + argv[k] * (k + 1);
    k = k + 1;
  }
  n = n + (argc == 2);
  return n + w * 0x100;
}

// sum over k of argv[k] * (k + 1), checked against n
I64 Weigh(I64 n, ...)
{
  I64 k = 0, w = 0;
  if (argc != n)
    return -1;
  while (k < argc) {
    w = w + argv[k] * (k + 1);
    k = k + 1;
  }
  return w;
}
