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
// Expected: 0x3F
U8 g_u8[8];
I16 g_i16[4];
U32 g_u32[4];
F64 g_f64[2];
I64 main()
{
  I64 r = 0, i;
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
  return r;
}
