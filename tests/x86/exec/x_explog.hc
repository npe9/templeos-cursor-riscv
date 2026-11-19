// Exp and Ln out of Kernel/Arch/riscv/ArchUtils.HC's RV64D assembly into portable HolyC
// (KUtilsPortable.HC). On rv64 the HolyC was compared with the asm it replaced, bit for bit, on
// 9,601 inputs. This case asks the other question: do the other arms compute the SAME bits? The
// answer is a fold of every result's bit pattern, so one ulp anywhere changes it. The value is
// pinned in tests/exec/oracle_manifest.tsv, where it was checked against the same algorithm in
// IEEE doubles outside the compiler; the differential checks the arms agree with rv64.
//
// Every input is dyadic or written as its bit pattern: a decimal F64 literal is not correctly
// rounded (HOLYC_STRUCT_LIMITS.md #35), and `1e-300` alone lands one ulp low.
#include "/Kernel/KUtilsPortable"
U64 Fold(U64 h, F64 v)
{
  U64 b = v(U64);
  h = (h * 0x100000001B3) ^ b;
  return h;
}

I64 main()
{
  U64 h = 0xCBF29CE484222325;
  F64 x;
  I64 i;
  // Exp over [-60, 60] in steps of 1.25, plus the overflow/underflow edges.
  for (i = -48; i <= 48; i++) {
    x = ToF64(i) * 1.25;
    h = Fold(h, Exp(x));
  }
  h = Fold(h, Exp(0.0));
  h = Fold(h, Exp(1.0));
  h = Fold(h, Exp(-1.0));
  h = Fold(h, Exp(709.5));
  h = Fold(h, Exp(-746.0));
  h = Fold(h, Exp(700.25));
  h = Fold(h, Exp(-700.25));
  // Ln on a ladder from 2^-10 up to about 2,550, plus the edges.
  x = 0.0009765625;
  for (i = 0; i < 90; i++) {
    h = Fold(h, Ln(x));
    x = x * 1.125 + 0.0078125;
  }
  h = Fold(h, Ln(1.0));
  h = Fold(h, Ln(2.0));
  // 1e-300 and 1e300
  h = Fold(h, Ln(0x01A56E1FC2F8F359(F64)));
  h = Fold(h, Ln(0x7E37E43C8800759C(F64)));
  h = Fold(h, Ln(0.0));
  h = Fold(h, Ln(-3.0));
  return h;
}
