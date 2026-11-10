// FIRST LIGHT, the other half: a NEGATIVE constant. The value 0xfffffffffffffffe is what a
// correct arm prints; a 32-bit arm that sign-extends into the wrong register, or not at all,
// prints 0x00000000fffffffe -- and an arm that materialises the immediate with an inverted
// form (AArch64 MOVN, ARM32 MVN, m68k moveq) exercises a different encoder path from the
// wide-constant case next door.
I64 main()
{
  I64 t;
  t = -2;
  return t;
}
