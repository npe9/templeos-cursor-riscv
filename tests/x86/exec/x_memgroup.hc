// THE X2a PAYOFF FOR THE MEMORY GROUP: MemSet, MemCpy, MemCmp, StrLen and MemSetI64, all five of
// which were RISC-V assembly in Kernel/Arch/riscv/ArchUtils.HC until 2026-11-13 and so REFUSED on x86-64,
// arm64, arm32 and m68k. As with x_strcat.hc and x_strgroup.hc this includes the kernel's own
// file rather than a copy, so what runs on five arms is what the kernel compiles.
//
// Expected: 0x3FFFFFFF. The VALUE is pinned in tests/exec/oracle_manifest.tsv, not here --
// `cross-exec-oracle` compares the four arms against rv64 and has nothing to compare rv64 to, so
// it cannot fail on a wrong answer all five compute alike (measured for StrCat; see 3aq).
//
// WHAT THESE ROWS ARE FOR, beyond "the arms can compile it". The conversion is a PURE one: each
// body returns what the asm returned, and these rows pin the three answers the tree's four
// definers disagree about (docs/MULTIARCH.md 3as), so a later change of mind has to be deliberate:
//
//   * MemSet/MemCpy return dst+cnt, not dst. bootstrap/holy_rt.h returned dst until this commit,
//     so this is also the row that WOULD have caught the C runtime standing in for the body.
//   * MemSetI64 returns dst, not dst+8*cnt, which is what stock `_MEMSET_I64` returns.
//   * MemCmp returns the UNSIGNED BYTE DIFFERENCE, not stock `_MEMCMP`'s -1/0/+1. Rows 0x020000
//     and 0x040000 pin the magnitude on purpose; sign alone would pass under either rule.
//
// Two shapes a happy path misses, both of which this compiler has got wrong before:
//   * the TAIL. Every fill and copy here is followed by a row asserting the bytes PAST it are
//     still the sentinel. A narrow store that came out 8 bytes wide is invisible otherwise, and
//     the memory index records two such bugs.
//   * the LOW BYTE. MemSet(p,0x1AB,n) must store 0xAB, as the asm's `sb` did.
//
// Buffers are poisoned with a non-NUL sentinel for the reason 3aq's four-run table records: a row
// that reads a byte nobody wrote asserts only what the stack held, and a mutation that runs off
// the end can corrupt the result variable instead of the answer. Every index checked below is
// inside the poisoned region, and the I64 buffer is poisoned with -1 so a zero word is a failure.
#include "/Kernel/KUtilsPortable"

I64 opaque(I64 v)
{
  return v;
}

