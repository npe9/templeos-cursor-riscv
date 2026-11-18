// The kernel's own MemCmp, StrCat, MinI64 and (since 3as) MemSet, MemCpy, StrLen, MemSetI64.
//
// WHAT THIS CASE WAS WHEN IT WAS WRITTEN: MemCmp/StrCat/MinI64 were native RISC-V assembly in
// Kernel/Arch/riscv/ArchUtils.HC, beside nine others — MemSet MemCpy StrLen StrCpy StrCmp StrNCmp StrICmp
// StrMatch StrIMatch — all translated off the x86 in Kernel/KUtils.HC. By 2026-11-13 every one of
// those twelve is portable HolyC in Kernel/KUtilsPortable.HC (MULTIARCH 3ap/3ar/3as) and not one
// `asm{}` block among them survives, so the sentence this header used to carry — "are the port's
// own native RISC-V asm" — is no longer true of any of them.
//
// BEHAVIOUR ONLY: bootstrap/holy_rt.h answers to the same names and, since 3as corrected
// HolyMemSet/HolyMemCpy, agrees about all seven — so no row here can tell whose code ran. That is
// tests/scripts/check_blob_imports.sh's job, and all seven are in its MUST_BE_IN_BLOB list.
// What this case IS for is edge cases rather than a happy path: zero counts, equality, both orders
// of difference, unsigned comparison above 0x7F, appending to an empty string and appending an
// empty string, MinI64 across zero and at equality, and — the part x_memgroup.hc cannot see — what
// the WHOLE PROJECT's MemSet/MemCpy/StrLen/MemSetI64 return, with stock's Kernel/KUtils.HC in the
// include closure and the C runtime behind the seam.
#include "/Kernel/Kernel_RV.PRJ"
I64 opaque(I64 v) { return v; }
I64 main()
{
  U8 a[8], b[8], dst[32], m[16];
  I64 w[4];
  I64 r = 0;
  I64 i;
  // MemCmp
  MemCpy(a, "abcd", 5);
  MemCpy(b, "abcd", 5);
  r += (MemCmp(a, b, 4) == 0) * 1;
  r += (MemCmp(a, b, opaque(0)) == 0) * 2;      // zero count never reads
  b[2] = 'z';
  r += (MemCmp(a, b, 4) < 0) * 4;               // 'c' < 'z'
  r += (MemCmp(b, a, 4) > 0) * 8;               // and the other order
  r += (MemCmp(a, b, 2) == 0) * 16;             // difference is past the count
  // Unsigned: 0x80 must compare ABOVE 0x01, which a signed byte load would get backwards.
  a[0] = 0x80;
  b[0] = 0x01;
  r += (MemCmp(a, b, 1) > 0) * 32;
  // StrCat
  dst[0] = 0;
  r += (StrCat(dst, "ab") == dst) * 64;         // returns dst
  StrCat(dst, "cd");
  r += (StrLen(dst) == 4 && dst[0] == 'a' && dst[3] == 'd' && dst[4] == 0) * 128;
  StrCat(dst, "");                              // appending nothing keeps the terminator
  r += (StrLen(dst) == 4 && dst[4] == 0) * 256;
  // MinI64
  r += (MinI64(opaque(3), opaque(7)) == 3) * 512;
  r += (MinI64(opaque(7), opaque(3)) == 3) * 1024;
  r += (MinI64(opaque(-5), opaque(2)) == -5) * 2048;
  r += (MinI64(opaque(4), opaque(4)) == 4) * 4096;
  // ── THE MEMORY GROUP AT KERNEL LEVEL (3as) ──────────────────────────────────────────────
  // Poisoned with a non-NUL sentinel so each row's tail check is a real read, and the I64 buffer
  // with -1 so a zero word fails. Every index touched is inside the poisoned region.
  for (i = 0; i < 16; i++)
    m[i] = 0xEE;
  for (i = 0; i < 4; i++)
    w[i] = -1;
  // MemSet and MemCpy return dst+cnt -- the asm's answer and stock's, not the dst that
  // bootstrap/holy_rt.h returned until 3as. Each row also checks the byte PAST the count.
  r += (MemSet(m, 0x5A, 4) == &m[4] && m[0] == 0x5A && m[3] == 0x5A && m[4] == 0xEE) * 8192;
  r += (MemCpy(&m[8], "ab", 2) == &m[10] && m[8] == 'a' && m[9] == 'b' && m[10] == 0xEE) * 16384;
  // MemSetI64 returns dst, NOT dst+8*cnt as stock's _MEMSET_I64 does; read back as I64s.
  r += (MemSetI64(w, 9, 2) == w && w[0] == 9 && w[1] == 9 && w[2] == -1) * 32768;
  // StrLen counts to the NUL inside a buffer that is still sentinel beyond it.
  MemSet(&m[12], 0x41, 2);
  m[14] = 0;
  r += (StrLen(&m[12]) == 2 && m[15] == 0xEE) * 65536;
  return r;
  // 0x1ffff
}
