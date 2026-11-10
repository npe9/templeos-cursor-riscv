// DIVISION AND REMAINDER, signed and unsigned.
//
// x86 divides with one instruction that names one of its three operands: idiv/div take the
// dividend in RDX:RAX implicitly, leave the quotient in RAX and the remainder in RDX. Three
// separate mistakes are therefore possible and each is invisible to the obvious test:
//
//   - no `cqo` before idiv. RDX's leftover value becomes the dividend's high half, which is
//     correct whenever RDX happens to hold the right sign extension -- so every test with a
//     non-negative dividend and a zeroed RDX passes.
//   - `div` where `idiv` belongs, or the reverse. This one is SUBTLER THAN IT LOOKS and the
//     first version of this case could not see it. Once the high half is zeroed, `idiv` of a
//     non-negative 128-bit dividend computes exactly what `div` computes -- the two differ
//     ONLY when the quotient does not fit in a signed 64-bit register, and there `idiv`
//     raises #DE instead of returning a wrong number. So the discriminating input is a
//     quotient >= 2^63 (dividend >= 2^63 over a divisor of 1, below), and the control's
//     signature is the x86 side FAULTING and printing no ORACLE line, not a mismatch. A
//     control that did not fire is what established that; see docs/MULTIARCH.md 3k.
//   - the remainder left in RDX and never moved to the accumulator, which gives the QUOTIENT
//     for every `%` whose quotient and remainder coincide.
//
// Every value below is held in a LOCAL, never written as a constant expression, so the
// compiler's folder cannot answer any of these at compile time.
//
// NOT TESTED HERE, AND DELIBERATELY: `x / 0` and INT64_MIN / -1. RISC-V defines those as -1
// (remainder x) and INT64_MIN; x86 raises #DE. This backend follows the x86 hardware, as
// TempleOS did, so those two inputs would FAULT on the x86 side, print no ORACLE line, and
// be reported as a disagreement instead of as the divergence they are. See docs/MULTIARCH.md.
I64 main()
{
  I64 r = 0, a, b, q, m;
  U64 u, v, uq, um;

  // All four sign combinations, with a quotient whose truncation direction is visible
  // (17/5 = 3.4, so truncation toward zero and toward -infinity disagree for the negatives)
  a = 17;
  b = 5;
  q = a / b;
  m = a % b;
  r = r + (q == 3) * 1;
  r = r + (m == 2) * 2;

  a = -17;
  b = 5;
  q = a / b;
  m = a % b;
  r = r + (q == -3) * 4;
  r = r + (m == -2) * 8;

  a = 17;
  b = -5;
  q = a / b;
  m = a % b;
  r = r + (q == -3) * 0x10;
  r = r + (m == 2) * 0x20;

  a = -17;
  b = -5;
  q = a / b;
  m = a % b;
  r = r + (q == 3) * 0x40;
  r = r + (m == -2) * 0x80;

  // UNSIGNED, with the top bit set: 0x8000000000000003 / 3 is 0x2AAAAAAAAAAAAAAB read as
  // unsigned and a negative number read as signed, so idiv-instead-of-div cannot hide.
  // This also runs straight after a SIGNED divide of a negative, which leaves RDX = -1 --
  // so it doubles as the check that the unsigned path zeroes RDX rather than inheriting it.
  u = 0x8000000000000003;
  v = 3;
  uq = u / v;
  um = u % v;
  r = r + (uq == 0x2AAAAAAAAAAAAAAB) * 0x100;
  r = r + (um == 2) * 0x200;

  // UNSIGNED with a quotient that has no signed 64-bit representation. This is the ONLY
  // shape that separates `div` from `idiv` once the high half is zero: div returns the
  // dividend, idiv raises #DE on the overflow. Division by 1 on purpose -- the quotient has
  // to be the whole top-bit-set value.
  u = 0x8000000000000005;
  v = 1;
  uq = u / v;
  um = u % v;
  r = r + (uq == 0x8000000000000005) * 0x1000;
  r = r + (um == 0) * 0x2000;

  // The division identity, so quotient and remainder must BOTH be right in one expression
  a = 100;
  b = 7;
  r = r + ((a / b) * b + a % b == 100) * 0x400;

  // A DIVISOR WIDER THAN 32 BITS, so the RUNNING REMAINDER's high half is nonzero.
  //
  // Every row above divides by something below 2^32, so its remainder is below 2^32 too and
  // the top half of the running remainder stays ZERO for the whole division. That is invisible
  // on an arm with a 64-bit divide instruction and load-bearing on one without: both 32-bit
  // arms divide by shifting remainder:quotient left as a 128-bit quantity, and TWO MUTATION
  // CONTROLS PASSED AGAINST THIS FILE before these rows existed -- a dropped `adcs` carry into
  // the remainder's high half on arm32, and a `roxl` turned into an `lsl` on m68k. Both
  // corrupt exactly the register that was always zero.
  //
  // 0xC379AAEA4E1FD427 also has its top bit set, so it is a genuinely unsigned dividend.
  u = 0xC379AAEA4E1FD427;
  v = 0xABCDEF0123;
  uq = u / v;
  um = u % v;
  r = r + (uq == 0x1234567) * 0x4000;
  r = r + (um == 0x9ABCDEF012) * 0x8000;

  // ... and signed, with a negative dividend: the remainder is both wide AND negative, so its
  // high half and its sign are in play at once
  a = -0xC379AF48BDA6DD4;
  b = 0xABCDEF0123;
  q = a / b;
  m = a % b;
  r = r + (q == -0x123456) * 0x10000;
  r = r + (m == -0x9ABCDEF012) * 0x20000;

  // Chained: the divisor is itself a quotient, so the second divide runs with RDX and RAX
  // already holding the first one's results
  a = 1000;
  b = 100;
  q = 10;
  r = r + (a / (b / q) == 100) * 0x800;

  return r;
}
