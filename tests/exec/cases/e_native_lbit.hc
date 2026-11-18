// The kernel's locked bit operations: LBts, LBtr, LBtc and LBEqu.
//
// These are four asm{} blocks in Kernel/Arch/riscv/ArchUtils.HC. Each one finds the aligned 32-bit word
// that contains byte bit>>3 and does an lr.w/sc.w read-modify-write on it. Bit n of the field
// is bit (n&7) of byte n>>3, the same BYTE addressing that the unlocked Bt/Bts/Btr use, so
// every row below checks BYTES, and no row is a claim about byte order.
//
// THE BEFORE/AFTER MEASUREMENT: this hex was recorded against the ASSEMBLY, before any of it
// moved, and the move to per-backend intrinsics must reproduce it exactly on rv64.
//
// Expected: 0x3FFF
#include "/Kernel/Kernel_RV.PRJ"
U8 g_lo[8];
U8 g_f[16];
U8 g_hi[8];
Bool Clean(I64 skip_byte, U8 want)
{
  // Every byte of g_lo/g_f/g_hi is zero except g_f[skip_byte], which must equal want.
  I64 i;
  for (i = 0; i < 8; i++)
    if (g_lo[i] || g_hi[i])
      return FALSE;
  for (i = 0; i < 16; i++) {
    if (i == skip_byte) {
      if (g_f[i] != want)
        return FALSE;
    } else if (g_f[i])
      return FALSE;
  }
  return TRUE;
}

I64 main()
{
  I64 r = 0, a, b, i;
  MemSet(g_f, 0, 16);
  // 0x1: set a clear bit -> old 0; set it again -> old 1; only that bit is set
  a = LBts(g_f, 3);
  b = LBts(g_f, 3);
  r += (a == 0 && b == 1 && Clean(0, 0x08)) * 0x1;
  // 0x2: reset a set bit -> old 1; reset again -> old 0; field is clean
  a = LBtr(g_f, 3);
  b = LBtr(g_f, 3);
  r += (a == 1 && b == 0 && Clean(-1, 0)) * 0x2;
  // 0x4: complement twice -> old 0 then 1, back to clean
  a = LBtc(g_f, 5);
  b = LBtc(g_f, 5);
  r += (a == 0 && b == 1 && Clean(-1, 0)) * 0x4;
  // 0x8: bit 7 of a byte returns exactly 1, not the mask 0x80
  LBts(g_f, 7);
  a = LBts(g_f, 7);
  r += (a == 1 && Clean(0, 0x80)) * 0x8;
  LBtr(g_f, 7);
  // 0x10: each byte of an aligned word is reached by bit 8*k+1, and only that byte changes
  b = 1;
  for (i = 0; i < 4; i++) {
    a = LBts(g_f, 8 * i + 1);
    if (a != 0 || !Clean(i, 0x02))
      b = 0;
    LBtr(g_f, 8 * i + 1);
  }
  r += b * 0x10;
  // 0x20: an UNALIGNED base -- g_f+1 with bit 30 is byte g_f[4], the NEXT aligned word
  a = LBts(g_f + 1, 30);
  r += (a == 0 && Clean(4, 0x40)) * 0x20;
  a = LBtr(g_f + 1, 30);
  r += (a == 1 && Clean(-1, 0)) * 0x40;
  // 0x80: a bit past 64 -- bit 100 is byte 12, bit 4
  a = LBtc(g_f, 100);
  r += (a == 0 && Clean(12, 0x10)) * 0x80;
  LBtc(g_f, 100);
  // 0x100: a NEGATIVE bit -- bit -1 of g_f+8 is byte g_f[7], bit 7 (the shift is arithmetic)
  a = LBts(g_f + 8, -1);
  r += (a == 0 && Clean(7, 0x80)) * 0x100;
  LBtr(g_f + 8, -1);
  // 0x200: LBEqu(TRUE) sets and returns the old bit
  a = LBEqu(g_f, 9, TRUE);
  b = LBEqu(g_f, 9, TRUE);
  r += (a == 0 && b == 1 && Clean(1, 0x02)) * 0x200;
  // 0x400: LBEqu(FALSE) clears and returns the old bit
  a = LBEqu(g_f, 9, FALSE);
  b = LBEqu(g_f, 9, FALSE);
  r += (a == 1 && b == 0 && Clean(-1, 0)) * 0x400;
  // 0x800: neighbouring bits survive -- fill a word with 0xFF, reset one bit, set it back
  MemSet(g_f, 0xFF, 4);
  a = LBtr(g_f, 18);
  b = (g_f[0] == 0xFF && g_f[1] == 0xFF && g_f[2] == 0xFB && g_f[3] == 0xFF);
  r += (a == 1 && b) * 0x800;
  a = LBts(g_f, 18);
  b = (g_f[2] == 0xFF);
  MemSet(g_f, 0, 4);
  r += (a == 0 && b && Clean(-1, 0)) * 0x1000;
  // 0x2000: complement in a full word flips only its bit, and returns 1
  MemSet(g_f, 0xFF, 4);
  a = LBtc(g_f, 31);
  b = (g_f[3] == 0x7F && g_f[0] == 0xFF);
  MemSet(g_f, 0, 4);
  r += (a == 1 && b && Clean(-1, 0)) * 0x2000;
  return r;
  // 0x3FFF
}
