// Verifies ModU64 / BFieldExtU32 / BFieldOrU32 against the stock KernelB semantics: the third
// argument is a bit COUNT and a PATTERN, never a high bit index.
//
// The header said "native RISC-V" until MULTIARCH 3aw. All three are now PORTABLE HolyC in
// Kernel/KUtilsPortable.HC, and the byte-level rows below are the reason the two bit-field
// bodies compose eight bytes by hand instead of transliterating the assembly's unaligned
// `ld`: buf[0]==0xF0 is LITTLE-ENDIAN bit numbering, so a `*(U64 *)` body would answer
// differently on m68k. tests/x86/exec/x_bitgroup.hc runs the same claims on all five arms.
#include "/Kernel/Kernel_RV.PRJ"
I64 main()
{
  I64 r = 0;
  U64 q = 100;
  I64 m = ModU64(&q, 7);
  // 100/7=14 rem 2
  r += (m == 2) * 1;
  r += (q == 14) * 2;
  U8 buf[8];
  MemSet(buf, 0, 8);
  // Stock: OR pattern 0xFF at bit 4 → bits 4..11 set (byte0=0xF0, byte1=0x0F).
  BFieldOrU32(buf, 4, 0xFF);
  r += (BFieldExtU32(buf, 4, 8) == 0xFF) * 4;
  r += (buf[0] == 0xF0) * 8;
  r += (buf[1] == 0x0F) * 16;
  r += (BFieldExtU32(buf, 6, 4) == 0xF) * 32;
  // middle 4 bits starting at bit 6
  U64 q2 = 55;
  I64 m0 = ModU64(&q2, 0);
  // d==0 guard
  r += (m0 == 0 && q2 == 55) * 64;
  return r;
  // 0x7F
}
