// Initialised globals of every width, as DATA (not run-time stores): the compiler folds a literal
// initialiser into the global's bytes while parsing, and the AOT emitter copies those bytes into
// the blob. They are written in the HOST's byte order, so a big-endian arm (m68k) reverses each
// store's span on the copy (host/parser.c InitWidthNote, host/compiler.c, docs/MULTIARCH.md M12).
// Until that existed, m68k refused every unit with such a global, the kernel's included.
//
// Every row reads a value back at its own width and checks it, so a span reversed at the wrong
// width (a U16 swapped as a U32, an I64 as two U32s) or not at all fails a row on that arm alone.
// The narrow arrays put a DIFFERENT value in each element, so a whole-array reversal is caught too.
// Not here: a file-scope `U8 a[8] = "abc";`, which stores the literal's ADDRESS on every arm
// (docs/HOLYC_STRUCT_LIMITS.md); the string inside a braced class initialiser is real data.
// A fully passing run returns 0xFFF.
class GiPair
{
  U8 tag;
  U16 half;
  U32 word;
  I64 wide;
  F64 real;
  U8 name[6];
};
I64 gi_scalar = 0x1122334455667788;
U32 gi_u32 = 0xA1B2C3D4;
U16 gi_u16 = 0xBEEF;
I8 gi_i8 = -5;
F64 gi_f64 = 2.75;
U8 gi_bytes[4] = {1, 2, 3, 4};
U16 gi_halves[3] = {0x0102, 0x0304, 0x0506};
U32 gi_words[2] = {0x01020304, 0x05060708};
I64 gi_wides[2] = {-2, 0x0102030405060708};
F64 gi_reals[2] = {1.5, -0.25};
I16 gi_signed[2] = {-2, 300};
GiPair gi_pair = {7, 0x1234, 0xCAFEF00D, -0x123456789A, 0.5, "hi"};
I64 main()
{
  I64 ok = 0;
  if (gi_scalar == 0x1122334455667788)
    ok |= 1;
  if (gi_u32 == 0xA1B2C3D4)
    ok |= 2;
  if (gi_u16 == 0xBEEF && gi_i8 == -5)
    ok |= 4;
  if (gi_f64 == 2.75)
    ok |= 8;
  if (gi_bytes[0] == 1 && gi_bytes[3] == 4)
    ok |= 0x10;
  if (gi_halves[0] == 0x0102 && gi_halves[2] == 0x0506)
    ok |= 0x20;
  if (gi_words[0] == 0x01020304 && gi_words[1] == 0x05060708)
    ok |= 0x40;
  if (gi_wides[0] == -2 && gi_wides[1] == 0x0102030405060708)
    ok |= 0x80;
  if (gi_reals[0] == 1.5 && gi_reals[1] == -0.25)
    ok |= 0x100;
  if (gi_signed[0] == -2 && gi_signed[1] == 300)
    ok |= 0x200;
  if (gi_pair.tag == 7 && gi_pair.half == 0x1234 && gi_pair.word == 0xCAFEF00D)
    ok |= 0x400;
  if (gi_pair.wide == -0x123456789A && gi_pair.real == 0.5 && gi_pair.name[0] == 'h' && gi_pair.name[1] == 'i' && !gi_pair.name[2])
    ok |= 0x800;
  return ok;
}
