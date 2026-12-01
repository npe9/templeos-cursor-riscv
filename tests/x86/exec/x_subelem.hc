// Sub-element access on the integer types: `v.u8[k]`, `v.u16[k]`, `v.i32[k]` and the `->` form.
// The kernel declares each integer type as a union of its parts (`I64i union I64 { U8i u8[8];
// U16 u16[4]; ... }`, Kernel/KernelA.HH), and TempleOS means element k as VALUE bits
// k*w .. k*w+w-1: `i.u16[0]` is the low 16 bits (Compiler/Lex.HC matches two-character tokens
// with it). On a little-endian arm that is byte offset k*w; on a big-endian arm (m68k) it is the
// mirrored element, so the subscript rewrites the index to k ^ (n-1) (host/parser.c, docs/
// MULTIARCH.md M12c). Before that, the guest lexer on m68k never saw `<<` and K4 failed with
// "Missing expression".
//
// Each row is one STORAGE CLASS (local, narrow local, parameter, global, class member, through a
// pointer) at one width, a load or a store, a constant or a variable index. A fully passing run
// returns 0xFFFFF (pinned in tests/exec/oracle_manifest.tsv: arms that agree on a wrong answer
// still agree).
#include "/Kernel/KUtilsPortable"
// The integer unions, verbatim from Kernel/KernelA.HH: KUtilsPortable stays import-free and does
// not declare them, and WITHOUT them `v.u8[0]` names no member and the host compiles it rc=0 as a
// load from the VALUE's address (the first version of this case trapped on rv64 that way).
U16i union U16
{
  I8i i8[2];
  U8i u8[2];
};

I16i union I16
{
  I8i i8[2];
  U8i u8[2];
};

U32i union U32
{
  I8i i8[4];
  U8i u8[4];
  I16 i16[2];
  U16 u16[2];
};

I32i union I32
{
  I8i i8[4];
  U8i u8[4];
  I16 i16[2];
  U16 u16[2];
};

U64i union U64
{
  I8i i8[8];
  U8i u8[8];
  I16 i16[4];
  U16 u16[4];
  I32 i32[2];
  U32 u32[2];
};

I64i union I64
{
  I8i i8[8];
  U8i u8[8];
  I16 i16[4];
  U16 u16[4];
  I32 i32[2];
  U32 u32[2];
};

class SeRec
{
  U8 tag;
  U16 half;
  U32 word;
  I64 wide;
};
I64 se_g;
U32 se_gw;
SeRec se_rec;
I64 SeParamU16(U16 hh)
{
  return hh.u8[1];
}

I64 SeParamU32(U32 ww)
{
  return ww.u16[0];
}

I64 SeParamI64(I64 vv, I64 k)
{
  return vv.u16[k];
}

I64 main()
{
  I64 ok = 0, v = 0x1122334455667788, r, k, *ip;
  U32 w = 0x11223344, w2 = 0;
  U16 h = 0x1122;
  SeRec *p = &se_rec;
  // local I64, constant index, every width, signed and unsigned
  if (v.u8[0] == 0x88 && v.u8[7] == 0x11 && v.u16[0] == 0x7788 && v.u16[3] == 0x1122)
    ok |= 1;
  if (v.u32[0] == 0x55667788 && v.u32[1] == 0x11223344 && v.i32[1] == 0x11223344 && v.i8[0] == -120)
    ok |= 2;
  // narrow locals
  if (w.u8[0] == 0x44 && w.u16[1] == 0x1122 && h.u8[0] == 0x22 && h.u8[1] == 0x11)
    ok |= 4;
  // variable index, load: reassemble the value from its bytes
  r = 0;
  for (k = 0; k < 8; k++)
    r |= (v.u8[k]) << (8 * k);
  if (r == v)
    ok |= 8;
  // stores, constant index
  v.u8[0] = 0xAA;
  w.u16[1] = 0xBEEF;
  h.u8[1] = 0x99;
  if (v == 0x11223344556677AA && w == 0xBEEF3344 && h == 0x9922)
    ok |= 16;
  // variable index, store
  for (k = 0; k < 2; k++)
    w2.u16[k] = k + 1;
  if (w2 == 0x00020001)
    ok |= 32;
  // parameters, which arrive in 8-byte slots
  if (SeParamU16(0x1122) == 0x11)
    ok |= 64;
  if (SeParamU32(0x11223344) == 0x3344)
    ok |= 128;
  if (SeParamI64(0x1122334455667788, 3) == 0x1122 && SeParamI64(0x1122334455667788, 1) == 0x5566)
    ok |= 256;
  // globals
  se_g = 0x1122334455667788;
  se_gw = 0x11223344;
  if (se_g.u16[1] == 0x5566 && se_gw.u8[3] == 0x11)
    ok |= 512;
  se_g.u32[1] = 0xCAFEF00D;
  if (se_g == 0xCAFEF00D55667788)
    ok |= 1024;
  // class members, by name and through a pointer
  se_rec.wide = 0x1122334455667788;
  se_rec.word = 0x11223344;
  se_rec.half = 0x1122;
  if (se_rec.wide.u16[2] == 0x3344 && se_rec.word.u8[1] == 0x33 && se_rec.half.u8[0] == 0x22)
    ok |= 2048;
  if (p->wide.u32[0] == 0x55667788 && p->word.u16[0] == 0x3344)
    ok |= 4096;
  p->wide.u8[7] = 0xEE;
  p->word.u16[1] = 0x7777;
  if (se_rec.wide == 0xEE22334455667788 && se_rec.word == 0x77773344)
    ok |= 8192;
  // `->` on a pointer to an integer type (Kernel/SerialDev/Keyboard.HC: `_last_sc->u32[0]`)
  v = 0x1122334455667788;
  ip = &v;
  if (ip->u32[0] == 0x55667788 && ip->u8[6] == 0x22)
    ok |= 16384;
  ip->u16[3] = 0xABCD;
  if (v == 0xABCD334455667788)
    ok |= 32768;
  // a variable index through a member, and an index that is an expression
  k = 1;
  if (se_rec.word.u16[k] == 0x7777 && se_rec.wide.u8[k + 5] == 0x22)
    ok |= 0x10000;
  // the element's own sign: i16 of 0x8000 is negative, u16 is not
  w = 0x80000001;
  if (w.i16[1] == -32768 && w.u16[1] == 0x8000 && w.i16[0] == 1)
    ok |= 0x20000;
  // a compound assignment through the element
  w = 0x11223344;
  w.u8[0] += 1;
  w.u16[1] |= 0x8000;
  if (w == 0x91223345)
    ok |= 0x40000;
  // increments through the element
  v = 0x00000000000000FF;
  v.u8[1]++;
  ++v.u16[2];
  if (v == 0x00000001000001FF)
    ok |= 0x80000;
  return ok;
}
