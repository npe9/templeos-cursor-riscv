// FIRST LIGHT for a new arm: constants, a local, the eval stack, and a return. No arithmetic,
// no branches, no memory beyond one frame slot -- the smallest program that still exercises
// IC_ENTER/IC_LEAVE, IC_IMM_I64, IC_ASSIGN, IC_PUSH_ARG, IC_CALL and IC_RETURN_VAL.
//
// THE CONSTANT IS DELIBERATELY ASYMMETRIC IN ITS TWO HALVES. On a 32-bit arm an I64 is a
// register PAIR, and a pair assembled in the wrong order, or a high half left as zero, is
// invisible for any value whose halves are equal or whose high half is 0. 0x1122334455667788
// names which half went wrong.
I64 main()
{
  I64 t;
  t = 0x1122334455667788;
  return t;
}
