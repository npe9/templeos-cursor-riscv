// C: `_extern _LBL` declaration, _LBL never defined, but a HolyC body for the NAME.
// This is exactly what converting a KUtilsRV `_extern` candidate would look like.
_extern _LBL I64 Thing(I64 x);
I64 Thing(I64 x)
{
  return x + 1;
}
I64 main()
{
  return Thing(41);
}
