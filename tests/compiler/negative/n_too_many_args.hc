// A call with more arguments than the callee declares. On m68k/arm32 the
// callee would read every argument from the wrong slot.
I64 Two(I64 a, I64 b)
{
  return a + b;
}

U0 F()
{
  Two(1, 2, 3);
}
