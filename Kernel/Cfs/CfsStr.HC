// The three string/memory primitives cFS needs that TempleOS does NOT already have.
//
// This file used to be cfe_xlat_libc.HC and it was a mistake: it reimplemented memset, memcpy,
// strcmp and a mini snprintf in HolyC, sitting next to a kernel that already has all four.
// TempleOS's own set, confirmed by grepping the stock distro rather than assumed, is
//
//     MemCpy MemSet MemRep StrCpy StrLen StrCmp StrNCmp StrMatch StrPrint StrPrintJoin
//     StrNew StrOcc
//
// so the translation now CALLS those directly. The mapping is exact, not approximate:
//
//   memset(d,c,n)  -> MemSet(d,c,n)   RVMemSet(U8 *dst, I64 dat, I64 size), same argument
//                                     order as C's. It does NOT return dst as C's memset does:
//                                     it returns dst+size. This header claimed otherwise until
//                                     2026-11-13, and it was wrong the whole time -- the RV asm
//                                     walked a0 to the end and so does the HolyC that replaced it
//                                     (Kernel/KUtilsPortable.HC, MULTIARCH 3as), as does stock
//                                     x86 `_MEMSET`. Only bootstrap/holy_rt.h ever returned dst,
//                                     and it was corrected to dst+size in 3as. No cFS call site
//                                     here reads the return, which is why nothing broke.
//   memcpy(d,s,n)  -> MemCpy(d,s,n)   RVMemCpy(U8 *dst, U8 *src, I64 size), likewise: dst+size,
//                                     not dst.
//   strlen(s)      -> StrLen(s)
//   strcmp(a,b)    -> StrCmp(a,b)     SIGN-compatible with C: _STRCMP (Kernel/StrA.HC:85) puts
//                                     st2 in RSI and st1 in RDI, and `JA` -> -1, so st1 < st2
//                                     gives a negative result, and Kernel/KUtilsPortable.HC's
//                                     `return *a - *b` has the same sign. The MAGNITUDE differs
//                                     between them: stock x86 returns only +-1, THIS PORT returns
//                                     the byte difference. Every cFS call site compares against
//                                     zero, so the two are equivalent here, but a call site that
//                                     wants either specific magnitude must not rely on this one.
//
// Three have no TempleOS equivalent anywhere in the distro, so they are written here. They are
// ADDITIONS in TempleOS style, not renames of something that already existed:
#ifndef CFS_STR_HC
#define CFS_STR_HC

// C's memchr. cFS uses it for exactly one thing -- "is there a NUL within the first n bytes",
// the bounded name-length check -- and StrLen cannot do that job, because on an unterminated
// buffer StrLen is what runs off the end. That is why NASA uses memchr here and so do we.
U8 *MemChr(U8 *s, I64 c, I64 n)
{
  I64 i = 0;
  while (i < n) {
    if (s[i] == (c & 0xFF))
      return &s[i];
    i++;
  }
  return NULL;
}

// C's strtoul with a NULL end pointer and base 0, which is the only form cFS uses: every call
// is `strtoul(TokenList[n], NULL, 0)` in cfe_es_startupscript.c, converting a priority, a stack
// size or an exception action out of a startup-script field.
//
// BASE 0 MEANS THE PREFIX DECIDES, and the real startup scripts in tos/ use all three forms --
// "0x40" for a priority, "16384" for a stack size, "0" for an exception action -- so the
// detection is not optional: "0x"/"0X" is hex, a leading "0" is OCTAL, anything else decimal.
// Getting octal wrong would silently read 0755 as 755.
//
// IT STOPS AT THE FIRST CHARACTER THAT IS NOT A DIGIT IN THE BASE and returns what it has, with
// no error report -- which is C's behaviour and is what the startup-script parser relies on: a
// malformed field yields a number rather than a refusal, and the range checks above the call are
// what catch it. Leading whitespace is skipped and an optional '+'/'-' is accepted, both for the
// same reason: a reader comparing this against the C must not find a shortcut.
U64 StrToUL(U8 *s)
{
  U64 val = 0;
  I64 base = 10;
  I64 neg = 0;
  I64 d;
  if (s == NULL)
    return 0;
  while (*s == ' ' || *s == '\t' || *s == '\n' || *s == '\r')
    s++;
  if (*s == '+')
    s++;
  else if (*s == '-') {
    neg = 1;
    s++;
  }
  if (*s == '0') {
    if (s[1] == 'x' || s[1] == 'X') {
      base = 16;
      s += 2;
    } else {
      base = 8;
      s++;
    }
  }
  while (*s) {
    if (*s >= '0' && *s <= '9')
      d = *s - '0';
    else if (*s >= 'a' && *s <= 'f')
      d = *s - 'a' + 10;
    else if (*s >= 'A' && *s <= 'F')
      d = *s - 'A' + 10;
    else
      break;
    if (d >= base)
      break;
    val = val * base + d;
    s++;
  }
  if (neg)
    return -val;
  return val;
}

