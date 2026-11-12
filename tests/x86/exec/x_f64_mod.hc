// F64 `%` -- THE ONE F64 OPERATION NO ARM HAS AN INSTRUCTION FOR *THE FUNCTION THE
// REFERENCE COMPUTES*. Two arms do have an instruction; neither computes that function,
// which is the entire point of this file.
//
// The reference lowers IC_FMOD to `a - trunc(a/b)*b` in five steps, three of them ROUNDED:
//
//     fdiv.d   fa2, fa0, fa1        a/b
//     fcvt.l.d t2, fa2   (rtz)      trunc, THROUGH A SIGNED 64-BIT INTEGER
//     fcvt.d.l fa2, t2
//     fmul.d   fa2, fa2, fa1
//     fsub.d   fa0, fa0, fa2
//
// EVERY ARM MUST REPLICATE THAT, and the temptation not to is real: m68k has an FMOD
// opmode (0x21, which on a real 68040 traps to the FPSP's `smod` anyway), and x86-64 has
// an FPREM -- in x87, which this backend never emits; it is SSE2 throughout.
// Both compute the EXACT remainder, which is a DIFFERENT NUMBER from what three rounded
// steps produce -- and the oracle compares bit for bit against rv64, so being more correct
// than the reference fails. Three rows below say so, and they say it two different ways:
//
//   1e17 % 3.0   the exact remainder is 1.0; three rounded steps give 0.0, because a/b is
//                far above 2^53 and the quotient it rounds to is not the true one.
//   -5.0 % 2.5   and -1.5 % 0.5. The quotient is exact and so is the product, so the
//                subtraction is `-5.0 - -5.0`, which IEEE says is +0.0. A real fmod returns
//                a zero with the DIVIDEND's sign, -0.0. Same bits either way for every
//                positive row; opposite bits here.
//
// AND -0.0 % 3.0 CATCHES A THIRD LOWERING, the one that looks cleanest: truncate in the FP
// unit with frintz / roundsd / fintrz instead of round-tripping through an integer.
// WHICH ARMS COULD ACTUALLY DO THAT was asked of each arm's own assembler, not inferred:
// m68k fintrz yes; arm64 `frintz d0,d1` YES AND BASELINE (1e65c020); arm32 vrintz no
// (ARMv8, and the oracle runs -cpu cortex-a15); x86 roundsd assembles but is SSE4.1 and
// the oracle's -cpu max would run it anyway. docs/MULTIARCH.md 3ai has the table.
//
//   reference:  q = -0.0 -> fcvt.l.d gives the INTEGER 0 and THE SIGN IS GONE -> +0.0
//               -> +0.0 * 3.0 = +0.0 -> -0.0 - +0.0 = -0.0
//   frintz:     q = -0.0 -> trunc KEEPS -0.0 -> -0.0 * 3.0 = -0.0 -> -0.0 - -0.0 = +0.0
//
// One row, opposite patterns, and it is the ONLY row that can tell them apart: for every
// other operand pair the integer round trip and the FP truncation agree, including above
// 2^53 where every double is already an integer. A native fmod agrees with the reference
// here, so this row and the three above are checking different things and all four are
// needed.
//
// THE LARGE VALUES ARE BUILT BY MULTIPLICATION, not written as 1e17 and 1e10, because
// limits #34 and #35 in docs/HOLYC_STRUCT_LIMITS.md say a decimal literal's digits go
// through one signed I64 and its fraction is not correctly rounded. 10^17 and 10^10 are
// both exactly representable (5^17 and 5^10 are under 2^53) and so are the factors, so
// each product is exact and the row tests FMOD rather than the lexer.
//
// DOMAIN. Every row keeps |a/b| < 2^63 and b != 0. Outside that fcvt.l.d saturates; the
// reference would saturate too, so it is not a divergence -- but it is not an answer worth
// pinning either, and a row there would assert the saturation constant rather than the
// operation.
//
// NOT TESTED HERE, AND WHY: `a %= b` on a double. host/parser.c handles `%=` in the same
// branch as `<<=` and `>>=` and emits IC_MOD_EQU unconditionally -- there is no F64 arm and
// no IC_FMOD_EQU exists -- so it performs an INTEGER modulo on the two bit patterns and
// stores the result back into the double. `F64 a = 7.5; a %= 2.0;` leaves a at about
// 1.5e-308. That is a frontend defect, it is shared by the reference, and it is therefore
// invisible to this oracle: all five arms agree on the wrong answer. Recorded as a limit,
// not worked around here. `a = a % b` is the spelling that works.
//
// A fully passing run returns 0x3FFFF.
I64 Bits(F64 v);
F64 FId(F64 v);
F64 Mod2(F64 x);
F64 g;

