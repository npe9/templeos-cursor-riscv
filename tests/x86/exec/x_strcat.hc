// THE X2a PAYOFF, AS A GATE: this case #includes the kernel's own portable primitive file and
// runs it on all five arms. The function it exercises, StrCat, was 13 words of RISC-V assembly
// in Kernel/Arch/riscv/ArchUtils.HC until 2026-11-13 — and as assembly it REFUSED on x86-64, arm64, arm32
// and m68k, because no backend can emit another ISA's instruction words (IC_RAW_RV). The file
// under test is the real one the kernel compiles, not a copy: a copy would gate the fixture.
//
// Semantics are Arch/riscv/ArchUtils.HC's (walk dst to its NUL, copy src THROUGH its NUL, return dst) plus
// bootstrap/seed/str.hc's NULL guards, which are a superset for every input the assembly
// survived — this port has no stock x86 `_STRCAT::` to match against.
//
// Expected: 0x1FF -- and the VALUE is pinned in tests/exec/oracle_manifest.tsv, not here. This
// corpus is the cross-ISA differential: `cross-exec-oracle` compares the four arms against RV64
// and has nothing to compare RV64 to, so a wrong answer every arm computes alike is a PASS.
// MEASURED, with StrCat's `*dst = 0;` deleted so the result is left unterminated:
//
//   x_strcat.hc  rv64 0000000000000083 | x86-64 ok | rv32 ok | arm64 ok | arm32 ok | m68k ok
//   exec-oracle: OK -- 1 case(s), every non-refused arm agrees hex for hex with rv64
//
// Five arms, one wrong answer, green. The manifest row is what makes the same run read
// `FAIL ... expected 00000000000001ff got 0000000000000083`.
#include "/Kernel/KUtilsPortable"

I64 main()
{
  U8 buf[32];
  U8 *r;
  I64 res;
  I64 i;

  res = 0;

  // EVERY BYTE NONZERO FIRST. Two rows here -- 0x004 and 0x040 -- assert that StrCat WROTE a
  // terminator, and a row that reads a byte nobody wrote asserts only what the stack happened
  // to hold. MEASURED: without this loop the negative control that deletes `*dst = 0;` still
  // set 0x004, because buf[4] was zero on all five harnesses by luck. The rv64-only corpus
  // writes this prefill as `MemSet(buf, 'Z', sizeof(buf))` (osal_xlat_errors.hc:2237); a
  // cross-ISA case cannot, because MemSet would be an unresolved import and only the rv64
  // harness resolves imports.
  //
  // THE SENTINEL STOPS HALFWAY, and the second half is explicitly zeroed, so that the control's
  // unterminated StrCat still has a NUL to find with room to append after it. Fill all 32 and it
  // finds none, runs off the end and writes past the array; a NUL only in buf[31] is no better,
  // because the `333` append then starts AT 31. Both of those were measured before this shape
  // (see docs/MULTIARCH.md 3aq) and neither is a control worth quoting: an out-of-bounds write
  // can corrupt `res` itself, so the number stops being a verdict on StrCat at all.
  //
  // Every one of the 32 bytes is written here. Nothing below reads a byte this loop did not set,
  // and every index the rows check (0..6) is inside the 0xFF half, so a terminator the function
  // failed to write cannot be mistaken for one that was already there.
  for (i = 0; i < 16; i++)
    buf[i] = 0xFF;
  for (i = 16; i < 32; i++)
    buf[i] = 0;

  // 0x001 append onto a non-empty destination, 0x002 the returned pointer is dst itself
  buf[0] = 'a';
  buf[1] = 'b';
  buf[2] = 0;
  r = StrCat(buf, "cd");
  if (buf[0] == 'a' && buf[1] == 'b' && buf[2] == 'c' && buf[3] == 'd')
    res = res + 1;
  if (r == buf)
    res = res + 2;

  // 0x004 the result stays NUL-terminated (src copied THROUGH its NUL)
  if (buf[4] == 0)
    res = res + 4;

  // 0x008 appending onto an empty destination
  buf[0] = 0;
  StrCat(buf, "xy");
  if (buf[0] == 'x' && buf[1] == 'y' && buf[2] == 0)
    res = res + 8;

  // 0x010 appending an empty source leaves dst unchanged and terminated
  StrCat(buf, "");
  if (buf[0] == 'x' && buf[1] == 'y' && buf[2] == 0)
    res = res + 16;

  // 0x020 repeated appends accumulate in order
  buf[0] = 0;
  StrCat(buf, "1");
  StrCat(buf, "22");
  StrCat(buf, "333");
  if (buf[0] == '1' && buf[1] == '2' && buf[2] == '2' && buf[3] == '3' && buf[5] == '3')
    res = res + 32;

  // 0x040 and it did not write past the terminator
  if (buf[6] == 0)
    res = res + 64;

  // 0x080 NULL dst returns 0 rather than faulting (the guard the assembly never had)
  if (!StrCat(NULL, "zz"))
    res = res + 128;

  // 0x100 NULL src returns dst, leaving it untouched
  if (StrCat(buf, NULL) == buf && buf[0] == '1' && buf[6] == 0)
    res = res + 256;

  return res;
}