// C's isgraph: a printable character that is not a space. cfe_es_startupscript.c uses it to
// decide which bytes of a startup-script line are part of a token, which is what makes the
// parser tolerant of the whitespace real scripts are written with.
Bool IsGraph(I64 c)
{
  return (c > 0x20 && c < 0x7F);
}

// C's strncpy, INCLUDING the sharp edges, because the translation's correctness rests on them:
// at most n bytes are copied; if src is shorter the remainder of n is filled with NULs; and if
// src is n or longer the result is NOT terminated. Every cFS call site passes n = SIZE - 1 into
// a buffer that was just MemSet to zero, which is what makes that safe there.
U8 *StrNCpy(U8 *dst, U8 *src, I64 n)
{
  I64 i = 0;
  while (i < n && src[i]) {
    dst[i] = src[i];
    i++;
  }
  while (i < n) {
    dst[i] = 0;
    i++;
  }
  return dst;
}

// C's strcat. UNBOUNDED, exactly as C's is. ds_file.c has the only call site in the port --
// DS_FileCloseDest appends a filename onto a downlink directory name -- and it is safe there for
// one reason, which is worth stating because it is the whole argument: the combined length is
// CHECKED against DS_TOTAL_FNAME_BUFSIZE immediately above the call. Remove that check and this
// function will happily run off the end, which is what C's does too.
U8 *StrCat(U8 *dst, U8 *src)
{
  I64 d = 0;
  I64 i = 0;

  while (dst[d])
    d++;
  while (src[i]) {
    dst[d + i] = src[i];
    i++;
  }
  dst[d + i] = 0;
  return dst;
}

// C's strncat, AND ITS BOUND IS THE EASY ONE TO GET WRONG. `n` is NOT the size of the
// destination: it is the maximum number of bytes taken from SRC, and a terminator is ALWAYS
// written afterwards. So the most this writes is n + 1 bytes past the existing end of dst, which
// is exactly why ds_file.c's call sites pass `sizeof(buf) - strlen(buf) - 1` and not
// `sizeof(buf)`.
//
// It also differs from StrNCpy in the other direction: StrNCpy pads the remainder of n with NULs
// and may leave the result UNTERMINATED, while this writes exactly one terminator and no padding.
// Translating a strncat as a StrNCpy would therefore both lose the append and zero-fill the tail.
U8 *StrNCat(U8 *dst, U8 *src, I64 n)
{
  I64 d = 0;
  I64 i = 0;

  while (dst[d])
    d++;
  while (i < n && src[i]) {
    dst[d + i] = src[i];
    i++;
  }
  dst[d + i] = 0;
  return dst;
}

// C's strrchr -- the LAST occurrence of a character, or NULL. TempleOS has StrOcc, which COUNTS
// occurrences rather than finding one (Kernel/StrA.HC:462), and nothing in the distro finds a
// last one, so this is an addition rather than a rename. Grepped, not assumed, which is the rule
// stated at the top of this file.
//
// THE NUL CASE IS C'S, not an accident: strrchr(s, '\0') returns a pointer to the TERMINATOR, so
// the search has to run past the loop. ds_file.c only ever looks for '/', so this file is the
// only place that edge is visible -- which is the reason to get it right here rather than to
// discover later that the translation and C disagree about it.
U8 *StrRChr(U8 *s, I64 c)
{
  U8 *last = NULL;
  I64 i = 0;

  while (s[i]) {
    if (s[i] == (c & 0xFF))
      last = &s[i];
    i++;
  }
  if ((c & 0xFF) == 0)
    return &s[i];
  return last;
}


