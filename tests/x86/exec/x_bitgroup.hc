// The bit group out of Kernel/Arch/riscv/ArchUtils.HC's assembly (MULTIARCH 3aw): Bt, Bts, Btr, BEqu, Bsf,
// Bsr, BFieldExtU32, BFieldOrU32.
//
// Expected: 0xFFFFFFF. The VALUE is pinned in tests/exec/oracle_manifest.tsv, not here -- this
// file also runs under the cross-ISA differential, which only checks that the arms AGREE, and
// five arms agreeing on a wrong answer is a shape this port has measured three times.
//
// WHY THIS CASE IS ABOUT BYTE ORDER. Six of the eight address the field by BYTE -- bit n is bit
// (n&7) of byte (n>>3) -- so they say the same thing on a big-endian machine. The two
// BFieldU32 bodies replace an unaligned 64-bit `ld`/`sd`, which is LITTLE-ENDIAN bit numbering,
// and tests/exec/cases/e_native_bfield.hc pins the bytes that produces. Transliterating the
// `ld` would give m68k a different answer; the bodies compose the eight bytes explicitly
// instead. Rows 0x0200000 upward spell out the whole five-byte span for that reason: a body
// that reverted to a `*(U64 *)` cast turns m68k red there and nowhere else.
//
// The answers are the ASSEMBLY's, pinned before it was deleted (tests/scratch probe, rv64):
// BEqu's third argument is declared `Bool` but the assembly tested all 64 bits, so
// BEqu(bf,3,0x100) SETS; and Bsf/Bsr scan the value as unsigned, so Bsf(-1)==0, Bsr(-1)==63.
#include "/Kernel/KUtilsPortable"

I64 iopaque(I64 v)
{
  return v;
}

I64 main()
{
  U8 bf[16];
  U8 b2[16];
  U8 b3[16];
  U8 *p;
  I64 r;
  I64 old;

  r = 0;
  MemSet(bf, 0, 16);

  // 0x0000001 .. 0x0000008  test / set / test / reset, each returning the OLD bit
  if (Bt(bf, iopaque(5)) == 0)
    r = r | 0x0000001;
  if (Bts(bf, iopaque(5)) == 0 && bf[0] == 0x20)
    r = r | 0x0000002;
  if (Bt(bf, iopaque(5)) == 1)
    r = r | 0x0000004;
  if (Btr(bf, iopaque(5)) == 1 && bf[0] == 0)
    r = r | 0x0000008;

  // 0x0000010  a bit index past 64: byte 12, bit 4 -- not a 64-bit word index
  if (Bts(bf, iopaque(100)) == 0 && bf[12] == 0x10)
    r = r | 0x0000010;

  // 0x0000020  a NEGATIVE index through a pointer into the middle: (-1)>>3 is -1, arithmetic
  p = bf + 8;
  if (Bts(p, iopaque(-1)) == 0 && bf[7] == 0x80)
    r = r | 0x0000020;

  // 0x0000040 .. 0x0000800  the two scans, including both zero cases
  if (Bsf(iopaque(0)) == -1)
    r = r | 0x0000040;
  if (Bsr(iopaque(0)) == -1)
    r = r | 0x0000080;
  if (Bsf(iopaque(0x100)) == 8)
    r = r | 0x0000100;
  if (Bsr(iopaque(0x100)) == 8)
    r = r | 0x0000200;
  if (Bsf(iopaque(-1)) == 0)
    r = r | 0x0000400;
  if (Bsr(iopaque(-1)) == 63)
    r = r | 0x0000800;

  // 0x0001000 .. 0x0008000  BEqu returns the OLD bit, and a `val` with no low byte still sets
  MemSet(bf, 0, 16);
  old = BEqu(bf, iopaque(3), 1);
  if (old == 0 && bf[0] == 0x08)
    r = r | 0x0001000;
  old = BEqu(bf, iopaque(3), 0);
  if (old == 1 && bf[0] == 0)
    r = r | 0x0002000;
  old = BEqu(bf, iopaque(3), iopaque(0x100));
  if (bf[0] == 0x08)
    r = r | 0x0004000;
  if (old == 0)
    r = r | 0x0008000;

  // 0x0010000 .. 0x0100000  the stock bit-field meaning: a COUNT and a PATTERN
  MemSet(bf, 0, 16);
  BFieldOrU32(bf, iopaque(4), 0xFF);
  if (bf[0] == 0xF0)
    r = r | 0x0010000;
  if (bf[1] == 0x0F)
    r = r | 0x0020000;
  if (BFieldExtU32(bf, iopaque(4), iopaque(8)) == 0xFF)
    r = r | 0x0040000;
  if (BFieldExtU32(bf, iopaque(6), iopaque(4)) == 0xF)
    r = r | 0x0080000;
  if (BFieldExtU32(bf, iopaque(4), iopaque(0)) == 0)
    r = r | 0x0100000;

  // 0x0200000 .. 0x4000000  a 32-bit pattern at bit 7: five bytes, spelled out byte by byte.
  // This is the byte-order row set -- a `*(U64 *)` body puts these at b2[7]..b2[3] on m68k.
  MemSet(b2, 0, 16);
  BFieldOrU32(b2, iopaque(7), 0xFFFFFFFF);
  if (b2[0] == 0x80)
    r = r | 0x0200000;
  if (b2[1] == 0xFF)
    r = r | 0x0400000;
  if (b2[2] == 0xFF)
    r = r | 0x0800000;
  if (b2[3] == 0xFF)
    r = r | 0x1000000;
  if (b2[4] == 0x7F)
    r = r | 0x2000000;
  if (b2[5] == 0)
    r = r | 0x4000000;
  if (BFieldExtU32(b2, iopaque(7), iopaque(32)) == 0xFFFFFFFF)
    r = r | 0x8000000;

  // 0x10000000 .. 0x20000000  WIDER THAN THE NAME, both ways.  The assembly shifted and
  // masked the whole 64-bit register, so a 33-bit pattern keeps bit 32 and `size` 33 returns
  // 33 bits -- probed against the asm at 5a0c06ec (0x37).  A HolyC scalar parameter AND a
  // HolyC return type both NARROW (x_narrowparam = 0x55), so `U32 pattern` or a `U32` return
  // would answer 0xFFFFFFFF here.  Without these two rows nothing in the corpus can tell the
  // declared widths from the asm's, because 0xFFFFFFFF fits in 32 bits.
  MemSet(b3, 0, 16);
  BFieldOrU32(b3, iopaque(0), iopaque(0x1FFFFFFFF));
  if (b3[4] == 0x01)
    r = r | 0x10000000;
  if (BFieldExtU32(b3, iopaque(0), iopaque(33)) == 0x1FFFFFFFF)
    r = r | 0x20000000;

  return r;
}
