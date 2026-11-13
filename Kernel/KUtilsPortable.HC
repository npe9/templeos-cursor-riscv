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
// *RV*/*Rv*, so a deliberately portable file -- the whole point of which is NOT to be per-arch --
// escapes the roots by construction. This file is nonetheless kept formatter-clean
// (`holyc-riscv --fmt --stdout` is a no-op on it), so widening the pattern costs nothing.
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
// ── THE `_extern` STRING GROUP ────────────────────────────────────────────────────────────────
// Six more blocks out of KUtilsRV.HC's assembly. All six are declared `_extern _NAME` in
// Kernel/StrA.HC:308-320, and two of those declarations disagree with both the assembly and the
// HolyC below:
//
//     _extern _STRCPY   U0 StrCpy(U8 *dst, U8 *src);        -- U0, but the asm returns dst in a0
//     _extern _STRMATCH U8 *StrMatch(U8 *needle, U8 *hay);  -- 2 params; every call site passes 3
//
// MEASURED rather than worked around (unit H, tests/scratch/decl_probes/x_h_decl_mismatch.hc ->
// 0x7): a HolyC body overrides its declaration's RETURN TYPE and its ARITY, and both the 2- and
// 3-argument call forms work. So StrA.HC is left exactly as it is, as 3ap already established for
// the declaration KIND. Nothing here needs an edit outside this file and KUtilsRV.HC.
//
// The bodies are bootstrap/seed/str.hc's, which already carry the NULL guards the assembly does
// not have -- the asm faults on NULL, so a guard is a superset for every input it survives.
// Case folding is INLINE, exactly as the asm does it (65..90 -> +32), and deliberately not a call
// to ToUpper/ToLower: this file must stay import-free, because tests/x86/exec/x_strcat.hc includes
// the whole of it and four of the five exec harnesses resolve no imports at all (3ap).
//
// ONE DELIBERATE BEHAVIOUR CHANGE, and it is a bug fix: StrMatch/StrIMatch with an EMPTY NEEDLE.
// The RV assembly tests the haystack first and returns 0; stock x86 `_STRMATCH` (Kernel/StrA.HC:222,
// `JZ @@20` -> `MOV RAX,RSI`) returns the haystack, even an empty one. Of the port's definers the
// assembly was the outlier -- see 3ao, where bootstrap/holy_rt.h's runtime copy was corrected to
// stock in the same increment this file was created. The asm's answer dies with the asm.
// U0 StrCpy(U8 *dst, U8 *src) per StrA.HC; the asm and this both return dst, which callers may use.
U8 *StrCpy(U8 *dst, U8 *src)
{
  U8 *o;
  if (!dst)
    return 0;
  o = dst;
  if (!src) {
    *dst = 0;
    return o;
  }
  while (*src) {
    *dst = *src;
    dst++;
    src++;
  }
  *dst = 0;
  return o;
}
// I64 StrCmp(U8 *a, U8 *b). The asm loads with `lbu`, so the difference is between UNSIGNED bytes;
// U8 deref here is unsigned too, so `'l' - 'p'` is -4 on both and a byte >= 0x80 does not go negative.
I64 StrCmp(U8 *a, U8 *b)
{
  if (!a)
    a = "";
  if (!b)
    b = "";
  while (*a && *a == *b) {
    a++;
    b++;
  }
  return *a - *b;
}
// I64 StrNCmp(U8 *a, U8 *b, I64 n). n == 0 compares nothing and returns 0, as the asm's first
// instruction does (`beq a2,zero,sncmp_eq`).
I64 StrNCmp(U8 *a, U8 *b, I64 n)
{
  I64 i;
  if (!a)
    a = "";
  if (!b)
    b = "";
  for (i = 0; i < n; i++) {
    if (a[i] != b[i])
      return a[i] - b[i];
    if (!a[i])
      return 0;
  }
  return 0;
}
// I64 StrICmp(U8 *a, U8 *b). Folding is inline on purpose (see the header): A-Z -> a-z, nothing else.
I64 StrICmp(U8 *a, U8 *b)
{
  I64 ca, cb;
  if (!a)
    a = "";
  if (!b)
    b = "";
  while (*a && *b) {
    ca = *a;
    cb = *b;
    if (ca >= 'A' && ca <= 'Z')
      ca += 32;
    if (cb >= 'A' && cb <= 'Z')
      cb += 32;
    if (ca != cb)
      return ca - cb;
    a++;
    b++;
  }
  ca = *a;
  cb = *b;
  if (ca >= 'A' && ca <= 'Z')
    ca += 32;
  if (cb >= 'A' && cb <= 'Z')
    cb += 32;
  return ca - cb;
}
// U8 *StrMatch(U8 *needle, U8 *hay, I64 flags = 0). `flags` is accepted and ignored, as the asm
// ignores a2; the declaration in StrA.HC names only two parameters and unit H says that is fine.
U8 *StrMatch(U8 *needle, U8 *hay, I64 flags = 0)
{
  U8 *h, *a, *b;
  flags = flags;
  if (!needle || !hay)
    return 0;
  if (!*needle)
    return hay;
  for (h = hay; *h; h++) {
    a = needle;
    b = h;
    while (*a && *a == *b) {
      a++;
      b++;
    }
    if (!*a)
      return h;
  }
  return 0;
}
// U8 *StrIMatch(U8 *needle, U8 *hay, I64 flags = 0). StrMatch with the same inline folding StrICmp uses.
U8 *StrIMatch(U8 *needle, U8 *hay, I64 flags = 0)
{
  U8 *h, *a, *b;
  I64 ca, cb;
  flags = flags;
  if (!needle || !hay)
    return 0;
  if (!*needle)
    return hay;
  for (h = hay; *h; h++) {
    a = needle;
    b = h;
    while (*a) {
      ca = *a;
      cb = *b;
      if (ca >= 'A' && ca <= 'Z')
        ca += 32;
      if (cb >= 'A' && cb <= 'Z')
        cb += 32;
      if (ca != cb)
        break;
      a++;
      b++;
    }
    if (!*a)
      return h;
  }
  return 0;
}