// C's strcpy. UNBOUNDED, exactly as C's is -- cfe_tbl_internal.c's one call site appends a
// three-character literal to a buffer whose room it has already measured, which is the only
// reason that is safe there. (Delete the pull-back in CFE_TBL_MarkNameAsModified and the
// transcript prints `len=22` out of a 20-byte buffer; that is a measured control, not a guess.)
//
// AND IT IS THE ONE NAME IN THIS FILE THAT THE TEMPLEOS KERNEL ALSO SPELLS. MemChr, StrNCpy,
// IsGraph and StrToUL have no kernel counterpart, so they could never collide; StrCpy does.
// It is safe today because nothing in the kernel proper includes Kernel/Cfs -- every includer
// of this file is itself under Kernel/Cfs/, plus two standalone exec cases -- so no
// translation unit sees both definitions. That is a fact about today's include graph, not a
// property of the code: the first unit that pulls CfsStr.HC into a kernel build gets a
// duplicate definition, and HolyC has no working conditional-compilation directive to guard
// it with (see docs/HOLYC_STRUCT_LIMITS.md #25). Rename it there, do not guard it.
U8 *StrCpy(U8 *dst, U8 *src)
{
  I64 i = 0;
  while (src[i]) {
    dst[i] = src[i];
    i++;
  }
  dst[i] = 0;
  return dst;
}

