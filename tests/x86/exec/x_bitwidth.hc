// The bit-string family (Bt/Bts/Btr/Btc, LBts/LBtr/LBtc, BEqu/LBEqu) on integers WIDER than a
// byte, checked against the VALUE view of the same integer: TempleOS sets a flag with
// `Bts(&t->task_flags, n)` and tests it with `t->task_flags & 1 << n`, and probes its U32
// char_bmp_* tables, initialised as literals, with Bt. The bodies address bit n as bit n&7 of
// byte n>>3; on a big-endian arm (m68k) that is a different bit of a wide integer, so the call
// site mirrors the byte index within the element (host/parser.c BitStringFun, docs/MULTIARCH.md
// M12b). Before that, Spawn's `Bt(&flags, JOBf_ADD_TO_QUE)` never queued a task on m68k.
//
// Each row is one argument SHAPE at one WIDTH, both directions (a bit op then a mask, a value
// then a bit op). An aggregate (a class with members) keeps the byte view: CSema-like `val`, a
// Bool at offset 0, is bit 0. A fully passing run returns 0x7FFF (pinned in
// tests/exec/oracle_manifest.tsv: arms that agree on a wrong answer still agree).
#include "/Kernel/KUtilsPortable"
class BwRec
{
  U8 tag;
  U16 half;
  U32 word;
  I64 wide;
  U16 *hp;
};

class BwSema
{
  Bool val, pad[7];
};
U32 bw_bmp[4] = {0, 0x03FF0000, 0, 0};
// '0'..'9' are bits 48..57: element 1, value bits 16..25
I64 bw_gq;
BwRec bw_rec;
BwSema bw_semas[3];
I64 main()
{
  I64 ok = 0, q = 0, i;
  U32 w = 0;
  U16 h = 0, ha[4];
  U8 b = 0;
  U32 la[2];
  BwRec *p = &bw_rec;
  U16 *hp = &h;
  // 1: &local I64, set then mask, mask then test.
  Bts(&q, 3);
  Bts(&q, 40);
  if (q == (1 << 3 | 1 << 40) && Bt(&q, 40) && !Bt(&q, 41))
    ok |= 1;
  // 2: &local U32 / U16 / U8.
  Bts(&w, 17);
  Bts(&h, 9);
  Bts(&b, 5);
  if (w == 1 << 17 && h == 1 << 9 && b == 1 << 5)
    ok |= 2;
  // 3: test bits of values set by assignment.
  w = 0x80000001;
  h = 0x8000;
  if (Bt(&w, 31) && Bt(&w, 0) && !Bt(&w, 1) && Bt(&h, 15) && !Bt(&h, 7))
    ok |= 4;
  // 4: &p->member at U16, U32 and I64.
  p->half = 0;
  p->word = 0;
  p->wide = 0;
  Bts(&p->half, 12);
  Bts(&p->word, 30);
  Bts(&p->wide, 62);
  if (p->half == 1 << 12 && p->word == 1 << 30 && p->wide == 1 << 62)
    ok |= 8;
  // 5: Btr / LBtc, and their old-bit results (the kernel has no plain Btc body).
  p->word = 0xFF;
  if (Btr(&p->word, 3) && p->word == 0xF7 && !LBtc(&p->word, 8) && p->word == 0x1F7)
    ok |= 0x10;
  // 6: a U16 * variable.
  h = 0;
  Bts(hp, 14);
  if (h == 1 << 14 && Bt(hp, 14))
    ok |= 0x20;
  // 7: a global U32 array probed by bit number (the char_bmp shape), across elements.
  if (Bt(bw_bmp, '0') && Bt(bw_bmp, '9') && !Bt(bw_bmp, '/') && !Bt(bw_bmp, ':'))
    ok |= 0x40;
  // 8: a local U32 array set by bit number across elements, read as values.
  la[0] = 0;
  la[1] = 0;
  Bts(la, 33);
  Bts(la, 2);
  if (la[0] == 4 && la[1] == 2)
    ok |= 0x80;
  // 9: &array[i] of U16, and &p->hp[i].
  for (i = 0; i < 4; i++)
    ha[i] = 0;
  Bts(&ha[2], 10);
  p->hp = ha;
  Bts(&p->hp[1], 1);
  if (ha[2] == 1 << 10 && ha[1] == 2 && !ha[0] && !ha[3])
    ok |= 0x100;
  // 10: a global I64.
  bw_gq = 0;
  Bts(&bw_gq, 63);
  if (bw_gq == 1 << 63 && Bt(&bw_gq, 63))
    ok |= 0x200;
  // 11: the locked forms.
  q = 0;
  LBts(&q, 50);
  w = 0;
  LBts(&w, 20);
  if (q == 1 << 50 && w == 1 << 20 && LBtr(&w, 20) && !w && !LBtc(&q, 1) && q == (1 << 50 | 2))
    ok |= 0x400;
  // 12: BEqu / LBEqu.
  w = 0;
  BEqu(&w, 25, TRUE);
  q = 0;
  LBEqu(&q, 33, TRUE);
  if (w == 1 << 25 && q == 1 << 33)
    ok |= 0x800;
  // 13: an aggregate keeps the byte view: bit 0 is the Bool at offset 0.
  bw_semas[1].val = FALSE;
  LBts(&bw_semas[1], 0);
  if (bw_semas[1].val && !bw_semas[0].val && !bw_semas[2].val && Bt(&bw_semas[1], 0))
    ok |= 0x1000;
  // 14: through a U8 * the byte view stays: byte 0 of the integer, whichever end that is, so
  // the VALUE bit 0 is set only where byte 0 is the low byte.
  q = 0;
  U8 *qb = &q;
  Bts(qb, 0);
  if (qb[0] == 1 && Bt(&q, 0) == (q == 1))
    ok |= 0x2000;
  // 15: a byte array is untouched by any of it.
  U8 bytes[4];
  for (i = 0; i < 4; i++)
    bytes[i] = 0;
  Bts(bytes, 9);
  Bts(bytes, 31);
  if (bytes[1] == 2 && bytes[3] == 0x80 && !bytes[0] && !bytes[2])
    ok |= 0x4000;
  return ok;
}
