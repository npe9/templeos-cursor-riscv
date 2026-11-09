// Comparisons AT THE BOUNDARY, where the only difference between a strict and a non-strict
// condition shows up: operands that are EQUAL.
//
// x_branch.hc already generates all six IC_BR_* forms, and that was not enough. A negative
// control that changed IC_BR_LESS from `jl` to `jle` PASSED the whole suite, because every
// `<` in those cases was decided by operands that were never equal -- so the mutation could
// not change any outcome. A comparison test that never compares equals asserts only half of
// each operator.
//
// Each operator is therefore exercised three times: below, AT, and above.
I64 main()
{
  I64 r = 0, a, b;

  a = 4;
  b = 4;
  if (a >= b) r = r + 1;              // AT: distinguishes jl from jle
  if (a <= b) r = r + 2;              // AT: distinguishes jg from jge
  if (a > b)  r = r + 1000000;        // must NOT be taken
  if (a < b)  r = r + 2000000;        // must NOT be taken
  if (a == b) r = r + 4;
  if (a != b) r = r + 4000000;        // must NOT be taken

  b = 5;                              // a < b
  if (a < b)  r = r + 8;
  if (a <= b) r = r + 16;
  if (a > b)  r = r + 8000000;        // must NOT be taken
  if (a >= b) r = r + 16000000;       // must NOT be taken
  if (a != b) r = r + 32;

  b = 3;                              // a > b
  if (a > b)  r = r + 64;
  if (a >= b) r = r + 128;
  if (a < b)  r = r + 32000000;       // must NOT be taken
  if (a <= b) r = r + 64000000;       // must NOT be taken

  // negative operands: a sign mistake (an unsigned condition for a signed compare) survives
  // every test whose values are all non-negative
  a = -3;
  b = 2;
  if (a < b)  r = r + 256;
  if (a <= b) r = r + 512;
  if (a > b)  r = r + 128000000;      // must NOT be taken
  a = -3;
  b = -3;
  if (a >= b) r = r + 1024;           // AT, both negative
  if (a <= b) r = r + 2048;
  a = -5;
  b = -3;
  if (a < b)  r = r + 4096;           // -5 < -3 signed; the OPPOSITE unsigned
  return r;   // 0x1fff
}