I64 main()
{
  I64 r = 0;
  F64 a;
  F64 big;
  F64 t;

  // ---- both signs of both operands. The sign of `%` follows the DIVIDEND, which is what
  // `a - trunc(a/b)*b` gives for free and what a floor-based remainder would not.
  r = r + (Bits(FId(7.5)  % FId(2.0))  == 0x3FF8000000000000) * 1;        //  1.5
  r = r + (Bits(FId(-7.5) % FId(2.0))  == 0xBFF8000000000000) * 2;        // -1.5
  r = r + (Bits(FId(7.5)  % FId(-2.0)) == 0x3FF8000000000000) * 4;        //  1.5
  r = r + (Bits(FId(-7.5) % FId(-2.0)) == 0xBFF8000000000000) * 8;        // -1.5

  // ---- the row that catches an FP truncation: the sign of zero survives frintz and does
  // NOT survive the integer round trip, and the two lowerings end up with opposite bits.
  r = r + (Bits(FId(-0.0) % FId(3.0))  == 0x8000000000000000) * 0x10;     // -0.0
  r = r + (Bits(FId(0.0)  % FId(3.0))  == 0x0000000000000000) * 0x20;     // +0.0

  // ---- an exact quotient, where the subtraction is x - x and IEEE says the result is +0.0
  // whatever the signs were. A real fmod would return the DIVIDEND's sign for these two.
  r = r + (Bits(FId(5.0)  % FId(2.5))  == 0x0000000000000000) * 0x40;     // +0.0
  r = r + (Bits(FId(-5.0) % FId(2.5))  == 0x0000000000000000) * 0x80;     // +0.0, not -0.0
  r = r + (Bits(FId(-1.5) % FId(0.5))  == 0x0000000000000000) * 0x100;    // +0.0, not -0.0

  // ---- above 2^53, where three rounded steps and an exact remainder part company
  big = FId(100000000.0) * FId(1000000000.0);                             // 10^17, exact
  r = r + (Bits(big % FId(3.0))        == 0x0000000000000000) * 0x200;    // 0.0, NOT 1.0
  big = FId(100000.0) * FId(100000.0);                                    // 10^10, exact
  r = r + (Bits(big % FId(3.0))        == 0x3FF0000000000000) * 0x400;    // 1.0

  // ---- fractional operands, and a divisor larger than the dividend
  // 0.75 AND 0.375 ARE BOTH EXACTLY REPRESENTABLE AND THE LEXER GETS BOTH WRONG, by +1 ULP
  // each -- 0x3FE8000000000001 and 0x3FD8000000000001 (limit #35). That is not a prediction:
  // it is why these two rows came back failing ON THE REFERENCE the first time this file ran,
  // 0x3E7FF instead of 0x3FFFF, with all five arms agreeing. So they are built by exact
  // division from literals the lexer does reproduce. Note that 0.25 and 0.5 are FINE and
  // 0.75 is not: the defect is PER LITERAL, not per digit count, so the only safe rule is to
  // check every one -- which tests/scripts/check_fixture_literals.sh now does.
  t = FId(3.0) / FId(4.0);                                                // 0.75, exactly
  r = r + (Bits(t % FId(0.5))  == 0x3FD0000000000000) * 0x800;            // 0.25
  t = FId(3.0) / FId(8.0);                                                // 0.375, exactly
  r = r + (Bits(FId(1.0) % t)  == 0x3FD0000000000000) * 0x1000;           // 0.25
  r = r + (Bits(FId(10.5) % FId(3.0))   == 0x3FF8000000000000) * 0x2000;  // 1.5
  r = r + (Bits(FId(0.5)  % FId(4.0))   == 0x3FE0000000000000) * 0x4000;  // 0.5, trunc = 0

  // ---- a GLOBAL destination, whose address is computed rather than a frame offset
  g = FId(7.5) % FId(2.0);
  r = r + (Bits(g) == 0x3FF8000000000000) * 0x8000;                       // 1.5

  // ---- a PARAMETER as the operand, which is a different route to the same IC
  r = r + (Bits(Mod2(FId(7.5))) == 0x3FF8000000000000) * 0x10000;         // 1.5

  // ---- and the result consumed by a further F64 operation rather than stored, so the
  // push at the end of the lowering is read by something that would notice its absence
  a = (FId(10.5) % FId(3.0)) + FId(1.0);
  r = r + (Bits(a) == 0x4004000000000000) * 0x20000;                      // 2.5

  return r;
}

I64 Bits(F64 v)
{
  F64 t;
  I64 *p;
  t = v;
  p = &t;
  return *p;
}

F64 FId(F64 v)
{
  return v;
}

F64 Mod2(F64 x)
{
  return x % 2.0;
}
