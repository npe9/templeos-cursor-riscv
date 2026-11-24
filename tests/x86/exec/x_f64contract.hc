// Sqrt, Sqr AND Abs, ONE BODY PER ISA.
//
// The kernel's F64 primitives are ordinary calls with one body per ISA in Kernel/Arch/<isa>/
// (DECISION 2026-11-19: no IC for them). This case includes the CURRENT target's ArchF64.HC, so
// every arm runs its own: rv64's and rv32's RISC-V, the other four arms' raw bytes.
//
// Every expected value is a BIT PATTERN computed outside this tree (IEEE double, correctly
// rounded), and every input is built from bits too: a decimal F64 literal can lex one ULP off
// (HolyC limit #35), which would move the input, not the answer. So a row cannot pass by every
// arm agreeing on a wrong value. NaN is judged by its bits -- the contract is NaN-ness, the
// payload differs by ISA -- except for Abs, which is bitwise everywhere.
//
// A fully passing run returns 0xFFF.
F64 Sqrt(F64 d);
F64 Sqr(F64 d);
F64 Abs(F64 d);
#include "/Kernel/Arch/Target/ArchF64"
F64 FromBits(I64 b)
{
  return *(F64 *) & b;
}

I64 Bits(F64 d)
{
  return *(I64 *) & d;
}

I64 IsNaN(I64 b)
{
  return ((b >> 52) & 0x7FF) == 0x7FF && (b & 0xFFFFFFFFFFFFF) != 0;
}
// The inputs are stored first and read back from memory at each call, NOT passed as the direct
// result of FromBits(): on a pair arm that result is still in the result registers when the next
// call is made (rv32's a0:a1), so a body reading the wrong register for the high word got the
// right bits by coincidence and passed (measured: rv32-asp-sqrt-wrong-high did not fire).
F64 g_in[14];
I64 main()
{
  I64 n = 0;
  // Filled at run time: m68k refuses a non-zero initialised global (M12).
  g_in[0] = FromBits(0x4000000000000000);
  g_in[1] = FromBits(0x4008000000000000);
  g_in[2] = FromBits(0x7E37E43C8800759C);
  g_in[3] = FromBits(0x000012688B70E62B);
  g_in[4] = FromBits(0x8000000000000000);
  g_in[5] = FromBits(0xBFF0000000000000);
  g_in[6] = FromBits(0x3FF199999999999A);
  g_in[7] = FromBits(0x3FD5555555555555);
  g_in[8] = FromBits(0x6974E718D7D7625A);
  g_in[9] = FromBits(0x16687E92154EF7AC);
  g_in[10] = FromBits(0xC008000000000000);
  g_in[11] = FromBits(0xC004000000000000);
  g_in[12] = FromBits(0xFFF8000000000001);
  g_in[13] = FromBits(0x3FF8000000000000);
  // 0x001 sqrt(2), 0x002 sqrt(3): the last bit is the whole question
  n = n + (Bits(Sqrt(g_in[0])) == 0x3FF6A09E667F3BCD) * 0x001;
  n = n + (Bits(Sqrt(g_in[1])) == 0x3FFBB67AE8584CAA) * 0x002;
  // 0x004 sqrt(1e300), 0x008 sqrt of a SUBNORMAL (1e-310)
  n = n + (Bits(Sqrt(g_in[2])) == 0x5F138D352E5096AF) * 0x004;
  n = n + (Bits(Sqrt(g_in[3])) == 0x1FC1297872D9CBAE) * 0x008;
  // 0x010 sqrt(-0.0) is -0.0 (IEEE), and 0x020 sqrt(-1) is a NaN
  n = n + (Bits(Sqrt(g_in[4])) == 0x8000000000000000) * 0x010;
  n = n + IsNaN(Bits(Sqrt(g_in[5]))) * 0x020;
  // 0x040 1.1*1.1 and 0x080 (1/3)*(1/3), rounded once
  n = n + (Bits(Sqr(g_in[6])) == 0x3FF35C28F5C28F5D) * 0x040;
  n = n + (Bits(Sqr(g_in[7])) == 0x3FBC71C71C71C71C) * 0x080;
  // 0x100 overflow to +inf, and underflow to +0 with the sign of a product of two positives
  n = n + (Bits(Sqr(g_in[8])) == 0x7FF0000000000000 && Bits(Sqr(g_in[9])) == 0 && Bits(Sqr(g_in[10])) == 0x4022000000000000) * 0x100;
  // 0x200 Abs(-2.5) and Abs(+1.5) -- a POSITIVE input too, or negation passes -- 0x400 Abs(-0.0) is +0.0, 0x800 Abs of a NaN keeps its payload
  n = n + (Bits(Abs(g_in[11])) == 0x4004000000000000 && Bits(Abs(g_in[13])) == 0x3FF8000000000000) * 0x200;
  n = n + (Bits(Abs(g_in[4])) == 0) * 0x400;
  n = n + (Bits(Abs(g_in[12])) == 0x7FF8000000000001) * 0x800;
  return n;
}
