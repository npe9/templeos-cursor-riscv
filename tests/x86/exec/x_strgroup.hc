// THE X2a PAYOFF FOR THE `_extern` STRING GROUP: StrCpy, StrCmp, StrNCmp, StrICmp, StrMatch and
// StrIMatch, all six of which were RISC-V assembly in Kernel/Arch/riscv/ArchUtils.HC until 2026-11-13 and so
// REFUSED on x86-64, arm64, arm32 and m68k. As with x_strcat.hc this includes the kernel's own
// file rather than a copy, so what runs on five arms is what the kernel compiles.
//
// Expected: 0x3FFFF. The VALUE is pinned in tests/exec/oracle_manifest.tsv, not here --
// `cross-exec-oracle` compares the four arms against rv64 and has nothing to compare rv64 to, so
// it cannot fail on a wrong answer all five compute alike (measured for StrCat; see 3aq).
//
// Buffers are poisoned with a non-NUL sentinel and given a zeroed tail, for the reason 3aq's
// four-run table records: a row that reads a byte nobody wrote asserts only what the stack held,
// and a mutation that runs off the end can corrupt the result variable instead of the answer.
#include "/Kernel/KUtilsPortable"

I64 main()
{
  U8 buf[32];
  U8 *hay;
  U8 *r;
  I64 res;
  I64 i;

  res = 0;
  for (i = 0; i < 16; i++)
    buf[i] = 0xFF;
  for (i = 16; i < 32; i++)
    buf[i] = 0;

  // ── StrCpy ──────────────────────────────────────────────────────────────────────────────
  // 0x00001 copies and terminates, 0x00002 returns dst (the asm returned a0; StrA.HC says U0)
  r = StrCpy(buf, "hello");
  if (buf[0] == 'h' && buf[4] == 'o' && buf[5] == 0)
    res = res + 1;
  if (r == buf)
    res = res + 2;
  // 0x00004 a shorter copy re-terminates rather than leaving the old tail
  StrCpy(buf, "hi");
  if (buf[0] == 'h' && buf[1] == 'i' && buf[2] == 0)
    res = res + 4;

  // ── StrCmp ──────────────────────────────────────────────────────────────────────────────
  // 0x00008 equal, 0x00010 less, 0x00020 greater
  StrCpy(buf, "hello");
  if (StrCmp(buf, "hello") == 0)
    res = res + 8;
  if (StrCmp(buf, "help") < 0)
    res = res + 16;
  if (StrCmp("abd", "abc") > 0)
    res = res + 32;
  // 0x00040 a prefix is LESS than the longer string (the NUL compares low)
  if (StrCmp("ab", "abc") < 0)
    res = res + 64;
  // 0x00080 the difference is between UNSIGNED bytes: 0x80 is ABOVE 'a', not below it
  buf[16] = 0x80;
  buf[17] = 0;
  if (StrCmp(&buf[16], "a") > 0)
    res = res + 128;

  // ── StrNCmp ─────────────────────────────────────────────────────────────────────────────
  // 0x00100 equal within n, 0x00200 difference beyond n is not seen, 0x00400 n == 0 is equal
  if (StrNCmp("hello", "help", 3) == 0)
    res = res + 256;
  if (StrNCmp("hello", "help", 4) != 0)
    res = res + 512;
  if (StrNCmp("abc", "xyz", 0) == 0)
    res = res + 1024;
  // 0x00800 it stops at a NUL inside n rather than reading past it
  if (StrNCmp("ab", "ab", 16) == 0)
    res = res + 2048;

  // ── StrICmp ─────────────────────────────────────────────────────────────────────────────
  // 0x01000 folds, 0x02000 still orders non-letters
  if (StrICmp("HeLLo", "hello") == 0)
    res = res + 4096;
  if (StrICmp("abc", "abd") < 0)
    res = res + 8192;

  // ── StrMatch / StrIMatch ────────────────────────────────────────────────────────────────
  hay = "hello world";
  // 0x04000 found mid-string, 0x08000 absent, 0x10000 case-folded match
  if (StrMatch("world", hay, 0) == hay + 6)
    res = res + 16384;
  if (StrMatch("xyz", hay, 0) == 0)
    res = res + 32768;
  if (StrIMatch("WORLD", hay, 0) == hay + 6)
    res = res + 65536;
  // 0x20000 THE BEHAVIOUR CHANGE: an empty needle matches at the start, as stock x86 _STRMATCH
  // does (Kernel/StrA.HC:222). The RISC-V assembly this replaces tested the haystack first and
  // returned 0 -- it was the outlier among the port's definers (3ao).
  if (StrMatch("", hay, 0) == hay && StrIMatch("", hay, 0) == hay)
    res = res + 131072;

  return res;
}
