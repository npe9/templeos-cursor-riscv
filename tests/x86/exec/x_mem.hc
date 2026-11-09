// Typed loads and stores through pointers. The WIDTH comes from the pointed-to type, and a
// too-wide store silently overwrites the neighbouring object rather than failing -- this tree
// has paid for that shape repeatedly.
//
// NEIGHBOURS ARE POISONED WITH NON-ZERO BYTES FIRST, and that is the whole point. The first
// version of this case zeroed the buffer and then asserted the neighbours were still zero,
// which cannot detect a widening store at all: storing 0xAB as 64 bits writes AB 00 00 00 ...,
// so the clobbered neighbours are zero either way. A negative control (deliberately widening
// the 8-bit store in be_x86.c) PASSED against that version. The assertion was vacuous; an
// assertion that cannot fail is not coverage.
I64 main()
{
  U8 buf[48];
  U8 *p;
  U16 *w;
  U32 *d;
  I64 *q;
  I64 r = 0, i;

  // poison: every byte 0x5A, so any byte a store should NOT have touched is checkable
  i = 0;
  while (i < 48) {
    buf[i] = 0x5A;
    i = i + 1;
  }

  p = buf;

  // 8-bit store must touch EXACTLY one byte; the poisoned neighbours must survive
  p[4] = 0xAB;
  r = r + (p[4] == 0xAB) * 1;
  r = r + (p[3] == 0x5A) * 2;
  r = r + (p[5] == 0x5A) * 4;
  r = r + (p[11] == 0x5A) * 8;        // where a 64-bit store would have reached

  // 16-bit: two bytes, not four or eight
  w = buf + 16;
  w[0] = 0x1234;
  r = r + (w[0] == 0x1234) * 16;
  r = r + (p[15] == 0x5A) * 32;
  r = r + (p[18] == 0x5A) * 64;
  r = r + (p[23] == 0x5A) * 128;
  // little-endian order, which is also the target descriptor's little_endian claim
  r = r + (p[16] == 0x34) * 256;
  r = r + (p[17] == 0x12) * 512;

  // 32-bit: four bytes
  d = buf + 24;
  d[0] = 0x89ABCDEF;
  r = r + (d[0] == 0x89ABCDEF) * 1024;
  r = r + (p[23] == 0x5A) * 2048;
  r = r + (p[28] == 0x5A) * 4096;
  r = r + (p[31] == 0x5A) * 8192;

  // 64-bit
  q = buf + 32;
  q[0] = 0x1122334455667788;
  r = r + (q[0] == 0x1122334455667788) * 16384;
  r = r + (p[31] == 0x5A) * 32768;
  r = r + (p[40] == 0x5A) * 65536;

  // a NARROW LOAD must not pick up the poison above it: 0x5A in the next byte would show up
  // in bits 8.. of a widened load
  p[44] = 0x7F;
  r = r + (p[44] == 0x7F) * 131072;
  return r;   // 0x3ffff
}