// A SIZE-BOUNDED formatter, in TempleOS naming (the N is the bound, as in StrNCmp).
//
// TempleOS has StrPrint and StrPrintJoin, and they are the right thing in the kernel -- but
// neither is size-bounded, and StrPrintJoin allocates, so neither can serve a fixed cFS buffer
// or run in the standalone oracle harness where there is no heap.
//
// It follows C's conversions rather than TempleOS's, and that is deliberate: the format strings
// it is handed are NASA's own, verbatim, because they are part of the translated source. Feeding
// "%ld" to TempleOS's StrPrint would be feeding it a string it does not speak; rewriting the
// format strings would mean the translation no longer says what NASA wrote, which is the one
// property every gate here rests on. So the SPELLING is TempleOS and the CONVERSIONS are C, and
// the reason is that the input is C.
//
// Covers exactly the conversions the translated call sites use: %s, %u, %d, %x, %X, %p, the 'l',
// 'll' and 'z' length modifiers, and a leading zero-or-space field width as in %08x. Anything else
// is emitted literally so an unhandled case appears in a transcript instead of vanishing.
//
// The hex and width forms were added when EVS arrived: it is the first translated module whose
// FORMATTED OUTPUT is the payload (the event text is the packet), so for the first time the
// formatter's agreement with C is inside the byte-identical comparison rather than beside it.
//
// Truncation and the return value are C's snprintf: at most Size-1 characters plus a NUL,
// nothing at all when Size is 0, and the return is the length that WOULD have been written, so
// it can exceed Size. No cFS call site uses the return today; it is faithful anyway.
//
// HolyC has variadics, and the core below takes the (fmt, argc, argv) triple one receives; the
// fixed-arity wrapper is for the translated call sites that pass a known list. The widest of
// those is EVS_SendViaPorts, with six.
// The core, taking the (fmt, argc, argv) triple that a HolyC variadic function receives -- the
// same shape TempleOS's own StrPrintJoin takes, so OS_printf can hand its varargs straight
// through. StrPrintN below is the fixed-arity convenience that packs into the same call.
I64 StrPrintNV(U8 *Buf, I64 Size, U8 *Fmt, I64 nargs, I64 *args)
{
  I64 ai = 0, n = 0, i;
  U8 dig[24];
  U8 *sp;
  U64 uv;
  I64 sv;
  I64 ndig;
  I64 neg;
  I64 width;
  I64 zeropad;
  U64 base;
  I64 upper;
  I64 islong;
  U8 *hexd;
  while (*Fmt) {
    if (*Fmt != '%') {
      if (Size > 0 && n < Size - 1)
        Buf[n] = *Fmt;
      n++;
      Fmt++;
      continue;
    }
    Fmt++;
    // "%%" IS ONE PERCENT SIGN, AND THIS BRANCH WAS MISSING.
    //
    // The escape fell through every conversion test to the default arm, which re-emits the '%'
    // AND the character after it -- so `pct=%%` came out as `pct=%%` where C prints `pct=%`. No
    // gated NASA source uses `%%` (checked: none of cFE, OSAL or the eleven apps), which is why
    // eleven apps went by without it, and check_formats could not notice either: it scrapes
    // `*Fmt == '<c>'` out of this function and '%' appeared in the test at the top of the loop,
    // so the letter was already in its "supported" set.
    //
    // What found it was conv_block in the differential driver -- one known value through every
    // conversion the gate claims, rendered by the C library on one side and by this function on
    // the other. It failed on its first run. The flags are deliberately parsed AFTER this test:
    // C's `%%` takes no flags and no width, and `%0%` is undefined behaviour rather than a
    // zero-padded percent.
    if (*Fmt == '%') {
      if (Size > 0 && n < Size - 1)
        Buf[n] = '%';
      n++;
      Fmt++;
      continue;
    }
    // C's flags and field width, in the one combination cFS uses: an optional '0' and an
    // optional decimal width, as in "%08x". Parsed before the conversion so that a width on a
    // conversion this does not handle still comes out as the literal text, rather than being
    // half-consumed.
    zeropad = 0;
    width = 0;
    if (*Fmt == '0') {
      zeropad = 1;
      Fmt++;
    }
    while (*Fmt >= '0' && *Fmt <= '9') {
      width = width * 10 + (*Fmt - '0');
      Fmt++;
    }
    if (*Fmt == 's') {
      sp = NULL;
      if (ai < nargs)
        sp = args[ai](U8 *);
      ai++;
      if (sp == NULL)
        sp = "(null)";
      while (*sp) {
        if (Size > 0 && n < Size - 1)
          Buf[n] = *sp;
        n++;
        sp++;
      }
    } else if (*Fmt == 'd' || *Fmt == 'i' || *Fmt == 'u' || *Fmt == 'x' || *Fmt == 'X' ||
               *Fmt == 'l' || *Fmt == 'z') {
      // %d %i %u %x %X and the 'l' and 'z' length modifiers. OSAL and cFE print status codes with
      // %d and %ld and they are NEGATIVE -- treating those as unsigned would print
      // 18446744073709551615 where NASA prints -1.
      //
      // 'i' IS 'd', AND IT WAITED FOR THE ELEVENTH APP. C has treated %i and %d as the same
      // conversion since C89 -- the pair is only distinct in *scanf* -- and no cFE module, no
      // OSAL source and none of the first ten apps used it. TO_lab uses it ten times
      // ("...status %i"), and an unhandled conversion here does not merely misprint its own
      // field: it does not CONSUME ITS ARGUMENT, so everything after it shifts. What the
      // transcript showed was the literal text `%i`, which is the loud version of that failure;
      // the quiet version is the next argument printed in the wrong place.
      //
      // 'z' IS size_t, AND IT HAD TO BE ADDED FOR A REASON WORTH WRITING DOWN. cfe_sb_api.c's
      // CFE_SB_AllocateMessageBuffer logs an oversize request with "%zu", and an unhandled
      // conversion here does not just misprint its own field -- it DOES NOT CONSUME ITS
      // ARGUMENT, so the "%d" after it would have taken MsgSize and every argument on the line
      // would be off by one. On LP64 size_t is 64-bit unsigned, so 'z' is exactly 'l'.
      islong = 0;
      if (*Fmt == 'l' || *Fmt == 'z') {
        Fmt++;              // consume the length modifier
        if (*Fmt == 'l')
          Fmt++;            // %lld
        if (*Fmt != 'd' && *Fmt != 'i' && *Fmt != 'u' && *Fmt != 'x' && *Fmt != 'X')
          Fmt--;            // not a conversion after all: let the default branch see it
        else
          islong = 1;
      }
      base = 10;
      upper = 0;
      if (*Fmt == 'x')
        base = 16;
      if (*Fmt == 'X') {
        base = 16;
        upper = 1;
      }
      sv = 0;
      if (ai < nargs)
        sv = args[ai];
      ai++;
      // C'S DEFAULT ARGUMENT WIDTH IS 32 BITS, and this is where that gets applied. `%d` reads
      // an `int` and `%u`, `%x` and `%X` read an `unsigned int`, so the upper half of the
      // 64-bit register a HolyC variadic hands over is NOT part of what C prints. THE LENGTH
      // MODIFIER DECIDES: `%ld`, `%lu`, `%zu` and `%llX` read the whole 64 bits.
      //
      // THIS WAS A MASK ON `base == 16` ONLY, and the missing half of it cost a transcript
      // divergence in MM: mm_mem8.c's OS_read error prints `(unsigned int)SegmentSize` with
      // "%u", a header claiming 0xFFFFFFFF bytes makes SegmentSize a size_t -1, and C printed
      // 4294967295 against this formatter's 18446744073709551615. A %u is exactly as narrow as
      // a %x and for the same reason. Earlier note, still true: masking UNCONDITIONALLY was
      // wrong for %016llX, which TA uses for a 64-bit affinity mask.
      //
      // The narrowing happens BEFORE the sign is taken. The other order would make `%d` of a
      // value whose low 32 bits are negative come out positive.
      if (!islong) {
        if (*Fmt == 'd' || *Fmt == 'i')
          sv = (sv << 32) >> 32; // sign-extend from 32 bits, as C's `int` does
        else
          sv = sv & 0xFFFFFFFF;
      }
      neg = 0;
      if ((*Fmt == 'd' || *Fmt == 'i') && sv < 0) {
        neg = 1;
        sv = -sv;
      }
      uv = sv;
      hexd = "0123456789abcdef";
      if (upper)
        hexd = "0123456789ABCDEF";
      ndig = 0;
      if (!uv)
        dig[ndig++] = '0';
      // `uv = uv / base`, NOT `uv /= base`, and the two are not the same here: measured, the
      // compound form emits a SIGNED divide for a U64, so %llu of a value above 2^63 printed 17
      // digits instead of 20 while the sibling `uv % base` on the same line was unsigned.
      // docs/HOLYC_STRUCT_LIMITS.md #11.
      while (uv > 0) {
        dig[ndig++] = hexd[uv % base];
        uv = uv / base;
      }
      // Zero- or space-padding to the field width, the minus sign counted inside it as C does.
      // THE SIGN'S POSITION DEPENDS ON THE FLAG, and getting that wrong is invisible until a
      // negative number meets a zero-padded width: C writes %06d of -42 as "-00042", with the
      // sign first and the zeros after it, while spaces go BEFORE the sign ("   -42"). An
      // earlier version here padded first in both cases and produced "000-42".
      if (neg && zeropad) {
        if (Size > 0 && n < Size - 1)
          Buf[n] = '-';
        n++;
      }
      i = ndig + neg;
      while (i < width) {
        if (Size > 0 && n < Size - 1) {
          if (zeropad)
            Buf[n] = '0';
          else
            Buf[n] = ' ';
        }
        n++;
        i++;
      }
      if (neg && !zeropad) {
        if (Size > 0 && n < Size - 1)
          Buf[n] = '-';
        n++;
      }
      while (ndig > 0) {
        ndig--;
        if (Size > 0 && n < Size - 1)
          Buf[n] = dig[ndig];
        n++;
      }
    } else if (*Fmt == 'c') {
      // %c, AND IT ARRIVED WITH SC, which is the seventh app and the first to use it. Ten event
      // strings in sc_atsrq.c print an ATS as a LETTER -- "ATS %c Execution Started" with
      // SC_IDX_AS_CHAR(AtsIndex), which is `'A' + index`, so ATS 1 prints as A and ATS 2 as B.
      //
      // check_formats refused the file before any transcript could be produced, and that is the
      // gate working as intended: **an unhandled conversion does not merely misprint its own
      // field, it CONSUMES NO ARGUMENT**, so every later argument on the line shifts. Three of
      // those ten strings have a second %c after the first, so both would have come out as the
      // literal two characters AND the shift would have fed an index where a letter belonged.
      // docs/ records that argument-shift mechanism from %zu in cfe_sb_api.c and %p in mm_utils.c;
      // this is the third conversion added for it.
      //
      // C PROMOTES A `char` ARGUMENT TO `int` and printf takes the low byte, so the mask is 0xFF.
      // A field width applies to %c in C -- "%3c" right-justifies in three columns -- and is
      // honoured here for completeness; no cFS call site uses one, so that path is unexercised
      // and is written the same way the numeric branch writes it rather than invented.
      sv = 0;
      if (ai < nargs)
        sv = args[ai];
      ai++;
      i = 1;
      while (i < width) {
        if (Size > 0 && n < Size - 1)
          Buf[n] = ' ';
        n++;
        i++;
      }
      if (Size > 0 && n < Size - 1)
        Buf[n] = sv & 0xFF;
      n++;
    } else if (*Fmt == 'p') {
      // %p, AND IT ARRIVED WITH MM. No format string in any previously gated NASA source used
      // it, so until now an unhandled %p would have come out as the literal two characters on
      // the HolyC side while C printed an address -- six of mm_utils.c's events print
      // "Addr = %p" and all six would have diverged at once.
      //
      // THE SPELLING IS THE HOST C LIBRARY'S, because that is the other half of the diff: "0x"
      // then lowercase hex, no field width, and the full 64 bits. C leaves %p
      // implementation-defined, and the two mainstream renderings differ in exactly one place --
      // a NULL pointer, which glibc writes as "(nil)" and this (Apple libc) writes as "0x0". The
      // zero below follows Apple libc, and no exercise in this port prints a null through %p.
      uv = 0;
      if (ai < nargs)
        uv = args[ai];
      ai++;
      if (Size > 0 && n < Size - 1)
        Buf[n] = '0';
      n++;
      if (Size > 0 && n < Size - 1)
        Buf[n] = 'x';
      n++;
      hexd = "0123456789abcdef";
      ndig = 0;
      if (!uv)
        dig[ndig++] = '0';
      while (uv > 0) {
        dig[ndig++] = hexd[uv % 16];
        uv = uv / 16;
      }
      while (ndig > 0) {
        ndig--;
        if (Size > 0 && n < Size - 1)
          Buf[n] = dig[ndig];
        n++;
      }
    } else {
      // Any other conversion is one this port has not had to translate yet. Emit it literally
      // rather than silently dropping it, so an unhandled case shows up in a transcript.
      if (Size > 0 && n < Size - 1)
        Buf[n] = '%';
      n++;
      if (Size > 0 && n < Size - 1)
        Buf[n] = *Fmt;
      n++;
    }
    if (*Fmt)
      Fmt++;
  }
  if (Size > 0) {
    if (n < Size)
      Buf[n] = 0;
    else
      Buf[Size - 1] = 0;
  }
  return n;
}

// Fixed arity with defaults, for the translated call sites that pass a known argument list --
// EIGHT slots, not five. The first version took five, and EVS_SendViaPorts formats SIX
// conversions -- "%s %u/%u/%s %u: %s" -- so the message text, the last one, was dropped and
// every port line in the differential transcript read "(null)" where NASA's read the event.
// Nothing warns: a HolyC default argument is a call-site expression, so a sixth argument to a
// five-parameter function is simply not passed, and `nargs = 5` then makes StrPrintNV stop
// short rather than read off the end. The arity here is a HARD CEILING on every format string
// in the port, so it is written down: raise it when a call site needs more.
I64 StrPrintN(U8 *Buf, I64 Size, U8 *Fmt, I64 a0=0, I64 a1=0, I64 a2=0, I64 a3=0, I64 a4=0,
              I64 a5=0, I64 a6=0, I64 a7=0)
{
  I64 args[8];
  args[0] = a0;
  args[1] = a1;
  args[2] = a2;
  args[3] = a3;
  args[4] = a4;
  args[5] = a5;
  args[6] = a6;
  args[7] = a7;
  return StrPrintNV(Buf, Size, Fmt, 8, args);
}
#endif
