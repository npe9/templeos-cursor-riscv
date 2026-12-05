// `->` on a call that does NOT return a single-star CLASS pointer is refused.
//
// `Fn()->m` takes the member from the callee's return class. With no class to resolve against
// (an `I64 *` return here), the member would be looked up in whatever class the ARGUMENTS left
// behind, or in none -- and no class used to mean offset 0 with no diagnostic. So it is an
// error: '->' on a call whose return type is not a class pointer. docs/HOLYC_STRUCT_LIMITS.md #17.
class A
{
  I64 q;
  I64 m;
};
A ga;
I64 gx[4];
I64 *IFn(A *a)
{
  return gx;
}

I64 main()
{
  return IFn(&ga)->m;
}
