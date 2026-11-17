// A postfix cast to a SUB-WORD type, as the target of an assignment, stores at the cast's width.
//
// ApplyCast retypes the pending load to the cast's width and then, for U8/U16/U32, appended a
// mask (IMM + AND), and for I8/I16/I32 a shift pair. In front of `=` that mask became the left
// side's last instruction, so the assignment never saw the load it retracts: `b[4](U32) = v`
// LOADED the U32 at &b[4], masked it, and stored v at THAT VALUE treated as an address. On
// zeroed memory that is a store to address 0. Kernel/KMain.HC border_chars, DskCDDVD and
// FileSysFAT all write this way. e_postfix_cast_store.hc only casts to (I64), which appends no
// mask, so it could not see it.
//
// The same applies to ++ and -- (prefix and postfix): the last rows wrap a U32 from 0xFFFFFFFF,
// so an 8-byte read-modify-write would carry into the next byte.
//
// Each row is one bit; 0xFFFF is every store landing at the right place and width.
U8 gb[16];
I64 main()
{
  U8 b[16];
  I64 i, r = 0;
  for (i = 0; i < 16; i++) {
    b[i] = 0xEE;
    gb[i] = 0xEE;
  }
  b[4](U32) = 0x11223344;
  // 4 bytes at 4..7, 8 untouched
  r |= (b[4] == 0x44) * 1 + (b[7] == 0x11) * 2 + (b[8] == 0xEE) * 4;
  b[0](U16) = 0xA1B2;
  // 2 bytes, b[2] untouched
  r |= (b[0] == 0xB2) * 8 + (b[1] == 0xA1) * 16 + (b[2] == 0xEE) * 32;
  gb[8](U32) = 5;
  // a GLOBAL array, same shape
  gb[8](U32) += 3;
  // compound: read-modify-write at 4 bytes
  r |= (gb[8] == 8) * 64 + (gb[12] == 0xEE) * 128;
  b[10](I16) = -2;
  // signed cast: the shift pair, same bug
  r |= (b[10] == 0xFE) * 256 + (b[12] == 0xEE) * 512;
  gb[0](U32) = 0xFFFFFFFF;
  gb[0](U32)++;
  // postfix ++ wraps 4 bytes; gb[4] must not see the carry
  r |= (gb[0] == 0) * 1024 + (gb[3] == 0) * 2048 + (gb[4] == 0xEE) * 4096;
  ++b[12](U16);
  // prefix ++ on a cast lvalue
  r |= (b[12] == 0xEF) * 8192 + (b[14] == 0xEE) * 16384;
  --b[14](I16);
  // prefix -- on a signed cast lvalue
  r |= (b[14] == 0xED) * 32768;
  return r;
}
