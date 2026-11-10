// THE 64-BIT VALUE AS A REGISTER PAIR -- every shape where a 32-bit arm can get it wrong and
// a 64-bit arm cannot tell.
//
// On rv64, x86-64 and arm64 an I64 lives in ONE register and every check below is trivially
// right. On arm32 and m68k it is two registers, and each operation becomes a sequence whose
// halves have to agree about carry, borrow, sign and order. The encoder catalog cannot see any
// of that -- it compares instruction BYTES -- so this case is the witness for pair SEMANTICS,
// and it is written to fail loudly on the plausible shortcut rather than on an exotic value.
//
// The shapes, and the shortcut each one kills:
//
//   - EQUALITY ON THE LOW HALF ALONE. 0x100000000 and 0 have the same low word. A compare that
//     forgets the high half calls them equal, and every test whose values are small agrees.
//   - A SIGNED COMPARE OF THE LOW HALVES. With equal high halves the answer comes from the low
//     halves compared UNSIGNED: 0x180000000 > 0x17FFFFFFF is true, but 0x80000000 read as a
//     signed 32-bit number is negative and the comparison inverts.
//   - TRUTHINESS FROM THE LOW HALF. `if (0x100000000)` is true and its low word is zero.
//   - SIGNED VERSUS UNSIGNED ACROSS THE TOP BIT. -1 is less than 1 signed and greater
//     unsigned; on a pair that is a different sequence, not a different condition code.
//   - A MULTIPLY THAT CROSSES 2^32. The product of two 32-bit values needs the high half of a
//     32x32 multiply (`umull` / `mulu.l`), and the cross terms have to be added in.
//   - A SHIFT COUNT OF 0, 32 AND MORE THAN 32. Each is a different branch of a pair shift, and
//     a count of 0 or exactly 32 is where the arithmetic on `32 - count` goes wrong.
//   - A LOGICAL RIGHT SHIFT, which an `I64` row cannot reach: `>>` on a signed value is the
//     ARITHMETIC shift, so the logical one is a third sequence that no amount of `I64`
//     coverage executes. It needs a `U64` with the top bit set.
//   - A BOOLEAN'S HIGH HALF. A comparison must produce 0 or 1 in the WHOLE pair; leaving the
//     high half as whatever the compare left behind makes `(a < b) * 4` enormous.
//
// EVERY EXPECTED CONSTANT HERE IS ITSELF A CLAIM, AND TWO OF THEM WERE WRONG. The first run
// returned 0x0FEF7FFF where every bit set means a passing check, and the two missing bits were
// `a << 31` and `a >> 33` -- my arithmetic, not the compiler's: all four working arms agreed on
// the right answer and disagreed with me. A differential cannot catch that shape, because the
// arms agree with each other; it shows up only as a bit that NEVER sets, which is also exactly
// what a check that cannot pass looks like. So the value below is stated: a fully passing run
// returns 0x1FFFFFFFFF, and a bit that is 0 means that one check failed and nothing else.
I64 main()
{
  I64 r = 0, a, b, t, n, hi, lo;

  // ── equality must read both halves ──────────────────────────────────────────────────────
  a = 0x100000000;
  b = 0;
  r = r + (a != b) * 1;
  r = r + ((a == b) == 0) * 2;

  // ... and two values that differ only in the LOW half
  a = 0x100000001;
  b = 0x100000002;
  r = r + (a != b) * 4;

  // ── a signed compare whose answer lives in the low halves, read UNSIGNED ────────────────
  a = 0x180000000;
  b = 0x17FFFFFFF;
  r = r + (a > b) * 8;
  r = r + (b < a) * 0x10;
  r = r + ((a < b) == 0) * 0x20;

  // ── truthiness is a property of the pair, not of its low word ───────────────────────────
  a = 0x100000000;
  t = 0;
  if (a)
    t = 1;
  r = r + (t == 1) * 0x40;
  r = r + ((!a) == 0) * 0x80;
  b = 0;
  r = r + (!b) * 0x100;

  // ── signed and unsigned disagree across the top bit ─────────────────────────────────────
  a = -1;
  b = 1;
  r = r + (a < b) * 0x200;
  {
    U64 ua, ub;
    ua = -1;
    ub = 1;
    r = r + (ua > ub) * 0x400;
  }

  // ── a multiply whose product crosses 2^32 ───────────────────────────────────────────────
  a = 0x12345;
  b = 0x100000;
  r = r + (a * b == 0x1234500000) * 0x800;
  a = 0x100000001;
  b = 3;
  r = r + (a * b == 0x300000003) * 0x1000;
  // ... and one where BOTH operands exceed 32 bits, so only the low 64 bits of the product
  // survive -- the answer is the truncation, and a pair multiply must truncate the same way
  a = 0x100000002;
  b = 0x100000003;
  r = r + (a * b == 0x500000006) * 0x2000;

  // ── shift counts at every boundary, by a VARIABLE so the register form is exercised ─────
  a = 0x1122334455667788;
  n = 0;
  r = r + ((a << n) == 0x1122334455667788) * 0x4000;
  n = 31;
  r = r + ((a << n) == 0x2ab33bc400000000) * 0x8000;
  n = 32;
  r = r + ((a << n) == 0x5566778800000000) * 0x10000;
  n = 33;
  r = r + ((a << n) == 0xaaccef1000000000) * 0x20000;
  n = 63;
  r = r + ((a << n) == 0x0) * 0x40000;

  n = 32;
  r = r + ((a >> n) == 0x11223344) * 0x80000;
  n = 33;
  r = r + ((a >> n) == 0x89119a2) * 0x100000;

  // an ARITHMETIC right shift of a negative across the 32-bit boundary: the high half must
  // fill with the sign, and the low half must take the old high half's bits
  b = -16;
  n = 32;
  r = r + ((b >> n) == -1) * 0x200000;
  n = 1;
  r = r + ((b >> n) == -8) * 0x400000;

  // ── a boolean's high half must be zero ──────────────────────────────────────────────────
  a = 0x180000000;
  b = 0x17FFFFFFF;
  t = (a > b);
  r = r + (t == 1) * 0x800000;
  r = r + (t * 0x1000000);

  // ── the halves of a value, taken apart and put back ─────────────────────────────────────
  a = 0x1122334455667788;
  hi = a >> 32;
  lo = a & 0xFFFFFFFF;
  r = r + (hi == 0x11223344) * 0x2000000;
  r = r + (lo == 0x55667788) * 0x4000000;
  r = r + (((hi << 32) + lo) == a) * 0x8000000;

  // ── A LOGICAL right shift, which NO row above reaches ───────────────────────────────────
  // Every shift so far is on an `I64`, so the compiler emits IC_SHR (arithmetic) and IC_SHL
  // and never IC_USHR -- on a pair arm that is a THIRD sequence, and it would have shipped
  // unexecuted. These rows are `U64` with the top bit SET, which is the only way the logical
  // and arithmetic forms can tell each other apart.
  {
    U64 ua;
    ua = 0x89ABCDEF12345678;
    n = 0;
    r = r + ((ua >> n) == 0x89ABCDEF12345678) * 0x10000000;
    n = 1;
    r = r + ((ua >> n) == 0x44D5E6F7891A2B3C) * 0x20000000;
    n = 31;
    r = r + ((ua >> n) == 0x113579BDE) * 0x40000000;
    n = 32;
    r = r + ((ua >> n) == 0x89ABCDEF) * 0x80000000;
    n = 33;
    r = r + ((ua >> n) == 0x44D5E6F7) * 0x100000000;
    n = 63;
    r = r + ((ua >> n) == 1) * 0x200000000;
  }

  // ── and the ARITHMETIC right shift where the SELECTED half is not all sign ──────────────
  // `-16 >> 32` is -1 whichever half the lowering picks, so it cannot distinguish a correct
  // select from one that fills with the sign. These counts make the answer's low half carry
  // real bits taken from the old HIGH half.
  b = -81985529216486896;              // 0xFEDCBA9876543210
  n = 31;
  r = r + ((b >> n) == -38177488) * 0x400000000;
  n = 33;
  r = r + ((b >> n) == -9544372) * 0x800000000;
  n = 63;
  r = r + ((b >> n) == -1) * 0x1000000000;

  return r;
}