I64 main()
{
  U8 buf[64];
  I64 wbuf[8];
  I64 res;
  I64 i;

  res = 0;
  for (i = 0; i < 64; i++)
    buf[i] = 0xEE;
  for (i = 0; i < 8; i++)
    wbuf[i] = -1;

  // ── MemSet ──────────────────────────────────────────────────────────────────────────────
  // 0x0000001 returns dst+cnt (the asm walked a0 to the end; stock's _MEMSET does the same)
  if (MemSet(buf, 0x11, 8) == buf + 8)
    res = res + 0x0000001;
  // 0x0000002 and it actually filled, 0x0000004 and ONLY those eight bytes
  if (buf[0] == 0x11 && buf[7] == 0x11)
    res = res + 0x0000002;
  if (buf[8] == 0xEE && buf[15] == 0xEE)
    res = res + 0x0000004;
  // 0x0000008 the LOW BYTE of val, and 0x0000010 nothing past the count
  MemSet(&buf[16], 0x1AB, 4);
  if (buf[16] == 0xAB && buf[19] == 0xAB)
    res = res + 0x0000008;
  if (buf[20] == 0xEE)
    res = res + 0x0000010;
  // 0x0000020 a zero count writes nothing and returns dst unmoved
  if (MemSet(&buf[21], 0x22, opaque(0)) == &buf[21] && buf[21] == 0xEE)
    res = res + 0x0000020;

  // ── MemCpy ──────────────────────────────────────────────────────────────────────────────
  // 0x0000040 returns dst+cnt, 0x0000080 copied, 0x0000100 and no further.
  // `&buf[28]`, NOT the natural `&buf[24] + 4`: adding an integer to `&array[i]` scales by EIGHT
  // in this compiler, not by the element size -- limit #4's second surface, pinned in
  // tests/exec/cases/e_amp_index_plus_int.hc. The first draft of this row used it and failed, and
  // it failed for the COMPILER's reason, not MemCpy's. Do not simplify it back.
  if (MemCpy(&buf[24], "abcd", 4) == &buf[28])
    res = res + 0x0000040;
  if (buf[24] == 'a' && buf[27] == 'd')
    res = res + 0x0000080;
  if (buf[28] == 0xEE)
    res = res + 0x0000100;
  // 0x0000200 a zero count writes nothing and returns dst unmoved
  if (MemCpy(&buf[29], "xy", opaque(0)) == &buf[29] && buf[29] == 0xEE)
    res = res + 0x0000200;
  // 0x0000400 FORWARD overlap is defined: KernelB.HH says "Only goes fwd", and both the asm and
  // the body copy ascending, so dst < src shifts the run down. 0x0000800 the source tail is
  // beyond the count and must not move.
  buf[32] = 1;
  buf[33] = 2;
  buf[34] = 3;
  buf[35] = 4;
  buf[36] = 5;
  MemCpy(&buf[32], &buf[33], 4);
  if (buf[32] == 2 && buf[33] == 3 && buf[34] == 4 && buf[35] == 5)
    res = res + 0x0000400;
  if (buf[36] == 5)
    res = res + 0x0000800;

  // ── MemCmp ──────────────────────────────────────────────────────────────────────────────
  MemCpy(&buf[40], "abcd", 4);
  MemCpy(&buf[48], "abcd", 4);
  // 0x0001000 equal runs, 0x0002000 a zero count reads nothing
  if (MemCmp(&buf[40], &buf[48], 4) == 0)
    res = res + 0x0001000;
  if (MemCmp(&buf[40], &buf[48], opaque(0)) == 0)
    res = res + 0x0002000;
  buf[50] = 'z';
  // 0x0004000 / 0x0008000 both orders of difference, 0x0010000 a difference past the count
  if (MemCmp(&buf[40], &buf[48], 4) < 0)
    res = res + 0x0004000;
  if (MemCmp(&buf[48], &buf[40], 4) > 0)
    res = res + 0x0008000;
  if (MemCmp(&buf[40], &buf[48], 2) == 0)
    res = res + 0x0010000;
  // 0x0020000 the MAGNITUDE is the byte difference, not stock's -1
  if (MemCmp(&buf[40], &buf[48], 4) == 'c' - 'z')
    res = res + 0x0020000;
  // 0x0040000 and the load is UNSIGNED (`lbu`): 0x80 is 127 ABOVE 0x01, not 129 below it
  buf[40] = 0x80;
  buf[48] = 0x01;
  if (MemCmp(&buf[40], &buf[48], 1) == 127)
    res = res + 0x0040000;

  // ── StrLen ──────────────────────────────────────────────────────────────────────────────
  // 0x0080000 a string and an empty string, 0x0100000 the NULL guard the asm did not have
  if (StrLen("abcd") == 4 && StrLen("") == 0)
    res = res + 0x0080000;
  if (StrLen(0) == 0)
    res = res + 0x0100000;
  // 0x0200000 and it counts to the NUL, not to the end of the buffer
  MemSet(&buf[56], 0x41, 4);
  buf[58] = 0;
  if (StrLen(&buf[56]) == 2)
    res = res + 0x0200000;

  // ── MemSetI64 ───────────────────────────────────────────────────────────────────────────
  // 0x0400000 returns dst, NOT dst+8*cnt (stock's _MEMSET_I64 returns the end; the asm did not)
  if (MemSetI64(wbuf, 0x1234, 4) == wbuf)
    res = res + 0x0400000;
  // 0x0800000 wrote whole I64s -- read back AS I64s, so no arm's byte order is being asserted
  if (wbuf[0] == 0x1234 && wbuf[3] == 0x1234)
    res = res + 0x0800000;
  // 0x1000000 and the fifth word is still the sentinel
  if (wbuf[4] == -1)
    res = res + 0x1000000;
  // 0x2000000 and a zero count writes nothing and returns dst
  if (MemSetI64(&wbuf[5], 7, opaque(0)) == &wbuf[5] && wbuf[5] == -1)
    res = res + 0x2000000;

  // ── THE NULL GUARDS THE ASSEMBLY NEVER HAD ──────────────────────────────────────────────
  // Each asm block dereferenced its pointer argument unconditionally and faulted; the bodies
  // guard, which is a superset for every input the assembly survives (the same argument
  // x_strcat.hc's 0x080/0x100 rows make for StrCat). Without these four rows the guards are
  // four unexercised branches in code this commit wrote.
  // 0x4000000 MemSet, 0x8000000 MemCpy (both dst and src), 0x10000000 MemCmp, 0x20000000 MemSetI64
  if (MemSet(0, 0x33, 4) == 0)
    res = res + 0x4000000;
  if (MemCpy(0, "ab", 2) == 0 && MemCpy(&buf[60], 0, 2) == &buf[60] && buf[60] == 0xEE)
    res = res + 0x8000000;
  if (MemCmp(0, "ab", 2) == 0 && MemCmp("ab", 0, 2) == 0)
    res = res + 0x10000000;
  if (MemSetI64(0, 5, 2) == 0)
    res = res + 0x20000000;

  return res;
  // 0x3fffffff
}
