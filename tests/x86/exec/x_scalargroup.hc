// The scalar integer group out of Kernel/Arch/riscv/ArchUtils.HC's assembly (MULTIARCH 3au), starting with
// ModU64 -- the one with a portability question the other seven do not have. It needs UNSIGNED
// 64-bit divide AND remainder, and two of the five arms this case runs on are 32-bit.
//
// Expected: 0x7FF. The VALUE is pinned in tests/exec/oracle_manifest.tsv, not here -- this file
// runs under the cross-ISA differential too, which only checks that the arms AGREE, and five
// arms agreeing on a wrong answer is a shape this port has measured three times.
//
// ModU64(q,d) has THREE answers across the tree for d==0: the RV asm this replaces returned 0
// and left *q alone; stock x86 ICModU64 emits DIV and FAULTS; the GUEST RV lowering
// (Compiler/BackB_RV.HC ICModU64RV) checks nothing, so divu-by-zero gives *q=all-ones and
// returns the dividend. This is a pure conversion, so the asm's answer is what is pinned here.
#include "/Kernel/KUtilsPortable"

U64 opaque(U64 v)
{
  return v;
}

I64 iopaque(I64 v)
{
  return v;
}

I64 main()
{
  I64 res;
  U64 q;
  U64 r;
  U64 guard;
  I64 sa;
  I64 sb;
  I64 sguard;

  res = 0;

  // 0x001 quotient written back, remainder returned
  q = opaque(100);
  r = ModU64(&q, opaque(7));
  if (q == 14 && r == 2)
    res = res + 0x1;

  // 0x002 exact division leaves remainder 0
  q = opaque(100);
  r = ModU64(&q, opaque(10));
  if (q == 10 && r == 0)
    res = res + 0x2;

  // 0x004 divisor larger than the dividend
  q = opaque(3);
  r = ModU64(&q, opaque(10));
  if (q == 0 && r == 3)
    res = res + 0x4;

  // 0x008 UNSIGNED: a dividend with the high bit set. Signed division would give a negative
  // quotient here, so this row is what proves the arms do divu/remu and not div/rem.
  q = opaque(0x8000000000000000);
  r = ModU64(&q, opaque(3));
  if (q == 0x2AAAAAAAAAAAAAAA && r == 2)
    res = res + 0x8;

  // 0x010 UNSIGNED divisor with the high bit set: quotient 0, remainder the dividend.
  q = opaque(5);
  r = ModU64(&q, opaque(0x8000000000000000));
  if (q == 0 && r == 5)
    res = res + 0x10;

  // 0x020 both high-bit: 0xFFFFFFFFFFFFFFFF / 0x8000000000000000 is 1 unsigned, 0 signed-ish
  q = opaque(0xFFFFFFFFFFFFFFFF);
  r = ModU64(&q, opaque(0x8000000000000000));
  if (q == 1 && r == 0x7FFFFFFFFFFFFFFF)
    res = res + 0x20;

  // 0x040 d==0 returns 0 AND LEAVES *q UNCHANGED -- the asm's answer, not stock's fault and not
  // the guest lowering's all-ones. Both halves matter: a body that divided first would have
  // written *q before returning.
  q = opaque(1234);
  r = ModU64(&q, opaque(0));
  if (r == 0 && q == 1234)
    res = res + 0x40;

  // 0x080 d==1 is the identity on the quotient
  q = opaque(0xDEADBEEF);
  r = ModU64(&q, opaque(1));
  if (q == 0xDEADBEEF && r == 0)
    res = res + 0x80;

  // 0x100 NULL q returns 0 -- a branch the assembly never had (it loaded 0(a0) unconditionally).
  if (ModU64(0, opaque(7)) == 0)
    res = res + 0x100;

  // 0x200 the NEIGHBOUR word is untouched. ModU64 writes through a U64*, and an 8-byte store is
  // the right width here, but this port has shipped two narrow-store bugs and the row is cheap.
  q = opaque(77);
  guard = opaque(0xA5A5A5A5A5A5A5A5);
  ModU64(&q, opaque(7));
  if (q == 11 && guard == 0xA5A5A5A5A5A5A5A5)
    res = res + 0x200;

  // 0x400 zero dividend
  q = opaque(0);
  r = ModU64(&q, opaque(9));
  if (q == 0 && r == 0)
    res = res + 0x400;


  // ── ToUpper ───────────────────────────────────────────────────────────────────────────
  // 0x800 'a' -> 'A'; 0x1000 'z' -> 'Z'; 0x2000 'A' unchanged
  if (ToUpper(iopaque('a')) == 'A')
    res = res + 0x800;
  if (ToUpper(iopaque('z')) == 'Z')
    res = res + 0x1000;
  if (ToUpper(iopaque('A')) == 'A')
    res = res + 0x2000;
  // 0x4000 the two characters ADJACENT to the range, which an off-by-one would fold
  if (ToUpper(iopaque('`')) == '`' && ToUpper(iopaque('{')) == '{')
    res = res + 0x4000;
  // 0x8000 / 0x10000 the width rows. KernelB.HH declares the parameter U8, but nothing narrows
  // the argument -- measured against the ASM before converting, and the body must match. A U8
  // parameter would make the first 0 and fold the second to 'A'.
  if (ToUpper(iopaque(-1)) == -1)
    res = res + 0x8000;
  if (ToUpper(iopaque(0x161)) == 0x161)
    res = res + 0x10000;

  // ── AbsI64 ────────────────────────────────────────────────────────────────────────────
  if (AbsI64(iopaque(-7)) == 7)
    res = res + 0x20000;
  if (AbsI64(iopaque(7)) == 7)
    res = res + 0x40000;
  // 0x80000 AbsI64(I64_MIN) is I64_MIN: negating the most negative I64 overflows back to itself.
  // The one input where the name lies, and it lied in the assembly too.
  if (AbsI64(iopaque(0x8000000000000000)) == 0x8000000000000000)
    res = res + 0x80000;

  // ── MaxI64 / MinI64 ───────────────────────────────────────────────────────────────────
  if (MaxI64(iopaque(3), iopaque(9)) == 9)
    res = res + 0x100000;
  // 0x200000 SIGNED: an unsigned compare would make -1 the larger
  if (MaxI64(iopaque(-1), iopaque(1)) == 1)
    res = res + 0x200000;
  if (MaxI64(iopaque(5), iopaque(5)) == 5)
    res = res + 0x400000;
  if (MinI64(iopaque(3), iopaque(9)) == 3)
    res = res + 0x800000;
  if (MinI64(iopaque(-1), iopaque(1)) == -1)
    res = res + 0x1000000;
  if (MinI64(iopaque(5), iopaque(5)) == 5)
    res = res + 0x2000000;

  // ── ClampI64 ──────────────────────────────────────────────────────────────────────────
  if (ClampI64(iopaque(5), iopaque(0), iopaque(10)) == 5)
    res = res + 0x4000000;
  if (ClampI64(iopaque(-3), iopaque(0), iopaque(10)) == 0)
    res = res + 0x8000000;
  if (ClampI64(iopaque(50), iopaque(0), iopaque(10)) == 50 - 40)
    res = res + 0x10000000;
  // 0x20000000 the two inclusive endpoints -- "Clamp to I64 [] range" per KernelB.HH:125
  if (ClampI64(iopaque(0), iopaque(0), iopaque(10)) == 0 &&
      ClampI64(iopaque(10), iopaque(0), iopaque(10)) == 10)
    res = res + 0x20000000;
  // 0x40000000 lo > hi, where this port and STOCK DISAGREE. Stock _CLAMP_I64 clamps sequentially
  // (CMOVL then CMOVG) and returns hi = 5. The RV asm returned at the first hit, giving lo = 10,
  // and this is a pure conversion, so 10 is the answer. Measured against the asm before it was
  // deleted. Do not "fix" this row to 5 without moving the body in the same commit.
  if (ClampI64(iopaque(0), iopaque(10), iopaque(5)) == 10)
    res = res + 0x40000000;

  // ── SqrI64 ────────────────────────────────────────────────────────────────────────────
  if (SqrI64(iopaque(5)) == 25)
    res = res + 0x80000000;
  // 0x100000000 wraps: (2^32)^2 is 2^64, which is 0 in 64 bits
  if (SqrI64(iopaque(0x100000000)) == 0)
    res = res + 0x100000000;

  // ── SwapI64 ───────────────────────────────────────────────────────────────────────────
  sa = iopaque(11);
  sb = iopaque(22);
  sguard = iopaque(0x5A5A5A5A5A5A5A5A);
  SwapI64(&sa, &sb);
  if (sa == 22 && sb == 11 && sguard == 0x5A5A5A5A5A5A5A5A)
    res = res + 0x200000000;
  // 0x400000000 aliasing: both pointers the same slot must leave it alone, not zero it
  sa = iopaque(33);
  SwapI64(&sa, &sa);
  if (sa == 33)
    res = res + 0x400000000;
  // 0x800000000 the NULL guard the assembly never had -- it loaded 0(a0) unconditionally
  sa = iopaque(44);
  SwapI64(&sa, 0);
  SwapI64(0, &sa);
  if (sa == 44)
    res = res + 0x800000000;

  return res;
  // 0xfffffffff
}
