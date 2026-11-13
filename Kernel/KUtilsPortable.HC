// Portable HolyC for primitives Kernel/KUtilsRV.HC used to write in RISC-V assembly.
//
// WHY THIS FILE EXISTS. `asm{}` plants IC_RAW_RV — native RISC-V instruction words — in the
// neutral IC stream, and no backend can emit another ISA's opcodes, so every one of those blocks
// REFUSES on x86-64, arm64, arm32 and m68k. It is the last codegen gap in the REPL arch ladder
// (tests/repl_arch_gap_baseline.tsv) and the only one left that is not a lowering: the fix is to
// stop writing these in assembly, not to teach four backends to assemble RISC-V.
//
// Measured, not assumed (docs/MULTIARCH.md §3ap, probes in tests/scratch/decl_probes/):
//   * a HolyC body claims the name whatever the declaration says — `_extern _LABEL`, `_intern
//     IC_X`, or no declaration at all — so the declarations in KernelB.HH / StrA.HC stay as they
//     are. Unit C is the whole argument: the same function REFUSES on four arms as assembly and
//     runs on all five as HolyC.
//   * the asm block must be DELETED, not left beside the body. Unit G: rv64 silently prefers the
//     HolyC body while the orphaned block still emits IC_RAW_RV, so the arms keep refusing and
//     the gap does not move. A half-done conversion looks like a behaviour change with no
//     progress.
//
// FORMATTER NOTE: tests/scripts/holyc_fmt_paths.sh enforces Kernel files whose NAME matches
// *RV*/*Rv*, so a deliberately portable file escapes the roots by construction. Kept in house
// style by hand; the pattern is worth widening once this file has company.
//
// U8 *StrCat(U8 *dst, U8 *src); appends src at dst's NUL and returns dst.
// Replaces KUtilsRV.HC's `StrCat::` (13 words: walk dst to its terminator, then copy src THROUGH
// its NUL so the result stays terminated). This port has no stock `_STRCAT::` to match — x86
// TempleOS does not define one — so the NULL guards follow bootstrap/seed/str.hc, which is a
// superset of the assembly's behaviour for every input the assembly survives.
U8 *StrCat(U8 *dst, U8 *src)
{
  U8 *o;
  if (!dst)
    return 0;
  o = dst;
  while (*dst)
    dst++;
  if (!src)
    return o;
  while (*src) {
    *dst = *src;
    dst++;
    src++;
  }
  *dst = 0;
  return o;
}
