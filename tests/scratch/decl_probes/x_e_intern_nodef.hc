// E: `_intern IC_STRLEN` declaration and a CALL, with NO definition anywhere.
// If `_intern` makes the compiler emit the IC inline, this works with nothing to link.
_intern IC_STRLEN I64 StrLen(U8 *st);
I64 main()
{
  return StrLen("hello world") + 31;
}
