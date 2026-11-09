// Shifts, including the signed/unsigned distinction.
//
// IC_SHR is ARITHMETIC (RISC-V emits sra); IC_USHR is logical. A negative control that made
// IC_SHR logical PASSED the earlier suite, because nothing in it shifted a NEGATIVE value
// right -- and for non-negative values sar and shr are identical. A shift test with only
// positive operands cannot tell the two apart.
I64 main()
{
  I64 r = 0, t, a;
  U64 u;

  t = 1;
  t = t << 10;
  r = r + (t == 1024) * 1;

  t = 0x1234;
  t = t << 16;
  r = r + (t == 0x12340000) * 2;

  // a shift count in a VARIABLE, which is what forces the count into CL on x86
  a = 8;
  t = 3;
  t = t << a;
  r = r + (t == 768) * 4;

  // arithmetic right shift of a NEGATIVE value: sar keeps the sign, shr does not
  t = -16;
  t = t >> 2;
  r = r + (t == -4) * 8;

  t = -1;
  t = t >> 40;
  r = r + (t == -1) * 16;             // sign-extends forever; logically it would be tiny

  // non-negative right shift, where sar and shr agree -- kept to show the contrast
  t = 4096;
  t = t >> 4;
  r = r + (t == 256) * 32;

  // UNSIGNED right shift of a value with the top bit set must NOT sign-extend
  u = 0x8000000000000000;
  u = u >> 4;
  r = r + (u == 0x0800000000000000) * 64;

  // shifting by a variable count, right
  a = 3;
  t = -64;
  t = t >> a;
  r = r + (t == -8) * 128;
  return r;   // 0xff
}
