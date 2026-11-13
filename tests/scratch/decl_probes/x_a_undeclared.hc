// A: no declaration at all — a plain HolyC definition and a call.
I64 Thing(I64 x)
{
  return x + 1;
}
I64 main()
{
  return Thing(41);
}
