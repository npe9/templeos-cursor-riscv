// Verifies StrMatch / StrIMatch through the WHOLE kernel project. They were native RISC-V asm in
// Arch/riscv/ArchUtils.HC until 2026-11-13 and are now portable HolyC in KUtilsPortable.HC (MULTIARCH 3ar);
// this case is unchanged across that move except for the last two rows, which gate the one
// deliberate behaviour change.
//
// It includes Kernel_RV.PRJ on purpose. tests/x86/exec/x_strgroup.hc includes KUtilsPortable.HC
// ALONE, so it cannot see that Kernel/StrA.HC -- also in the project -- carries stock's x86
// `_STRMATCH::` asm that `_extern _STRMATCH` names. (That label never becomes a symbol in a
// RISC-V build; HOLYC_MAP shows only StrMatch/StrIMatch. This case is what keeps that true.)
#include "/Kernel/Kernel_RV.PRJ"
I64 main()
{
  I64 r = 0;
  U8 *hay = "hello world";
  r += (StrMatch("world", hay, 0) == hay + 6) * 1;
  r += (StrMatch("xyz", hay, 0) == 0) * 2;
  r += (StrMatch("hello", hay, 0) == hay) * 4;
  r += (StrIMatch("WORLD", hay, 0) == hay + 6) * 8;
  r += (StrIMatch("HELLO", hay, 0) == hay) * 16;
  r += (StrMatch("WORLD", hay, 0) == 0) * 32;
  // case-sensitive: no match
  // An EMPTY NEEDLE matches at the start, as stock x86 _STRMATCH does (StrA.HC:222, JZ @@20 ->
  // MOV RAX,RSI). The RISC-V asm these replaced tested the haystack first and returned 0 -- it
  // was the outlier among the port's definers (MULTIARCH 3ao), and this is where that is pinned.
  r += (StrMatch("", hay, 0) == hay) * 64;
  r += (StrIMatch("", hay, 0) == hay) * 128;
  return r;
  // 0xFF
}
