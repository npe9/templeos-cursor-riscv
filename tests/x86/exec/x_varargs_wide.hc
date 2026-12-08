// VARIADIC CALLS AT THE REGISTER BOUNDARY.
//
// A variadic callee with F named parameters takes F + 2 wire arguments: the named ones, argc,
// then argv. x_varargs12 covers F = 1, 7 and 9; this case covers the counts where argc and argv
// STRADDLE the last argument register. On x86-64 (six registers) F = 4 fits, F = 5 puts argv
// alone on the stack with argc in the last register, and F = 6 puts both there. On arm64 (eight)
// F = 6 fits, F = 7 puts argv alone on the stack and F = 8 both. An arm that took argc or argv
// from the wrong side of that boundary reads the wrong count or the wrong block.
//
// Rows count facts; the variadic values are weighted by position, so a block read backwards
// does not give the same number. A fully passing run returns 0x3F.
I64 Four(I64 a, I64 b, I64 c, I64 d, ...);
I64 Five(I64 a, I64 b, I64 c, I64 d, I64 e, ...);
I64 Six(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, ...);
I64 Eight(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, ...);

// sum over k of argv[k] * (k + 1)
I64 Weighed(I64 cnt, I64 *vals)
{
  I64 k = 0, w = 0;
  while (k < cnt) {
    w = w + vals[k] * (k + 1);
    k = k + 1;
  }
  return w;
}

I64 main()
{
  I64 r = 0;
  // Named right (count) + 0x10 * argc + 0x100 * weighted argv.
  r = r + (Four(1, 2, 3, 4, 7, 9) == 4 + 0x20 + (7 + 18) * 0x100) * 0x1;
  r = r + (Five(1, 2, 3, 4, 5, 7, 9) == 5 + 0x20 + (7 + 18) * 0x100) * 0x2;
  r = r + (Five(1, 2, 3, 4, 5) == 5) * 0x4;
  r = r + (Six(1, 2, 3, 4, 5, 6, 7, 9, 11) == 6 + 0x30 + (7 + 18 + 33) * 0x100) * 0x8;
  r = r + (Eight(1, 2, 3, 4, 5, 6, 7, 8, 7, 9) == 8 + 0x20 + (7 + 18) * 0x100) * 0x10;
  r = r + (Eight(1, 2, 3, 4, 5, 6, 7, 8, 5) == 8 + 0x10 + 5 * 0x100) * 0x20;
  return r;
}

I64 Four(I64 a, I64 b, I64 c, I64 d, ...)
{
  I64 n = (a == 1) + (b == 2) + (c == 3) + (d == 4);
  return n + argc * 0x10 + Weighed(argc, argv) * 0x100;
}

I64 Five(I64 a, I64 b, I64 c, I64 d, I64 e, ...)
{
  I64 n = (a == 1) + (b == 2) + (c == 3) + (d == 4) + (e == 5);
  return n + argc * 0x10 + Weighed(argc, argv) * 0x100;
}

I64 Six(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, ...)
{
  I64 n = (a == 1) + (b == 2) + (c == 3) + (d == 4) + (e == 5) + (f == 6);
  return n + argc * 0x10 + Weighed(argc, argv) * 0x100;
}

I64 Eight(I64 a, I64 b, I64 c, I64 d, I64 e, I64 f, I64 g, I64 h, ...)
{
  I64 n = (a == 1) + (b == 2) + (c == 3) + (d == 4) + (e == 5) + (f == 6) + (g == 7) + (h == 8);
  return n + argc * 0x10 + Weighed(argc, argv) * 0x100;
}
