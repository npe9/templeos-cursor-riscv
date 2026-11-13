// F: the same `_intern` declaration, but ALSO a HolyC body. Which one answers?
// The body returns a deliberately WRONG value, so the answer names the winner:
//   42 => the intrinsic won (real length 11 + 31)
//   38 => the HolyC body won (7 + 31)
_intern IC_STRLEN I64 StrLen(U8 *st);
I64 StrLen(U8 *st)
{
  return 7;
}
I64 main()
{
  return StrLen("hello world") + 31;
}
