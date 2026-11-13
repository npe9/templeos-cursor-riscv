// Does HolyC limit #32 fire on a comma declarator with NO INITIALISER?
//
// The recorded measurement (tests/exec/cases/e_comma_declarator_ptr.hc) is all of the
// INITIALISED form, `U8 *a = ..., *b = ...;`. bootstrap/seed/str.hc:263 writes the BARE form,
// `U8 *h, *a, *b;`, and that file is the HolyC the X2a conversions are being taken from -- so
// whether the defect follows the declarator or the initialiser decides whether those bodies can
// be copied as they stand.
//
// BOTH FORMS ARE MEASURED IN ONE RUN, because "the bare form is fine" and "#32 has been fixed"
// predict the same answer for the bare arm alone, and they are different claims.
//   low nibble  (0x1..0x8) BARE form:        0xF = every declarator is a real U8*
//   high nibble (0x10..0x80) INITIALISED:    0x30 = #32 still fires (3rd/4th wrong)
//   0x100/0x200  LOCAL with the tracked case's own `&buf[0]` initialiser
//   0x400/0x800  FILE SCOPE, the tracked case's construct exactly -- THE CONTROL
// 0xFFF is "every local form is clean AND the probe can still see #32 where it lives", which is
// the only reading that licenses copying bootstrap/seed/str.hc's bodies verbatim. 0xBFF (the
// 0x800 bit clear) would mean the probe cannot reproduce the defect at all, and says nothing.
U8 gbuf[64];
U8 *gfirst = NULL, *gsecond = NULL;

I64 main()
{
  U8 buf[32];
  U8 *h, *a, *b;
  U8 *solo;
  U8 *isolo = buf;
  U8 *ih;
  U8 *ia = buf, *ib = buf;
  U8 *amp_a = &buf[0], *amp_b = &buf[0];
  I64 res;
  I64 i;

  for (i = 0; i < 32; i++)
    buf[i] = i;

  solo = buf;
  h = buf;
  a = buf;
  b = buf;

  res = 0;
  if (solo[1] == 1)
    res = res + 1;
  if (h[1] == 1)
    res = res + 2;
  if (a[1] == 1)
    res = res + 4;
  if (b[1] == 1)
    res = res + 8;

  // the INITIALISED form, the one e_comma_declarator_ptr.hc records
  ih = buf;
  if (isolo[1] == 1)
    res = res + 16;
  if (ih[1] == 1)
    res = res + 32;
  if (ia[1] == 1)
    res = res + 64;
  if (ib[1] == 1)
    res = res + 128;

  // the same INITIALISER EXPRESSION the tracked case uses, still as a LOCAL
  if (amp_a[1] == 1)
    res = res + 256;
  if (amp_b[1] == 1)
    res = res + 512;

  // AND THE CONTROL: the tracked case's construct exactly -- FILE SCOPE. If this probe cannot
  // reproduce #32 here, then "locals are clean" is a statement about the probe, not the compiler.
  for (i = 0; i < 64; i++)
    gbuf[i] = i;
  gfirst = &gbuf[0];
  gsecond = &gbuf[0];
  if (gfirst[1] == 1)
    res = res + 1024;
  if (gsecond[1] != 1)
    res = res + 2048;
  return res;
}
