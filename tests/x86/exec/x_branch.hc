// Comparisons, conditional branches and loops. Branches are always the rel32 form (see
// be_x86.c), so this also checks that a loop's backward displacement is computed correctly
// and that the compiler's size-convergence loop settles.
I64 main()
{
  I64 r = 0, i, s;
  if (3 < 5) r = r + 1;
  if (5 < 3) r = r + 1000000;          // must NOT be taken
  if (5 > 3) r = r + 2;
  if (4 <= 4) r = r + 4;
  if (4 >= 5) r = r + 2000000;         // must NOT be taken
  if (7 == 7) r = r + 8;
  if (7 != 7) r = r + 4000000;         // must NOT be taken
  // a counted loop: backward rel32 branch, and the loop variable lives in a frame slot
  i = 0;
  s = 0;
  while (i < 5) {
    s = s + i;
    i = i + 1;
  }
  r = r + (s == 10) * 16;              // 0+1+2+3+4
  r = r + (i == 5) * 32;
  // nested, to make the inner loop's branch distance depend on the outer body's size
  i = 0;
  s = 0;
  while (i < 3) {
    I64 j = 0;
    while (j < 4) {
      s = s + 1;
      j = j + 1;
    }
    i = i + 1;
  }
  r = r + (s == 12) * 64;
  return r;   // 0x7f
}
