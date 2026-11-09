// DIAGNOSTIC: report the actual bytes rather than booleans, so a disagreement says WHAT the
// memory looks like on each ISA instead of only that a check failed.
I64 main()
{
  U8 buf[16];
  U8 *p;
  I64 i;
  i = 0;
  while (i < 16) {
    buf[i] = 0x5A;
    i = i + 1;
  }
  p = buf;
  p[4] = 0xAB;
  return p[3] + (p[4] << 8) + (p[5] << 16) + (p[11] << 24);
}
