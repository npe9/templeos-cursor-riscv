// A FUNCTION DEFINED TWICE, AND A PARAMETER WHOSE ADDRESS IS STORED.
//
// HolyC lets one unit define a name twice, and the REPL image does it: Compiler/PrsLib.HC's
// ICAdd takes five parameters and Compiler/BackA_RV.HC's takes eleven. Both share one hash
// entry, and each definition rewrites its parameter types. A backend that reads the declared
// types at emit time, after the whole unit is parsed, sees the LAST definition's. m68k does,
// because it is big-endian and a narrow parameter has to be stored at its own width. So the
// first Twice below had its U8 stored as an I64, and the body read the slot's top byte: 0.
//
// The second fault is the shape that made it silent: `*qq = &b` stores b's ADDRESS. That
// store's width is a pointer's, never b's, and reading it as b's agreed with the wrong
// declared width instead of contradicting it.
//
// A fully passing run returns 0x7.
I64 (*first)(I64 a, U8 b);
I64 Twice(I64 a, U8 b)
{
  U8 *q;
  U8 **qq = &q;
  *qq = &b;
  return a * 0x100 + *q;
}

I64 Grab()
{
  first = &Twice;
  return 0;
}

I64 Twice(I64 a, I64 b)
{
  return a + b;
}

I64 Escape(I64 a, U8 b)
{
  U8 *q;
  U8 **qq = &q;
  *qq = &b;
  return *q;
}

I64 main()
{
  I64 r = 0;
  Grab;
  // The FIRST definition, through the pointer taken before the second replaced it.
  r = r + (first(1, 0x5A) == 0x15A) * 0x1;
  // The second, by name.
  r = r + (Twice(1, 2) == 3) * 0x2;
  // One definition, a U8 parameter reached only through a stored address.
  r = r + (Escape(1, 0xA7) == 0xA7) * 0x4;
  return r;
}
