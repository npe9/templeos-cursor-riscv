// Portable HolyC for primitives Kernel/Arch/riscv/ArchUtils.HC used to write in RISC-V assembly.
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
// Replaces Arch/riscv/ArchUtils.HC's `StrCat::` (13 words: walk dst to its terminator, then copy src THROUGH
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
// Six more blocks out of Arch/riscv/ArchUtils.HC's assembly. All six are declared `_extern _NAME` in
// Kernel/StrA.HC:308-320, and two of those declarations disagree with both the assembly and the
// HolyC below:
//
//     _extern _STRCPY   U0 StrCpy(U8 *dst, U8 *src);        -- U0, but the asm returns dst in a0
//     _extern _STRMATCH U8 *StrMatch(U8 *needle, U8 *hay);  -- 2 params; every call site passes 3
//
// MEASURED rather than worked around (unit H, tests/scratch/decl_probes/x_h_decl_mismatch.hc ->
// 0x7): a HolyC body overrides its declaration's RETURN TYPE and its ARITY, and both the 2- and
// 3-argument call forms work. So StrA.HC is left exactly as it is, as 3ap already established for
// the declaration KIND. Nothing here needs an edit outside this file and Arch/riscv/ArchUtils.HC.
//
// The bodies are bootstrap/seed/str.hc's, which already carry the NULL guards the assembly does
// not have -- the asm faults on NULL, so a guard is a superset for every input it survives.
// Case folding is INLINE, exactly as the asm does it (65..90 -> +32), and deliberately not a call
// to ToUpper/ToLower: this file must stay import-free, because tests/x86/exec/x_strcat.hc includes
// the whole of it and four of the five exec harnesses resolve no imports at all (3ap).
// UPDATE (3au): ToUpper now lives in THIS file, so that import argument no longer applies -- but
// do NOT rewrite the folds as ToUpper calls. They fold in OPPOSITE directions. The comparison
// family folds A-Z DOWN to lowercase (+32); ToUpper folds a-z UP (-32). Substituting one for the
// other changes the SIGN that StrICmp returns for a letter against punctuation. The inline fold
// stays inline because it is a different operation, not because of the include closure.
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
// U8 *StrMatch(U8 *needle, U8 *hay): TWO parameters, as StrA.HC and KernelC.HH declare it. A
// third (`flags`, once here and ignored) made the definition disagree with the declaration
// every caller compiled against: harmless where arguments are registers, but on m68k the callee
// finds argument i from the END of the block, so StrFind's two-argument call read needle and
// hay one slot off (host/parser.c now refuses a second declaration with another count).
U8 *StrMatch(U8 *needle, U8 *hay)
{
  U8 *h, *a, *b;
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
// U8 *StrIMatch(U8 *needle, U8 *hay). StrMatch with the same inline folding StrICmp uses.
U8 *StrIMatch(U8 *needle, U8 *hay)
{
  U8 *h, *a, *b;
  I64 ca, cb;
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
// ── THE MEMORY GROUP ──────────────────────────────────────────────────────────────────────────
// Five more blocks out of Arch/riscv/ArchUtils.HC's assembly: MemSet, MemCpy, MemCmp, StrLen, MemSetI64.
// These are the hottest primitives in the image -- every heap init, every DolDoc redraw, every
// token the REPL lexes goes through them -- so this increment is a PURE CONVERSION: each body
// returns exactly what the asm block it replaces returned, pinned as a number before anything
// else is argued about.
//
// That rule is not a formality. These five have FOUR definers in the tree and they do not agree:
//
//   fn          stock x86 (Kernel/KUtils.HC)  RV asm (replaced here)  bootstrap/holy_rt.h  seed/str.hc
//   MemSet      dst+cnt (RAX=RDI post REP)    dst+cnt                 dst                  dst
//   MemCpy      dst+cnt                       dst+cnt                 dst                  dst
//   MemSetI64   dst+8*cnt                     dst                     dst                  dst
//   MemCmp      -1 / 0 / +1 (JZ/JA)           unsigned byte diff      byte diff            byte diff
//   StrLen      -- (x86 has no _STRLEN)       length                  length               length
//
// So MemSet/MemCpy are a 2-2 SPLIT, and for them the asm and stock agree -- the C runtime and the
// seed are the two that return the start. The bodies below return dst+cnt, and bootstrap/holy_rt.h
// was corrected in the same commit, as 3ao corrected the matchers. MemSetI64 and MemCmp keep the
// asm's answer (3 definers to 1), and stock's two disagreements are recorded in docs/MULTIARCH.md
// 3as as open questions -- NOT silently adopted, because no caller in the tree reads either and a
// behaviour change nobody can observe does not belong in a conversion.
//
// Already-diverging comparisons: StrCmp/StrNCmp/StrICmp above return a DIFFERENCE too, and
// StrICmp folds A-Z down to a-z, where stock `_STRICMP` returns +-1 and folds a-z UP to A-Z
// (Kernel/StrA.HC:116, `ADD AL,'A'-'a'`). Both were the RV asm's behaviour and both survived the
// 3ar conversion unchanged, so the port's whole comparison family reports magnitude the stock
// kernel does not promise. Measured 2026-11-13; see 3as.
//
// NEGATIVE COUNTS. `beq a2,zero,ms_done` tests cnt == 0, so the asm walks PAST a negative count
// forever; `while (cnt > 0)` below stops. That is the NULL-guard argument again: a superset for
// every input the assembly survives.
// U8 *MemSet(U8 *dst, I64 val, I64 cnt) per KernelB.HH:170. Returns dst+cnt, as the asm and stock do.
// `*dst = val` stores the LOW BYTE of val -- MemSet(buf,0x1AB,n) fills 0xAB, which the asm's `sb`
// also does and which the cross-ISA case pins, because a wider store here would corrupt the tail.
U8 *MemSet(U8 *dst, I64 val, I64 cnt)
{
  if (!dst)
    return 0;
  while (cnt > 0) {
    *dst = val;
    dst++;
    cnt--;
  }
  return dst;
}
// U8 *MemCpy(U8 *dst, U8 *src, I64 cnt). "Only goes fwd" (KernelB.HH:168): ascending, exactly as
// the asm's `lb`/`sb` pair, so a FORWARD overlap (dst < src) is well defined and pinned.
U8 *MemCpy(U8 *dst, U8 *src, I64 cnt)
{
  if (!dst || !src)
    return dst;
  while (cnt > 0) {
    *dst = *src;
    dst++;
    src++;
    cnt--;
  }
  return dst;
}
// I64 MemCmp(U8 *ptr1, U8 *ptr2, I64 cnt). The asm loads with `lbu`, so 0x80 compares ABOVE 0x01;
// U8 deref is unsigned here too. cnt == 0 reads nothing and returns 0 (`beq a2,zero,mcmp_eq`).
I64 MemCmp(U8 *ptr1, U8 *ptr2, I64 cnt)
{
  if (!ptr1 || !ptr2)
    return 0;
  while (cnt > 0) {
    if (*ptr1 != *ptr2)
      return *ptr1 - *ptr2;
    ptr1++;
    ptr2++;
    cnt--;
  }
  return 0;
}
// I64 StrLen(U8 *st). Declared `_intern IC_STRLEN` in KernelB.HH:61 -- an INTRINSIC in stock
// TempleOS, which is why Kernel/KUtils.HC has no `_STRLEN::` to compare against. This port does
// not implement IC_STRLEN (no such token anywhere in host/), so the name has always been an
// ordinary call to whatever defined it: the asm block until now, this body from here.
I64 StrLen(U8 *st)
{
  I64 n;
  if (!st)
    return 0;
  n = 0;
  while (st[n])
    n++;
  return n;
}
// I64 *MemSetI64(I64 *dst, I64 val, I64 cnt). Returns dst -- NOT dst+8*cnt, which is what stock's
// `_MEMSET_I64` returns (`MOV RAX,RDI` after REP_STOSQ). The asm left a0 alone and the runtime and
// the seed agree with it, so the conversion keeps dst and 3as records the odd one out.
I64 *MemSetI64(I64 *dst, I64 val, I64 cnt)
{
  I64 i;
  if (!dst)
    return 0;
  for (i = 0; i < cnt; i++)
    dst[i] = val;
  return dst;
}
// ── THE SCALAR GROUP (MULTIARCH 3au) ──────────────────────────────────────────────────────
// ModU64 first and alone, because it is the one with a portability question the others do not
// have: it needs UNSIGNED 64-bit divide AND remainder, and two of the five arms are 32-bit.
// Measured before writing this: on rv64 `U64 a / b` and `a % b` lower to divu/remu (probe
// 0x8000000000000000 / 3 gave 0x2AAAAAAAAAAAAAAA rem 2, the unsigned answers, not the signed
// ones). The cross-ISA case is what says whether the other four arms can do it at all.
//
// I64 ToUpper(I64 c). KernelB.HH:58 declares the parameter `U8 ch`, but that does NOT narrow the
// argument: measured through the kernel closure with the asm still in place, ToUpper(-1) returned
// -1 and ToUpper(0x161) returned 0x161 -- both unchanged, neither truncated to a byte. A `U8 ch`
// body WOULD truncate (0x161 -> 'a' -> 'A'), so the signature here is I64 and the comparisons are
// signed, exactly as the asm's `blt` pair was.
I64 ToUpper(I64 c)
{
  if (c < 'a')
    return c;
  if (c > 'z')
    return c;
  return c - 32;
}
// I64 AbsI64(I64 v). AbsI64(I64_MIN) returns I64_MIN: `neg` of the most negative I64 overflows
// back to itself, and this body does the same for the same reason. Pinned, because it is the one
// input where "absolute value" is not what the name promises.
I64 AbsI64(I64 v)
{
  if (v >= 0)
    return v;
  return -v;
}
// I64 MaxI64(I64 a, I64 b) / I64 MinI64(I64 a, I64 b). Signed, and a tie returns the FIRST
// argument in both -- the asm fell through to `ret` with a0 untouched when the branch missed.
I64 MaxI64(I64 a, I64 b)
{
  if (a < b)
    return b;
  return a;
}

I64 MinI64(I64 a, I64 b)
{
  if (b < a)
    return b;
  return a;
}
// I64 ClampI64(I64 num, I64 lo, I64 hi) -- and here the asm and STOCK disagree, so read this
// before "fixing" it. Stock's _CLAMP_I64 (Kernel/KUtils.HC:120) clamps SEQUENTIALLY: CMOVL to lo,
// then CMOVG to hi, so when lo > hi the hi test runs on the already-clamped value and hi wins. The
// RV asm returns at the FIRST hit, so lo wins. Measured through the kernel closure before
// converting: ClampI64(0,10,5) is 10 here, and would be 5 under stock. This is a pure conversion,
// so 10 is what this body returns and what tests/x86/exec/x_scalargroup.hc pins.
I64 ClampI64(I64 num, I64 lo, I64 hi)
{
  if (num < lo)
    return lo;
  if (num > hi)
    return hi;
  return num;
}
// I64 SqrI64(I64 i). The parentheses in the body are for the FORMATTER, not for precedence:
// `holyc-riscv --fmt` renders `i * i` as `i *i` and `i * j` as `i *j`, reading identifier-star-
// identifier as a pointer declaration, so the natural spelling cannot be formatter-clean here.
// Wraps on overflow; the low 64 bits of i*i are the same signed or unsigned,
// which is why the guest RV lowering (ICSqrIntRV) uses one `mul` for both SqrI64 and SqrU64.
I64 SqrI64(I64 i)
{
  return (i) * (i);
}
// U0 SwapI64(I64 *n1, I64 *n2). The asm also left 0 in a0, but KernelB.HH:110 declares it U0, so
// no caller can see that and this conversion does not promise it. Not atomic, as the header says.
U0 SwapI64(I64 *n1, I64 *n2)
{
  I64 t;
  if (!n1 || !n2)
    return;
  t = *n1;
  *n1 = *n2;
  *n2 = t;
}
// U64 ModU64(U64 *q, U64 d): *q = *q / d, RETURN *q % d. Four sources, three answers for d==0:
//   RV asm (replaced here)   `beq a1,zero` -> return 0, *q UNCHANGED
//   stock x86 ICModU64       emits DIV, which FAULTS (#DE) on a zero divisor
//   guest RV ICModU64RV      checks nothing; RISC-V divu by zero gives *q = all-ones, ret dividend
//   holy_rt.h / seed         see the census in docs/MULTIARCH.md 3au
// This is a PURE CONVERSION, so the asm's answer is the one kept: 0, and *q left alone. The
// guest IC lowering is NOT affected by this file -- it inlines, it never calls -- so the two can
// and do disagree, which is why the d==0 row is pinned rather than assumed.
U64 ModU64(U64 *q, U64 d)
{
  U64 n;
  if (!q)
    return 0;
  if (!d)
    return 0;
  n = *q;
  *q = n / d;
  return n % d;
}
// ── THE BIT GROUP (MULTIARCH 3aw) ──────────────────────────────────────────────────────────
//
// BYTE ADDRESSING IS THE WHOLE PORTABILITY ARGUMENT. Bit n of a bit field is bit (n & 7) of
// byte (n >> 3) -- a BYTE index, so the layout is the same on a big-endian machine as on a
// little-endian one, and the assembly these replace said exactly that: `srai t0,a1,3` then
// `lbu`. The shift is ARITHMETIC, so a negative bit index reaches BACKWARDS from the pointer,
// which is a real call shape (a pointer into the middle of a field) and is pinned.
//
// The two BFieldU32 bodies are the exception that proves it. Their assembly loaded a 64-bit
// word with `ld` at bf + bit/8 and shifted by bit & 7, which is LITTLE-ENDIAN bit numbering --
// and tests/exec/cases/e_native_bfield.hc pins the BYTES that produces (buf[0]==0xF0,
// buf[1]==0x0F), so it is the intended meaning and not an accident of the host. Transliterating
// `*(U64 *)(bf + bit/8)` into HolyC would therefore give m68k a DIFFERENT ANSWER, and a
// single-reference differential would report that as a disagreement rather than as a layout.
// These bodies compose the eight bytes explicitly instead, so every arm computes the
// little-endian word the stock meaning is defined in terms of. They keep the assembly's 8-byte
// read and 8-byte write-back; no row below can observe that footprint, so it is kept by
// argument rather than by measurement.
//
// THREE WIDTHS WIDER THAN KernelB.HH DECLARES: two parameters and a RETURN. The assembly
// worked in whole registers; the declarations say `Bool val`, `U32 pattern`, `U32` return. HolyC
// narrows a scalar parameter AND a scalar return -- measured in tests/scratch/x_narrowparam.hc:
// `Bool` turns 0x100 into 0, `U8` turns 0x1AB into 0xAB, `U32` turns 0x1FFFFFFFF into
// 0xFFFFFFFF, and a `U64` control keeps all 33 bits (0x55). So each declared width would change
// an answer.
//   * `BEqu`: BEqu(bf,3,0x100) SETS the bit on rv64 -- measured before deletion, 0x00004000 in
//     the probe -- which a `Bool val` parameter would reverse.
//   * the two bit-field widths are NOT shown by any byte-order row, because 0xFFFFFFFF FITS IN
//     32 BITS. It took probing the ASSEMBLY with a 33-bit pattern, in a worktree at 5a0c06ec
//     where these blocks were still the definition: the asm answers 0x37 -- bit 32 survives
//     BFieldOrU32 (b[4]==0x01) and BFieldExtU32(b,0,33) returns the whole 0x1FFFFFFFF. A `U32`
//     return answered 0xFFFFFFFF (0x57), so the return here is U64 and the conversion is exact
//     at every size rather than only inside the declared domain. Every real caller is
//     Compress.HC's LZW code width, far under 32, so nothing moves.
// Gated by x_bitgroup.hc rows 0x10000000 and 0x20000000; narrowing any of the three turns the
// MANIFEST red and leaves the differential green (a width is wrong identically on every arm).
// Same shape as ToUpper's `U8 ch` becoming `I64 c` in 3au.
//
// WHO ELSE DEFINES THESE, measured rather than assumed (docs/MULTIARCH.md 3aw):
//   * the two GUEST compilers lower Bt/Bts/Btr/Bsf/Bsr as ICs that inline and never call, and
//     the guest RV lowering uses 64-BIT-WORD bit-string addressing (BackB_RV.HC ICBitOpsCore,
//     "like x86 `bt [mem],reg`"). On a little-endian machine that agrees with byte addressing
//     bit for bit; it is a different ANSWER only where the two orders differ, and a different
//     FOOTPRINT always (8 bytes touched, not 1). This file does not change that path.
//   * the C runtime (bootstrap/holy_rt_names.h) names all eight, so a dropped definition falls
//     through to it silently -- and it DISAGREES twice: HolyBEqu returns `val`, not the OLD
//     bit, and HolyBFieldExtU32/HolyBFieldOrU32 read the third argument as a HIGH BIT INDEX
//     rather than a size/pattern. That is why all eight are in check_blob_imports.sh's
//     MUST_BE_IN_BLOB: deleting a block with no body is a silent wrong answer, not a link
//     error. Measured by deleting all eight in a worktree -- every one then appears in
//     e_kernel_fabs.hc's HOFYIMP1 trailer, spelled `BEqu`, not `_BEQU`.
// Bool Bt(U8 *bit_field, I64 bit): the bit's current value. The assembly had no NULL guard;
// this file's do, and an input the assembly faulted on is not one any row can pin.
Bool Bt(U8 *bit_field, I64 bit)
{
  U64 b;
  if (!bit_field)
    return 0;
  b = bit_field[bit >> 3];
  return (b >> (bit & 7)) & 1;
}
// Bool Bts(U8 *bit_field, I64 bit): set the bit, return the OLD one.
Bool Bts(U8 *bit_field, I64 bit)
{
  I64 i;
  U64 b, m;
  Bool old;
  if (!bit_field)
    return 0;
  i = bit >> 3;
  b = bit_field[i];
  m = 1;
  m = m << (bit & 7);
  old = (b & m) != 0;
  bit_field[i] = (b | m) & 0xFF;
  return old;
}
// Bool Btr(U8 *bit_field, I64 bit): reset the bit, return the OLD one.
Bool Btr(U8 *bit_field, I64 bit)
{
  I64 i;
  U64 b, m;
  Bool old;
  if (!bit_field)
    return 0;
  i = bit >> 3;
  b = bit_field[i];
  m = 1;
  m = m << (bit & 7);
  old = (b & m) != 0;
  bit_field[i] = (b & ~m) & 0xFF;
  return old;
}
// Bool BEqu(U8 *bit_field, I64 bit, I64 val): set the bit TO val, return the OLD one. The
// return is the TempleOS ABI -- Silent/Raw/ProgressBars restore with old = BEqu(..., new) --
// and it is the thing the C runtime's version gets wrong, so it is pinned in both directions.
Bool BEqu(U8 *bit_field, I64 bit, I64 val)
{
  I64 i;
  U64 b, m;
  Bool old;
  if (!bit_field)
    return 0;
  i = bit >> 3;
  b = bit_field[i];
  m = 1;
  m = m << (bit & 7);
  old = (b & m) != 0;
  if (val)
    b = b | m;
  else
    b = b & ~m;
  bit_field[i] = b & 0xFF;
  return old;
}
// I64 Bsf(I64 v): index of the LOWEST set bit, -1 when v is zero. The scan is on the value as
// 64 UNSIGNED bits -- the assembly shifted with `srli` -- so Bsf(-1) is 0 and Bsr(-1) is 63.
I64 Bsf(I64 v)
{
  I64 i;
  U64 u;
  if (!v)
    return -1;
  u = v;
  for (i = 0; i < 64; i++)
    if ((u >> i) & 1)
      return i;
  return -1;
}
// I64 Bsr(I64 v): index of the HIGHEST set bit, -1 when v is zero.
I64 Bsr(I64 v)
{
  I64 i;
  U64 u;
  if (!v)
    return -1;
  u = v;
  for (i = 63; i >= 0; i--)
    if ((u >> i) & 1)
      return i;
  return -1;
}
// U64 BFieldExtU32(U8 *bit_field, I64 bit, I64 size): `size` is a bit COUNT, not a high bit
// index -- KernelB.HH's comment and Compress.HC both depend on that, and a (lo..hi) reading
// broke e_native_bfield.hc once already. size == 0 gives a zero mask and therefore zero.
// Shift counts of 64 and above are deliberately outside the pinned domain.
//
// THE RETURN TYPE IS WIDER THAN THE NAME, AND WIDER THAN KernelB.HH DECLARES, for the same
// reason BFieldOrU32's pattern is: the assembly masked the raw register and returned it, so
// `size` 33 gave 33 bits. A HolyC return type NARROWS -- `U32` here answered 0xFFFFFFFF where
// the asm answered 0x1FFFFFFFF (probed at 5a0c06ec, before the block was deleted: 0x37 vs
// 0x57). Every real caller is Compress.HC's LZW code width, far under 32, so this changes no
// caller; it makes the conversion exact instead of exact-on-the-declared-domain-only.
U64 BFieldExtU32(U8 *bit_field, I64 bit, I64 size)
{
  I64 base, k;
  U64 w, b, mask;
  if (!bit_field)
    return 0;
  base = bit >> 3;
  w = 0;
  for (k = 0; k < 8; k++) {
    b = bit_field[base + k];
    w = w | (b << (k * 8));
  }
  mask = 1;
  mask = (mask << size) - 1;
  return (w >> (bit & 7)) & mask;
}
// U0 BFieldOrU32(U8 *bit_field, I64 bit, U64 pattern): OR the pattern in AT `bit`. Not a high
// bit index either: BFieldOrU32(buf,4,0xFF) sets bits 4..11, which is buf[0]=0xF0, buf[1]=0x0F.
U0 BFieldOrU32(U8 *bit_field, I64 bit, U64 pattern)
{
  I64 base, k;
  U64 w, b;
  if (!bit_field)
    return;
  base = bit >> 3;
  w = 0;
  for (k = 0; k < 8; k++) {
    b = bit_field[base + k];
    w = w | (b << (k * 8));
  }
  w = w | (pattern << (bit & 7));
  for (k = 0; k < 8; k++)
    bit_field[base + k] = (w >> (k * 8)) & 0xFF;
}
// ── THE QUE GROUP (MULTIARCH 3ax) ──────────────────────────────────────────────────────────
//
// QueInit/QueIns/QueInsRev/QueRem on a doubly-linked CIRCULAR queue. Four asm{} blocks in
// Kernel/Arch/riscv/ArchUtils.HC until 3ax; pure pointer work, so unlike 3aw's bit-field pair there is no
// endian question here -- nothing about these encodes a word order.
//
// WHY `I64 *` AND SLOTS [0]/[1] RATHER THAN A CLASS. The layout is CQue {next@0, last@8}
// (Kernel/KernelA.HH), but this file must stay IMPORT-FREE and compile STANDALONE: the
// cross-ISA gate #includes it alone, so it cannot name `CQue`, and defining a second class of
// that name here would collide with KernelA.HH inside the kernel. An I64 slot pair IS that
// layout, and the premise is measured rather than assumed. x_quegroup.hc's first six rows are
// that measurement, in the COMMITTED corpus rather than a scratch probe: sizeof(U8 *) == 8,
// sizeof(CQ *) == 8, offset(CQ.next) == 0, offset(CQ.last) == 8, offset(CQ.v) == 16 and
// sizeof(CQ) == 24, all six true on all five arms. So HolyC keeps 8-byte pointers even on the
// 32-bit targets and rv32 and arm32 do not differ here -- and if that ever stops holding on one
// arm those rows say so, instead of the premise rotting silently.
//
// THE QueRem GUARD IS CARRIED DELIBERATELY, AND THE ASSEMBLY WAS THE OUTLIER. Its block tested
// BOTH pointers against zero and did nothing if either was null:
//     ld t0,8(a0); beq t0,zero,qr_done; ld t1,0(a0); beq t1,zero,qr_done
// The C runtime's HolyQueRem (bootstrap/holy_rt.h) and BOTH guest lowerings -- ICQueRemRV
// (Compiler/OptPass_RV.HC) and ICQueRem (Compiler/OptPass789A.HC) -- omit it, so one definer
// of four has the guard. This is a PURE CONVERSION: the body does what the kernel does TODAY,
// pinned as a number (e_native_que.hc = 0xFFFF, measured against the assembly before it was
// deleted). Adopting the other three answers would be a semantic change and belongs in its own
// commit, the way StrMatch's empty-needle answer did in 3ar. Its provenance is only that it
// arrived in 080f7292, a large WIP landing; whether any caller depends on it is NOT measured.
// Note the consequence for self-hosting: GUEST-compiled code inlines the UNGUARDED form, so
// host and guest disagree here. That disagreement predates this file and is unchanged by it.
//
// THE PARAMETER NULL CHECKS ARE NEW, the interior ones are not. The assembly faulted on a null
// `entry`/`pred`; these return instead, the same choice 3aw's bit bodies made and for the same
// reason -- an input the assembly faulted on is not one any row can pin. They are therefore the
// one place this group is NOT a pure conversion, and the deviation is deliberate and additive:
// for every input the assembly handled, these bodies answer what it answered. QueRem's checks
// on entry[0]/entry[1] are a different thing: those ARE in the assembly and are pinned above.
//
// WHO ELSE DEFINES THESE: KernelB.HH declares all four `_intern IC_QUE_*`, but the HOST
// compiler has NO IC_QUE_* at all -- it ignores `_intern` and emits an ordinary call to the
// label, which is why deleting the blocks creates an import. Both GUEST compilers do lower
// them. All four are published in bootstrap/holy_rt_names.h, so a dropped body falls through
// to the C runtime silently; hence MUST_BE_IN_BLOB.
//
// U0 QueInit(I64 *head): make `head` an empty ring pointing at itself.
U0 QueInit(I64 *head)
{
  if (!head)
    return;
  head[0] = head;
  head[1] = head;
}
// U0 QueIns(I64 *entry, I64 *pred): insert `entry` AFTER `pred` (KernelB.HH's order, and the
// one e_kernel_queue.hc pins by WALK ORDER -- the two were once swapped in the runtime and it
// was masked whenever only one item was queued).
U0 QueIns(I64 *entry, I64 *pred)
{
  I64 *nx;
  if (!entry || !pred)
    return;
  nx = pred[0];
  entry[0] = nx;
  entry[1] = pred;
  nx[1] = entry;
  pred[0] = entry;
}
// U0 QueInsRev(I64 *entry, I64 *succ): insert `entry` BEFORE `succ`. Called with the ring head
// as `succ` this appends at the TAIL.
U0 QueInsRev(I64 *entry, I64 *succ)
{
  I64 *pv;
  if (!entry || !succ)
    return;
  pv = succ[1];
  entry[1] = pv;
  entry[0] = succ;
  pv[0] = entry;
  succ[1] = entry;
}
// U0 QueRem(I64 *entry): unlink `entry`. Tests `last` FIRST and then `next`, in the assembly's
// order, and does NOTHING if either is null -- see the guard note above.
U0 QueRem(I64 *entry)
{
  I64 *pv;
  I64 *nx;
  if (!entry)
    return;
  pv = entry[1];
  if (!pv)
    return;
  nx = entry[0];
  if (!nx)
    return;
  pv[0] = nx;
  nx[1] = pv;
}
// ── THE PORT / MMIO ACCESSORS ─────────────────────────────────────────────────────────────
//
// Nine asm{} blocks in Arch/riscv/ArchUtils.HC, every one opening the same dispatch:
//
//     li t0,1 ; slli t0,t0,16 ; bltu a0,t0,<skip>
//
// RISC-V has no port space, so below 1<<16 the argument is a legacy x86 port number and the
// block did NOTHING (In* answered 0, Out* dropped the store, RepIn* zero-filled) while above it
// the argument is an MMIO address and the block did a real load or store. 326 call sites in this
// tree pass an MMIO address through these names and 126 pass a low port, which is why the
// threshold stays HERE, in source, and only the low branch became an instruction
// (docs/MULTIARCH.md 3ay).
//
// THE MEMORY HALF IS A PURE CONVERSION; THE PORT HALF IS DELIBERATELY NOT. Below the threshold
// these call the six `_intern IC_PORT_*` intrinsics, which answer zero on the four arms with no
// port space -- bit for bit what the assembly answered -- and emit a real `in`/`out` on x86-64,
// which is the capability this exercise exists to add. tests/exec/cases/e_native_port.hc pins
// rv64's whole answer at 0x3FFFF, recorded against the assembly before any of it moved.
//
// `(U64)` IS LOAD-BEARING AND NOT TIDINESS. There is no unsigned fused compare-and-branch IC in
// this compiler -- the whole IC_BR_* family is signed -- so `if (addr < 1 << 16)` on an I64 emits
// IC_BR_GREATER_EQU, which lowers to `bge`, and an address with bit 63 set compares NEGATIVE and
// takes the PORT branch. The cast emits IC_ULESS instead, which is the assembly's `bltu`. No
// value row can catch this: the correct behaviour for such an address is a real load there,
// which faults and kills the reference arm, so it is asserted on the IC stream instead
// (tests/scripts/check_port_dispatch.sh).
//
// AND `addr < 1 << 16` MEANS `addr < (1 << 16)` HERE. `<<` is the TIGHTEST binary operator in
// HolyC, the opposite of C, where the same text would be `(addr < 1) << 16`. The HolyC reading is
// the intended one; a C-trained reader will misread it, so it is spelled out rather than
// parenthesised away, because the parentheses would hide the trap from the next reader of
// upstream TempleOS source.
//
// The six declarations below are also in Kernel/KernelB.HH, which the kernel build includes as
// well. The double declaration is MEASURED to be accepted and to still become the IC (one per
// call, by HOLYC_IC_SURVEY); it is here because this file must compile ALONE -- every
// tests/x86/exec/x_*group.hc `#include`s it by itself with no kernel closure at all.
public _intern IC_PORT_IN_U8 U8 PortInU8(I64 port);
public _intern IC_PORT_IN_U16 U16 PortInU16(I64 port);
public _intern IC_PORT_IN_U32 U32 PortInU32(I64 port);
public _intern IC_PORT_OUT_U8 U0 PortOutU8(I64 port, I64 val);
public _intern IC_PORT_OUT_U16 U0 PortOutU16(I64 port, I64 val);
public _intern IC_PORT_OUT_U32 U0 PortOutU32(I64 port, I64 val);
U8 InU8(I64 addr)
{
  if ((U64)addr < 1 << 16)
    return PortInU8(addr);
  return *(U8 *)addr;
}

U16 InU16(I64 addr)
{
  if ((U64)addr < 1 << 16)
    return PortInU16(addr);
  return *(U16 *)addr;
}

U32 InU32(I64 addr)
{
  if ((U64)addr < 1 << 16)
    return PortInU32(addr);
  return *(U32 *)addr;
}

U0 OutU8(I64 addr, I64 val)
{
  if ((U64)addr < 1 << 16) {
    PortOutU8(addr, val);
    return;
  }
  *(U8 *)addr = val;
}

U0 OutU16(I64 addr, I64 val)
{
  if ((U64)addr < 1 << 16) {
    PortOutU16(addr, val);
    return;
  }
  *(U16 *)addr = val;
}

U0 OutU32(I64 addr, I64 val)
{
  if ((U64)addr < 1 << 16) {
    PortOutU32(addr, val);
    return;
  }
  *(U32 *)addr = val;
}
// The three repeaters. THE PORT IS THE THIRD ARGUMENT and it does NOT advance -- only buf does,
// by the ELEMENT width, while `buf` is declared `U8 *` in KernelB.HH even for 16- and 32-bit
// elements, so each store is through a cast. The dispatch is hoisted out of the loop exactly as
// the assembly hoists it, which is why there are two loops and not one with a test inside.
//
// THE LOOP TEST IS `cnt != 0`, NOT `cnt > 0`, because the assembly's is `beq a1,zero,<done>`. A
// negative count therefore runs ~2^63 times instead of returning at once. That is not a
// conversion defect, it is the behaviour this kernel has today, and no caller passes one.
//
// RepInU8, RepOutU8 and RepOutU16 are declared in KernelB.HH and DEFINED NOWHERE -- no asm
// label, no body, absent from bootstrap/holy_rt_names.h -- with zero callers. They are left
// undefined here too rather than invented: a first caller would jalr through an import slot
// left at 0, and that is its own commit.
U0 RepInU16(U8 *buf, I64 cnt, I64 port)
{
  if ((U64)port < 1 << 16) {
    while (cnt) {
      *(U16 *)buf = PortInU16(port);
      buf += 2;
      cnt--;
    }
    return;
  }
  while (cnt) {
    *(U16 *)buf = *(U16 *)port;
    buf += 2;
    cnt--;
  }
}

U0 RepInU32(U8 *buf, I64 cnt, I64 port)
{
  if ((U64)port < 1 << 16) {
    while (cnt) {
      *(U32 *)buf = PortInU32(port);
      buf += 4;
      cnt--;
    }
    return;
  }
  while (cnt) {
    *(U32 *)buf = *(U32 *)port;
    buf += 4;
    cnt--;
  }
}

U0 RepOutU32(U8 *buf, I64 cnt, I64 port)
{
  if ((U64)port < 1 << 16) {
    while (cnt) {
      PortOutU32(port, *(U32 *)buf);
      buf += 4;
      cnt--;
    }
    return;
  }
  while (cnt) {
    *(U32 *)port = *(U32 *)buf;
    buf += 4;
    cnt--;
  }
}
// I64 LXchgI64(I64 *dst, I64 d): atomic swap, returns the old *dst (KernelB.HH `_extern
// _LXCHG_I64`; KHashB.HC's HashVal swap and RVSmp's lock bookkeeping are its callers). The body is
// one `_intern IC_XCHG_I64` per backend, not an ISA branch here (docs/SELF_HOST_PER_ISA.md S0.2):
//
//   rv64 amoswap.d.aqrl | x86-64 xchg (locked) | arm64 ldaxr/stlxr | arm32 ldrexd/strexd | m68k cas2.l
//   rv32 masks MIE around a lw/lw sw/sw pair -- atomic on ONE hart only, an ISA limit.
//
// NOT a pure conversion of the assembly: that was a bare `amoswap.d`, with no ordering bits. The
// intrinsic is `.aqrl`, matching x86's locked xchg rather than the weakest arm. The value answer
// is unchanged and pinned (tests/exec/cases/e_native_reg.hc, tests/x86/exec/x_xchg.hc), and
// tests/scripts/check_xchg_atomic.sh asserts the atomic FORM, which no value row can.
//
// Declared here as well as wherever else it is needed for the same reason as the port group above:
// this file must compile ALONE.
public _intern IC_XCHG_I64 I64 XchgPrimI64(I64 *dst, I64 d);
I64 LXchgI64(I64 *dst, I64 d)
{
  return XchgPrimI64(dst, d);
}
// LBts/LBtr/LBtc(U8 *bit_field, I64 bit): ATOMIC bit test-and-set/reset/complement, returning the
// OLD bit as 0/1; LBEqu sets the bit to val (any nonzero val sets) the same way. Bit n is bit
// (n&7) of byte n>>3, as in Bts above. Each body is one `_intern IC_LOCK_BT*` per backend
// (docs/SELF_HOST_PER_ISA.md S0.2), not an ISA branch here:
//
//   rv64/rv32 lr.w.aqrl/sc.w.rl on the aligned word | x86-64 lock bt[s/r/c] on the aligned dword
//   arm64 ldaxrb/stlxrb | arm32 ldrexb/strexb between dmb | m68k cas.b
//
// The asm used plain lr.w/sc.w, so the ordering bits are a strengthening; the value answer is
// pinned in tests/exec/cases/e_native_lbit.hc and tests/x86/exec/x_lbit.hc, and the atomic FORM in
// tests/scripts/check_xchg_atomic.sh. LBEqu, like its asm, has no null check (BEqu has one).
public _intern IC_LOCK_BTS Bool LBtsPrim(U8 *bit_field, I64 bit);
public _intern IC_LOCK_BTR Bool LBtrPrim(U8 *bit_field, I64 bit);
public _intern IC_LOCK_BTC Bool LBtcPrim(U8 *bit_field, I64 bit);
Bool LBts(U8 *bit_field, I64 bit)
{
  return LBtsPrim(bit_field, bit);
}

Bool LBtr(U8 *bit_field, I64 bit)
{
  return LBtrPrim(bit_field, bit);
}

Bool LBtc(U8 *bit_field, I64 bit)
{
  return LBtcPrim(bit_field, bit);
}

Bool LBEqu(U8 *bit_field, I64 bit, I64 val)
{
  if (val)
    return LBtsPrim(bit_field, bit);
  return LBtrPrim(bit_field, bit);
}
// U0 SysHlt(): ONE halt, then return. That is what the assembly did (`wfi; ret`) and what
// HolySysHlt does; it is NOT the x86 "loops doing HLT" its KernelB.HH comment describes.
// Nothing in the kernel's include closure calls it (its only caller, Kernel/KInts.HC:161, is an
// x86 unit the project excludes), so this is bookkeeping that takes a name off the seam.
// `HLT;` is IC_HLT on every backend: wfi on rv64/rv32/arm64/arm32, hlt on x86-64, and on m68k
// `stop #0x2000`, which LOADS SR and so enables interrupts on the way in (see M68Stop in
// host/backend/m68k/be_m68k.c). No value row can run a halt; tests/x86/form/hlt.hc's bytes are
// counted by the hlt suite of tests/scripts/check_xchg_atomic.sh instead.
U0 SysHlt()
{
  HLT;
}
// I64 GetRFlags() / U0 SetRFlags(I64 d): read and write the interrupt-status word, the one
// PUSHFD/POPFD park. Its VALUE is per-arm by design: mstatus (rv64/rv32, as the assembly read it),
// RFLAGS (x86-64), DAIF (arm64), CPSR (arm32), SR (m68k). Every caller in the closure only
// round-trips what GetRFlags returned (Job.HC, KTask.HC, KExcept.HC); RFLAGG_NORMAL and
// RFLAGf_INT are used only by x86 units the project excludes, or are merely stored.
// The bodies are one `_intern IC_GET_FLAGS`/`IC_SET_FLAGS` per backend. The values are pinned in
// tests/exec/cases/e_native_rflags.hc (0xFF, recorded against the assembly) and
// tests/x86/exec/x_rflags.hc (0x7F on all six arms). bootstrap/holy_rt.h fills both names too,
// with constants, which is why blob-imports-check lists them.
public _intern IC_GET_FLAGS I64 GetFlagsPrim();
public _intern IC_SET_FLAGS U0 SetFlagsPrim(I64 f);
I64 GetRFlags()
{
  return GetFlagsPrim();
}

U0 SetRFlags(I64 d)
{
  SetFlagsPrim(d);
}
// U0 InvlPg(U8 *a): flush the TLB entry for address a, in each arm's ALL-ASID form (rv
// sfence.vma, x86 invlpg, arm64 tlbi vaae1is, arm32 TLBIMVAAIS, m68k pflush per function code). The body is one
// `_intern IC_INVLPG`, gated by xchg-atomic-check's invlpg suite. KernelB.HH tags InvlPg
// `_intern IC_INVLPG` itself; host/parser.c's opt-in list keeps it an ordinary call to this body.
// bootstrap/holy_rt.h would fill a missing InvlPg with a stub, which is why blob-imports-check lists it.
// The assembly's `ret` left the address in a0; InvlPg is U0, so no caller could read that.
public _intern IC_INVLPG U0 InvlPgPrim(U8 *a);
U0 InvlPg(U8 *a)
{
  InvlPgPrim(a);
}
// GetTSC is the board's: Kernel/Drv/RVTimer.HC defines it over the Kconfig-selected timer
// driver's RVClintMtime (CLINT, Ibex, Xps), so the kernel neither tests CONFIG_HAS_CLINT nor
// reads a CSR for it (docs/SELF_HOST_PER_ISA.md S0.2, BSP).
// Exp and Ln in PORTABLE HolyC. They were RV64D asm in Kernel/Arch/riscv/ArchUtils.HC, itself a
// loop-for-loop port of bootstrap/holy_rt.h's rt_exp/rt_ln; this is the same algorithm with the
// same operation order, so rv64 keeps the asm's answer: bit-identical on 9,601 inputs (1,601 Exp
// on a grid over [-790, 790], 4,000 random Exp in [-512, 512), 4,000 random Ln in (0, 4096), and
// Ln of 0, -3, 1e-300, 1e300). A one-ulp change to ln2 in Ln, or a perturbed k in Exp, makes that
// comparison fail. The other arms' answers are pinned by tests/x86/exec/x_explog.hc. Order
// matters: `term *= r / i` (not `term * r / i`), k by truncation of x/ln2 +/- 0.5, and the atanh
// series in odd steps up to 59.
// ln2 is written as its bit pattern, the correctly rounded 0.6931471805599453: a decimal F64
// literal goes through LexNumber, which is not correctly rounded (HOLYC_STRUCT_LIMITS.md #35).
// Exp(x): range-reduce by ln2, 30-term Taylor, scale by 2^k.
F64 Exp(F64 x)
{
  F64 ln2 = 0x3FE62E42FEFA39EF(F64), b, r, s, term;
  I64 k, i;
  if (x > 709.0)
    return 0x7FF0000000000000(F64);
  if (x < -745.0)
    return 0.0;
  b = x / ln2;
  if (0.0 <= x)
    b += 0.5;
  else
    b += -0.5;
  k = ToI64(b);
  r = x - ToF64(k) * ln2;
  s = 1.0;
  term = 1.0;
  for (i = 1; i < 30; i++) {
    term *= r / ToF64(i);
    s += term;
  }
  while (k > 0) {
    s *= 2.0;
    k--;
  }
  while (k < 0) {
    s *= 0.5;
    k++;
  }
  return s;
}
// Ln(x): range-reduce to [1,2) tracking the power of 2, atanh series, + e*ln2.
F64 Ln(F64 x)
{
  F64 ln2 = 0x3FE62E42FEFA39EF(F64), y, y2, s, t;
  I64 e = 0, i;
  if (x <= 0.0) {
    if (x == 0.0)
      return 0xFFF0000000000000(F64);
    return 0x7FF8000000000000(F64);
  }
  while (2.0 <= x) {
    x *= 0.5;
    e++;
  }
  while (x < 1.0) {
    x *= 2.0;
    e--;
  }
  y = (x - 1.0) / (x + 1.0);
  y2 = y * y;
  s = 0.0;
  t = y * 1.0;
  for (i = 1; i < 60; i += 2) {
    s += t / ToF64(i);
    t *= y2;
  }
  return s * 2.0 + ToF64(e) * ln2;
}
// Unsigned compare without trusting the typing of a U64 return: flipping the sign bit of both
// operands turns unsigned order into signed order. The asm stepper's bltu/bgeu decisions used a
// ToU64() that had no body anywhere in the tree -- the C runtime's stub returned 0 for both sides,
// so bltu was never taken and bgeu always was (found by the HiFive Unmatched import audit).
Bool LtU64(I64 a, I64 b)
{
  return (a ^ 0x8000000000000000) < (b ^ 0x8000000000000000);
}
