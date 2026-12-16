// `*arr` on a GLOBAL array of scalars: one element, the element's width, loaded and stored.
//
// The host's unary `*` knew a local array (`U8 drv[3]; *drv=..`) and a member array
// (`*tmpde->name`), each fixed after it broke something, but not a global one: `*g_arr` fell to
// an 8-byte access. `U8 buf[16]; if (*buf)` was then TRUE for an empty string whose later bytes
// still held an earlier, longer one (Compiler/StkAsmDoc.HC printed empty fields), and on the
// big-endian arm the load answered byte 7 instead of byte 0.
//
// Every element's NEIGHBOUR is non-zero and distinct, so an over-wide load reads it into the
// answer and an over-wide store clobbers it; each digit checks one width, both directions.
//
// An array of POINTERS, global or local, is the other half (0x40-0x100): `U8 *a[4]` decays to
// U8 **, so `*a` is a whole 8-byte pointer and `**a` its byte. The host counted one level too
// few: `*a` accessed ONE U8, so `*a == s` was false, `**a` faulted and `*a = t` stored a byte.
// `I64 *a[2]` hid it: its pointee is 8 bytes, the width a pointer needs anyway.
//
// Expected: 0x1FF
U8 g_u8[8];
I16 g_i16[4];
U32 g_u32[4];
F64 g_f64[2];
U8 *g_p[4];
I64 main()
{
  I64 r = 0, i;
  U8 *l_p[4];
  U8 *s = "hello";
  for (i = 0; i < 8; i++)
    g_u8[i] = 0x11 * (i + 1);
  g_i16[1] = 0x2222;
  g_u32[1] = 0x33333333;
  g_f64[1] = 9.0;

  // ── loads: byte 0 is 0, the neighbour is not ──────────────────────────────────────────
  g_u8[0] = 0;
  if (!*g_u8 && *g_u8 == 0)
    r |= 0x1;
  g_i16[0] = -2;
  if (*g_i16 == -2)
    r |= 0x2;
  g_u32[0] = 0xFFFFFFFE;
  if (*g_u32 == 0xFFFFFFFE)
    r |= 0x4;

  // ── stores: write one element, the neighbour survives ─────────────────────────────────
  *g_u8 = 0xA5;
  if (g_u8[0] == 0xA5 && g_u8[1] == 0x22 && g_u8[7] == 0x88)
    r |= 0x8;
  *g_i16 = 7;
  *g_u32 = 5;
  if (g_i16[0] == 7 && g_i16[1] == 0x2222 && g_u32[0] == 5 && g_u32[1] == 0x33333333)
    r |= 0x10;

  // ── F64: a whole element, read as a float ─────────────────────────────────────────────
  *g_f64 = 1.5;
  if (*g_f64 + g_f64[1] == 10.5)
    r |= 0x20;

  // ── arrays of pointers: `*a` is a pointer, `**a` a byte ────────────────────────────────
  g_p[0] = s;
  g_p[1] = s + 4;
  l_p[0] = s;
  l_p[1] = s + 4;
  if (*g_p == s && **g_p == 'h')
    r |= 0x40;
  if (*l_p == s && **l_p == 'h')
    r |= 0x80;
  *g_p = s + 1;
  *l_p = s + 2;
  if (**g_p == 'e' && g_p[1] == s + 4 && **l_p == 'l' && l_p[1] == s + 4)
    r |= 0x100;
  return r;
}
