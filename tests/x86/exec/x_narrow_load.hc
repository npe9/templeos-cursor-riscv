// A SIGNED NARROW LOAD, WHICH NO OTHER CASE IN THIS CORPUS EXECUTES ON ANY ARM.
//
// `x_narrow.hc` covers narrow RETURN types and `x_mem.hc` covers the WIDTH of a store and the
// neighbours it must not touch -- but every narrow value either case reads back is positive and
// small, so the sign-EXTENSION half of a typed load is never exercised. It was found by
// mutation: making every signed narrow load zero-extend instead left both cases green on all
// five arms. A path three backends implement and nothing runs is a path that is right by
// assumption, and this is the case that asks.
//
// Each value has the narrow type's sign bit SET and nothing above it, so:
//   - a load that forgets to extend returns a large positive number, and `< 0` is false;
//   - a load that extends with the wrong WIDTH (byte rules applied to a halfword) returns a
//     different negative number, so `== -1` is not enough on its own and `== -128` is checked;
//   - the SAME bytes read through an unsigned pointer must give the positive value, which is
//     the only way to tell a correct extension from a store that wrote the wrong bytes.
//
// AND THE LAST TWO ROWS ARE THE PAIR ARMS' OWN QUESTION: a sign-extended value has to be
// extended through the WHOLE 64 bits, which on arm32 and m68k is a second register. A load
// that extends only the low word gives 0x00000000FFFFFFFF, which compares equal to -1 in
// neither direction but still prints as "negative" in the low half -- so the check is
// arithmetic (`+ 1 == 0`, `>> 1 == -1`), not a comparison.
//
// A fully passing run returns 0xFFFFF.
I64 main()
{
  U8 buf[32];
  I8 *bp;
  U8 *up;
  I16 *hp;
  U16 *uhp;
  I32 *wp;
  U32 *uwp;
  I64 r = 0, i;

  i = 0;
  while (i < 32) {
    buf[i] = 0x5A;
    i = i + 1;
  }
  bp = buf;
  up = buf;
  hp = buf + 8;
  uhp = buf + 8;
  wp = buf + 16;
  uwp = buf + 16;

  // ── a signed BYTE ───────────────────────────────────────────────────────────────────────
  *bp = 0x80;
  r = r + (*bp == -128) * 1;
  r = r + (*bp < 0) * 2;
  *bp = 0x7F;
  r = r + (*bp == 127) * 4;
  *bp = 0xFF;
  r = r + (*bp == -1) * 8;
  r = r + (*up == 255) * 0x10;            // the same byte, unsigned
  r = r + (buf[1] == 0x5A) * 0x20;        // and the store still touched ONE byte

  // ── a signed HALFWORD ───────────────────────────────────────────────────────────────────
  *hp = 0x8000;
  r = r + (*hp == -32768) * 0x40;
  *hp = 0xFFFF;
  r = r + (*hp == -1) * 0x80;
  r = r + (*uhp == 65535) * 0x100;
  r = r + (buf[10] == 0x5A) * 0x200;

  // ── a signed WORD ───────────────────────────────────────────────────────────────────────
  *wp = 0x80000000;
  r = r + (*wp == -2147483648) * 0x400;
  *wp = 0xFFFFFFFF;
  r = r + (*wp == -1) * 0x800;
  r = r + (*uwp == 4294967295) * 0x1000;
  r = r + (buf[20] == 0x5A) * 0x2000;

  // ── signed narrow LOCALS, which take the same path through the frame ────────────────────
  {
    I8 c;
    I16 h;
    I32 w;
    c = 0xFF;
    r = r + (c == -1) * 0x4000;
    h = 0xFFFF;
    r = r + (h == -1) * 0x8000;
    w = 0xFFFFFFFF;
    r = r + (w == -1) * 0x10000;
    c = 0x80;
    r = r + (c == -128) * 0x20000;
  }

  // ── the extension must reach the HIGH half, not just the low word ───────────────────────
  r = r + ((*bp + 1) == 0) * 0x40000;
  r = r + ((*wp >> 1) == -1) * 0x80000;

  return r;
}
