// The three locked bit primitives, LBtsPrim/LBtrPrim/LBtcPrim (`_intern IC_LOCK_BT*`), on
// every arm. They are the bodies of the kernel's LBts/LBtr/LBtc (docs/SELF_HOST_PER_ISA.md
// S0.2), and tests/exec/cases/e_native_lbit.hc pins the same rows against the kernel's
// closure on rv64.
//
// Bit n of the field is bit (n&7) of byte n>>3, so every row checks BYTES of a guarded
// field and none of them is a byte-order claim: rv64/rv32/x86-64 reach the byte through
// its aligned little-endian word, arm64/arm32/m68k through a byte-wide exclusive or cas.b.
//
// The calls are to the PRIMITIVES, not to wrappers, so tests/scripts/check_xchg_atomic.sh
// can require the atomic form at every call site here.
//
// Expected: 0x1FFF
public _intern IC_LOCK_BTS Bool LBtsPrim(U8 *bit_field, I64 bit);
public _intern IC_LOCK_BTR Bool LBtrPrim(U8 *bit_field, I64 bit);
public _intern IC_LOCK_BTC Bool LBtcPrim(U8 *bit_field, I64 bit);
U8 g_lo[8];
U8 g_f[16];
U8 g_hi[8];
U0 Fill(I64 n, U8 v)
{
  I64 i;
  for (i = 0; i < n; i++)
    g_f[i] = v;
}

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
  Fill(16, 0);
  // 0x1: set a clear bit -> old 0; set it again -> old 1; only that bit is set
  a = LBtsPrim(g_f, 3);
  b = LBtsPrim(g_f, 3);
  r += (a == 0 && b == 1 && Clean(0, 0x08)) * 0x1;
  // 0x2: reset a set bit -> old 1; reset again -> old 0; field is clean
  a = LBtrPrim(g_f, 3);
  b = LBtrPrim(g_f, 3);
  r += (a == 1 && b == 0 && Clean(-1, 0)) * 0x2;
  // 0x4: complement twice -> old 0 then 1, back to clean
  a = LBtcPrim(g_f, 5);
  b = LBtcPrim(g_f, 5);
  r += (a == 0 && b == 1 && Clean(-1, 0)) * 0x4;
  // 0x8: bit 7 of a byte returns exactly 1, not the mask 0x80
  LBtsPrim(g_f, 7);
  a = LBtsPrim(g_f, 7);
  r += (a == 1 && Clean(0, 0x80)) * 0x8;
  LBtrPrim(g_f, 7);
  // 0x10: each byte of an aligned word is reached by bit 8*k+1, and only that byte changes
  b = 1;
  for (i = 0; i < 4; i++) {
    a = LBtsPrim(g_f, 8 * i + 1);
    if (a != 0 || !Clean(i, 0x02))
      b = 0;
    LBtrPrim(g_f, 8 * i + 1);
  }
  r += b * 0x10;
  // 0x20: an UNALIGNED base -- g_f+1 with bit 30 is byte g_f[4], the NEXT aligned word
  a = LBtsPrim(g_f + 1, 30);
  r += (a == 0 && Clean(4, 0x40)) * 0x20;
  a = LBtrPrim(g_f + 1, 30);
  r += (a == 1 && Clean(-1, 0)) * 0x40;
  // 0x80: a bit past 64 -- bit 100 is byte 12, bit 4
  a = LBtcPrim(g_f, 100);
  r += (a == 0 && Clean(12, 0x10)) * 0x80;
  LBtcPrim(g_f, 100);
  // 0x100: a NEGATIVE bit -- bit -1 of g_f+8 is byte g_f[7], bit 7 (the shift is arithmetic)
  a = LBtsPrim(g_f + 8, -1);
  r += (a == 0 && Clean(7, 0x80)) * 0x100;
  LBtrPrim(g_f + 8, -1);
  // 0x200: neighbouring bits survive -- fill a word with 0xFF, reset one bit, set it back
  Fill(4, 0xFF);
  a = LBtrPrim(g_f, 18);
  b = (g_f[0] == 0xFF && g_f[1] == 0xFF && g_f[2] == 0xFB && g_f[3] == 0xFF);
  r += (a == 1 && b) * 0x200;
  a = LBtsPrim(g_f, 18);
  b = (g_f[2] == 0xFF);
  Fill(4, 0);
  r += (a == 0 && b && Clean(-1, 0)) * 0x400;
  // 0x800: complement in a full word flips only its bit, and returns 1
  Fill(4, 0xFF);
  a = LBtcPrim(g_f, 31);
  b = (g_f[3] == 0x7F && g_f[0] == 0xFF);
  Fill(4, 0);
  r += (a == 1 && b && Clean(-1, 0)) * 0x800;
  // 0x1000: the last byte of the field -- bit 126 is byte 15, bit 6. (The pair arms' HIGH word
  // of the bit index is exercised by the negative row 0x100, where it is 0xFFFFFFFF.)
  a = LBtsPrim(g_f, 126);
  b = LBtrPrim(g_f, 126);
  r += (a == 0 && b == 1 && Clean(-1, 0)) * 0x1000;
  return r;
  // 0x1FFF
}
