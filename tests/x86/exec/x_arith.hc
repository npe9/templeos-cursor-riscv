// Integer arithmetic, locals and the eval stack, on the x86-64 backend.
//
// Every result is accumulated into one I64 BIT by bit, so a disagreement with the rv64
// reference names which operation broke instead of just "the number is wrong".
I64 main()
{
  I64 a = 7, b = 5, r = 0, t;
  t = a + b;
  r = r + (t == 12) * 1;
  t = a - b;
  r = r + (t == 2) * 2;
  t = a * b;
  r = r + (t == 35) * 4;
  // operand ORDER: a-b and b-a must not be confused by the pop sequence, which is the
  // easiest thing to get backwards when mirroring a stack machine onto a new ISA
  t = b - a;
  r = r + (t == -2) * 8;
  // bitwise
  t = 0xF0 & 0x3C;
  r = r + (t == 0x30) * 16;
  t = 0xF0 | 0x0F;
  r = r + (t == 0xFF) * 32;
  t = 0xFF ^ 0x0F;
  r = r + (t == 0xF0) * 64;
  // a 64-bit immediate: the 10-byte movabs form, not a truncated 32-bit one
  t = 0x1234567890ABCDEF;
  r = r + (t == 0x1234567890ABCDEF) * 128;
  // negative immediate, sign preserved through the eval stack
  t = -1;
  r = r + (t == -1) * 256;
  return r;   // 0x1ff
}
