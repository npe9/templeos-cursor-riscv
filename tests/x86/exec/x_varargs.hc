// A VARIADIC CALLEE, which M8's convention claims to serve and nothing was checking.
//
// Both pair-arm backends say, in their IC_CALL comment, that popping the argument block in the
// CALLER rather than the callee "is what lets one convention serve a callee whose argument
// count only the caller knows". That is a claim about varargs, and it was written before any
// varargs call had been compiled for those arms, let alone run. This case is the evidence, and
// it exists because a comment asserting a property is not the same as a property.
//
// WHAT THE FRONTEND ALREADY DOES, so that a failure here is attributable: HolyC lowers a
// variadic callee to TWO synthetic parameters, `argc` and `argv`, and the CALLER stores the
// extra arguments into a temp of its own rather than pushing them as arguments. So the callee
// sees a fixed parameter count and M8's block needs no special case -- which is exactly the
// kind of "needs no special case" that is worth running once rather than believing.
//
// The argument lists are different LENGTHS at the two call sites, because a caller that pops a
// fixed count instead of its own argc is right for every call with the same arity and wrong
// the moment two arities meet. And the values are asymmetric and weighted, so a block read
// backwards does not sum to the same number.
//
// A fully passing run returns 0x7D7.
I64 Sum(I64 n, ...);
I64 Pick(I64 n, ...);

I64 main()
{
  // 100 + 20 + 5 = 125, then 7: 125 * 0x10 + 7.
  return Sum(3, 100, 20, 5) * 0x10 + Sum(1, 7);
}

I64 Sum(I64 n, ...)
{
  I64 i = 0, t = 0;
  while (i < n) {
    t = t + argv[i];
    i = i + 1;
  }
  return t;
}

I64 Pick(I64 n, ...)
{
  return argv[n];
}
